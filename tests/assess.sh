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
unset USE_STAGED_GO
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
cat > "$ROOT/bin/go" <<'SCRIPT'
#!/usr/bin/env bash
[[ $GOTOOLCHAIN == local && $GOPROXY == off ]] || exit 1
echo "go version ${FIXTURE_GO:-go1.26.10} linux/amd64"
SCRIPT
chmod +x "$ROOT/bin/go"
for cmd in ldd mksquashfs srun; do ln -s "$(type -P true)" "$ROOT/bin/$cmd"; done
# Indirect calls through assess_trial.
# shellcheck disable=SC2329
host_policy() { echo "host_fips=${HOST_FLAG:-1} require_host_fips=$REQUIRE_HOST_FIPS"; [[ ${FAIL_GATE:-0} != 1 ]] || die "disabled"; }
# shellcheck disable=SC2329
probe_namespaces() { echo "namespace_probe=${NS_STATE:-ok}"; [[ ${NS_STATE:-ok} == ok ]]; }
# shellcheck disable=SC2329
probe_fuse_device() { echo "fuse_device=${FUSE_STATE:-ok}"; [[ ${FUSE_STATE:-ok} == ok ]]; }
# Failure must be noticed even when it precedes another command.
# shellcheck disable=SC2329
probe_runtime_tools() { test "${FAIL_RUNTIME:-0}" != 1; echo "helper visible"; }
# shellcheck disable=SC2329
assess_rpm_deps() { [[ ${FAIL_RPM:-0} != 1 ]]; }
# shellcheck disable=SC2329
assess_python() { echo "python=fixture"; }
# shellcheck disable=SC2329
assess_wheels() { return 1; }
expect() { grep -Fq "assessment=$1 result=$2 " "$ROOT/output" || { cat "$ROOT/output"; die "Expected $1 $2"; }; }
action() { grep -Fq "action=$1 owner=$2 " "$ROOT/output" || die "Missing $1 action for $2"; }

printf '%s:100000:65535\n' "$UID" > "$ROOT/subid"
if assess_mapping "$ROOT/subid"; then die "Accepted insufficient subordinate range"; fi
printf '%s:100000:65536\n' "$UID" > "$ROOT/subid"
assess_mapping "$ROOT/subid"

assess_host > "$ROOT/output"
grep -q '^assessment_role=login compile=0' "$ROOT/output"
expect source-build REVIEW
expect source-inputs REVIEW
expect go-compiler OBSERVED
expect direct-runtime CANDIDATE
expect offline-wheels REVIEW
[[ ! -f $ROOT/invocations ]]
for older in go1.21 go1.25.13 go1.26.9; do
    FIXTURE_GO=$older assess_host login > "$ROOT/output"
    expect go-compiler BLOCKED
    expect source-build BLOCKED
    action go-compiler USER_SPACE
    expect direct-runtime CANDIDATE
done
FIXTURE_GO='go1.27.4 (Red Hat 1.27.4-1.el9_9)' assess_host login > "$ROOT/output"
expect go-compiler OBSERVED
SLURM_JOB_ID=123 assess_host > "$ROOT/output"
grep -q '^assessment_role=compute compile=0' "$ROOT/output"
expect mpi-launch OBSERVED
[[ ! -f $ROOT/invocations ]]

FAIL_RUNTIME=1 assess_host build > "$ROOT/output"
expect direct-runtime BLOCKED
expect namespaces OBSERVED
expect fuse-device OBSERVED
action mount-helpers USER_SPACE
if grep -q 'owner=HOST_ADMIN' "$ROOT/output"; then die "A missing helper requested a host change"; fi
expect source-build CANDIDATE
expect rpm-build CANDIDATE
expect mpi-compile CANDIDATE
expect sif-assembly CANDIDATE
[[ -s $ROOT/invocations ]]
out=$(sed -n 's/^assessment_file=//p' "$ROOT/output")
[[ -s $out ]]
grep -Fq 'fixture can-build probe' "${out%/*}/can-build.log"
grep -q 'direct-runtime.*BLOCKED' "$out"
NS_STATE=missing-tool assess_host login > "$ROOT/output"
expect namespaces REVIEW
action namespaces USER_SPACE
FUSE_STATE=absent assess_host build > "$ROOT/output"
action fuse-device HOST_ADMIN
expect direct-runtime BLOCKED
expect source-build CANDIDATE
FUSE_STATE=unavailable assess_host login > "$ROOT/output"
action fuse-device SITE_REVIEW
mkdir "$WORK/libseccomp"
touch "$WORK/libseccomp/files.sha256"
assess_host login > "$ROOT/output"
expect libseccomp OBSERVED
grep -Fq 'Private libseccomp manifest' "$ROOT/output"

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
action host-fips SECURITY_REVIEW
HOST_FLAG=0 FAIL_GATE=1 assess_host build > "$ROOT/output"
action host-fips HOST_ADMIN
expect direct-runtime BLOCKED
expect source-build BLOCKED
APPTAINER_TMPDIR=$ROOT/absent assess_host login > "$ROOT/output"
expect sif-assembly BLOCKED
expect direct-runtime CANDIDATE
[[ -z $(find "$ROOT" -name 'apptainer-assess.*' -print) ]]
echo "PASS independent host assessment, storage, mapping and policy tests"
