#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob
files=("$1"/logs/*)
(( ${#files[@]} > 0 )) || { echo "No run logs in $1/logs" >&2; exit 1; }
printf 'Evidence in %s/logs\n' "$1"
printf 'Each line is an attempt. Missing stages are untested. Host flag 1 alone does not establish compliance.\n'
for f in "${files[@]}"; do
    awk '
        NR==1 { first=$0 }
        /^host_fips=/ && !flag { flag=$0 }
        /^selected_sif_sha256=/ && !image { image=$0 }
        /^SIF SHA-256 / && !image { image="selected_sif_sha256=" $3 }
        /^MPI_RESULT=/ { mpi=$0 }
        /^Comparison summary / { summary=$0 }
        END {
            split(first, f, " ")
            result=(($1=="PASS" || $1=="FAIL") && ("stage=" $2) == f[1]) ? $1 : "INCOMPLETE"
            print result, first, flag
            if (image) print "  " image
            if (mpi) print "  " mpi
            if (summary) print "  " summary
        }
    ' "$f"
done
