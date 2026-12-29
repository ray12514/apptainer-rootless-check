# shellcheck shell=bash
# Set the caller's package and expected values after checking the exact input.
rpm_candidate() {
    local manifest name arch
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
}

rpm_plan() (
    local package=${1:-} expected=${2:-}
    rpm_candidate
    echo "Local transaction test only. No dependencies are downloaded and no package is installed."
    rpm -U --test "$package" || die "Review missing dependencies, conflicts, policy or RPM database access with the administrator."
    echo "Local RPM test passed. Publisher trust, site approval and actual workload tests remain separate."
)

# Set the caller's installed_cli for both metadata inspection and execution.
# A separate RPM can be selected explicitly without replacing the site pin.
select_installed_rpm_cli() {
    local path choice hash record pinned_path pin=absent
    if [[ -n ${RPM_APPTAINER:-} ]]; then
        path=$RPM_APPTAINER
        choice=RPM_APPTAINER
    elif [[ -n ${SYSTEM_APPTAINER:-} ]]; then
        path=$SYSTEM_APPTAINER
        choice=SYSTEM_APPTAINER
    else
        path=$(type -P apptainer || :)
        choice=PATH
    fi
    [[ $path == /* && -f $path && -r $path ]] ||
        die "No readable installed CLI selected by $choice. Set RPM_APPTAINER to its absolute path."
    installed_cli=$(readlink -f "$path") || die "Cannot resolve $path."
    hash=$(digest "$installed_cli") || die "Cannot hash $installed_cli."
    if [[ -e $WORK/system.sha256 || -L $WORK/system.sha256 ]]; then
        [[ -f $WORK/system.sha256 ]] || die "Invalid system.sha256. Review the reference from ./check verify."
        record=$(cat "$WORK/system.sha256") || die "Cannot read system.sha256."
        [[ $record =~ ^[a-f0-9]{64}"  "/ && $record != *$'\n'* ]] ||
            die "Invalid system.sha256. Review the reference from ./check verify."
        pinned_path=${record#*"  "}
        if [[ $record == "$hash  $installed_cli" ]]; then
            pin=matched
        elif [[ $choice == RPM_APPTAINER && $pinned_path != "$installed_cli" ]]; then
            pin=separate-evaluation
        else
            pin=mismatch
        fi
    fi
    printf 'package_cli=installed path=%s selected_by=%s reference_pin=%s sha256=%s\n' "$installed_cli" "$choice" "$pin" "$hash"
    [[ $pin != mismatch ]] || die "The system Apptainer path or digest changed. Restore the verified module or start a fresh WORK."
}

# Inspect the actual binaries without invoking them. The reader's own Go
# release and defaults say nothing about the toolchain used by a packager.
rpm_fips_file() {
    local file=$1 role=$2 metadata header go_backend go_release fingerprint
    metadata=$(go version -m "$file") || die "Unable to inspect $role with go version -m."
    header=${metadata%%$'\n'*}
    header=${header#*: }
    go_release=${header%% X:*}
    case $go_release in
        go1.26.*" (Red Hat "*) go_backend=redhat-openssl ;;
        go1.27.*" (Red Hat "*) go_backend=redhat-native-auto ;;
        *)
            [[ $go_release =~ ^go1\.[0-9]+\.[0-9]+$ ]] || die "Review unrecognized $role compiler $go_release."
            go_backend=go-native ;;
    esac
    printf 'rpm_component=%s sha256=%s compiler=%s\n' "$role" "$(digest "$file")" "$go_release"
    check_metadata "$file"
    grep -Eq '^[[:space:]]*build[[:space:]]+GOOS=linux$' <<<"$metadata" || die "Unexpected target OS."
    grep -Eq '^[[:space:]]*build[[:space:]]+CGO_ENABLED=1$' <<<"$metadata" || die "Review cgo setting."
    fingerprint=$(awk '$1=="build" && $2 ~ /^(GOFIPS140|GOARCH|DefaultGODEBUG|GOEXPERIMENT)=/ {print $2}' <<<"$metadata" | LC_ALL=C sort)
    if [[ $role == cli ]]; then
        pair_id="$header $fingerprint"
    elif [[ "$header $fingerprint" != "$pair_id" ]]; then
        die "CLI and starter have different Go toolchains or build settings."
    fi
    printf 'rpm_profile=%s component=%s\n' "$go_backend" "$role"
}

rpm_fips() (
    local package=${1:-} expected=${2:-} pair_id='' dir rows path file role hash installed_cli=''
    local -a query
    echo "Static inspection only. No RPM code is executed. Runtime mode and approval are untested."
    command -v rpm >/dev/null || die "Select an RPM inspection host."
    if [[ $package == installed ]]; then
        select_installed_rpm_cli
        package=$(rpm -qf --qf '%{NAME}' "$installed_cli") || die "The selected executable is not RPM-owned."
        [[ $package == apptainer || $package == apptainer-site ]] || die "Review the executable's RPM owner."
        query=(-q "$package")
        rpm -q --qf 'installed_package=%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n' "$package"
    else
        rpm_candidate
        query=(-qp "$package")
        if ! command -v rpm2cpio >/dev/null || ! command -v cpio >/dev/null; then die "Load rpm2cpio and GNU cpio."; fi
    fi
    go_inspector
    [[ $(rpm "${query[@]}" --qf '%{FILEDIGESTALGO}') == 8 ]] || die "Expected SHA-256 file digests from one RPM."
    rows=$(rpm "${query[@]}" --qf '[%{FILENAMES}|%{FILEDIGESTS}\n]')
    dir=$(mktemp -d "$WORK/rpm-metadata.XXXXXXXX")
    trap 'rm -f -- "$dir/cli" "$dir/starter"; rmdir -- "$dir"' EXIT
    for role in cli starter; do
        if [[ $role == cli ]]; then
            path=$(awk -F'|' '$1 ~ /\/bin\/apptainer$/ {print $1}' <<<"$rows")
        else
            path=$(awk -F'|' '$1 ~ /\/apptainer\/bin\/starter$/ {print $1}' <<<"$rows")
        fi
        [[ $path =~ ^/[a-zA-Z0-9_./+-]+$ ]] || die "Expected one regular $role location in this package."
        hash=$(awk -F'|' -v path="$path" '$1==path {print $2}' <<<"$rows")
        [[ $hash =~ ^[0-9a-f]{64}$ ]] || die "Missing $role file digest."
        file=$dir/$role
        if [[ -n $installed_cli ]]; then
            [[ $role != cli || $installed_cli == "$path" ]] || die "Selected executable does not match the RPM path."
            cat "$path" > "$file"
        else
            rpm2cpio "$package" | cpio --quiet -i --to-stdout ".$path" > "$file"
        fi
        [[ $(digest "$file") == "$hash" ]] || die "$role content differs from RPM metadata."
        rpm_fips_file "$file" "$role"
    done
    if [[ -z $installed_cli ]]; then verify "$package" "$expected"; fi
    echo "rpm_metadata=MATCHED runtime=UNTESTED approval=UNTESTED"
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
