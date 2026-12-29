# shellcheck shell=bash
# Globals shared with try-rpm and the pinned kit libraries.
# shellcheck disable=SC2154,SC2034
# These helpers run only in a new private directory. The host RPM database
# is read for local packages, never updated.
epel_name=apptainer-1.6.1-1.el9.x86_64.rpm
epel_sha=12c3dced22270b2af8a1169cec939e754c9d9946f52ae8d19efda07a19ae6bcf
key_name=RPM-GPG-KEY-EPEL-9
key_sha=fcf0eab4f05a1c0de6363ac4b707600a27a9d774e9b491059e59e6921b255a84

fact() {
    local v=${2//$'\t'/ }
    printf '%s\t%s\n' "$1" "${v//$'\n'/ }" >> "$attempt/findings.tsv"
}

rpm_input() {
    local path=$1 expected=$2 target=$3
    if [[ -n $input_dir ]]; then
        cp -- "$input_dir/${path##*/}" "$target"
    else
        local -a args=()
        if [[ -n ${CA_BUNDLE:-} ]]; then args+=(--cacert "$CA_BUNDLE"); fi
        curl --proto '=https' --proto-redir '=https' -fLsS --connect-timeout 15 --max-time 240 \
            --retry 2 "${args[@]}" -o "$target" "https://dl.fedoraproject.org/pub/epel/$path"
    fi
    verify "$target" "$expected"
}

acquire() {
    if [[ $mode == epel9 ]]; then
        case "$os_id:$os_major:$arch" in
            rhel:9:x86_64|almalinux:9:x86_64|rocky:9:x86_64|ol:9:x86_64) ;;
            *) die "EPEL 9 needs an EL9 x86_64 host. Use local with the correct native package." ;;
        esac
        rpm_input "$key_name" "$key_sha" "$attempt/$key_name"
        rpm_input "9/Everything/x86_64/Packages/a/$epel_name" "$epel_sha" "$pkg"
    else
        [[ -f $input_rpm ]] || die "Missing local RPM."
        cp -- "$input_rpm" "$pkg"
        verify "$pkg" "$input_sha"
    fi
    fact candidate_sha256 "$(digest "$pkg")"
}

check_signature() {
    if [[ $mode == epel9 ]]; then
        mkdir "$attempt/keydb"
        rpm "${db[@]}" --initdb
        rpm "${db[@]}" --import "$attempt/$key_name"
    fi
    rpm "${db[@]}" -Kv "$pkg" | tee "$attempt/signature.txt"
    grep -Eiq 'signature.*: OK[[:space:]]*$' "$attempt/signature.txt" ||
        die "A verified signature is required. A digest alone is insufficient."
}

query_pkg() { rpm "${db[@]}" -qp "$@" "$pkg"; }

