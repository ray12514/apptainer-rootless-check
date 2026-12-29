# shellcheck shell=bash
# Require two distinct installations and keep the verified site binary fixed.
resolve_system() {
    local path=${SYSTEM_APPTAINER:-}
    if [[ -z $path ]]; then path=$(type -P apptainer || :); fi
    [[ $path == /* && -f $path && -x $path ]] ||
        die "Load the system Apptainer module or set SYSTEM_APPTAINER to its absolute path."
    SYSTEM_BIN=$(readlink -f "$path")
    [[ ! $SYSTEM_BIN -ef $APP && $SYSTEM_BIN != "$PREFIX/"* ]] ||
        die "The reference must be independent of the user installation."
}

record_system() {
    printf 'System executable %s\n' "$SYSTEM_BIN"
    "$SYSTEM_BIN" version
    "$SYSTEM_BIN" buildcfg
    if [[ -f $WORK/system.sha256 ]]; then
        check_system
    else
        sha256sum "$SYSTEM_BIN" > "$WORK/system.sha256"
    fi
    cat "$WORK/system.sha256"
}

check_system() {
    resolve_system
    [[ -s $WORK/system.sha256 ]] || die "Run ./check verify with the system module loaded first."
    [[ $(sha256sum "$SYSTEM_BIN") == "$(cat "$WORK/system.sha256")" ]] ||
        die "The system Apptainer path or digest changed. Restore the verified module or start a fresh WORK."
}

# Visit only the help pages for documented commands. The word 'help' is
# always the first argument, even for commands that would change state.
collect_help() {
    local label="${*:-global}" page cmd
    page=$("$APP" help "$@")
    [[ -n $page ]] || die "Empty help for $label"
    printf 'command %s\n' "$label"
    awk -v label="$label" '
        /^Options:|^Global Options:/ {options=1; next}
        /^[^ ]/ {options=0}
        options && /^  (-., )? *--[[:alnum:]]/ {
            if (match($0, /--[a-zA-Z0-9-]+/))
                print "option " label " " substr($0,RSTART,RLENGTH)
        }
    ' <<<"$page"
    while read -r cmd; do
        [[ $cmd != help ]] || continue
        (( $# < 6 )) || die "Help recursion exceeded at $label"
        collect_help "$@" "$cmd"
    done < <(awk '/^Available Commands:/ {on=1; next} /^$|^[^ ]/ {on=0}
        on && /^  [a-zA-Z0-9]/ && $1 ~ /^[a-zA-Z0-9_-]+$/ {print $1}' <<<"$page")
}

describe_install() {
    local APP=$1 base=$2 lib conf helper path
    "$APP" version > "$base.version"
    "$APP" buildcfg > "$base.buildcfg"
    sha256sum "$APP" > "$base.sha256"
    collect_help > "$base.raw"
    sort -u "$base.raw" > "$base.cli"
    if ! grep -qx 'command exec' "$base.cli" || ! grep -qx 'option exec --bind' "$base.cli"; then
        die "Cannot parse $APP help. See $base.raw"
    fi
    lib=$(sed -n 's/^LIBEXECDIR=//p' "$base.buildcfg")
    conf=$(sed -n 's/^APPTAINER_CONF_FILE=//p' "$base.buildcfg")
    if [[ -r $conf ]]; then
        grep -E '^(allow (setuid|user ns|pid ns|container [^=]+)|enable (overlay|underlay|fusemount)|user bind control|mount (home|tmp|proc|sys|dev)|always use (nv|rocm)) = ' "$conf" > "$base.policy" || :
    else echo 'Configuration unavailable' > "$base.policy"; fi
    for helper in squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs fuse2fs gocryptfs fakeroot newuidmap newgidmap proot nvidia-container-cli; do
        path=$lib/apptainer/bin/$helper
        if [[ ! -x $path ]]; then path=$(type -P "$helper" || :); fi
        printf '%s %s\n' "$helper" "${path:-absent}"
    done > "$base.helpers"
}

# Run each check in its own shell so a failing reference cannot suppress
# the user run. Waiting on the child preserves errexit within the check.
run_probe() {
    local runtime_role=$1 file=$2 APP=$APP PATH=$PATH
    if [[ $runtime_role == system ]]; then APP=$SYSTEM_BIN; else PATH=${user_path:-$PATH}; fi
    shift 2
    (
        set -e
        echo "runtime=$runtime_role executable=$APP"
        "$@"
    ) > "$file" 2>&1 &
    if wait "$!"; then probe_result=PASS
    else
        probe_result=FAIL
        printf 'Failed probe output in %s\n' "$file" >&2
        tail -8 "$file" >&2
    fi
}

pair() {
    local name=$1 a b outcome
    shift
    run_probe system "$comparison/$name.system.log" "$@"
    a=$probe_result
    run_probe user "$comparison/$name.user.log" "$@"
    b=$probe_result
    case "$a/$b" in
        PASS/PASS) outcome=MATCH ;;
        PASS/FAIL) outcome=GAP ;;
        FAIL/PASS) outcome="Reference failed" ;;
        FAIL/FAIL) outcome="Both failed" ;;
    esac
    if [[ $outcome != MATCH ]]; then failed=$((failed+1)); fi
    total=$((total+1))
    printf '| %s | %s | %s | %s |\n' "$name" "$a" "$b" "$outcome" | tee -a "$summary"
}

# Run only the namespace and writable-bind challenge on the current host.
# No implicit image build, CLI traversal, application scripts or MPI launch.
login_check() {
    local comparison summary failed=0 total=0 side
    check_system
    verify_install
    [[ -f $IMAGE ]] || die "Prepare the image with ./check image on a build host or supply SIF and SIF_SHA256."
    verify_image
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-login-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    sha256sum "$IMAGE" > "$comparison/images.sha256"
    sha256sum "$SYSTEM_BIN" "$APP" > "$comparison/binaries.sha256"
    local ref_version user_version
    ref_version=$("$SYSTEM_BIN" version)
    user_version=$("$APP" version)
    {
        printf '# Login smoke check on %s\n\n' "$(hostname)"
        printf 'System %s and user build %s. Host UID %s. UTC %s.\n\n' "$ref_version" "$user_version" "$UID" "$(date -u +%FT%TZ)"
        printf 'User build APPTAINER_SUID_INSTALL=0. Host FIPS flag %s. Host check required %s.\n\n' "$(cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown)" "$REQUIRE_HOST_FIPS"
        printf 'SIF SHA-256 %s\n\n' "$(cut -d" " -f1 "$comparison/images.sha256")"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } > "$summary"
    pair userns-rw-bind container_test smoke
    sha256sum -c "$comparison/images.sha256" "$comparison/binaries.sha256"
    for side in system user; do
        printf '\n%s runtime\n\n' "$side" >> "$summary"
        grep -E '^(inside_uid=|root_filesystem=|go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|Writable bind round trip passed)' \
            "$comparison/userns-rw-bind.$side.log" | sed 's/^/    /' >> "$summary" || :
    done
    if ((failed)); then
        if grep -Fq 'required OpenSSL backend is unavailable' "$comparison"/userns-rw-bind.*.log; then
            echo "The runtime could not load OpenSSL. See START-HERE.md under Test the OpenSSL image."
        fi
        die "Login check failed. Review both logs in $comparison."
    fi
    printf '\nBoth runs kept the host UID, entered new user and mount namespaces and returned the writable bind challenge. This check covers one host. MPI, broader feature parity and FIPS approval remain untested.\n' >> "$summary"
    cat "$summary"
}

# shellcheck disable=SC2016
exercise_feature() {
    local feature=$1 scratch token
    local -a cli opts=(--no-home --no-mount cwd --pwd / --cleanenv)
    scratch=$(mktemp -d "$WORK/feature.XXXXXXXX")
    token=${scratch##*/}
    configure_exec "$scratch"
    case $feature in
        default)
            "${cli[@]}" exec "$IMAGE" /bin/sh -ec 'test "$(id -u)" = "$1" && test "$1" != 0' check "$UID" ;;
        environment)
            PROOF_HOST_ONLY=secret "${cli[@]}" exec "${opts[@]}" --env "PROOF_VALUE=$token" "$IMAGE" \
                /bin/sh -ec 'test -z "${PROOF_HOST_ONLY+x}"; test "$PROOF_VALUE" = "$1"' check "$token" ;;
        readonly)
            echo "$token" > "$scratch/marker"
            "${cli[@]}" exec "${opts[@]}" --bind "$scratch:/proof:ro" "$IMAGE" /bin/sh -ec '
                test "$(cat /proof/marker)" = "$1"
                if (echo change >> /proof/marker) 2>/dev/null; then exit 1; fi
            ' check "$token"
            [[ $(cat "$scratch/marker") == "$token" ]] ;;
        tmpfs)
            "${cli[@]}" exec "${opts[@]}" --writable-tmpfs --no-mount tmp "$IMAGE" /bin/sh -ec '
                echo "$1" > "/tmp/$1"
                test "$(cat "/tmp/$1")" = "$1"
            ' check "$token"
            "${cli[@]}" exec "${opts[@]}" --no-mount tmp "$IMAGE" /bin/sh -ec 'test ! -e "/tmp/$1"' check "$token" ;;
        build|repack)
            build_sif --disable-cache --notest "$scratch/rebuilt.sif" "$2"
            "$APP" sif list "$scratch/rebuilt.sif"
            "${cli[@]}" exec "${opts[@]}" "$scratch/rebuilt.sif" /bin/sh -ec 'test "$(cat /proof-image)" = apptainer-rootless-check' ;;
        site)
            if [[ -n $3 ]]; then opts+=("--$3"); fi
            "${cli[@]}" exec "${opts[@]}" --bind "$2:/proof:ro" "$IMAGE" /bin/sh -e /proof/workload.sh ;;
        *) die "Unknown probe $feature" ;;
    esac
}

