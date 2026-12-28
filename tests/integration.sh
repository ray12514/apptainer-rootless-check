#!/usr/bin/env bash
# For a dedicated single-host Linux lab with MPICH. Use a fresh WORK.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${WORK:?Set WORK to a fresh private Linux build directory}"
export REQUIRE_HOST_FIPS=0 USE_STAGED_GO=1
export MPI_LAUNCHER="mpiexec -n 2"
./check preflight
./check build
./check image
./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then
    ./check python-image
    ./check python
fi
./check mpi-build
./check mpi 1
# Prove that launching two ranks locally cannot pass the two-host test.
if ./check mpi 2; then echo "Unexpected two-node success" >&2; exit 1; fi
grep -q 'MPI_RESULT=FAIL expected_nodes=2 actual_nodes=1' "$WORK"/logs/*-mpi-2-*
./check report
