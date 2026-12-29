#!/usr/bin/env bash
#SBATCH --job-name=ap-two
#SBATCH --nodes=2
#SBATCH --ntasks=2
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=1
#SBATCH --time=00:10:00
#SBATCH --output=ap-two-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${AP_CHECK_TASK:-} == research-two ]]; then exec ./check research 2; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check test 2
    exit
fi

./check mpi 2
