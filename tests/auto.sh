#!/usr/bin/env bash
# Exercise the actual dispatcher, worker scripts and reports with synthetic site commands.
set -euo pipefail
umask 077
[[ $(uname -s) == Linux && $UID != 0 ]] || { echo 'SKIP needs unprivileged Linux'; exit 0; }
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
cleanup() {
    if [[ $? != 0 ]]; then tail -25 "$tmp"/transcript || :; fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
mkdir -p "$tmp"/{scripts,src,discovery,dist,bin}
cp fleet "$tmp/"
cp discovery/*.{py,sh} "$tmp/discovery/"
cp scripts/{build,release,runtime,mpi,python}.sh "$tmp/scripts/"
cp src/{mpi.c,python_check.py} "$tmp/src/"
cd "$tmp"
unset WORK WORKDIR REQUIRE_HOST_FIPS USE_STAGED_GO FLEET_SCHEDULER FLEET_ACCOUNT FLEET_QUEUE FLEET_APP
unset SLURM_JOB_ID PBS_JOBID SIF SIF_SHA256 RESEARCH_SIF RESEARCH_SHA256 BUILD_TMPDIR FLEET_GCC_MIN COMMON_SHA256
export FLEET_OFFLINE=1 FLEET_RPM=epel9 PATH="$tmp/bin:/usr/bin:/bin"
echo input > dist/fixture
echo original > bin/apptainer
echo shared > shared.sif
echo '#!/bin/bash' > bin/go
echo 'echo "go version go1.19.1 linux/amd64"' >> bin/go
cat > bin/sbatch <<'SH'
#!/bin/bash
echo "$*" >> calls
if [[ $* == *job-one.sh ]]; then echo 17
elif [[ $* == *account=test* ]]; then echo 18
else echo 'account required' >&2; exit 1; fi
SH
cat > bin/qsub <<'SH'
#!/bin/bash
echo "$*" >> calls
if [[ $* == *job-one.sh ]]; then echo 19.pbs; else echo 20.pbs; fi
SH
echo '#!/bin/bash' > bin/mpicc
cat >> bin/mpicc <<'SH'
set -eu
if [[ $1 == -E ]]; then echo 'FLEET_FRONTEND GCC 13 2 0'; exit 0; fi
while [[ $1 != -o ]]; do shift; done
cp /bin/true "$2"
SH
chmod +x bin/*
mkdir -p staging/go/bin
printf '#!/bin/bash\necho "go version go1.26.12 linux/amd64"\n' > staging/go/bin/go
chmod +x staging/go/bin/go
tar -czf dist/test-go.tar.gz -C staging go
cat >> scripts/release.sh <<'SH'
ARCHIVE=fixture
SOURCE_SHA=$(digest "$ROOT/dist/fixture")
GO_ARCHIVE=test-go.tar.gz
GO_SHA=$(digest "$ROOT/dist/test-go.tar.gz")
SH
cat >> scripts/build.sh <<'SH'
host_policy() { echo "host_fips=1 require_host_fips=1"; [[ ${TEST_FIPS:-1} == 1 ]] || die policy; }
probe_seccomp() { die "Broken header"; }
SH
cat > check <<'SH'
#!/bin/bash
set -eu
echo "$1" >> checks
case $1 in
    assess) echo 'host_fips=1 require_host_fips=1' ;;
    packages) : ;;
    build) [[ $USE_STAGED_GO == 1 && -d $WORK/libseccomp ]]; echo APPTAINER_SUID_INSTALL=0 ;;
    squashfuse) exit 1 ;;
    seccomp) mkdir "$WORK/libseccomp" ;;
    python-image) echo python > "$WORK/python.sif" ;;
    *) exit 2 ;;
esac
SH
chmod +x check
cat > discovery/lane.sh <<'SH'
set -eu
s=$2
case "$1" in
    system) app=$ROOT/bin/apptainer ;;
    rpm) app=$s/rpm/prefix/bin/apptainer ;;
    build) app=$s/source/install/bin/apptainer ;;
esac
if [[ $1 != system ]]; then
    mkdir -p "$(dirname "$app")"
    cp /bin/true "$app"
fi
if [[ $1 == build ]]; then
    cp /bin/true "$s/source/fips-check"
    sha256sum "$s/source/fips-check" > "$s/source/installation.sha256"
fi
echo plain > "$FLEET_IMAGE"
sha256sum "$FLEET_IMAGE" > "$FLEET_IMAGE.sha256"
digest=$(cut -d' ' -f1 "$FLEET_IMAGE.sha256")
echo "selected_sif_sha256=$digest"
echo "inside_uid=$UID host_userns=a inside_userns=b host_mntns=c inside_mntns=d"
echo "Writable bind round trip passed on sample"
{
    printf 'result\tPASS\nsuid\t0\nversion\t1.6.1\nreason\tok\noverlay\tdefault\n'
    printf 'sif_sha256\t%s\nsha256\t%s\nrpm_sha256\t%s\n' "$digest" "$(sha256sum "$app" | cut -d' ' -f1)" "$digest"
} > "$s/$1/lane.tsv"
SH
cat > discovery/portable.sh <<'SH'
set -eu
echo "host_fips=1 require_host_fips=1"
if [[ $FLEET_TEST_SCOPE == portable ]]; then
    [[ -x $FLEET_PROBE && $FLEET_PROBE_SHA == "$(sha256sum "$FLEET_PROBE" | cut -d' ' -f1)" ]]
    if [[ $FLEET_MPI_MODE == bundled && $1 != python ]]; then
        for rank in 0 1; do
            printf 'RANK_STACK rank=%s family=mpich mpi=bundled fabric=unknown mpi_sha=%s fabric_sha=unknown pe=unknown module=unknown\n' "$rank" "$SIF_SHA256"
        done
    fi
fi
n=1 r=0 t=0
if [[ $1 == python ]]; then echo "CA bundle SHA-256 $SIF_SHA256"
else
    if [[ $1 == two ]]; then n=2; fi
    if [[ $FLEET_TEST_SCOPE == nonmpi ]]; then
        [[ $FLEET_MPI_MODE == defer && -x $FLEET_PROBE ]]
        echo "NONMPI_LAUNCH=pbsdsh"
        echo "CA bundle SHA-256 $SIF_SHA256"
        echo "CA bundle SHA-256 $SIF_SHA256"
        for i in 0 1; do
            echo "PYTHON_FIPS openssl=3.5.10 enabled=unknown sha256=PASS tls=PASS ca=PASS hashlib_fips=0"
            echo IMAGE_GO_CONTROL=PASS
        done
    elif [[ $FLEET_TEST_SCOPE != smoke ]]; then r=2 t=3; fi
    if [[ $FLEET_TEST_SCOPE == control ]]; then sha256sum -c "$WORK/mpi.sha256"; fi
fi
echo "PORTABLE_RESULT=PASS stage=$1 sif_sha256=$SIF_SHA256 nodes=$n ranks=$r sum=$t"
SH
run() { ./fleet "$@" >> transcript 2>&1; }
run auto first --plan
grep -q 'Scheduler ambiguous' transcript
grep -q 'MPI target=observe' transcript
grep -q 'Login inventory only' transcript
[[ ! -f checks && ! -f calls ]]
echo 'FLEET_SCHEDULER=slurm' > scheduler.local.sh
if run auto first; then exit 1; fi
s=$tmp/work/$(<work/auto-first.current)
grep -Fq 'go version go1.26.12 linux/amd64' "$s/go-reader.log"
[[ $(<"$s/one.id") == 17 && ! -e $s/two.id ]]
grep -Fq 'SUBMITTED | SUBMISSION ERROR' fleet-results/SUMMARY.md
echo 'FLEET_ACCOUNT=test' >> scheduler.local.sh
run auto first --resume
run auto first --resume
[[ $(wc -l < calls) == 3 && $(grep -cx build checks) == 1 ]]
[[ $(<"$s/two.id") == 18 ]]
for job in one two; do
    SLURM_JOB_ID=17 bash "$s/job-$job.sh" >> transcript 2>&1
    [[ $(<"$s/$job.state") == PASS ]]
done
run status first
grep -Fq 'slurm | PASS | PASS | PASS | PASS' fleet-results/SUMMARY.md
grep -Fq '| first | rpm | PASS | PASS | PASS | UNTESTED | PASS | PASS |' fleet-results/SUMMARY.md
grep -q 'Go staged' fleet-results/REPORT.md
grep -q 'remains unproven' fleet-results/SUMMARY.md
echo 'FLEET_SCHEDULER=pbs' > scheduler.local.sh
printf 'RESEARCH_SIF=%s/shared.sif\nRESEARCH_SHA256=%s\n' "$tmp" "$(sha256sum shared.sif | cut -d' ' -f1)" > portable.local.sh
run auto second
s=$tmp/work/$(<work/auto-second.current)
grep -q 'afterany:19.pbs' calls
for job in one two; do PBS_JOBID=19.pbs bash "$s/job-$job.sh" >> transcript 2>&1; done
grep -q 'Latest application tests' fleet-results/SUMMARY.md
grep -q 'remains unproven' fleet-results/SUMMARY.md
echo '# test drift' >> portable.local.sh
if PBS_JOBID=19.pbs bash "$s/job-two.sh" >> transcript 2>&1; then exit 1; fi
grep -q 'changed after submission' transcript
grep -q INTERRUPTED fleet-results/SUMMARY.md
if FLEET_GCC_MIN=999 run auto third --login-only; then exit 1; fi
grep -q 'Private build prerequisite blocked. gcc-version' fleet-results/REPORT.md
[[ $(grep -cx build checks) == 2 && $(wc -l < calls) == 5 ]]
if TEST_FIPS=0 run auto fourth --plan; then exit 1; fi
[[ $(wc -l < calls) == 5 ]]
if run auto conflict --build-image; then exit 1; fi
mv portable.local.sh custom-settings
if run auto missing --use-image; then exit 1; fi
if run auto broken --build-image; then exit 1; fi
grep -q 'No verified application bundle' transcript
[[ $(wc -l < calls) == 5 && ! -e dist/common ]]
# Reuse a synthetic transferred image. No application build or extra wheel fetch.
cat >> scripts/release.sh <<'SH'
PIP_SHA=$(digest "$ROOT/dist/fixture")
IDNA_SHA=$PIP_SHA
SH
export ROOT=$tmp
# shellcheck disable=SC1091
source scripts/release.sh
mkdir dist/common
cp dist/fixture "dist/common/$PIP_WHEEL"
cp dist/fixture "dist/common/$IDNA_WHEEL"
cp shared.sif dist/common/portable.sif
(cd dist/common && sha256sum portable.sif > portable.sif.sha256)
export COMMON_SHA256
COMMON_SHA256=$(digest shared.sif)
run auto builder --build-image --login-only
[[ $(wc -l < calls) == 5 && -f dist/$PIP_WHEEL && -f dist/$IDNA_WHEEL ]]
s=$tmp/work/$(<work/auto-builder.current)
[[ $(<"$s/common.sha256") == "$COMMON_SHA256" && ! -e $s/local ]]
FLEET_MPI_MODE=bundled run auto receiver --use-image
s=$tmp/work/$(<work/auto-receiver.current)
[[ $(<"$s/common.sha256") == "$COMMON_SHA256" && ! -e $s/local && $(<"$s/mpi-mode") == bundled ]]
for job in one two; do PBS_JOBID=19.pbs bash "$s/job-$job.sh" >> transcript 2>&1; done
grep -q 'bundled | PASS | mpich | bundled' fleet-results/SUMMARY.md
grep -q 'Bound Go controls' fleet-results/REPORT.md
run auto independent --build-image --no-mpi --login-only
s=$tmp/work/$(<work/auto-independent.current)
[[ $(<"$s/mpi-mode") == defer && ! -e $s/mpi-login && ! -e $s/one.id ]]
run auto independent --resume
for job in one two; do PBS_JOBID=19.pbs bash "$s/job-$job.sh" >> transcript 2>&1; done
grep -q 'Compute Python without MPI' fleet-results/SUMMARY.md
grep -q 'Compiler and programming environment' fleet-results/SUMMARY.md
grep -q 'MPI remains deferred' fleet-results/REPORT.html
grep -q 'independent | rpm | .* | PASS | PASS |' fleet-results/SUMMARY.md
[[ $(<"$s/one.state") == PASS && $(<"$s/two.state") == PASS ]]
if COMMON_SHA256=$(digest dist/fixture) run auto mismatch --use-image; then exit 1; fi
echo corrupted >> dist/common/portable.sif
if run auto builder --resume; then exit 1; fi
if run auto corrupt --build-image; then exit 1; fi
if run auto corrupt --use-image; then exit 1; fi
echo 'second line' >> dist/common/portable.sif.sha256
if run auto malformed --use-image; then exit 1; fi
grep -q 'Invalid application checksum file' transcript
[[ $(wc -l < calls) == 9 && $(grep -cx python-image checks) == 1 ]]
echo 'PASS common image reuse, offline test wheels, worker selection and failure gates'
echo 'PASS automatic site flow, staging decisions, both workers, evidence, rejection recovery and input drift'
