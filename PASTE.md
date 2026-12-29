# Copy the kit into Bash

Use the **copy button** on the one block below. Paste into Bash in a writable, executable project directory. Press Enter if needed. If the paste stops halfway, press Ctrl+C and use the download or transfer option in [START-HERE.md](START-HERE.md).

This writes the scripts, source files and job templates into a **new** `apptainer-rootless-check` directory. It checks the files and stops. It never downloads dependencies, builds software, changes shell settings in your login session or submits jobs. The large source archives still need an approved download or transfer.

After `PASS setup` run `cd apptainer-rootless-check && ./check fetch` to download and verify the source, then go to [START-HERE.md, Step 2](START-HERE.md#2-load-your-site-environment). [Generator](tools/make_paste.py)

```bash
bash <<'END_APPTAINER_KIT'
set -euo pipefail
umask 077
mkdir apptainer-rootless-check
cd apptainer-rootless-check
mkdir scripts src jobs dist
cat > '.gitignore' <<'END_FILE'
/dist/
/work/
*.log
*.out
*.err
*.sif
*.tar.gz
*.o[0-9]*
*.e[0-9]*
.DS_Store

/site.local.sh
/ap-build.[oe]*
/ap-one.[oe]*
/ap-two.[oe]*
/ap-local.[oe]*
*.rpm

*.pem
*.crt
*.cer
*.key
*.p12
__pycache__/

/site-cases.local
/site-tests/
END_FILE
cat > 'check' <<'END_FILE'
#!/usr/bin/env bash
set -euo pipefail
umask 077
ROOT=$(cd "$(dirname "$0")" && pwd -P)
cd "$ROOT"
die() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
# shellcheck source=scripts/release.sh
source "$ROOT/scripts/release.sh"
case ${1:-help} in
    help|-h|--help)
        cat <<'HELP'
./check fetch [--go] [--python] [--squashfuse] [--seccomp]   Stage verified inputs
./check seccomp        Build private libseccomp headers and a static library
./check squashfuse     Build a private SquashFUSE helper if needed
./check fips           Check the host and run just the Go FIPS probe
./check verify         Verify host, build prerequisites and reference Apptainer
./check can-build      Check source build tools and FIPS without a runtime or reference
./check hello          Run a small cow greeting inside the user build's existing SIF
./check login          Run one smoke check per runtime on an existing SIF, no MPI
./check test [1|2]     Compare both runtimes, optionally with MPI in an allocation
./check host           Check runtime prerequisites only, without compiling
./check storage        Show filesystem flags and check the selected SIF if present
./check linkage        Compare host and in-image OpenSSL probe libraries
./check preflight      Check build and runtime prerequisites on this host
./check version        Compare the private installation with the pinned release
./check build          Build Apptainer offline and audit the installation
./check build --recover  Preserve and rebuild a failed kit Git version install
./check image          Create a small SIF from local tools, offline
./check python-image   Build a separate offline SIF with local Python 3.10+
./check python         Install and import a pinned package inside a SIF, offline
./check python-online  Repeat using HTTPS and the approved CA bundle
./check smoke          Check SIF execution, user namespaces and a writable bind
./check mpi-build      Compile the MPI proof with MPICC (default mpicc)
./check mpi 1|2        Run two ranks inside a one- or two-node allocation
./check status         Latest results and a private site summary for the selected SIF
./check report         Full history, including earlier attempts and old images
./check rpm            Build and inspect a non-setuid evaluation RPM, no installation
./check rpm-test       Verify a system RPM and exercise it as an ordinary user
./check stage-images   Download Rocky 9, AlmaLinux 9 and Ubuntu 24.04 inputs
./check matrix         Build and cross-run the staged inputs offline
./check python-build   Test offline Python installs at runtime and in a recipe
./check feature        Test a 1.6 feature by recovering a file from a tar data SIF
See README.md for site configuration, FIPS scope and scheduler examples.
HELP
        exit ;;
    fetch) shift; stage "$@"; exit ;;
    login|hello|fips|version|storage|linkage|status|rpm|rpm-test|can-build|matrix|stage-images|python-build|feature) [[ $# == 1 ]] || die "Usage: ./check $1" ;;
    build) [[ $# == 1 || ( $# == 2 && $2 == --recover ) ]] || die "Usage: ./check build [--recover]" ;;
    seccomp|squashfuse|verify|test|host|preflight|image|python-image|python|python-online|smoke|mpi-build|mpi|rank|report) ;;
    *) die "Unknown command. See ./check help" ;;
esac

WORK=${WORK:-$ROOT/work}
[[ $WORK =~ ^/[a-zA-Z0-9_./+-]+$ ]] || die "Use an absolute WORK path without whitespace or shell metacharacters."
if [[ $1 == report ]]; then exec bash "$ROOT/scripts/report.sh" "$WORK"; fi
[[ $(uname -s) == Linux ]] || die "Run this stage as a regular user on Linux."
[[ $EUID != 0 && $UID == "$EUID" ]] || die "A non-root user with matching real and effective UID is required."
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd -P)
[[ -O $WORK && $WORK =~ ^/[a-zA-Z0-9_./+-]+$ ]] || die "Choose a private work directory you own."
[[ $(stat -c %a "$WORK") =~ ^[02]?700$ ]] || die "WORK must be private (mode 700). Choose a new path or fix its permissions."
PREFIX=$WORK/install
APP=$PREFIX/bin/apptainer
STARTER=$PREFIX/libexec/apptainer/bin/starter
PROOF_OPENSSL=${PROOF_OPENSSL:-0}
[[ $PROOF_OPENSSL =~ ^[01]$ ]] || die "PROOF_OPENSSL must be 0 or 1."
export PROOF_OPENSSL
suffix=
if [[ $PROOF_OPENSSL == 1 ]]; then
    [[ -z ${SIF:-} ]] || die "Choose either the kit's OpenSSL proof or an external SIF."
    suffix=-openssl
fi
PROOF_GCC=${PROOF_GCC:-0}
[[ $PROOF_GCC =~ ^[01]$ ]] || die "PROOF_GCC must be 0 or 1."
if [[ $PROOF_GCC == 1 ]]; then
    [[ $PROOF_OPENSSL == 1 ]] || die "PROOF_GCC requires PROOF_OPENSSL=1."
    suffix=-openssl-gcc
fi
export PROOF_GCC
IMAGE=${SIF:-$WORK/proof$suffix.sif}
IMAGE_MANIFEST=$WORK/proof$suffix.sha256
PYTHON_IMAGE=${SIF:-$WORK/python$suffix.sif}
PYTHON_MANIFEST=$WORK/python$suffix.sha256
if [[ $1 == python* ]]; then
    IMAGE=$PYTHON_IMAGE
    IMAGE_MANIFEST=$PYTHON_MANIFEST
fi
REQUIRE_HOST_FIPS=${REQUIRE_HOST_FIPS:-1}
[[ $REQUIRE_HOST_FIPS =~ ^[01]$ ]] || die "REQUIRE_HOST_FIPS must be 0 or 1."
export WORK REQUIRE_HOST_FIPS
mkdir -p "$WORK/logs"
# shellcheck source=scripts/build.sh
source "$ROOT/scripts/build.sh"
# shellcheck source=scripts/runtime.sh
source "$ROOT/scripts/runtime.sh"
# shellcheck source=scripts/python.sh
source "$ROOT/scripts/python.sh"

# shellcheck source=scripts/mpi.sh
source "$ROOT/scripts/mpi.sh"

# shellcheck source=scripts/compare.sh
source "$ROOT/scripts/compare.sh"
# shellcheck source=scripts/rpm.sh
source "$ROOT/scripts/rpm.sh"
source "$ROOT/scripts/installed.sh"
source "$ROOT/scripts/workloads.sh"
runtime_role=user

if [[ $1 == status ]]; then
    selected=
    if [[ -f $IMAGE || -e $IMAGE_MANIFEST || -n ${SIF:-} ]]; then
        selected=$(image_checksum)
        verify "$IMAGE" "$selected"
    fi
    exec python3 -I -S "$ROOT/src/status.py" "$WORK" "$IMAGE" "$selected" "${COMPARE_SYSTEM:-1}"
fi

main() {
    printf 'stage=%s host=%s uid=%s utc=%s\n' "$stage_name" "$(hostname)" "$UID" "$(date -u +%FT%TZ)"
    printf 'slurm_job=%s pbs_job=%s\n' "${SLURM_JOB_ID:-none}" "${PBS_JOBID:-none}"
    uname -srmo
    grep -E '^(ID|VERSION_ID|PRETTY_NAME)=' /etc/os-release || :
    grep -E '^(CapEff|NoNewPrivs):' /proc/self/status || :
    case $1 in
        host|verify|image|python-image|login|test|rank|storage) storage_info ;;
    esac
    if [[ $1 == storage ]]; then
        echo "Storage inventory only. Host policy and execution are untested."
        if [[ -f $IMAGE || -n ${SIF:-} || -e $IMAGE_MANIFEST ]]; then verify_image
        else printf 'No image yet at %s\n' "$IMAGE"; fi
        return
    fi
    case $stage_name in
        seccomp|squashfuse|fips|preflight|verify|build|mpi-build|image|python-image|test|hello|linkage|login|smoke|rpm|rpm-test|can-build|matrix|stage-images|python-build|feature)
            prepare_build_tmp ;;
    esac
    if [[ $1 == preflight || $1 == verify || $1 == host ]]; then inventory; fi
    host_policy
    case $1 in
        seccomp) build_seccomp ;;
        squashfuse) build_squashfuse ;;
        host) runtime_checks ;;
        fips) prepare_go; probe_fips "$WORK/preflight-check" ;;
        preflight|verify)
            if [[ $1 == verify ]]; then resolve_system; fi
            runtime_checks
            if [[ -z ${SIF:-} ]]; then
                command -v mksquashfs || die "Load squashfs-tools for the proof SIF."
            else
                if [[ $1 == verify ]]; then APP=$SYSTEM_BIN verify_image; else verify_image; fi
            fi
            if [[ $1 == verify && -n ${SITE_CASES:-} ]]; then site_cases verify; fi
            if [[ ${RUN_PYTHON:-0} == 1 ]]; then
                select_ca
                verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
                verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
                if [[ -z ${SIF:-} ]]; then
                    python3 -I -S -c 'import sys, ssl, sysconfig
if sys.version_info < (3, 10) or sys.implementation.name != "cpython":
    raise SystemExit("Load CPython 3.10+ for the Python image.")
print(sys.version, ssl.OPENSSL_VERSION)'
                fi
            fi
            build_checks "$WORK/preflight-check"
            if [[ $1 == verify ]]; then record_system; fi ;;
        hello) hello_check ;;
        linkage) linkage_check ;;
        login) login_check ;;
        test) compare_runtimes "${2:-0}" ;;
        version) audit_install ;;
        rpm) build_rpm ;;
        rpm-test) installed_test ;;
        stage-images) stage_images ;;
        matrix|python-build|feature) extra_workloads "$1" ;;
        can-build)
            printf 'existing_apptainer=%s (not required)\n' "$(type -P apptainer || echo absent)"
            build_checks "$WORK/preflight-check" ;;
        build) build_install "${2:-}" ;;
        image) make_image ;;
        python-image) make_image python ;;
        python|python-online) container_test "$1" ;;
        smoke) smoke ;;
        mpi-build) mpi_build ;;
        rank)
            [[ ${4:-} =~ ^[0-9a-f]{64}$ ]] || die "Missing launcher SIF digest."
            if [[ ${3:-user} == system ]]; then
                check_system
                runtime_role=system
                APP=$SYSTEM_BIN
            fi
            container_test mpi "$2" "$4" ;;
        mpi) mpi_run "${2:-}" ;;
    esac
}
stage_name=$1
if [[ $1 == test && $# -gt 1 ]]; then
    [[ $# == 2 && $2 =~ ^[12]$ ]] || die "Usage: ./check test [1|2]"
    stage_name=test-$2
fi
if [[ $1 == mpi || $1 == rank ]]; then
    [[ ${2:-} =~ ^[12]$ ]] || die "Usage: ./check mpi 1|2"
    stage_name=$1-$2
fi
log=$(mktemp "$WORK/logs/$(date -u +%Y%m%dT%H%M%SZ)-$stage_name-XXXXXXXX")
printf 'Evidence %s\n' "$log"
# A foreground pipeline preserves both failure status and a complete transcript.
finish_log() {
    local rc=$?
    if ((rc)); then printf "FAIL %s (exit %s)\n" "$stage_name" "$rc" | tee -a "$log" >&2; fi
}
trap finish_log EXIT
main "$@" 2>&1 | tee "$log"
printf 'PASS %s\n' "$stage_name" | tee -a "$log"
END_FILE
cat > 'submit' <<'END_FILE'
#!/usr/bin/env bash
# A caller submits only the named job(s). The scheduler owns allocation and release.
set -euo pipefail
cd "$(dirname "$0")"
usage() {
    echo "Usage: ./submit [--dry-run] slurm|pbs local|one|two|both|images|python|feature [scheduler options...]"
    echo "both submits one and two, with an afterok dependency. local runs the full non-MPI comparison."
}
dry=0
if [[ ${1:-} == --dry-run ]]; then dry=1; shift; fi
if [[ ${1:-} == --help ]]; then usage; exit; fi
[[ $# -ge 2 && $1 =~ ^(slurm|pbs)$ && $2 =~ ^(local|one|two|both|images|python|feature)$ ]] || { usage >&2; exit 2; }
scheduler=$1
request=$2
shift 2
extra=("$@")
submit_job() {
    local task=$1 dependency=${2:-} file=$1 result
    local -a command
    if [[ $task != one && $task != two ]]; then file=compute; fi
    if [[ $scheduler == slurm ]]; then
        command=(sbatch --parsable)
        if (( ${#extra[@]} )); then command+=("${extra[@]}"); fi
        if [[ -n $dependency ]]; then command+=("--dependency=afterok:$dependency" --kill-on-invalid-dep=yes); fi
        if [[ $file == compute ]]; then command+=("--export=ALL,AP_CHECK_TASK=$task"); fi
    else
        command=(qsub)
        if (( ${#extra[@]} )); then command+=("${extra[@]}"); fi
        if [[ -n $dependency ]]; then command+=(-W "depend=afterok:$dependency"); fi
        if [[ $file == compute ]]; then command+=(-v "AP_CHECK_TASK=$task"); fi
    fi
    command+=("jobs/$file.$scheduler")
    printf '%q ' "${command[@]}"; printf '\n'
    if ((dry)); then submitted=12345; return; fi
    unset AP_CHECK_TASK
    result=$("${command[@]}")
    printf 'Scheduler response for %s: %s\n' "$task" "$result"
    submitted=${result%%;*}
    if [[ $scheduler == slurm ]]; then
        [[ $submitted =~ ^[0-9]+$ ]] || { echo "Unexpected Slurm ID. Check squeue before resubmitting." >&2; exit 1; }
    else
        [[ $submitted =~ ^[0-9]+([.][a-zA-Z0-9._-]+)?$ ]] || { echo "Unexpected PBS ID. Check qstat before resubmitting." >&2; exit 1; }
    fi
}
if [[ $request == both ]]; then
    submit_job one
    submit_job two "$submitted"
else
    submit_job "$request"
fi
if ((dry)); then echo "Preview only. 12345 is a sample ID."
else echo "Submission is not a test result. Check the scheduler and run ./check status after completion."; fi
END_FILE
cat > 'site.example.sh' <<'END_FILE'
# shellcheck shell=bash
# Copy to site.local.sh. Use this same configuration on the login node and in jobs.
# Put the kit and WORK on shared, executable storage. Pick a new WORK per build.
# export WORK=/shared/scratch/$USER/apptainer-validation-01
# Login builds automatically use the site's exported WORKDIR for scratch.
# Optional override for all builds, including Slurm and PBS jobs.
# export BUILD_TMPDIR=/path/to/existing/executable/scratch
export REQUIRE_HOST_FIPS=1
export JOBS=2

# Load site modules, or enable the optional staged Linux amd64 Go toolchain.
# module load go/1.26.12 squashfs-tools squashfuse
# export USE_STAGED_GO=1

# EL9 only, for the separate proof-openssl.sif. See START-HERE.md.
# export PROOF_OPENSSL=1
# Only for a separate EL9 proof without the Cray XPMEM dependency.
# Requires PROOF_OPENSSL=1. See START-HERE.md under Cray XPMEM.
# export PROOF_GCC=1

# Optional user-space overlay driver when the kernel overlay path fails.
# export OVERLAY_MODE=driver
# To include offline Python in the comparisons, stage wheels first.
# export RUN_PYTHON=1
# Optional single-UID retry only for ./check python-build. See FLEET.md.
# export PYTHON_SINGLE_UID=1
# Use your approved combined public CA bundle or leave unset for host detection.
# export CA_BUNDLE=/shared/site/ca-bundle.pem

# Match the site MPI compiler, runtime libraries, process manager and launcher.
# module load <site-mpi>
# export MPICC=cc
# export MPI_BINDS=/opt/mpi:/opt/mpi:ro,/opt/fabric:/opt/fabric:ro
# export MPI_LIBDIRS=/opt/mpi/lib:/opt/fabric/lib
# export SRUN_MPI=pmix
# export MPI_LAUNCHER="mpiexec -n 2"
# To use your site's approved SIF instead of creating the minimal test image:
# export SIF=/shared/images/site.sif
# export SIF_SHA256=<trusted-lowercase-sha256>

# Comparison mode. Use the same module on login, build and compute nodes.
# export SYSTEM_APPTAINER=/usr/bin/apptainer
# export SITE_CASES=/absolute/path/to/site-cases.local
# Set to 0 for the original standalone scheduler jobs without a reference.
export COMPARE_SYSTEM=1
END_FILE
cat > 'site-cases.example' <<'END_FILE'
# Copy to site-cases.local. Use the actual SHA-256 of each approved SIF.
# label|sha256|absolute SIF path|optional absolute assertion script|optional mode
# analysis|<sha256>|/shared/images/analysis.sif|/shared/tests/analysis.sh
# gpu|<sha256>|/shared/images/accelerated.sif|/shared/tests/check-devices.sh|nv
# solver|<sha256>|/shared/images/solver.sif
END_FILE
cat > 'scripts/rpm.sh' <<'END_FILE'
# shellcheck shell=bash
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
END_FILE
cat > 'scripts/installed.sh' <<'END_FILE'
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
END_FILE
cat > 'scripts/apptainer-site.spec' <<'END_FILE'
# Site evaluation recipe. Build through ./check rpm for toolchain and payload checks.
%global debug_package %{nil}
%global _build_id_links none
%define dest /opt/apptainer-site/%{version}
%define cfg /etc/opt/apptainer-site/%{version}
%define state /var/opt/apptainer-site/%{version}
Name: apptainer-site
Version: 1.6.1
Release: 1%{?dist}
Summary: Non-setuid Apptainer for site evaluation
License: Apache-2.0 AND BSD-2-Clause AND BSD-3-Clause AND BSD-3-Clause-LBNL AND ISC AND MIT AND MPL-2.0 AND Unlicense
URL: https://apptainer.org
Source0: apptainer-%{version}.tar.gz
BuildRequires: gcc
BuildRequires: make
BuildRequires: libseccomp-devel
BuildRequires: pkgconfig
Requires: squashfs-tools
Requires: squashfuse

%description
Parallel installation for site testing. Uses the site's FUSE and SquashFS tools.
The administrator controls activation through PATH or a module.

%prep
%setup -q -n apptainer-%{version}

%build
test "$GOFIPS140" = v1.0.0
export GOPROXY=off GOTOOLCHAIN=local GOWORK=off
export GIT_CEILING_DIRECTORIES="$(dirname "$PWD")"
export GOFLAGS="$GOFLAGS -buildvcs=false"
./mconfig --without-suid -V %{version} --prefix=%{dest} \
    --sysconfdir=%{cfg} --localstatedir=%{state} --sharedstatedir=%{state}
make -C builddir -j${GOMAXPROCS:-2}

%install
make -C builddir DESTDIR="%{buildroot}" install

%files
%{dest}
%dir %{cfg}
%config(noreplace) %{cfg}/apptainer
%{state}
%license LICENSE.md LICENSE_DEPENDENCIES.md LICENSE_THIRD_PARTY.md
END_FILE
cat > 'scripts/workloads.sh' <<'END_FILE'
# shellcheck shell=bash
# Fetch once on a connected host. The comparison never needs registry access.
stage_images() {
    local label uri temp dir file kind runtime
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; runtime=$SYSTEM_BIN
    else verify_install; runtime=$APP; fi
    kind=${BASE_FORMAT:-auto}
    if [[ $kind == auto ]]; then
        if command -v skopeo >/dev/null; then kind=archive; else kind=sif; fi
    fi
    [[ $kind == archive || $kind == sif ]] || die "Use BASE_FORMAT=archive or sif."
    mkdir -p "$WORK/bases"
    for label in rocky alma ubuntu; do
        case $label in
            rocky) uri=${ROCKY_URI:-docker://docker.io/library/rockylinux:9} ;;
            alma) uri=${ALMA_URI:-docker://docker.io/library/almalinux:9} ;;
            ubuntu) uri=${UBUNTU_URI:-docker://docker.io/library/ubuntu:24.04} ;;
        esac
        [[ $uri =~ ^docker://[a-zA-Z0-9._:/-]+(@sha256:[0-9a-f]{64})?$ ]] ||
            die "Use a docker:// reference without credentials."
        dir=$WORK/bases/$label
        if [[ -e $dir ]]; then
            [[ $(cat "$dir/uri") == "$uri" ]] || die "Changed $label source. Use a fresh WORK."
            (cd "$dir" && sha256sum -c input.sha256) || die "Staged $label input changed."
            continue
        fi
        temp=$(mktemp -d "$WORK/bases/.stage.XXXXXXXX")
        printf 'image_source=%s %s format=%s\n' "$label" "$uri" "$kind"
        printf '%s\n' "$uri" > "$temp/uri"
        if [[ $kind == archive ]]; then
            file=input.tar
            skopeo copy "$uri" "docker-archive:$temp/$file"
        else
            file=input.sif
            "$runtime" pull --disable-cache "$temp/$file" "$uri"
        fi
        [[ -s $temp/$file ]] || die "Empty image input."
        (cd "$temp" && sha256sum "$file" uri | tee input.sha256)
        mv -T "$temp" "$dir"
    done
}

workload_row() {
    local name=$1
    shift
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then pair "$name" "$@"; return; fi
    run_probe user "$comparison/$name.user.log" "$@"
    if [[ ${probe_result:?run_probe must set probe_result} != PASS ]]; then failed=$((failed+1)); fi
    total=$((total+1))
    printf '| %s | UNTESTED | %s | Standalone |\n' "$name" "$probe_result" | tee -a "$summary"
}

workload_build() {
    local output=$comparison/$1-${runtime_role:?}.sif
    local -a build=(build --disable-cache --notest --mksquashfs-args='-processors 1 -comp gzip')
    if [[ $1 == python && ${PYTHON_SINGLE_UID:-0} == 1 ]]; then
        echo "Python recipe uses only the caller's UID mapping, with no external fakeroot command."
        build+=(--ignore-subuid --ignore-fakeroot-command)
    fi
    "$APP" "${build[@]}" "$output" "$2"
    "$APP" sif list "$output"
    sha256sum "$output" | tee "$output.sha256"
}

workload_run() {
    local label=$1 dir
    local -a cli opts=(--userns --cleanenv --no-home --no-mount cwd --pwd /)
    container_test smoke
    dir=$(mktemp -d "$WORK/app.XXXXXXXX")
    configure_exec "$dir"
    if [[ $label == python ]]; then
        "${cli[@]}" exec "${opts[@]}" "$IMAGE" python3 -I -S -c "$import_check"
    else
        # shellcheck disable=SC2016
        "${cli[@]}" exec "${opts[@]}" "$IMAGE" /bin/sh -ec '
            . /etc/os-release
            echo "image_os=$ID image_version=$VERSION_ID"
            case "$1:$ID:$VERSION_ID" in
                rocky:rocky:9|rocky:rocky:9.*|alma:almalinux:9|alma:almalinux:9.*|ubuntu:ubuntu:24.04) ;;
                *) exit 44 ;;
            esac
        ' check "$label"
    fi
}

workload_sif() {
    local label=$1 origin=$2 file=$3 sha
    sha=$(digest "$file")
    printf '%s  %s\n' "$sha" "$file" | tee -a "$comparison/images.sha256"
    IMAGE=$file SIF=$file SIF_SHA256=$sha workload_row "$label-from-$origin" workload_run "$label"
}

cross_build() {
    local label=$1 input=$2 side file
    workload_row "$label-build" workload_build "$label" "$input"
    for side in system user; do
        file=$comparison/$label-$side.sif
        [[ -s $file.sha256 ]] || continue
        sha256sum -c "$file.sha256"
        workload_sif "$label" "$side" "$file"
    done
}

base_matrix() {
    local label dir input
    for label in rocky alma ubuntu; do
        dir=$WORK/bases/$label
        [[ -f $dir/input.sha256 ]] || die "Use ./check stage-images on the connected host first."
        (cd "$dir" && sha256sum -c input.sha256) || die "Staged $label input changed."
        [[ $(wc -l < "$dir/input.sha256") -eq 2 ]] || die "Unexpected input manifest."
        if [[ -s $dir/input.tar ]]; then
            grep -Eq '^[0-9a-f]{64}  input\.tar$' "$dir/input.sha256" || die "Unverified archive."
        else
            grep -Eq '^[0-9a-f]{64}  input\.sif$' "$dir/input.sha256" || die "Unverified SIF."
        fi
        printf 'image_source=%s %s\n' "$label" "$(cat "$dir/uri")" | tee -a "$comparison/sources.txt"
        cp "$dir/input.sha256" "$comparison/$label.sha256"
        if [[ -s $dir/input.tar ]]; then
            input=docker-archive:$dir/input.tar
        else
            input=$dir/input.sif
            workload_sif "$label" staged "$input"
        fi
        cross_build "$label" "$input"
        (cd "$dir" && sha256sum -c "$comparison/$label.sha256")
    done
}

python_recipe() {
    # verify_image reads the caller's local manifest.
    # shellcheck disable=SC2034
    local IMAGE=$PYTHON_IMAGE IMAGE_MANIFEST=$PYTHON_MANIFEST
    local import_check='import sys,ssl; sys.path.insert(0,"/opt/packages"); import idna; assert idna.__file__.startswith("/opt/packages/") and idna.encode("bücher.example")==b"xn--bcher-kva.example"; print(idna.__version__, idna.__file__, ssl.OPENSSL_VERSION)'
    local recipe=$comparison/python.def
    [[ -z ${SIF:-} ]] || die "python-build uses the kit Python fixture. For your own SIF use RUN_PYTHON=1 with ./check test."
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
    if [[ ! -e $IMAGE ]]; then "$ROOT/check" python-image; fi
    verify_image
    sha256sum "$IMAGE" >> "$comparison/images.sha256"
    workload_row python-install container_test python
    cp "$ROOT/dist/$PIP_WHEEL" "$ROOT/dist/$IDNA_WHEEL" "$comparison/"
    verify "$comparison/$PIP_WHEEL" "$PIP_SHA"
    verify "$comparison/$IDNA_WHEEL" "$IDNA_SHA"
    cat > "$recipe" <<EOF
Bootstrap: localimage
From: $IMAGE

%files
    $comparison/$PIP_WHEEL /opt/$PIP_WHEEL
    $comparison/$IDNA_WHEEL /opt/$IDNA_WHEEL

%post
    python3 -I -S -c 'import sys,runpy; sys.path.insert(0,"/opt/$PIP_WHEEL"); runpy.run_module("pip",run_name="__main__")' --isolated --disable-pip-version-check --no-cache-dir install --no-index --no-deps --only-binary=:all: --target /opt/packages /opt/$IDNA_WHEEL
EOF
    sha256sum "$recipe" "$comparison/"*.whl >> "$comparison/images.sha256"
    cross_build python "$recipe"
}

data_feature() {
    local dir=$comparison/$runtime_role-data part
    mkdir "$dir"
    "$APP" build --data --mksquashfs-args='-processors 1 -comp gzip' "$dir/data.sif" "$comparison/inputs.tar.gz"
    "$APP" sif list "$dir/data.sif" | tee "$dir/list"
    part=$(awk '/FS [(]Squashfs/ {print $1}' "$dir/list")
    [[ $part =~ ^[0-9]+$ ]] || die "Expected one SquashFS descriptor."
    "$APP" sif dump "$part" "$dir/data.sif" > "$dir/data.sqfs"
    unsquashfs -processors 1 -d "$dir/unpacked" "$dir/data.sqfs" marker
    cmp "$comparison/marker" "$dir/unpacked/marker"
    echo "Recovered the exact marker from the tar data partition."
}

extra_workloads() {
    local comparison summary total=0 failed=0 user_path=$PATH system=UNTESTED
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; system=$("$SYSTEM_BIN" version); fi
    verify_install
    # run_probe uses the caller's user_path for the private binary.
    # shellcheck disable=SC2034
    if [[ -f $WORK/squashfuse.sha256 ]]; then user_path=$WORK/squashfuse/bin:$PATH; fi
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-$1-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    {
        printf '# %s on %s\n\n' "$1" "$(hostname)"
        printf 'System %s and user build %s. UID %s.\n\n' "$system" "$("$APP" version)" "$UID"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } | tee "$summary"
    case $1 in
        matrix) base_matrix ;;
        python-build) python_recipe ;;
        feature)
            printf 'data-%s\n' "${comparison##*/}" > "$comparison/marker"
            tar -C "$comparison" -czf "$comparison/inputs.tar.gz" marker
            sha256sum "$comparison/inputs.tar.gz" > "$comparison/images.sha256"
            workload_row tar-data data_feature ;;
    esac
    sha256sum -c "$comparison/images.sha256"
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; fi
    sha256sum -c "$WORK/installation.sha256"
    printf '\n%d of %d rows passed. Review logs and images.sha256 in this directory.\n' "$((total-failed))" "$total" | tee -a "$summary"
    ((failed == 0)) || die "Unmatched rows in $summary. Inspect reference and user logs separately."
}
END_FILE
cat > 'scripts/compute.sh' <<'END_FILE'
#!/usr/bin/env bash
set -eo pipefail
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
case $1 in
    local)
        ./check storage
        if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then ./check test; else ./check smoke; fi ;;
    images) ./check matrix ;;
    feature) ./check feature ;;
    python) ./check python-build ;;
    *) echo "Unrecognized compute task" >&2; exit 2 ;;
esac
END_FILE
cat > 'jobs/compute.slurm' <<'END_FILE'
#!/usr/bin/env bash
#SBATCH --job-name=ap-local
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --time=00:30:00
#SBATCH --output=ap-local-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit from kit root}"
exec bash scripts/compute.sh "${AP_CHECK_TASK:-local}"
END_FILE
cat > 'jobs/compute.pbs' <<'END_FILE'
#!/bin/bash
#PBS -N ap-local
#PBS -l select=1:ncpus=2
#PBS -l walltime=00:30:00
#PBS -j oe
set -eo pipefail
cd "${PBS_O_WORKDIR:?Submit from kit root}"
exec bash scripts/compute.sh "${AP_CHECK_TASK:-local}"
END_FILE
cat > 'src/status.py' <<'END_FILE'
"""Summarize existing evidence only. Never execute or source log contents."""
from pathlib import Path
from datetime import datetime, timezone
import re
import sys
import tempfile

STAGES = ("can-build", "preflight", "verify", "build", "image", "linkage", "hello", "login", "test", "test-1",
          "test-2", "stage-images", "matrix", "python-image", "python", "python-build",
          "feature", "rpm", "rpm-test", "storage", "smoke", "mpi-1", "mpi-2")
SCOPED = {"image", "linkage", "hello", "login", "test", "test-1", "test-2",
          "storage", "smoke", "mpi-1", "mpi-2"}
CORE = {"verify", "build", "login", "test", "test-1", "test-2"}
SHA = "[0-9a-f]{64}"


def first(pattern, text, default=""):
    match = re.search(pattern, text, re.M)
    return match.group(1) if match else default


def read_attempt(log):
    text = log.read_text(errors="replace").rstrip()
    stage = first(r"^stage=(\S+)", text.split("\n", 1)[0])
    if stage not in STAGES:
        return None
    result = re.fullmatch(r"(PASS|FAIL) " + re.escape(stage) + r"(?: \(exit \d+\))?", text.split("\n")[-1])
    selected = first(r"^selected_sif_sha256=(" + SHA + r")$", text)
    if not selected:
        selected = first(r"^SIF SHA-256 (" + SHA + r")\b", text)
    if not selected:
        selected = first(r"^(" + SHA + r")  /.*\.sif$", text)
    return dict(stage=stage, result=result[1] if result else "INCOMPLETE",
                host=first(r"^stage=\S+ host=(\S+)", text, "?"),
                utc=first(r"^stage=.*? utc=(\S+)", text, "?"),
                job=first(r"^slurm_job=(.*)", text, "unknown").replace(" pbs_job=", "/"),
                flag=first(r"^host_fips=(\S+)", text, "unrecorded"),
                selected=selected, path=log, text=text)


def summarize(work, image, selected):
    latest = {}
    counts = {}
    other = 0
    logs = sorted((work / "logs").glob("*"), key=lambda p: (p.stat().st_mtime_ns, p.name))
    for file in logs:
        if not file.is_file():
            continue
        rec = read_attempt(file)
        if not rec:
            continue
        stage = rec["stage"]
        if stage in SCOPED and rec["selected"] and rec["selected"] != selected:
            other += 1
            continue
        if stage in SCOPED and not rec["selected"] and rec["result"] == "PASS":
            rec["result"] = "UNVERIFIED IMAGE"
        latest[stage] = rec
        counts[stage] = counts.get(stage, 0) + 1
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    lines = ["# Apptainer site evidence", "", "Generated " + stamp, "",
             "Primary image  " + str(image), "SHA-256  " + (selected or "no verified image"),
             "", "Latest recorded attempt per stage in this WORK. Primary image checks are filtered by digest.",
             "Other stages have separate inputs. See the logs for exact toolchains, images and settings.",
             "Omitted earlier attempts ({}), runs on other primary images ({}). Run ./check report for history.".format(
                 sum(counts.values()) - len(latest), other), "",
             "| Stage | Result | Host | UTC | Host FIPS | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- |"]
    detail = ["", "## Recorded binaries", ""]
    for name in ("system.sha256", "installation.sha256"):
        record = work / name
        if record.is_file():
            detail.extend("    " + line for line in record.read_text(errors="replace").splitlines())
    for stage in STAGES:
        rec = latest.get(stage)
        if not rec:
            if stage in CORE:
                lines.append("| {} | UNTESTED | | | | |".format(stage))
            continue
        lines.append("| {stage} | {result} | {host} | {utc} | {flag} | {job} |".format(**rec))
        text = rec["text"]
        detail.extend(["", "## " + stage, "", "Log  " + str(rec["path"]), ""])
        summary = first(r"^Comparison summary (.+)$", text)
        if summary:
            detail.append("Comparison  " + summary)
        # Only quote the recorded result fields, never whole logs or shell settings.
        for line in dict.fromkeys(text.splitlines()):
            if re.match(r"^(?:PRETTY_NAME=|Existing Apptainer on PATH:|System .* and user build |"
                        r"expected_version=|APPTAINER_SUID_INSTALL=|go version go|host_fips=|"
                        r"go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|"
                        r"image_probe_xpmem=|MPI_RESULT=|image_source=|rpm_candidate=|installed_package=|existing_apptainer=|"
                        r"overlay_mode=|inside_uid=|root_filesystem=|Writable bind round trip|"
                        r"selected_sif_sha256=|storage role=|ERROR |FATAL:|\| [\w-]+ \| |"
                        r"Advertised commands|Helper names)", line):
                detail.append("    " + line)
    login = latest.get("login")
    if login and login["result"] == "PASS":
        lines.extend(["", "Login passed on this image. Both runtimes kept the host UID, changed namespaces and returned the writable bind."])
        if login["text"].count("inside_image_fips_probe=passed") >= 2:
            lines.append("Both login runs recorded the in-image FIPS probe passing.")
    for stage in ("build", "can-build", "preflight", "verify"):
        rec = latest.get(stage)
        if rec and rec["result"] == "PASS":
            mode = first(r"^(fips_backend=redhat-openssl openssl_fips_enabled=true.*|go_fips_enabled=true .*)$", rec["text"])
            if mode:
                lines.extend(["", "Host probe during " + stage + "  " + mode])
                if "require_host_fips=0" in rec["text"]:
                    lines.append("LAB ONLY. The host FIPS requirement was disabled.")
                break
    if not latest:
        lines.extend(["", "No matching records found. Check WORK and the image settings."])
    lines.extend(["", "FIPS evidence covers recorded host flags and probe processes only. Formal approval requires site review.",
                  "A pass applies only to the tested workload. Inspect version, helper and policy differences before recommending deployment."])
    return lines, detail


if __name__ == "__main__":
    if sys.argv[4:] == ["0"]:
        CORE = {"preflight", "build", "smoke", "mpi-1", "mpi-2"}
    work = Path(sys.argv[1])
    lines, detail = summarize(work, sys.argv[2], sys.argv[3])
    out = Path(tempfile.mkdtemp(prefix="site-evidence.", dir=str(work))) / "summary.md"
    out.write_text("\n".join(lines + detail) + "\n")
    print("\n".join(lines))
    print("\nPrivate site summary", out)
END_FILE
cat > 'scripts/release.sh' <<'END_FILE'
# shellcheck shell=bash
VERSION=1.6.1
ARCHIVE=apptainer-$VERSION.tar.gz
SOURCE_SHA=93f6ac63d59ab68ec618b857c38be8faf7e12d857c1129c40e01661fa39ba8b9
GO_ARCHIVE=go1.26.12.linux-amd64.tar.gz
GO_SHA=625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f

SQUASH_ARCHIVE=squashfuse-0.6.5.tar.gz
SQUASH_SHA=d7c324bd320c4e36de72b2b9db1d5c04c7c04ec57b03c29c7a4870e1ec58a018
SECCOMP_VERSION=2.6.2
SECCOMP_ARCHIVE=libseccomp-$SECCOMP_VERSION.tar.gz
SECCOMP_SHA=6b845d352c6d7887d8d134c43d86850d40f5dcee11ad1675c18197ae4d869d42
# Used before and after compilation by build_seccomp in scripts/build.sh.
# shellcheck disable=SC2034
SECCOMP_TABLE_SHA=da6bbc583a1867fa101486a020c370bbe77397cae70c2ec738e3f5f52ae00f9e
PIP_WHEEL=pip-26.3.1-py3-none-any.whl
PIP_SHA=5a08f47025d7d2502ca1434017098ba9ad26ab253cbfde8065aa4accc0d22afb
PIP_URL=https://files.pythonhosted.org/packages/81/58/267b69da183283de67d6f1567dca30b7725f556a5a96451a096e426097e4/$PIP_WHEEL
IDNA_WHEEL=idna-3.22-py3-none-any.whl
IDNA_SHA=31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4
IDNA_URL=https://files.pythonhosted.org/packages/30/a7/caf58945e4b58d65a2e1600a58874c054186ed409c4ea39de423a0862dcb/$IDNA_WHEEL

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'
    else shasum -a 256 "$1" | awk '{print $1}'
    fi
}

verify() {
    [[ -f $1 ]] || die "Missing $1. Stage it with ./check fetch on a connected machine."
    [[ $(digest "$1") == "$2" ]] || die "SHA-256 mismatch for $1"
    printf 'Verified %s  %s\n' "$2" "$1"
}

fetch() {
    mkdir -p "$ROOT/dist"
    local dest="$ROOT/dist/${1##*/}" partial
    if [[ -e $dest ]]; then verify "$dest" "$2"; return; fi
    partial=$(mktemp "$dest.XXXXXXXX")
    if [[ -n ${CA_BUNDLE:-} ]]; then export CURL_CA_BUNDLE=$CA_BUNDLE; fi
    curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 -o "$partial" "$1"
    verify "$partial" "$2"
    mv "$partial" "$dest"
}

stage() {
    local flag
    for flag in "$@"; do
        [[ $flag == --go || $flag == --python || $flag == --squashfuse || $flag == --seccomp ]] || die "Usage: ./check fetch [--go] [--python] [--squashfuse] [--seccomp]"
    done
    fetch "https://github.com/apptainer/apptainer/releases/download/v$VERSION/$ARCHIVE" "$SOURCE_SHA"
    for flag in "$@"; do
        case $flag in
            --go) fetch "https://dl.google.com/go/$GO_ARCHIVE" "$GO_SHA" ;;
            --seccomp)
                fetch "https://github.com/seccomp/libseccomp/releases/download/v$SECCOMP_VERSION/$SECCOMP_ARCHIVE" "$SECCOMP_SHA"
                ;;
            --squashfuse) fetch "https://github.com/vasi/squashfuse/archive/0.6.5/$SQUASH_ARCHIVE" "$SQUASH_SHA" ;;
            --python)
                fetch "$PIP_URL" "$PIP_SHA"
                fetch "$IDNA_URL" "$IDNA_SHA" ;;
        esac
    done
}
END_FILE
cat > 'scripts/build.sh' <<'END_FILE'
# shellcheck shell=bash
# On login hosts the site may mount /tmp noexec. Keep compiler scratch
# separate from WORK, which contains the existing installation and evidence.
build_tmp_parent() {
    if [[ -n ${BUILD_TMPDIR:-} ]]; then printf '%s\n' "$BUILD_TMPDIR"
    elif [[ -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then printf '%s\n' "${WORKDIR:-}"
    fi
}

# Use VFS flags only. Filesystem-specific options can contain site details.
mount_info() {
    local role=$1 path=$2 flags
    flags=$(findmnt -n -o FSTYPE,VFS-OPTIONS -T "$path" 2>/dev/null) || flags=unknown
    printf 'storage role=%s path=%s mount=%s\n' "$role" "$path" "$flags"
}

storage_info() {
    local base
    base=$(build_tmp_parent)
    mount_info kit "$ROOT"
    mount_info work "$WORK"
    mount_info system-tmp /tmp
    mount_info build-scratch "${base:-${TMPDIR:-/tmp}}"
    mount_info image-scratch "${base:-${APPTAINER_TMPDIR:-${TMPDIR:-/tmp}}}"
    if [[ -f $IMAGE ]]; then mount_info selected-sif "$IMAGE"; fi
}

prepare_build_tmp() {
    local base
    base=$(build_tmp_parent)
    [[ -n $base ]] || return 0
    [[ $base =~ ^/[a-zA-Z0-9_./+-]+$ && -d $base && -w $base && -x $base ]] ||
        die "Choose an existing writable absolute WORKDIR or BUILD_TMPDIR without spaces. Got $base"
    stage_tmp=$(mktemp -d -- "$base/apptainer-tmp.XXXXXXXX") ||
        die "Cannot create private build scratch under $base."
    # The stage runs in the left side of check's logging pipeline. Remove
    # only our test file and the empty directory, never the parent or WORK.
    trap 'rm -f -- "$stage_tmp/exec-test"; rmdir -- "$stage_tmp" || echo "Review leftover build files in $stage_tmp"' EXIT
    export TMPDIR=$stage_tmp GOTMPDIR=$stage_tmp APPTAINER_TMPDIR=$stage_tmp
    export TMP=$stage_tmp TEMP=$stage_tmp PROOT_TMP_DIR=$stage_tmp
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

# scripts/get-version looks in the enclosing Git checkout before the
# extracted VERSION file. A short kit revision is never an Apptainer release.
kit_version_failure() {
    local revision=${1%-dirty} build_dir
    [[ $revision =~ ^[a-f0-9]{4,64}$ ]] || return 1
    [[ ! -e $WORK/installation.sha256 && ! -L $WORK/installation.sha256 ]] || return 1
    [[ -O $PREFIX && ! -L $PREFIX && ! -L $APP && ! -L $STARTER ]] || return 1
    [[ -f $WORK/fips-check && -O $WORK/fips-check && ! -L $WORK/fips-check ]] || return 1
    [[ $(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null) == "$ROOT" ]] || return 1
    git -C "$ROOT" merge-base --is-ancestor "$revision" HEAD 2>/dev/null || return 1
    build_dir=$("$APP" buildcfg BUILDDIR) || return 1
    [[ $build_dir == "$WORK"/source.????????/apptainer-"$VERSION"/builddir ]] || return 1
    [[ $(readlink -f "$build_dir") == "$build_dir" ]] || return 1
    [[ $(cat "$build_dir/../VERSION") == "$VERSION" ]] || return 1
    grep -Fxq "VERSION := $1" "$build_dir/Makefile"
}

audit_install() {
    local bad actual reported
    [[ -x $APP && -x $STARTER && -O $APP && -O $STARTER ]] || die "Expected a user-owned CLI and starter."
    bad=$(find "$PREFIX" \( -name starter-suid -o -type f \( -perm -4000 -o -perm -2000 \) \) -print)
    [[ -z $bad ]] || die "Unexpected privileged files: $bad"
    if command -v getcap >/dev/null; then
        bad=$(getcap -r "$PREFIX")
        [[ -z $bad ]] || die "Unexpected file capabilities: $bad"
        echo "No file capabilities detected"
    else echo "NOTICE getcap unavailable. File capabilities not checked."; fi
    [[ $("$APP" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] || die "Expected a non-setuid build."
    [[ $("$APP" buildcfg PREFIX) == "$PREFIX" ]] || die "Unexpected installation prefix"
    actual=$("$APP" buildcfg PACKAGE_VERSION) || die "Could not read the private PACKAGE_VERSION."
    reported=$("$APP" version) || die "Could not run the private Apptainer version command."
    printf 'expected_version=%s package_version=%s cli_version=%s\n' "$VERSION" "$actual" "$reported"
    [[ $actual == "$reported" ]] || die "The private CLI and its build settings disagree."
    if [[ $actual != "$VERSION" ]]; then
        if kit_version_failure "$actual"; then
            echo "version_issue=kit-git"
            [[ ${1:-} == --recover ]] && return 0
            die "The build picked up this kit's Git revision. See START-HERE.md and run ./check build --recover."
        fi
        die "Unexpected Apptainer version. Automatic recovery refused. Keep this installation for inspection."
    fi
    [[ ${1:-} != --recover ]] || die "The installation already reports the requested release. No changes made."
    echo "APPTAINER_SUID_INSTALL=0"
    stat -c 'owner=%u mode=%a %n' "$APP" "$STARTER"
}

configure_release() {
    local flags
    [[ $(cat VERSION) == "$VERSION" ]] || die "Extracted VERSION differs from the pinned release."
    # Scope Git discovery and Go VCS stamping to this release build only.
    unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR
    export GIT_CEILING_DIRECTORIES=${PWD%/*}
    flags=$(go env GOFLAGS)
    export GOFLAGS="${flags:+$flags }-buildvcs=false"
    ./mconfig -V "$VERSION" --without-suid --prefix="$PREFIX"
    grep -Fxq "VERSION := $VERSION" builddir/Makefile ||
        die "Configuration did not select Apptainer $VERSION. Stopping before compilation."
    printf 'configured_version=%s\n' "$VERSION"
}

build_install() {
    local mode=${1:-} tree backup probe=$WORK/fips-check
    if [[ $mode == --recover ]]; then
        audit_install --recover
    else
        [[ ! -e $PREFIX && ! -L $PREFIX ]] || die "Install already exists. Run ./check version to inspect it."
    fi
    tree=$(mktemp -d "$WORK/source.XXXXXXXX")
    if [[ $mode == --recover ]]; then probe=$tree/fips-check; fi
    build_checks "$probe"
    tar -xzf "$ROOT/dist/$ARCHIVE" -C "$tree"
    (
        cd "$tree/apptainer-$VERSION" || exit
        configure_release
        make -C builddir -j"$GOMAXPROCS" GOPROXY=off
        if [[ $mode == --recover ]]; then
            audit_install --recover
            backup=$(mktemp -d "$WORK/previous.XXXXXXXX")
            printf 'previous_install=%s/install\n' "$backup"
            mv -T "$PREFIX" "$backup/install"
            mv -T "$WORK/fips-check" "$backup/fips-check"
            mv -T "$probe" "$WORK/fips-check"
        fi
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
END_FILE
cat > 'scripts/runtime.sh' <<'END_FILE'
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

runtime_checks() {
    local bad=0
    runtime_helpers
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
END_FILE
cat > 'scripts/python.sh' <<'END_FILE'
# shellcheck shell=bash
pack_python() {
    local dest=$1
    command -v python3 || die "Load CPython 3.10+ or use a trusted Python SIF."
    python3 -I -S "$ROOT/src/pack_python.py" "$dest"
}

select_ca() {
    local path
    if [[ -z ${CA_BUNDLE:-} ]]; then
        for path in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem \
                    /var/lib/ca-certificates/ca-bundle.pem /etc/ssl/certs/ca-certificates.crt; do
            if [[ -s $path ]]; then CA_BUNDLE=$path; break; fi
        done
    fi
    [[ ${CA_BUNDLE:-} == /* && -f $CA_BUNDLE && -r $CA_BUNDLE ]] || die "Set CA_BUNDLE to an absolute, readable PEM bundle."
    CA_BUNDLE=$(readlink -f "$CA_BUNDLE")
    [[ $CA_BUNDLE != *[,:]* ]] || die "The CA bind source cannot contain commas or colons."
    grep -q '^-----BEGIN CERTIFICATE-----' "$CA_BUNDLE" || die "No PEM certificate in CA_BUNDLE."
    if grep -q 'PRIVATE KEY' "$CA_BUNDLE"; then die "Provide public CA certificates only."; fi
    printf 'CA bundle SHA-256 %s\n' "$(digest "$CA_BUNDLE")"
}

prepare_python() {
    local action=$1 dir=$2
    select_ca
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    cp "$ROOT/dist/$PIP_WHEEL" "$dir/"
    if [[ $action == python ]]; then
        verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
        cp "$ROOT/dist/$IDNA_WHEEL" "$dir/"
    fi
    cp "$ROOT/src/python_check.py" "$dir/"
    printf '%s\n' "$PIP_WHEEL" "$IDNA_URL" "$IDNA_SHA" > "$dir/lock"
    touch "$dir/ca.pem"
}
END_FILE
cat > 'scripts/mpi.sh' <<'END_FILE'
# shellcheck shell=bash
mpi_build() {
    local compiler=${MPICC:-mpicc}
    command -v "$compiler" || die "Load the site MPI compiler or set MPICC (e.g. cc)."
    mkdir -p "$WORK/mpi"
    "$compiler" -O2 -Wall "$ROOT/src/mpi.c" -o "$WORK/mpi/proof"
    sha256sum "$WORK/mpi/proof" | tee "$WORK/mpi.sha256"
    ldd "$WORK/mpi/proof" || echo "Check whether the MPI application is statically linked."
}

mpi_run() {
    local nodes=$1 output sha
    local -a launcher
    if [[ -n ${MPI_LAUNCHER:-} ]]; then
        # A site wrapper executable can handle more elaborate launch options.
        read -r -a launcher <<< "$MPI_LAUNCHER"
    elif [[ -n ${SLURM_JOB_ID:-} ]]; then
        launcher=(srun --kill-on-bad-exit=1 -N "$nodes" -n 2 --ntasks-per-node=$((2/nodes)))
        if [[ -n ${SRUN_MPI:-} ]]; then launcher+=("--mpi=$SRUN_MPI"); fi
    elif [[ -n ${PBS_JOBID:-} ]]; then
        launcher=(mpiexec -n 2)
    else
        die "Use a compute allocation or explicitly set MPI_LAUNCHER for a lab."
    fi
    [[ -r $WORK/mpi.sha256 ]] || die "Run ./check mpi-build with the matching MPI module."
    printf 'Launcher: '; printf '%q ' "${launcher[@]}"; echo
    output=$(mktemp "$WORK/mpi-result.XXXXXXXX")
    # Verify the launcher's output as well as its exit code.
    sha=$(image_checksum) || die "Cannot select the launcher's SIF."
    local -a task=("$ROOT/check" rank "$nodes" "${runtime_role:-user}" "$sha")
    "${launcher[@]}" "${task[@]}" 2>&1 | tee "$output"
    grep -Fq "MPI_RESULT=PASS expected_nodes=$nodes actual_nodes=$nodes " "$output" ||
        die "No successful MPI collective with the requested placement."
    [[ $(grep -c 'Writable bind round trip passed' "$output") == 2 ]] ||
        die "Did not receive both container completion records."
}
END_FILE
cat > 'scripts/compare.sh' <<'END_FILE'
# shellcheck shell=bash
# Require two distinct installations and keep the verified site binary fixed.
resolve_system() {
    local path=${SYSTEM_APPTAINER:-}
    if [[ -z $path ]]; then path=$(type -P apptainer || :); fi
    [[ $path == /* && -f $path && -x $path ]] ||
        die "Load the system Apptainer module or set SYSTEM_APPTAINER to its absolute path."
    SYSTEM_BIN=$(readlink -f "$path")
    [[ ! $SYSTEM_BIN -ef $APP && $SYSTEM_BIN != "$PREFIX/"* ]] ||
        die "The reference must be independent of the user installation."
}

record_system() {
    printf 'System executable %s\n' "$SYSTEM_BIN"
    "$SYSTEM_BIN" version
    "$SYSTEM_BIN" buildcfg
    if [[ -f $WORK/system.sha256 ]]; then
        check_system
    else
        sha256sum "$SYSTEM_BIN" > "$WORK/system.sha256"
    fi
    cat "$WORK/system.sha256"
}

check_system() {
    resolve_system
    [[ -s $WORK/system.sha256 ]] || die "Run ./check verify with the system module loaded first."
    [[ $(sha256sum "$SYSTEM_BIN") == "$(cat "$WORK/system.sha256")" ]] ||
        die "The system Apptainer path or digest changed. Restore the verified module or start a fresh WORK."
}

# Visit only the help pages for documented commands. The word 'help' is
# always the first argument, even for commands that would change state.
collect_help() {
    local label="${*:-global}" page cmd
    page=$("$APP" help "$@")
    [[ -n $page ]] || die "Empty help for $label"
    printf 'command %s\n' "$label"
    awk -v label="$label" '
        /^Options:|^Global Options:/ {options=1; next}
        /^[^ ]/ {options=0}
        options && /^  (-., )? *--[[:alnum:]]/ {
            if (match($0, /--[a-zA-Z0-9-]+/))
                print "option " label " " substr($0,RSTART,RLENGTH)
        }
    ' <<<"$page"
    while read -r cmd; do
        [[ $cmd != help ]] || continue
        (( $# < 6 )) || die "Help recursion exceeded at $label"
        collect_help "$@" "$cmd"
    done < <(awk '/^Available Commands:/ {on=1; next} /^$|^[^ ]/ {on=0}
        on && /^  [a-zA-Z0-9]/ && $1 ~ /^[a-zA-Z0-9_-]+$/ {print $1}' <<<"$page")
}

describe_install() {
    local APP=$1 base=$2 lib conf helper path
    "$APP" version > "$base.version"
    "$APP" buildcfg > "$base.buildcfg"
    sha256sum "$APP" > "$base.sha256"
    collect_help > "$base.raw"
    sort -u "$base.raw" > "$base.cli"
    if ! grep -qx 'command exec' "$base.cli" || ! grep -qx 'option exec --bind' "$base.cli"; then
        die "Cannot parse $APP help. See $base.raw"
    fi
    lib=$(sed -n 's/^LIBEXECDIR=//p' "$base.buildcfg")
    conf=$(sed -n 's/^APPTAINER_CONF_FILE=//p' "$base.buildcfg")
    if [[ -r $conf ]]; then
        grep -E '^(allow (setuid|user ns|pid ns|container [^=]+)|enable (overlay|underlay|fusemount)|user bind control|mount (home|tmp|proc|sys|dev)|always use (nv|rocm)) = ' "$conf" > "$base.policy" || :
    else echo 'Configuration unavailable' > "$base.policy"; fi
    for helper in squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs fuse2fs gocryptfs fakeroot newuidmap newgidmap proot nvidia-container-cli; do
        path=$lib/apptainer/bin/$helper
        if [[ ! -x $path ]]; then path=$(type -P "$helper" || :); fi
        printf '%s %s\n' "$helper" "${path:-absent}"
    done > "$base.helpers"
}

# Run each check in its own shell so a failing reference cannot suppress
# the user run. Waiting on the child preserves errexit within the check.
run_probe() {
    local runtime_role=$1 file=$2 APP=$APP PATH=$PATH
    if [[ $runtime_role == system ]]; then APP=$SYSTEM_BIN; else PATH=${user_path:-$PATH}; fi
    shift 2
    (
        set -e
        echo "runtime=$runtime_role executable=$APP"
        "$@"
    ) > "$file" 2>&1 &
    if wait "$!"; then probe_result=PASS
    else
        probe_result=FAIL
        printf 'Failed probe output in %s\n' "$file" >&2
        tail -8 "$file" >&2
    fi
}

pair() {
    local name=$1 a b outcome
    shift
    run_probe system "$comparison/$name.system.log" "$@"
    a=$probe_result
    run_probe user "$comparison/$name.user.log" "$@"
    b=$probe_result
    case "$a/$b" in
        PASS/PASS) outcome=MATCH ;;
        PASS/FAIL) outcome=GAP ;;
        FAIL/PASS) outcome="Reference failed" ;;
        FAIL/FAIL) outcome="Both failed" ;;
    esac
    if [[ $outcome != MATCH ]]; then failed=$((failed+1)); fi
    total=$((total+1))
    printf '| %s | %s | %s | %s |\n' "$name" "$a" "$b" "$outcome" | tee -a "$summary"
}

# Run only the namespace and writable-bind challenge on the current host.
# No implicit image build, CLI traversal, application scripts or MPI launch.
login_check() {
    local comparison summary failed=0 total=0 side
    check_system
    verify_install
    [[ -f $IMAGE ]] || die "Prepare the image with ./check image on a build host or supply SIF and SIF_SHA256."
    verify_image
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-login-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    sha256sum "$IMAGE" > "$comparison/images.sha256"
    sha256sum "$SYSTEM_BIN" "$APP" > "$comparison/binaries.sha256"
    local ref_version user_version
    ref_version=$("$SYSTEM_BIN" version)
    user_version=$("$APP" version)
    {
        printf '# Login smoke check on %s\n\n' "$(hostname)"
        printf 'System %s and user build %s. Host UID %s. UTC %s.\n\n' "$ref_version" "$user_version" "$UID" "$(date -u +%FT%TZ)"
        printf 'User build APPTAINER_SUID_INSTALL=0. Host FIPS flag %s. Host check required %s.\n\n' "$(cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown)" "$REQUIRE_HOST_FIPS"
        printf 'SIF SHA-256 %s\n\n' "$(cut -d" " -f1 "$comparison/images.sha256")"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } > "$summary"
    pair userns-rw-bind container_test smoke
    sha256sum -c "$comparison/images.sha256" "$comparison/binaries.sha256"
    for side in system user; do
        printf '\n%s runtime\n\n' "$side" >> "$summary"
        grep -E '^(inside_uid=|root_filesystem=|go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|Writable bind round trip passed)' \
            "$comparison/userns-rw-bind.$side.log" | sed 's/^/    /' >> "$summary" || :
    done
    if ((failed)); then
        if grep -Fq 'required OpenSSL backend is unavailable' "$comparison"/userns-rw-bind.*.log; then
            echo "The runtime could not load OpenSSL. See START-HERE.md under Test the OpenSSL image."
        fi
        die "Login check failed. Review both logs in $comparison."
    fi
    printf '\nBoth runs kept the host UID, entered new user and mount namespaces and returned the writable bind challenge. This check covers one host. MPI, broader feature parity and FIPS approval remain untested.\n' >> "$summary"
    cat "$summary"
}

# shellcheck disable=SC2016
exercise_feature() {
    local feature=$1 scratch token
    local -a cli opts=(--no-home --no-mount cwd --pwd / --cleanenv)
    scratch=$(mktemp -d "$WORK/feature.XXXXXXXX")
    token=${scratch##*/}
    configure_exec "$scratch"
    case $feature in
        default)
            "${cli[@]}" exec "$IMAGE" /bin/sh -ec 'test "$(id -u)" = "$1" && test "$1" != 0' check "$UID" ;;
        environment)
            PROOF_HOST_ONLY=secret "${cli[@]}" exec "${opts[@]}" --env "PROOF_VALUE=$token" "$IMAGE" \
                /bin/sh -ec 'test -z "${PROOF_HOST_ONLY+x}"; test "$PROOF_VALUE" = "$1"' check "$token" ;;
        readonly)
            echo "$token" > "$scratch/marker"
            "${cli[@]}" exec "${opts[@]}" --bind "$scratch:/proof:ro" "$IMAGE" /bin/sh -ec '
                test "$(cat /proof/marker)" = "$1"
                if (echo change >> /proof/marker) 2>/dev/null; then exit 1; fi
            ' check "$token"
            [[ $(cat "$scratch/marker") == "$token" ]] ;;
        tmpfs)
            "${cli[@]}" exec "${opts[@]}" --writable-tmpfs --no-mount tmp "$IMAGE" /bin/sh -ec '
                echo "$1" > "/tmp/$1"
                test "$(cat "/tmp/$1")" = "$1"
            ' check "$token"
            "${cli[@]}" exec "${opts[@]}" --no-mount tmp "$IMAGE" /bin/sh -ec 'test ! -e "/tmp/$1"' check "$token" ;;
        build|repack)
            "$APP" build --disable-cache --notest --mksquashfs-args='-processors 1 -comp gzip' "$scratch/rebuilt.sif" "$2"
            "$APP" sif list "$scratch/rebuilt.sif"
            "${cli[@]}" exec "${opts[@]}" "$scratch/rebuilt.sif" /bin/sh -ec 'test "$(cat /proof-image)" = apptainer-rootless-check' ;;
        site)
            if [[ -n $3 ]]; then opts+=("--$3"); fi
            "${cli[@]}" exec "${opts[@]}" --bind "$2:/proof:ro" "$IMAGE" /bin/sh -e /proof/workload.sh ;;
        *) die "Unknown probe $feature" ;;
    esac
}

list_image() { "$APP" sif list "$IMAGE"; }
inspect_image() { "$APP" inspect "$IMAGE"; }

site_cases() {
    local label sha path script mode extra dir count=0 labels=" "
    [[ -r $SITE_CASES && -f $SITE_CASES ]] || die "Cannot read SITE_CASES."
    while IFS='|' read -r label sha path script mode extra || [[ -n $label ]]; do
        [[ -n $label && $label != \#* ]] || continue
        [[ $label =~ ^[a-zA-Z0-9_-]+$ && -z $extra && $path == /* && $sha =~ ^[0-9a-f]{64}$ ]] ||
            die "Invalid site case. Use label|sha256|/absolute/path.sif|/optional/script.sh"
        case $mode in
            "") ;;
            nv|rocm|contain) [[ -n $script ]] || die "Provide an assertion script for $mode." ;;
            *) die "Unknown site test mode $mode." ;;
        esac
        [[ $labels != *" $label "* ]] || die "Duplicate case label $label"
        labels+="$label "
        if [[ -n $script ]]; then
            [[ $script == /* && -f $script && -r $script ]] || die "Use an absolute readable workload script path."
        fi
        verify "$path" "$sha"
        count=$((count+1))
        if [[ ${1:-test} == verify ]]; then continue; fi
        dir=$comparison/case-$label
        mkdir "$dir"
        printf '%s  %s\n' "$sha" "$path" >> "$comparison/images.sha256"
        # Copy the trusted assertion script once so both runs see the same bytes.
        if [[ -n $script ]]; then
            cp "$script" "$dir/workload.sh"
            sha256sum "$dir/workload.sh" >> "$comparison/workloads.sha256"
        fi
        IMAGE=$path SIF=$path SIF_SHA256=$sha pair "site-$label-exec" container_test smoke
        if [[ -n $script ]]; then
            IMAGE=$path pair "site-$label-workload" exercise_feature site "$dir" "$mode"
        fi
        verify "$path" "$sha"
    done < "$SITE_CASES"
    (( count > 0 )) || die "No cases in SITE_CASES."
}

compare_runtimes() {
    local nodes=$1 comparison summary failed=0 total=0 missing added policy_status helpers
    local LC_ALL=C
    export LC_ALL
    check_system
    verify_install
    local user_path=$PATH
    if [[ -f $WORK/squashfuse.sha256 ]]; then user_path=$WORK/squashfuse/bin:$PATH; fi
    (runtime_checks)
    if [[ -z ${SIF:-} && ! -e $IMAGE ]]; then
        (( nodes == 0 )) || die "Compute comparison needs the existing $IMAGE. Check shared WORK and PROOF_OPENSSL."
        "$ROOT/check" image
    fi
    verify_image
    if [[ ${RUN_PYTHON:-0} == 1 && -z ${SIF:-} && ! -e $PYTHON_IMAGE ]]; then "$ROOT/check" python-image; fi
    if ((nodes)) && [[ ! -s $WORK/mpi.sha256 ]]; then "$ROOT/check" mpi-build; fi
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    echo 'Collecting command, option, configuration and helper inventories'
    describe_install "$SYSTEM_BIN" "$comparison/system"
    PATH=$user_path describe_install "$APP" "$comparison/user"
    comm -23 "$comparison/system.cli" "$comparison/user.cli" > "$comparison/system-only.txt"
    comm -13 "$comparison/system.cli" "$comparison/user.cli" > "$comparison/user-only.txt"
    missing=$(wc -l < "$comparison/system-only.txt")
    added=$(wc -l < "$comparison/user-only.txt")
    policy_status=identical
    if ! cmp -s "$comparison/system.policy" "$comparison/user.policy"; then policy_status=different; fi
    awk 'NR==FNR {found[$1]=$2; next} $2=="absent" && found[$1]!="absent" {print $1}' \
        "$comparison/system.helpers" "$comparison/user.helpers" > "$comparison/system-helpers-only.txt"
    helpers=$(paste -sd, "$comparison/system-helpers-only.txt")
    sha256sum "$IMAGE" > "$comparison/images.sha256"
    {
        printf '# Apptainer comparison on %s\n\n' "$(hostname)"
        printf 'System %s and user build %s. UID %s. Job %s.\n\n' "$(cat "$comparison/system.version")" "$(cat "$comparison/user.version")" "$UID" "${SLURM_JOB_ID:-${PBS_JOBID:-interactive}}"
        printf 'Comparison UTC %s. User overlay selection %s.\n\n' "$(date -u +%FT%TZ)" "${OVERLAY_MODE:-auto}"
        printf 'SIF SHA-256 %s. Host FIPS flag %s. Host check required %s.\n\n' "$(digest "$IMAGE")" "$(cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown)" "$REQUIRE_HOST_FIPS"
        printf 'The user build has APPTAINER_SUID_INSTALL=0. The system value is %s.\n\n' "$(sed -n 's/^APPTAINER_SUID_INSTALL=//p' "$comparison/system.buildcfg")"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } > "$summary"
    pair sif-list list_image
    pair inspect inspect_image
    pair default-exec exercise_feature default
    pair userns-rw-bind container_test smoke
    pair read-only-bind exercise_feature readonly
    pair clean-environment exercise_feature environment
    pair temporary-overlay exercise_feature tmpfs
    if [[ -z ${SIF:-} && $nodes == 0 ]]; then
        local sandbox
        sandbox=$(mktemp -d "$WORK/build-input.XXXXXXXX")
        (populate_rootfs "$sandbox")
        pair build-sif exercise_feature build "$sandbox"
        pair rebuild-sif exercise_feature repack "$IMAGE"
    fi
    if [[ -n ${SITE_CASES:-} ]]; then site_cases; fi
    if [[ ${RUN_PYTHON:-0} == 1 ]]; then
        IMAGE=$PYTHON_IMAGE IMAGE_MANIFEST=$PYTHON_MANIFEST pair python container_test python
    fi
    if ((nodes)); then pair "mpi-$nodes" mpi_run "$nodes"; fi
    sha256sum -c "$comparison/images.sha256"
    if [[ -s $comparison/workloads.sha256 ]]; then sha256sum -c "$comparison/workloads.sha256"; fi
    check_system
    sha256sum -c "$WORK/installation.sha256"
    {
        printf '\n**%d of %d paired checks passed on both runtimes.**\n\n' "$((total-failed))" "$total"
        if grep -q '^inside_uid=' "$comparison/userns-rw-bind.user.log"; then
            printf 'User build evidence from the namespace probe\n\n'
            grep -E '^(inside_uid=|root_filesystem=|go_fips_enabled=|fips_backend=|sha256_provider=|Writable bind round trip passed)' "$comparison/userns-rw-bind.user.log" | sed 's/^/    /'
            echo
        fi
        if ((nodes)); then
            local side
            for side in system user; do
                printf 'MPI %s run\n\n' "$side"
                grep 'MPI_RESULT=' "$comparison/mpi-$nodes.$side.log" | sed 's/^/    /' || echo '    No collective result'
                echo
            done
        fi
        printf 'Advertised commands and long options unique to the system %s, unique to the user build %s. Selected policy settings are %s. See the adjacent inventory files.\n\n' "$missing" "$added" "$policy_status"
        printf 'Helper names discovered only on the system side (%s). Discovery does not establish usability.\n\n' "${helpers:-none}"
        printf 'Linux user namespaces let the process create a private mount view while keeping its ordinary host UID. The user owns the install prefix. The runtime needs the host to permit these operations and provide the filesystem helpers.\n\n'
        printf 'Only the rows above were exercised. Other capabilities and formal FIPS approval remain unverified.\n'
    } | tee -a "$summary"
    if ((missing)); then echo 'REVIEW system-only CLI features'; cat "$comparison/system-only.txt"; fi
    ((failed == 0)) || die "$failed paired checks failed. Review the two logs for each failing row."
}
END_FILE
cat > 'scripts/report.sh' <<'END_FILE'
#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob
files=("$1"/logs/*)
(( ${#files[@]} > 0 )) || { echo "No run logs in $1/logs" >&2; exit 1; }
printf 'Evidence in %s/logs\n' "$1"
printf 'FULL HISTORY includes earlier failures and other images. Run ./check status for current results.\n'
for f in "${files[@]}"; do
    awk '
        NR==1 { first=$0 }
        /^host_fips=/ && !flag { flag=$0 }
        /^selected_sif_sha256=/ && !image { image=$0 }
        /^SIF SHA-256 / && !image { image="selected_sif_sha256=" $3 }
        /^MPI_RESULT=/ { mpi=$0 }
        /^Comparison summary / { summary=$0 }
        END {
            split(first, f, " ")
            result=(($1=="PASS" || $1=="FAIL") && ("stage=" $2) == f[1]) ? $1 : "INCOMPLETE"
            print result, first, flag
            if (image) print "  " image
            if (mpi) print "  " mpi
            if (summary) print "  " summary
        }
    ' "$f"
done
END_FILE
sed $'s/@TAB@/\t/g' > 'src/fips.go' <<'END_FILE'
// This measures one probe process. The build separately inspects both Apptainer binaries.
package main

import (
@TAB@"crypto/fips140"
@TAB@"crypto/sha256"
@TAB@"fmt"
@TAB@"os"
)

func main() {
@TAB@enabled, version := fips140.Enabled(), fips140.Version()
@TAB@fmt.Printf("go_fips_enabled=%t module=%s sha256=%x\n", enabled, version, sha256.Sum256([]byte("abc")))
@TAB@if !enabled || version != "v1.0.0" {
@TAB@@TAB@os.Exit(1)
@TAB@}
}
END_FILE
sed $'s/@TAB@/\t/g' > 'src/fips_redhat.go' <<'END_FILE'
// Compiled explicitly only with Red Hat Go 1.26 on Linux. In this toolchain
// crypto/boring.Enabled delegates to crypto/internal/backend.Enabled, which
// reports whether the OpenSSL backend initialized in FIPS mode.
package main

import (
@TAB@"crypto/boring"
@TAB@"crypto/fips140"
@TAB@"crypto/sha256"
@TAB@"fmt"
@TAB@"os"
@TAB@"reflect"
)

func main() {
@TAB@enabled, native, version := boring.Enabled(), fips140.Enabled(), fips140.Version()
@TAB@h := sha256.New()
@TAB@provider := reflect.Indirect(reflect.ValueOf(h)).Type().PkgPath()
@TAB@h.Write([]byte("abc"))
@TAB@digest := fmt.Sprintf("%x", h.Sum(nil))
@TAB@fmt.Printf("fips_backend=redhat-openssl openssl_fips_enabled=%t go_native_fips_enabled=%t module=%s\n", enabled, native, version)
@TAB@fmt.Printf("sha256_provider=%s sha256=%s\n", provider, digest)
@TAB@if !enabled || native || version != "v1.0.0" ||
@TAB@@TAB@provider != "vendor/github.com/golang-fips/openssl/v2" ||
@TAB@@TAB@digest != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" {
@TAB@@TAB@fmt.Fprintln(os.Stderr, "Red Hat Go did not confirm the expected OpenSSL FIPS backend and SHA-256 result.")
@TAB@@TAB@os.Exit(1)
@TAB@}
}
END_FILE
cat > 'src/mpi.c' <<'END_FILE'
// Two ranks must share an MPI world, exchange data, and land on the requested hosts.
#include <mpi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(int argc, char **argv) {
    int rank, size, sum, received, ok, all_ok;
    char host[256] = {0}, hosts[2][256] = {{0}};
    if (argc != 3 || (strcmp(argv[1], "1") && strcmp(argv[1], "2"))) {
        fprintf(stderr, "Expected node count (1 or 2) and host name\n");
        return 2;
    }
    int expected = atoi(argv[1]);
    if (gethostname(host, sizeof host - 1)) {
        perror("gethostname");
        return 2;
    }
    host[strcspn(host, ".")] = '\0';
    int host_matches = !strcmp(host, argv[2]);
    MPI_Init(&argc, &argv);
    MPI_Comm_size(MPI_COMM_WORLD, &size);
    MPI_Comm_rank(MPI_COMM_WORLD, &rank);
    if (size != 2) {
        fprintf(stderr, "Expected two connected ranks, found %d on %s\n", size, host);
        MPI_Abort(MPI_COMM_WORLD, 3);
        return 3;
    }
    int peer = 1 - rank, value = rank + 1;
    MPI_Sendrecv(&value, 1, MPI_INT, peer, 17, &received, 1, MPI_INT,
                 peer, 17, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
    MPI_Allreduce(&value, &sum, 1, MPI_INT, MPI_SUM, MPI_COMM_WORLD);
    MPI_Allgather(host, sizeof host, MPI_CHAR, hosts, sizeof host, MPI_CHAR, MPI_COMM_WORLD);
    int unique = 1 + (strcmp(hosts[0], hosts[1]) != 0);
    ok = (host_matches && getuid() != 0 && received == peer + 1 && sum == 3 && unique == expected);
    MPI_Allreduce(&ok, &all_ok, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
    printf("rank=%d world=%d host=%s uid=%lu sent=%d received=%d\n",
           rank, size, host, (unsigned long)getuid(), value, received);
    if (!rank) {
        printf("MPI_RESULT=%s expected_nodes=%d actual_nodes=%d hosts=%s,%s sum=%d\n",
               all_ok ? "PASS" : "FAIL", expected, unique, hosts[0], hosts[1], sum);
    }
    MPI_Finalize();
    return all_ok ? 0 : 4;
}
END_FILE
cat > 'src/pack_python.py' <<'END_FILE'
"""Add a local CPython runtime to a throwaway, private test rootfs."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import sysconfig


def main():
    if sys.version_info < (3, 10) or sys.implementation.name != "cpython":
        raise SystemExit("Use CPython 3.10+ or an approved Python SIF.")
    root = Path(sys.argv[1])
    interpreter = Path(sys.executable).resolve()
    shutil.copy2(interpreter, root / "usr/bin/python3")
    libs = {Path(sysconfig.get_path(p)) for p in ("stdlib", "platstdlib")}
    exclude = shutil.ignore_patterns("site-packages", "dist-packages", "__pycache__",
                                     "test", "tests", "ensurepip", "idlelib", "sitecustomize.py")
    binaries = [interpreter]
    for library in sorted(libs):
        if not library.is_dir():
            continue
        target = root / "usr" / library.parent.name / library.name
        shutil.copytree(library, target, ignore=exclude, symlinks=True, dirs_exist_ok=True)
        binaries.extend(sorted((library / "lib-dynload").glob("*.so")))
    # Only run ldd on the selected, trusted interpreter and its own extensions.
    deps = subprocess.check_output(["ldd", *map(str, binaries)], text=True,
                                   env=dict(os.environ, LC_ALL="C"))
    for line in deps.splitlines():
        if "=> not found" in line:
            raise SystemExit("Missing Python dependency " + line)
        name = line.split("=>")[-1].strip().split(" (0x")[0].strip()
        if not name.startswith("/") or name.endswith(":"):
            continue
        path = Path(name)
        if not path.is_file():
            raise SystemExit("Unresolved library " + name)
        target = root / path.relative_to("/")
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists():
            shutil.copy2(path, target)
    print("Packed", interpreter, sys.version.split()[0])


if __name__ == "__main__":
    main()
END_FILE
cat > 'src/python_check.py' <<'END_FILE'
"""Run inside the SIF. Network access is opt-in and requires TLS verification."""
import hashlib
import os
from pathlib import Path
import ssl
import subprocess
import sys
import urllib.request


def main():
    base = Path("/proof")
    cert = str(base / "ca.pem")
    pip, url, expected = (base / "lock").read_text().splitlines()
    wheel = base / url.rsplit("/", 1)[1]
    target = base / "packages"
    os.environ.update(SSL_CERT_FILE=cert, REQUESTS_CA_BUNDLE=cert, PIP_CERT=cert,
                      PIP_CONFIG_FILE=os.devnull, PYTHONNOUSERSITE="1")
    ctx = ssl.create_default_context(cafile=cert)
    count = ctx.cert_store_stats()["x509_ca"]
    if not count or not ctx.check_hostname or ctx.verify_mode != ssl.CERT_REQUIRED:
        raise SystemExit("No usable CA trust store or TLS verification unavailable.")
    print(f"python={sys.version.split()[0]} ssl={ssl.OPENSSL_VERSION} trusted_ca_count={count}", flush=True)
    if sys.argv[1] == "python-online":
        # Refuse redirects. One fixed HTTPS artifact, no additional package index.
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, *args):
                return None

        opener = urllib.request.build_opener(NoRedirect, urllib.request.HTTPSHandler(context=ctx))
        with opener.open(url, timeout=25) as response:
            wheel.write_bytes(response.read(2_000_000))
        print("Verified HTTPS download from files.pythonhosted.org", flush=True)
    else:
        print("Using staged wheel offline. HTTPS untested.", flush=True)
    if hashlib.sha256(wheel.read_bytes()).hexdigest() != expected:
        raise SystemExit("Python wheel digest mismatch")
    # Bootstrap pip from its verified wheel without changing the interpreter.
    subprocess.run([sys.executable, "-I", "-S", "-c",
                    "import runpy,sys; sys.path.insert(0,sys.argv.pop(1)); runpy.run_module('pip',run_name='__main__')",
                    str(base / pip), "--isolated", "--disable-pip-version-check", "--no-cache-dir",
                    "install", "--no-index", "--no-deps", "--only-binary=:all:", "--target",
                    str(target), str(wheel)], check=True)
    sys.path.insert(0, str(target))
    import idna
    if not Path(idna.__file__).resolve().is_relative_to(target) or idna.encode("bücher.example") != b"xn--bcher-kva.example":
        raise SystemExit("Fresh package import or functional check failed.")
    print(f"idna={idna.__version__} import={idna.__file__} uid={os.getuid()}")


if __name__ == "__main__":
    main()
END_FILE
cat > 'jobs/build.slurm' <<'END_FILE'
#!/usr/bin/env bash
#SBATCH --job-name=ap-build
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=2
#SBATCH --time=00:45:00
#SBATCH --output=ap-build-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check verify
    ./check build
    ./check test
    exit
fi

./check preflight
./check build
if [[ -z ${SIF:-} ]]; then ./check image; fi
./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then
    if [[ -z ${SIF:-} ]]; then ./check python-image; fi
    ./check python
fi
END_FILE
cat > 'jobs/build.pbs' <<'END_FILE'
#!/bin/bash
#PBS -N ap-build
#PBS -l select=1:ncpus=2:mpiprocs=1
#PBS -l walltime=00:45:00
#PBS -j oe
set -eo pipefail
cd "${PBS_O_WORKDIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check verify
    ./check build
    ./check test
    exit
fi

./check preflight
./check build
if [[ -z ${SIF:-} ]]; then ./check image; fi
./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then
    if [[ -z ${SIF:-} ]]; then ./check python-image; fi
    ./check python
fi
END_FILE
cat > 'jobs/one.slurm' <<'END_FILE'
#!/usr/bin/env bash
#SBATCH --job-name=ap-one
#SBATCH --nodes=1
#SBATCH --ntasks=2
#SBATCH --ntasks-per-node=2
#SBATCH --cpus-per-task=1
#SBATCH --time=00:10:00
#SBATCH --output=ap-one-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 1
    exit
fi

./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then ./check python; fi
./check mpi 1
END_FILE
cat > 'jobs/one.pbs' <<'END_FILE'
#!/bin/bash
#PBS -N ap-one
#PBS -l select=1:ncpus=2:mpiprocs=2
#PBS -l walltime=00:10:00
#PBS -j oe
set -eo pipefail
cd "${PBS_O_WORKDIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 1
    exit
fi

./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then ./check python; fi
./check mpi 1
END_FILE
cat > 'jobs/two.slurm' <<'END_FILE'
#!/usr/bin/env bash
#SBATCH --job-name=ap-two
#SBATCH --nodes=2
#SBATCH --ntasks=2
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=1
#SBATCH --time=00:10:00
#SBATCH --output=ap-two-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 2
    exit
fi

./check mpi 2
END_FILE
cat > 'jobs/two.pbs' <<'END_FILE'
#!/bin/bash
#PBS -N ap-two
#PBS -l select=2:ncpus=1:mpiprocs=1
#PBS -l place=scatter
#PBS -l walltime=00:10:00
#PBS -j oe
set -eo pipefail
cd "${PBS_O_WORKDIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 2
    exit
fi

./check mpi 2
END_FILE
sha256sum -c <<'END_HASHES'
2c5201fea5f7cba631fbaa53626f146b238d8686b96d3b0ae546cff6739e28d7  .gitignore
2cd8f99a26533c9b636ff28564bfabaeece2bcd5c2c13fc9dbbeb4589b05ec4a  check
39186d42584448731958c824520296cbdd5fbf8a4b6a031d3e2df73f6e9a614c  submit
98db1e611b9b9be803b05596ecdcd4680f6c400fb487dcbfbb76b91913b154dc  site.example.sh
41d4d775f3e4d4443d6b2b51eb04abaa23d715f3d85dd7bed2f33cf2572c57d5  site-cases.example
e8b6dd77ba046540bd020408cad9f71aa4f7bc340356a9dfd39af8181a009ddb  scripts/rpm.sh
fbe253d707428fbddb44992243b3ec70f04df9ba53c28abe317e68b730d14c44  scripts/installed.sh
db37cb0b9b1ec84cad8909c60e1ada7887169b245461606d0a6a88c9d7a95b49  scripts/apptainer-site.spec
5c4527c2c5b6591bf8669a01d420682be7dac1ae4f96d9531dde97af6fe25de0  scripts/workloads.sh
b0deccf9252b9f81a57bd40b20197a43e6e15ae9bf3154c4482ef16d7114cc10  scripts/compute.sh
b49933023a5e899c7297c1f0c44dbef2198817900672cb9ca43b70564383855e  jobs/compute.slurm
954aff0fed664e56a8e97bc524fd8c1ee65d7a3c4fb6fe0fd2eac8e389ed548d  jobs/compute.pbs
96a257975652320beff71f92813136afc6b3bec49fc9bff5d1841ec135b3167e  src/status.py
b0fe86028c8a92a5969fb2776bd5f1504b57edf7f0cd81fdee782d1cf2f07be8  scripts/release.sh
2a562d4bf0387c471a16fd58000a10d53fd0e54814301ce3802563cc7018bd89  scripts/build.sh
b15928b4df1a8486f07a5a41fff5907b67f3bf1ebb6e4089f3f1e226d95f87b2  scripts/runtime.sh
69478823f206fe263fb956afc64dd38f1cb4d150278e999c84041b2374d2c5ca  scripts/python.sh
0b736d8199be0fb6ba0e28abc0faf9748296f775fd6fa179dafba403e70b1d36  scripts/mpi.sh
5ec37b6a6587fbe081e4d48478f52188dbe199b51b24be14a1401aef6d785b64  scripts/compare.sh
06456d7d40cebebaac45ede4202e5450d3393ac86daf859b99f88b818ee6ba63  scripts/report.sh
cd870e5ba68966f2094ff1df7f989b6b1236ca9ee03779838b58d614bcf9bde0  src/fips.go
22094967d020e0a1e6d8488389aa74a9d50350fb82831ca5f164635ba317123e  src/fips_redhat.go
1f4ba500d8037fb7e7d228b44c600929d551a9a0d52f629f4abe0f4549837d6c  src/mpi.c
f84157cbfa495f8f6f438dabf45450fd4e8cf1d068b12ead8cc4879cd9659a6c  src/pack_python.py
b812686125014aa668a411d2aac2b56a2b3b24dc93c660e8ae3f52147159853a  src/python_check.py
a7bdfcc69771b528df8264f3858ce694b7ea19af3818a1195d08f34c56b8f241  jobs/build.slurm
06930f0fe6daf73f4cf15dd86be85ac3c98db3388c00b67f04858d846ec88fd1  jobs/build.pbs
f5d59e83cd4fa7a1cbd1d4a307c37eae2f215f8af0ccefd5e4b9e4d4721776d3  jobs/one.slurm
550908884a08f13a965f532051e7f21196f9df88754d7edf062c150cb2d0d5e7  jobs/one.pbs
ace18f64a4ccd132bdc1fb05e94d6d870afe3f941492fb4db866380c21bbbc6f  jobs/two.slurm
8e82f77b6d4a70be6d639c9895557f4fb29509c47de1afcbbfb8befbc159951d  jobs/two.pbs
END_HASHES
chmod 700 check submit scripts/report.sh jobs/*
echo 'PASS setup'
END_APPTAINER_KIT
```
