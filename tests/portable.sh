#!/usr/bin/env bash
# Exercise the real rank script with a local MPI stand-in, without a cluster or network.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
ROOT=$(mktemp -d)
trap 'rm -rf -- "$ROOT"' EXIT
mkdir "$ROOT"/{scripts,discovery,bin,dist,src,work} "$ROOT/bin/apptainer" "$ROOT/bin/apptainer/bin"
cp scripts/{release,mpi,python,runtime}.sh "$ROOT/scripts/"
cp discovery/portable{.sh,_mpi.py} discovery/{mirror,stack,fips_probe}.py "$ROOT/discovery/"
cp src/python_check.py "$ROOT/src/"
cd "$ROOT"
unset SLURM_JOB_ID PBS_JOBID MPI_BINDS MPI_LIBDIRS MPI_LAUNCHER SRUN_MPI
unset EXPECTED_APP_SHA256 EXPECTED_STARTER_SHA256 PORTABLE_WHEEL_URL
unset FLEET_PROBE FLEET_PROBE_SHA FLEET_MPI_MODE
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
    if [[ ${FLEET_TEST_SCOPE:-} =~ ^(smoke|control|nonmpi)$ ]]; then echo "worker-$((RANK % HOSTS))"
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
if [[ ${FLEET_MPI_MODE:-} == defer ]]; then
    [[ -z ${MPI_BINDS:-}${MPI_LIBDIRS:-}${APPTAINERENV_LD_LIBRARY_PATH:-} ]] || exit 1
    [[ $* != *portable_mpi.py* && $* != *"$WORK/mpi:/mpi:ro"* && $* != *" /proof/python_check.py python-online" ]] || exit 1
fi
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
    *" /proof/check")
        [[ $* == *"--cleanenv"* && $* == *"/go:/proof:ro"* ]]
        if [[ ${FIX:-} == go-error ]]; then exit 33; fi
        if [[ ${FIX:-} == go-disabled ]]; then echo 'go_fips_enabled=false module=v1.0.0'; exit 1; fi
        echo 'go_fips_enabled=true module=v1.0.0 sha256=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' ;;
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
        if [[ ${FIX:-} == no-python && ${RANK:-} == 1 ]]; then exit 3; fi
        echo 'PYTHON_FIPS openssl=3.5.10 enabled=unknown sha256=PASS tls=PASS ca=PASS hashlib_fips=0'
        if [[ $* == *"python-online" && ${FIX:-} != tls ]]; then echo "Verified HTTPS download from files.pythonhosted.org"; fi
        echo "idna=test import=/proof/packages/idna/__init__.py uid=$UID" ;;
    *)
        [[ $* == *"--userns"* && $* == *"/rank:/proof:ro $SIF python3 -I -B "* ]]
        if [[ ${FLEET_MPI_MODE:-} == bundled ]]; then
            [[ $APPTAINERENV_MPI4PY_LIBMPI == /opt/mpich/lib/libmpi.so.12 && $APPTAINERENV_LD_LIBRARY_PATH == /opt/mpich/lib ]]
        elif [[ -n ${MPI_BINDS:-} ]]; then [[ $* == *"$MPI_BINDS"* && $APPTAINERENV_LD_LIBRARY_PATH == "$MPI_LIBDIRS" ]]; fi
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
if [[ ${FLEET_MPI_MODE:-} == defer ]]; then
    if [[ $0 == */srun ]]; then
        [[ $1 == --mpi=none && $2 == --kill-on-bad-exit=1 && $3 == -N && $5 == -n && $6 == 2 ]]
        [[ $7 == "--ntasks-per-node=$((2/$4))" ]]
        shift 7
    else
        [[ $0 == */pbsdsh && $1 == -c && $2 == 2 && $3 == -- ]]
        shift 3
    fi
    for task in 0 1; do
        if [[ $task == 1 && ${FIX:-} == only-one ]]; then exit 0; fi
        if [[ ${FIX:-} == duplicate ]]; then task=0; fi
        if [[ $0 == */srun ]]; then
            RANK=$task SLURM_PROCID=$task "$@"
        else
            # Simulate PBS giving tasks only their initial job environment and
            # returning success even when one task reports an error.
            env -i PATH="$PATH" PBS_JOBID="$PBS_JOBID" PBS_TASKNUM="000000A$task" RANK=$task \
                HOSTS="$HOSTS" FIX="${FIX:-}" "$@" >/dev/null 2>&1 || :
        fi
    done
    exit
