#!/usr/bin/env bash
# Orchestration only. No real builds, host probes, RPM downloads or jobs.
set -euo pipefail
umask 077
[[ $UID != 0 && $(uname -s) == Linux ]] || { echo "Run as a non-root Linux test user."; exit 1; }
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp"/{discovery,scripts}
cp rebuild-native "$tmp/"
cp discovery/{rpm,native}.sh "$tmp/discovery/"
cp scripts/{runtime,release}.sh "$tmp/scripts/"
cd "$tmp"
export WORK=$tmp/work WORKDIR=$tmp REQUIRE_HOST_FIPS=1
trial=$WORK/finish.abcdefgh
prior=$trial/rpm-discovery.12345678
mkdir -p "$prior" "$WORK/install/bin"
touch "$trial/ready"
echo "$trial" > "$WORK/finish.current"
echo "${prior##*/}" > "$trial/rpm-discovery.current"
printf 'WORK=%s\nPROOF_OPENSSL=1\nPROOF_GCC=1\nREQUIRE_HOST_FIPS=1\nSIF=\n' "$WORK" > "$trial/profile.txt"
echo original > "$WORK/install/bin/apptainer"
sha256sum "$WORK/install/bin/apptainer" > "$WORK/installation.sha256"
for n in proof proof-openssl-gcc; do
    echo "$n" > "$WORK/$n.sif"
    sha256sum "$WORK/$n.sif" > "$WORK/$n.sha256"
done
cat "$WORK/proof-openssl-gcc.sha256" "$WORK/installation.sha256" > "$trial/checksums.sha256"
{
    printf 'uid\t%s\nunchanged\tPASS\nprivate_plain\tFAIL\nprivate_launch\tPASS\n' "$UID"
    printf 'private_sha256\t%s\n' "$(cut -d' ' -f1 "$WORK/installation.sha256")"
    printf 'plain_sha256\t%s\n' "$(cut -d' ' -f1 "$WORK/proof.sha256")"
    printf 'sif_sha256\t%s\n' "$(cut -d' ' -f1 "$WORK/proof-openssl-gcc.sha256")"
} > "$prior/findings.tsv"
(cd "$prior"; sha256sum findings.tsv > evidence.sha256)
cat >scripts/build.sh <<'MOCK'
host_policy() { [[ $REQUIRE_HOST_FIPS == 1 && ${FAIL:-} != host ]]; }
prepare_build_tmp() { [[ $BUILD_TMPDIR == "$WORKDIR" ]]; }
MOCK
cat >>discovery/native.sh <<'MOCK'
native_build() {
    [[ $WORK != "$base" && $proof_gcc == 1 && ${FAIL:-} != build ]]
    mkdir -p "$PREFIX/bin"
    echo native > "$APP"
    sha256sum "$APP" > "$WORK/installation.sha256"
}
container_test() {
    [[ $1 == smoke && $2 == 0 && $IMAGE == "$base/"* && $runtime_role == user ]]
    verify_image "$3"
    [[ $PROOF_GCC == "$PROOF_OPENSSL" && $SIF == '' ]]
    if [[ $IMAGE == "$base/proof.sif" ]]; then
        [[ $PROOF_OPENSSL == 0 && ${FAIL:-} != plain ]]
    else
        [[ $PROOF_OPENSSL == 1 && ${FAIL:-} != openssl ]]
    fi
}
native_inside() { [[ ${FAIL:-} != inside ]]; }
MOCK
sha256sum scripts/*.sh > "$trial/setup.sha256"
reject() {
    if ./rebuild-native "$@" > log 2>&1; then cat log; echo "Unexpected success"; exit 1; fi
}
FAIL=host reject
FAIL=build reject
FAIL=plain reject
grep -E '^openssl +PASS$' log
FAIL=openssl reject
grep -E '^plain +PASS$' log
FAIL=inside reject
APPTAINERENV_GOLANG_NATIVE_HOSTFIPS_OVERRIDE=1 reject
test ! -f "$WORK/native.current"
./rebuild-native test | grep -Fx 'PASS native rebuild'
cmp "$WORK/native.built" "$WORK/native.current"
./rebuild-native > log
grep -E '^Plain +FAIL +PASS$' log
grep -E '^OpenSSL +PASS +PASS$' log
want=$WORK/$(<"$WORK/native.current")/install/bin/apptainer
[[ $(./rebuild-native path) == "$want" && $(cat "$want") == native ]]
echo "$WORK/finish.00000000" > "$WORK/finish.current"
echo rpm-discovery.00000000 > "$trial/rpm-discovery.current"
./rebuild-native test | grep -Fx 'PASS native rebuild'
echo "$trial" > "$WORK/finish.current"
echo "${prior##*/}" > "$trial/rpm-discovery.current"
FAIL=inside reject
[[ $(./rebuild-native path) == "$want" ]]
sha256sum --quiet -c "$trial/setup.sha256" "$trial/checksums.sha256"
echo changed >> "$WORK/proof.sif"
reject test
grep -Fq 'SHA-256 mismatch' log
echo changed >> "$want"
reject path
echo 'PASS synthetic native rebuild, independent checks, preserved installation and digest guards'
