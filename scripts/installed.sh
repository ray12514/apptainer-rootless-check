# shellcheck shell=bash
# Exercise exactly the installed package, not the private installation.
installed_test() {
    # runtime_helpers and container_test consume the caller's role.
    # shellcheck disable=SC2034
    local APP=${RPM_APPTAINER:-} runtime_role=system package lib pkgfile digest_before
    local IMAGE=$IMAGE IMAGE_MANIFEST=$IMAGE_MANIFEST dir
    if [[ -z $APP ]]; then APP=$(type -P apptainer || :); fi
    [[ $APP == /* && -x $APP ]] || die "Set RPM_APPTAINER to the installed CLI's absolute path."
    APP=$(readlink -f "$APP")
    package=$(rpm -qf --qf '%{NAME}' "$APP") || die "No owning RPM for $APP."
    printf 'installed_package=%s cli=%s\n' "$(rpm -q "$package")" "$APP"
    rpm -q --qf 'vendor=%{VENDOR} arch=%{ARCH} source=%{SOURCERPM}\n' "$package"
    rpm -V --noscripts "$package" || die "Installed files differ from RPM metadata. Review the changes."
    "$APP" version
    "$APP" buildcfg
    lib=$("$APP" buildcfg LIBEXECDIR)
    pkgfile=$lib/apptainer/bin/starter
    [[ -x $pkgfile && ! -e $pkgfile-suid && $("$APP" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] ||
        die "Need a non-setuid RPM without a privileged starter."
    [[ $(rpm -qf --qf '%{NAME}' "$pkgfile") == "$package" ]] || die "Unexpected owner of starter."
    for pkgfile in "$APP" "$lib/apptainer/bin/starter"; do
        [[ ! -u $pkgfile && ! -g $pkgfile ]] || die "Unexpected set-ID mode."
        if command -v getcap >/dev/null; then
            [[ -z $(getcap "$pkgfile") ]] || die "Unexpected file capabilities."
        else echo "NOTICE getcap unavailable. File capabilities not checked."; fi
    done
    digest_before=$(sha256sum "$APP" "$lib/apptainer/bin/starter")
    printf '%s\n' "$digest_before"
    if [[ ! -e $IMAGE && -z ${SIF:-} && ! -e $IMAGE_MANIFEST && $PROOF_OPENSSL == 0 ]]; then
        dir=$(mktemp -d "$WORK/rpm-test.XXXXXXXX")
        IMAGE=$dir/first.sif
        IMAGE_MANIFEST=$dir/first.sha256
        mkdir "$dir/rootfs"
        (populate_rootfs "$dir/rootfs")
        "$APP" build --disable-cache --notest --mksquashfs-args='-processors 1 -comp gzip' "$IMAGE" "$dir/rootfs"
        sha256sum "$IMAGE" | tee "$IMAGE_MANIFEST"
    fi
    container_test smoke
    [[ $(sha256sum "$APP" "$lib/apptainer/bin/starter") == "$digest_before" ]] || die "Installed binary changed."
}
