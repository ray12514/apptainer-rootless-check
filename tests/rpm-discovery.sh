#!/usr/bin/env bash
# Integration test with synthetic inputs in a disposable copy. Never use site
# files or real packages, submit jobs or run any container or RPM program.
set -euo pipefail
umask 077
[[ $UID != 0 && $(uname -s) == Linux ]] || { echo "Use a non-root Linux test account."; exit 1; }
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
mkdir "$scratch"/{discovery,scripts,bin}
cp try-rpm "$scratch"
cp discovery/{rpm.sh,record.py} "$scratch/discovery/"
cp scripts/{compare,release}.sh "$scratch/scripts/"
cd "$scratch"
export PATH=$scratch/bin:$PATH WORK=$scratch/work
export SYSTEM_APPTAINER=$scratch/reference
trial=$WORK/finish.ABCDE123
mkdir -p "$trial/login" "$WORK/install/bin"
touch "$trial/ready" scripts/rpm.sh
echo "$trial" > "$WORK/finish.current"
printf 'phase=login host=fixture uid=%s utc=2026-01-03T00:00:00Z\nslurm_job=none\n' "$UID" > "$trial/login/host.txt"
printf 'WORK=%s\nCOMPARE_SYSTEM=1\nREQUIRE_HOST_FIPS=1\nPROOF_OPENSSL=1\nPROOF_GCC=1\n' "$WORK" > "$trial/profile.txt"
for x in "$SYSTEM_APPTAINER" "$WORK/install/bin/apptainer" bin/rpm bin/rpm2cpio bin/cpio; do
    printf '#!/bin/sh\necho "GNU cpio test"\n' > "$x"
    chmod 700 "$x"
done
sha256sum "$SYSTEM_APPTAINER" > "$WORK/system.sha256"
sha256sum "$WORK/install/bin/apptainer" > "$WORK/installation.sha256"
for x in proof proof-openssl-gcc; do
    echo "$x" > "$WORK/$x.sif"
    sha256sum "$WORK/$x.sif" > "$WORK/$x.sha256"
done
{
    cat "$WORK/proof-openssl-gcc.sha256"
    sha256sum "$WORK/system.sha256" "$WORK/installation.sha256" "$WORK/proof-openssl-gcc.sha256"
    cat "$WORK/installation.sha256" "$WORK/system.sha256"
} > "$trial/checksums.sha256"
cat >scripts/build.sh <<'STUB'
host_policy() { [[ ${FIXTURE:-} != deny ]]; }
STUB
cat > scripts/runtime.sh <<'STUB'
image_checksum() { cut -d" " -f1 "$IMAGE_MANIFEST"; }
container_test() {
    [[ $(digest "$IMAGE") == "$3" ]]
    if [[ $standalone == 1 ]]; then [[ $role == candidate && $IMAGE == "$attempt/proof.sif" ]]; return; fi
    if [[ $PROOF_OPENSSL == 0 ]]; then [[ $IMAGE == "$WORK/proof.sif" && $PROOF_GCC == 0 ]]
    else [[ $IMAGE == "$WORK/proof-openssl-gcc.sif" && $PROOF_GCC == 1 ]]; fi
    if [[ $role == candidate && $PROOF_OPENSSL == 0 && ${FIXTURE:-} == partial ]]; then
        [[ $RPM_OVERLAY_MODE == driver ]]
    fi
}
STUB
cat >>discovery/rpm.sh <<'STUB'
check_signature() { [[ ${FIXTURE:-} != unsigned ]]; }
inspect_payload() { echo "stub"; }
extract_payload() {
    mkdir -p "$prefix"/{bin,libexec/apptainer/bin}
    cd "$prefix"
    touch bin/apptainer libexec/apptainer/bin/starter
    sha256sum ./bin/apptainer ./libexec/apptainer/bin/starter > "$attempt/payload.sha256"
}
check_placement() { [[ $candidate_starter == "$prefix/libexec/apptainer/bin/starter" ]]; }
standalone_image() { echo proof > "$IMAGE"; sha256sum "$IMAGE" > "$IMAGE_MANIFEST"; }
metadata_check() { return 1; }
inspect_links() { :; }
STUB
sha256sum scripts/*.sh > "$trial/setup.sha256"
echo fixture > fixture.rpm
hash=$(sha256sum fixture.rpm | cut -d' ' -f1)
run_fixture() {
    local rc=0
    FIXTURE=$1 ./try-rpm local "$scratch/fixture.rpm" "${3:-$hash}" > "$scratch/result" 2>&1 || rc=$?
    if [[ $rc != "$2" ]]; then cat "$scratch/result"; exit 1; fi
    run=$trial/$(<"$trial/rpm-discovery.current")
    cat "$run/findings.tsv"
    test -s "$run/site-record.md"
    (cd "$run" && sha256sum --quiet -c evidence.sha256 report.sha256)
}
run_fixture deny 1
grep -Fxq $'policy\tFAIL' "$run/findings.tsv"
./try-rpm summary | grep -F 'Comparison blocked.'
run_fixture wrong-digest 1 "$(printf '%064d' 0)"
grep -Fxq $'acquire\tFAIL' "$run/findings.tsv"
run_fixture unsigned 1
grep -Fxq $'signature\tFAIL' "$run/findings.tsv"
test ! -e "$run/prefix"
run_fixture partial 1
grep -Fq '| Original plain proof | PASS | PASS | FAIL | PASS |' "$run/site-record.md"
grep -Fxq $'outcome\tREVIEW' "$run/findings.tsv"
./try-rpm summary | grep -F '| Original plain proof | PASS | PASS | FAIL | PASS |'
run_fixture clean 0
./try-rpm summary | grep -F 'extracted RPM passed both images'
grep -Fq '| Pinned OpenSSL | PASS | PASS | PASS | UNTESTED |' "$run/site-record.md"
grep -Fq '| Original plain proof | PASS | PASS | PASS | UNTESTED |' "$run/site-record.md"
grep -Fxq $'metadata\tREVIEW' "$run/findings.tsv"
./try-rpm report > /dev/null
echo changed >> "$run/findings.tsv"
if ./try-rpm report > /dev/null 2>&1; then exit 1; fi
if ./try-rpm summary > /dev/null 2>&1; then exit 1; fi
echo changed >> "$SYSTEM_APPTAINER"
run_fixture changed 1
grep -Fxq $'pins\tFAIL' "$run/findings.tsv"
export WORK=$scratch/empty
unset SYSTEM_APPTAINER
./try-rpm standalone local "$scratch/fixture.rpm" "$hash" > "$scratch/first"
./try-rpm standalone report > "$scratch/second"
./try-rpm standalone summary | grep -F '| Pinned plain | UNTESTED | UNTESTED | PASS | UNTESTED |'
grep -Fq '| Pinned plain | UNTESTED | UNTESTED | PASS | UNTESTED |' "$scratch/second"
test ! -e "$WORK/finish.current" && test ! -e "$WORK/install"
echo "PASS synthetic discovery, failure isolation, pins and report refresh"