inspect_payload() {
    local info name version rel cpu algo vendor src id
    info=$(query_pkg --qf '%{NAME}|%{VERSION}|%{RELEASE}|%{ARCH}|%{FILEDIGESTALGO}|%{VENDOR}|%{SOURCERPM}|%{EPOCHNUM}')
    IFS='|' read -r name version rel cpu algo vendor src id <<<"$info"
    fact candidate_nevra "$name-$id:$version-$rel.$cpu"
    fact vendor "$vendor"
    fact source_rpm "$src"
    [[ $name == apptainer && $cpu == "$arch" && $algo == 8 && $version =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] ||
        die "Need a native apptainer RPM with SHA-256 file digests and a release version."
    if [[ $rel =~ (^|[.])el([0-9]+)($|[._]) ]]; then
        local major=${BASH_REMATCH[2]}
        [[ $os_id =~ ^(rhel|almalinux|rocky|ol|centos)$ && $major == "$os_major" ]] ||
            die "This EL release does not match the host."
    fi
    if [[ $mode == epel9 && $name-$version-$rel.$cpu.rpm != "$epel_name" ]]; then die "Unexpected EPEL NEVRA."; fi
    printf '%s\n' "$version" "$version-$rel" > "$attempt/version"
    query_pkg --requires > "$attempt/requires.txt"
    query_pkg --qf '[%{FILENAMES}|%{FILEMODES:perms}|%{FILECAPS}|%{FILEDIGESTS}\n]' > "$attempt/files.txt"
    # Extract only real directories and files within known runtime subtrees.
    # Generate the verification list from the signed header before extraction.
    awk -F'|' '
        NF != 4 || $1 !~ /^\// || $1 ~ /\/(\.\.?|)(\/|$)/ || $1 ~ /\/starter-suid$/ ||
        substr($2,4,1) ~ /[sS]/ || substr($2,7,1) ~ /[sS]/ || ($3 != "" && $3 != "(none)") {exit 1}
        $1 == "/usr/bin/apptainer" || $1 ~ /^\/usr\/(libexec|lib64|lib)\/apptainer\// ||
        $1 ~ /^\/(etc|var|var\/lib)\/apptainer\// {
            if ($1 !~ /^\/[a-zA-Z0-9+_.\/-]+$/ || seen[$1]++) exit 1
            if ($2 ~ /^d/) next
            if ($2 !~ /^-/ || length($4) != 64 || $4 !~ /^[0-9a-f]+$/) exit 1
            sub(/^\/usr\//, "/", $1)
            if ($1 == "/bin/apptainer") cli++
            if ($1 == "/etc/apptainer/apptainer.conf") conf++
            if ($1 ~ /^\/(libexec|lib64|lib)\/apptainer\/bin\/starter$/) starter++
            print $4 "  ." $1
        }
        END {if (cli != 1 || starter != 1 || conf != 1) exit 1}
    ' "$attempt/files.txt" > "$attempt/payload.sha256" || die "Unsupported layout, privileges or file types."
}

extract_payload() (
    mkdir "$prefix"
    cd "$prefix"
    rpm2cpio "$pkg" | cpio -idm --quiet --no-absolute-filenames --no-preserve-owner \
        './usr/bin/apptainer' './usr/libexec/apptainer/*' './usr/lib/apptainer/*' './usr/lib64/apptainer/*' \
        './etc/apptainer/*' './var/lib/apptainer/*' './var/apptainer/*'
    mv usr/* .
    rmdir usr
    local bad
    # A private project directory may inherit setgid for group ownership.
    # Reject set-ID files even on such a filesystem.
    bad=$(find . \( ! -user "$UID" -o ! \( -type f -o -type d \) -o \( -type f -perm /6000 \) -o -name starter-suid \) -print)
    [[ -z $bad ]] || die "Unexpected files, privileges or ownership after extraction."
    if type -P getcap >/dev/null; then
        bad=$(getcap -r .)
        [[ -z $bad ]] || die "Unexpected file capabilities after extraction."
    fi
    sha256sum --quiet -c "$attempt/payload.sha256"
    find . -type f -print | sort > "$attempt/actual.txt"
    cut -c67- "$attempt/payload.sha256" | sort > "$attempt/expected.txt"
    [[ $(<"$attempt/expected.txt") == "$(<"$attempt/actual.txt")" ]] || die "Extra files in runtime."
)

candidate_env() {
    # Use this RPM's verified relocated default. The diagnostic alone uses
    # an explicit --config. Leave the site and source processes untouched.
    unset APPTAINER_CONFIG_FILE SINGULARITY_CONFIG_FILE
    export APPTAINER_CONFIGDIR=$attempt/config APPTAINER_CACHEDIR=$attempt/cache
    mkdir -p "$APPTAINER_CONFIGDIR" "$APPTAINER_CACHEDIR"
}

check_placement() {
    local version lib conf session
    candidate_env
    version=$("$candidate" version)
    printf 'cli_version=%s\n' "$version"
    fact cli_version "$version"
    "$candidate" buildcfg | tee "$attempt/buildcfg.txt"
    grep -Fxq -- "$version" "$attempt/version" && [[ $("$candidate" buildcfg PACKAGE_VERSION) == "$version" ]] ||
        die "RPM and reported version disagree."
    [[ $("$candidate" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] || die "Expected non-setuid."
    lib=$("$candidate" buildcfg LIBEXECDIR)
    conf=$("$candidate" buildcfg APPTAINER_CONF_FILE)
    session=$("$candidate" buildcfg SESSIONDIR)
    [[ $lib/apptainer/bin/starter == "$candidate_starter" && -x $candidate_starter &&
       $conf == "$prefix/etc/apptainer/apptainer.conf" && -r $conf &&
       $session == "$prefix/var/"* && $(realpath -m "$session") == "$session" ]] ||
        die "The CLI does not resolve the private starter, configuration and session directory."
    mkdir -p "$session"
}

# Keep diagnostics independent. A compiler profile that needs a human review
# must not hide a failed or successful runtime. Using wait preserves errexit.
probe() {
    local name=$1
    shift
    ( set -e; "$@" ) > "$attempt/$name.log" 2>&1 &
    if wait "$!"; then state=PASS
    else
        state=FAIL
        if [[ $name == metadata ]]; then state=REVIEW; fi
        tail -n 6 "$attempt/$name.log" >&2
        echo "See $attempt/$name.log" >&2
    fi
    fact "$name" "$state"
    printf '%-25s %s\n' "$name" "$state"
}

embedded_go() {
    local info header
    info=$(go version -m "$2" 2>/dev/null) || return 0
    header=${info%%$'\n'*}
    header=${header#*: }
    fact "$1" "${header%% X:*}"
}

metadata_check() {
    local pair_id=''
    type -P go >/dev/null || die "Go unavailable for metadata inspection."
    rpm_fips_file "$candidate" cli
    rpm_fips_file "$candidate_starter" starter
}

inspect_links() {
    local file
    for file in "$candidate" "$candidate_starter" "${candidate_starter%/*}"/{squashfuse_ll,fuse-overlayfs}; do
        [[ -f $file ]] || continue
        echo "$file"
        if [[ $file == "$candidate_starter" ]]; then env -u LD_LIBRARY_PATH ldd "$file" || :
        else ldd "$file" || :; fi
    done
}

run_image() {
    local role=$1 sha=$2 APP=$APP runtime_role=system stage_name=login
    case $role in
        system) APP=$SYSTEM_BIN ;;
        private) runtime_role=user ;;
        candidate)
            candidate_env
            APP=$candidate
            stage_name=rpm-test
            export RPM_OVERLAY_MODE=${3:-site}
            ;;
        *) die "Unknown runtime." ;;
    esac
    # The shared smoke check handles an externally supplied runtime as
    # "system" to discover its own helpers. Log the actual role separately.
    printf 'comparison_role=%s executable=%s\n' "$role" "$APP"
    container_test smoke 0 "$sha"
}

standalone_image() {
    local APP=$candidate runtime_role=system
    # Called only in a disposable probe process. Honor the same executable
    # scratch settings used by the kit's image builder on login nodes.
    export APPTAINER_TMPDIR=$TMPDIR
    prepare_build_tmp
    candidate_env
    runtime_helpers
    mkdir "$attempt/rootfs"
    (populate_rootfs "$attempt/rootfs")
    build_sif --disable-cache --notest "$IMAGE" "$attempt/rootfs"
    sha256sum "$IMAGE" | tee "$IMAGE_MANIFEST"
}

compare_image() {
    local label=$1 sha=$2 role
    local -a roles=(system private candidate)
    if [[ $standalone == 1 ]]; then roles=(candidate); fi
    for role in "${roles[@]}"; do
        probe "${role}_$label" run_image "$role" "$sha"
        if [[ $state == FAIL ]]; then
            comparison=REVIEW
            if [[ $role == candidate ]]; then
                echo "Separate diagnostic using a temporary FUSE overlay configuration"
                probe "candidate_${label}_driver" run_image candidate "$sha" driver
            fi
        fi
    done
}

verify_inputs() {
    sha256sum --quiet -c "$trial/setup.sha256" "$trial/checksums.sha256"
    check_system
    [[ $(digest "$IMAGE") == "$primary" ]] || die "Selected SIF changed."
}

verify_after() {
    if [[ $standalone == 1 ]]; then verify "$IMAGE" "$primary"
    else verify_inputs; fi
    verify "$pkg" "$expected_pkg"
    (cd "$prefix" && sha256sum --quiet -c "$attempt/payload.sha256")
    if [[ -n $plain ]]; then verify "$WORK/proof.sif" "$plain"; fi
}
