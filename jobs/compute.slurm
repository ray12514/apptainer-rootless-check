#!/usr/bin/env bash
#SBATCH --job-name=ap-local
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --time=00:30:00
#SBATCH --output=ap-local-%j.log
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit from kit root}"
exec bash scripts/compute.sh "${AP_CHECK_TASK:-local}"
