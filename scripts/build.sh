# shellcheck shell=bash
# On login hosts the site may mount /tmp noexec. Keep compiler scratch
# separate from WORK, which contains the existing installation and evidence.
prepare_build_tmp() {
    local base=${BUILD_TMPDIR:-}
    if [[ -z $base ]]; then
        [[ -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] || return 0
        base=${WORKDIR:-}
    fi
    [[ -n $base ]] || return 0
    [[ $base =~ ^/[a-zA-Z0-9_./+-]+$ && -d $base && -w $base && -x $base ]] ||
        die "Choose an existing writable absolute WORKDIR or BUILD_TMPDIR without spaces. Got $base"
    stage_tmp=$(mktemp -d -- "$base/apptainer-tmp.XXXXXXXX") ||
        die "Cannot create private build scratch under $base."
    # The stage runs in the left side of check's logging pipeline. Remove
    # only our test file and the empty directory, never the parent or WORK.
    trap 'rm -f -- "$stage_tmp/exec-test"; rmdir -- "$stage_tmp" || echo "Review leftover build files in $stage_tmp"' EXIT
    export TMPDIR=$stage_tmp GOTMPDIR=$stage_tmp APPTAINER_TMPDIR=$stage_tmp
    export TMP=$stage_tmp TEMP=$stage_tmp
    printf 'build_tmp=%s\n' "$stage_tmp"
    cp "$(type -P true)" "$stage_tmp/exec-test" || die "Cannot prepare an execution test under $base."
    "$stage_tmp/exec-test" ||
        die "Cannot execute in $base. Choose an executable BUILD_TMPDIR or use a compute allocation."
    printf 'build_tmp_exec=ok\n'
}

host_policy() {
    local mode=unknown
    if [[ -r /proc/sys/crypto/fips_enabled ]]; then mode=$(cat /proc/sys/crypto/fips_enabled); fi
    printf 'host_fips=%s require_host_fips=%s\n' "$mode" "$REQUIRE_HOST_FIPS"
    if command -v update-crypto-policies >/dev/null; then update-crypto-policies --show || :; fi
    if command -v fips-mode-setup >/dev/null; then
        fips-mode-setup --check || [[ $REQUIRE_HOST_FIPS == 0 ]] || die "Host FIPS status check failed."
    fi
    if command -v openssl >/dev/null; then openssl version || :; fi
    [[ $REQUIRE_HOST_FIPS == 0 || $mode == 1 ]] || die "Host FIPS flag is not 1. For a non-qualifying lab run only, use REQUIRE_HOST_FIPS=0."
    [[ ,${GODEBUG:-}, != *,fips140=* ]] || die "Review and remove the GODEBUG fips140 override before testing compiled defaults."
}

inventory() {
    local key cmd
    for key in /proc/sys/user/max_user_namespaces /proc/sys/kernel/unprivileged_userns_clone \
               /proc/sys/kernel/apparmor_restrict_unprivileged_userns; do
        if [[ -r $key ]]; then printf '%s=%s\n' "$key" "$(cat "$key")"; fi
    done
    if command -v apptainer >/dev/null; then
        printf 'Existing Apptainer on PATH: %s\n' "$(command -v apptainer)"
        apptainer version || :
        printf "Existing APPTAINER_SUID_INSTALL=%s\n" "$(apptainer buildcfg APPTAINER_SUID_INSTALL || echo unknown)"
    else echo "No existing Apptainer on PATH"; fi
    for cmd in squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs \
               newuidmap newgidmap fakeroot mpicc mpiexec srun sbatch qsub; do
        printf '%s=%s\n' "$cmd" "$(command -v "$cmd" || echo absent)"
    done
    df -PT "$WORK" "${TMPDIR:-/tmp}"
}

prepare_go() {
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        [[ $(uname -m) == x86_64 ]] || die "Staged Go is only for Linux x86_64. Load a matching Go module."
        verify "$ROOT/dist/$GO_ARCHIVE" "$GO_SHA"
        if [[ ! -d $WORK/toolchain ]]; then
            local tmp
            tmp=$(mktemp -d "$WORK/go.XXXXXXXX")
            tar -xzf "$ROOT/dist/$GO_ARCHIVE" -C "$tmp"
            mv -T "$tmp/go" "$WORK/toolchain"
            rmdir "$tmp"
        fi
        export PATH=$WORK/toolchain/bin:$PATH
        unset GOROOT
    fi
    command -v go || die "Load Go >=1.26.10 or stage a toolchain. See README.md."
    # Keep the upstream starter's go clean -cache away from the user's cache.
    export GOCACHE=$WORK/gocache GOPATH=$WORK/gopath GOTOOLCHAIN=local GOWORK=off
    export GOPROXY=off GOFIPS140=v1.0.0 GOMAXPROCS=${JOBS:-2}
    [[ $GOMAXPROCS =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer."
    local gv
    gv=$(go version)
    echo "$gv"
    if [[ $gv == *"Red Hat"* && ,${GOEXPERIMENT:-}, != *,strictfipsruntime,* ]]; then
        export GOEXPERIMENT="${GOEXPERIMENT:+$GOEXPERIMENT,}strictfipsruntime"
    fi
    gv=$(go env GOVERSION)
    go_release=$gv
    go_backend=go-native
    # Select the probe before compiling. Never retry a failed check with
    # a different provider or change the host's crypto settings.
    if [[ $gv == go1.26.*" (Red Hat "* && $(go env GOOS) == linux ]]; then
        go_backend=redhat-openssl
    fi
    printf 'checking_fips_backend=%s\n' "$go_backend"
    [[ $gv =~ ^go([0-9]+)\.([0-9]+)\.([0-9]+)($|[-+ ]) ]] || die "Unrecognized Go release $gv"
    (( BASH_REMATCH[1] > 1 || BASH_REMATCH[2] > 26 || (BASH_REMATCH[2] == 26 && BASH_REMATCH[3] >= 10) )) ||
        die "Apptainer $VERSION requires at least Go 1.26.10"
    go env -json GOARCH GOOS GOROOT GOTMPDIR GOEXPERIMENT GOFIPS140 CGO_ENABLED CC
    [[ $(go env CGO_ENABLED) == 1 ]] || die "Use a native Go toolchain with cgo enabled."
}

check_metadata() {
    local out settings
    out=$(go version -m "$1")
    settings=$(awk '$1=="build" && $2 ~ /^(GOFIPS140|DefaultGODEBUG|GOEXPERIMENT|CGO_ENABLED|GOOS|-tags)=/ {print $2}' <<<"$out")
    printf '%s\n%s\n' "${out%%$'\n'*}" "$settings"
    grep -Eq '^GOFIPS140=v1\.0\.0(-[[:alnum:]]+)?$' <<<"$settings" || die "Unexpected Go crypto module in $1"
    if [[ $go_backend == redhat-openssl ]]; then
        [[ ${out%%$'\n'*} == *": $go_release "* ]] || die "Unexpected Red Hat Go release in $1"
        if ! grep -qx 'GOOS=linux' <<<"$settings" || ! grep -qx 'CGO_ENABLED=1' <<<"$settings"; then
            die "Red Hat Go requires Linux and cgo in $1"
        fi
        if ! grep -Eq '^GOEXPERIMENT=([^,]+,)*strictfipsruntime(,|$)' <<<"$settings" ||
           ! grep -Eq ' X:([^, ]+,)*strictfipsruntime(,|$)' <<<"${out%%$'\n'*}"; then
            die "Missing strictfipsruntime in $1"
        fi
        if grep -Eq '^(DefaultGODEBUG=([^,]+,)*fips140=|GOEXPERIMENT=([^,]+,)*nostrictfipsruntime(,|$)|-tags=([^,]+,)*(no_openssl|purego|gocrypt|msan|cmd_go_bootstrap)(,|$))' <<<"$settings"; then
            die "Go build settings conflict with the Red Hat OpenSSL backend in $1"
        fi
        # Look for the linked Go function even in stripped binaries. OpenSSL
        # loads dynamically, so ldd alone cannot establish its inclusion.
        LC_ALL=C grep -aFq 'vendor/github.com/golang-fips/openssl/v2.Init' "$1" ||
            die "Missing Red Hat OpenSSL initialization code in $1"
    else
        grep -Eq '^DefaultGODEBUG=([^,]*,)*fips140=on(,|$)' <<<"$settings" || die "No compiled FIPS-on default in $1"
    fi
}

probe_fips() {
    local probe=$1 source_file=$ROOT/src/fips.go
    if [[ $go_backend == redhat-openssl ]]; then source_file=$ROOT/src/fips_redhat.go; fi
    go build -trimpath -buildmode=pie -o "$probe" "$source_file"
    check_metadata "$probe"
    "$probe" || die "The $go_backend probe failed. Keep host FIPS enabled. See START-HERE.md under Check Go FIPS."
}

# Apptainer's Go bindings use pkg-config. Its mconfig also needs -L flags
# for the separate C link check. Scope both to this invocation of check.
probe_seccomp() {
    local private=$WORK/libseccomp libdirs sc_version
    local -a cflags libs
    if [[ -e $private ]]; then
        sha256sum -c "$private/files.sha256" || die "Private libseccomp files failed verification."
        export PKG_CONFIG_PATH="$private/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
    fi
    if ! pkg-config --print-errors --atleast-version=2.3.1 libseccomp; then
        die "Missing libseccomp development files (seccomp.h, libseccomp.pc and library). Load libseccomp-devel or run ./check fetch --seccomp && ./check seccomp, then retry."
    fi
    sc_version=$(pkg-config --modversion libseccomp)
    echo "libseccomp $sc_version from $(pkg-config --variable=pcfiledir libseccomp)"
    if [[ -e $private ]]; then
        [[ $(pkg-config --variable=prefix libseccomp) == "$private" && $sc_version == "$SECCOMP_VERSION" ]] ||
            die "pkg-config did not select the verified private libseccomp."
    fi
    libdirs=$(pkg-config --libs-only-L libseccomp)
    if [[ -n $libdirs ]]; then export LDFLAGS="$libdirs ${LDFLAGS:-}"; fi
    read -r -a cflags <<< "$(pkg-config --cflags libseccomp)"
    read -r -a libs <<< "$(pkg-config --libs libseccomp)"
    printf '#include <seccomp.h>\nint main(void){return seccomp_syscall_resolve_name("read") < 0;}\n' |
        gcc "${cflags[@]}" -x c - "${libs[@]}" -o "$WORK/cc-check" ||
        die "Cannot compile or link libseccomp. Check the module or run ./check fetch --seccomp && ./check seccomp."
    "$WORK/cc-check" || die "Could not run the libseccomp check. Verify the library path and executable storage."
}

build_seccomp() {
    local tree dest=$WORK/libseccomp jobs=${JOBS:-2}
    [[ $jobs =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer."
    if [[ -e $dest ]]; then probe_seccomp; return; fi
    verify "$ROOT/dist/$SECCOMP_ARCHIVE" "$SECCOMP_SHA"
    tree=$(mktemp -d "$WORK/seccomp-source.XXXXXXXX")
    tar -xzf "$ROOT/dist/$SECCOMP_ARCHIVE" -C "$tree"
    (
        cd "$tree/libseccomp-$SECCOMP_VERSION" || exit
        # The official release ships the generated syscall table. Configure
        # requires a generator command regardless. Fail on any regeneration
        # attempt and verify that we built the exact released table.
        echo "Using the verified syscall table from the libseccomp release"
        verify src/syscalls.perf.c "$SECCOMP_TABLE_SHA"
        GPERF=/bin/false ./configure --prefix="$dest" --libdir="$dest/lib" --disable-shared --enable-static --with-pic
        make -C src -j"$jobs"
        make -C include DESTDIR="$tree/stage" install
        make -C src DESTDIR="$tree/stage" install
        make DESTDIR="$tree/stage" install-pkgconfDATA
        verify src/syscalls.perf.c "$SECCOMP_TABLE_SHA"
    )
    mv -T "$tree/stage$dest" "$dest"
    sha256sum "$dest"/include/seccomp*.h "$dest/lib/libseccomp.a" "$dest/lib/pkgconfig/libseccomp.pc" > "$dest/files.sha256"
    probe_seccomp
}

build_checks() {
    local cmd probe=$1
    for cmd in make gcc pkg-config tar gzip sha256sum awk sed grep; do
        command -v "$cmd" || die "Missing build tool $cmd"
    done
    verify "$ROOT/dist/$ARCHIVE" "$SOURCE_SHA"
    prepare_go
    printf '#include <linux/capability.h>\n' | gcc -E -x c - >/dev/null ||
        die "Missing Linux development headers (linux/capability.h)."
    probe_seccomp
    probe_fips "$probe"
}

audit_install() {
    local bad
    [[ -x $APP && -x $STARTER && -O $APP && -O $STARTER ]] || die "Expected a user-owned CLI and starter."
    bad=$(find "$PREFIX" \( -name starter-suid -o -type f -perm /6000 \) -print)
    [[ -z $bad ]] || die "Unexpected privileged files: $bad"
    if command -v getcap >/dev/null; then
        bad=$(getcap -r "$PREFIX")
        [[ -z $bad ]] || die "Unexpected file capabilities: $bad"
        echo "No file capabilities detected"
    else echo "NOTICE getcap unavailable. File capabilities not checked."; fi
    [[ $("$APP" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] || die "Expected a non-setuid build."
    [[ $("$APP" buildcfg PREFIX) == "$PREFIX" ]] || die "Unexpected installation prefix"
    [[ $("$APP" buildcfg PACKAGE_VERSION) == "$VERSION" ]] || die "Unexpected Apptainer version."
    "$APP" version
    echo "APPTAINER_SUID_INSTALL=0"
    stat -c 'owner=%u mode=%a %n' "$APP" "$STARTER"
}

build_install() {
    [[ ! -e $PREFIX ]] || die "Install already exists. Use a fresh WORK to preserve previous evidence."
    build_checks "$WORK/fips-check"
    local tree
    tree=$(mktemp -d "$WORK/source.XXXXXXXX")
    tar -xzf "$ROOT/dist/$ARCHIVE" -C "$tree"
    (
        cd "$tree/apptainer-$VERSION" || exit
        ./mconfig --without-suid --prefix="$PREFIX"
        make -C builddir -j"$GOMAXPROCS" GOPROXY=off
        make -C builddir GOPROXY=off install
    )
    audit_install
    "$APP" buildcfg
    check_metadata "$APP"
    check_metadata "$STARTER"
    go version -m "$APP" | grep -E '^[[:space:]]*build[[:space:]]+-tags=([^,]*,)*seccomp(,|$)' >/dev/null ||
        die "Expected seccomp support in the CLI."
    sha256sum "$APP" "$STARTER" "$WORK/fips-check" > "$WORK/installation.sha256"
    cat "$WORK/installation.sha256"
}

# Build only the helper used to mount SIF files. It stays separate from
# both runtime installations and can be staged before the first preflight.
build_squashfuse() {
    local tree bin=$WORK/squashfuse/bin/squashfuse_ll
    [[ ! -e $bin ]] || die "A private SquashFUSE helper is already installed."
    verify "$ROOT/dist/$SQUASH_ARCHIVE" "$SQUASH_SHA"
    tree=$(mktemp -d "$WORK/squash-source.XXXXXXXX")
    tar -xzf "$ROOT/dist/$SQUASH_ARCHIVE" -C "$tree"
    (
        cd "$tree/squashfuse-0.6.5" || exit
        ./autogen.sh
        ./configure --enable-multithreading --prefix="$WORK/squashfuse"
        make squashfuse_ll
        install -D -m 0755 squashfuse_ll "$bin"
    )
    sha256sum "$bin" | tee "$WORK/squashfuse.sha256"
}
