#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
export WORK
die() { echo "$*" >&2; exit 1; }
source scripts/release.sh
mkdir "$WORK/logs" "$WORK/bin"
cat > "$WORK/bin/sbatch" <<'EOF'
#!/bin/bash
echo "$*" >> "$WORK/submissions"
echo "${RESPONSE:-42;cluster}"
exit "${CODE:-0}"
EOF
chmod +x "$WORK/bin/sbatch"
cp "$WORK/bin/sbatch" "$WORK/bin/qsub"
export PATH=$WORK/bin:$PATH
./submit --dry-run slurm both >/dev/null
[[ ! -e $WORK/submissions ]]
./submit slurm both -A demo >/dev/null
grep -Fq -- '--dependency=afterok:42 --kill-on-invalid-dep=yes jobs/two.slurm' "$WORK/submissions"
RESPONSE=92.batch ./submit pbs both >/dev/null
grep -Fq -- '-W depend=afterok:92.batch jobs/two.pbs' "$WORK/submissions"
for mode in feature python local images assess assess-build; do
    ./submit pbs "$mode" >/dev/null
    grep -Fq -- "-v AP_CHECK_TASK=$mode jobs/compute.pbs" "$WORK/submissions"
done
if CODE=1 ./submit slurm both >/dev/null; then die "ignored scheduler failure"; fi
if RESPONSE=unknown ./submit slurm both >/dev/null 2>&1; then die "ignored malformed job ID"; fi
[[ $(wc -l < "$WORK/submissions") == 12 ]]
./submit slurm research-both >/dev/null
grep -Fq -- '--export=ALL,AP_CHECK_TASK=research-one jobs/one.slurm' "$WORK/submissions"
grep -Fq -- '--dependency=afterok:42 --kill-on-invalid-dep=yes --export=ALL,AP_CHECK_TASK=research-two jobs/two.slurm' "$WORK/submissions"
RESPONSE=48.batch ./submit pbs research-both >/dev/null
grep -Fq -- '-W depend=afterok:48.batch -v AP_CHECK_TASK=research-two jobs/two.pbs' "$WORK/submissions"
echo 'PASS scheduler dependency and failed submission guards'

echo data > "$WORK/sif"
sha=$(digest "$WORK/sif")
other=$(digest "$WORK/bin/qsub")
printf 'stage=login host=a utc=01\nselected_sif_sha256=%s\nFAIL login (exit 1)\n' "$other" > "$WORK/logs/1"
printf 'stage=login host=b utc=02\nSIF SHA-256 %s\nPASS login\n' "$sha" > "$WORK/logs/2"
printf 'stage=test-1 host=c utc=03\nselected_sif_sha256=%s\nPASS rank-1\n' "$sha" > "$WORK/logs/3"
printf 'stage=build host=d utc=04\nFAIL build (exit 1)\n' > "$WORK/logs/4"
printf 'stage=build host=d utc=05\nPASS build\n' > "$WORK/logs/5"
python3 -I -S src/status.py "$WORK" "$WORK/sif" "$sha" > "$WORK/current"
grep -Fq 'login | PASS | b' "$WORK/current"
grep -Fq 'test-1 | INCOMPLETE' "$WORK/current"
grep -Fq 'test-2 | UNTESTED' "$WORK/current"
grep -Fq 'build | PASS' "$WORK/current"
grep -Fq 'Omitted earlier attempts (1), runs on other primary images (1)' "$WORK/current"
printf 'stage=login host=d utc=06\nselected_sif_sha256=%s\nFAIL login (exit 2)\n' "$sha" > "$WORK/logs/6"
python3 -I -S src/status.py "$WORK" "$WORK/sif" "$sha" | grep -F 'login | FAIL | d'
echo 'PASS selected image reporting and incomplete runs'

for host in first second; do
    printf 'stage=assess-compute host=%s utc=07\nassessment=direct-runtime result=BLOCKED note=test\nPASS assess-compute\n' "$host" > "$WORK/logs/$host"
