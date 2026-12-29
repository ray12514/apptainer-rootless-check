# shellcheck shell=bash
# Inventory the current host. One failed capability must not mask the others.
assess_row() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$assessment/results.tsv"
    printf 'assessment=%s result=%s note=%s\n' "$1" "$2" "$3"
}

# A conditional around a shell function suppresses errexit inside it. Run the
# probe separately so intermediate failures (including bad digests) still stop it.
assess_trial() {
    local file=$assessment/$1.log
    shift
    (set -e; "$@") > "$file" 2>&1 &
    if wait "$!"; then trial=ok
    else trial=failed; printf 'assessment_detail=%s\n' "$file"; tail -n 3 "$file" || :; fi
}

assess_exec() (
    local parent=$1
    [[ $parent == /* && -d $parent && -w $parent && -x $parent ]] || return 1
    dir=$(mktemp -d "$parent/apptainer-assess.XXXXXXXX")
    trap 'rm -f -- "$dir/exec-test"; rmdir -- "$dir"' EXIT
    cp "$(type -P true)" "$dir/exec-test"
    "$dir/exec-test"
)

assess_mapping() {
    local db=$1
    [[ -r $db ]] && awk -F: -v account="$(id -un 2>/dev/null || echo "$UID")" -v uid="$UID" '
        ($1 == account || $1 == uid) && $2 ~ /^[0-9]+$/ && $3 ~ /^[0-9]+$/ && $3 >= 65536 { ok=1 }
        END { exit !ok }' "$db"
}

assess_python() {
    select_ca
    python3 -I -S -c 'import ssl,sys
if sys.version_info < (3,10) or sys.implementation.name != "cpython":
    raise SystemExit("Load CPython 3.10+ for the Python fixture.")
ctx = ssl.create_default_context(cafile=sys.argv[1])
count = ctx.cert_store_stats()["x509_ca"]
print("python=%s ssl=%s trusted_ca_count=%d" % (sys.version.split()[0], ssl.OPENSSL_VERSION, count))
if not count: raise SystemExit("No trusted CA in bundle")' "$CA_BUNDLE"
}

assess_wheels() {
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
}

assess_rpm_deps() {
    local cmd
    for cmd in rpmbuild rpm rpm2cpio cpio; do
        command -v "$cmd" || die "Missing $cmd"
    done
    for cmd in gcc make libseccomp-devel pkgconfig; do
        rpm -q --whatprovides "$cmd" || die "Check the spec requirement for $cmd."
    done
}

assess_inputs() {
    local cmd missing=''
    for cmd in make gcc pkg-config tar gzip sha256sum awk sed grep; do
        if ! type -P "$cmd" >/dev/null; then missing+=" $cmd"; fi
    done
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        [[ -r $ROOT/dist/$GO_ARCHIVE ]] || missing+=" $GO_ARCHIVE"
    elif ! type -P go >/dev/null; then missing+=" go"; fi
    [[ -r $ROOT/dist/$ARCHIVE ]] || missing+=" $ARCHIVE"
    if [[ -n $missing ]]; then
        assess_row source-inputs REVIEW "Missing commands or local archives:$missing"
    else
        assess_row source-inputs OBSERVED "Commands and archives visible. Run the build assessment to check hashes, versions and headers."
    fi
}

assess_mpi() {
    local wrapper=${MPICC:-mpicc} launcher=${MPI_LAUNCHER:-}
    if [[ -z $launcher && -n ${SLURM_JOB_ID:-} ]]; then launcher=srun; fi
    if [[ -z $launcher && -n ${PBS_JOBID:-} ]]; then launcher=mpiexec; fi
    printf 'mpi_wrapper=%s launcher=%s\n' "$(type -P "$wrapper" || echo absent)" "${launcher%% *}"
    if [[ $compile == 1 && $gate != BLOCKED && $scratch_ok == ok ]] && type -P "$wrapper" >/dev/null; then
        assess_trial mpi-compile assess_mpi_compile "$wrapper"
        if [[ $trial == ok ]]; then
            assess_row mpi-compile "$gate" "Compiled the kit MPI program. No ranks were launched."
        else assess_row mpi-compile BLOCKED "Select the matching site compiler wrapper and headers."; fi
    else assess_row mpi-compile REVIEW "Check MPICC on the build host or provide a verified prebuilt MPI program."; fi
    if [[ -n $launcher ]] && type -P "${launcher%% *}" >/dev/null; then
        assess_row mpi-launch OBSERVED "Launcher visible. Placement and process manager compatibility require an allocation test."
    else assess_row mpi-launch REVIEW "Run inside an allocation with a matching launcher."; fi
    if type -P fi_info >/dev/null || pkg-config --exists libfabric 2>/dev/null; then
        assess_row libfabric OBSERVED "fi_info or libfabric metadata visible. Confirm provider use in a two-node workload."
    else assess_row libfabric REVIEW "Check fabric modules and binds. MPI may use another transport."; fi
}

assess_mpi_compile() {
    prepare_build_tmp
    "$1" -O2 "$ROOT/src/mpi.c" -o "$assessment/mpi-probe"
    test -x "$assessment/mpi-probe"
}

assess_host() {
    local role=${1:-auto} compile=${ASSESS_COMPILE:-} assessment trial gate=CANDIDATE
    local scratch tmp gotmp imgtmp work_ok scratch_ok go_ok img_ok build=REVIEW cmd missing=''
    case $role in
        auto) role=login; if [[ -n ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then role=compute; fi ;;
        login|compute|build) ;;
        *) die "Usage: ./check assess [login|compute|build]" ;;
    esac
    if [[ -z $compile ]]; then compile=0; if [[ $role == build ]]; then compile=1; fi; fi
    [[ $compile =~ ^[01]$ ]] || die "ASSESS_COMPILE must be 0 or 1."
    assessment=$(mktemp -d "$WORK/assessment.XXXXXXXX")
    printf 'assessment_role=%s compile=%s\nassessment_file=%s/results.tsv\n' "$role" "$compile" "$assessment"
    printf 'capability\tresult\tnote\n' > "$assessment/results.tsv"
    printf 'existing_apptainer=%s (optional reference)\n' "$(type -P apptainer || echo absent)"
    storage_info
    scratch=$(build_tmp_parent)
    tmp=${scratch:-${TMPDIR:-/tmp}}
    gotmp=${scratch:-${GOTMPDIR:-$tmp}}
    imgtmp=${scratch:-${APPTAINER_TMPDIR:-$tmp}}
    assess_trial work-exec assess_exec "$WORK"
    work_ok=$trial
    assess_trial build-exec assess_exec "$tmp"
    scratch_ok=$trial
    assess_trial go-exec assess_exec "$gotmp"
    go_ok=$trial
    assess_trial image-exec assess_exec "$imgtmp"
    img_ok=$trial
    printf 'work_exec=%s build_tmp_exec=%s go_tmp_exec=%s image_tmp_exec=%s\n' "$work_ok" "$scratch_ok" "$go_ok" "$img_ok"
    if [[ $work_ok == ok ]]; then assess_row private-work OBSERVED "Created and executed a file in private WORK."
    else assess_row private-work BLOCKED "Choose shared executable WORK where the account can create files."; fi

    assess_trial host-policy host_policy
    if [[ $trial != ok ]]; then gate=BLOCKED
    elif [[ $REQUIRE_HOST_FIPS != 1 ]]; then gate=LAB_ONLY; fi
    grep '^host_fips=' "$assessment/host-policy.log" || :
    case $gate in
        BLOCKED) assess_row host-policy BLOCKED "Review the host flag, policy and Go overrides with the site." ;;
        LAB_ONLY) assess_row host-policy LAB_ONLY "Host FIPS enforcement disabled. Exclude from site qualification." ;;
        *) assess_row host-policy OBSERVED "Host policy gate passed. Provider behavior and approval are separate." ;;
    esac

    assess_inputs
    if [[ $gate == BLOCKED || $work_ok != ok || $scratch_ok != ok || $go_ok != ok ]]; then
        build=BLOCKED
        assess_row source-build "$build" "Check host policy and executable WORK, TMPDIR and GOTMPDIR."
    elif [[ $compile == 0 ]]; then
        assess_row source-build REVIEW "Run ./check assess build where compilation is allowed."
    else
        assess_trial can-build "$ROOT/check" can-build
        if [[ $trial == ok ]]; then
            build=$gate
            assess_row source-build "$build" "Source hash, compiler, headers, libseccomp and Go probe passed. Next run ./check build."
        else
            build=BLOCKED
            assess_row source-build "$build" "Inspect can-build.log for missing input, development tools or FIPS probe failure."
        fi
    fi

    for cmd in mksquashfs ldd install; do
        if ! type -P "$cmd" >/dev/null; then missing+=" $cmd"; fi
    done
    if [[ ${PROOF_OPENSSL:-0} == 1 ]]; then
        if ! type -P rpm >/dev/null; then missing+=" rpm"; fi
        [[ -x /usr/bin/openssl ]] || missing+=" /usr/bin/openssl"
        [[ -r /lib64/libcrypto.so.3 ]] || missing+=" libcrypto.so.3"
        [[ -r /usr/lib64/ossl-modules/fips.so ]] || missing+=" fips.so"
        [[ -r /etc/pki/tls/openssl.cnf ]] || missing+=" openssl.cnf"
        if [[ ${PROOF_GCC:-0} == 1 && ! -x /usr/bin/gcc ]]; then missing+=" /usr/bin/gcc"; fi
    fi
    if [[ $gate == BLOCKED || $img_ok != ok || $work_ok != ok || -n $missing ]]; then
        assess_row sif-assembly BLOCKED "Check policy and storage. Missing tools or files:${missing:- none}."
    else assess_row sif-assembly "$gate" "Local assembly inputs only. Use ./check image after building the private CLI."; fi

    assess_trial runtime runtime_checks
    if [[ $trial == ok && $work_ok == ok && $gate != BLOCKED ]]; then
        cat "$assessment/runtime.log"
        assess_row direct-runtime "$gate" "Namespaces, FUSE access and a mount helper are available. Test actual SIF execution."
    else assess_row direct-runtime BLOCKED "Check runtime.log, host policy and private WORK execution."; fi
    if assess_mapping /etc/subuid && assess_mapping /etc/subgid &&
       type -P newuidmap >/dev/null && type -P newgidmap >/dev/null; then
        assess_row multi-id OBSERVED "Local subordinate ranges and tools visible. A recipe must test effective permission."
    else assess_row multi-id REVIEW "Check centrally managed mappings and helpers only for recipes needing multiple owners."; fi

    assess_trial rpm-inputs assess_rpm_deps
    if [[ $trial != ok ]]; then
        assess_row rpm-build BLOCKED "Use a provisioned RPM builder and system development RPMs. See rpm-inputs.log."
    else assess_row rpm-build "$build" "RPM tools and development providers visible. Source checks also required."; fi
    assess_trial python assess_python
    if [[ $trial == ok ]]; then
        cat "$assessment/python.log"
        assess_row python-ca OBSERVED "Host CPython and public trust bundle loaded. No DoD chain or HTTPS test."
    else assess_row python-ca REVIEW "Check Python version, SSL support and CA_BUNDLE."; fi
    assess_trial wheels assess_wheels
    if [[ $trial == ok ]]; then assess_row offline-wheels OBSERVED "Both pinned wheel digests match."
    else assess_row offline-wheels REVIEW "Use ./check fetch --python on a connected host."; fi
    assess_mpi
    echo "Assessment complete. PASS means the inventory ran. Review each result before scheduling work."
}
