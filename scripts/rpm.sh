# shellcheck shell=bash
rpm_plan() (
    local package=${1:-} expected=${2:-} manifest name arch
    local -a builds
    command -v rpm >/dev/null || die "Load the native RPM tools."
    if [[ -z $package && -z $expected ]]; then
        shopt -s nullglob
        builds=("$WORK"/rpm.*/RPMS/*/apptainer-site-*.rpm)
        [[ ${#builds[@]} == 1 ]] || die "Specify one binary RPM by absolute path and trusted SHA-256. See ADMIN.md."
        package=${builds[0]}
        manifest=${package%/RPMS/*}/packages.sha256
        [[ -f $manifest ]] || die "No completed build audit. Check the RPM build log."
        expected=$(awk -v file="$package" '$2==file {print $1}' "$manifest")
    fi
    [[ $package == /*.rpm && $package != *.src.rpm && $expected =~ ^[a-f0-9]{64}$ ]] ||
        die "Specify an absolute binary RPM path and trusted lowercase SHA-256."
    verify "$package" "$expected"
    rpm -K "$package"
    name=$(rpm -qp --qf '%{NAME}' "$package")
    arch=$(rpm -qp --qf '%{ARCH}' "$package")
    [[ $name == apptainer || $name == apptainer-site ]] || die "Expected an Apptainer RPM."
    [[ $arch == "$(uname -m)" ]] || die "Expected a native binary RPM."
    rpm -qp --qf 'planned_package=%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' "$package"
    echo "Local transaction test only. No dependencies are downloaded and no package is installed."
    rpm -U --test "$package" || die "Review missing dependencies, conflicts, policy or RPM database access with the administrator."
    echo "Local RPM test passed. Publisher trust, site approval and actual workload tests remain separate."
)

build_rpm() {
    local cmd top
    for cmd in rpmbuild rpm rpm2cpio cpio gcc pkg-config; do
        command -v "$cmd" || die "RPM evaluation requires $cmd on a prepared RPM build host."
    done
    verify "$ROOT/dist/$ARCHIVE" "$SOURCE_SHA"
    top=$(mktemp -d "$WORK/rpm.XXXXXXXX")
    printf 'rpm_workspace=%s\n' "$top"
    mkdir -p "$top"/{SOURCES,SPECS,BUILD,BUILDROOT,RPMS,SRPMS,tmp,payload}
    cp "$ROOT/dist/$ARCHIVE" "$top/SOURCES/"
    cp "$ROOT/scripts/apptainer-site.spec" "$top/SPECS/"
    verify "$top/SOURCES/$ARCHIVE" "$SOURCE_SHA"
    prepare_go
    probe_fips "$top/fips-check"
    export GIT_CEILING_DIRECTORIES=$top
    rpmbuild --define "_topdir $top" --define "_tmppath $top/tmp" -ba "$top/SPECS/apptainer-site.spec"
    audit_built_rpm "$top"
}

audit_built_rpm() {
    local top=$1 file candidate modes config prefix=/opt/apptainer-site/$VERSION
    local -a rpms
    shopt -s nullglob
    rpms=("$top"/RPMS/*/*.rpm)
    [[ ${#rpms[@]} == 1 ]] || die "Expected exactly one binary RPM."
    candidate=${rpms[0]}
    [[ $(rpm -qp --qf '%{NAME}-%{VERSION}' "$candidate") == "apptainer-site-$VERSION" ]] ||
        die "Unexpected name or version."
    modes=$top/files.txt
    rpm -qp --qf '[%{FILEMODES:perms} %{FILECAPS} %{FILENAMES}\n]' "$candidate" | tee "$modes"
    if grep -Eq '^...[sS]|^......[sS]|/starter-suid$' "$modes" ||
       ! awk '$2!="(none)" && $2 !~ /^\// {exit 1}' "$modes"; then
        die "Privileged file, file capabilities or unexpected file metadata in RPM."
    fi
    rpm -qp --requires "$candidate" | tee "$top/requires.txt"
    rpm -qp --scripts "$candidate" > "$top/scripts.txt"
    [[ ! -s $top/scripts.txt ]] || die "Review unexpected installation scriptlets."
    (cd "$top/payload" && rpm2cpio "$candidate" | cpio -idm --no-absolute-filenames)
    for file in "$top/payload$prefix/bin/apptainer" "$top/payload$prefix/libexec/apptainer/bin/starter"; do
        [[ -x $file ]] || die "Missing CLI or starter in RPM."
        check_metadata "$file"
        sha256sum "$file"
    done
    file=$top/payload$prefix/bin/apptainer
    config=$top/payload/etc/opt/apptainer-site/$VERSION/apptainer/apptainer.conf
    [[ -s $config && $("$file" --config "$config" buildcfg APPTAINER_SUID_INSTALL) == 0 &&
        $("$file" --config "$config" version) == "$VERSION" ]] ||
        die "RPM CLI failed the version or non-setuid check."
    sha256sum "$candidate" "$top"/SRPMS/*.rpm | tee "$top/packages.sha256"
    printf 'rpm_candidate=%s\nUnsigned evaluation package only. No installation or site approval performed.\n' "$candidate"
}