done
printf 'stage=assess-build host=builder utc=08\nassessment=source-build result=CANDIDATE note=test\nassessment_actions=local\naction=go-compiler owner=USER_SPACE note=module\nPASS assess-build\n' > "$WORK/logs/build-scan"
printf 'stage=rpm-fips-installed host=first utc=09\nrpm_profile=redhat-native-auto component=cli\nPASS rpm-fips-installed\n' > "$WORK/logs/crypto"
printf 'stage=packages host=first utc=09\nFAIL packages (exit 1)\n' > "$WORK/logs/packages"
printf 'stage=research-2 host=first utc=10\nresearch_sif_sha256=%s\nPASS research-2\n' "$other" > "$WORK/logs/other"
RESEARCH_SHA256=$sha python3 -I -S src/status.py "$WORK" "$WORK/sif" "$sha" > "$WORK/current"
grep -Fq 'packages | UNKNOWN' "$WORK/current"
grep -Fq 'build | builder | CANDIDATE' "$WORK/current"
for host in first second; do grep -Fq "compute | $host | UNKNOWN | UNKNOWN | UNKNOWN | BLOCKED" "$WORK/current"; done
if grep -Fq 'research-2 | PASS' "$WORK/current"; then die "Research evidence from different SIF"; fi
RESEARCH_SHA256=$other python3 -I -S src/status.py "$WORK" "$WORK/sif" "$sha" > "$WORK/current"
grep -Fq 'research-2 | PASS' "$WORK/current"
brief=$(sed -n 's/^Private review draft //p' "$WORK/current")
grep -Fq 'Two-node LAMMPS | PASS' "$brief"
grep -Fq 'Paired two-node MPI | UNTESTED' "$brief"
grep -Fq 'Repository inventory | UNKNOWN' "$brief"
grep -Fq 'build builder | — | — | — | go-compiler' "$brief"
grep -Fq 'Installed RPM crypto metadata | METADATA MATCH' "$brief"
grep -Fq 'Runtime activation and approval are untested' "$WORK/current"
echo 'PASS per-host findings, unknown repository and independent research selection'

source scripts/compare.sh
source scripts/workloads.sh
APP=private
SYSTEM_BIN=reference
unset SIF
export COMPARE_SYSTEM=1 BASE_FORMAT=sif
check_system() { :; }
if command -v gmv >/dev/null; then ln -s "$(type -P gmv)" "$WORK/bin/mv"; fi
# shellcheck disable=SC2329
reference() { echo "$4" > "$3"; }
stage_images
verify_install() { :; }
printf 'installed' > "$WORK/installed"
printf '%s  %s\n' "$(digest "$WORK/installed")" "$WORK/installed" > "$WORK/installation.sha256"
# Use the real paired dispatcher with controlled builders and runners.
workload_build() {
    local output=$comparison/$1-$runtime_role.sif
    printf '%s-%s\n' "$1" "$runtime_role" > "$output"
    printf '%s  %s\n' "$(digest "$output")" "$output" > "$output.sha256"
}
workload_run() {
    [[ $SIF == "$IMAGE" && $(digest "$SIF") == "$SIF_SHA256" ]]
    printf '%s %s %s\n' "$runtime_role" "$1" "$SIF_SHA256" >> "$WORK/ran"
}
# shellcheck disable=SC2329
private() { echo version; }
reference() { echo version; }
if command -v sha256sum >/dev/null; then
    extra_workloads matrix > "$WORK/result"
    [[ $(wc -l < "$WORK/ran") == 18 ]]
    grep -Fq 'ubuntu-from-user | PASS | PASS | MATCH' "$WORK/result"
    echo changed >> "$WORK/bases/ubuntu/input.sif"
    if (set -e; stage_images) > "$WORK/drift" 2>&1; then die "corrupt input accepted"; fi
    echo 'PASS cross-builder matrix and input drift guards'
fi
