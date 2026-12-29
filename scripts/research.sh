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
