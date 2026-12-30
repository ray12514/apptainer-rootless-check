# shellcheck shell=bash
# Command lookup only. Planning must not call a scheduler, even for a test.
fleet_scheduler_detect() {
    local slurm=0 pbs=0
    type -P sbatch >/dev/null && slurm=1
    type -P qsub >/dev/null && pbs=1
    case ${FLEET_SCHEDULER:-auto} in
        auto)
            if ((slurm && pbs)); then FLEET_SCHEDULER=ambiguous
            elif ((slurm)); then FLEET_SCHEDULER=slurm
            elif ((pbs)); then FLEET_SCHEDULER=pbs
            else FLEET_SCHEDULER=none; fi ;;
        slurm|pbs|none) ;;
        *) echo "Use FLEET_SCHEDULER=auto, slurm, pbs or none." >&2; return 1 ;;
    esac
}

# Keep private resource requests separate from the worker, rank layout and
# dependency. In particular a positional argument could submit another script.
fleet_scheduler_options() {
    local key
    while (($#)); do
        key=${1%%=*}
        case "$FLEET_SCHEDULER:$key" in
            slurm:--exclusive|slurm:--no-requeue|slurm:--contiguous) ;;
            slurm:--constraint|slurm:--qos|slurm:--reservation|slurm:--gres|slurm:--mem*|slurm:--licenses|\
            slurm:--hint|slurm:--network|slurm:--comment|slurm:--wckey|slurm:--gpus*|slurm:-C|slurm:-q)
                if [[ $1 != *=* ]]; then
                    [[ -n ${2:-} && $2 != -* ]] || return 1
                    shift
                fi ;;
            pbs:-l|pbs:-W|pbs:-P)
                [[ $1 == "$key" && -n ${2:-} && $2 != -* &&
                   ! $2 =~ (^|,)(nodes|select|place|ncpus|mpiprocs|walltime|depend)= ]] || return 1
                shift ;;
            *) return 1 ;;
        esac
        shift
    done
}

