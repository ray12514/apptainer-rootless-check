# shellcheck shell=bash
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
    [[ $gv =~ ^go([0-9]+)\.([0-9]+)\.([0-9]+)($|[-+ ]) ]] || die "Unrecognized Go release $gv"
    (( BASH_REMATCH[1] > 1 || BASH_REMATCH[2] > 26 || (BASH_REMATCH[2] == 26 && BASH_REMATCH[3] >= 10) )) ||
        die "Apptainer $VERSION requires at least Go 1.26.10"
    go env -json GOARCH GOOS GOROOT GOEXPERIMENT GOFIPS140 CGO_ENABLED CC
    [[ $(go env CGO_ENABLED) == 1 ]] || die "Use a native Go toolchain with cgo enabled."
}

check_metadata() {
    local out
    out=$(go version -m "$1")
    printf '%s\n' "$out" | awk 'NR==1 || $1=="build" && $2 ~ /^(GOFIPS140|DefaultGODEBUG|GOEXPERIMENT|CGO_ENABLED|-tags)=/'
    grep -Eq 'GOFIPS140=v1\.0\.0(-[[:alnum:]]+)?$' <<<"$out" || die "Unexpected Go crypto module in $1"
    grep -Eq 'DefaultGODEBUG=([^,]*,)*fips140=on(,|$)' <<<"$out" || die "No compiled FIPS-on default in $1"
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
    if ! command -v gperf >/dev/null; then
        [[ -f $ROOT/dist/$GPERF_ARCHIVE ]] || die "Run ./check fetch --seccomp on this host or load gperf."
        verify "$ROOT/dist/$GPERF_ARCHIVE" "$GPERF_SHA"
        tar -xzf "$ROOT/dist/$GPERF_ARCHIVE" -C "$tree"
        (
            cd "$tree/gperf-3.3" || exit
            ./configure --prefix="$tree/tools"
            make -C lib -j"$jobs"
            make -C src -j"$jobs"
        )
        export PATH=$tree/gperf-3.3/src:$PATH
    fi
    gperf --version
    tar -xzf "$ROOT/dist/$SECCOMP_ARCHIVE" -C "$tree"
    (
        cd "$tree/libseccomp-$SECCOMP_VERSION" || exit
        ./configure --prefix="$dest" --libdir="$dest/lib" --disable-shared --enable-static --with-pic
        make -C src -j"$jobs"
        make -C include DESTDIR="$tree/stage" install
        make -C src DESTDIR="$tree/stage" install
        make DESTDIR="$tree/stage" install-pkgconfDATA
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
    go build -trimpath -buildmode=pie -o "$probe" "$ROOT/src/fips.go"
    "$probe"
    check_metadata "$probe"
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