list_image() { "$APP" sif list "$IMAGE"; }
inspect_image() { "$APP" inspect "$IMAGE"; }

compare_builds() {
    # Keep host files outside the report directory. The comparison name is
    # unique and mkdir refuses to reuse an existing tree.
    local sandbox=$WORK/build-input.${comparison##*/}
    # An if around populate_rootfs would disable errexit inside it. Wait for
    # a separate shell so neither builder can receive a partial directory.
    (
        set -e
        mkdir "$sandbox"
        populate_rootfs "$sandbox"
    ) > "$comparison/build-input.log" 2>&1 &
    if wait "$!"; then
        pair build-sif exercise_feature build "$sandbox"
    else
        failed=$((failed+1))
        total=$((total+1))
        echo "Failed to prepare the shared build input. See $comparison/build-input.log" >&2
        tail -8 "$comparison/build-input.log" >&2 || :
        echo '| build-sif | BLOCKED | BLOCKED | FAIL preparing input. See build-input.log |' | tee -a "$summary"
    fi
    pair rebuild-sif exercise_feature repack "$IMAGE"
}

site_cases() {
    local label sha path script mode extra dir count=0 labels=" "
    [[ -r $SITE_CASES && -f $SITE_CASES ]] || die "Cannot read SITE_CASES."
    while IFS='|' read -r label sha path script mode extra || [[ -n $label ]]; do
        [[ -n $label && $label != \#* ]] || continue
        [[ $label =~ ^[a-zA-Z0-9_-]+$ && -z $extra && $path == /* && $sha =~ ^[0-9a-f]{64}$ ]] ||
            die "Invalid site case. Use label|sha256|/absolute/path.sif|/optional/script.sh"
        case $mode in
            "") ;;
            nv|rocm|contain) [[ -n $script ]] || die "Provide an assertion script for $mode." ;;
            *) die "Unknown site test mode $mode." ;;
        esac
        [[ $labels != *" $label "* ]] || die "Duplicate case label $label"
        labels+="$label "
        if [[ -n $script ]]; then
            [[ $script == /* && -f $script && -r $script ]] || die "Use an absolute readable workload script path."
        fi
        verify "$path" "$sha"
        count=$((count+1))
        if [[ ${1:-test} == verify ]]; then continue; fi
        dir=$comparison/case-$label
        mkdir "$dir"
        printf '%s  %s\n' "$sha" "$path" >> "$comparison/images.sha256"
        # Copy the trusted assertion script once so both runs see the same bytes.
        if [[ -n $script ]]; then
            cp "$script" "$dir/workload.sh"
            sha256sum "$dir/workload.sh" >> "$comparison/workloads.sha256"
        fi
        IMAGE=$path SIF=$path SIF_SHA256=$sha pair "site-$label-exec" container_test smoke
        if [[ -n $script ]]; then
            IMAGE=$path pair "site-$label-workload" exercise_feature site "$dir" "$mode"
        fi
        verify "$path" "$sha"
    done < "$SITE_CASES"
    (( count > 0 )) || die "No cases in SITE_CASES."
}

compare_runtimes() {
    local nodes=$1 comparison summary failed=0 total=0 missing added policy_status helpers native_result=UNTESTED
    local LC_ALL=C
    export LC_ALL
    check_system
    verify_install
    local user_path=$PATH
    if [[ -f $WORK/squashfuse.sha256 ]]; then user_path=$WORK/squashfuse/bin:$PATH; fi
    (runtime_checks)
    if [[ -z ${SIF:-} && ! -e $IMAGE ]]; then
        (( nodes == 0 )) || die "Compute comparison needs the existing $IMAGE. Check shared WORK and PROOF_OPENSSL."
        "$ROOT/check" image
    fi
    verify_image
    if [[ ${RUN_PYTHON:-0} == 1 && -z ${SIF:-} && ! -e $PYTHON_IMAGE ]]; then "$ROOT/check" python-image; fi
    if ((nodes)) && [[ ! -s $WORK/mpi.sha256 ]]; then "$ROOT/check" mpi-build; fi
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    echo 'Collecting command, option, configuration and helper inventories'
    describe_install "$SYSTEM_BIN" "$comparison/system"
    PATH=$user_path describe_install "$APP" "$comparison/user"
    comm -23 "$comparison/system.cli" "$comparison/user.cli" > "$comparison/system-only.txt"
    comm -13 "$comparison/system.cli" "$comparison/user.cli" > "$comparison/user-only.txt"
    missing=$(wc -l < "$comparison/system-only.txt")
    added=$(wc -l < "$comparison/user-only.txt")
    policy_status=identical
    if ! cmp -s "$comparison/system.policy" "$comparison/user.policy"; then policy_status=different; fi
    awk 'NR==FNR {found[$1]=$2; next} $2=="absent" && found[$1]!="absent" {print $1}' \
        "$comparison/system.helpers" "$comparison/user.helpers" > "$comparison/system-helpers-only.txt"
    helpers=$(paste -sd, "$comparison/system-helpers-only.txt")
    sha256sum "$IMAGE" > "$comparison/images.sha256"
    {
        printf '# Apptainer comparison on %s\n\n' "$(hostname)"
        printf 'System %s and user build %s. UID %s. Job %s.\n\n' "$(cat "$comparison/system.version")" "$(cat "$comparison/user.version")" "$UID" "${SLURM_JOB_ID:-${PBS_JOBID:-interactive}}"
        printf 'Comparison UTC %s. User overlay selection %s.\n\n' "$(date -u +%FT%TZ)" "${OVERLAY_MODE:-auto}"
        printf 'SIF SHA-256 %s. Host FIPS flag %s. Host check required %s.\n\n' "$(digest "$IMAGE")" "$(cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown)" "$REQUIRE_HOST_FIPS"
        printf 'The user build has APPTAINER_SUID_INSTALL=0. The system value is %s.\n\n' "$(sed -n 's/^APPTAINER_SUID_INSTALL=//p' "$comparison/system.buildcfg")"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } > "$summary"
    pair sif-list list_image
    pair inspect inspect_image
    pair default-exec exercise_feature default
    pair userns-rw-bind container_test smoke
    pair read-only-bind exercise_feature readonly
    pair clean-environment exercise_feature environment
    pair temporary-overlay exercise_feature tmpfs
    if [[ -z ${SIF:-} && $nodes == 0 ]]; then
        compare_builds
    fi
    if [[ -n ${SITE_CASES:-} ]]; then site_cases; fi
    if [[ ${RUN_PYTHON:-0} == 1 ]]; then
        IMAGE=$PYTHON_IMAGE IMAGE_MANIFEST=$PYTHON_MANIFEST pair python container_test python
    fi
    if ((nodes)); then
        if [[ ${AP_MPI_TIMING:-0} == 1 ]]; then
            run_probe native "$comparison/mpi-$nodes.native.log" mpi_native "$nodes"
            native_result=$probe_result
            if [[ $native_result != PASS ]]; then echo "Native MPI baseline failed. Review its log."; fi
        fi
        pair "mpi-$nodes" mpi_run "$nodes"
    fi
    sha256sum -c "$comparison/images.sha256"
    if [[ -s $comparison/workloads.sha256 ]]; then sha256sum -c "$comparison/workloads.sha256"; fi
    check_system
    sha256sum -c "$WORK/installation.sha256"
    {
        printf '\n**%d of %d paired checks passed on both runtimes.**\n\n' "$((total-failed))" "$total"
        if grep -q '^inside_uid=' "$comparison/userns-rw-bind.user.log"; then
            printf 'User build evidence from the namespace probe\n\n'
            grep -E '^(inside_uid=|root_filesystem=|go_fips_enabled=|fips_backend=|sha256_provider=|Writable bind round trip passed)' "$comparison/userns-rw-bind.user.log" | sed 's/^/    /'
            echo
        fi
        if ((nodes)); then
            local side
            for side in native system user; do
                [[ -f $comparison/mpi-$nodes.$side.log ]] || continue
                printf 'MPI %s run\n\n' "$side"
                grep -E 'MPI_(RESULT=|TIMING=|LIBRARY |MAPPED )' "$comparison/mpi-$nodes.$side.log" | sed 's/^/    /' || echo '    No collective result'
                echo
            done
        fi
        printf 'Advertised commands and long options unique to the system %s, unique to the user build %s. Selected policy settings are %s. See the adjacent inventory files.\n\n' "$missing" "$added" "$policy_status"
        printf 'Helper names discovered only on the system side (%s). Discovery does not establish usability.\n\n' "${helpers:-none}"
        printf 'Linux user namespaces let the process create a private mount view while keeping its ordinary host UID. The user owns the install prefix. The runtime needs the host to permit these operations and provide the filesystem helpers.\n\n'
        printf 'Only the rows above were exercised. Other capabilities and formal FIPS approval remain unverified.\n'
    } | tee -a "$summary"
    if ((missing)); then echo 'REVIEW system-only CLI features'; cat "$comparison/system-only.txt"; fi
    if ((nodes)) && [[ ${AP_MPI_TIMING:-0} == 1 && $native_result != PASS ]]; then
        die "The requested native MPI baseline failed. Review $comparison/mpi-$nodes.native.log."
    fi
    ((failed == 0)) || die "$failed paired checks failed. Review $summary and the related logs."
}
