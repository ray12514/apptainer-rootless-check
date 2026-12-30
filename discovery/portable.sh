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
        [[ -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] || die "Run MPI in a Slurm or PBS allocation."
        if [[ $stage == two ]]; then nodes=2; fi
        [[ $# == 1 || ( $# == 3 && $2 == rank ) ]] || die "Unexpected MPI arguments." ;;
    *) die "Expected python, https, one or two." ;;
esac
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
if [[ $stage == python || $stage == https ]]; then
    action=python
    if [[ $stage == https ]]; then action=python-online; fi
    prepare_python "$action" "$scratch"
    runtime_helpers
    configure_exec "$scratch"
    python_cmd=("${cli[@]}" exec "${opts[@]}" --cleanenv --bind "$scratch:/proof:rw"
                --bind "$CA_BUNDLE:/proof/ca.pem:ro" "$SIF" python3 -I -S)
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
    if [[ $scope == smoke ]]; then ranks=0 sum=0; fi
    probe_sha=$(digest "$probe")
    printf 'mpi_input_sha256=%s\n' "$probe_sha"
    printf '%s\0' "$SIF_SHA256" "$app_sha" "$starter_sha" "$probe_sha" "$RPM_OVERLAY_MODE" \
        "${MPI_BINDS:-}" "${MPI_LIBDIRS:-}" "$scope" "${FLEET_LOCAL_MPI_SHA:-}" > "$scratch/profile"
    profile=$(digest "$scratch/profile")
    if [[ ${2:-} == rank ]]; then
        [[ $profile == "$3" ]] || die "Rank image, runtime, script or MPI configuration changed."
        if [[ -r /etc/os-release ]]; then
            ( source /etc/os-release; printf 'RANK_OS=%s %s\n' "${ID:-unknown}" "${VERSION_ID:-unknown}" )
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
            else
                verify "$WORK/mpi/proof" "$FLEET_LOCAL_MPI_SHA"
                container_test mpi "$nodes" "$SIF_SHA256"
            fi
            exit
        fi
        runtime_helpers
        configure_exec "$scratch"
        # Keep the scheduler's PMI and fabric environment. Isolate Python imports.
        "${cli[@]}" exec "${opts[@]}" --bind "$probe:/proof/portable_mpi.py:ro" "$SIF" \
            python3 -I -B /proof/portable_mpi.py "$nodes" "$(hostname -s)" "$UID"
        exit
    fi
    mpi_launcher "$nodes"
    "${launcher[@]}" bash "$ROOT/discovery/portable.sh" "$stage" rank "$profile" | tee "$scratch/mpi.log"
    if [[ $scope == smoke || $scope == control ]]; then
        awk -v expected="$nodes" '/Writable bind round trip passed on / {seen[$NF]=1; count++}
            END {exit !(count==2 && length(seen)==expected)}' "$scratch/mpi.log" ||
            die "Incorrect compute placement or missing bind response."
        if [[ $scope == control ]]; then
            [[ $(grep -Ec "MPI_RESULT=PASS expected_nodes=$nodes actual_nodes=$nodes hosts=[^ ]+ sum=3$" "$scratch/mpi.log") == 1 ]] ||
                die "Missing host-built MPI collective."
        fi
    else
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
