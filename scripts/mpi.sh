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
