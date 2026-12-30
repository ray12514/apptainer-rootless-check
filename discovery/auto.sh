# shellcheck shell=bash
# Sourced only by fleet auto, its batch workers and status.
# shellcheck disable=SC1091,SC2154,SC2034,SC2030,SC2031
source scripts/release.sh
source scripts/build.sh
source scripts/mpi.sh
source discovery/scheduler.sh
source discovery/site-rpm.sh
source discovery/prereqs.sh

fleet_dispatch() {
    pointer=$WORK/auto-$alias_id.current
    if [[ $operation == status || $operation == auto && ${3:-} == --resume ]]; then
        [[ -f $pointer && ! -L $pointer ]] || die "No automatic run saved for $alias_id."
        session=$WORK/$(<"$pointer")
    elif [[ $operation == worker ]]; then
        session=$3
    fi
    if [[ -n ${session:-} ]]; then
        [[ $session == "$WORK/"* && ${session#"$WORK/"} =~ ^fleet\.[a-zA-Z0-9]{8}$ &&
           ! -L $session && -O $session && $(stat -c %a "$session") =~ ^[02]?700$ &&
           $(<"$session/alias") == "$alias_id" ]] || die "Invalid automatic run directory."
        export BASELINE_SHA256
        BASELINE_SHA256=$(<"$session/baseline.sha256")
        [[ $BASELINE_SHA256 =~ ^[0-9a-f]{64}$ ]] || die "Missing login baseline."
        if [[ -s $session/mpi-mode ]]; then
            FLEET_MPI_MODE=$(<"$session/mpi-mode")
            [[ $FLEET_MPI_MODE =~ ^(observe|bundled|cray|defer)$ ]] || die "Invalid saved MPI target."
        fi
    fi
    if [[ $operation == status ]]; then
        fleet_status
        python3 -I -S discovery/fleet.py report
        exit
    fi
    [[ ${REQUIRE_HOST_FIPS:-1} == 1 ]] || die "Keep REQUIRE_HOST_FIPS=1 for automatic checks."
    export REQUIRE_HOST_FIPS=1
    export SYSTEM_APPTAINER CA_BUNDLE SRUN_MPI MPI_LAUNCHER MPI_BINDS MPI_LIBDIRS MPICC PORTABLE_WHEEL_URL
    export RESEARCH_SIF RESEARCH_SHA256 OVERLAY_MODE
    unset FLEET_APP
    if [[ $operation == worker ]]; then
        [[ $BASELINE_SHA256 == "$4" && -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] ||
            die "Expected the original baseline and an active allocation."
        fleet_worker "$5"
        exit
    fi
    [[ -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] || die "Run auto on the login host outside an allocation."
    option=${3:-}
    image_action=''
    if [[ $option == --build-image || $option == --use-image ]]; then
        image_action=$option
        option=${4:-}
        if [[ $option == --no-mpi ]]; then
            FLEET_MPI_MODE=defer
            option=${5:-}
        fi
        [[ -z ${RESEARCH_SIF:-}${RESEARCH_SHA256:-} ]] ||
            die "Choose the common bundle or custom RESEARCH_SIF settings, not both."
        export COMMON_SHA256
        if [[ $image_action == --use-image || -e $ROOT/dist/common || -L $ROOT/dist/common ]]; then
            # Reject incomplete transfers before a fresh baseline or submission.
            ( source discovery/common.sh; common_verify "$ROOT/dist/common" )
        fi
    fi
    fleet_scheduler_detect
    if [[ $option == --resume ]]; then
        fleet_submit_and_record
        exit
    fi
    [[ ${FLEET_HTTPS:-0} =~ ^[01]$ ]] || die "Use FLEET_HTTPS=0 or 1."
    if [[ $option != --plan && $FLEET_MPI_MODE != observe && -z $image_action && -z ${RESEARCH_SIF:-} ]]; then
        die "Use --build-image or --use-image for a specific MPI target."
    fi
    unset FLEET_RPM_ORIGIN
    original_path=$PATH
    original_cc=${CC:-}
}

fleet_prepare() {
    echo "$alias_id" > "$session/alias"
    echo "$FLEET_SCHEDULER" > "$session/scheduler"
    echo "$FLEET_MPI_MODE" > "$session/mpi-mode"
    echo "Detected $os_id $os_version $arch. Scheduler $FLEET_SCHEDULER."
    fleet_prereqs > "$session/prereqs.log" 2>&1
    grep -E '^(session_exec|scratch_rejected|selected_build_tmpdir|selected_go|selected_gcc|gcc_version|libseccomp_plan|missing_tool|build_prerequisite|fleet_build_ready)=' "$session/prereqs.log" || :
    if [[ $FLEET_BUILD_READY == 0 ]]; then
        echo "Source build blocked. Set FLEET_GCC to a working GCC path for compiler issues. Other runtimes remain independent."
    fi
    # fleet_gcc put the tested GCC ahead of cc for mconfig. Inspect the
    # original site wrappers, without changing the private build environment.
    (
        export PATH=$original_path FLEET_GCC FLEET_GCC_MIN MPICC
        if [[ -n $original_cc ]]; then export CC=$original_cc; else unset CC; fi
        (
            set +u
            if type module >/dev/null 2>&1; then
                module -t avail cpe craype gcc gcc-native cray-mpich 2>&1 || :
            fi
        ) | python3 -I -S discovery/toolchain.py "$session/toolchain.json"
    ) || echo "Additional site compiler observations incomplete."
    python3 -I -S discovery/stack.py plan
    if [[ $FLEET_MPI_MODE == defer ]]; then
        echo "MPI deferred. Compute jobs check shell and offline Python independently on each host."
    fi
    if [[ $option == --plan && -e $ROOT/dist/common ]]; then
        (source discovery/common.sh; common_verify "$ROOT/dist/common")
        echo "Shared application bundle verified. Choose --use-image for the actual run."
    elif [[ -n $image_action ]]; then
        echo "Application $image_action in dist/common. An existing bundle will be verified and reused."
    elif [[ -n ${RESEARCH_SIF:-}${RESEARCH_SHA256:-} ]]; then
        echo 'Workload selection: pinned application SIF. A failed checksum stops application tests.'
    else
        echo 'Local controls only. Use --build-image once and --use-image elsewhere for shared Python and MPI.'
    fi
    if [[ $option == --plan ]]; then
        echo "Preview only. No downloads, Apptainer builds or submissions."
        if [[ -n ${FLEET_RPM_PATH:-}${FLEET_RPM_SHA256:-} ]]; then echo "RPM selection: local signed package."
        elif [[ -n ${FLEET_RPM:-} ]]; then echo "RPM selection: $FLEET_RPM"
        elif [[ $os_id =~ ^(rhel|rocky|almalinux|ol)$ && ${os_version%%.*} == 9 && $arch == x86_64 ]]; then
            echo "RPM selection: pinned EPEL 9."
        elif [[ $FLEET_OFFLINE == 1 ]]; then echo "Offline: provide a signed native package."
        elif [[ $os_id == sles* || $os_id == opensuse* ]]; then echo "RPM selection: try Zypper download."
        else echo "RPM selection: try DNF download on a supported EL host, or supply a signed native package."; fi
        for cmd in apptainer mksquashfs squashfuse_ll squashfuse rpm rpm2cpio cpio mpicc cc srun mpiexec hpc-container-wrapper; do
            printf '%s=%s\n' "$cmd" "$(PATH=$original_path; type -P "$cmd" || echo absent)"
        done
        echo "Compute plan: two tasks on one node, then one per node on two nodes."
        if [[ $FLEET_SCHEDULER == ambiguous ]]; then echo "Set FLEET_SCHEDULER=slurm or pbs."; fi
        if [[ $FLEET_SCHEDULER == none ]]; then echo "No compute submissions planned."; fi
        if ! (host_policy) > "$session/policy.log" 2>&1; then
            cat "$session/policy.log"
            echo "Host FIPS check failed. See policy.log."
            exit 1
        fi
        cat "$session/policy.log"
        [[ $FLEET_BUILD_READY == 1 ]] || exit 1
        exit 0
    fi
    if ! (host_policy) > "$session/policy.log" 2>&1; then
        FLEET_BUILD_READY=0
        FLEET_BUILD_REASON=host-policy
        FLEET_RPM=none
        unset FLEET_RPM_PATH FLEET_RPM_SHA256
        echo "Host FIPS check stopped automatic execution. Saving inventory."
    fi
    echo "$FLEET_BUILD_REASON" > "$session/build-reason"
}

fleet_staged_reader() {
    # The installed and RPM binaries run before the new build. Use the pinned
    # Go for metadata even on systems that started with no Go on PATH.
    (set -e
     export WORK=$FLEET_BUILD_WORK
     if [[ $FLEET_OFFLINE == 0 ]]; then fetch "https://dl.google.com/go/$GO_ARCHIVE" "$GO_SHA"; fi
     go_inspector
     go version) > "$session/go-reader.log" 2>&1 &
    if wait "$!"; then
        export FLEET_GO_READER=$FLEET_BUILD_WORK/toolchain
    else
        echo "Pinned Go reader unavailable. Continuing with independent launches. See go-reader.log."
    fi
}

fleet_helper() {
    local WORK=$FLEET_BUILD_WORK
    export WORK
    if type -P squashfuse_ll >/dev/null || type -P squashfuse >/dev/null; then return; fi
    echo "Attempting a private SquashFUSE helper."
    (set -e
     if [[ $FLEET_OFFLINE == 0 ]]; then ./check fetch --squashfuse; fi
     ./check squashfuse) > "$session/squashfuse.log" 2>&1 &
    if wait "$!"; then echo private > "$session/helper"
    else
        echo unavailable > "$session/helper"
        echo "Helper unavailable. See squashfuse.log. The build result stays separate."
    fi
}

# Persist just enough to replay the exact test in a fresh scheduler environment.
fleet_inputs() {
    local f
    sha256sum fleet check discovery/*.sh discovery/*.py scripts/*.sh src/*.py src/mpi.c
    for f in site.local.sh portable.local.sh "$session"/{control,roles,application,local,mpi-mode,go-control}; do
        if [[ -f $f ]]; then sha256sum "$f"; else echo "absent $f"; fi
    done
}

fleet_roles() {
    local role lane
    for role in system rpm build; do
        lane=$session/$role/lane.tsv
        # A login node restriction need not apply on compute nodes. Require
        # a verified candidate that got as far as the actual runtime checks.
        if [[ -f $lane ]] && grep -Eq $'^reason\t(ok|smoke|runtime-prerequisites)$' "$lane" &&
           grep -qx $'suid\t0' "$lane" && grep -Eq $'^sha256\t[0-9a-f]{64}$' "$lane"; then
            echo "$role"
        fi
    done
}

fleet_each() {
    local scope=$1 stage=$2 role result=0
    export FLEET_TEST_SCOPE=$scope
    unset FLEET_PROBE FLEET_PROBE_SHA
    if [[ ( $scope == portable || $scope == nonmpi ) && -s $session/go-control ]]; then
        export FLEET_PROBE=$session/source/fips-check FLEET_PROBE_SHA
        FLEET_PROBE_SHA=$(<"$session/go-control")
    fi
    while read -r role; do
        unset FLEET_HELPER_DIR
        if [[ $role == build && -f $session/source/squashfuse.sha256 ]]; then
            export FLEET_HELPER_DIR=$session/source
        fi
        echo "Testing $role $scope $stage"
        python3 -I -S discovery/application.py "$alias_id" "$role" "$stage" </dev/null || result=1
    done < "$session/roles"
    return "$result"
}

fleet_mpi_build() (
    export WORK=$1
    mkdir -p "$WORK"
    prepare_build_tmp
    if [[ -z ${MPICC:-} ]] && ! type -P mpicc >/dev/null; then
        # On Cray restore the MPI wrapper, never the temporary GCC shim.
        MPICC=cc
    fi
    mpi_build
)

fleet_stage_inputs() {
    local scope=portable
    if [[ -n ${RESEARCH_SIF:-}${RESEARCH_SHA256:-} ]]; then
        if [[ ${RESEARCH_SIF:-} == /* && $RESEARCH_SIF =~ ^/[A-Za-z0-9_./+-]+$ &&
              ${RESEARCH_SHA256:-} =~ ^[a-f0-9]{64}$ && -f $RESEARCH_SIF &&
              $(digest "$RESEARCH_SIF") == "$RESEARCH_SHA256" ]]; then
            printf '%s\n%s\n' "$RESEARCH_SIF" "$RESEARCH_SHA256" > "$session/application"
        else
            echo "Invalid application path or digest. Only shell controls will run."
            echo BLOCKED > "$session/python.state"
            return 1
        fi
    else
        scope=control
        echo local > "$session/local"
        fleet_mpi_build "$session/mpi-login" > "$session/mpi-login.log" 2>&1 &
        if wait "$!"; then
            echo "Local MPI probe compiled."
        else
            echo "MPI compiler unavailable here. Will retry in the allocation."
        fi
        if [[ $(<"$session/compile") != PASS ]] ||
            ! WORK=$session/source ./check python-image > "$session/python-image.log" 2>&1; then
            echo "Local Python image unavailable. Check Python 3.10+, python-image.log or provide a shared SIF."
            echo BLOCKED > "$session/python.state"
            return 1
        fi
        RESEARCH_SIF=$session/source/python.sif
        RESEARCH_SHA256=$(digest "$RESEARCH_SIF")
    fi
    if [[ $FLEET_OFFLINE == 0 && -z ${image_action:-} ]]; then
        (set -e; fetch "$PIP_URL" "$PIP_SHA"; fetch "$IDNA_URL" "$IDNA_SHA") > "$session/wheels.log" 2>&1 &
        if ! wait "$!"; then echo "Wheel staging failed. See wheels.log."; fi
    fi
    local result=0
    fleet_each "$scope" python || result=1
    if [[ $FLEET_OFFLINE == 0 && ( ${FLEET_HTTPS:-0} == 1 || -n ${PORTABLE_WHEEL_URL:-} ) ]]; then
        fleet_each "$scope" https || result=1
    fi
    if [[ $result == 0 ]]; then echo PASS > "$session/python.state"
    else echo REVIEW > "$session/python.state"; fi
    return "$result"
}

fleet_status() {
    local stage
    echo "Private evidence $session"
    for stage in login python one two; do
        printf '%-8s ' "$stage"
        if [[ -s $session/$stage.state ]]; then cat "$session/$stage.state"
        elif [[ -s $session/$stage.id ]]; then echo "Submitted $(<"$session/$stage.id"). No completion record yet."
        else echo "No result"; fi
    done
}

fleet_progress() {
    python3 -I -S discovery/fleet.py progress "$alias_id" "$session"
}

fleet_submit_and_record() {
    local result=0
    fleet_queue || result=1
    fleet_progress || return 1
    return "$result"
}

fleet_queue() {
    local stage dependency=''
    local -a selected
    [[ -s $session/roles && -s $session/control && -s $session/inputs ]] ||
        die "No eligible compute controls in this run."
    if [[ $FLEET_SCHEDULER == none || $FLEET_SCHEDULER == ambiguous ]]; then
        echo "No scheduler selected. Set FLEET_SCHEDULER=slurm or pbs, then run ./fleet auto $alias_id --resume."
        for stage in one two; do
            if [[ ! -e $session/$stage.id ]]; then echo 'NO SCHEDULER' > "$session/$stage.state"; fi
        done
        return 1
    fi
    if [[ -s $session/queued-with && $(<"$session/queued-with") != "$FLEET_SCHEDULER" ]]; then
        die "The first job used another scheduler. No new submission."
    fi
    fleet_inputs | cmp -s - "$session/inputs" || die "Kit or workload settings changed. Start a fresh auto run."
    if [[ -s $session/application ]]; then
        mapfile -t selected < "$session/application"
        verify "${selected[0]}" "${selected[1]}" >/dev/null
    fi
    for stage in one two; do
        if [[ ! -e $session/$stage.id ]]; then
            if [[ ! -e $session/job-$stage.sh ]]; then
                : > "$session/$stage.state"
            fi
            if ! fleet_scheduler_submit "$session" "$alias_id" "$BASELINE_SHA256" "$stage" "$dependency"; then
                if [[ ! -s $session/$stage.state ]]; then echo 'SUBMISSION ERROR' > "$session/$stage.state"; fi
                echo "Review scheduler.local.sh and the message above. Use ./fleet auto $alias_id --resume after correcting a rejection."
                return 1
            fi
            echo "$FLEET_SCHEDULER" > "$session/queued-with"
            echo "$FLEET_JOB_ID" > "$session/$stage.id"
            echo "Submitted $stage on $FLEET_SCHEDULER as $FLEET_JOB_ID"
        fi
        # A completed first job may already have aged out of the scheduler.
        if [[ $stage == one && ! -f $session/one.finished ]]; then dependency=$(<"$session/one.id"); fi
    done
    echo "Run ./fleet status $alias_id for saved results. Submission is not a test pass."
}

fleet_worker() {
    local stage=$1 rc=0 mpi=$session/mpi-login
    export LC_ALL=C PROOF_OPENSSL=0 PROOF_GCC=0 BUILD_TMPDIR=$session
    export FLEET_IMAGE_KIND
    echo RUNNING > "$session/$stage.state"
    worker_state=$session/$stage.state
    trap 'echo INTERRUPTED > "$worker_state"; fleet_progress || :' EXIT
    fleet_inputs | cmp -s - "$session/inputs" || die "Kit or workload settings changed after submission."
    (host_policy)
    mapfile -t control < "$session/control"
    FLEET_IMAGE_KIND=${control[0]}
    RESEARCH_SIF=${control[1]}
    RESEARCH_SHA256=${control[2]}
    verify "$RESEARCH_SIF" "$RESEARCH_SHA256"
    fleet_each smoke "$stage" || rc=1
    if [[ -f $session/application ]]; then
        mapfile -t app < "$session/application"
        RESEARCH_SIF=${app[0]}
        RESEARCH_SHA256=${app[1]}
        if [[ $FLEET_MPI_MODE == defer ]]; then
            fleet_each nonmpi "$stage" || rc=1
        else
            fleet_each portable "$stage" || rc=1
        fi
    elif [[ -f $session/local ]]; then
        if [[ ! -s $mpi/mpi.sha256 ]]; then
            mpi=$session/mpi-$stage
            fleet_mpi_build "$mpi" > "$mpi.log" 2>&1 &
            if ! wait "$!"; then echo "MPI compiler unavailable. See $mpi.log."; rc=1; fi
        fi
        if [[ -s $mpi/mpi.sha256 ]]; then
            sha256sum --quiet -c "$mpi/mpi.sha256"
            export FLEET_LOCAL_MPI=$mpi/mpi/proof FLEET_LOCAL_MPI_SHA
            FLEET_LOCAL_MPI_SHA=$(digest "$FLEET_LOCAL_MPI")
            fleet_each control "$stage" || rc=1
        else rc=1; fi
    else rc=1; fi
    if [[ $rc == 0 ]]; then echo PASS > "$session/$stage.state"
    else echo REVIEW > "$session/$stage.state"; fi
    touch "$session/$stage.finished"
    trap - EXIT
    fleet_progress
    return "$rc"
}

fleet_continue() {
    local rc=0
    echo "${FLEET_RPM_ORIGIN:-$FLEET_RPM}" > "$session/package-source"
    fleet_roles > "$session/roles"
    python3 -I -S discovery/fleet.py save "$alias_id" "$session" run || rc=1
    [[ -s $session/baseline.sha256 ]] || die "Login evidence could not be saved."
    export BASELINE_SHA256
    BASELINE_SHA256=$(<"$session/baseline.sha256")
    echo "${session##*/}" > "$session/current"
    mv -T "$session/current" "$pointer"
    if [[ $rc == 0 ]]; then echo PASS > "$session/login.state"; else echo REVIEW > "$session/login.state"; fi
    if [[ ! -s $session/roles || -z $FLEET_IMAGE_SHA256 ]]; then
        echo BLOCKED | tee "$session/python.state" "$session/one.state" "$session/two.state" >/dev/null
        fleet_progress
        die "No verified runtime and control image pair for compute. Review the saved login comparison."
    fi
    printf '%s\n%s\n%s\n' "$FLEET_IMAGE_KIND" "$FLEET_IMAGE" "$FLEET_IMAGE_SHA256" > "$session/control"
    export PATH=$original_path
    if [[ -n $original_cc ]]; then export CC=$original_cc; else unset CC; fi
    unset SIF SIF_SHA256
    if [[ $(<"$session/compile") == PASS && -f $session/source/installation.sha256 &&
          -x $session/source/fips-check && ! -L $session/source/fips-check ]]; then
        local pinned
        pinned=$(awk -v file="$session/source/fips-check" '$2 == file {print $1}' "$session/source/installation.sha256")
        [[ $pinned =~ ^[a-f0-9]{64}$ ]] || die "Missing bound Go control identity."
        verify "$session/source/fips-check" "$pinned"
        echo "$pinned" > "$session/go-control"
    fi
    if [[ -n $image_action ]]; then
        echo "Preparing the shared Python and MPICH image"
        if ! bash discovery/common.sh "$session" "$image_action" > "$session/common.log" 2>&1; then
            tail -6 "$session/common.log" >&2
            echo BLOCKED | tee "$session/python.state" "$session/one.state" "$session/two.state" >/dev/null
            fleet_progress
            die "No verified application bundle. See $session/common.log. No jobs submitted."
        fi
        RESEARCH_SIF=$ROOT/dist/common/portable.sif
        RESEARCH_SHA256=$(<"$session/common.sha256")
        echo "Transfer dist/common through trusted storage. Keep the original digest."
        echo "export COMMON_SHA256=$RESEARCH_SHA256"
    fi
    fleet_stage_inputs || rc=1
    if [[ -n $image_action && ! -s $session/application ]]; then
        echo BLOCKED | tee "$session/one.state" "$session/two.state" >/dev/null
        fleet_progress
        die "Application check failed. No jobs submitted."
    fi
    fleet_inputs > "$session/inputs"
    if [[ $option == --login-only ]]; then
        echo 'NOT REQUESTED' | tee "$session/one.state" "$session/two.state" >/dev/null
        fleet_progress
    else
        fleet_submit_and_record || rc=1
    fi
    fleet_status
    if [[ $rc != 0 ]]; then echo "Partial results saved. Review SUMMARY.md and the named logs."; fi
    return "$rc"
}
