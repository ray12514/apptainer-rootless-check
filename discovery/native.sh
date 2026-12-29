# shellcheck shell=bash
# Kept outside scripts/ so the previous login's pinned build path stays intact.
# Shared variables and functions come from rebuild-native and scripts/*.sh.
# shellcheck disable=SC2154,SC2034

native_metadata() {
    local file=$1 settings tags go_backend=redhat-native-auto
    settings=$(go version -m "$file")
    tags=$(awk '$1=="build" && $2 ~ /^-tags=/ {sub(/^-tags=/,"",$2); print $2}' <<<"$settings")
    [[ ,$tags, == *,no_openssl,* ]] || die "Missing no_openssl in $file"
    if [[ $file == "$APP" || $file == "$STARTER" ]]; then
        [[ ,$tags, == *,seccomp,* ]] || die "Missing seccomp in $file"
    fi
    if LC_ALL=C grep -aFq 'vendor/github.com/golang-fips/openssl/v2.Init' "$file"; then
        die "Red Hat Go OpenSSL initialization still present in $file"
    fi
    # Check compiler identity, Linux, cgo, pinned module, strict mode and auto.
    check_metadata "$file"
}

native_build() {
    local tree probe=$WORK/fips-check private=$base/libseccomp file old
    prepare_build_tmp
    verify "$ROOT/dist/$ARCHIVE" "$SOURCE_SHA"
    prepare_go
    [[ $go_backend == redhat-openssl ]] || die "Expected a Red Hat Linux Go 1.26 compiler."
    if [[ ${1:-} != fresh ]]; then
        for file in "$base/install/bin/apptainer" "$base/install/libexec/apptainer/bin/starter"; do
            old=$(go version -m "$file")
            [[ ${old%%$'\n'*} == *": $go_release "* ]] || die "Load the compiler used for $file"
            check_metadata "$file"
        done
    fi
    printf 'rebuild_fips_backend=redhat-native-auto tag=no_openssl\n'
    printf '#include <linux/capability.h>\n' | gcc -E -x c - >/dev/null
    if [[ -d $private && $private != "$WORK/libseccomp" ]]; then
        sha256sum --quiet -c "$private/files.sha256"
        export PKG_CONFIG_PATH="$private/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
        [[ $(pkg-config --variable=prefix libseccomp) == "$private" &&
           $(pkg-config --modversion libseccomp) == "$SECCOMP_VERSION" ]] ||
            die "Could not select the original private libseccomp."
    fi
    probe_seccomp
    # Use the site's ordinary GCC for just the bound probe on Cray. Leave the
    # compiler for the Apptainer build and the original SIF probe untouched.
    (
        if [[ $proof_gcc == 1 ]]; then export CC=/usr/bin/gcc; fi
        go build -tags=no_openssl -trimpath -buildmode=pie -o "$probe" "$ROOT/src/fips.go"
    )
    native_metadata "$probe"
    "$probe" || die "Native Go FIPS probe failed before the rebuild."
    tree=$(mktemp -d "$WORK/source.XXXXXXXX")
    tar -xzf "$ROOT/dist/$ARCHIVE" -C "$tree"
    (
        cd "$tree/apptainer-$VERSION" || exit
        configure_release
        # The upstream make recipes pass an explicit -tags to both Go builds.
        # Append to that list. Replacing it would also drop the security tags.
        printf '\nGO_TAGS += no_openssl\n' >> builddir/Makefile
        make -C builddir -j"$GOMAXPROCS" GOPROXY=off
        make -C builddir GOPROXY=off install
    )
    audit_install
    native_metadata "$APP"
    native_metadata "$STARTER"
    sha256sum "$APP" "$STARTER" "$probe" > "$WORK/installation.sha256"
    cat "$WORK/installation.sha256"
}

native_smoke() {
    local IMAGE=$base/$1.sif IMAGE_MANIFEST=$base/$1.sha256
    local PROOF_OPENSSL=$2 PROOF_GCC=$3 runtime_role=user stage_name=smoke SIF=''
    prepare_build_tmp
    container_test smoke 0 "$4"
}

# Independent positive probe. Keep the shell challenge exactly as it was.
native_inside() {
    local IMAGE=$base/proof.sif IMAGE_MANIFEST=$base/proof.sha256
    local runtime_role=user stage_name=smoke SIF='' scratch
    local -a cli
    prepare_build_tmp
    verify_install
    verify_image "$plain"
    runtime_helpers
    scratch=$(mktemp -d "$WORK/native-probe.XXXXXXXX")
    configure_exec "$scratch"
    mkdir "$scratch/ro"
    install -m 0755 "$WORK/fips-check" "$scratch/ro/probe"
    cmp "$WORK/fips-check" "$scratch/ro/probe"
    "${cli[@]}" exec --userns --no-home --no-mount cwd --pwd / --cleanenv \
        --bind "$scratch/ro:/proof:ro" "$IMAGE" /proof/probe | tee "$scratch/result"
    grep -q '^go_fips_enabled=true module=v1\.0\.0 sha256=' "$scratch/result" ||
        die "The bound probe did not confirm active native Go FIPS in the plain SIF."
}
