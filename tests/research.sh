#!/usr/bin/env bash
# Test the LAMMPS launch and fail-closed evidence checks without a scheduler.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
die() { echo "$*" >&2; exit 1; }
source scripts/release.sh
source scripts/compare.sh
source scripts/workloads.sh
source scripts/research.sh

unset MPI_BINDS MPI_LIBDIRS LAMMPS_HOST_BIN LAMMPS_HOST_SHA256 LAMMPS_BIN FI_PROVIDER
unset RESEARCH_FI_INFO RESEARCH_FI_PROVIDER OVERLAY_MODE
mock_output() {
    echo "  2 by 1 by 1 MPI processor grid"
    echo "AP_LJ_DONE step=10 atoms=384 energy=${1:--5.1234}"
    echo "AP_LJ_NODE host=node-1"
    echo "AP_LJ_NODE host=node-${2:-2}"
}
mock_output > "$WORK/paired"
research_result 2 user "$WORK/paired"
if (research_result 1 user "$WORK/paired") 2>/dev/null; then die "Wrong placement accepted"; fi
mock_output -3.0 1 > "$WORK/single"
research_result 1 system "$WORK/single"
if (research_result 2 user "$WORK/single") 2>/dev/null; then die "Same host counted twice"; fi
for change in '/grid/d' 's/step=10/step=11/' 's/atoms=384/atoms=383/' 's/-5.1234/nan/' '/host=node-2/d' '/AP_LJ_DONE/p'; do
    sed "$change" "$WORK/paired" > "$WORK/bad"
    if (research_result 2 system "$WORK/bad") 2>/dev/null; then die "Bad LAMMPS output accepted"; fi
done
echo "PASS LAMMPS output and placement guards"

RESEARCH_SIF=$WORK/lammps.sif
echo fixture > "$RESEARCH_SIF"
RESEARCH_SHA256=$(digest "$RESEARCH_SIF")
APP=private_app
SYSTEM_BIN=reference_app
printf '%s  %s\n' "$RESEARCH_SHA256" "$RESEARCH_SIF" > "$WORK/installation.sha256"
check_system() { :; }
verify_install() { :; }
runtime_checks() { :; }
private_app() { echo demo; }
reference_app() { echo reference; }
mpi_launcher() { launcher=(mock_launcher); }
# shellcheck disable=SC2329
mock_launcher() {
    [[ $# == 7 && $1 == "$ROOT/check" && $2 == research-rank && $4 == "$runtime_role" &&
       $5 == "$RESEARCH_SHA256" && $6 == "$(digest "$ROOT/src/lj.in")" && $7 == "$(research_profile)" ]] ||
        die "Unexpected research rank command."
    if [[ $runtime_role == user ]]; then mock_output "${energy:--5.1234000001}" "$3"
    else mock_output -5.1234 "$3"; fi
}
COMPARE_SYSTEM=1 research_run 2 > "$WORK/paired-log"
grep -Fq 'lammps-2 | PASS | PASS | MATCH' "$WORK/paired-log"
grep -Fq 'energy_comparison=MATCH' "$WORK/paired-log"
if (energy=-4 COMPARE_SYSTEM=1 research_run 2) > "$WORK/mismatch" 2>&1; then die "Energy mismatch accepted"; fi
grep -Fq 'energy_comparison=REVIEW' "$WORK/mismatch"
COMPARE_SYSTEM=0 research_run 1 > "$WORK/standalone"
grep -Fq 'lammps-1 | UNTESTED | PASS | Standalone' "$WORK/standalone"
echo "PASS paired and standalone LAMMPS dispatch"

MPI_BINDS=/modules/mpi:/opt/mpi:ro,/modules/ofi:/opt/ofi:ro
MPI_LIBDIRS=/opt/mpi/lib:/opt/ofi/lib64
RESEARCH_FI_PROVIDER=cxi
LAMMPS_HOST_BIN=$WORK/lmp
echo fixture > "$LAMMPS_HOST_BIN"
chmod 700 "$LAMMPS_HOST_BIN"
LAMMPS_HOST_SHA256=$(digest "$LAMMPS_HOST_BIN")
configure_exec() { cli=(mock_exec); }
# shellcheck disable=SC2329
mock_exec() {
    [[ $* == *"--bind $MPI_BINDS"* && $* == *"--bind $LAMMPS_HOST_BIN:/proof/lmp:ro"* &&
       $* == *"/proof/lmp cxi fi_info" && $APPTAINERENV_LD_LIBRARY_PATH == "$MPI_LIBDIRS" &&
       $* == *'-in /proof/lj.in'* ]] || die "Unexpected research exec."
}
configuration=$(research_profile)
input=$(digest "$ROOT/src/lj.in")
research_rank 1 user "$RESEARCH_SHA256" "$input" "$configuration" > "$WORK/rank"
grep -Fq 'AP_LJ_NODE host=' "$WORK/rank"
if (MPI_LIBDIRS=/changed research_rank 1 user "$RESEARCH_SHA256" "$input" "$configuration") >/dev/null 2>&1; then
    die "Changed rank profile accepted"
fi
if (MPI_BINDS=/modules:/modules:rw research_inputs) >/dev/null 2>&1; then die "Writable bind accepted"; fi
echo change >> "$LAMMPS_HOST_BIN"
if (research_inputs) >/dev/null 2>&1; then die "Changed executable accepted"; fi
echo change >> "$RESEARCH_SIF"
if (research_inputs) >/dev/null 2>&1; then die "Changed SIF accepted"; fi
echo "PASS research rank settings, read-only binds and digest guards"
for required in "$PIP_WHEEL" "$IDNA_WHEEL" "$PIP_SHA" "$IDNA_SHA"; do
    grep -Fq "$required" examples/research.def || die "Refresh the staged wheel names and hashes in the recipe."
done

# Confirm both batch systems source the private site profile and dispatch
# the research task without submitting a job.
printf 'export RESEARCH_SIF=/site/selected.sif\n' > "$WORK/site.local.sh"
cat > "$WORK/check" <<'EOF'
#!/usr/bin/env bash
echo "$RESEARCH_SIF $*"
EOF
chmod 700 "$WORK/check"
for scheduler in slurm pbs; do
    for request in one two; do
        nodes=1
        if [[ $request == two ]]; then nodes=2; fi
        selected=$(SLURM_SUBMIT_DIR=$WORK PBS_O_WORKDIR=$WORK AP_CHECK_TASK=research-$request \
            bash "jobs/$request.$scheduler")
        [[ $selected == "/site/selected.sif research $nodes" ]] || die "Incorrect research task selection."
    done
done
echo "PASS Slurm and PBS research dispatch"
