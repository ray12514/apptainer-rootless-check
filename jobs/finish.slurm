#!/usr/bin/env bash
# ./finish submit supplies resources and the private output path.
set -eo pipefail
cd "${SLURM_SUBMIT_DIR:?Submit from the shared kit directory}"
exec ./finish worker "$@"
