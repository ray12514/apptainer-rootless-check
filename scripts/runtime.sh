# shellcheck shell=bash
runtime_helpers() {
    local libexec
    if [[ -f $WORK/squashfuse.sha256 && ${runtime_role:-user} == user ]]; then
        sha256sum -c "$WORK/squashfuse.sha256"
        if [[ $PATH != "$WORK/squashfuse/bin:"* ]]; then export PATH=$WORK/squashfuse/bin:$PATH; fi
    elif [[ ${runtime_role:-user} == system ]]; then
        libexec=$("$APP" buildcfg LIBEXECDIR)
        if [[ -d $libexec/apptainer/bin ]]; then export PATH=$libexec/apptainer/bin:$PATH; fi
    fi
}

# One set of non-mutating tests for the host survey and actual workload gates.
# Probe the kernel and device independently of the selected filesystem helpers.
probe_namespaces() {
    if ! type -P unshare >/dev/null; then
        echo "namespace_probe=missing-tool"
        return 1
    fi
    if unshare -Ur -m true; then
        echo "namespace_probe=ok"
        echo "User and mount namespace probe passed"
        return 0
    fi
    echo "namespace_probe=failed"
    echo "Cannot create a root-mapped user and mount namespace here"
    return 1
}

probe_fuse_device() {
    if [[ ! -c /dev/fuse ]]; then
        echo "fuse_device=absent"
    elif (exec 3<>/dev/fuse); then
        echo "fuse_device=ok"
        echo "Opened /dev/fuse"
        return 0
    else
        echo "fuse_device=unavailable"
    fi
    echo "Cannot open /dev/fuse for the SIF mount test"
    return 1
}

probe_runtime_tools() {
    local bad=0
    runtime_helpers
    if ! command -v squashfuse_ll && ! command -v squashfuse; then
        echo "Load squashfuse_ll or squashfuse for direct SIF mounting"; bad=1
    fi
    if ! grep -qw overlay /proc/filesystems && ! command -v fuse-overlayfs; then
        echo "NOTICE No visible overlay driver. Missing bind destinations may fail."
    fi
    if [[ ${runtime_role:-user} == user && ${OVERLAY_MODE:-auto} == driver ]] && ! command -v fuse-overlayfs; then
        echo "Load fuse-overlayfs to use OVERLAY_MODE=driver"; bad=1
    fi
    (( bad == 0 )) || die "Check the filesystem helpers and modules on $(uname -n)."
}

runtime_checks() {
    local failed_probe=0
    probe_namespaces || failed_probe=1
    probe_fuse_device || failed_probe=1
    probe_runtime_tools
    (( failed_probe == 0 )) || die "Runtime prerequisites missing on $(uname -n). Check site policy and modules."
}

verify_install() {
    [[ -r $WORK/installation.sha256 ]] || die "Run ./check build first."
    sha256sum -c "$WORK/installation.sha256"
    cat "$WORK/installation.sha256"
    "$WORK/fips-check"
    audit_install
    [[ -z ${APPTAINER_FAKEROOT:-}${SINGULARITY_FAKEROOT:-} ]] || die "Use an environment without a fakeroot override."
}

copy_binary() {
    # Only inspect the trusted local executables selected by make_image.
    local file=$1 dest=$2 deps lib
    deps=$(ldd "$file")
    [[ $deps != *"not found"* ]] || die "Unresolved dependencies of $file"
    install -D -m 755 "$file" "$dest${3:-$file}"
    while read -r lib; do
        install -D -m 755 "$lib" "$dest$lib"
    done < <(awk '$2=="=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' <<<"$deps")
}

