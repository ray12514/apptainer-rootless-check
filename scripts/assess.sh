# shellcheck shell=bash
# Inventory the current host. One failed capability must not mask the others.
assess_row() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$assessment/results.tsv"
    printf 'assessment=%s result=%s note=%s\n' "$1" "$2" "$3"
}

assess_action() {
    printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$assessment/actions.tsv"
    printf 'action=%s owner=%s note=%s\n' "$1" "$2" "$3"
}

# A blocked operation is not by itself evidence that host policy must change.
assess_direct_runtime() {
    local namespaces device helpers path ns_disabled=0
    for path in /proc/sys/user/max_user_namespaces /proc/sys/user/max_mnt_namespaces \
                /proc/sys/kernel/unprivileged_userns_clone; do
        if [[ -r $path ]]; then
            printf 'namespace_limit=%s value=%s\n' "${path##*/}" "$(<"$path")"
            if [[ $(<"$path") == 0 ]]; then ns_disabled=1; fi
        fi
    done
    assess_trial namespaces probe_namespaces
    namespaces=$trial
    if [[ $namespaces == ok ]]; then
        assess_row namespaces OBSERVED "Created user and mount namespaces as this account."
    elif grep -qx 'namespace_probe=missing-tool' "$assessment/namespaces.log"; then
        assess_row namespaces REVIEW "Cannot measure namespaces without unshare."
        assess_action namespaces USER_SPACE "Load util-linux with unshare and repeat this check."
    else
        assess_row namespaces BLOCKED "Namespace trial failed. Inspect namespaces.log."
        if [[ $ns_disabled == 1 ]]; then
            assess_action namespaces HOST_ADMIN "A namespace limit is zero. Only an authorized host operator can change that policy. Check another permitted node first."
        else
            assess_action namespaces SITE_REVIEW "Check allocation, quotas, unshare options and site restrictions before requesting a kernel policy change."
        fi
    fi
    assess_trial fuse-device probe_fuse_device
    device=$trial
    if [[ $device == ok ]]; then
        assess_row fuse-device OBSERVED "Opened /dev/fuse for the direct SIF path."
    else
        assess_row fuse-device BLOCKED "Cannot open /dev/fuse here. Inspect fuse-device.log."
        if grep -qx 'fuse_device=absent' "$assessment/fuse-device.log"; then
            assess_action fuse-device HOST_ADMIN "Use a node exposing /dev/fuse or ask the host operator to provision it for this node class."
        else
            assess_action fuse-device SITE_REVIEW "Check node access, device policy and group membership. A helper alone cannot grant device access."
        fi
    fi
    assess_trial runtime probe_runtime_tools
    helpers=$trial
    if [[ $helpers == ok ]]; then
        assess_row mount-helpers OBSERVED "Filesystem helper checks passed."
    else
        assess_row mount-helpers BLOCKED "See runtime.log for missing or unusable userspace helpers."
        assess_action mount-helpers USER_SPACE "Load approved tools or build private SquashFUSE. Check fuse-overlayfs if the driver is requested."
    fi
    if [[ $namespaces == ok && $device == ok && $helpers == ok && $work_ok == ok && $gate != BLOCKED ]]; then
        assess_row direct-runtime "$gate" "Test actual mounts and binds with a SIF."
    else
        assess_row direct-runtime BLOCKED "Review namespaces, fuse-device, mount-helpers, private-work and host-policy separately."
    fi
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

assess_go() {
    local selected label loaded ref embedded loaded_version rc=0
    loaded=$(type -P go || :)
    selected=$loaded
    label=PATH
    if [[ -n $loaded ]]; then
        loaded_version=$(GOTOOLCHAIN=local GOPROXY=off GOWORK=off "$loaded" version 2>/dev/null || echo unknown)
        printf 'path_go=%s version=%s\n' "$loaded" "${loaded_version#go version }"
    else echo "path_go=absent"; fi
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        label=staged
        selected=$WORK/toolchain/bin/go
        if [[ ! -x $selected ]]; then
            assess_row go-compiler REVIEW "Staged Go selected. The build assessment verifies the archive and checks the actual compiler."
            return
        fi
    fi
    if [[ -z $selected ]]; then
        assess_row go-compiler REVIEW "No Go on PATH. Existing runtimes can still execute without a compiler."
        assess_action go-compiler USER_SPACE "For source builds load an approved Go >=1.26.10 module or select a managed prefix."
        return
    fi
    local version
    version=$(GOTOOLCHAIN=local GOWORK=off GOPROXY=off "$selected" version 2>/dev/null) || version=unavailable
    printf 'selected_go=%s compiler=%s source_minimum=1.26.10\n' "$label" "${version#go version }"
    go_version_floor "${version#go version }" || rc=$?
    if [[ $rc == 1 ]]; then
        old_compiler=1
        assess_row go-compiler BLOCKED "Selected compiler is too old for the pinned source. Existing binaries have their own embedded toolchain."
        assess_action go-compiler USER_SPACE "Load approved Go >=1.26.10 in the build environment and reassess. No OS upgrade implied."
    elif [[ $rc == 2 ]]; then
        assess_row go-compiler REVIEW "Unrecognized Go version. Check the selected executable."
        assess_action go-compiler USER_SPACE "Check the Go module or managed compiler prefix."
    else
        assess_row go-compiler OBSERVED "Version meets the source minimum. The build probe checks cgo and the provider."
    fi
    ref=${SYSTEM_APPTAINER:-$(type -P apptainer || :)}
    if [[ -n $ref && -f $ref ]]; then
        embedded=$(GOTOOLCHAIN=local GOWORK=off GOPROXY=off "$selected" version -m "$ref" 2>/dev/null) || embedded=unavailable
        printf 'reference_build_go=%s\n' "${embedded%%$'\n'*}"
    fi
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
        assess_action source-inputs USER_SPACE "Stage sources or supply the missing build tools via private or managed prefixes."
    else
        assess_row source-inputs OBSERVED "Commands and archives visible. Run the build assessment to check hashes, versions and headers."
    fi
    if [[ -f $WORK/libseccomp/files.sha256 ]]; then
        assess_row libseccomp OBSERVED "Private libseccomp manifest found. The build probe verifies its files and tests linking."
    elif pkg-config --atleast-version=2.3.1 libseccomp 2>/dev/null; then
        assess_row libseccomp OBSERVED "Development metadata visible via pkg-config. Confirm by compiling the build probe."
    else
        assess_row libseccomp REVIEW "No development metadata detected for this account."
        assess_action libseccomp USER_SPACE "Select a shared libseccomp module or use ./check fetch --seccomp and ./check seccomp before the source build."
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
        else
            assess_row mpi-compile BLOCKED "Select the matching compiler wrapper and headers."
            assess_action mpi-compile USER_SPACE "Check the loaded MPI stack, wrapper and link flags."
        fi
    else
        assess_row mpi-compile REVIEW "Check MPICC on the build host or provide a verified prebuilt MPI program."
        if ! type -P "$wrapper" >/dev/null; then
            assess_action mpi-compile USER_SPACE "Select or build a compatible MPI stack in an authorized prefix, then set MPICC."
        fi
    fi
    if [[ -n $launcher ]] && type -P "${launcher%% *}" >/dev/null; then
        assess_row mpi-launch OBSERVED "Launcher visible. Placement and process manager compatibility require an allocation test."
    else
        assess_row mpi-launch REVIEW "Run inside an allocation with a matching launcher."
        if [[ -n $launcher ]]; then assess_action mpi-launch USER_SPACE "Load a compatible launcher client or configure MPI_LAUNCHER."; fi
    fi
    if type -P fi_info >/dev/null || pkg-config --exists libfabric 2>/dev/null; then
        assess_row libfabric OBSERVED "fi_info or libfabric metadata visible. Confirm provider use in a two-node workload."
    else
        assess_row libfabric REVIEW "MPI may use another transport."
        assess_action libfabric USER_SPACE "If required, select a compatible userspace libfabric and provider stack. Check device access in an allocation."
    fi
}

assess_mpi_compile() {
    prepare_build_tmp
    "$1" -O2 "$ROOT/src/mpi.c" -o "$assessment/mpi-probe"
    test -x "$assessment/mpi-probe"
}

assess_host() {
    local role=${1:-auto} compile=${ASSESS_COMPILE:-} assessment trial gate=CANDIDATE
    local scratch tmp gotmp imgtmp work_ok scratch_ok go_ok img_ok build=REVIEW cmd missing='' old_compiler=0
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
    printf 'issue\towner\tnext_step\n' > "$assessment/actions.tsv"
    printf 'assessment_actions=%s/actions.tsv\n' "$assessment"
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
    if [[ $work_ok != ok || $scratch_ok != ok || $go_ok != ok || $img_ok != ok ]]; then
        assess_action scratch USER_SPACE "Select an allowed executable WORK and scratch location. Ask for provisioning only if none is available."
    fi

    assess_trial host-policy host_policy
    if [[ $trial != ok ]]; then gate=BLOCKED
    elif [[ $REQUIRE_HOST_FIPS != 1 ]]; then gate=LAB_ONLY; fi
    grep '^host_fips=' "$assessment/host-policy.log" || :
    case $gate in
        BLOCKED)
            assess_row host-policy BLOCKED "Inspect host-policy.log for this kit's FIPS gate."
            if grep -q '^host_fips=0 ' "$assessment/host-policy.log"; then
                assess_action host-fips HOST_ADMIN "Use a FIPS-enabled host. Only authorized provisioning can change the system FIPS configuration."
            elif grep -Eq 'GODEBUG fips140 override|FIPS test override' "$assessment/host-policy.log"; then
                assess_action go-environment USER_SPACE "Review the shell override and retest the intended compiled defaults."
            else
                assess_action host-fips SECURITY_REVIEW "Confirm the host flag and vendor policy. An unknown flag cannot establish compliance."
            fi ;;
        LAB_ONLY) assess_row host-policy LAB_ONLY "Host FIPS enforcement disabled. Exclude from site qualification." ;;
        *) assess_row host-policy OBSERVED "Host policy gate passed. Provider behavior and approval are separate." ;;
    esac

    assess_go
    assess_inputs
    if [[ $old_compiler == 1 ]]; then
        build=BLOCKED
        assess_row source-build "$build" "Select an approved compatible compiler. Check host policy separately."
    elif [[ $gate == BLOCKED || $work_ok != ok || $scratch_ok != ok || $go_ok != ok ]]; then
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
            if grep -Ei 'FIPS|OpenSSL' "$assessment/can-build.log" | grep -Eq 'ERROR |failed|enabled=false'; then
                assess_action source-provider SECURITY_REVIEW "Check the exact compiler and approved provider against the build probe log."
            else
                assess_action source-build USER_SPACE "Check local files, compilers, headers and library paths before requesting host changes."
            fi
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

    if [[ -n $missing ]]; then assess_action sif-tools USER_SPACE "Select suitable tools and an approved image profile for this OS. Check any required vendor files with the site."; fi
    assess_direct_runtime
    if assess_mapping /etc/subuid && assess_mapping /etc/subgid &&
       type -P newuidmap >/dev/null && type -P newgidmap >/dev/null; then
        assess_row multi-id OBSERVED "Local subordinate ranges and tools visible. A recipe must test effective permission."
    else
        assess_row multi-id REVIEW "Optional for multi-owner recipes. Centrally managed mappings may be invisible."
        assess_action multi-id SITE_REVIEW "Only for multi-ID recipes, check delegated IDs and authorized mapping helpers. Single-owner builds can proceed independently."
    fi

    assess_trial rpm-inputs assess_rpm_deps
    if [[ $trial != ok ]]; then
        assess_row rpm-build BLOCKED "The evaluation spec needs RPM tools and registered BuildRequires. See rpm-inputs.log."
        assess_action rpm-build USER_SPACE "Choose a matching prepared RPM build environment. This does not block a private source build."
    else assess_row rpm-build "$build" "RPM tools and development providers visible. Source checks also required."; fi
    assess_trial python assess_python
    if [[ $trial == ok ]]; then
        cat "$assessment/python.log"
        assess_row python-ca OBSERVED "Host CPython and public trust bundle loaded. No DoD chain or HTTPS test."
    else
        assess_row python-ca REVIEW "Check Python version, SSL support and CA_BUNDLE."
        assess_action python-ca USER_SPACE "Select CPython and a site-approved public CA bundle for this application."
    fi
    assess_trial wheels assess_wheels
    if [[ $trial == ok ]]; then assess_row offline-wheels OBSERVED "Both pinned wheel digests match."
    else
        assess_row offline-wheels REVIEW "No verified staged wheel pair."
        assess_action offline-wheels USER_SPACE "For the Python example use ./check fetch --python on a connected host."
    fi
    assess_mpi
    echo "Assessment complete. PASS means the inventory ran. Review each result before scheduling work."
}
