#!/usr/bin/env bash
# Fast tests for validation failures, launcher construction and reporting.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"
die() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
source scripts/release.sh
source scripts/build.sh
source scripts/mpi.sh
source scripts/python.sh
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
expect_failure() {
    if "$@" >"$WORK/failure" 2>&1; then die "Unexpected success: $*"; fi
}
for f in check scripts/*.sh jobs/* tests/*.sh site.example.sh; do bash -n "$f"; done
./check help >/dev/null
expect_failure ./check invalid
expect_failure ./check fetch --bad
# Even without gperf the release build must request only the two GitHub archives.
(
    fetch() { echo "$1"; }
    PATH=$WORK stage --seccomp > "$WORK/without-gperf"
)
printf '%s\n' "https://github.com/apptainer/apptainer/releases/download/v$VERSION/$ARCHIVE" \
    "https://github.com/seccomp/libseccomp/releases/download/v$SECCOMP_VERSION/$SECCOMP_ARCHIVE" > "$WORK/expected"
cmp "$WORK/expected" "$WORK/without-gperf"
if [[ -r $ROOT/dist/$SECCOMP_ARCHIVE ]]; then
    verify "$ROOT/dist/$SECCOMP_ARCHIVE" "$SECCOMP_SHA"
    tar -xOzf "$ROOT/dist/$SECCOMP_ARCHIVE" "libseccomp-$SECCOMP_VERSION/src/syscalls.perf.c" > "$WORK/table.c"
    verify "$WORK/table.c" "$SECCOMP_TABLE_SHA"
fi
(
    pkg-config() { return 1; }
    if (probe_seccomp) > "$WORK/diagnostic" 2>&1; then die "Missing libseccomp accepted"; fi
    grep -Fq './check fetch --seccomp' "$WORK/diagnostic"
)
printf 'abc' > "$WORK/data"
verify "$WORK/data" ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
if (verify "$WORK/data" invalid) >/dev/null 2>&1; then die "Bad digest accepted"; fi

printf '%s\n' '-----BEGIN CERTIFICATE-----' '-----BEGIN PRIVATE KEY-----' > "$WORK/invalid.pem"
if (CA_BUNDLE="$WORK/invalid.pem" select_ca) >/dev/null 2>&1; then die "Private key bundle accepted"; fi
if (CA_BUNDLE="$WORK/data" select_ca) >/dev/null 2>&1; then die "Non-PEM bundle accepted"; fi
go() { cat "$WORK/meta"; }
printf 'build GOFIPS140=v1.0.0-c2097c7c\nbuild DefaultGODEBUG=fips140=on\n' > "$WORK/meta"
check_metadata fixture
for meta in 'build GOFIPS140=v1.0.0' 'build DefaultGODEBUG=fips140=on'; do
    printf '%s\n' "$meta" > "$WORK/meta"
    if (check_metadata fixture) >/dev/null 2>&1; then die "Incomplete metadata accepted"; fi
done

# Mock scheduler front ends only. The actual two-rank check runs in integration.sh.
unset SLURM_JOB_ID PBS_JOBID MPI_LAUNCHER SRUN_MPI
touch "$WORK/mpi.sha256"
mock_result() {
    echo "MPI_RESULT=PASS expected_nodes=$1 actual_nodes=$1 hosts=mock sum=3"
    echo 'Writable bind round trip passed'
    echo 'Writable bind round trip passed'
}
srun() {
    case "$*" in
        "--kill-on-bad-exit=1 -N 2 -n 2 --ntasks-per-node=1 --mpi=pmix $ROOT/check rank 2") mock_result 2 ;;
        "--kill-on-bad-exit=1 -N 1 -n 2 --ntasks-per-node=2 $ROOT/check rank 1 system") mock_result 1 ;;
        *) return 2 ;;
    esac
}
mpiexec() {
    case "$*" in
        "-n 2 $ROOT/check rank 1") mock_result 1 ;;
        "-n 2 $ROOT/check rank 2 system") mock_result 2 ;;
        *) return 2 ;;
    esac
}
SLURM_JOB_ID=12 SRUN_MPI=pmix mpi_run 2 >/dev/null
PBS_JOBID=34 mpi_run 1 >/dev/null
SLURM_JOB_ID=12 runtime_role=system mpi_run 1 >/dev/null
PBS_JOBID=34 runtime_role=system mpi_run 2 >/dev/null
if (MPI_LAUNCHER=true mpi_run 1) >/dev/null 2>&1; then die "Empty launch accepted"; fi
mkdir "$WORK/logs"
printf 'stage=smoke\nPASS smoke\n' > "$WORK/logs/1"
printf 'stage=mpi-2\nPASS rank-2\nmore output\n' > "$WORK/logs/2"
printf 'stage=build\nFAIL build (exit 1)\n' > "$WORK/logs/3"
bash scripts/report.sh "$WORK" > "$WORK/report"
grep -q '^PASS stage=smoke' "$WORK/report"
grep -q '^INCOMPLETE stage=mpi-2' "$WORK/report"
grep -q '^FAIL stage=build' "$WORK/report"
echo "PASS validation and launcher tests"
