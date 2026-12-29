#!/usr/bin/env bash
# Read the receipts for one Slurm trial. ./check status is workspace history.
set -euo pipefail
umask 077
trial=$1
jobs=$trial/jobs.tsv
ids=''
if [[ -s $jobs ]]; then
    ids=$(awk -F '\t' '$2~/^[0-9]+$/ {print $2}' "$jobs" | paste -sd, -)
fi
if [[ -n $ids ]]; then
    if ! squeue --noheader --jobs="$ids" --format='%i %T %P %a %R' > "$trial/queue.txt" 2>/dev/null; then
        echo "Queue information unavailable or jobs have left the queue." > "$trial/queue.txt"
    fi
    if ! sacct -X -n -P -j "$ids" -o JobIDRaw,State,ExitCode,Partition,Account,AllocNodes,Elapsed,NodeList \
            > "$trial/accounting.txt" 2>/dev/null || [[ ! -s $trial/accounting.txt ]]; then
        echo "Accounting unavailable. Verify final scheduler states on site." > "$trial/accounting.txt"
    fi
fi
./check status > "$trial/status.txt" 2>&1 || echo "Workspace status unavailable. See $trial/status.txt."
./check report > "$trial/history.txt" 2>&1 || echo "No complete workspace history."

results() {
    local phase job dir key state
    echo "# Current site trial"
    echo
    echo "Generated $(date -u +%FT%TZ). Only receipts for this trial appear below."
    echo "The workspace history and brief may include earlier jobs. Review each recorded host, job and digest."
    echo
    if [[ -s $trial/checksums.sha256 ]]; then
        head -n 1 "$trial/checksums.sha256" | sed 's/^/Primary SIF  /'
        if ! sha256sum --status -c "$trial/checksums.sha256"; then echo "REVIEW. Saved inputs changed or became unavailable."; fi
    else echo "Login qualification incomplete. No input set pinned."; fi
    if [[ -n $ids ]]; then
        echo
        echo "## Slurm"
        echo
        echo "    Job ID, state, exit, partition, account, nodes, elapsed, host list"
        sed 's/^/    /' "$trial/accounting.txt"
        sed 's/^/    /' "$trial/queue.txt"
    fi
    for phase in login stage one two extras https rpm; do
        dir=$trial/$phase
        job=''
        echo
        echo "## $phase"
        echo
        case $phase in
            one|two|extras)
                if [[ -s $jobs ]]; then job=$(awk -F '\t' -v p="$phase" '$1==p {print $2}' "$jobs"); fi
                if [[ ! $job =~ ^[0-9]+$ ]]; then echo "NOT SUBMITTED"; continue; fi
                scheduler=$(awk -F'|' -v id="$job" '$1==id {print $2; exit}' "$trial/accounting.txt")
                if [[ $scheduler =~ ^[A-Z_]+$ ]]; then echo "Slurm $scheduler"; fi
                if [[ ! -f $dir/host.txt ]]; then
                    echo "Job $job has no receipt yet. Check for a pending, cancelled or failed job."
                    continue
                fi
                if ! grep -Fq "slurm_job=$job " "$dir/host.txt"; then
                    echo "JOB MISMATCH for $job. Disregard these receipts."
                    continue
                fi
                if [[ ! -f $dir/completed ]]; then echo "INCOMPLETE job $job. Inspect the Slurm log."
                elif [[ $(cat "$dir/completed") != 0 ]]; then echo "Job $job recorded failures. See individual results."; fi ;;
        esac
        if [[ ! -f $dir/result.tsv ]]; then echo "UNTESTED"; continue; fi
        sed 's/^/    /' "$dir/host.txt"
        echo
        while IFS=$'\t' read -r key state; do
            [[ $key =~ ^[a-z0-9-]+$ ]] || continue
            printf '    %-20s %s\n' "$key" "$state"
            if [[ -f $dir/$key.log ]]; then
                grep -E '^(\| [[:alnum:]_-]+ \| |System .* and user build |assessment=(source-build|direct-runtime|sif-assembly|rpm-build) |action=|go_fips_enabled=|fips_backend=|inside_image_fips_probe=|[[:space:]]*MPI_(RESULT|TIMING)=|RESEARCH_RESULT=|Advertised commands|Helper names|expected_version=|host_fips=|ERROR |FATAL:)' \
                    "$dir/$key.log" | sort -u | sed 's/^/        /' || :
            fi
        done < "$dir/result.tsv"
    done
    echo
    echo "ASSESSED rows are inventories. Review findings even when a probe returns zero."
    echo "Metadata, provider probes and successful launches do not certify FIPS compliance."
    echo "Confirm actual fabric traffic separately. A missing result is never a pass."
}
results > "$trial/results.md"
cat "$trial/results.md"
python3 -I -S src/snapshot.py "$WORK" "$trial"
echo "Keep this evidence private. Read trial/results.md in the snapshot first."
echo
echo "Short results (paired rows show system/user)"
awk '
    /^## / { section=$2; if (section != "Slurm") printf "\n%s  ",section; next }
    /^NOT SUBMITTED$/ { printf "NOT_SUBMITTED " }
    /^Job [0-9]+ has no receipt/ { printf "NO_RECEIPT " }
    /^Slurm [A-Z_]+$/ { printf "job=%s ",$2 }
    /^(UNTESTED|INCOMPLETE|JOB MISMATCH)/ { printf "%s ",$1 }
    /^    [a-z0-9-]+ +[A-Z-]+$/ { printf "%s=%s ",$1,$2 }
    /^        \| (userns-rw-bind|mpi-[12]|tar-data|build-sif|rebuild-sif|python-install|python-build) \| (PASS|FAIL|BLOCKED|UNTESTED) \| (PASS|FAIL|BLOCKED) \|/ {
        printf "%s=%s/%s ",$2,$4,$6
    }
    END {print ""}
' "$trial/results.md"
