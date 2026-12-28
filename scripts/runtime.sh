# shellcheck shell=bash
runtime_checks() {
    local bad=0 libexec
    if [[ -f $WORK/squashfuse.sha256 && ${runtime_role:-user} == user ]]; then
        sha256sum -c "$WORK/squashfuse.sha256"
        if [[ $PATH != "$WORK/squashfuse/bin:"* ]]; then export PATH=$WORK/squashfuse/bin:$PATH; fi
    elif [[ ${runtime_role:-user} == system ]]; then
        libexec=$("$APP" buildcfg LIBEXECDIR)
        if [[ -d $libexec/apptainer/bin ]]; then export PATH=$libexec/apptainer/bin:$PATH; fi
    fi
    if unshare -Ur -m true; then echo "User and mount namespace probe passed"
    else echo "Cannot create a root-mapped user and mount namespace here"; bad=1; fi
    if [[ -c /dev/fuse ]] && (exec 3<>/dev/fuse); then echo "Opened /dev/fuse"
    else echo "Cannot open /dev/fuse for the SIF mount test"; bad=1; fi
    if ! command -v squashfuse_ll && ! command -v squashfuse; then
        echo "Load squashfuse_ll or squashfuse for direct SIF mounting"; bad=1
    fi
    if ! grep -qw overlay /proc/filesystems && ! command -v fuse-overlayfs; then
        echo "NOTICE No visible overlay driver. Missing bind destinations may fail."
    fi
    if [[ ${runtime_role:-user} == user && ${OVERLAY_MODE:-auto} == driver ]] && ! command -v fuse-overlayfs; then
        echo "Load fuse-overlayfs to use OVERLAY_MODE=driver"; bad=1
    fi
    (( bad == 0 )) || die "Runtime prerequisites missing on $(hostname). Check site policy and modules."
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
    install -D -m 755 "$file" "$dest$file"
    while read -r lib; do
        install -D -m 755 "$lib" "$dest$lib"
    done < <(awk '$2=="=>" && $3 ~ /^\// {print $3} $1 ~ /^\// {print $1}' <<<"$deps")
}

populate_rootfs() {
    local dir=$1 cmd
    # Image contents must be traversable after SquashFS maps their owners.
    # WORK remains private, including the new image and its source tree.
    umask 022
    chmod 755 "$dir"
    mkdir -p "$dir"/{etc,proc,sys,dev,tmp,home,proof,mpi,run,var/tmp,usr/bin,bin}
    for cmd in /bin/sh /usr/bin/id /usr/bin/readlink /usr/bin/cat; do
        copy_binary "$cmd" "$dir"
    done
    if [[ ${2:-} == python ]]; then pack_python "$dir"; fi
    chmod 1777 "$dir/tmp" "$dir/var/tmp"
    printf 'root:x:0:0:root:/root:/bin/sh\n' > "$dir/etc/passwd"
    printf 'root:x:0:\n' > "$dir/etc/group"
    printf 'hosts: files dns\n' > "$dir/etc/nsswitch.conf"
    echo 'apptainer-rootless-check' > "$dir/proof-image"
}

make_image() {
    verify_install
    [[ -z ${SIF:-} && ! -e $IMAGE ]] || die "This stage only creates a new image. Skip it for an existing SIF."
    command -v mksquashfs || die "Load squashfs-tools to create the proof image."
    local dir
    dir=$(mktemp -d "$WORK/rootfs.XXXXXXXX")
    (populate_rootfs "$dir" "${1:-}")
    "$APP" build --disable-cache --notest --mksquashfs-args='-processors 1 -comp gzip' "$IMAGE" "$dir"
    "$APP" sif list "$IMAGE"
    sha256sum "$IMAGE" | tee "$IMAGE_MANIFEST"
}

verify_image() {
    [[ $IMAGE == /* && -f $IMAGE ]] || die "Build the proof image or set SIF to an absolute local SIF path."
    if [[ -z ${SIF:-} ]]; then
        sha256sum -c "$IMAGE_MANIFEST"
        cat "$IMAGE_MANIFEST"
    else
        [[ ${SIF_SHA256:-} =~ ^[0-9a-f]{64}$ ]] || die "Set SIF_SHA256 to the trusted image digest."
        verify "$IMAGE" "$SIF_SHA256"
        # A standalone preflight has no Apptainer binary yet.
        if [[ ${stage_name:-} != preflight ]]; then "$APP" sif list "$IMAGE"; fi
    fi
}

# The calling probe owns the cli array. Never change the site's configuration.
configure_exec() {
    local scratch=$1
    cli=("$APP")
    if [[ ${runtime_role:-user} == system ]]; then echo "overlay_mode=site"; return; fi
    printf 'overlay_mode=%s\n' "${OVERLAY_MODE:-auto}"
    case ${OVERLAY_MODE:-auto} in
        auto) ;;
        driver)
            command -v fuse-overlayfs || die "Load fuse-overlayfs for OVERLAY_MODE=driver."
            sed 's/^enable overlay = yes$/enable overlay = driver/' \
                "$PREFIX/etc/apptainer/apptainer.conf" > "$scratch/driver.conf"
            grep -qx 'enable overlay = driver' "$scratch/driver.conf" || die "Unexpected overlay configuration."
            cli+=(--config "$scratch/driver.conf") ;;
        *) die "Use OVERLAY_MODE=auto or driver." ;;
    esac
}

# This runs on the actual host for each rank. Leave scheduler and PMI variables
# intact for MPI, but isolate the standalone smoke test from inherited variables.
container_test() {
    local action=$1 nodes=${2:-0} scratch mark kind=built
    if [[ -n ${SIF:-} ]]; then kind=external; fi
    local -a cli=("$APP") opts=(--userns --no-home --no-mount cwd --pwd /)
    printf 'runtime=%s executable=%s\n' "$runtime_role" "$APP"
    if [[ $runtime_role == user ]]; then verify_install; fi
    runtime_checks
    verify_image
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
        printf 'UCX_TLS=%s\n' "${UCX_TLS:-default}"
        opts+=(--bind "$WORK/mpi:/mpi:ro")
        if [[ $kind == built && -z ${MPI_BINDS:-}${MPI_LIBDIRS:-} ]]; then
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
        if test "$7" = built; then test "$(cat /proof-image)" = apptainer-rootless-check; fi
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
