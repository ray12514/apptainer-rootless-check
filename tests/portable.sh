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
export ROOT WORK=$ROOT/work APP=$ROOT/bin/app REQUIRE_HOST_FIPS=1 OVERLAY_MODE=auto
export PATH=$ROOT/bin:$PATH SIF=$ROOT/application.sif CA_BUNDLE=$ROOT/ca.pem
echo fixture > "$SIF"
echo '-----BEGIN CERTIFICATE-----' > "$CA_BUNDLE"
cat > scripts/build.sh <<'SH'
host_policy() { [[ ${FIX:-} != policy ]]; }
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
case "$*" in
    "buildcfg APPTAINER_SUID_INSTALL") echo 0 ;;
    "buildcfg LIBEXECDIR") echo "$ROOT/bin" ;;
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
