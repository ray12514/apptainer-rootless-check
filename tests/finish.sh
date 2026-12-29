#!/usr/bin/env bash
# Exercise the continuation from a simulated site without a scheduler or network.
set -euo pipefail
if [[ $(uname -s) != Linux || $UID == 0 ]]; then
    echo "Use unprivileged Linux for the Slurm continuation fixture."
    exit 0
fi
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp -R check finish scripts jobs src "$tmp/"
cd "$tmp"
mv check original
export WORK=$tmp/work SLURM_SUBMIT_DIR=$tmp
export PATH="$tmp/mock:$PATH"
unset PROOF_GCC PROOF_OPENSSL SYSTEM_APPTAINER RPM_APPTAINER REQUIRE_HOST_FIPS SLURM_JOB_ID SIF
mkdir -p "$WORK" mock
chmod 700 "$WORK"
printf 'export COMPARE_SYSTEM=1 PROOF_OPENSSL=1 PROOF_GCC=1\n' > site.local.sh
for file in proof-openssl-gcc.sif private system; do echo "$file" > "$WORK/$file"; done
sha256sum "$WORK/proof-openssl-gcc.sif" > "$WORK/proof-openssl-gcc.sha256"
sha256sum "$WORK/private" > "$WORK/installation.sha256"
sha256sum "$WORK/system" > "$WORK/system.sha256"
cat > check <<'EOF'
#!/usr/bin/env bash
set -eu
echo "$*" >> "$WORK/calls"
case "$*" in
    storage|report|status) exec ./original "$@" ;;
    packages) exit 1 ;;
    'rpm-fips installed') echo 'installed_package=reference'; exit 1 ;;
    login) [[ $PROOF_OPENSSL$PROOF_GCC == 11 ]]; exit "${LOGIN_RC:-0}" ;;
    mpi-build) echo probe > "$WORK/mpi-proof"; sha256sum "$WORK/mpi-proof" > "$WORK/mpi.sha256" ;;
    'test 1'|'test 2') [[ $RUN_PYTHON == 0 && $AP_MPI_TIMING == 1 ]]; echo "MPI_RESULT=PASS expected_nodes=$2 actual_nodes=$2";;
    feature) echo '| tar-data | FAIL | PASS | Reference failed |'; exit 1 ;;
    python-build) echo '| python-install | PASS | PASS | MATCH |' ;;
    hello|assess*|host|version|linkage|stage-images|'fetch --python'|matrix|test|rpm-test|python-online|fips) : ;;
    *) echo "Unexpected step $*" >&2; exit 51 ;;
esac
EOF
cat > mock/sbatch <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$WORK/submitted"
[[ $1 == --test-only ]] && exit 0
n=$(wc -l < "$WORK/submitted")
echo "$((100+n));fixture"
EOF
printf '#!/bin/bash\nexit 1\n' > mock/squeue
printf '#!/bin/bash\necho "101|COMPLETED|0:0|standard|default|1|00:01|node"\n' > mock/sacct
chmod +x check mock/*
fail() { if "$@" >/dev/null 2>&1; then echo "Unexpected success $*" >&2; exit 1; fi; }
fail ./finish submit
fail env LOGIN_RC=1 ./finish login
fail ./finish submit
./finish login > out
grep -q 'Login workload passed' out
trial=$(cat "$WORK/finish.current")
grep -Fxq $'packages\tREVIEW' "$trial/login/result.tsv"
grep -Fxq $'installed-metadata\tREVIEW' "$trial/login/result.tsv"
[[ ! -e $WORK/submitted ]]
./finish stage >out
./finish preview >out
[[ $(grep -c -- '--test-only' "$WORK/submitted") == 3 && ! -e $trial/jobs.tsv ]]
: > "$WORK/submitted"
echo '# template change' >> site.local.sh
fail ./finish submit
sed -i '$d' site.local.sh
./finish submit >out
fail ./finish submit
[[ $(wc -l < "$WORK/submitted") == 3 ]]
grep -q -- '--nodes=1 --ntasks=2 --ntasks-per-node=2' "$WORK/submitted"
grep -q -- '--nodes=2 --ntasks=2 --ntasks-per-node=1.*--dependency=afterok:101' "$WORK/submitted"
if grep -Eq -- '--partition|--account' "$WORK/submitted"; then exit 1; fi
./finish results >out
grep -q 'Job 102 has no receipt' out
SLURM_JOB_ID=101 ./jobs/finish.slurm one "$trial" >out
echo wrong > "$WORK/mpi-proof"
fail env SLURM_JOB_ID=102 ./jobs/finish.slurm two "$trial"
grep -q '^test 1$' "$WORK/calls"
if grep -q '^test 2$' "$WORK/calls"; then exit 1; fi
echo probe > "$WORK/mpi-proof"
fail env SLURM_JOB_ID=103 ./jobs/finish.slurm extras "$trial"
grep -Fxq 'matrix' "$WORK/calls"
grep -Fxq 'rpm-test' "$WORK/calls"
grep -Fxq 'python-build' "$WORK/calls"
./finish results >out
grep -q 'INCOMPLETE job 102' out
sed -n '/^Short results/,$p' out >short
grep -Fq 'tar-data=FAIL/PASS' short
if grep -Eq 'node|default|standard|/tmp|private|[[:digit:]]{3,}' short; then exit 1; fi
grep -q 'Reference failed' out
grep -q 'python-install.*MATCH' out
snap=$(sed -n 's/^Private snapshot //p' out)
(cd "$snap" && sha256sum --quiet -c SHA256SUMS && test -f trial/one/test-1.log && test ! -e site.local.sh)
# A fresh trial has no inherited submissions or stages.
echo 'export COMPARE_SYSTEM=1' >site.local.sh
{
    grep -E '^(ID|VERSION_ID)=' /etc/os-release
    echo "selected_sif_sha256=$(cut -d' ' -f1 "$WORK/proof-openssl-gcc.sha256")"
    echo "PASS login"
} > "$WORK/logs/20261230T000000Z-login-ABC12345"
./finish login >out
grep -Fq 'Using PROOF_OPENSSL=1 PROOF_GCC=1' out
next=$(cat "$WORK/finish.current")
[[ $trial != "$next" ]]
: > "$WORK/submitted"
./finish submit --partition=standard >out
grep -q -- '--partition=standard' "$WORK/submitted"
SLURM_JOB_ID=101 ./jobs/finish.slurm one "$next" >out
SLURM_JOB_ID=102 ./jobs/finish.slurm two "$next" >out
fail env SLURM_JOB_ID=103 ./jobs/finish.slurm extras "$next"
./finish results >out
grep -q 'test-2 .*PASS' out
grep -q 'matrix .*UNSTAGED' out
echo changed > "$WORK/proof-openssl-gcc.sif"
fail ./finish https
fail ./finish login
if grep -Eq '^(build|image)$' "$WORK/calls"; then exit 1; fi
echo 'PASS Slurm continuation, matched SIF, scheduler defaults, isolated failures, job tracking and snapshot checks'
