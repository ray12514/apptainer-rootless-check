#!/usr/bin/env bash
set -eo pipefail
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
case $1 in
    assess) ./check assess compute ;;
    assess-build) ./check assess build ;;
    local)
        ./check storage
        if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then ./check test; else ./check smoke; fi ;;
    images) ./check matrix ;;
    feature) ./check feature ;;
    python) ./check python-build ;;
    *) echo "Unrecognized compute task" >&2; exit 2 ;;
esac
