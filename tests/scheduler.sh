#!/usr/bin/env bash
# Only fake scheduler executables exist on the fixture PATH.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source discovery/scheduler.sh
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
export ROOT="$tmp/kit" WORK="$tmp/work"
mkdir "$ROOT" "$WORK" "$tmp"/{bin,slurm,pbs}
for util in grep stat mkdir mktemp mv rm; do ln -s "$(type -P "$util")" "$tmp/bin/$util"; done
cat > "$ROOT/fleet" <<'WORKER'
#!/bin/bash
set -eu
[[ $PWD == "$ROOT" && $1 == worker && $2 == example && $3 == "$WORK/"* && $5 == one ]]
printf '%s\n' "$4" > "$3/ran"
WORKER
cat > "$tmp/slurm/sbatch" <<'MOCK'
#!/bin/bash
set -eu
echo "$0" >> "$WORK/calls"
printf '%s\n' "$@" > "$WORK/args"
echo diagnostic >&2
if [[ $REPLY != empty ]]; then echo "$REPLY"; fi
exit "${RC:-0}"
MOCK
cp "$tmp/slurm/sbatch" "$tmp/pbs/qsub"
chmod +x "$ROOT/fleet" "$tmp"/{slurm/sbatch,pbs/qsub}
unset SLURM_JOB_ID PBS_JOBID FLEET_ACCOUNT FLEET_QUEUE FLEET_WALLTIME FLEET_SLURM_ARGS FLEET_PBS_ARGS RC
PATH=$tmp/bin
parent=$(printf '%064d' 1)
reject() {
    if "$@" > "$WORK/error" 2>&1; then echo "Unexpected success for $*" >&2; exit 1; fi
}
detect() {
    FLEET_SCHEDULER=auto
    fleet_scheduler_detect
    [[ $FLEET_SCHEDULER == "$1" ]]
}
submit() { fleet_scheduler_submit "$session" example "$parent" "$@"; }
arg() { grep -Fxq -- "$1" "$WORK/args"; }

detect none
PATH="$tmp/slurm:$tmp/bin" detect slurm
PATH="$tmp/pbs:$tmp/bin" detect pbs
PATH=$tmp/slurm:$tmp/pbs:$tmp/bin
detect ambiguous
FLEET_SCHEDULER=none
fleet_scheduler_detect
[[ $FLEET_SCHEDULER == none && ! -e $WORK/calls ]]
FLEET_SCHEDULER=bad reject fleet_scheduler_detect

session=$(mktemp -d "$WORK/slurm.XXXXXXXX")
FLEET_SCHEDULER=slurm
fleet_scheduler_detect
export REPLY='17;cluster'
reject submit invalid
reject submit two '1,2'
FLEET_WALLTIME=00:61:00 reject submit one
SLURM_JOB_ID=55 reject submit one
FLEET_SLURM_ARGS=(--array=1-20)
reject submit one
FLEET_SLURM_ARGS=(other-script)
reject submit one
FLEET_SLURM_ARGS=()
[[ ! -e $WORK/calls ]]
submit one
[[ $FLEET_JOB_ID == 17 ]]
arg --parsable
arg --nodes=1
arg --ntasks=2
arg --ntasks-per-node=2
arg --time=00:10:00
arg "--output=$session/job-one.log"
if grep -Eq '^--(dependency|partition|account)' "$WORK/args"; then exit 1; fi
(cd /; unset WORK; /bin/bash "$session/job-one.sh")
[[ $(<"$session/ran") == "$parent" ]]
reject submit one
[[ $(grep -c . "$WORK/calls") == 1 ]]
FLEET_ACCOUNT=project
FLEET_QUEUE='batch'
FLEET_WALLTIME=00:30:00
FLEET_SLURM_ARGS=(--constraint=cpu '--comment=example test')
REPLY=18
submit two 17
arg --nodes=2
arg --ntasks-per-node=1
arg --time=00:30:00
arg --dependency=afterany:17
arg --account=project
arg --partition=batch
arg --constraint=cpu
arg '--comment=example test'

session=$(mktemp -d "$WORK/pbs.XXXXXXXX")
FLEET_SCHEDULER=pbs
fleet_scheduler_detect
FLEET_PBS_ARGS=(-l select=3)
reject submit one
FLEET_PBS_ARGS=(-l feature=cpu)
RC=1 REPLY=empty reject submit one
grep -q diagnostic "$session"/rejected-one.*/submit-one.err
REPLY=42.server.example
submit one
[[ $FLEET_JOB_ID == 42.server.example ]]
arg select=1:ncpus=2:mpiprocs=2
arg walltime=00:30:00
arg "$session/job-one.log"
arg -A
arg project
arg -q
arg batch
arg feature=cpu
if grep -Fxq -- '-V' "$WORK/args"; then exit 1; fi
reject submit two '42[].server'
REPLY=43.server.example
submit two 42.server.example
arg select=2:ncpus=1:mpiprocs=1
arg place=scatter
arg depend=afterany:42.server.example
for REPLY in 'warning 44' '44[]' $'45\n46' empty; do
    session=$(mktemp -d "$WORK/invalid.XXXXXXXX")
    reject submit one
    [[ -z $FLEET_JOB_ID ]]
    REPLY=47 reject submit one
done
session=$(mktemp -d "$WORK/uncertain.XXXXXXXX")
RC=1 REPLY=48 reject submit one
REPLY=49 reject submit one
echo 'PASS offline scheduler discovery, placements, dependencies, worker, retry and job ID checks'
