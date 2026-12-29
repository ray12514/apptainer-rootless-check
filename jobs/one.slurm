#!/usr/bin/env bash
#SBATCH --job-name=ap-one
#SBATCH --nodes=1
#SBATCH --ntasks=2
#SBATCH --ntasks-per-node=2
#SBATCH --cpus-per-task=1
#SBATCH --time=00:10:00
#SBATCH --output=ap-one-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${AP_CHECK_TASK:-} == research-one ]]; then exec ./check research 1; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 1
    exit
fi

./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then ./check python; fi
./check mpi 1
