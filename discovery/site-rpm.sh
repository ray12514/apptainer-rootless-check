# shellcheck shell=bash
# fleet calls this only when automatic selection has no pinned package.
# The digest pins the candidate for the next step. Only the RPM lane establishes
# trust through the site keyring, verifies the payload and attempts a launch.
# The caller supplies session, os_id, os_version and arch.
# shellcheck disable=SC2154
fleet_site_rpm() {
    local manager cache=$session/packages file info sha
    local -a request candidates=()
    [[ ${FLEET_RPM:-} == none && -z ${FLEET_RPM_PATH:-}${FLEET_RPM_SHA256:-} ]] || return 0
    if [[ $FLEET_OFFLINE != 0 ]]; then
        echo "Offline mode. Supply the native signed RPM and trusted SHA-256 to test it."
        return 0
    fi
    if [[ $EUID == 0 || $EUID != "$UID" ]]; then
        echo "Skipping RPM discovery. Use a regular account."
        return 0
    fi
    case $os_id in
        sles|sles_sap|opensuse*)
            manager=zypper
            request=(--non-interactive --no-refresh --pkg-cache-dir "$cache" download apptainer) ;;
        rhel|almalinux|rocky|ol|centos)
            [[ ${os_version%%.*} =~ ^[0-9]+$ && ${os_version%%.*} != 9 ]] || return 0
            manager=dnf
            request=(download --destdir "$cache" apptainer) ;;
        *) echo "No automatic RPM source for this OS. Supply a native signed package."; return 0 ;;
    esac
    if ! command -v "$manager" >/dev/null || ! command -v rpm >/dev/null; then
        echo "RPM discovery needs $manager and rpm. A local package can replace the download."
        return 0
    fi
    if ! mkdir -m 700 "$cache"; then
        echo "Could not create a fresh private RPM download directory."
        return 0
    fi
    # Discard repository URLs, authentication prompts and plugin diagnostics.
    if ! (cd "$cache" && "$manager" "${request[@]}") </dev/null >/dev/null 2>&1; then
        echo "$manager download failed. Check download support, site metadata and repository access."
        return 0
    fi
    if ! find "$cache" -type f -name '*.rpm' -print0 > "$session/downloads.list"; then
        echo "Unable to enumerate downloaded RPMs."
        return 0
    fi
    while IFS= read -r -d '' file; do
        if ! info=$(rpm -qp --qf '%{NAME}|%{ARCH}' "$file" 2>/dev/null); then
            echo "Could not read a downloaded RPM header. Supply a reviewed local package."
            return 0
        fi
        if [[ $info == "apptainer|$arch" ]]; then candidates+=("$file"); fi
    done < "$session/downloads.list"
    if [[ ${#candidates[@]} != 1 ]]; then
        echo "$manager returned ${#candidates[@]} native Apptainer candidates. Supply one signed RPM and its SHA-256."
        return 0
    fi
    if ! sha=$(digest "${candidates[0]}") || [[ ! $sha =~ ^[a-f0-9]{64}$ ]]; then
        echo "Unable to hash the downloaded RPM."
        return 0
    fi
    export FLEET_RPM=local FLEET_RPM_PATH=${candidates[0]} FLEET_RPM_SHA256=$sha FLEET_RPM_ORIGIN=$manager
    echo "Selected a native $manager download. The RPM lane will verify its signature and payload."
    return 0
}