# Keep site keys and certificate stores out of the fixture. Only include a
# package-supplied OpenSSL config or the named system crypto-policy outputs.
openssl_config() {
    local dir=$1 file=$2 real expected
    real=$(readlink -f "$file")
    [[ -f $real && -r $real && $(stat -c %u "$real") == 0 ]] ||
        die "Missing or untrusted OpenSSL config: $file"
    if grep -Eq -- '-----BEGIN .*PRIVATE KEY-----' "$real"; then
        die "Refusing to put private key material into the proof image."
    fi
    case "$real" in
        /etc/crypto-policies/back-ends/openssl*.config|/usr/share/crypto-policies/*/openssl*.txt) ;;
        *)
            expected=$(rpm -qf --dump "$real" | awk -v f="$real" '$1==f {print $4}') ||
                die "Cannot verify the packaged OpenSSL config $file. Use a site-approved SIF."
            [[ $expected =~ ^[0-9a-f]{64}$ && $(digest "$real") == "$expected" ]] ||
                die "Local changes to $file need site review. Use a site-approved SIF."
            ;;
    esac
    install -D -m 644 "$real" "$dir$file"
}

# Rebuild only the SIF's probe. Keep the installed CLI, starter, host probe,
# Go backend and MPI environment intact. Never relax the crypto checks.
pack_gcc_probe() (
    local dir=$1 tmp deps
    [[ -x /usr/bin/gcc ]] || die "The isolated probe requires the site's /usr/bin/gcc."
    export CC=/usr/bin/gcc
    prepare_go
    check_metadata "$WORK/fips-check"
    tmp=$(mktemp -d "$WORK/probe-gcc.XXXXXXXX")
    printf 'image_probe_cc=%s\n' "$CC"
    probe_fips "$tmp/proof-fips"
    deps=$(LC_ALL=C ldd "$tmp/proof-fips")
    printf '%s\n' "$deps"
    [[ $deps != *libxpmem.so* && $deps != *"not found"* ]] ||
        die "The GCC probe still has XPMEM or unresolved dependencies. Review the site's linker flags."
    echo "image_probe_xpmem=absent"
    sha256sum "$tmp/proof-fips"
    copy_binary "$tmp/proof-fips" "$dir" /usr/bin/proof-fips
)

# Red Hat Go can load libcrypto after entering the image. A shell's ldd
# output alone misses both that library and the dynamically loaded provider.
pack_openssl() {
    local dir=$1 file provider=/usr/lib64/ossl-modules/fips.so
    [[ -x /usr/bin/openssl && -r /lib64/libcrypto.so.3 && -r $provider ]] ||
        die "The OpenSSL proof needs the EL9 OpenSSL 3 runtime, libcrypto.so.3 and fips.so on the build host."
    command -v rpm >/dev/null || die "Need RPM metadata to verify the public OpenSSL configuration."
    /usr/bin/openssl version
    copy_binary /usr/bin/openssl "$dir"
    copy_binary "$provider" "$dir"
    if [[ ${PROOF_GCC:-0} == 1 ]]; then pack_gcc_probe "$dir"
    else copy_binary "$WORK/fips-check" "$dir" /usr/bin/proof-fips; fi
    [[ -s $dir/lib64/libcrypto.so.3 || -s $dir/usr/lib64/libcrypto.so.3 ]] ||
        die "System OpenSSL did not resolve the expected libcrypto.so.3."
    mkdir -p "$dir/etc/pki/tls/openssl.d"
    openssl_config "$dir" /etc/pki/tls/openssl.cnf
    for file in /etc/pki/tls/{fips_local,fipsmodule}.cnf /etc/pki/tls/openssl.d/*.{cnf,conf} \
        /etc/crypto-policies/back-ends/{openssl,opensslcnf,openssl_fips}.config; do
        if [[ -f $file ]]; then openssl_config "$dir" "$file"; fi
    done
    for file in /usr/lib64/ossl-modules/.fips.so.hmac /etc/system-fips; do
        if [[ -f $file ]]; then install -D -m 644 "$file" "$dir$file"; fi
    done
    echo "Included OpenSSL 3, the FIPS provider and the verified Go probe"
}

populate_rootfs() {
    local dir=$1 cmd
    # Image contents must be traversable after SquashFS maps their owners.
    # WORK remains private, including the new image and its source tree.
    umask 022
    chmod 755 "$dir"
    mkdir -p "$dir"/{etc,proc,sys,dev,tmp,home,proof,mpi,run,var/tmp,usr/bin,bin}
    for cmd in /bin/sh /usr/bin/id /usr/bin/readlink /usr/bin/cat; do
        # Minimal EL9 installations use coreutils-single dispatch scripts.
        if grep -aFxq "#!/usr/bin/coreutils --coreutils-prog-shebang=${cmd##*/}" "$cmd"; then
            if [[ ! -x $dir/usr/bin/coreutils ]]; then copy_binary /usr/bin/coreutils "$dir"; fi
            install -D -m 755 "$cmd" "$dir$cmd"
        else
            copy_binary "$cmd" "$dir"
        fi
    done
    if [[ ${PROOF_OPENSSL:-0} == 1 ]]; then pack_openssl "$dir"; fi
    if [[ ${2:-} == python ]]; then pack_python "$dir"; fi
    chmod 1777 "$dir/tmp" "$dir/var/tmp"
    printf 'root:x:0:0:root:/root:/bin/sh\n' > "$dir/etc/passwd"
    printf 'root:x:0:\n' > "$dir/etc/group"
    printf 'hosts: files dns\n' > "$dir/etc/nsswitch.conf"
    echo 'apptainer-rootless-check' > "$dir/proof-image"
}

