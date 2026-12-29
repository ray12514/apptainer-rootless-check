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
mkdir scripts src jobs dist examples
cat > '.gitignore' <<'END_FILE'
/dist/
/work/
apptainer-survey.????????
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
./check assess [login|build|compute]   Inspect readiness and show individual blockers
./check packages [--refresh]           Compare installed and visible repository RPMs
./check research 1|2   Run a two-rank LAMMPS test in an allocation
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
./check rpm-plan [PATH SHA256]   Check local RPM dependencies without installing
./check rpm-fips [installed|PATH SHA256]   Read CLI and starter crypto build records offline
./check rpm-test       Verify a system RPM and exercise it as an ordinary user
./check stage-images   Download Rocky 9, AlmaLinux 9 and Ubuntu 24.04 inputs
./check matrix         Build and cross-run the staged inputs offline
./check python-build   Test offline Python installs at runtime and in a recipe
./check feature        Test a 1.6 feature by recovering a file from a tar data SIF
See README.md for site configuration, FIPS scope and scheduler examples.
HELP
        exit ;;
    fetch) shift; stage "$@"; exit ;;
    assess) [[ $# -le 2 && ${2:-auto} =~ ^(auto|login|build|compute)$ ]] || die "Usage: ./check assess [login|build|compute]" ;;
    packages) [[ $# == 1 || ( $# == 2 && $2 == --refresh ) ]] || die "Usage: ./check packages [--refresh]" ;;
    rpm-plan) [[ $# == 1 || $# == 3 ]] || die "Usage: ./check rpm-plan [absolute-path trusted-sha256]" ;;
    rpm-fips) [[ $# == 1 || ( $# == 2 && $2 == installed ) || ( $# == 3 && $2 == /*.rpm ) ]] ||
                  die "Usage: ./check rpm-fips [installed|absolute-path trusted-sha256]" ;;
    research) [[ $# == 2 && $2 =~ ^[12]$ ]] || die "Usage: ./check research 1|2" ;;
    research-rank) [[ $# == 6 && $2 =~ ^[12]$ && $3 =~ ^(system|user)$ ]] || die "Expected a research launcher command." ;;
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
source "$ROOT/scripts/assess.sh"
source "$ROOT/scripts/packages.sh"
source "$ROOT/scripts/research.sh"
runtime_role=user

if [[ $1 == status ]]; then
    export PYTHON_IMAGE PYTHON_MANIFEST
    selected=
    if [[ -f $IMAGE || -e $IMAGE_MANIFEST || -n ${SIF:-} ]]; then
        selected=$(image_checksum)
        verify "$IMAGE" "$selected"
    fi
    exec python3 -I -S "$ROOT/src/status.py" "$WORK" "$IMAGE" "$selected" "${COMPARE_SYSTEM:-1}"
fi

manifest_id() {
    if [[ -f $1 ]]; then digest "$1"; else printf 'none'; fi
}

main() {
    printf 'stage=%s host=%s uid=%s utc=%s\n' "$stage_name" "$(uname -n)" "$UID" "$(date -u +%FT%TZ)"
    printf 'slurm_job=%s pbs_job=%s\n' "${SLURM_JOB_ID:-none}" "${PBS_JOBID:-none}"
    printf 'evidence_v=1 compare_system=%s installation_sha256=%s reference_sha256=%s mpi_sha256=%s\n' \
        "${COMPARE_SYSTEM:-1}" "$(manifest_id "$WORK/installation.sha256")" \
        "$(manifest_id "$WORK/system.sha256")" "$(manifest_id "$WORK/mpi.sha256")"
    if [[ -n ${SLURM_JOB_ID:-} ]]; then
        printf 'slurm_partition=%s slurm_account=%s slurm_nodes=%s\n' "${SLURM_JOB_PARTITION:-unknown}" \
            "${SLURM_JOB_ACCOUNT:-unknown}" "${SLURM_JOB_NUM_NODES:-unknown}"
    fi
    uname -srmo
    grep -E '^(ID|VERSION_ID|PRETTY_NAME)=' /etc/os-release || :
    grep -E '^(CapEff|NoNewPrivs):' /proc/self/status || :
    case $1 in
        assess) assess_host "$assessment_role"; return ;;
        packages) package_inventory "${2:-}"; return ;;
        rpm-plan) rpm_plan "${2:-}" "${3:-}"; return ;;
        rpm-fips) rpm_fips "${2:-}" "${3:-}"; return ;;
    esac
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
        seccomp|squashfuse|fips|preflight|verify|build|mpi-build|image|python-image|test|test-1|test-2|hello|linkage|login|smoke|rpm|rpm-test|can-build|matrix|stage-images|python-build|feature)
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
        research) research_run "$2" ;;
        research-rank) shift; research_rank "$@" ;;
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
        mpi)
            if [[ ${AP_MPI_TIMING:-0} == 1 ]]; then mpi_native "$2"; fi
            mpi_run "${2:-}" ;;
    esac
}
stage_name=$1
if [[ $1 == rpm-fips && ${2:-} == installed ]]; then stage_name=rpm-fips-installed; fi
if [[ $1 == assess ]]; then
    assessment_role=${2:-auto}
    if [[ $assessment_role == auto ]]; then
        assessment_role=login
        if [[ -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then assessment_role=compute; fi
    fi
    stage_name=assess-$assessment_role
fi
if [[ $1 == test && $# -gt 1 ]]; then
    [[ $# == 2 && $2 =~ ^[12]$ ]] || die "Usage: ./check test [1|2]"
    stage_name=test-$2
fi
if [[ $1 == mpi || $1 == rank || $1 == research || $1 == research-rank ]]; then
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
    echo "Usage: ./submit [--dry-run] slurm|pbs TASK [scheduler options...]"
    echo "Tasks: assess, assess-build, local, one, two, both, images, python, feature, research-one, research-two, research-both"
    echo "both submits one and two, with an afterok dependency. local runs the full non-MPI comparison."
}
dry=0
if [[ ${1:-} == --dry-run ]]; then dry=1; shift; fi
if [[ ${1:-} == --help ]]; then usage; exit; fi
[[ $# -ge 2 && $1 =~ ^(slurm|pbs)$ && $2 =~ ^(assess|assess-build|local|one|two|both|images|python|feature|research-one|research-two|research-both)$ ]] || { usage >&2; exit 2; }
scheduler=$1
request=$2
shift 2
extra=("$@")
submit_job() {
    local task=$1 dependency=${2:-} file=$1 result
    local -a command
    case $task in
        research-*) file=${task#research-} ;;
        one|two) ;;
        *) file=compute ;;
    esac
    if [[ $scheduler == slurm ]]; then
        command=(sbatch --parsable)
        if (( ${#extra[@]} )); then command+=("${extra[@]}"); fi
        if [[ -n $dependency ]]; then command+=("--dependency=afterok:$dependency" --kill-on-invalid-dep=yes); fi
        if [[ $file == compute || $task == research-* ]]; then command+=("--export=ALL,AP_CHECK_TASK=$task"); fi
    else
        command=(qsub)
        if (( ${#extra[@]} )); then command+=("${extra[@]}"); fi
        if [[ -n $dependency ]]; then command+=(-W "depend=afterok:$dependency"); fi
        if [[ $file == compute || $task == research-* ]]; then command+=(-v "AP_CHECK_TASK=$task"); fi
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
elif [[ $request == research-both ]]; then
    submit_job research-one
    submit_job research-two "$submitted"
else
    submit_job "$request"
fi
if ((dry)); then echo "Preview only. 12345 is a sample ID."
else echo "Submission is not a test result. Check the scheduler and run ./check status after completion."; fi
END_FILE
cat > 'finish' <<'END_FILE'
#!/usr/bin/env bash
# Continue a site trial using the existing private installation and proof image.
set -eo pipefail
umask 077
cd "$(dirname "$0")"
root=$(pwd -P)
die() { printf 'STOP %s\n' "$*" >&2; exit 1; }
usage() {
    echo "Usage: ./finish login | stage | preview | submit [Slurm flags] | results | https | rpm"
    echo "See FINISH.md. Only submit schedules jobs. Existing proof images and builds are reused."
}
action=${1:-help}
case $action in
    help|--help|-h) usage; exit ;;
    submit|preview) ;;
    login|results|stage|rpm|https) [[ $# == 1 ]] || die "Unexpected arguments" ;;
    worker) [[ $# == 3 && $2 =~ ^(one|two|extras)$ && ${SLURM_JOB_ID:-} =~ ^[0-9]+$ ]] || die "Expected Slurm worker." ;;
    *) usage >&2; exit 2 ;;
esac
shift
[[ $(uname -s) == Linux && $UID == "$EUID" && $UID != 0 ]] || die "Use your ordinary Linux account."
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
set -euo pipefail
umask 077
export WORKDIR
WORK=${WORK:-$root/work}
[[ $WORK == /* && -d $WORK && -O $WORK ]] || die "No existing private WORK here. See FINISH.md."
WORK=$(cd "$WORK" && pwd -P)
[[ $WORK =~ ^/[a-zA-Z0-9_./+-]+$ && $(stat -c %a "$WORK") =~ ^[02]?700$ ]] || die "Use the private WORK from the passing run."
export WORK
export COMPARE_SYSTEM=${COMPARE_SYSTEM:-1} REQUIRE_HOST_FIPS=${REQUIRE_HOST_FIPS:-1}
# Restore only an unambiguous built-in fixture. An explicit site selection
# always wins. No log content is evaluated as shell input.
restore_choice() {
    local previous=$1 openssl gcc
    [[ -z ${SIF:-} ]] || return 0
    case $previous in
        proof-openssl-gcc) openssl=1; gcc=1 ;;
        proof-openssl) openssl=1; gcc=0 ;;
        *) return 0 ;;
    esac
    if [[ ${PROOF_OPENSSL:-$openssl} == "$openssl" && ${PROOF_GCC:-$gcc} == "$gcc" ]]; then
        export PROOF_OPENSSL=$openssl PROOF_GCC=$gcc
    fi
}
previous_login() {
    local log sha name os i
    local -a logs=("$WORK"/logs/*-login-*)
    os=$(grep -E '^(ID|VERSION_ID)=' /etc/os-release || :)
    [[ -n $os ]] || return 0
    for ((i=${#logs[@]}-1; i>=0; i--)); do
        log=${logs[i]}
        [[ -f $log && ! -L $log ]] || continue
        [[ $(tail -1 "$log") == "PASS login" ]] || continue
        [[ $(grep -E '^(ID|VERSION_ID)=' "$log" || :) == "$os" ]] || return 0
        sha=$(sed -n 's/^selected_sif_sha256=//p' "$log" | head -n 1)
        [[ $sha =~ ^[a-f0-9]{64}$ ]] || return 0
        for name in proof-openssl-gcc proof-openssl; do
            if [[ -r $WORK/$name.sha256 && $(<"$WORK/$name.sha256") == "$sha  $WORK/$name.sif" ]]; then
                restore_choice "$name"
                return 0
            fi
        done
        return 0
    done
    return 0
}
if [[ -z ${MPICC:-} && -n ${CRAY_MPICH_DIR:-}${CRAYPE_VERSION:-}${PE_ENV:-} ]] && type -P cc >/dev/null; then
    export MPICC=cc
fi
export MPICC=${MPICC:-mpicc}
# Keep separate application failures out of the two-rank dependency.
export AP_MPI_TIMING=1 RUN_PYTHON=0
pointer=$WORK/finish.current

profile() {
    printf 'WORK=%s\nCOMPARE_SYSTEM=%s\nREQUIRE_HOST_FIPS=%s\nPROOF_OPENSSL=%s\nPROOF_GCC=%s\n' \
        "$WORK" "$COMPARE_SYSTEM" "$REQUIRE_HOST_FIPS" "$PROOF_OPENSSL" "$PROOF_GCC"
    printf 'SIF=%s\nSIF_SHA256=%s\nMPICC=%s\nRESEARCH_SHA256=%s\n' \
        "${SIF:-}" "${SIF_SHA256:-}" "$MPICC" "${RESEARCH_SHA256:-}"
}
setup_hashes() {
    local -a files=(check finish scripts/*.sh src/*.py src/*.go src/mpi.c src/lj.in scripts/apptainer-site.spec jobs/finish.slurm)
    if [[ -f site.local.sh ]]; then files+=(site.local.sh); fi
    sha256sum "${files[@]}"
}
matches() {
    profile | cmp -s - "$trial/profile.txt" &&
        setup_hashes | cmp -s - "$trial/setup.sha256" &&
        sha256sum --quiet -c "$trial/checksums.sha256"
}
begin() {
    phase=$1
    dir=$trial/$phase
    mkdir "$dir" || die "$phase already recorded. Keep the existing evidence. See FINISH.md to repeat."
    {
        printf 'phase=%s host=%s uid=%s utc=%s\n' "$phase" "$(hostname)" "$UID" "$(date -u +%FT%TZ)"
        grep -E '^(PRETTY_NAME|ID|VERSION_ID)=' /etc/os-release || :
        uname -rm
        printf 'slurm_job=%s partition=%s account=%s nodes=%s\n' "${SLURM_JOB_ID:-none}" \
            "${SLURM_JOB_PARTITION:-unknown}" "${SLURM_JOB_ACCOUNT:-unknown}" "${SLURM_JOB_NUM_NODES:-unknown}"
        printf 'MPI wrapper=%s location=%s\n' "$MPICC" "$(type -P "$MPICC" || echo absent)"
        printf 'Loaded modules=%s\n' "${LOADEDMODULES:-unrecorded}"
    } | tee "$dir/host.txt"
    : > "$dir/result.tsv"
    failed=0
}
record() {
    printf '%s\t%s\n' "$1" "$2" | tee -a "$dir/result.tsv"
}
# Each probe runs as a separate process with its own error handling. Do not
# short-circuit unrelated comparisons or treat a completed scan as a pass.
step() {
    local label=$1 state=PASS
    shift
    rc=0
    echo "Checking $label"
    ./check "$@" > "$dir/$label.log" 2>&1 || rc=$?
    if ((rc)); then
        state=FAIL
        failed=1
        case $label in packages|installed-metadata|candidate-metadata) state=REVIEW ;; esac
    else
        case $label in
            assess-*) state=ASSESSED ;;
            packages) state=INVENTORIED ;;
            *-metadata) state=METADATA ;;
            rpm-plan) state=DRY-RUN ;;
        esac
    fi
    record "$label" "$state"
    if ((rc)); then tail -n 5 "$dir/$label.log"; echo "See $dir/$label.log"
    else grep -E '^(selected_sif_sha256=|expected_version=|System .* and user build|latest_visible_rpm=|assessment=(source-build|direct-runtime|rpm-build) |\| [a-zA-Z0-9_-]+ \| )' "$dir/$label.log" || :; fi
}

if [[ $action == login ]]; then
    [[ $REQUIRE_HOST_FIPS == 1 ]] || die "This site trial requires REQUIRE_HOST_FIPS=1."
    [[ -s $WORK/installation.sha256 ]] || die "Missing recorded installation. Locate the original WORK before continuing."
    if [[ $COMPARE_SYSTEM == 1 ]]; then previous_login; fi
    export PROOF_OPENSSL=${PROOF_OPENSSL:-0} PROOF_GCC=${PROOF_GCC:-0}
    echo "Using PROOF_OPENSSL=$PROOF_OPENSSL PROOF_GCC=$PROOF_GCC. Site file unchanged."
    trial=$(mktemp -d "$WORK/finish.XXXXXXXX")
    profile > "$trial/profile.txt"
    setup_hashes > "$trial/setup.sha256"
    printf '%s\n' "$trial" > "$trial/current"
    mv -T "$trial/current" "$pointer"
    begin login
    step storage storage
    if ((rc != 0)) || ! grep -q '^selected_sif_sha256=' "$dir/storage.log"; then
        die "No verified SIF selected. Check WORK and the saved proof options. See FINISH.md."
    fi
    step assess-login assess login
    step version version
    ((rc == 0)) || die "Review the existing installation before continuing."
    step host host
    if [[ $PROOF_OPENSSL == 1 ]]; then step linkage linkage; fi
    step hello hello
    step packages packages
    if [[ $COMPARE_SYSTEM == 1 ]]; then
        step installed-metadata rpm-fips installed
        step login login
    else
        step smoke smoke
    fi
    ((rc == 0)) || die "The login workload failed. Use ./finish results to keep the evidence."
    # The successful login/smoke stage checked the actual CLI and SIF digests.
    # Pin the very same image and manifests across subsequent allocations.
    suffix=''
    if [[ $PROOF_OPENSSL == 1 ]]; then suffix=-openssl; fi
    if [[ $PROOF_GCC == 1 ]]; then suffix=-openssl-gcc; fi
    image=${SIF:-$WORK/proof$suffix.sif}
    sha=$(sed -n 's/^selected_sif_sha256=//p' "$dir/storage.log" | head -n 1)
    [[ $sha =~ ^[a-f0-9]{64}$ ]] || die "Missing selected image checksum."
    {
        printf '%s  %s\n' "$sha" "$image"
        sha256sum "$WORK/installation.sha256"
        cat "$WORK/installation.sha256"
        if [[ $COMPARE_SYSTEM == 1 ]]; then
            sha256sum "$WORK/system.sha256"
            cat "$WORK/system.sha256"
        fi
        if [[ -z ${SIF:-} ]]; then sha256sum "$WORK/proof$suffix.sha256"; fi
    } > "$trial/checksums.sha256"
    matches || die "Inputs changed during login."
    touch "$trial/ready"
    echo "Login workload passed. Review other rows separately. Trial $trial"
    echo "Next use ./finish stage for the optional downloads or ./finish submit for compute."
    exit 0
fi

if [[ $action == worker ]]; then trial=$2
else
    [[ -f $pointer && ! -L $pointer ]] || die "No active trial in this WORK. Start with ./finish login."
    trial=$(cat "$pointer")
fi
[[ ${trial%/*} == "$WORK" && ${trial##*/} =~ ^finish\.[a-zA-Z0-9]{8}$ && -d $trial && -O $trial && ! -L $trial ]] ||
    die "Trial path and private WORK do not match."
echo "Trial $trial"
if grep -qx 'PROOF_OPENSSL=1' "$trial/profile.txt"; then
    if grep -qx 'PROOF_GCC=1' "$trial/profile.txt"; then restore_choice proof-openssl-gcc
    else restore_choice proof-openssl; fi
fi
export PROOF_OPENSSL=${PROOF_OPENSSL:-0} PROOF_GCC=${PROOF_GCC:-0}
if [[ $action == results ]]; then
    exec bash scripts/results.sh "$trial"
fi
[[ -f $trial/ready ]] || die "A passing login is required for this continuation. See ./finish results."
matches || die "Profile, installation, scripts or SIF changed. Restore the original inputs or start another ./finish login."

case $action in
    stage)
        [[ ! -e $trial/submitting ]] || die "Stage inputs before submission."
        begin stage
        step wheels fetch --python
        step bases stage-images
        echo "Review staged inputs. Missing inputs will be reported without suppressing MPI."
        exit "$failed" ;;
    https)
        begin https
        step python-online python-online
        exit "$failed" ;;
    rpm)
        begin rpm
        step rpm rpm
        if ((rc == 0)); then
            top=$(sed -n 's/^rpm_workspace=//p' "$dir/rpm.log" | head -n 1)
            [[ ${top%/*} == "$WORK" && ${top##*/} =~ ^rpm\.[[:alnum:]]+$ ]] || die "Unrecognized RPM workspace."
            read -r digest package < <(awk '$2 ~ /\/RPMS\/.*\.rpm$/ {print $1,$2}' "$top/packages.sha256")
            step candidate-metadata rpm-fips "$package" "$digest"
            step rpm-plan rpm-plan "$package" "$digest"
        fi
        exit "$failed" ;;
    worker)
        begin "$1"
        step storage storage
        ((rc == 0)) || die "Compute storage or SIF failed verification."
        case $phase in
            extras)
                step assess-build assess build
                step fips fips
                if [[ $COMPARE_SYSTEM == 1 ]]; then step local test; else step local smoke; fi
                step tar-data feature
                if [[ -s $trial/stage/result.tsv ]] && grep -Fxq $'wheels\tPASS' "$trial/stage/result.tsv"; then
                    if [[ -z ${SIF:-} ]]; then step python-build python-build
                    else step python python; fi
                else record python-build UNSTAGED; fi
                if [[ -s $trial/stage/result.tsv ]] && grep -Fxq $'bases\tPASS' "$trial/stage/result.tsv"; then
                    step matrix matrix
                else record matrix UNSTAGED; fi
                if [[ $COMPARE_SYSTEM == 1 ]] && grep -q '^installed_package=' "$trial/login/installed-metadata.log"; then
                    step installed-test rpm-test
                else record installed-test UNTESTED; fi ;;
            one|two)
                nodes=1
                if [[ $phase == two ]]; then nodes=2; fi
                step assess-compute assess compute
                if [[ $nodes == 1 ]]; then
                    if [[ -s $WORK/mpi.sha256 ]]; then
                        sha256sum -c "$WORK/mpi.sha256" || die "Review existing MPI binary."
                        record mpi-build REUSED
                    else
                        step mpi-build mpi-build
                        ((rc == 0)) || die "Check the site wrapper or prebuild the MPI proof."
                    fi
                    sha256sum "$WORK/mpi.sha256" > "$dir/mpi-pin.log"
                    cat "$WORK/mpi.sha256" >> "$dir/mpi-pin.log"
                fi
                sha256sum -c "$trial/one/mpi-pin.log" || die "MPI binary changed between jobs."
                if [[ $COMPARE_SYSTEM == 1 ]]; then step "test-$nodes" test "$nodes"
                else step "mpi-$nodes" mpi "$nodes"; fi
                if [[ -n ${RESEARCH_SIF:-} && -n ${RESEARCH_SHA256:-} ]]; then
                    step "research-$nodes" research "$nodes"
                else record "research-$nodes" UNCONFIGURED; fi ;;
        esac
        matches || die "An input changed during the job."
        echo "$failed" > "$dir/completed"
        exit "$failed" ;;
esac

# Slurm assigns the account and partition unless the caller supplies site flags.
if [[ $action == submit ]]; then
    mkdir "$trial/submitting" || die "Submission already attempted. Check ./finish results before submitting any more jobs."
fi
submit_job() {
    local role=$1 nodes=$2 minutes=$3 dependency=$4 reply id
    shift 4
    local -a args=("$@" --job-name="ap-$role" --nodes="$nodes" --ntasks=2
        --ntasks-per-node="$((2/nodes))" --cpus-per-task=1 --time="00:$minutes:00"
        --export=ALL --chdir="$root" --output="$trial/slurm-$role-%j.log")
    if [[ -n $dependency ]]; then args+=(--dependency="afterok:$dependency" --kill-on-invalid-dep=yes); fi
    args+=(jobs/finish.slurm "$role" "$trial")
    if [[ $action == preview ]]; then
        sbatch --test-only "${args[@]}"
        return
    fi
    reply=$(sbatch --parsable "${args[@]}") || die "Slurm rejected $role. Keep any existing IDs and review ./finish results."
    id=${reply%%;*}
    [[ $id =~ ^[0-9]+$ ]] || die "Unexpected response. Check squeue before retrying."
    printf '%s\t%s\n' "$role" "$id" | tee -a "$trial/jobs.tsv"
    if [[ $role == one ]]; then parent=$id; fi
}
parent=''
submit_job one 1 20 '' "$@"
submit_job two 2 20 "$parent" "$@"
submit_job extras 1 45 '' "$@"
if [[ $action == preview ]]; then echo "Slurm checked each resource request separately. No jobs submitted."
else echo "Two nodes depend on a successful one-node job. Extras are independent. Use ./finish results."; fi
END_FILE
cat > 'survey.sh' <<'END_FILE'
#!/usr/bin/env bash
# Standalone inventory. No site files sourced or Go toolchain downloads.
set -o pipefail
umask 077
export LC_ALL=C GOTOOLCHAIN=local GOPROXY=off GOWORK=off
target=1.6.1
minimum=1.26.10
[[ $(uname -s) == Linux ]] || { echo "Run on the target Linux node."; exit 2; }
(( EUID != 0 && UID != 0 )) || { echo "Use an ordinary account for this survey."; exit 2; }

has() { type -P "$1" >/dev/null; }
value() { if [[ -r $1 ]]; then cat "$1"; else echo unknown; fi; }
paths() {
    local t
    for t in "$@"; do
        printf '  %-17s %s\n' "$t" "$(type -P "$t" || echo 'absent from PATH')"
    done
}
user_steps=()
host_steps=()
reviews=()
user() { user_steps+=("$*"); }
admin() { host_steps+=("$*"); }
review() { reviews+=("$*"); }
section() {
    printf '\n%s\n' "$1"
    shift
    if (( $# )); then printf '  - %s\n' "$@"; else echo "  No specific gap identified."; fi
}

# Match an option in help, not an example or a longer flag.
options() {
    local cmd=$1 page flag state
    shift
    page=$("$app" help "$cmd" 2>/dev/null) || page=
    for flag in "$@"; do
        if [[ -z $page ]]; then state=unknown
        elif grep -Eq "^[[:space:]]+(-., +)?--$flag([[:space:]=]|\[|$)" <<<"$page"; then state=listed
        else state=unlisted; fi
        printf '  %-26s %s\n' "$cmd --$flag" "$state"
    done
}

reference() {
    local app real info version meta lib flag starter helper
    app=${SYSTEM_APPTAINER:-$(type -P apptainer)}
    if [[ -z $app ]]; then
        echo "Apptainer absent from PATH."
        user "Use COMPARE_SYSTEM=0 for a first installation. No reference is needed to compile."
        return
    fi
    if [[ ! -f $app || ! -x $app ]]; then
        review "Selected Apptainer is not executable. Verify the module or SYSTEM_APPTAINER."
        return
    fi
    real=$(readlink -f "$app") || real=$app
    if version=$("$app" version 2>&1); then
        version=${version##*$'\n'}
    else
        if [[ $version =~ error\ while\ loading\ shared\ libraries:\ ([[:alnum:]_.+-]+): ]]; then
            user "CLI loader needs ${BASH_REMATCH[1]}. Check matching runtime libraries in a module or approved private prefix."
        elif [[ $version == *FIPS* || $version == *OpenSSL* ]]; then
            review "CLI startup reported FIPS or OpenSSL trouble. Check provider and package records before proceeding."
        else
            review "CLI version check failed. Inspect its startup diagnostics."
        fi
        version=unavailable
    fi
    echo "Apptainer $version   $real"
    if info=$(rpm -qf --qf '%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}  vendor=%{VENDOR}  source=%{SOURCERPM}\n' "$real" 2>/dev/null); then
        echo "Owning RPM  $info"
    else echo "Owning RPM unknown or unmanaged."; fi
    if has sha256sum; then printf 'CLI SHA256  %s\n' "$(sha256sum "$real" | cut -d' ' -f1)"; fi
    meta=$(go version -m "$real" 2>/dev/null) || meta=
    if [[ -n $meta ]]; then
        printf 'Compiler recorded in CLI  %s\n' "$(head -1 <<<"$meta" | cut -f2-)"
        grep -Eo 'GOFIPS140=[^[:space:]]+|fips140=[^,[:space:]]+' <<<"$meta" | sort -u
    else echo "Compiler recorded in CLI  unknown"; fi
    flag=$("$app" buildcfg APPTAINER_SUID_INSTALL 2>/dev/null) || flag=unknown
    echo "APPTAINER_SUID_INSTALL=$flag"
    lib=$("$app" buildcfg LIBEXECDIR 2>/dev/null) || lib=
    if [[ $lib == /* ]]; then
        starter=$lib/apptainer/bin/starter-suid
        if [[ -e $starter ]]; then
            echo "Privileged starter path present  $starter"
            review "Check the separate starter's mode, ownership, configuration and patch coverage."
        fi
        for helper in squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs; do
            if [[ -x $lib/apptainer/bin/$helper ]]; then echo "  Reference helper  $helper"; fi
        done
    fi
    echo "Advertised options only. A listed --data does not establish tar support."
    options build mksquashfs-args data overlay
    options exec userns no-env device basepath
    review "Match this exact package to supplier advisories or site patches. See PATCHES.md."
}

toolchain() {
    local version cmd missing='' inc pc
    echo "Source tools for Apptainer $target"
    paths go gcc make pkg-config
    for cmd in gcc make pkg-config tar gzip sha256sum awk sed grep; do
        has "$cmd" || missing+=" $cmd"
    done
    if [[ -n $missing ]]; then build=review; user "Load or supply build tools$missing."; fi
    version=$(go version 2>/dev/null) || version=unavailable
    echo "Current Go  $version   Required >= $minimum"
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        build=review
        review "Staged Go requested. Verify that compiler with ./check assess build. PATH Go may differ."
    elif [[ $version =~ ^go\ version\ go([0-9]+)\.([0-9]+)(\.([0-9]+))?($|[-+\ ]) ]] &&
       (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && (BASH_REMATCH[2] > 26 ||
          (BASH_REMATCH[2] == 26 && ${BASH_REMATCH[4]:-0} >= 10))) )); then
        echo "Go version meets the source minimum."
    else
        build=review
        user "Choose an approved Go >= $minimum via module or private prefix. Existing binaries have their own compiler history."
    fi
    pc=$(pkg-config --modversion libseccomp 2>/dev/null) || pc=unknown
    inc=$(pkg-config --variable=includedir libseccomp 2>/dev/null) || inc=
    echo "libseccomp (pkg-config)  $pc"
    if [[ -e $kit_work/libseccomp ]]; then
        build=review
        review "Private libseccomp directory already present. Use ./check assess build to verify its hashes and linkage."
    elif pkg-config --atleast-version=2.3.1 libseccomp 2>/dev/null && [[ -n $inc && -r $inc/seccomp.h ]]; then
        echo "Readable header  $inc/seccomp.h"
    else
        build=review
        user "Supply libseccomp >= 2.3.1 with headers and .pc via module or ./check fetch --seccomp and ./check seccomp."
    fi
    for cmd in libseccomp/lib/pkgconfig/libseccomp.pc toolchain/bin/go squashfuse/bin/squashfuse_ll install/bin/apptainer; do
        if [[ -f $kit_work/$cmd ]]; then echo "  Kit file present, unverified  $cmd"; fi
    done
}

# Test execution in a fresh private directory. Never change a mount.
storage() {
    local label=$1 base=$2 dir flags result=unavailable
    flags=$(findmnt -n -o FSTYPE,VFS-OPTIONS -T "$base" 2>/dev/null) || flags=unknown
    if [[ ,${flags##* }, == *,noexec,* ]]; then result=noexec
    elif [[ -d $base && -w $base && -x $base ]] && dir=$(mktemp -d -- "$base/.ap-test.XXXXXXXX" 2>/dev/null); then
        if cp -- "$(type -P true)" "$dir/true" 2>/dev/null && "$dir/true" 2>/dev/null; then result=ok
        else result=failed; fi
        rm -f -- "$dir/true" && rmdir -- "$dir"
    fi
    printf '  %-14s %-12s %s  %s\n' "$label" "$result" "$base" "$flags"
    if [[ $result != ok && $label != /tmp ]]; then
        user "Choose allowed writable, executable storage for $label. Check WORK, WORKDIR or BUILD_TMPDIR."
        case $label in
            project|scratch) build=review; assembly=review ;;
            compiler) build=review ;;
            image) assembly=review ;;
        esac
    fi
}

runtime() {
    local n m u
    n=$(value /proc/sys/user/max_user_namespaces)
    m=$(value /proc/sys/user/max_mnt_namespaces)
    u=$(value /proc/sys/kernel/unprivileged_userns_clone)
    echo "Limits  user=$n mount=$m unprivileged_userns_clone=$u"
    if has unshare && unshare -Ur -m true 2>/dev/null; then echo "User + mount namespace creation succeeded."
    else
        direct=review
        if ! has unshare; then user "Load util-linux unshare and repeat. Namespace creation is untested."; fi
        if [[ $n == 0 || $m == 0 || $u == 0 ]]; then
            admin "A namespace control is zero. Use a permitted node or request a host policy change for rootless execution."
        elif has unshare; then
            review "Namespace trial failed. Check allocation, policy, tool options and quotas before requesting changes."
        fi
    fi
    if [[ ! -c /dev/fuse ]]; then
        direct=review
        admin "No /dev/fuse device visible. Use a permitted node or request device exposure for direct SIF mounts."
    elif (exec 3<>/dev/fuse) 2>/dev/null; then echo "Opened /dev/fuse."
    else
        direct=review
        review "Cannot open /dev/fuse. Check allocation, device access and groups."
    fi
    paths squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs
    if [[ -f $kit_work/squashfuse.sha256 ]]; then
        direct=review
        review "Private SquashFUSE manifest present. Run ./check host to verify the helper and host."
    elif ! has squashfuse_ll && ! has squashfuse; then
        direct=review
        user "Supply SquashFUSE for private direct mounts via module or ./check fetch --squashfuse and ./check squashfuse."
    fi
    if ! has mksquashfs; then assembly=review; user "Supply squashfs-tools for ./check image."; fi
    if ! has unsquashfs; then user "Supply unsquashfs to extract the tar-data test result."; fi
    if ! grep -qw overlay /proc/filesystems && ! has fuse-overlayfs; then
        user "For overlays, check the kernel driver or provide fuse-overlayfs."
    fi
}

extras() {
    local name file ca t
    paths newuidmap newgidmap fakeroot rpmbuild rpm rpm2cpio cpio python3 openssl \
          mpicc cc mpiexec srun sbatch qsub fi_info lmp
    name=$(id -un 2>/dev/null) || name=
    for file in /etc/subuid /etc/subgid; do
        if awk -F: -v u="$name" -v n="$UID" '(($1==u && u!="") || $1==n) && $2~/^[0-9]+$/ && $3~/^[0-9]+$/ && $3>=65536 {ok=1} END {exit !ok}' "$file" 2>/dev/null; then
            echo "  Local range of at least 65536 visible in $file"
        else echo "  No confirmed 65536-ID range in $file. Central mappings possible."; fi
    done
    for t in rpmbuild rpm rpm2cpio cpio; do
        if ! has "$t"; then user "For RPM evaluation select a prepared build environment. A private source build can proceed separately."; break; fi
    done
    ca=${CA_BUNDLE:-}
    if [[ -z $ca ]]; then
        for file in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /var/lib/ca-certificates/ca-bundle.pem /etc/ssl/certs/ca-certificates.crt; do
            if [[ -s $file ]]; then ca=$file; break; fi
        done
    fi
    if [[ -f $ca && -r $ca ]] && grep -q '^-----BEGIN CERTIFICATE-----' "$ca" && ! grep -q 'PRIVATE KEY' "$ca"; then
        echo "  Public CA bundle candidate  $ca  (DoD chain and HTTPS untested)"
    else user "Select an approved public PEM CA_BUNDLE for Python HTTPS."; fi
    echo "  Multi-owner recipes may require site-delegated IDs and authorized mapping helpers."
    echo "  MPI, launchers, Python, fabric libraries and applications can use site modules or managed prefixes."
}

main() {
    local build=candidate assembly=candidate direct=candidate scratch project mode role kit_work=${WORK:-$PWD/work}
    role="unallocated or unknown"
    if [[ -n ${SLURM_JOB_ID:-} ]]; then role="Slurm allocation"
    elif [[ -n ${PBS_JOBID:-} ]]; then role="PBS allocation"; fi
    echo "Target Apptainer $target   $(date -u +%FT%TZ)   $(uname -nrm)   $role"
    grep '^PRETTY_NAME=' /etc/os-release 2>/dev/null
    mode=$(value /proc/sys/crypto/fips_enabled)
    echo "Kernel FIPS flag  $mode"
    case $mode in
        1) echo "Host flag observed. Compiler, provider, starter and image still need verification." ;;
        0) admin "Host FIPS flag is off. Use an approved host or request authorized provisioning for FIPS qualification." ;;
        *) review "Host FIPS flag unknown. Ask security to verify policy before qualification." ;;
    esac
    if [[ ,${GODEBUG:-}, == *,fips140=* || -n ${GOLANG_NATIVE_HOSTFIPS_OVERRIDE+x}${OPENSSL_FORCE_FIPS_MODE+x}${GOLANG_FIPS+x} ]]; then
        review "FIPS override present. Repeat in the unmodified site environment."
        mode=override
    fi
    reference
    echo
    toolchain
    echo
    echo "Storage trials  (nodev alone permits normal executable files)"
    project=$kit_work
    [[ ! -d $project && -d ${project%/*} ]] && project=${project%/*}
    scratch=${BUILD_TMPDIR:-}
    if [[ -z $scratch && -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then scratch=${WORKDIR:-}; fi
    storage project "$project"
    storage scratch "${scratch:-${TMPDIR:-/tmp}}"
    storage compiler "${scratch:-${GOTMPDIR:-${TMPDIR:-/tmp}}}"
    storage image "${scratch:-${APPTAINER_TMPDIR:-${TMPDIR:-/tmp}}}"
    storage /tmp /tmp
    echo
    runtime
    echo
    echo "Optional workflows"
    extras
    section "USER OR APPLICATION TEAM  |  No host privilege needed" "${user_steps[@]}"
    section "HOST ADMIN  |  Only if this node must provide the missing capability" "${host_steps[@]}"
    echo "  System RPM installation, protected mount changes and driver or scheduler policy need site authority."
    section "REVIEW  |  Evidence still needed" "${reviews[@]}"
    echo
    echo "Technical inventory   source=$build   proof-image tools=$assembly   direct SIF=$direct"
    if [[ $mode != 1 ]]; then echo "FIPS qualification on hold. The kit requires an unmodified host flag of 1."; fi
    echo "Candidates still need preflight and real workloads. This survey confers no security approval."
    echo "Next in the kit   ./check assess build   (where compilation is allowed)"
    echo "Upgrade and patch evidence   UPGRADE.md and PATCHES.md"
}

report=
for base in "${WORKDIR:-}" "${HOME:-}" "$PWD"; do
    [[ $base == /* && -d $base && -w $base ]] || continue
    if report=$(mktemp -- "$base/apptainer-survey.XXXXXXXX" 2>/dev/null); then break; fi
done
if [[ -n $report ]] && has tee; then
    main </dev/null | tee "$report" || { echo "Incomplete survey. Check storage." >&2; exit 1; }
    echo "Private report   $report"
else
    main </dev/null
    echo "No private report saved. Use the terminal output."
fi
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
# Optional native and container timings after rebuilding the MPI probe.
# export AP_MPI_TIMING=1

# Separate approved application image. See RESEARCH.md for this site's MPI ABI.
# export RESEARCH_SIF=/shared/images/lammps.sif
# export RESEARCH_SHA256=replace_with_trusted_lowercase_sha256
# export LAMMPS_BIN=/usr/bin/lmp
# Optional host executable instead of the in-image LAMMPS.
# export LAMMPS_HOST_BIN=/shared/apps/lammps/bin/lmp
# export LAMMPS_HOST_SHA256=replace_with_trusted_lowercase_sha256
# Optional check only on sites expecting this provider.
# export RESEARCH_FI_INFO=/opt/fabric/bin/fi_info
# export RESEARCH_FI_PROVIDER=cxi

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
cat > 'jobs/finish.slurm' <<'END_FILE'
#!/usr/bin/env bash
# ./finish submit supplies resources and the private output path.
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit from the shared kit directory}"
exec ./finish worker "$@"
END_FILE
cat > 'scripts/results.sh' <<'END_FILE'
#!/usr/bin/env bash
# Read the receipts for one Slurm trial. ./check status is workspace history.
set -euo pipefail
umask 077
trial=$1
jobs=$trial/jobs.tsv
ids=''
if [[ -s $jobs ]]; then
    ids=$(awk -F '\t' '$2~/^[0-9]+$/ {print $2}' "$jobs" | paste -sd, -)
fi
if [[ -n $ids ]]; then
    if ! squeue --noheader --jobs="$ids" --format='%i %T %P %a %R' > "$trial/queue.txt" 2>/dev/null; then
        echo "Queue information unavailable or jobs have left the queue." > "$trial/queue.txt"
    fi
    if ! sacct -X -n -P -j "$ids" -o JobIDRaw,State,ExitCode,Partition,Account,AllocNodes,Elapsed,NodeList \
            > "$trial/accounting.txt" 2>/dev/null || [[ ! -s $trial/accounting.txt ]]; then
        echo "Accounting unavailable. Verify final scheduler states on site." > "$trial/accounting.txt"
    fi
fi
./check status > "$trial/status.txt" 2>&1 || echo "Workspace status unavailable. See $trial/status.txt."
./check report > "$trial/history.txt" 2>&1 || echo "No complete workspace history."

results() {
    local phase job dir key state
    echo "# Current site trial"
    echo
    echo "Generated $(date -u +%FT%TZ). Only receipts for this trial appear below."
    echo "The workspace history and brief may include earlier jobs. Review each recorded host, job and digest."
    echo
    if [[ -s $trial/checksums.sha256 ]]; then
        head -n 1 "$trial/checksums.sha256" | sed 's/^/Primary SIF  /'
        if ! sha256sum --status -c "$trial/checksums.sha256"; then echo "REVIEW. Saved inputs changed or became unavailable."; fi
    else echo "Login qualification incomplete. No input set pinned."; fi
    if [[ -n $ids ]]; then
        echo
        echo "## Slurm"
        echo
        echo "    Job ID, state, exit, partition, account, nodes, elapsed, host list"
        sed 's/^/    /' "$trial/accounting.txt"
        sed 's/^/    /' "$trial/queue.txt"
    fi
    for phase in login stage one two extras https rpm; do
        dir=$trial/$phase
        job=''
        echo
        echo "## $phase"
        echo
        case $phase in
            one|two|extras)
                if [[ -s $jobs ]]; then job=$(awk -F '\t' -v p="$phase" '$1==p {print $2}' "$jobs"); fi
                if [[ ! $job =~ ^[0-9]+$ ]]; then echo "NOT SUBMITTED"; continue; fi
                scheduler=$(awk -F'|' -v id="$job" '$1==id {print $2; exit}' "$trial/accounting.txt")
                if [[ $scheduler =~ ^[A-Z_]+$ ]]; then echo "Slurm $scheduler"; fi
                if [[ ! -f $dir/host.txt ]]; then
                    echo "Job $job has no receipt yet. Check for a pending, cancelled or failed job."
                    continue
                fi
                if ! grep -Fq "slurm_job=$job " "$dir/host.txt"; then
                    echo "JOB MISMATCH for $job. Disregard these receipts."
                    continue
                fi
                if [[ ! -f $dir/completed ]]; then echo "INCOMPLETE job $job. Inspect the Slurm log."
                elif [[ $(cat "$dir/completed") != 0 ]]; then echo "Job $job recorded failures. See individual results."; fi ;;
        esac
        if [[ ! -f $dir/result.tsv ]]; then echo "UNTESTED"; continue; fi
        sed 's/^/    /' "$dir/host.txt"
        echo
        while IFS=$'\t' read -r key state; do
            [[ $key =~ ^[a-z0-9-]+$ ]] || continue
            printf '    %-20s %s\n' "$key" "$state"
            if [[ -f $dir/$key.log ]]; then
                grep -E '^(\| [[:alnum:]_-]+ \| |System .* and user build |assessment=(source-build|direct-runtime|sif-assembly|rpm-build) |action=|go_fips_enabled=|fips_backend=|inside_image_fips_probe=|[[:space:]]*MPI_(RESULT|TIMING)=|RESEARCH_RESULT=|Advertised commands|Helper names|expected_version=|host_fips=|ERROR |FATAL:)' \
                    "$dir/$key.log" | sort -u | sed 's/^/        /' || :
            fi
        done < "$dir/result.tsv"
    done
    echo
    echo "ASSESSED rows are inventories. Review findings even when a probe returns zero."
    echo "Metadata, provider probes and successful launches do not certify FIPS compliance."
    echo "Confirm actual fabric traffic separately. A missing result is never a pass."
}
results > "$trial/results.md"
cat "$trial/results.md"
python3 -I -S src/snapshot.py "$WORK" "$trial"
echo "Keep this evidence private. Read trial/results.md in the snapshot first."
echo
echo "Short results (paired rows show system/user)"
awk '
    /^## / { section=$2; if (section != "Slurm") printf "\n%s  ",section; next }
    /^NOT SUBMITTED$/ { printf "NOT_SUBMITTED " }
    /^Job [0-9]+ has no receipt/ { printf "NO_RECEIPT " }
    /^Slurm [A-Z_]+$/ { printf "job=%s ",$2 }
    /^(UNTESTED|INCOMPLETE|JOB MISMATCH)/ { printf "%s ",$1 }
    /^    [a-z0-9-]+ +[A-Z-]+$/ { printf "%s=%s ",$1,$2 }
    /^        \| (userns-rw-bind|mpi-[12]|tar-data|build-sif|rebuild-sif|python-install|python-build) \| (PASS|FAIL|BLOCKED|UNTESTED) \| (PASS|FAIL|BLOCKED) \|/ {
        printf "%s=%s/%s ",$2,$4,$6
    }
    END {print ""}
' "$trial/results.md"
END_FILE
cat > 'src/snapshot.py' <<'END_FILE'
"""Save private trial records only. Never execute logs or follow paths from them."""
from contextlib import contextmanager, ExitStack
from hashlib import sha256
import os
from pathlib import Path
import re
import stat
import sys
import tempfile


PHASES = "login stage build one two extras rpm https".split()
RECEIPTS = (r"results\.md|jobs\.tsv|(?:setup|checksums)\.sha256|"
            r"(?:history|status|profile|accounting|queue)\.txt|(?:slurm|pbs)-[\w.-]+\.log")
STEPS = (r"result\.tsv|host\.txt|(?:storage|assess-(?:login|build|compute)|version|host|linkage|"
         r"hello|packages|installed-metadata|login|smoke|wheels|bases|python(?:-online|-build)?|"
         r"rpm|candidate-metadata|rpm-plan|local|tar-data|matrix|installed-test|mpi-build|mpi-pin|"
         r"(?:test|mpi|research)-[12]|build|verify|can-build|fips|preflight|image)\.log")
COMPARISON = (r"summary\.md|(?:system-only|user-only|system-helpers-only|sources)\.txt|"
              r"(?:user|system)\.(?:cli|version|helpers|policy|buildcfg|result|output)|"
              r"build-input\.log|[\w-]+\.(?:system|native|user)\.log|"
              r"(?:images|binaries|workloads|system|user|rocky|alma|ubuntu|"
              r"(?:rocky|alma|ubuntu|python)-(?:user|system)\.sif)\.sha256")
ASSESSMENT = (r"(?:results|actions)\.tsv|(?:namespaces|fuse-device|runtime|mpi-compile|"
              r"(?:work|build|go|image)-exec|host-policy|can-build|rpm-inputs|python|wheels)\.log")
RPM = r"(?:files|requires|scripts)\.txt|packages\.sha256"
MANIFESTS = r"(?:installation|system|mpi|squashfuse|(?:proof|python)(?:-openssl(?:-gcc)?)?)\.sha256"
HISTORY = r"\d{8}T\d{6}Z-(?:build|verify|preflight|can-build|fips)-\w{8}"
# Only these exact references are accepted from trial output. Never recurse.
REFERENCES = (
    ("Comparison summary ", r"comparisons/[\w-]+", "/summary.md", COMPARISON),
    ("assessment_file=", r"assessment\.\w{8}", "/results.tsv", ASSESSMENT),
    ("rpm_workspace=", r"rpm\.\w{8}", "", RPM),
    ("Private site summary ", r"site-evidence\.\w{8}", "/summary.md", r"(?:summary|brief)\.md"),
)


@contextmanager
def directory(path):
    """Open a canonical absolute directory without following any symlink."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", flags)
    try:
        for part in path.parts[1:]:
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


def read_text(fd, name):
    with os.fdopen(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd), "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError("expected one regular file")
        data = stream.read().decode("utf-8")
        if "\0" in data or "-----BEGIN " in data:
            raise ValueError("binary or PEM data")
        return data


def snapshot(work, trial):
    if (not work.is_absolute() or ".." in work.parts or trial.parent != work
            or not re.fullmatch(r"finish\.\w{8}", trial.name, re.ASCII)):
        raise ValueError("expected an absolute WORK and its finish.XXXXXXXX directory")
    for path in (work, trial):
        with directory(path) as fd:
            info = os.fstat(fd)
            if info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise ValueError("WORK and trial must be private directories you own")

    out = Path(tempfile.mkdtemp(prefix="evidence.", dir=str(work)))
    missing, hashes, related = [], [], {}

    def save(relative, text):
        target = out / relative
        target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        data = text.encode("utf-8")
        with target.open("xb") as stream:
            stream.write(data)
        hashes.append("{}  {}\n".format(sha256(data).hexdigest(), relative))

    def references(text, receipt):
        for line in text.splitlines():
            for prefix, pattern, tail, allow in REFERENCES:
                if not line.startswith(prefix):
                    continue
                match = re.fullmatch(re.escape(prefix + str(work) + "/") + "(" + pattern + ")" +
                                     re.escape(tail), line, re.ASCII)
                if match:
                    related[match[1]] = (allow, tail)
                else:
                    missing.append("{} ignored an unexpected reference".format(receipt))

    def collect(path, dest, allow, required=(), scan=False):
        with ExitStack() as stack:
            try:
                fd = stack.enter_context(directory(path))
                names = set(os.listdir(fd))
            except OSError as exc:
                if required or not isinstance(exc, FileNotFoundError):
                    missing.append("{} unavailable or unsafe".format(dest))
                return set()
            for name in sorted(names | set(required)):
                if not re.fullmatch(allow, name, re.ASCII):
                    continue
                relative = Path(dest) / name
                try:
                    text = read_text(fd, name)
                except (OSError, ValueError):
                    missing.append("{} unavailable or unsafe".format(relative))
                    continue
                save(relative, text)
                if scan and (name.endswith(".log") or name == "status.txt"):
                    references(text, relative)
                if name == "result.tsv":
                    for row in text.splitlines():
                        label, _, state = row.partition("\t")
                        log = label + ".log"
                        if (state in ("PASS", "FAIL", "REVIEW", "METADATA", "DRY-RUN", "INVENTORIED", "ASSESSED")
                                and log not in names and re.fullmatch(STEPS, log, re.ASCII)):
                            missing.append("{} missing".format(Path(dest) / log))
            return names

    names = collect(trial, "trial", RECEIPTS, ("results.md", "status.txt", "history.txt"), True)
    for phase in PHASES:
        if phase in names:
            collect(trial / phase, "trial/" + phase, STEPS, ("result.tsv", "host.txt"), True)
    for folder, (allow, tail) in sorted(related.items()):
        needed = ("summary.md", "brief.md") if folder.startswith("site-evidence.") else (
            (tail[1:],) if tail else ("packages.sha256",))
        collect(work / folder, folder, allow, needed)
    collect(work, "manifests", MANIFESTS)
    collect(work / "libseccomp", "manifests/libseccomp", r"files\.sha256")
    collect(work / "logs", "historical", HISTORY)
    if missing:
        save("missing.txt", "\n".join(missing) + "\n")
        print("Review skipped or missing evidence in", out / "missing.txt")
    with (out / "SHA256SUMS").open("x", encoding="utf-8") as sums:
        sums.writelines(sorted(hashes))
    print("Private snapshot", out)


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 3:
        sys.exit("Usage: snapshot.py WORK TRIAL")
    try:
        snapshot(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError) as error:
        sys.exit("Cannot save snapshot. {}".format(error))
END_FILE
cat > 'scripts/assess.sh' <<'END_FILE'
# shellcheck shell=bash
# Inventory the current host. One failed capability must not mask the others.
assess_row() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$assessment/results.tsv"
    printf 'assessment=%s result=%s note=%s\n' "$1" "$2" "$3"
}

assess_action() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$assessment/actions.tsv"
    printf 'action=%s owner=%s note=%s\n' "$1" "$2" "$3"
}

# A blocked operation is not by itself evidence that host policy must change.
assess_direct_runtime() {
    local namespaces device helpers path ns_disabled=0
    for path in /proc/sys/user/max_user_namespaces /proc/sys/user/max_mnt_namespaces \
                /proc/sys/kernel/unprivileged_userns_clone; do
        if [[ -r $path ]]; then
            printf 'namespace_limit=%s value=%s\n' "${path##*/}" "$(<"$path")"
            if [[ $(<"$path") == 0 ]]; then ns_disabled=1; fi
        fi
    done
    assess_trial namespaces probe_namespaces
    namespaces=$trial
    if [[ $namespaces == ok ]]; then
        assess_row namespaces OBSERVED "Created user and mount namespaces as this account."
    elif grep -qx 'namespace_probe=missing-tool' "$assessment/namespaces.log"; then
        assess_row namespaces REVIEW "Cannot measure namespaces without unshare."
        assess_action namespaces USER_SPACE "Load util-linux with unshare and repeat this check."
    else
        assess_row namespaces BLOCKED "Namespace trial failed. Inspect namespaces.log."
        if [[ $ns_disabled == 1 ]]; then
            assess_action namespaces HOST_ADMIN "A namespace limit is zero. Only an authorized host operator can change that policy. Check another permitted node first."
        else
            assess_action namespaces SITE_REVIEW "Check allocation, quotas, unshare options and site restrictions before requesting a kernel policy change."
        fi
    fi
    assess_trial fuse-device probe_fuse_device
    device=$trial
    if [[ $device == ok ]]; then
        assess_row fuse-device OBSERVED "Opened /dev/fuse for the direct SIF path."
    else
        assess_row fuse-device BLOCKED "Cannot open /dev/fuse here. Inspect fuse-device.log."
        if grep -qx 'fuse_device=absent' "$assessment/fuse-device.log"; then
            assess_action fuse-device HOST_ADMIN "Use a node exposing /dev/fuse or ask the host operator to provision it for this node class."
        else
            assess_action fuse-device SITE_REVIEW "Check node access, device policy and group membership. A helper alone cannot grant device access."
        fi
    fi
    assess_trial runtime probe_runtime_tools
    helpers=$trial
    if [[ $helpers == ok ]]; then
        assess_row mount-helpers OBSERVED "Filesystem helper checks passed."
    else
        assess_row mount-helpers BLOCKED "See runtime.log for missing or unusable userspace helpers."
        assess_action mount-helpers USER_SPACE "Load approved tools or build private SquashFUSE. Check fuse-overlayfs if the driver is requested."
    fi
    if [[ $namespaces == ok && $device == ok && $helpers == ok && $work_ok == ok && $gate != BLOCKED ]]; then
        assess_row direct-runtime "$gate" "Test actual mounts and binds with a SIF."
    else
        assess_row direct-runtime BLOCKED "Review namespaces, fuse-device, mount-helpers, private-work and host-policy separately."
    fi
}

# A conditional around a shell function suppresses errexit inside it. Run the
# probe separately so intermediate failures (including bad digests) still stop it.
assess_trial() {
    local file=$assessment/$1.log
    shift
    (set -e; "$@") > "$file" 2>&1 &
    if wait "$!"; then trial=ok
    else trial=failed; printf 'assessment_detail=%s\n' "$file"; tail -n 3 "$file" || :; fi
}

assess_exec() (
    local parent=$1
    [[ $parent == /* && -d $parent && -w $parent && -x $parent ]] || return 1
    dir=$(mktemp -d "$parent/apptainer-assess.XXXXXXXX")
    trap 'rm -f -- "$dir/exec-test"; rmdir -- "$dir"' EXIT
    cp "$(type -P true)" "$dir/exec-test"
    "$dir/exec-test"
)

assess_mapping() {
    local db=$1
    [[ -r $db ]] && awk -F: -v account="$(id -un 2>/dev/null || echo "$UID")" -v uid="$UID" '
        ($1 == account || $1 == uid) && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $3 >= 65536 { ok=1 }
        END { exit !ok }' "$db"
}

assess_python() {
    select_ca
    python3 -I -S -c 'import ssl,sys
if sys.version_info < (3,10) or sys.implementation.name != "cpython":
    raise SystemExit("Load CPython 3.10+ for the Python fixture.")
ctx = ssl.create_default_context(cafile=sys.argv[1])
count = ctx.cert_store_stats()["x509_ca"]
print("python=%s ssl=%s trusted_ca_count=%d" % (sys.version.split()[0], ssl.OPENSSL_VERSION, count))
if not count: raise SystemExit("No trusted CA in bundle")' "$CA_BUNDLE"
}

assess_wheels() {
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
}

assess_rpm_deps() {
    local cmd
    for cmd in rpmbuild rpm rpm2cpio cpio; do
        command -v "$cmd" || die "Missing $cmd"
    done
    for cmd in gcc make libseccomp-devel pkgconfig; do
        rpm -q --whatprovides "$cmd" || die "Check the spec requirement for $cmd."
    done
}

assess_go() {
    local selected label loaded ref embedded loaded_version rc=0
    loaded=$(type -P go || :)
    selected=$loaded
    label=PATH
    if [[ -n $loaded ]]; then
        loaded_version=$(GOTOOLCHAIN=local GOPROXY=off GOWORK=off "$loaded" version 2>/dev/null || echo unknown)
        printf 'path_go=%s version=%s\n' "$loaded" "${loaded_version#go version }"
    else echo "path_go=absent"; fi
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        label=staged
        selected=$WORK/toolchain/bin/go
        if [[ ! -x $selected ]]; then
            assess_row go-compiler REVIEW "Staged Go selected. The build assessment verifies the archive and checks the actual compiler."
            return
        fi
    fi
    if [[ -z $selected ]]; then
        assess_row go-compiler REVIEW "No Go on PATH. Existing runtimes can still execute without a compiler."
        assess_action go-compiler USER_SPACE "For source builds load an approved Go >=1.26.10 module or select a managed prefix."
        return
    fi
    local version
    version=$(GOTOOLCHAIN=local GOWORK=off GOPROXY=off "$selected" version 2>/dev/null) || version=unavailable
    printf 'selected_go=%s compiler=%s source_minimum=1.26.10\n' "$label" "${version#go version }"
    go_version_floor "${version#go version }" || rc=$?
    if [[ $rc == 1 ]]; then
        old_compiler=1
        assess_row go-compiler BLOCKED "Selected compiler is too old for the pinned source. Existing binaries have their own embedded toolchain."
        assess_action go-compiler USER_SPACE "Load approved Go >=1.26.10 in the build environment and reassess. No OS upgrade implied."
    elif [[ $rc == 2 ]]; then
        assess_row go-compiler REVIEW "Unrecognized Go version. Check the selected executable."
        assess_action go-compiler USER_SPACE "Check the Go module or managed compiler prefix."
    else
        assess_row go-compiler OBSERVED "Version meets the source minimum. The build probe checks cgo and the provider."
    fi
    ref=${SYSTEM_APPTAINER:-$(type -P apptainer || :)}
    if [[ -n $ref && -f $ref ]]; then
        embedded=$(GOTOOLCHAIN=local GOWORK=off GOPROXY=off "$selected" version -m "$ref" 2>/dev/null) || embedded=unavailable
        printf 'reference_build_go=%s\n' "${embedded%%$'\n'*}"
    fi
}

assess_inputs() {
    local cmd missing=''
    for cmd in make gcc pkg-config tar gzip sha256sum awk sed grep; do
        if ! type -P "$cmd" >/dev/null; then missing+=" $cmd"; fi
    done
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        [[ -r $ROOT/dist/$GO_ARCHIVE ]] || missing+=" $GO_ARCHIVE"
    elif ! type -P go >/dev/null; then missing+=" go"; fi
    [[ -r $ROOT/dist/$ARCHIVE ]] || missing+=" $ARCHIVE"
    if [[ -n $missing ]]; then
        assess_row source-inputs REVIEW "Missing commands or local archives:$missing"
        assess_action source-inputs USER_SPACE "Stage sources or supply the missing build tools via private or managed prefixes."
    else
        assess_row source-inputs OBSERVED "Commands and archives visible. Run the build assessment to check hashes, versions and headers."
    fi
    if [[ -f $WORK/libseccomp/files.sha256 ]]; then
        assess_row libseccomp OBSERVED "Private libseccomp manifest found. The build probe verifies its files and tests linking."
    elif pkg-config --atleast-version=2.3.1 libseccomp 2>/dev/null; then
        assess_row libseccomp OBSERVED "Development metadata visible via pkg-config. Confirm by compiling the build probe."
    else
        assess_row libseccomp REVIEW "No development metadata detected for this account."
        assess_action libseccomp USER_SPACE "Select a shared libseccomp module or use ./check fetch --seccomp and ./check seccomp before the source build."
    fi
}

assess_mpi() {
    local wrapper=${MPICC:-mpicc} launcher=${MPI_LAUNCHER:-}
    if [[ -z $launcher && -n ${SLURM_JOB_ID:-} ]]; then launcher=srun; fi
    if [[ -z $launcher && -n ${PBS_JOBID:-} ]]; then launcher=mpiexec; fi
    printf 'mpi_wrapper=%s launcher=%s\n' "$(type -P "$wrapper" || echo absent)" "${launcher%% *}"
    if [[ $compile == 1 && $gate != BLOCKED && $scratch_ok == ok ]] && type -P "$wrapper" >/dev/null; then
        assess_trial mpi-compile assess_mpi_compile "$wrapper"
        if [[ $trial == ok ]]; then
            assess_row mpi-compile "$gate" "Compiled the kit MPI program. No ranks were launched."
        else
            assess_row mpi-compile BLOCKED "Select the matching compiler wrapper and headers."
            assess_action mpi-compile USER_SPACE "Check the loaded MPI stack, wrapper and link flags."
        fi
    else
        assess_row mpi-compile REVIEW "Check MPICC on the build host or provide a verified prebuilt MPI program."
        if ! type -P "$wrapper" >/dev/null; then
            assess_action mpi-compile USER_SPACE "Select or build a compatible MPI stack in an authorized prefix, then set MPICC."
        fi
    fi
    if [[ -n $launcher ]] && type -P "${launcher%% *}" >/dev/null; then
        assess_row mpi-launch OBSERVED "Launcher visible. Placement and process manager compatibility require an allocation test."
    else
        assess_row mpi-launch REVIEW "Run inside an allocation with a matching launcher."
        if [[ -n $launcher ]]; then assess_action mpi-launch USER_SPACE "Load a compatible launcher client or configure MPI_LAUNCHER."; fi
    fi
    if type -P fi_info >/dev/null || pkg-config --exists libfabric 2>/dev/null; then
        assess_row libfabric OBSERVED "fi_info or libfabric metadata visible. Confirm provider use in a two-node workload."
    else
        assess_row libfabric REVIEW "MPI may use another transport."
        assess_action libfabric USER_SPACE "If required, select a compatible userspace libfabric and provider stack. Check device access in an allocation."
    fi
}

assess_mpi_compile() {
    prepare_build_tmp
    "$1" -O2 "$ROOT/src/mpi.c" -o "$assessment/mpi-probe"
    test -x "$assessment/mpi-probe"
}

assess_host() {
    local role=${1:-auto} compile=${ASSESS_COMPILE:-} assessment trial gate=CANDIDATE
    local scratch tmp gotmp imgtmp work_ok scratch_ok go_ok img_ok build=REVIEW cmd missing='' old_compiler=0
    case $role in
        auto) role=login; if [[ -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then role=compute; fi ;;
        login|compute|build) ;;
        *) die "Usage: ./check assess [login|compute|build]" ;;
    esac
    if [[ -z $compile ]]; then compile=0; if [[ $role == build ]]; then compile=1; fi; fi
    [[ $compile =~ ^[01]$ ]] || die "ASSESS_COMPILE must be 0 or 1."
    assessment=$(mktemp -d "$WORK/assessment.XXXXXXXX")
    printf 'assessment_role=%s compile=%s\nassessment_file=%s/results.tsv\n' "$role" "$compile" "$assessment"
    printf 'capability\tresult\tnote\n' > "$assessment/results.tsv"
    printf 'issue\towner\tnext_step\n' > "$assessment/actions.tsv"
    printf 'assessment_actions=%s/actions.tsv\n' "$assessment"
    printf 'existing_apptainer=%s (optional reference)\n' "$(type -P apptainer || echo absent)"
    storage_info
    scratch=$(build_tmp_parent)
    tmp=${scratch:-${TMPDIR:-/tmp}}
    gotmp=${scratch:-${GOTMPDIR:-$tmp}}
    imgtmp=${scratch:-${APPTAINER_TMPDIR:-$tmp}}
    assess_trial work-exec assess_exec "$WORK"
    work_ok=$trial
    assess_trial build-exec assess_exec "$tmp"
    scratch_ok=$trial
    assess_trial go-exec assess_exec "$gotmp"
    go_ok=$trial
    assess_trial image-exec assess_exec "$imgtmp"
    img_ok=$trial
    printf 'work_exec=%s build_tmp_exec=%s go_tmp_exec=%s image_tmp_exec=%s\n' "$work_ok" "$scratch_ok" "$go_ok" "$img_ok"
    if [[ $work_ok == ok ]]; then assess_row private-work OBSERVED "Created and executed a file in private WORK."
    else assess_row private-work BLOCKED "Choose shared executable WORK where the account can create files."; fi
    if [[ $work_ok != ok || $scratch_ok != ok || $go_ok != ok || $img_ok != ok ]]; then
        assess_action scratch USER_SPACE "Select an allowed executable WORK and scratch location. Ask for provisioning only if none is available."
    fi

    assess_trial host-policy host_policy
    if [[ $trial != ok ]]; then gate=BLOCKED
    elif [[ $REQUIRE_HOST_FIPS != 1 ]]; then gate=LAB_ONLY; fi
    grep '^host_fips=' "$assessment/host-policy.log" || :
    case $gate in
        BLOCKED)
            assess_row host-policy BLOCKED "Inspect host-policy.log for this kit's FIPS gate."
            if grep -q '^host_fips=0 ' "$assessment/host-policy.log"; then
                assess_action host-fips HOST_ADMIN "Use a FIPS-enabled host. Only authorized provisioning can change the system FIPS configuration."
            elif grep -Eq 'GODEBUG fips140 override|FIPS test override' "$assessment/host-policy.log"; then
                assess_action go-environment USER_SPACE "Review the shell override and retest the intended compiled defaults."
            else
                assess_action host-fips SECURITY_REVIEW "Confirm the host flag and vendor policy. An unknown flag cannot establish compliance."
            fi ;;
        LAB_ONLY) assess_row host-policy LAB_ONLY "Host FIPS enforcement disabled. Exclude from site qualification." ;;
        *) assess_row host-policy OBSERVED "Host policy gate passed. Provider behavior and approval are separate." ;;
    esac

    assess_go
    assess_inputs
    if [[ $old_compiler == 1 ]]; then
        build=BLOCKED
        assess_row source-build "$build" "Select an approved compatible compiler. Check host policy separately."
    elif [[ $gate == BLOCKED || $work_ok != ok || $scratch_ok != ok || $go_ok != ok ]]; then
        build=BLOCKED
        assess_row source-build "$build" "Check host policy and executable WORK, TMPDIR and GOTMPDIR."
    elif [[ $compile == 0 ]]; then
        assess_row source-build REVIEW "Run ./check assess build where compilation is allowed."
    else
        assess_trial can-build "$ROOT/check" can-build
        if [[ $trial == ok ]]; then
            build=$gate
            assess_row source-build "$build" "Source hash, compiler, headers, libseccomp and Go probe passed. Next run ./check build."
        else
            build=BLOCKED
            assess_row source-build "$build" "Inspect can-build.log for missing input, development tools or FIPS probe failure."
            if grep -Ei 'FIPS|OpenSSL' "$assessment/can-build.log" | grep -Eq 'ERROR |failed|enabled=false'; then
                assess_action source-provider SECURITY_REVIEW "Check the exact compiler and approved provider against the build probe log."
            else
                assess_action source-build USER_SPACE "Check local files, compilers, headers and library paths before requesting host changes."
            fi
        fi
    fi

    for cmd in mksquashfs ldd install; do
        if ! type -P "$cmd" >/dev/null; then missing+=" $cmd"; fi
    done
    if [[ ${PROOF_OPENSSL:-0} == 1 ]]; then
        if ! type -P rpm >/dev/null; then missing+=" rpm"; fi
        [[ -x /usr/bin/openssl ]] || missing+=" /usr/bin/openssl"
        [[ -r /lib64/libcrypto.so.3 ]] || missing+=" libcrypto.so.3"
        [[ -r /usr/lib64/ossl-modules/fips.so ]] || missing+=" fips.so"
        [[ -r /etc/pki/tls/openssl.cnf ]] || missing+=" openssl.cnf"
        if [[ ${PROOF_GCC:-0} == 1 && ! -x /usr/bin/gcc ]]; then missing+=" /usr/bin/gcc"; fi
    fi
    if [[ $gate == BLOCKED || $img_ok != ok || $work_ok != ok || -n $missing ]]; then
        assess_row sif-assembly BLOCKED "Check policy and storage. Missing tools or files:${missing:- none}."
    else assess_row sif-assembly "$gate" "Local assembly inputs only. Use ./check image after building the private CLI."; fi

    if [[ -n $missing ]]; then assess_action sif-tools USER_SPACE "Select suitable tools and an approved image profile for this OS. Check any required vendor files with the site."; fi
    assess_direct_runtime
    if assess_mapping /etc/subuid && assess_mapping /etc/subgid &&
       type -P newuidmap >/dev/null && type -P newgidmap >/dev/null; then
        assess_row multi-id OBSERVED "Local subordinate ranges and tools visible. A recipe must test effective permission."
    else
        assess_row multi-id REVIEW "Optional for multi-owner recipes. Centrally managed mappings may be invisible."
        assess_action multi-id SITE_REVIEW "Only for multi-ID recipes, check delegated IDs and authorized mapping helpers. Single-owner builds can proceed independently."
    fi

    assess_trial rpm-inputs assess_rpm_deps
    if [[ $trial != ok ]]; then
        assess_row rpm-build BLOCKED "The evaluation spec needs RPM tools and registered BuildRequires. See rpm-inputs.log."
        assess_action rpm-build USER_SPACE "Choose a matching prepared RPM build environment. This does not block a private source build."
    else assess_row rpm-build "$build" "RPM tools and development providers visible. Source checks also required."; fi
    assess_trial python assess_python
    if [[ $trial == ok ]]; then
        cat "$assessment/python.log"
        assess_row python-ca OBSERVED "Host CPython and public trust bundle loaded. No DoD chain or HTTPS test."
    else
        assess_row python-ca REVIEW "Check Python version, SSL support and CA_BUNDLE."
        assess_action python-ca USER_SPACE "Select CPython and a site-approved public CA bundle for this application."
    fi
    assess_trial wheels assess_wheels
    if [[ $trial == ok ]]; then assess_row offline-wheels OBSERVED "Both pinned wheel digests match."
    else
        assess_row offline-wheels REVIEW "No verified staged wheel pair."
        assess_action offline-wheels USER_SPACE "For the Python example use ./check fetch --python on a connected host."
    fi
    assess_mpi
    echo "Assessment complete. PASS means the inventory ran. Review each result before scheduling work."
}
END_FILE
cat > 'scripts/packages.sh' <<'END_FILE'
# shellcheck shell=bash
# Discover what this account can see. Never request installation or change repos.
package_cli() {
    local role=$1 path=$2 owner release
    if [[ -z $path ]]; then printf 'package_cli=%s absent\n' "$role"; return; fi
    if [[ ! -f $path || ! -x $path ]]; then
        printf 'package_cli=%s path=%s unavailable\n' "$role" "$path"
        return
    fi
    path=$(readlink -f "$path") || return 1
    release=$("$path" version 2>/dev/null) || release=unavailable
    owner=$(rpm -qf --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}' "$path" 2>/dev/null) || owner=unconfirmed
    printf 'package_cli=%s path=%s version=%s rpm_owner=%s\n' "$role" "$path" "${release%%$'\n'*}" "$owner"
}

# DNF 4 and 5 both provide repoquery. Ask the resolver for the highest EVR
# of each architecture instead of sorting package releases as strings.
package_dnf_rows() {
    local tool=$1 mode=--cacheonly
    if [[ $2 == --refresh ]]; then mode=--refresh; fi
    "$tool" -q "$mode" repoquery --available --latest-limit=1 \
        --queryformat '%{name}|%{evr}|%{arch}|%{repoid}'$'\n' apptainer
}

package_zypp_rows() {
    # A successful metadata query with no matches returns ZYPPER_EXIT_INF_CAP_NOT_FOUND.
    local xml rc=0
    xml=$(zypper --non-interactive --no-refresh --xmlout search --details --match-exact --type package apptainer) || rc=$?
    if [[ $rc == 104 ]]; then return 0; fi
    [[ $rc == 0 ]] || return "$rc"
    printf '%s\n' "$xml" |
        python3 -I -S -c '
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.stdin)
for node in root.iter("solvable"):
    item = node.attrib
    if item.get("kind") != "package" or item.get("name") != "apptainer":
        continue
    repo = item.get("repository", "")
    if repo in ("", "(System Packages)", "System Packages", "@System"):
        continue
    print("|".join(("apptainer", item["edition"], item["arch"], repo)))
'
}

package_inventory() (
    set -o pipefail
    export LC_ALL=C
    local mode=${1:-} manager arch installed name evr native vendor src cli rows repo latest='' source=''
    local pin_match=no current='' installed_match=absent rc upstream
    [[ -z $mode || $mode == --refresh ]] || die "Usage: ./check packages [--refresh]"
    arch=$(uname -m)
    printf 'kit_source_target=%s native_arch=%s\n' "$VERSION" "$arch"
    cli=$(type -P apptainer || :)
    package_cli PATH "$cli"
    if [[ -n ${SYSTEM_APPTAINER:-} && $SYSTEM_APPTAINER != "$cli" ]]; then
        package_cli reference "$SYSTEM_APPTAINER"
    fi
    if [[ -n ${RPM_APPTAINER:-} && $RPM_APPTAINER != "$cli" ]]; then
        package_cli rpm-test "$RPM_APPTAINER"
    fi
    if [[ -x $APP ]]; then package_cli private "$APP"; fi
    command -v rpm >/dev/null || die "RPM inventory unavailable. No rpm command on this host."
    installed=$(rpm -qa --qf '%{NAME}|%{EPOCHNUM}:%{VERSION}-%{RELEASE}|%{ARCH}|%{VENDOR}|%{SOURCERPM}\n' 'apptainer*') ||
        die "Could not read the installed RPM database."
    while IFS='|' read -r name evr native vendor src; do
        [[ -n $name ]] || continue
        evr=${evr#0:}
        printf 'installed_rpm=%s evr=%s arch=%s vendor=%s source_rpm=%s\n' "$name" "$evr" "$native" "$vendor" "$src"
        if [[ $name == apptainer && $native == "$arch" ]]; then
            if [[ -n $current ]]; then current=multiple; else current=$evr; fi
        fi
    done <<< "$installed"
    printf 'installed_apptainer_native=%s\n' "${current:-absent}"
    if command -v zypper >/dev/null; then
        manager=zypper
    elif command -v dnf >/dev/null; then
        manager=dnf
    elif command -v yum >/dev/null; then
        manager=yum
    else
        die "Repository candidate unknown. No zypper, dnf or DNF-compatible yum."
    fi
    printf 'package_manager=%s metadata=%s\n' "$manager" "${mode:-cache-only}"
    # Error details from repository plugins can contain private URLs. Do not
    # include them in the site evidence. A failed query never proves absence.
    if [[ $manager == zypper ]]; then
        [[ -z $mode ]] || die "This SUSE inventory uses the site cache only. Ask the administrator to refresh it, then use ./check packages."
        command -v python3 >/dev/null || die "Load Python 3 for parsing zypper XML."
        rows=$(package_zypp_rows 2>/dev/null) || die "Candidate unknown. Review cached zypper metadata and repository access."
    else
        rows=$(package_dnf_rows "$manager" "$mode" 2>/dev/null) ||
            die "Candidate unknown. Check repository access and repoquery support. See PACKAGES.md."
    fi
    while IFS='|' read -r name evr native repo; do
        [[ $name == apptainer && $native == "$arch" && -n $repo && $repo != @System ]] || continue
        evr=${evr#0:}
        [[ $evr =~ ^[0-9][a-zA-Z0-9_.:+~^-]*-[a-zA-Z0-9_.+~^]+$ ]] || die "Unrecognized RPM edition in package results."
        if [[ $repo == *://* || $repo == *@* ]]; then repo=redacted; fi
        printf 'repository_rpm=apptainer evr=%s arch=%s repo=%s\n' "$evr" "$native" "$repo"
        if [[ -n $latest && $evr != "$latest" ]]; then
            [[ $manager == zypper ]] || die "Conflicting latest results from repoquery. Review the package list."
            rc=0
            zypper --non-interactive --no-refresh versioncmp "$evr" "$latest" >/dev/null 2>&1 || rc=$?
            case $rc in
                11) ;;  # First version is newer.
                12) continue ;;
                0) source="$source, $repo"; continue ;;
                *) die "zypper could not compare repository editions." ;;
            esac
        elif [[ -n $latest ]]; then
            source="$source, $repo"
            continue
        fi
        latest=$evr
        source=$repo
    done <<< "$rows"
    [[ -n $latest ]] || die "No native apptainer candidate confirmed in visible metadata. Check the site mirror and cache."
    upstream=${latest#*:}
    upstream=${upstream%-*}
    if [[ $upstream == "$VERSION" ]]; then pin_match=yes; fi
    if [[ $current == multiple ]]; then installed_match=multiple
    elif [[ $current == "$latest" ]]; then installed_match=yes
    elif [[ -n $current ]]; then installed_match=no; fi
    printf 'latest_visible_rpm=apptainer evr=%s arch=%s repo=%s\n' "$latest" "$arch" "$source"
    printf 'installed_matches_visible_evr=%s visible_version_matches_kit=%s\n' "$installed_match" "$pin_match"
    echo "Inventory only. Cache age, site policy, signatures, dependencies, runtime behavior and FIPS approval require separate review."
)
END_FILE
cat > 'scripts/research.sh' <<'END_FILE'
# shellcheck shell=bash
# The research image is independent of the primary shell proof. An environment
# module that works on one rank may be absent on another, so compare settings.
research_profile() {
    printf '%s\0' "${RESEARCH_SIF:-}" "${LAMMPS_BIN:-/usr/bin/lmp}" \
        "${LAMMPS_HOST_BIN:-}" "${LAMMPS_HOST_SHA256:-}" "${MPI_BINDS:-}" "${MPI_LIBDIRS:-}" \
        "${FI_PROVIDER:-}" "${RESEARCH_FI_PROVIDER:-}" "${RESEARCH_FI_INFO:-fi_info}" \
        "${OVERLAY_MODE:-auto}" | sha256sum | awk '{print $1}'
}

research_inputs() {
    local item
    local -a mounts
    [[ ${RESEARCH_SIF:-} =~ ^/[A-Za-z0-9_./+-]+$ && ${RESEARCH_SHA256:-} =~ ^[0-9a-f]{64}$ ]] ||
        die "Set RESEARCH_SIF and its trusted RESEARCH_SHA256. See RESEARCH.md."
    verify "$RESEARCH_SIF" "$RESEARCH_SHA256"
    [[ ${LAMMPS_BIN:-/usr/bin/lmp} =~ ^/[A-Za-z0-9_./+-]+$ ]] || die "LAMMPS_BIN must be an absolute in-image path."
    if [[ -n ${LAMMPS_HOST_BIN:-} ]]; then
        [[ $LAMMPS_HOST_BIN =~ ^/[A-Za-z0-9_./+-]+$ && -x $LAMMPS_HOST_BIN &&
           ${LAMMPS_HOST_SHA256:-} =~ ^[0-9a-f]{64}$ ]] || die "Set a trusted executable and LAMMPS_HOST_SHA256."
        verify "$LAMMPS_HOST_BIN" "$LAMMPS_HOST_SHA256"
    fi
    if [[ -n ${MPI_BINDS:-} ]]; then
        IFS=, read -r -a mounts <<< "$MPI_BINDS"
        for item in "${mounts[@]}"; do
            [[ $item =~ ^/[A-Za-z0-9_./+-]+:/[A-Za-z0-9_./+-]+:ro$ ]] ||
                die "Use comma-separated absolute source:destination:ro paths in MPI_BINDS."
        done
    fi
    [[ -z ${MPI_LIBDIRS:-} || $MPI_LIBDIRS =~ ^/[A-Za-z0-9_./+-]+(:/[A-Za-z0-9_./+-]+)*$ ]] ||
        die "Use colon-separated absolute library directories in MPI_LIBDIRS."
}

research_rank() {
    [[ $# == 5 && $1 =~ ^[12]$ && $2 =~ ^(system|user)$ ]] || die "Use ./check research 1 or 2."
    local runtime_role=$2 scratch host bin=${LAMMPS_BIN:-/usr/bin/lmp}
    local -a cli opts=(--userns --no-home --no-mount cwd --pwd /)
    [[ $3 == "${RESEARCH_SHA256:-}" && $5 == "$(research_profile)" ]] ||
        die "Rank settings differ from launcher. Check module and environment propagation."
    research_inputs
    verify "$ROOT/src/lj.in" "$4"
    if [[ $runtime_role == system ]]; then
        check_system
        APP=$SYSTEM_BIN
    else
        verify_install
    fi
    runtime_checks
    scratch=$(mktemp -d "$WORK/lj.XXXXXXXX")
    configure_exec "$scratch"
    host=$(hostname -s)
    opts+=(--bind "$ROOT/src/lj.in:/proof/lj.in:ro")
    if [[ -n ${LAMMPS_HOST_BIN:-} ]]; then
        bin=/proof/lmp
        opts+=(--bind "$LAMMPS_HOST_BIN:$bin:ro")
    fi
    if [[ -n ${MPI_BINDS:-} ]]; then opts+=(--bind "$MPI_BINDS"); fi
    if [[ -n ${MPI_LIBDIRS:-} ]]; then export APPTAINERENV_LD_LIBRARY_PATH=$MPI_LIBDIRS; fi
    # Preserve PMI and fabric variables supplied by the launcher. Only a
    # requested provider query is mandatory. fi_info cannot prove actual use.
    # shellcheck disable=SC2016
    "${cli[@]}" exec "${opts[@]}" "$RESEARCH_SIF" /bin/sh -ec '
        test "$(id -u)" = "$1" && test "$1" != 0 || exit 21
        machine=$(cat /proc/sys/kernel/hostname)
        test "${machine%%.*}" = "$2" || exit 22
        test -x "$3" || { echo "Missing LAMMPS executable $3" >&2; exit 23; }
        export OMP_NUM_THREADS=1
        printf "rank_host=%s inside_uid=%s FI_PROVIDER=%s\n" "$2" "$1" "${FI_PROVIDER:-auto}"
        if command -v ldd >/dev/null; then ldd "$3" || echo "No dynamic dependency report"; fi
        if test -n "$4"; then
            providers=$("$5" -p "$4")
            printf "%s\n" "$providers"
            found=no
            while read -r field value rest; do
                if test "$field" = provider: && test "${value%%;*}" = "$4"; then found=yes; fi
            done <<PROVIDERS
$providers
PROVIDERS
            test "$found" = yes || { echo "Provider $4 unavailable" >&2; exit 24; }
            printf "advertised_provider=%s\n" "$4"
        fi
        exec "$3" -in /proof/lj.in -log none -echo none
    ' check "$UID" "$host" "$bin" "${RESEARCH_FI_PROVIDER:-}" "${RESEARCH_FI_INFO:-fi_info}"
    printf 'AP_LJ_NODE host=%s\n' "$host"
}

# LAMMPS prints the processor grid and final marker once per MPI world. Two
# independent serial launches must never qualify as a two-process calculation.
research_result() {
    LC_ALL=C awk -v expected="$1" -v side="$2" '
        /AP_LJ_NODE host=/ {
            sub(/^.*AP_LJ_NODE host=/,"")
            if ($1 !~ /^[a-zA-Z0-9_.-]+$/) bad=1
            if (!seen[$1]++) hosts++
            done++
        }
        /2 by 1 by 1 MPI processor grid/ {grid++}
        /AP_LJ_DONE / {
            results++
            if ($0 !~ /AP_LJ_DONE step=10 atoms=384 energy=/) bad=1
            sub(/^.* energy=/,"")
            if ($1 !~ /^-?[0-9]+([.][0-9]+)?([eE][+-]?[0-9]+)?$/) bad=1
            energy=$1
        }
        END {
            if (bad || done!=2 || hosts!=expected || grid!=1 || results!=1) exit 1
            printf "RESEARCH_RESULT=PASS runtime=%s nodes=%d ranks=2 steps=10 atoms=384 energy=%s\n", side,hosts,energy
        }
    ' "$3" || die "Expected one LAMMPS calculation on two ranks, 384 atoms and the requested host count."
}

research_launch() {
    local nodes=$1 output
    local -a launcher
    mpi_launcher "$nodes"
    output=$comparison/$runtime_role.output
    printf 'Launcher: '; printf '%q ' "${launcher[@]}"; echo
    "${launcher[@]}" "$ROOT/check" research-rank "$nodes" "$runtime_role" \
        "$RESEARCH_SHA256" "$input_sha" "$profile_sha" 2>&1 | tee "$output"
    research_result "$nodes" "$runtime_role" "$output" | tee "$comparison/$runtime_role.result"
}

research_energies() {
    LC_ALL=C awk -F 'energy=' '
        NR==1 {ref=$2}
        NR==2 {candidate=$2}
        END {
            if (NR!=2 || ref=="" || candidate=="") exit 1
            mag=ref<0 ? -ref : ref
            difference=candidate-ref
            if (difference<0) difference=-difference
            if (difference>1e-8*(mag>1 ? mag : 1)) exit 1
        }
    ' "$1" "$2"
}

research_run() {
    local nodes=$1 comparison summary system=UNTESTED failed=0 total=0 input_sha profile_sha side
    [[ $nodes =~ ^[12]$ ]] || die "Use ./check research 1 or 2."
    research_inputs
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; system=$("$SYSTEM_BIN" version); fi
    verify_install
    input_sha=$(digest "$ROOT/src/lj.in")
    profile_sha=$(research_profile)
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-research-$nodes-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    {
        printf '# LAMMPS on %s node(s)\n\n' "$nodes"
        printf 'System %s and user build %s. UID %s.\n\n' "$system" "$("$APP" version)" "$UID"
        printf 'research_sif_sha256=%s\n\ninput_sha256=%s\n\nprofile_sha256=%s\n\n' "$RESEARCH_SHA256" "$input_sha" "$profile_sha"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } | tee "$summary"
    workload_row "lammps-$nodes" research_launch "$nodes"
    printf '\n' >> "$summary"
    for side in system user; do
        if [[ -s $comparison/$side.result ]]; then cat "$comparison/$side.result" | tee -a "$summary"; fi
    done
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; fi
    sha256sum -c "$WORK/installation.sha256"
    verify "$ROOT/src/lj.in" "$input_sha"
    verify "$RESEARCH_SIF" "$RESEARCH_SHA256"
    ((failed == 0 && total == 1)) || die "Review the LAMMPS logs in $comparison."
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
        if ! research_energies "$comparison/system.result" "$comparison/user.result"; then
            echo "energy_comparison=REVIEW" | tee -a "$summary"
            die "LAMMPS final energies differ beyond tolerance. Review both results."
        fi
        echo "energy_comparison=MATCH" | tee -a "$summary"
    fi
    echo "Functional run only. Fabric selection and performance remain unverified." | tee -a "$summary"
}
END_FILE
cat > 'src/lj.in' <<'END_FILE'
# Two MPI processes must share one world. A serial build must reject this grid.
units lj
atom_style atomic
boundary p p p
processors 2 1 1
lattice fcc 0.85
region cell block 0 6 0 4 0 4
create_box 1 cell
create_atoms 1 box
mass 1 1.0
pair_style lj/cut 2.5
pair_coeff 1 1 1.0 1.0
velocity all create 0.5 174391 loop all
fix integrate all nve
timestep 0.002
thermo 10
thermo_style custom step atoms temp pe ke etotal
run 10
print "AP_LJ_DONE step=$(step:%.0f) atoms=$(atoms:%.0f) energy=$(etotal:%.12g)"
END_FILE
cat > 'examples/research.def' <<'END_FILE'
Bootstrap: localimage
From: {{ base }}

# Supply an approved local Python 3.10+ base and the kit's staged wheels.
# Host MPI, fabric libraries and public CA files stay outside this image.
%files
    {{ wheels }}/pip-26.3.1-py3-none-any.whl /opt/site-wheels/pip-26.3.1-py3-none-any.whl
    {{ wheels }}/idna-3.22-py3-none-any.whl /opt/site-wheels/idna-3.22-py3-none-any.whl

%post
    python3 -I -S - <<'PY'
import hashlib
from pathlib import Path
import runpy
import sys

if sys.version_info < (3, 10):
    raise SystemExit("Use a Python 3.10+ base image.")
# Reserve file bind destinations for hosts without a writable overlay.
Path("/proof").mkdir(exist_ok=True)
for path in ("/proof/lj.in", "/proof/lmp", "/opt/site-ca.pem"):
    Path(path).touch(exist_ok=False)
wheels = Path("/opt/site-wheels")
pip = wheels / "pip-26.3.1-py3-none-any.whl"
idna = wheels / "idna-3.22-py3-none-any.whl"
for wheel, expected in (
    (pip, "5a08f47025d7d2502ca1434017098ba9ad26ab253cbfde8065aa4accc0d22afb"),
    (idna, "31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4"),
):
    if hashlib.sha256(wheel.read_bytes()).hexdigest() != expected:
        raise SystemExit("Unexpected wheel digest for " + wheel.name)
sys.path.insert(0, str(pip))
sys.argv = ["pip", "--isolated", "--no-cache-dir", "--disable-pip-version-check",
            "install", "--no-index", "--no-deps", "--only-binary=:all:",
            "--target", "/opt/site-python", str(idna)]
runpy.run_module("pip", run_name="__main__")
PY

%environment
    export PYTHONPATH=/opt/site-python${PYTHONPATH:+:$PYTHONPATH}
    if test -s /opt/site-ca.pem; then
        export SSL_CERT_FILE=/opt/site-ca.pem
        export REQUESTS_CA_BUNDLE=/opt/site-ca.pem
        export PIP_CERT=/opt/site-ca.pem
    fi

%test
    python3 -I -S -c 'import sys,ssl; sys.path.insert(0,"/opt/site-python"); import idna; assert idna.__file__.startswith("/opt/site-python/") and idna.encode("bücher.example")==b"xn--bcher-kva.example"; print(idna.__version__, ssl.OPENSSL_VERSION)'
END_FILE
cat > 'scripts/rpm.sh' <<'END_FILE'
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
END_FILE
cat > 'scripts/installed.sh' <<'END_FILE'
# shellcheck shell=bash
# Exercise exactly the installed package, not the private installation.
installed_test() {
    # runtime_helpers and container_test consume the caller's role.
    # shellcheck disable=SC2034
    local APP installed_cli runtime_role=system package lib pkgfile digest_before
    local IMAGE=$IMAGE IMAGE_MANIFEST=$IMAGE_MANIFEST dir
    select_installed_rpm_cli
    APP=$installed_cli
    [[ -x $APP ]] || die "The installed CLI is not executable here."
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
        build_sif --disable-cache --notest "$IMAGE" "$dir/rootfs"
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
%if 0%{?suse_version}
Requires: squashfs
%else
Requires: squashfs-tools
%endif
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
    local -a build=(--disable-cache --notest)
    if [[ $1 == python && ${PYTHON_SINGLE_UID:-0} == 1 ]]; then
        echo "Python recipe uses only the caller's UID mapping, with no external fakeroot command."
        build+=(--ignore-subuid --ignore-fakeroot-command)
    fi
    build_sif "${build[@]}" "$output" "$2"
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
    build_sif --data "$dir/data.sif" "$comparison/inputs.tar.gz"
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
    assess) ./check assess compute ;;
    assess-build) ./check assess build ;;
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
from hashlib import sha256
import os
import re
import sys
import tempfile

ASSESS = ("assess-login", "assess-build", "assess-compute")
RPM_METADATA = ("rpm-fips", "rpm-fips-installed")
RESEARCH = ("research-1", "research-2")
STAGES = ASSESS + ("packages", "host", "fips", "can-build", "preflight", "verify", "build", "version",
          "image", "linkage", "hello", "login", "test", "mpi-build", "test-1",
          "test-2", "stage-images", "matrix", "python-image", "python", "python-online", "python-build",
          "feature", "rpm", "rpm-plan", "rpm-test", "storage", "smoke", "mpi-1", "mpi-2") + RPM_METADATA + RESEARCH
SCOPED = {"image", "linkage", "hello", "login", "test", "test-1", "test-2",
          "storage", "smoke", "mpi-1", "mpi-2"}
PYTHON = {"python-image", "python", "python-online", "python-build"}
PAIRED = {"login", "test", "test-1", "test-2"}
OPTIONAL_PAIR = {"matrix", "python-build", "feature", *RESEARCH}
MPI = {"mpi-1", "mpi-2", "test-1", "test-2"}
CORE = {"verify", "build", "login", "test", "test-1", "test-2"}
SHA = "[0-9a-f]{64}"


def first(pattern, text, default=""):
    match = re.search(pattern, text, re.M)
    return match.group(1) if match else default


def read_attempt(log):
    text = log.read_text(errors="replace").rstrip()
    # Logs can include complete nested stages (e.g. mpi-build and ranks).
    # Only the outer header identifies the launcher and the stage under test.
    header, scheduler, evidence = (text.split("\n", 3) + ["", ""])[:3]
    stage = first(r"^stage=(\S+)", header)
    if stage not in STAGES:
        return None
    last = text.rsplit("\n", 1)[-1]
    outcome = "PASS" if last == "PASS " + stage else "INCOMPLETE"
    if re.fullmatch("FAIL " + re.escape(stage) + r"(?: \(exit \d+\))?", last):
        outcome = "FAIL"
    digests = set(re.findall(r"^(?:selected_sif_sha256=|SIF SHA-256 )(" + SHA + r")(?:$|\. )", text, re.M))
    if stage in ("image", "python-image"):
        digests.update(re.findall(r"^(" + SHA + r")  /.*\.sif$", text, re.M))
    if stage in RESEARCH:
        digests.update(re.findall(r"^research_sif_sha256=(" + SHA + r")$", text, re.M))
    job_re = r"^slurm_job=(\S+ pbs_job=\S+)$"
    job = first(job_re, scheduler, "unknown")
    if outcome == "PASS":
        if len(digests) > 1:
            outcome = "MIXED IMAGES"
        elif (any(record != job for record in re.findall(job_re, text, re.M)) or
              (job != "unknown" and "none" not in job.split(" pbs_job="))):
            outcome = "MIXED JOBS"
        elif re.search(r"^host_fips=\S+ require_host_fips=0$", text, re.M) and stage not in ASSESS:
            outcome = "LAB ONLY"
    if stage in ASSESS and outcome == "PASS":
        outcome = "ASSESSED"
    if stage == "packages":
        outcome = {"PASS": "INVENTORIED", "FAIL": "UNKNOWN"}.get(outcome, outcome)
    if stage in RPM_METADATA:
        outcome = {"PASS": "METADATA MATCH", "FAIL": "REVIEW"}.get(outcome, outcome)
    return dict(stage=stage, result=outcome,
                host=first(r"^stage=\S+ host=(\S+)", header, "?"),
                utc=first(r"^stage=.*? utc=(\S+)", header, "?"),
                uid=first(r"^stage=.*? uid=(\d+)", header, "?"),
                job=job.replace(" pbs_job=", "/"),
                flag=first(r"^host_fips=(\S+)", text, "unrecorded"),
                evidence=evidence if evidence.startswith("evidence_v=") else "",
                selected=next(iter(digests)) if len(digests) == 1 else "", path=log, text=text)


def manifests(work):
    """Snapshot the workspace records once. They do not revalidate installed files."""
    result = {}
    for key, name in (("installation", "installation"), ("reference", "system"), ("mpi", "mpi")):
        path = work / (name + ".sha256")
        if path.is_file() and not path.is_symlink():
            data = path.read_bytes()
            result[key] = (sha256(data).hexdigest(), data.decode(errors="replace").splitlines())
    return result


def check_inputs(rec, records, paired):
    """Do not promote a successful result from another executable or comparison mode."""
    stage, text = rec["stage"], rec["text"]
    header = dict(re.findall(r"(\w+)=(\S+)", rec["evidence"]))
    if rec["evidence"] and (header.get("evidence_v") != "1" or header.get("compare_system") not in ("0", "1")):
        return "CHECK HEADER"
    if stage in OPTIONAL_PAIR:
        standalone = re.search(r"^System UNTESTED and user build |^\| .* \| Standalone \|$", text, re.M)
        if paired and (standalone or header.get("compare_system") == "0"):
            return "STANDALONE ONLY"
        if not paired and header.get("compare_system") == "1":
            return "PAIRED ONLY"
    uses = []
    if stage in (SCOPED - {"storage"}) | PYTHON | OPTIONAL_PAIR | {"build", "version"}:
        uses.append("installation")
    if stage in PAIRED or stage == "verify" or (stage in OPTIONAL_PAIR and paired):
        uses.append("reference")
    if stage in MPI or stage == "mpi-build":
        uses.append("mpi")
    for key in uses:
        recorded = header.get(key + "_sha256")
        current, rows = records.get(key, (None, []))
        # These stages create their own output after the header. The first
        # paired MPI job can also invoke mpi-build inside its own transcript.
        creates = (stage in ("build", "verify", "mpi-build") or
                   (key == "mpi" and recorded == "none" and stage in ("test-1", "test-2")))
        if header:
            if creates:
                if not rows or not set(rows).issubset(text.splitlines()):
                    return "CHECK " + key.upper()
            elif not recorded or recorded != current:
                return "CHECK " + key.upper()
            elif any(value != current for value in re.findall(
                    r"^evidence_v=1 .* " + key + r"_sha256=(\S+)", text, re.M)):
                return "CHECK " + key.upper()
        # Older transcripts often include the private binary hashes directly.
        # Retain valid historical results, but reject contradictory records.
        for row in rows:
            digest, sep, path = row.partition("  ")
            if sep and re.fullmatch(SHA, digest):
                hashes = set(re.findall(r"^(" + SHA + r")  " + re.escape(path) + "$", text, re.M))
                if hashes and hashes != {digest}:
                    return "CHECK " + key.upper()
    return "PASS"


def python_selection(image, selected):
    path = os.environ.get("PYTHON_IMAGE")
    if path == str(image):
        return selected
    manifest = os.environ.get("PYTHON_MANIFEST")
    if path and manifest and Path(path).is_file() and Path(manifest).is_file():
        line = Path(manifest).read_text(errors="replace").strip()
        match = re.fullmatch("(" + SHA + ")  " + re.escape(path), line)
        if match:
            digest = sha256()
            with Path(path).open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            if digest.hexdigest() == match[1]:
                return match[1]
    return ""


def action_summary(scans):
    if not scans:
        return []
    owners = ("HOST_ADMIN", "SITE_REVIEW", "SECURITY_REVIEW", "USER_SPACE")
    lines = ["", "## Who can address the findings", "",
             "A missing tool can be supplied by a user or application manager. Only changes to protected host resources need host privileges.",
             "An empty host column means no privileged change was identified by these probes. Verify deferred and optional workloads separately.",
             "", "| Role and host | Host operator | Site review | Security review | User or application manager |",
             "| --- | --- | --- | --- | --- |"]
    for (stage, host), rec in scans.items():
        actions = re.findall(r"^action=([\w-]+) owner=([A-Z_]+) note=", rec["text"], re.M)
        row = [stage[7:] + " " + host]
        for owner in owners:
            values = [name for name, group in actions if group == owner]
            if rec["result"] != "ASSESSED" or "assessment_actions=" not in rec["text"]:
                row.append("RESCAN")
            else:
                row.append(", ".join(values) or "—")
        lines.append("| " + " | ".join(row) + " |")
    return lines


def site_brief(latest, stamp, selected, research_sha, actions):
    lines = ["# Site trial for Apptainer", "", "Prepared " + stamp + ". Private draft for site review.",
             "", "Primary SIF  " + (selected or "unselected"),
             "Research SIF  " + (research_sha or "unselected"), "",
             "Each row is an independent attempt. Confirm the hosts, job IDs and inputs before signing off.",
             "", "| Check | Result | Host | UTC | UID | Host FIPS flag | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- | --- |"]
    fields = [("host", "Runtime prerequisites"), ("fips", "Go provider probe"),
              ("can-build", "Source prerequisites"), ("build", "Private installation"),
              ("version", "Installation audit"), ("image", "Local SIF assembly"),
              ("linkage", "Image loader"), ("hello", "Image greeting"), ("mpi-build", "MPI compilation")]
    if "login" in CORE:
        fields += [("login", "Paired login check"), ("test", "Paired local capabilities"),
                   ("test-1", "Paired one-node MPI"), ("test-2", "Paired two-node MPI")]
    else:
        fields += [("smoke", "Single-host smoke test"), ("mpi-1", "One-node MPI"), ("mpi-2", "Two-node MPI")]
    fields += [("matrix", "Distribution images"), ("python-image", "Python SIF assembly"), ("python", "Python install"),
               ("python-online", "Python HTTPS"), ("python-build", "Python recipe and install"),
               ("feature", "Data SIF feature"), ("research-1", "One-node LAMMPS"),
               ("research-2", "Two-node LAMMPS"), ("packages", "Repository inventory"),
               ("rpm", "Build and audit RPM"), ("rpm-plan", "Local transaction dry run"),
               ("rpm-fips", "Candidate RPM crypto metadata"), ("rpm-fips-installed", "Installed RPM crypto metadata"),
               ("rpm-test", "Installed RPM execution")]
    for stage, label in fields:
        rec = latest.get(stage)
        if not rec:
            lines.append("| {} | UNTESTED | | | | | |".format(label))
            continue
        lines.append("| {label} | {result} | {host} | {utc} | {uid} | {flag} | {job} |".format(label=label, **rec))
    lines.extend(actions)
    lines.extend(["", "Each result covers its own inputs. See [the evidence](summary.md) for versions, "
                  "per-host prerequisites, comparison logs and any differences between installations.",
                  "Lab runs are excluded from site qualification. FIPS approval and fabric use require independent review.",
                  "", "## Instructions to confirm for this system", "",
                  "- Connected host and trusted sources for downloads, wheels and public CAs",
                  "- Permitted compiler host, executable scratch, shared installation and SIF location",
                  "- Approved base image digest, Python requirements and image build procedure",
                  "- MPI module, process manager, provider, approved binds and scheduler options",
                  "- Native performance baseline, observed transport and application acceptance criteria",
                  "- Admin changes, approved RPM, security determination, rollout owner and rollback plan",
                  "", "## Recommendation pending review", "",
                  "Document the workloads supported, unresolved gaps, owner and next review date."])
    return lines


def summarize(work, image, selected, research_sha=""):
    latest = {}
    hosts = {}
    records = manifests(work)
    python_sha = python_selection(image, selected)
    counts = {}
    other = 0
    python_other = 0
    research_other = 0
    logs = (work / "logs").glob("*")
    for file in logs:
        if not file.is_file() or file.is_symlink():
            continue
        rec = read_attempt(file)
        if not rec:
            continue
        stage = rec["stage"]
        # Prefer the start recorded by the launcher. Copying a log or a
        # long-running old job finishing late should not mask a newer attempt.
        modified = file.stat().st_mtime_ns
        when = rec["utc"]
        if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", when):
            when = datetime.fromtimestamp(modified / 1e9, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        rec["order"] = (when, modified, file.name)
        digest = rec["selected"]
        if stage in RESEARCH:
            if research_sha and digest and digest != research_sha:
                research_other += 1
                continue
            if rec["result"] == "PASS" and (not digest or not research_sha):
                rec["result"] = "CHECK RESEARCH IMAGE"
        if stage in PYTHON:
            if python_sha and digest and digest != python_sha:
                python_other += 1
                continue
            if rec["result"] == "PASS" and (not digest or not python_sha):
                rec["result"] = "CHECK PYTHON IMAGE"
        if stage in SCOPED or stage in ("verify", "preflight"):
            if digest and digest != selected:
                other += 1
                continue
            if stage in SCOPED and not digest and rec["result"] == "PASS":
                rec["result"] = "UNVERIFIED IMAGE"
        if stage == "rpm-test" and rec["result"] == "PASS" and (not digest or (selected and digest != selected)):
            rec["result"] = "CHECK RPM IMAGE"
        if rec["result"] == "PASS":
            rec["result"] = check_inputs(rec, records, "login" in CORE)
        key = (stage, rec["host"])
        if key not in hosts or rec["order"] > hosts[key]["order"]:
            hosts[key] = rec
        if stage not in latest or rec["order"] > latest[stage]["order"]:
            latest[stage] = rec
        counts[stage] = counts.get(stage, 0) + 1
    scans = {key: rec for key, rec in sorted(hosts.items()) if key[0] in ASSESS}
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    lines = ["# Apptainer site evidence", "", "Generated " + stamp, "",
             "Primary image  " + str(image), "SHA-256  " + (selected or "no verified image"),
             "", "Latest recorded attempt per stage in this WORK. Primary image checks are filtered by digest.",
             "Each row describes one launch host and job. Rows may come from different attempts.",
             "CHECK results need review against the selected inputs. Older logs may lack manifest identities.",
             "Omitted earlier attempts ({}), runs on other primary images ({}). Run ./check report for history.".format(
                 sum(counts.values()) - len(latest), other), "",
             "| Stage | Result | Host | UTC | Host FIPS | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- |"]
    detail = ["", "## Recorded binaries", "",
              "Current workspace manifests. Status does not revalidate executable files.", ""]
    if python_sha or python_other:
        detail.extend(["Python SIF manifest selection  " + python_sha,
                       "Other Python images omitted  " + str(python_other)])
    if research_sha or research_other:
        detail.extend(["Research SIF selection  " + research_sha,
                       "Other research images omitted  " + str(research_other)])
    for key, (identity, rows) in records.items():
        detail.append("    {}_sha256={}".format(key, identity))
        detail.extend("    " + line for line in rows)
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
            if re.match(r"^(?:evidence_v=|PRETTY_NAME=|Existing Apptainer on PATH:|System .* and user build |"
                        r"expected_version=|APPTAINER_SUID_INSTALL=|go version go|host_fips=|"
                        r"go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|planned_package=|"
                        r"\s*MPI_(?:RESULT=|TIMING=|LIBRARY |MAPPED |(?:native|system|user) run)|"
                        r"image_probe_xpmem=|MPI_RESULT=|image_source=|rpm_candidate=|installed_package=|existing_apptainer=|"
                        r"overlay_mode=|inside_uid=|root_filesystem=|Writable bind round trip|"
                        r"kit_source_target=|package_cli=|installed_rpm=|installed_apptainer_native=|"
                        r"package_manager=|repository_rpm=|latest_visible_rpm=|installed_matches_visible_evr=|"
                        r"assessment_role=|assessment_file=|assessment_actions=|action=|assessment=|RESEARCH_RESULT=|"
                        r"rpm_component=|rpm_profile=|rpm_metadata=|GOFIPS140=|GOEXPERIMENT=|DefaultGODEBUG=|"
                        r"path_go=|selected_go=|reference_build_go=|namespace_limit=|"
                        r"research_sif_sha256=|input_sha256=|profile_sha256=|energy_comparison=|"
                        r"selected_sif_sha256=|storage role=|ERROR |FATAL:|\| [\w-]+ \| |"
                        r"Advertised commands|Helper names)", line):
                detail.append("    " + line)
    warnings = []
    for (stage, host), rec in sorted(hosts.items()):
        if stage in ASSESS or rec is latest[stage] or rec["result"] in ("PASS", "INVENTORIED", "METADATA MATCH"):
            continue
        warnings.extend(["", "Other host to review  {stage} on {host}, job {job}, {utc}, {result}.".format(**rec)])
        detail.extend(["", "Log for {} on {}  {}".format(stage, host, rec["path"])])
    # A site may have installed more than one RPM. Metadata from one CLI
    # cannot describe the binary exercised by an independent runtime test.
    rpm_ids = {first(r"^package_cli=installed .* sha256=(" + SHA + r")$", latest[name]["text"])
               for name in ("rpm-fips-installed", "rpm-test") if name in latest}
    if len(rpm_ids - {""}) > 1:
        warnings.extend(["", "Installed RPM metadata and execution refer to different CLI hashes. Review both logs."])
    lines.extend(warnings)
    if scans:
        lines.extend(["", "## Host readiness", "",
                      "Latest assessment per role and host. CANDIDATE still needs a workload test.",
                      "", "| Role | Host | Source | RPM | SIF | Runtime | Python CA | MPI compile | Fabric | Go version | Namespaces | FUSE device | Helpers |",
                      "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"])
        for (stage, host), rec in scans.items():
            values = dict(re.findall(r"^assessment=([\w-]+) result=([A-Z_]+) ", rec["text"], re.M))
            if rec["result"] != "ASSESSED":
                values = {}
            keys = ("source-build", "rpm-build", "sif-assembly", "direct-runtime", "python-ca", "mpi-compile", "libfabric",
                    "go-compiler", "namespaces", "fuse-device", "mount-helpers")
            row = [stage[7:], host] + [values.get(k, "UNKNOWN") for k in keys]
            lines.append("| " + " | ".join(row) + " |")
            if latest[stage] is not rec:
                detail.extend(["", "## {} on {}".format(stage, host), "", "Log  " + str(rec["path"]), ""])
                detail.extend("    " + x for x in rec["text"].splitlines() if x.startswith(
                    ("assessment", "action=", "selected_go=", "path_go=", "reference_build_go=", "namespace_limit=")))
    actions = action_summary(scans)
    lines.extend(actions)
    for stage in RPM_METADATA:
        if stage in latest:
            rec = latest[stage]
            profile = first(r"^rpm_profile=([a-z0-9-]+) ", rec["text"])
            if rec["result"] == "METADATA MATCH" and profile:
                lines.extend(["", stage + " build profile " + profile + ". Runtime activation and approval are untested."])
    if "packages" in latest:
        lines.extend(["", first(r"^(latest_visible_rpm=.*)$", latest["packages"]["text"],
                                "Repository candidate unknown. See the package inventory log.")])
    login = latest.get("login")
    if "login" in CORE and login and login["result"] == "PASS":
        lines.extend(["", "Login passed on this image on {}. Both runtimes kept the host UID, changed namespaces and returned the writable bind.".format(login["host"])])
        if all(re.search(r"^" + side + r" runtime\n(?:\n|    .*\n)*?    inside_image_fips_probe=passed$",
                         login["text"], re.M) for side in ("system", "user")):
            lines.append("Both login runs recorded the in-image FIPS probe passing.")
    for stage in ("build", "fips", "can-build", "preflight", "verify"):
        rec = latest.get(stage)
        if rec and rec["result"] == "PASS":
            mode = first(r"^(fips_backend=redhat-openssl openssl_fips_enabled=true.*|go_fips_enabled=true .*)$", rec["text"])
            if mode:
                lines.extend(["", "Host probe during {} on {}  {}".format(stage, rec["host"], mode)])
                break
    if not latest:
        lines.extend(["", "No matching records found. Check WORK and the image settings."])
    lines.extend(["", "FIPS evidence covers recorded host flags and probe processes only. Formal approval requires site review.",
                  "A pass applies only to the tested workload. Inspect version, helper and policy differences before recommending deployment."])
    return lines, detail, site_brief(latest, stamp, selected, research_sha, warnings + actions)


if __name__ == "__main__":
    if sys.argv[4:] == ["0"]:
        CORE = {"preflight", "build", "smoke", "mpi-1", "mpi-2"}
    work = Path(sys.argv[1])
    lines, detail, brief = summarize(work, sys.argv[2], sys.argv[3], os.environ.get("RESEARCH_SHA256", ""))
    out = Path(tempfile.mkdtemp(prefix="site-evidence.", dir=str(work))) / "summary.md"
    out.write_text("\n".join(lines + detail) + "\n")
    out.with_name("brief.md").write_text("\n".join(brief) + "\n")
    print("\n".join(lines))
    print("\nPrivate site summary", out)
    print("Private review draft", out.with_name("brief.md"))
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
    [[ -z ${GOLANG_NATIVE_HOSTFIPS_OVERRIDE+x}${OPENSSL_FORCE_FIPS_MODE+x}${GOLANG_FIPS+x} ]] ||
        die "A FIPS test override is set. Use an unmodified site environment."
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

go_inspector() {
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
    command -v go || die "Load a Go toolchain or select staged Go. See README.md."
    export GOTOOLCHAIN=local GOPROXY=off GOWORK=off
}

# Compare numerically. Older Go releases sometimes omit the zero patch level.
go_version_floor() {
    local release_text=$1
    [[ $release_text =~ ^go([0-9]+)\.([0-9]+)(\.([0-9]+))?($|[-+ ]) ]] || return 2
    (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && (BASH_REMATCH[2] > 26 ||
        (BASH_REMATCH[2] == 26 && ${BASH_REMATCH[4]:-0} >= 10))) ))
}

prepare_go() {
    go_inspector
    # Keep the upstream starter's go clean -cache away from the user's cache.
    export GOCACHE=$WORK/gocache GOPATH=$WORK/gopath
    export GOFIPS140=v1.0.0 GOMAXPROCS=${JOBS:-2}
    [[ $GOMAXPROCS =~ ^[1-9][0-9]*$ ]] || die "JOBS must be a positive integer."
    local gv
    gv=$(go version)
    echo "$gv"
    go_version_floor "${gv#go version }" ||
        die "Apptainer $VERSION needs a recognized Go >=1.26.10. Select a compatible approved module or prefix. See HISTORY.md."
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
    elif [[ $gv == go1.27.*" (Red Hat "* && $(go env GOOS) == linux ]]; then
        go_backend=redhat-native-auto
    elif [[ $gv == *" (Red Hat "* ]]; then
        die "Review this Red Hat Go release before selecting a provider."
    fi
    printf 'checking_fips_backend=%s\n' "$go_backend"
    go_version_floor "$gv" || die "Review go env GOVERSION ($gv). Need Go >=1.26.10."
    go env -json GOARCH GOOS GOROOT GOTMPDIR GOEXPERIMENT GOFIPS140 CGO_ENABLED CC
    [[ $(go env CGO_ENABLED) == 1 ]] || die "Use a native Go toolchain with cgo enabled."
}

check_metadata() {
    local out settings
    out=$(go version -m "$1")
    settings=$(awk '$1=="build" && $2 ~ /^(GOFIPS140|DefaultGODEBUG|GOEXPERIMENT|CGO_ENABLED|GOOS|-tags)=/ {print $2}' <<<"$out")
    printf '%s\n%s\n' "${out%%$'\n'*}" "$settings"
    grep -Eq '^GOFIPS140=v1\.0\.0(-[[:alnum:]]+)?$' <<<"$settings" || die "Unexpected Go crypto module in $1"
    if [[ $go_backend == redhat-openssl || $go_backend == redhat-native-auto ]]; then
        [[ ${out%%$'\n'*} == *": $go_release "* ]] || die "Unexpected Red Hat Go release in $1"
        if ! grep -qx 'GOOS=linux' <<<"$settings" || ! grep -qx 'CGO_ENABLED=1' <<<"$settings"; then
            die "Red Hat Go requires Linux and cgo in $1"
        fi
        if ! grep -Eq '^GOEXPERIMENT=([^,]+,)*strictfipsruntime(,|$)' <<<"$settings" ||
           ! grep -Eq ' X:([^, ]+,)*strictfipsruntime(,|$)' <<<"${out%%$'\n'*}"; then
            die "Missing strictfipsruntime in $1"
        fi
        if grep -Eq '^GOEXPERIMENT=([^,]+,)*nostrictfipsruntime(,|$)' <<<"$settings"; then
            die "Conflicting Red Hat strict mode in $1"
        fi
    fi
    if [[ $go_backend == redhat-native-auto ]]; then
        grep -Eq '^DefaultGODEBUG=([^,]+,)*fips140=auto(,|$)' <<<"$settings" ||
            die "No Red Hat Go 1.27 host-auto default in $1"
    elif [[ $go_backend == redhat-openssl ]]; then
        if grep -Eq '^(DefaultGODEBUG=([^,]+,)*fips140=|-tags=([^,]+,)*(no_openssl|purego|gocrypt|msan|cmd_go_bootstrap)(,|$))' <<<"$settings"; then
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

mpi_launcher() {
    local nodes=$1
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
}

mpi_timing_check() {
    [[ $(grep -c 'MPI_TIMING=PASS ' "$1") == 1 ]] ||
        die "Expected one timing record. Recompile with ./check mpi-build and verify rank environment propagation."
}

mpi_native() {
    local nodes=$1 output
    local -a launcher
    mpi_launcher "$nodes"
    sha256sum -c "$WORK/mpi.sha256"
    output=$(mktemp "$WORK/mpi-native.XXXXXXXX")
    printf 'Native baseline %s\n' "$output"
    export AP_MPI_TIMING=1
    "${launcher[@]}" "$WORK/mpi/proof" "$nodes" @native 2>&1 | tee "$output"
    grep -Fq "MPI_RESULT=PASS expected_nodes=$nodes actual_nodes=$nodes " "$output" ||
        die "Native MPI failed or used the wrong placement."
    mpi_timing_check "$output"
    sha256sum -c "$WORK/mpi.sha256"
}

mpi_run() {
    local nodes=$1 output sha
    local -a launcher
    mpi_launcher "$nodes"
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
    if [[ ${AP_MPI_TIMING:-0} == 1 ]]; then mpi_timing_check "$output"; fi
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
            build_sif --disable-cache --notest "$scratch/rebuilt.sif" "$2"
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

compare_builds() {
    # Keep host files outside the report directory. The comparison name is
    # unique and mkdir refuses to reuse an existing tree.
    local sandbox=$WORK/build-input.${comparison##*/}
    # An if around populate_rootfs would disable errexit inside it. Wait for
    # a separate shell so neither builder can receive a partial directory.
    (
        set -e
        mkdir "$sandbox"
        populate_rootfs "$sandbox"
    ) > "$comparison/build-input.log" 2>&1 &
    if wait "$!"; then
        pair build-sif exercise_feature build "$sandbox"
    else
        failed=$((failed+1))
        total=$((total+1))
        echo "Failed to prepare the shared build input. See $comparison/build-input.log" >&2
        tail -8 "$comparison/build-input.log" >&2 || :
        echo '| build-sif | BLOCKED | BLOCKED | FAIL preparing input. See build-input.log |' | tee -a "$summary"
    fi
    pair rebuild-sif exercise_feature repack "$IMAGE"
}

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
    local nodes=$1 comparison summary failed=0 total=0 missing added policy_status helpers native_result=UNTESTED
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
        compare_builds
    fi
    if [[ -n ${SITE_CASES:-} ]]; then site_cases; fi
    if [[ ${RUN_PYTHON:-0} == 1 ]]; then
        IMAGE=$PYTHON_IMAGE IMAGE_MANIFEST=$PYTHON_MANIFEST pair python container_test python
    fi
    if ((nodes)); then
        if [[ ${AP_MPI_TIMING:-0} == 1 ]]; then
            run_probe native "$comparison/mpi-$nodes.native.log" mpi_native "$nodes"
            native_result=$probe_result
            if [[ $native_result != PASS ]]; then echo "Native MPI baseline failed. Review its log."; fi
        fi
        pair "mpi-$nodes" mpi_run "$nodes"
    fi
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
            for side in native system user; do
                [[ -f $comparison/mpi-$nodes.$side.log ]] || continue
                printf 'MPI %s run\n\n' "$side"
                grep -E 'MPI_(RESULT=|TIMING=|LIBRARY |MAPPED )' "$comparison/mpi-$nodes.$side.log" | sed 's/^/    /' || echo '    No collective result'
                echo
            done
        fi
        printf 'Advertised commands and long options unique to the system %s, unique to the user build %s. Selected policy settings are %s. See the adjacent inventory files.\n\n' "$missing" "$added" "$policy_status"
        printf 'Helper names discovered only on the system side (%s). Discovery does not establish usability.\n\n' "${helpers:-none}"
        printf 'Linux user namespaces let the process create a private mount view while keeping its ordinary host UID. The user owns the install prefix. The runtime needs the host to permit these operations and provide the filesystem helpers.\n\n'
        printf 'Only the rows above were exercised. Other capabilities and formal FIPS approval remain unverified.\n'
    } | tee -a "$summary"
    if ((missing)); then echo 'REVIEW system-only CLI features'; cat "$comparison/system-only.txt"; fi
    if ((nodes)) && [[ ${AP_MPI_TIMING:-0} == 1 && $native_result != PASS ]]; then
        die "The requested native MPI baseline failed. Review $comparison/mpi-$nodes.native.log."
    fi
    ((failed == 0)) || die "$failed paired checks failed. Review $summary and the related logs."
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
@TAB@digest := fmt.Sprintf("%x", sha256.Sum256([]byte("abc")))
@TAB@fmt.Printf("go_fips_enabled=%t module=%s sha256=%s\n", enabled, version, digest)
@TAB@if !enabled || version != "v1.0.0" ||
@TAB@@TAB@digest != "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" {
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

// Report only a bounded MPI version and selected shared library basenames.
// Neither a mapping nor a provider name identifies the actual data path.
static void report_libraries(int rank) {
#if MPI_VERSION >= 3
    char version[MPI_MAX_LIBRARY_VERSION_STRING];
    int len;
    MPI_Get_library_version(version, &len);
    version[strcspn(version, "\r\n")] = '\0';
    printf("MPI_LIBRARY rank=%d version=%.160s\n", rank, version);
#else
    printf("MPI_LIBRARY rank=%d version=unavailable\n", rank);
#endif
    const char *mapped = "unavailable";
#ifdef __linux__
    static const char *prefixes[] = {
        "libmpi", "libmpich", "libpmi", "libpals", "libopen-pal", "libopen-rte",
        "libfabric", "libcxi", "libibverbs", "librdmacm", "libmlx", "libxpmem",
        "libucp", "libucs", "libuct", "libucm", "mca_btl_", "mca_mtl_", "mca_pml_"
    };
    char line[8192], list[768] = ",";
    FILE *maps = fopen("/proc/self/maps", "r");
    if (maps) {
        while (fgets(line, sizeof line, maps)) {
            char *name = strrchr(line, '/');
            if (!name) continue;
            name++;
            name[strcspn(name, " \t\r\n")] = '\0';
            if (!strstr(name, ".so") || strlen(name) > 100) continue;
            int selected = strstr(name, "-fi.so") != NULL;
            for (size_t i = 0; i < sizeof prefixes / sizeof prefixes[0]; i++)
                if (!strncmp(name, prefixes[i], strlen(prefixes[i]))) selected = 1;
            if (!selected) continue;
            char token[104];
            snprintf(token, sizeof token, ",%s,", name);
            if (!strstr(list, token) && strlen(list) + strlen(token) <= sizeof list)
                strcat(list, token + 1);
        }
        fclose(maps);
        list[strlen(list) - 1] = '\0';
        mapped = list[0] ? list + 1 : "none";
    }
#endif
    printf("MPI_MAPPED rank=%d libraries=%s\n", rank, mapped);
}

// One message and its echo at a time. Rank zero uses its own clock;
// host clocks need not be synchronized.
static double ping_pong(int rank, unsigned char *buffer, int bytes, int warmup,
                        int rounds, int *ok) {
    double start = 0;
    memset(buffer, rank ? 0 : 0x5a, bytes);
    for (int i = -warmup; i < rounds; i++) {
        if (i == 0) {
            MPI_Barrier(MPI_COMM_WORLD);
            start = MPI_Wtime();
        }
        if (!rank) {
            buffer[0] = (unsigned char)i;
            MPI_Send(buffer, bytes, MPI_BYTE, 1, 21, MPI_COMM_WORLD);
            MPI_Recv(buffer, bytes, MPI_BYTE, 1, 22, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
        } else {
            MPI_Recv(buffer, bytes, MPI_BYTE, 0, 21, MPI_COMM_WORLD, MPI_STATUS_IGNORE);
            MPI_Send(buffer, bytes, MPI_BYTE, 0, 22, MPI_COMM_WORLD);
        }
        if (buffer[0] != (unsigned char)i) *ok = 0;
    }
    double elapsed = MPI_Wtime() - start;
    for (int i = 1; i < bytes; i++)
        if (buffer[i] != 0x5a) *ok = 0;
    return elapsed;
}

static int measure(int rank) {
    enum { small = 8, large = 1024 * 1024, short_count = 1000, long_count = 32 };
    unsigned char *buffer = malloc(large);
    int ok = buffer != NULL, both;
    MPI_Allreduce(&ok, &both, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
    if (both) {
        double a = ping_pong(rank, buffer, small, 32, short_count, &ok);
        double b = ping_pong(rank, buffer, large, 4, long_count, &ok);
        if (!rank && (a <= 0 || b <= 0)) ok = 0;
        MPI_Allreduce(&ok, &both, 1, MPI_INT, MPI_MIN, MPI_COMM_WORLD);
        report_libraries(rank);
        if (!rank && both)
            printf("MPI_TIMING=PASS latency_us=%.6f throughput_mib_s=%.3f "
                   "latency_bytes=%d bulk_bytes=%d latency_iterations=%d bulk_iterations=%d\n",
                   a * 1e6 / (2 * short_count), 2.0 * long_count * large / (1024 * 1024 * b),
                   small, large, short_count, long_count);
    }
    free(buffer);
    return both;
}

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
    int host_matches = !strcmp(argv[2], "@native") || !strcmp(host, argv[2]);
    const char *setting = getenv("AP_MPI_TIMING");
    int timing = setting && !strcmp(setting, "1");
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
    // Agree on timing before any rank enters the point-to-point loop.
    int votes[2] = {ok, timing}, totals[2];
    MPI_Allreduce(votes, totals, 2, MPI_INT, MPI_SUM, MPI_COMM_WORLD);
    all_ok = totals[0] == 2;
    printf("rank=%d world=%d host=%s uid=%lu sent=%d received=%d\n",
           rank, size, host, (unsigned long)getuid(), value, received);
    if (!rank) {
        printf("MPI_RESULT=%s expected_nodes=%d actual_nodes=%d hosts=%s,%s sum=%d\n",
               all_ok ? "PASS" : "FAIL", expected, unique, hosts[0], hosts[1], sum);
    }
    if (totals[1] && (!all_ok || totals[1] != 2 || !measure(rank))) {
        if (!rank) fprintf(stderr, "MPI_TIMING=FAIL check placement, environment and payload\n");
        all_ok = 0;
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
if [[ ${AP_CHECK_TASK:-} == research-one ]]; then exec ./check research 1; fi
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
if [[ ${AP_CHECK_TASK:-} == research-one ]]; then exec ./check research 1; fi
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
if [[ ${AP_CHECK_TASK:-} == research-two ]]; then exec ./check research 2; fi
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
if [[ ${AP_CHECK_TASK:-} == research-two ]]; then exec ./check research 2; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 2
    exit
fi

./check mpi 2
END_FILE
sha256sum -c <<'END_HASHES'
5402c60f21d63a8f7eb1bc7f3081256f6a5dd0c8a447d55821bf9ba91174cbda  .gitignore
4b65c9bbb451464cac413feaa6fb37c8c0104e1f588e1dc9983bed56dcd89c48  check
7f6b3b39a205df231bd9273db192fa00724edfbdd601c576a27d6bf7bac17aab  submit
a523909273a2388f26d7d55e06c63286344a6edce93cc63b60fb9d5ff93546f3  finish
5ab51ba64adad4fbfcd1d1920a68b8b099e78a31dd3935c622ac20dd208ab577  survey.sh
e221568baaf035c1cec9d8e6ba159e6c24f4f37d56d98f589e1d7b7de3e7cbda  site.example.sh
41d4d775f3e4d4443d6b2b51eb04abaa23d715f3d85dd7bed2f33cf2572c57d5  site-cases.example
97dea069087eaa6785ac9b942d99366b1a13fadcb2cb697204190cf8d0f4a29e  jobs/finish.slurm
ca005d1e9c0582ae264eda5c933843ba2dec0222861c7c7ee98d0a207a5428c4  scripts/results.sh
ca52a3619f8c1d62b17ed4777290a4edc393e8e362315be94d3a0e207580421d  src/snapshot.py
b4fdbc0c20b3583d963bc06c182b1eb1f5a1a578e3120accb1875add7f9bcf76  scripts/assess.sh
96e0ee14146f9f5a55691ea13e3896026462eb74d8f9c04606a997cfb9375735  scripts/packages.sh
fd5a64598d869bd0219441cf73eb1434518efa0d46dbe5fce617a755c7b97bb2  scripts/research.sh
9d03b06b64ac4281ebd7112783540c8616e08e746d2c7fc4c691da0aab5649b3  src/lj.in
53b030e6a890b00b0b4fb51e1995da3bfd61759f1c55cf12619e6eb50ae10fe7  examples/research.def
a4952608dd2762a5cabbe83ad56282278843a7402d59d02f26c14d675c4589eb  scripts/rpm.sh
16a46926114b27ac55a257ff2bccaeb28d68bde42985961f483214c089a047e1  scripts/installed.sh
5fef2254e5f730613eb0653c360c5ed1bf69cd10bee369797d379d8876410e86  scripts/apptainer-site.spec
d2f4d992713049fd98cbac1da5905747a7ecdd379ddfc77dffa534cba21b0920  scripts/workloads.sh
91683d967c939317a87846e42ad3b10586b4f48f7c78baaf71b41b1c036f24ed  scripts/compute.sh
b49933023a5e899c7297c1f0c44dbef2198817900672cb9ca43b70564383855e  jobs/compute.slurm
954aff0fed664e56a8e97bc524fd8c1ee65d7a3c4fb6fe0fd2eac8e389ed548d  jobs/compute.pbs
022e7aeebcaa10ff0f7c57a5a69330f002aaba0a0d6abddf7ceed979649e23ca  src/status.py
b0fe86028c8a92a5969fb2776bd5f1504b57edf7f0cd81fdee782d1cf2f07be8  scripts/release.sh
2acd7ff38de6e51fabe111dfa447f0c94dfefe25aa7907b76522d179b449379d  scripts/build.sh
0591c4c14b5d260b9506a5e2dc029419e5de4353b98e4bdfeba2d57194199853  scripts/runtime.sh
69478823f206fe263fb956afc64dd38f1cb4d150278e999c84041b2374d2c5ca  scripts/python.sh
adc509a718afcac7f224b2c72182e7b336cd62e5cbadc780d933dd5a528b365b  scripts/mpi.sh
c57ad2e357b518943203634cf4ad55acb2d5bc275ca503f3f27e9a6880a07937  scripts/compare.sh
06456d7d40cebebaac45ede4202e5450d3393ac86daf859b99f88b818ee6ba63  scripts/report.sh
c26c134f3ab6efa134103929c2e63e4652101c7544e03850f9e2998d72fbc878  src/fips.go
22094967d020e0a1e6d8488389aa74a9d50350fb82831ca5f164635ba317123e  src/fips_redhat.go
5373cd6f7c3e070e473a8e8b68fed71820fe2ed8aa02dddd0aea26c1f5137d47  src/mpi.c
f84157cbfa495f8f6f438dabf45450fd4e8cf1d068b12ead8cc4879cd9659a6c  src/pack_python.py
b812686125014aa668a411d2aac2b56a2b3b24dc93c660e8ae3f52147159853a  src/python_check.py
a7bdfcc69771b528df8264f3858ce694b7ea19af3818a1195d08f34c56b8f241  jobs/build.slurm
06930f0fe6daf73f4cf15dd86be85ac3c98db3388c00b67f04858d846ec88fd1  jobs/build.pbs
98ccdd8322ff2a5aa55fd5ab730fe255aa90c8bcb59c0cdcdfdc724f92a377b3  jobs/one.slurm
7297642349ecb1c8888c600c8027f9aa05223a1c15055eef0dc764660920c598  jobs/one.pbs
c91f1a9243e896d0d4161ef181612bef47edd2b5b44e6842941e9b4cb169e6fb  jobs/two.slurm
107b73150d50e2284c4c751d9bfb8abced3b950b14aeec7571515320bc672c7d  jobs/two.pbs
END_HASHES
chmod 700 check submit finish survey.sh scripts/report.sh jobs/*
echo 'PASS setup'
END_APPTAINER_KIT
```