fi
if [[ $0 == */srun ]]; then
    if [[ $* == --mpi=list ]]; then echo "  pmi2"; exit; fi
    if [[ ${FLEET_MPI_MODE:-} == bundled ]]; then [[ $* == *"--mpi=pmi2"* ]]
    else [[ $* == *"--mpi=fixture"* ]]; fi
    while [[ $1 != bash ]]; do shift; done
fi
RANK=0 "$@"
if [[ ${FIX:-} == only-one ]]; then exit 0; fi
if [[ ${FIX:-} == changed ]]; then export SIF_SHA256=0000000000000000000000000000000000000000000000000000000000000000; fi
if [[ ${FIX:-} == profile ]]; then export MPI_LIBDIRS=/mismatch; fi
if [[ ${FIX:-} == duplicate ]]; then RANK=0 "$@"; else RANK=1 "$@"; fi
SH
cp bin/launch bin/srun
cp bin/launch bin/pbsdsh
chmod +x bin/{launch,srun,pbsdsh,app,apptainer/bin/starter}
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
export FLEET_PROBE=$ROOT/bin/app FLEET_PROBE_SHA
FLEET_PROBE_SHA=$(digest "$FLEET_PROBE")
pass python 1 0 0
grep -Fxq 'IMAGE_GO_CONTROL=PASS' "$WORK/log"
FIX=go-error pass python 1 0 0
grep -Fxq 'IMAGE_GO_CONTROL=BLOCKED' "$WORK/log"
FIX=go-disabled pass python 1 0 0
grep -Fxq 'IMAGE_GO_CONTROL=FAIL' "$WORK/log"
FLEET_PROBE_SHA=$SIF_SHA256 reject python
unset FLEET_PROBE FLEET_PROBE_SHA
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
SLURM_JOB_ID=fixture FLEET_MPI_MODE=bundled pass two 2 2 3
grep -Fxq 'MPI_LAUNCH=slurm-pmi2' "$WORK/log"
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

export FLEET_MPI_MODE=defer MPI_LAUNCHER=/missing-launcher SRUN_MPI=invalid
export MPI_BINDS=invalid MPI_LIBDIRS=invalid APPTAINERENV_LD_LIBRARY_PATH=/invalid
export FLEET_PROBE=$ROOT/bin/app FLEET_PROBE_SHA
FLEET_PROBE_SHA=$(digest "$FLEET_PROBE")
reject one # A control collective must never run in defer mode.
for scheduler in slurm-none pbsdsh; do
    if [[ $scheduler == pbsdsh ]]; then unset SLURM_JOB_ID; export PBS_JOBID=fixture; fi
    for scope in smoke nonmpi; do
        export FLEET_TEST_SCOPE=$scope
        HOSTS=1 pass one 1 0 0
        pass two 2 0 0
        grep -Fxq "NONMPI_LAUNCH=$scheduler" "$WORK/log"
        [[ $(grep -c '^NONMPI_TASK ' "$WORK/log") == 2 ]]
        [[ $(grep -c '^PORTABLE_RESULT=' "$WORK/log") == 1 ]]
        if grep -Eq '^(MPI_LAUNCH|MPI_LIBRARY|PORTABLE_RANK|MPI_RESULT)' "$WORK/log"; then exit 1; fi
        if [[ $scope == nonmpi ]]; then
            [[ $(grep -c '^IMAGE_GO_CONTROL=PASS$' "$WORK/log") == 2 ]]
            [[ $(grep -c '^PYTHON_FIPS ' "$WORK/log") == 2 ]]
            [[ $(grep -c '^CA bundle SHA-256 ' "$WORK/log") == 2 ]]
            [[ $(grep -c '^idna=test ' "$WORK/log") == 2 ]]
            FIX=no-python reject two
        else
            [[ $(grep -c '^Writable bind round trip passed' "$WORK/log") == 2 ]]
            FIX=bad-bind reject two
        fi
        HOSTS=1 FIX=duplicate reject one
        FIX=only-one reject two
        HOSTS=1 reject two
        reject one
    done
done
echo 'PASS deferred Slurm and PBS shell and offline Python tasks, identity and host placement'