# The option first shipped in 1.4. Check the actual builder so an older
# reference (or a vendor backport) gets a fair test with the same inputs.
build_sif() {
    local page
    page=$("$APP" help build) || die "Cannot read build options for $APP."
    [[ -n $page ]] || die "Empty build help for $APP."
    if grep -Eq '^[[:space:]]+(-., )?--mksquashfs-args([[:space:]=]|$)' <<<"$page"; then
        set -- "--mksquashfs-args=-processors 1 -comp gzip" "$@"
    else
        echo "Builder lacks --mksquashfs-args. Using site compression and CPU defaults." >&2
    fi
    "$APP" build "$@"
}

make_image() {
    verify_install
    [[ -z ${SIF:-} && ! -e $IMAGE ]] || die "This stage only creates a new image. Skip it for an existing SIF."
    command -v mksquashfs || die "Load squashfs-tools to create the proof image."
    local dir
    dir=$(mktemp -d "$WORK/rootfs.XXXXXXXX")
    (populate_rootfs "$dir" "${1:-}")
    build_sif --disable-cache --notest "$IMAGE" "$dir"
    "$APP" sif list "$IMAGE"
    sha256sum "$IMAGE" | tee "$IMAGE_MANIFEST"
}

# The launcher passes this digest as an argument, so a rank that loses
# exported settings cannot silently run a different, locally valid SIF.
image_checksum() {
    local record sha
    if [[ -n ${SIF:-} ]]; then
        [[ ${SIF_SHA256:-} =~ ^[0-9a-f]{64}$ ]] || die "Set SIF_SHA256 to the trusted image digest."
        printf '%s\n' "$SIF_SHA256"
        return
    fi
    [[ -r $IMAGE_MANIFEST ]] || die "Missing $IMAGE_MANIFEST. Check the shared WORK and image selection."
    record=$(cat "$IMAGE_MANIFEST")
    sha=${record%% *}
    [[ $sha =~ ^[0-9a-f]{64}$ && $record == "$sha  $IMAGE" ]] ||
        die "The saved checksum does not identify $IMAGE. Check the shared WORK path."
    printf '%s\n' "$sha"
}

