#!/usr/bin/env bash
#SBATCH --job-name=ap-build
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --ntasks-per-node=1
#SBATCH --cpus-per-task=2
#SBATCH --time=00:45:00
#SBATCH --output=ap-build-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit this script from the kit directory}"
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then
    ./check verify
    ./check build
    ./check test
    exit
fi

./check preflight
./check build
if [[ -z ${SIF:-} ]]; then ./check image; fi
./check smoke
if [[ ${RUN_PYTHON:-0} == 1 ]]; then
    if [[ -z ${SIF:-} ]]; then ./check python-image; fi
    ./check python
fi
