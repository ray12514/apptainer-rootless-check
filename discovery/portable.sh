#!/usr/bin/env bash
# Invoked by fleet after choosing and auditing one runtime and one application SIF.
# shellcheck disable=SC1091,SC2034
set +x
set -euo pipefail
umask 077
mirror_url=${PORTABLE_WHEEL_URL:-}
unset PORTABLE_WHEEL_URL APPTAINERENV_PORTABLE_WHEEL_URL SINGULARITYENV_PORTABLE_WHEEL_URL
die() { printf 'STOP %s\n' "$*" >&2; exit 1; }
cd "${ROOT:?}"
source scripts/release.sh
source scripts/build.sh
source scripts/runtime.sh
source scripts/python.sh
source scripts/mpi.sh

stage=${1:-}
nodes=1 ranks=0 sum=0
case $stage in
    python|https) [[ $# == 1 ]] || die "Unexpected Python arguments." ;;
    one|two)
        [[ -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] || die "Run compute checks in a Slurm or PBS allocation."
        if [[ $stage == two ]]; then nodes=2; fi
        [[ $# == 1 || ( $# == 3 && $2 == rank ) ]] || die "Unexpected compute arguments." ;;
    *) die "Expected python, https, one or two." ;;
esac
mpi_target=${FLEET_MPI_MODE:-observe}
[[ $mpi_target =~ ^(observe|bundled|cray|defer)$ ]] || die "Invalid MPI target."
if [[ $mpi_target == defer ]]; then
    unset MPI_BINDS MPI_LIBDIRS MPI_LAUNCHER SRUN_MPI FLEET_LOCAL_MPI_SHA FLEET_HOST_MPI FLEET_HOST_FABRIC
    unset APPTAINERENV_LD_LIBRARY_PATH SINGULARITYENV_LD_LIBRARY_PATH
fi
[[ $EUID == "$UID" && $UID != 0 && ${REQUIRE_HOST_FIPS:-} == 1 ]] || die "Use a regular account with host FIPS checks."
[[ $WORK == /* && -d $WORK && -O $WORK && $WORK != *[,:]* ]] || die "Use the private fleet workspace."
[[ $APP == /* && -x $APP && ! -u $APP && ! -g $APP && $SIF == /* && $SIF_SHA256 =~ ^[a-f0-9]{64}$ ]] ||
    die "Expected a verified CLI and pinned application SIF."
host_policy
if [[ -n ${FLEET_HELPER_DIR:-} ]]; then
    sha256sum --quiet -c "$FLEET_HELPER_DIR/squashfuse.sha256"
    export PATH=$FLEET_HELPER_DIR/squashfuse/bin:$PATH
fi
if [[ -n ${BUILD_TMPDIR:-} ]]; then prepare_build_tmp; fi
verify "$SIF" "$SIF_SHA256"
app_sha=$(digest "$APP")
[[ $app_sha == "${EXPECTED_APP_SHA256:-$app_sha}" ]] || die "CLI digest differs from the selected runtime."
[[ $("$APP" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] || die "Expected non-setuid Apptainer."
starter=$("$APP" buildcfg LIBEXECDIR)/apptainer/bin/starter
[[ $starter == /* && -x $starter && ! -u $starter && ! -g $starter ]] || die "Missing non-setuid starter."
starter_sha=$(digest "$starter")
[[ $starter_sha == "${EXPECTED_STARTER_SHA256:-$starter_sha}" ]] || die "Starter digest differs from the selected runtime."
probe=$ROOT/discovery/portable_mpi.py
runtime_role=system stage_name=rpm-test RPM_OVERLAY_MODE=site
case ${OVERLAY_MODE:-auto} in
    auto) ;;
    driver) RPM_OVERLAY_MODE=driver ;;
    *) die "Expected OVERLAY_MODE=auto or driver." ;;
esac
# Do not import extra user mounts or host Python packages into a portable proof.
unset APPTAINER_BIND APPTAINER_BINDPATH APPTAINER_MOUNT SINGULARITY_BIND SINGULARITY_BINDPATH SINGULARITY_MOUNT
scratch=$(mktemp -d "$WORK/portable.XXXXXXXX")
cli=() launcher=()
opts=(--userns --no-home --no-mount cwd --pwd /)
# Run the same separately compiled Go program through each runtime. Its
# result belongs to that program, never to the enclosing CLI or Python.
go_control() {
    if [[ -z ${FLEET_PROBE:-} ]]; then
        echo "IMAGE_GO_CONTROL=UNTESTED"
        return
    fi
    [[ ${FLEET_PROBE_SHA:-} =~ ^[0-9a-f]{64}$ ]] || die "Go control has no recorded digest."
    mkdir "$scratch/go"
    install -m755 "$FLEET_PROBE" "$scratch/go/check"
    verify "$scratch/go/check" "$FLEET_PROBE_SHA"
    if "${cli[@]}" exec "${opts[@]}" --cleanenv --bind "$scratch/go:/proof:ro" \
            "$SIF" /proof/check | tee "$scratch/go.log" &&
        grep -Eq '^(go_fips_enabled=true module=v1\.0\.0|sha256_provider=vendor/github.com/golang-fips/openssl/v2) sha256=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad$' "$scratch/go.log"; then
        echo "IMAGE_GO_CONTROL=PASS"
    elif grep -Eq '^(go_fips_enabled|fips_backend|sha256_provider)=' "$scratch/go.log"; then
        echo "IMAGE_GO_CONTROL=FAIL"
    else
        echo "IMAGE_GO_CONTROL=BLOCKED"
    fi
}

deferred_complete() {
    local id name
    if [[ -n ${SLURM_JOB_ID:-} ]]; then
        id=${SLURM_PROCID:-}
        [[ $id =~ ^[01]$ ]] || die "Missing Slurm task index."
    else
        id=${PBS_TASKNUM:-}
        [[ $id =~ ^[0-9A-Fa-f]+$ ]] || die "Missing PBS task index."
    fi
    name=$(hostname)
    [[ $name =~ ^[a-zA-Z0-9_.-]+$ ]] || die "Missing compute host identity."
    printf 'NONMPI_TASK task=%s node=%s\n' "$id" "$name"
}

deferred_launch() {
    local key rc=0
    local -a tasks
    if [[ -n ${SLURM_JOB_ID:-} ]]; then
        echo NONMPI_LAUNCH=slurm-none
        launcher=(srun --mpi=none --kill-on-bad-exit=1 -N "$nodes" -n 2 --ntasks-per-node=$((2/nodes)))
    else
        echo NONMPI_LAUNCH=pbsdsh
        launcher=(pbsdsh -c 2 --)
    fi
    # PBS can start a task with just the original job environment, route its
    # output outside the pipe and return zero even if the task failed. Keep
    # the task settings and two independent logs in this private shared run.
    {
        # Each task allocates its own log after the launcher starts it.
        # shellcheck disable=SC2016
        printf 'set -eu\numask 077\nexec >"$(mktemp %q)" 2>&1\n' "$scratch/task.XXXXXXXX"
        for key in ROOT WORK PATH LD_LIBRARY_PATH APP SIF SIF_SHA256 BUILD_TMPDIR OVERLAY_MODE REQUIRE_HOST_FIPS \
                CA_BUNDLE EXPECTED_APP_SHA256 EXPECTED_STARTER_SHA256 FLEET_HELPER_DIR FLEET_TEST_SCOPE \
                FLEET_MPI_MODE FLEET_IMAGE_KIND PROOF_OPENSSL FLEET_PROBE FLEET_PROBE_SHA; do
            if [[ -n ${!key:-} ]]; then printf 'export %s=%q\n' "$key" "${!key}"; fi
        done
        printf 'exec /bin/bash %q %q rank %q\n' "$ROOT/discovery/portable.sh" "$stage" "$profile"
    } > "$scratch/worker.sh"
    "${launcher[@]}" /bin/bash "$scratch/worker.sh" || rc=$?
    tasks=("$scratch"/task.????????)
    [[ -f ${tasks[0]} ]] || die "No compute task logs."
    cat "${tasks[@]}" | tee "$scratch/mpi.log"
    [[ $rc == 0 && ${#tasks[@]} == 2 ]] || die "Expected two successful compute tasks."
    tail -n 1 -q "${tasks[@]}" | awk -v expected="$nodes" '
        /^NONMPI_TASK task=[[:xdigit:]]+ node=[[:alnum:]_.-]+$/ {ids[$2]=1; hosts[$3]=1; count++}
        END {exit !(count==2 && length(ids)==2 && length(hosts)==expected)}' ||
        die "Missing, duplicate or misplaced compute tasks."
}
if [[ $stage == python || $stage == https ]]; then
    action=python
    if [[ $stage == https ]]; then action=python-online; fi
    prepare_python "$action" "$scratch"
    runtime_helpers
    configure_exec "$scratch"
    go_control
    cp "$ROOT/discovery/fips_probe.py" "$scratch/"
    python_cmd=("${cli[@]}" exec "${opts[@]}" --cleanenv --bind "$scratch:/proof:rw"
                --bind "$CA_BUNDLE:/proof/ca.pem:ro" "$SIF" python3 -I -S -c
                'import runpy,sys; runpy.run_path("/proof/fips_probe.py",run_name="__main__"); sys.argv=sys.argv[1:]; runpy.run_path(sys.argv[0],run_name="__main__")')
    marker='Verified HTTPS download from files.pythonhosted.org'
    if [[ $stage == https && -n $mirror_url ]]; then
        marker='Verified HTTPS download from site mirror'
        cp "$ROOT/discovery/mirror.py" "$scratch/"
        # Keep the endpoint out of arguments, logs and the staged wheel lock.
        printf '%s' "$mirror_url" | "${python_cmd[@]}" /proof/mirror.py |
            sed '/^Using staged wheel offline\. HTTPS untested\.$/d' | tee "$scratch/python.log"
    else
        "${python_cmd[@]}" /proof/python_check.py "$action" | tee "$scratch/python.log"
    fi
    grep -Eq "^idna=[^ ]+ import=/proof/packages/[^ ]+ uid=$UID$" "$scratch/python.log" ||
        die "No fresh package import with the original UID."
    if [[ $stage == https ]]; then
        grep -Fxq "$marker" "$scratch/python.log" ||
            die "No verified HTTPS transfer."
    fi
else
    ranks=2 sum=3
    scope=${FLEET_TEST_SCOPE:-portable}
    if [[ $mpi_target == defer ]]; then
        [[ $scope == smoke || $scope == nonmpi ]] || die "Use shell or offline Python checks when MPI is deferred."
    elif [[ $scope == nonmpi ]]; then die "Use FLEET_MPI_MODE=defer for independent Python checks."; fi
    if [[ $scope == smoke || $scope == nonmpi ]]; then ranks=0 sum=0; fi
    probe_sha=$(digest "$probe")
    printf 'mpi_input_sha256=%s\n' "$probe_sha"
    printf '%s\0' "$SIF_SHA256" "$app_sha" "$starter_sha" "$probe_sha" "$RPM_OVERLAY_MODE" \
        "${MPI_BINDS:-}" "${MPI_LIBDIRS:-}" "$scope" "${FLEET_LOCAL_MPI_SHA:-}" \
        "$mpi_target" "${FLEET_HOST_MPI:-}" "${FLEET_HOST_FABRIC:-}" "${FLEET_PROBE_SHA:-}" \
        "$(digest "$ROOT/discovery/stack.py")" "$(digest "$ROOT/discovery/fips_probe.py")" > "$scratch/profile"
    profile=$(digest "$scratch/profile")
    if [[ ${2:-} == rank ]]; then
        [[ $profile == "$3" ]] || die "Rank image, runtime, script or MPI configuration changed."
        if [[ -r /etc/os-release ]]; then
            ( source /etc/os-release; printf 'RANK_OS=%s %s\n' "${ID:-unknown}" "${VERSION_ID:-unknown}" )
        fi
        if [[ $scope == nonmpi ]]; then
            bash "$ROOT/discovery/portable.sh" python | tee "$scratch/install.log" | sed '/^PORTABLE_RESULT=/d'
            [[ $(tail -1 "$scratch/install.log") == "PORTABLE_RESULT=PASS stage=python sif_sha256=$SIF_SHA256 nodes=1 ranks=0 sum=0" ]] ||
                die "Incomplete offline Python check."
            deferred_complete
            exit
        fi
        if [[ -n ${MPI_BINDS:-} ]]; then
            IFS=, read -r -a mounts <<< "$MPI_BINDS"
            for item in "${mounts[@]}"; do
                [[ $item =~ ^/[A-Za-z0-9_./+-]+:/[A-Za-z0-9_./+-]+:ro$ ]] ||
                    die "Use absolute source:destination:ro MPI_BINDS entries."
            done
            opts+=(--bind "$MPI_BINDS")
        fi
        if [[ -n ${MPI_LIBDIRS:-} ]]; then
            [[ $MPI_LIBDIRS =~ ^/[A-Za-z0-9_./+-]+(:/[A-Za-z0-9_./+-]+)*$ ]] || die "Invalid MPI_LIBDIRS."
            export APPTAINERENV_LD_LIBRARY_PATH=$MPI_LIBDIRS
        fi
        if [[ $scope == smoke || $scope == control ]]; then
            IMAGE=$SIF
            if [[ ${FLEET_IMAGE_KIND:-} == plain ]]; then
                SIF=''
                IMAGE_MANIFEST=$scratch/image.sha256
                printf '%s  %s\n' "$SIF_SHA256" "$IMAGE" > "$IMAGE_MANIFEST"
            fi
            if [[ $scope == smoke ]]; then
                container_test smoke 0 "$SIF_SHA256"
                if [[ $mpi_target == defer ]]; then deferred_complete; fi
            else
                verify "$WORK/mpi/proof" "$FLEET_LOCAL_MPI_SHA"
                container_test mpi "$nodes" "$SIF_SHA256"
            fi
            exit
        fi
        runtime_helpers
        configure_exec "$scratch"
        go_control
        if [[ $mpi_target == bundled ]]; then
            export APPTAINERENV_LD_LIBRARY_PATH=/opt/mpich/lib
            export APPTAINERENV_MPI4PY_LIBMPI=/opt/mpich/lib/libmpi.so.12
        elif [[ $mpi_target == cray ]]; then
            # HPE's provider/NIC selection messages stay in the local log.
            export APPTAINERENV_MPICH_OFI_VERBOSE=1
        fi
        mkdir "$scratch/rank"
        cp "$probe" "$ROOT/discovery/fips_probe.py" "$scratch/rank/"
        verify "$scratch/rank/portable_mpi.py" "$probe_sha"
        # Keep the scheduler's PMI and fabric environment. Isolate Python imports.
        "${cli[@]}" exec "${opts[@]}" --bind "$scratch/rank:/proof:ro" "$SIF" \
            python3 -I -B /proof/portable_mpi.py "$nodes" "$(hostname -s)" "$UID" | tee "$scratch/rank.log"
        # Compare before returning to the launcher. The host inode numbers
        # belong to this compute node, not necessarily the first allocated node.
        python3 -I -S "$ROOT/discovery/stack.py" rank "$scratch/rank.log"
        exit
    fi
    # Try direct PMI for the wheel only when Slurm advertises pmi2. Keep
    # explicit site selections and custom launchers. Never change Cray defaults.
    if [[ $scope == portable && $mpi_target == bundled && -n ${SLURM_JOB_ID:-} &&
          -z ${MPI_LAUNCHER:-}${SRUN_MPI:-} ]]; then
        if plugins=$(srun --mpi=list 2>&1) && grep -Eq '^[[:space:]]*pmi2[[:space:]]*$' <<< "$plugins"; then
            SRUN_MPI=pmi2
        fi
    fi
    if [[ $mpi_target == defer ]]; then
        deferred_launch
    else
        if [[ -n ${MPI_LAUNCHER:-} ]]; then echo 'MPI_LAUNCH=custom'
        elif [[ -n ${SLURM_JOB_ID:-} ]]; then echo "MPI_LAUNCH=slurm-${SRUN_MPI:-default}"
        else echo 'MPI_LAUNCH=mpiexec'; fi
        mpi_launcher "$nodes"
        "${launcher[@]}" bash "$ROOT/discovery/portable.sh" "$stage" rank "$profile" | tee "$scratch/mpi.log"
    fi
    if [[ $scope == smoke || $scope == control ]]; then
        awk -v expected="$nodes" '/Writable bind round trip passed on / {seen[$NF]=1; count++}
            END {exit !(count==2 && length(seen)==expected)}' "$scratch/mpi.log" ||
            die "Incorrect compute placement or missing bind response."
        if [[ $scope == control ]]; then
            [[ $(grep -Ec "MPI_RESULT=PASS expected_nodes=$nodes actual_nodes=$nodes hosts=[^ ]+ sum=3$" "$scratch/mpi.log") == 1 ]] ||
                die "Missing host-built MPI collective."
        fi
    elif [[ $scope == portable ]]; then
        for rank in 0 1; do
            [[ $(grep -c "PORTABLE_RANK=$rank nodes=$nodes size=2 sum=3$" "$scratch/mpi.log") == 1 ]] ||
                die "Expected one completed collective on each of two ranks."
        done
    fi
    verify "$probe" "$probe_sha"
fi
verify "$SIF" "$SIF_SHA256"
verify "$APP" "$app_sha"
verify "$starter" "$starter_sha"
printf 'PORTABLE_RESULT=PASS stage=%s sif_sha256=%s nodes=%s ranks=%s sum=%s\n' \
    "$stage" "$SIF_SHA256" "$nodes" "$ranks" "$sum"