verify_image() {
    local sha
    [[ $IMAGE == /* && -f $IMAGE ]] || die "Missing local SIF $IMAGE. Check WORK and image selection."
    sha=$(image_checksum) || die "Cannot identify the selected SIF."
    [[ -z ${1:-} || $1 == "$sha" ]] ||
        die "Rank SIF differs from launcher. Check shared WORK, PROOF_OPENSSL and MPI environment propagation."
    verify "$IMAGE" "$sha"
    printf 'selected_sif_sha256=%s\n' "$sha"
    if [[ -n ${SIF:-} && ${stage_name:-} != preflight && ${stage_name:-} != storage ]]; then
        "$APP" sif list "$IMAGE"
    fi
}

# The calling probe owns the cli array. Never change the site's configuration.
configure_exec() {
    local scratch=$1 config=''
    cli=("$APP")
    if [[ ${runtime_role:-user} == system ]]; then
        if [[ ${stage_name:-} != rpm-test || ${RPM_OVERLAY_MODE:-site} == site ]]; then echo "overlay_mode=site"; return; fi
        [[ $RPM_OVERLAY_MODE == driver ]] || die "Use RPM_OVERLAY_MODE=site or driver."
        local OVERLAY_MODE=driver
        config=$("$APP" buildcfg APPTAINER_CONF_FILE)
    fi
    printf 'overlay_mode=%s\n' "${OVERLAY_MODE:-auto}"
    case ${OVERLAY_MODE:-auto} in
        auto) ;;
        driver)
            command -v fuse-overlayfs || die "Load fuse-overlayfs for OVERLAY_MODE=driver."
            sed 's/^enable overlay = yes$/enable overlay = driver/' \
                "${config:-$PREFIX/etc/apptainer/apptainer.conf}" > "$scratch/driver.conf"
            grep -qx 'enable overlay = driver' "$scratch/driver.conf" || die "Unexpected overlay configuration."
            cli+=(--config "$scratch/driver.conf") ;;
        *) die "Use OVERLAY_MODE=auto or driver." ;;
    esac
}

# Trace the dependencies in the actual clean container environment, without
# forwarding LD_LIBRARY_PATH, binding host libraries or running the probe body.
linkage_check() {
    local file deps scratch
    local -a cli
    [[ $PROOF_OPENSSL == 1 ]] || die "Use linkage with a kit OpenSSL image."
    verify_install
    verify_image
    for file in "$APP" "$STARTER" "$WORK/fips-check"; do
        printf 'host_binary=%s\n' "$file"
        if command -v readelf >/dev/null; then
            LC_ALL=C readelf -d "$file" | awk '/NEEDED|RPATH|RUNPATH/ {print}'
        fi
        LC_ALL=C ldd "$file" | awk '/libxpmem|libXpm|not found/ {print}'
    done
    runtime_helpers
    scratch=$(mktemp -d "$WORK/linkage.XXXXXXXX")
    configure_exec "$scratch"
    echo "inside_image_loader=/usr/bin/proof-fips"
    # shellcheck disable=SC2016
    deps=$("${cli[@]}" exec --userns --no-home --no-mount cwd --cleanenv --pwd / "$IMAGE" /bin/sh -ec '
        test "$(cat /proof-image)" = apptainer-rootless-check
        test -x /usr/bin/proof-fips
        LC_ALL=C LD_TRACE_LOADED_OBJECTS=1 /usr/bin/proof-fips
    ') || die "Cannot inspect the in-image probe."
    printf '%s\n' "$deps"
    [[ $deps == *"=>"* ]] || die "No in-image loader trace returned."
    [[ $deps != *"not found"* ]] || die "Unresolved in-image dependency. See START-HERE.md under Cray XPMEM."
}

# The greeting and the identity check run in the SIF. No writable test bind,
# shell on the host as a fallback, reference runtime or network is needed.
hello_check() {
    local output scratch kind=built
    local -a cli
    verify_install
    verify_image
    runtime_helpers
    if [[ -n ${SIF:-} ]]; then kind=external; fi
    scratch=$(mktemp -d "$WORK/hello.XXXXXXXX")
    configure_exec "$scratch"
    printf 'hello_stage=exec image=%s\n' "$IMAGE"
    # shellcheck disable=SC2016
    output=$("${cli[@]}" exec --userns --no-home --no-mount cwd --cleanenv --pwd / "$IMAGE" /bin/sh -ec '
        uid=$(id -u)
        test "$uid" = "$1" && test "$uid" != 0 || exit 21
        if test "$2" = built; then test "$(cat /proof-image)" = apptainer-rootless-check; fi
        if test "$3" = 1; then
            /usr/bin/proof-fips
            echo "inside_image_fips_probe=passed"
        fi
        cat <<"COW"
 _______________________
< Hello from Apptainer! >
 -----------------------
        \   ^__^
         \  (oo)\_______
            (__)\       )\/\
                ||----w |
                ||     ||
COW
        printf "hello_uid=%s\n" "$uid"
    ' hello "$UID" "$kind" "$PROOF_OPENSSL") || {
        if [[ -n $output ]]; then printf '%s\n' "$output"; fi
        die "The container greeting failed. Review the first runtime error above."
    }
    printf '%s\n' "$output"
    grep -Fxq "hello_uid=$UID" <<<"$output" || die "No matching UID from the container."
    grep -Fxq '< Hello from Apptainer! >' <<<"$output" || die "Missing container greeting."
    if [[ $PROOF_OPENSSL == 1 ]]; then
        grep -Fxq 'inside_image_fips_probe=passed' <<<"$output" || die "Missing in-image FIPS probe result."
    fi
}

# This runs on the actual host for each rank. Leave scheduler and PMI variables
# intact for MPI, but isolate the standalone smoke test from inherited variables.
container_test() {
    local action=$1 nodes=${2:-0} scratch mark kind=built
    if [[ -n ${SIF:-} ]]; then kind=external; fi
    if [[ $kind == built && ${PROOF_OPENSSL:-0} == 1 ]]; then kind=openssl; fi
    local -a cli=("$APP") opts=(--userns --no-home --no-mount cwd --pwd /)
    printf 'runtime=%s executable=%s\n' "$runtime_role" "$APP"
    if [[ $runtime_role == user ]]; then verify_install; fi
    runtime_checks
    verify_image "${3:-}"
    scratch=$(mktemp -d "$WORK/bind.XXXXXXXX")
    configure_exec "$scratch"
    mark=${scratch##*/}
    echo "$mark" > "$scratch/input"
    opts+=(--bind "$scratch:/proof:rw")
    if [[ $action == python* ]]; then
        prepare_python "$action" "$scratch"
        opts+=(--cleanenv --bind "$CA_BUNDLE:/proof/ca.pem:ro")
    elif [[ $action == smoke ]]; then
        opts+=(--cleanenv)
    else
        sha256sum -c "$WORK/mpi.sha256"
        export APPTAINERENV_AP_MPI_TIMING=${AP_MPI_TIMING:-0}
        printf 'UCX_TLS=%s\n' "${UCX_TLS:-default}"
        opts+=(--bind "$WORK/mpi:/mpi:ro")
        if [[ $kind != external && -z ${MPI_BINDS:-}${MPI_LIBDIRS:-} ]]; then
            # Discover dependencies on the rank host. Avoid copying MPI libraries
            # into an image or replacing the image's loader and libc.
            local soname path deps
            deps=$(LC_ALL=C ldd "$WORK/mpi/proof" 2>&1) || {
                [[ $deps == *"not a dynamic executable"* ]] || die "$deps"
            }
            [[ $deps != *"not found"* ]] || die "Missing host MPI dependencies: $deps"
            mkdir "$scratch/lib"
            while read -r soname path; do
                [[ $soname == libc.so.* ]] && continue
                [[ $soname =~ ^[a-zA-Z0-9_+.-]+$ && -f $path && $path != *[,:]* ]] ||
                    die "Set MPI_BINDS and MPI_LIBDIRS for $soname at $path."
                touch "$scratch/lib/$soname"
                opts+=(--bind "$path:/proof/lib/$soname:ro")
            done < <(awk '$2=="=>" && $3 ~ /^\// {print $1, $3}' <<<"$deps")
            export APPTAINERENV_LD_LIBRARY_PATH=/proof/lib
        else
            if [[ -n ${MPI_BINDS:-} ]]; then opts+=(--bind "$MPI_BINDS"); fi
            if [[ -n ${MPI_LIBDIRS:-} ]]; then export APPTAINERENV_LD_LIBRARY_PATH=$MPI_LIBDIRS; fi
        fi
    fi
    # Pass host values as positional arguments, never as shell source.
    # shellcheck disable=SC2016
    "${cli[@]}" exec "${opts[@]}" "$IMAGE" /bin/sh -ec '
        uid=$(id -u)
        userns=$(readlink /proc/self/ns/user)
        mntns=$(readlink /proc/self/ns/mnt)
        printf "inside_uid=%s host_userns=%s inside_userns=%s host_mntns=%s inside_mntns=%s\n" \
            "$uid" "$2" "$userns" "$3" "$mntns"
        test "$uid" != 0 && test "$uid" = "$1" || exit 21
        test -n "$2" && test -n "$3" && test "$userns" != "$2" && test "$mntns" != "$3" || exit 22
        cat /proc/self/uid_map
        while read -r _ _ _ _ mountpoint _ remainder; do
            if test "$mountpoint" = /; then
                fs=${remainder#* - }
                case "$remainder" in "- "*) fs=${remainder#- };; esac
                echo "root_filesystem=${fs%% *}"
            fi
        done < /proc/self/mountinfo
        if test "$7" != external; then test "$(cat /proof-image)" = apptainer-rootless-check; fi
        if test "$7" = openssl; then
            /usr/bin/proof-fips
            echo "inside_image_fips_probe=passed"
        fi
        test "$(cat /proof/input)" = "$4"
        echo "$4" > /proof/output
        case "$5" in
            python|python-online) exec python3 -I -S /proof/python_check.py "$5" ;;
        esac
        if test "$5" = mpi; then exec /mpi/proof "$6" "$8"; fi
    ' check "$UID" "$(readlink /proc/self/ns/user)" "$(readlink /proc/self/ns/mnt)" \
        "$mark" "$action" "$nodes" "$kind" "$(hostname -s)"
    [[ $(cat "$scratch/output") == "$mark" ]] || die "Container did not return the bind challenge."
    echo "Writable bind round trip passed on $(hostname)"
    if [[ $action == python* ]]; then echo "Installed packages at $scratch/packages"; fi
}

smoke() {
    container_test smoke
}
