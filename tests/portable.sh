#!/usr/bin/env bash
# Exercise the real rank script with a local MPI stand-in, without a cluster or network.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
ROOT=$(mktemp -d)
trap 'rm -rf -- "$ROOT"' EXIT
mkdir "$ROOT"/{scripts,discovery,bin,dist,src,work} "$ROOT/bin/apptainer" "$ROOT/bin/apptainer/bin"
cp scripts/{release,mpi,python,runtime}.sh "$ROOT/scripts/"
cp discovery/portable{.sh,_mpi.py} discovery/mirror.py "$ROOT/discovery/"
cp src/python_check.py "$ROOT/src/"
cd "$ROOT"
unset SLURM_JOB_ID PBS_JOBID MPI_BINDS MPI_LIBDIRS MPI_LAUNCHER SRUN_MPI
unset EXPECTED_APP_SHA256 EXPECTED_STARTER_SHA256 PORTABLE_WHEEL_URL
unset FLEET_HELPER_DIR FLEET_TEST_SCOPE FLEET_LOCAL_MPI_SHA FLEET_IMAGE_KIND FIX
export ROOT WORK=$ROOT/work APP=$ROOT/bin/app REQUIRE_HOST_FIPS=1 OVERLAY_MODE=auto
export BUILD_TMPDIR=$WORK PROOF_OPENSSL=0
export PATH=$ROOT/bin:$PATH SIF=$ROOT/application.sif CA_BUNDLE=$ROOT/ca.pem
echo fixture > "$SIF"
echo '-----BEGIN CERTIFICATE-----' > "$CA_BUNDLE"
cat > scripts/build.sh <<'SH'
host_policy() { [[ ${FIX:-} != policy ]]; }
prepare_build_tmp() { [[ $BUILD_TMPDIR == "$WORK" ]] && export TMPDIR=$BUILD_TMPDIR; }
SH
# Use the real container_test and manifest checks with two emulated workers.
cat >> scripts/runtime.sh <<'SH'
runtime_checks() { :; }
readlink() {
    if [[ $1 == /proc/self/ns/* ]]; then echo fixture; else command readlink "$@"; fi
}
hostname() {
    if [[ ${FLEET_TEST_SCOPE:-} =~ ^(smoke|control)$ ]]; then echo "worker-$((RANK % HOSTS))"
    else command hostname "$@"; fi
}
SH
# shellcheck disable=SC1091
source scripts/release.sh
SIF_SHA256=$(digest "$SIF")
export SIF_SHA256
echo pip > "dist/$PIP_WHEEL"
echo idna > "dist/$IDNA_WHEEL"
printf 'PIP_SHA=%s\nIDNA_SHA=%s\n' "$(digest "dist/$PIP_WHEEL")" "$(digest "dist/$IDNA_WHEEL")" >> scripts/release.sh
cat > mpi4py.py <<'PY'
import os
__version__ = 'test'
fix = os.environ.get('FIX')
class World:
    def Get_rank(self): return int(os.environ['RANK'])
    def Get_size(self): return 1 if fix == 'singleton' else 2
    def allreduce(self, value, op): return 0 if fix == 'sum' else 3
    def allgather(self, local):
        return [local, ('peer', True) if os.environ['HOSTS'] == '2' else local]
class MPI:
    COMM_WORLD, SUM = World(), None
    def get_vendor(): return 'Mock MPI', (1, 0)
    def Get_library_version(): return 'mock\x00'
PY
cat > bin/app <<'SH'
#!/usr/bin/env bash
set -eu
[[ $TMPDIR == "$WORK" ]]
case "$*" in
    "buildcfg APPTAINER_SUID_INSTALL") echo 0 ;;
    "buildcfg LIBEXECDIR") echo "$ROOT/bin" ;;
    "sif list $ROOT/application.sif") [[ $FLEET_IMAGE_KIND == external ]] ;;
    *"$ROOT/application.sif /bin/sh -ec "*)
        args=$*
        [[ $args == *"--userns"* ]]
        while [[ $1 != check ]]; do shift; done
        [[ $2 == "$UID" && $5 == bind.* && $args == *"--bind $WORK/$5:/proof:rw"* ]]
        if [[ $FLEET_IMAGE_KIND == plain ]]; then [[ $8 == built ]]; else [[ $8 == external ]]; fi
        if [[ $FLEET_TEST_SCOPE == smoke ]]; then
            [[ $6 == smoke && $args == *"--cleanenv"* && $args != *"$WORK/mpi:/mpi:ro"* ]]
        else
            [[ $6 == mpi && $args == *"--bind $WORK/mpi:/mpi:ro"* && $args == *'exec /mpi/proof '* ]]
            [[ $args == *"$MPI_BINDS"* && $APPTAINERENV_LD_LIBRARY_PATH == "$MPI_LIBDIRS" ]]
            bash "$WORK/mpi/proof" "$7" "$9"
        fi
        if [[ ${FIX:-} != bad-bind || $RANK != 1 ]]; then cp "$WORK/$5/input" "$WORK/$5/output"; fi ;;
    *" /proof/mirror.py")
        [[ $* == *"--cleanenv"* && $* == *"$CA_BUNDLE:/proof/ca.pem:ro"* && $* == *"$SIF python3 -I -S "* ]]
        [[ $* != *"internal.invalid"* && -z ${PORTABLE_WHEEL_URL+x} ]]
        [[ $(cat) == "https://internal.invalid/wheels/"*.whl ]]
        if [[ ${FIX:-} == tls ]]; then echo "Verified HTTPS download from files.pythonhosted.org"
        else echo "Verified HTTPS download from site mirror"; fi
        echo "Using staged wheel offline. HTTPS untested."
        echo "idna=test import=/proof/packages/idna/__init__.py uid=$UID" ;;
    *"python_check.py "*)
        [[ $* == *"--cleanenv"* && $* == *"$CA_BUNDLE:/proof/ca.pem:ro"* && $* == *"$SIF python3 -I -S "* ]]
        if [[ $* == *"python-online" && ${FIX:-} != tls ]]; then echo "Verified HTTPS download from files.pythonhosted.org"; fi
        echo "idna=test import=/proof/packages/idna/__init__.py uid=$UID" ;;
    *)
        [[ $* == *"--userns"* && $* == *"portable_mpi.py:ro $SIF python3 -I -B "* ]]
        if [[ -n ${MPI_BINDS:-} ]]; then [[ $* == *"$MPI_BINDS"* && $APPTAINERENV_LD_LIBRARY_PATH == "$MPI_LIBDIRS" ]]; fi
        if [[ ${FIX:-} == missing ]]; then exit 127; fi
        while [[ $1 != /proof/portable_mpi.py ]]; do shift; done
        shift
        exec python3 -I -S -B -c 'import runpy,sys,os; sys.path.insert(0, os.environ["ROOT"]); runpy.run_path("discovery/portable_mpi.py")' "$@" ;;
esac
SH
cp bin/app bin/apptainer/bin/starter
cat > bin/launch <<'SH'
#!/usr/bin/env bash
set -eu
if [[ $0 == */srun ]]; then
    [[ $* == *"--mpi=fixture"* ]]
    while [[ $1 != bash ]]; do shift; done
fi
RANK=0 "$@"
if [[ ${FIX:-} == only-one ]]; then exit 0; fi
if [[ ${FIX:-} == changed ]]; then export SIF_SHA256=0000000000000000000000000000000000000000000000000000000000000000; fi
if [[ ${FIX:-} == profile ]]; then export MPI_LIBDIRS=/mismatch; fi
if [[ ${FIX:-} == duplicate ]]; then RANK=0 "$@"; else RANK=1 "$@"; fi
SH
cp bin/launch bin/srun
chmod +x bin/{launch,srun,app,apptainer/bin/starter}
pass() {
    bash discovery/portable.sh "$1" > "$WORK/log"
    [[ $(tail -1 "$WORK/log") == "PORTABLE_RESULT=PASS stage=$1 sif_sha256=$SIF_SHA256 nodes=$2 ranks=$3 sum=$4" ]]
}
reject() {
    if bash discovery/portable.sh "$1" > "$WORK/log" 2>&1 || grep -q '^PORTABLE_RESULT=PASS' "$WORK/log"; then
        echo "Unexpected pass for $1 ${FIX:-}" >&2; exit 1
    fi
}
pass python 1 0 0
pass https 1 0 0
FIX=tls reject https
export PORTABLE_WHEEL_URL=https://internal.invalid/wheels/$IDNA_WHEEL
pass python 1 0 0
mv "dist/$IDNA_WHEEL" "$ROOT/held"
pass https 1 0 0
grep -Fxq 'Verified HTTPS download from site mirror' "$WORK/log"
if grep -Eq 'HTTPS untested|internal\.invalid' "$WORK/log"; then exit 1; fi
FIX=tls reject https
mv "$ROOT/held" "dist/$IDNA_WHEEL"
unset PORTABLE_WHEEL_URL
FIX=policy reject python
EXPECTED_APP_SHA256=$SIF_SHA256 reject python
EXPECTED_STARTER_SHA256=$SIF_SHA256 reject python
export MPI_LAUNCHER=$ROOT/bin/launch HOSTS=1
reject one
export PBS_JOBID=fixture MPI_BINDS=/host/mpi:/mpi:ro MPI_LIBDIRS=/mpi/lib
pass one 1 2 3
grep -q 'vendor=Mock MPI' "$WORK/log"
python3 -I -S -c 'import sys; assert b"\0" not in open(sys.argv[1], "rb").read()' "$WORK/log"
reject two
export HOSTS=2
pass two 2 2 3
reject one
for bad in singleton sum missing changed profile duplicate; do FIX=$bad reject two; done
MPI_BINDS=/host/mpi:/mpi:rw reject two
unset PBS_JOBID MPI_LAUNCHER
SLURM_JOB_ID=fixture SRUN_MPI=fixture pass two 2 2 3
echo 'PASS portable Python and MPI dispatch, policy, rank, placement and digest checks'

export SLURM_JOB_ID=fixture SRUN_MPI=fixture FLEET_TEST_SCOPE=smoke FLEET_IMAGE_KIND=plain
HOSTS=1 pass one 1 0 0
[[ $(grep -c '^Writable bind round trip passed on worker-0$' "$WORK/log") == 2 ]]
pass two 2 0 0
grep -Fxq 'Writable bind round trip passed on worker-1' "$WORK/log"
HOSTS=1 reject two
reject one
HOSTS=1 FIX=only-one reject one
grep -Fq 'Incorrect compute placement or missing bind response' "$WORK/log"
FIX=bad-bind reject two
FIX=duplicate reject two
FLEET_IMAGE_KIND=external pass two 2 0 0
echo 'PASS two smoke responses and exact one- or two-host placement'

mkdir "$WORK/mpi"
cat > "$WORK/mpi/proof" <<'SH'
set -eu
[[ $2 == "worker-$((RANK % HOSTS))" ]]
if [[ $RANK == 0 && ${FIX:-} != no-collective || ${FIX:-} == two-collectives ]]; then
    sum=3 actual=$HOSTS
    if [[ ${FIX:-} == bad-total ]]; then sum=4; fi
    if [[ ${FIX:-} == wrong-count ]]; then actual=1; fi
    echo "MPI_RESULT=PASS expected_nodes=$1 actual_nodes=$actual hosts=worker-0,worker-$((HOSTS-1)) sum=$sum"
fi
SH
FLEET_LOCAL_MPI_SHA=$(digest "$WORK/mpi/proof")
export FLEET_LOCAL_MPI_SHA FLEET_TEST_SCOPE=control
printf '%s  %s\n' "$FLEET_LOCAL_MPI_SHA" "$WORK/mpi/proof" > "$WORK/mpi.sha256"
HOSTS=1 pass one 1 2 3
pass two 2 2 3
FLEET_IMAGE_KIND=external pass two 2 2 3
HOSTS=1 FIX=only-one reject one
grep -Fq 'Incorrect compute placement or missing bind response' "$WORK/log"
HOSTS=1 reject two
for bad in no-collective two-collectives bad-total wrong-count; do
    FIX=$bad reject two
    grep -Fq 'Missing host-built MPI collective' "$WORK/log"
done
FLEET_LOCAL_MPI_SHA=$SIF_SHA256 reject two
grep -Fq "SHA-256 mismatch for $WORK/mpi/proof" "$WORK/log"
echo 'PASS host-bound MPI probe identity, collective and placement guards'