fleet_scheduler_submit() {
    local session=$1 site=$2 parent=$3 stage=$4 dependency=${5:-} nodes=1 mode output reply pattern
    local account=${FLEET_ACCOUNT:-} queue=${FLEET_QUEUE:-} wall=${FLEET_WALLTIME:-00:10:00}
    local -a cmd
    FLEET_JOB_ID=''
    [[ $stage =~ ^(one|two)$ && $parent =~ ^[a-f0-9]{64}$ && $site =~ ^[A-Za-z0-9][A-Za-z0-9_-]{0,31}$ &&
       $ROOT == /* && -x $ROOT/fleet && $WORK == /* && $session == "$WORK/"* && -O $session &&
       $(cd "$session" && pwd -P) == "$session" && -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]] ||
        { echo "Expected a private fleet session on the submission host." >&2; return 1; }
    mode=$(stat -c %a "$session" 2>/dev/null || stat -f %Lp "$session") || return 1
    [[ $mode =~ ^[02]?700$ && $wall =~ ^[0-9]+:[0-5][0-9]:[0-5][0-9]$ && $wall =~ [1-9] &&
       $account =~ ^([A-Za-z0-9][A-Za-z0-9_+.-]*)?$ && $queue =~ ^([A-Za-z0-9][A-Za-z0-9_+.-]*)?$ ]] ||
        { echo "Check session permissions, account, queue and walltime (HH:MM:SS)." >&2; return 1; }
    if [[ $stage == two ]]; then nodes=2; fi
    output=$session/job-$stage.log
    case ${FLEET_SCHEDULER:-none} in
        slurm)
            type -P sbatch >/dev/null || { echo "Load sbatch first." >&2; return 1; }
            cmd=(sbatch --parsable "--job-name=ap-$stage" "--nodes=$nodes" --ntasks=2
                 "--ntasks-per-node=$((2 / nodes))" --cpus-per-task=1 "--time=$wall" "--chdir=$ROOT"
                 "--output=$output" "--error=$output" --export=NONE)
            if [[ -n $account ]]; then cmd+=("--account=$account"); fi
            if [[ -n $queue ]]; then cmd+=("--partition=$queue"); fi
            if [[ -n $dependency ]]; then
                [[ $dependency =~ ^[1-9][0-9]*$ ]] || { echo "Invalid Slurm dependency." >&2; return 1; }
                cmd+=("--dependency=afterany:$dependency" --kill-on-invalid-dep=yes)
            fi
            if declare -p FLEET_SLURM_ARGS &>/dev/null; then
                [[ $(declare -p FLEET_SLURM_ARGS) == "declare -a "* ]] ||
                    { echo "Use an indexed FLEET_SLURM_ARGS array." >&2; return 1; }
                fleet_scheduler_options ${FLEET_SLURM_ARGS[@]+"${FLEET_SLURM_ARGS[@]}"} ||
                    { echo "Unsupported FLEET_SLURM_ARGS. Use additional resource options only." >&2; return 1; }
                cmd+=(${FLEET_SLURM_ARGS[@]+"${FLEET_SLURM_ARGS[@]}"})
            fi
            pattern='^([1-9][0-9]*)(;[A-Za-z0-9][A-Za-z0-9_.-]*)?$' ;;
        pbs)
            type -P qsub >/dev/null || { echo "Load qsub first." >&2; return 1; }
            cmd=(qsub -N "ap-$stage" -S /bin/bash -j oe -o "$output"
                 -l "select=$nodes:ncpus=$((2 / nodes)):mpiprocs=$((2 / nodes))" -l "walltime=$wall")
            if [[ $stage == two ]]; then cmd+=(-l place=scatter); fi
            if [[ -n $account ]]; then cmd+=(-A "$account"); fi
            if [[ -n $queue ]]; then cmd+=(-q "$queue"); fi
            pattern='^([1-9][0-9]*(\.[A-Za-z0-9][A-Za-z0-9_-]*)*)$'
            if [[ -n $dependency ]]; then
                [[ $dependency =~ $pattern ]] || { echo "Invalid PBS dependency." >&2; return 1; }
                cmd+=(-W "depend=afterany:$dependency")
            fi
            if declare -p FLEET_PBS_ARGS &>/dev/null; then
                [[ $(declare -p FLEET_PBS_ARGS) == "declare -a "* ]] ||
                    { echo "Use an indexed FLEET_PBS_ARGS array." >&2; return 1; }
                fleet_scheduler_options ${FLEET_PBS_ARGS[@]+"${FLEET_PBS_ARGS[@]}"} ||
                    { echo "Unsupported FLEET_PBS_ARGS. Use additional resource options only." >&2; return 1; }
                cmd+=(${FLEET_PBS_ARGS[@]+"${FLEET_PBS_ARGS[@]}"})
            fi ;;
        *) echo "Select an available scheduler before submission." >&2; return 1 ;;
    esac

    # Creating the worker exclusively guards against accidental re-submission.
    # Release that guard only on a normal rejection without any returned ID.
    local script=$session/job-$stage.sh log=$session/submit-$stage.log err=$session/submit-$stage.err
    local rejected rc
    (
        umask 077
        set -C
        {
            printf '#!/bin/bash\nset -euo pipefail\numask 077\ncd -- %q\nexport WORK=%q\n' "$ROOT" "$WORK"
            # Let srun propagate the environment the worker loads on the node.
            if [[ $FLEET_SCHEDULER == slurm ]]; then echo 'export SLURM_EXPORT_ENV=ALL'; fi
            printf 'exec ./fleet worker %q %q %q %q\n' "$site" "$session" "$parent" "$stage"
        } > "$script" || { echo "Check the existing $stage submission and queue before retrying." >&2; exit 1; }
        unset SBATCH_ARRAY_INX
        if command "${cmd[@]}" "$script" > "$log" 2> "$err"; then exit 0; else rc=$?; fi
        if ((rc < 128)) && [[ -f $log && ! -s $log ]]; then
            rejected=$(mktemp -d "$session/rejected-$stage.XXXXXXXX") || exit 1
            mv "$log" "$err" "$rejected/" || exit 1
            mv "$script" "$rejected/" || exit 1
            echo "Submission rejected. See $rejected/submit-$stage.err" >&2
        else
            echo "Could not confirm submission. Check $err and the queue before retrying." >&2
        fi
        exit 1
    ) || return 1
    reply=$(<"$log")
    [[ $reply =~ $pattern ]] ||
        { echo "Unexpected job ID. Check $session/submit-$stage.log and the queue before retrying." >&2; return 1; }
    # shellcheck disable=SC2034
    FLEET_JOB_ID=${BASH_REMATCH[1]}
}
