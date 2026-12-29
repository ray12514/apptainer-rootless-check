#!/usr/bin/env bash
# Local fixtures only. No real allocation, network, namespace or module changes.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release.sh
source scripts/build.sh
source scripts/assess.sh
tmp_root=$(mktemp -d)
trap 'rm -rf -- "$tmp_root"' EXIT
die() { echo "ERROR $*" >&2; exit 1; }
ROOT=$tmp_root
WORK=$ROOT/work
IMAGE=$WORK/proof.sif
REQUIRE_HOST_FIPS=1
mkdir -p "$WORK" "$ROOT/bin" "$ROOT/scratch"
unset ASSESS_COMPILE SLURM_JOB_ID PBS_JOBID WORKDIR BUILD_TMPDIR MPI_LAUNCHER PROOF_OPENSSL PROOF_GCC
export PATH="$ROOT/bin:$PATH" TMPDIR="$ROOT/scratch" MPICC=fixture-mpicc
export GOTMPDIR=$TMPDIR APPTAINER_TMPDIR=$TMPDIR
cat > "$ROOT/check" <<'SCRIPT'
#!/usr/bin/env bash
[[ $1 == can-build ]] || exit 5
echo source >> "$(dirname "$0")/invocations"
echo "fixture can-build probe"
exit "${FAIL_BUILD:-0}"
SCRIPT
cat > "$ROOT/bin/fixture-mpicc" <<'SCRIPT'
#!/usr/bin/env bash
[[ $1 == -O2 && $3 == -o ]] || exit 1
touch "$4" && chmod 700 "$4"
SCRIPT
chmod +x "$ROOT/check" "$ROOT/bin/fixture-mpicc"
for cmd in ldd mksquashfs srun; do ln -s "$(type -P true)" "$ROOT/bin/$cmd"; done
# Indirect calls through assess_trial.
# shellcheck disable=SC2329
host_policy() { echo "host_fips=1"; [[ ${FAIL_GATE:-0} != 1 ]] || die "disabled"; }
# Failure must be noticed even when it precedes another command.
# shellcheck disable=SC2329
runtime_checks() { test "${FAIL_RUNTIME:-0}" != 1; echo "helper visible"; }
# shellcheck disable=SC2329
assess_rpm_deps() { [[ ${FAIL_RPM:-0} != 1 ]]; }
# shellcheck disable=SC2329
assess_python() { echo "python=fixture"; }
# shellcheck disable=SC2329
assess_wheels() { return 1; }
expect() { grep -Fq "assessment=$1 result=$2 " "$ROOT/output" || { cat "$ROOT/output"; die "Expected $1 $2"; }; }

printf '%s:100000:65535\n' "$UID" > "$ROOT/subid"
if assess_mapping "$ROOT/subid"; then die "Accepted insufficient subordinate range"; fi
printf '%s:100000:65536\n' "$UID" > "$ROOT/subid"
assess_mapping "$ROOT/subid"

assess_host > "$ROOT/output"
grep -q '^assessment_role=login compile=0' "$ROOT/output"
expect source-build REVIEW
expect source-inputs REVIEW
expect direct-runtime CANDIDATE
expect offline-wheels REVIEW
[[ ! -f $ROOT/invocations ]]
SLURM_JOB_ID=123 assess_host > "$ROOT/output"
grep -q '^assessment_role=compute compile=0' "$ROOT/output"
expect mpi-launch OBSERVED
[[ ! -f $ROOT/invocations ]]

FAIL_RUNTIME=1 assess_host build > "$ROOT/output"
expect direct-runtime BLOCKED
expect source-build CANDIDATE
expect rpm-build CANDIDATE
expect mpi-compile CANDIDATE
expect sif-assembly CANDIDATE
[[ -s $ROOT/invocations ]]
out=$(sed -n 's/^assessment_file=//p' "$ROOT/output")
[[ -s $out ]]
grep -Fq 'fixture can-build probe' "${out%/*}/can-build.log"
grep -q 'direct-runtime.*BLOCKED' "$out"

FAIL_RPM=1 assess_host build > "$ROOT/output"
expect source-build CANDIDATE
expect rpm-build BLOCKED
FAIL_BUILD=1 assess_host build > "$ROOT/output"
expect source-build BLOCKED
expect direct-runtime CANDIDATE
REQUIRE_HOST_FIPS=0 assess_host build > "$ROOT/output"
expect source-build LAB_ONLY
expect direct-runtime LAB_ONLY
expect rpm-build LAB_ONLY
FAIL_GATE=1 assess_host build > "$ROOT/output"
expect host-policy BLOCKED
expect direct-runtime BLOCKED
expect source-build BLOCKED
APPTAINER_TMPDIR=$ROOT/absent assess_host login > "$ROOT/output"
expect sif-assembly BLOCKED
expect direct-runtime CANDIDATE
[[ -z $(find "$ROOT" -name 'apptainer-assess.*' -print) ]]
echo "PASS independent host assessment, storage, mapping and policy tests"
