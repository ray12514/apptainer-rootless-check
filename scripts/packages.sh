# shellcheck shell=bash
# Discover what this account can see. Never request installation or change repos.
package_cli() {
    local role=$1 path=$2 owner release
    if [[ -z $path ]]; then printf 'package_cli=%s absent\n' "$role"; return; fi
    if [[ ! -f $path || ! -x $path ]]; then
        printf 'package_cli=%s path=%s unavailable\n' "$role" "$path"
        return
    fi
    path=$(readlink -f "$path") || return 1
    release=$("$path" version 2>/dev/null) || release=unavailable
    owner=$(rpm -qf --qf '%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}' "$path" 2>/dev/null) || owner=unconfirmed
    printf 'package_cli=%s path=%s version=%s rpm_owner=%s\n' "$role" "$path" "${release%%$'\n'*}" "$owner"
}

# DNF 4 and 5 both provide repoquery. Ask the resolver for the highest EVR
# of each architecture instead of sorting package releases as strings.
package_dnf_rows() {
    local tool=$1 mode=--cacheonly
    if [[ $2 == --refresh ]]; then mode=--refresh; fi
    "$tool" -q "$mode" repoquery --available --latest-limit=1 \
        --queryformat '%{name}|%{evr}|%{arch}|%{repoid}'$'\n' apptainer
}

package_zypp_rows() {
    # A successful metadata query with no matches returns ZYPPER_EXIT_INF_CAP_NOT_FOUND.
    local xml rc=0
    xml=$(zypper --non-interactive --no-refresh --xmlout search --details --match-exact --type package apptainer) || rc=$?
    if [[ $rc == 104 ]]; then return 0; fi
    [[ $rc == 0 ]] || return "$rc"
    printf '%s\n' "$xml" |
        python3 -I -S -c '
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.stdin)
for node in root.iter("solvable"):
    item = node.attrib
    if item.get("kind") != "package" or item.get("name") != "apptainer":
        continue
    repo = item.get("repository", "")
    if repo in ("", "(System Packages)", "System Packages", "@System"):
        continue
    print("|".join(("apptainer", item["edition"], item["arch"], repo)))
'
}

package_inventory() (
    set -o pipefail
    export LC_ALL=C
    local mode=${1:-} manager arch installed name evr native vendor src cli rows repo latest='' source=''
    local pin_match=no current='' installed_match=absent rc upstream
    [[ -z $mode || $mode == --refresh ]] || die "Usage: ./check packages [--refresh]"
    arch=$(uname -m)
    printf 'kit_source_target=%s native_arch=%s\n' "$VERSION" "$arch"
    cli=$(type -P apptainer || :)
    package_cli PATH "$cli"
    if [[ -n ${SYSTEM_APPTAINER:-} && $SYSTEM_APPTAINER != "$cli" ]]; then
        package_cli reference "$SYSTEM_APPTAINER"
    fi
    if [[ -n ${RPM_APPTAINER:-} && $RPM_APPTAINER != "$cli" ]]; then
        package_cli rpm-test "$RPM_APPTAINER"
    fi
    if [[ -x $APP ]]; then package_cli private "$APP"; fi
    command -v rpm >/dev/null || die "RPM inventory unavailable. No rpm command on this host."
    installed=$(rpm -qa --qf '%{NAME}|%{EPOCHNUM}:%{VERSION}-%{RELEASE}|%{ARCH}|%{VENDOR}|%{SOURCERPM}\n' 'apptainer*') ||
        die "Could not read the installed RPM database."
    while IFS='|' read -r name evr native vendor src; do
        [[ -n $name ]] || continue
        evr=${evr#0:}
        printf 'installed_rpm=%s evr=%s arch=%s vendor=%s source_rpm=%s\n' "$name" "$evr" "$native" "$vendor" "$src"
        if [[ $name == apptainer && $native == "$arch" ]]; then
            if [[ -n $current ]]; then current=multiple; else current=$evr; fi
        fi
    done <<< "$installed"
    printf 'installed_apptainer_native=%s\n' "${current:-absent}"
    if command -v zypper >/dev/null; then
        manager=zypper
    elif command -v dnf >/dev/null; then
        manager=dnf
    elif command -v yum >/dev/null; then
        manager=yum
    else
        die "Repository candidate unknown. No zypper, dnf or DNF-compatible yum."
    fi
    printf 'package_manager=%s metadata=%s\n' "$manager" "${mode:-cache-only}"
    # Error details from repository plugins can contain private URLs. Do not
    # include them in the site evidence. A failed query never proves absence.
    if [[ $manager == zypper ]]; then
        [[ -z $mode ]] || die "This SUSE inventory uses the site cache only. Ask the administrator to refresh it, then use ./check packages."
        command -v python3 >/dev/null || die "Load Python 3 for parsing zypper XML."
        rows=$(package_zypp_rows 2>/dev/null) || die "Candidate unknown. Review cached zypper metadata and repository access."
    else
        rows=$(package_dnf_rows "$manager" "$mode" 2>/dev/null) ||
            die "Candidate unknown. Check repository access and repoquery support. See PACKAGES.md."
    fi
    while IFS='|' read -r name evr native repo; do
        [[ $name == apptainer && $native == "$arch" && -n $repo && $repo != @System ]] || continue
        evr=${evr#0:}
        [[ $evr =~ ^[0-9][a-zA-Z0-9_.:+~^-]*-[a-zA-Z0-9_.+~^]+$ ]] || die "Unrecognized RPM edition in package results."
        if [[ $repo == *://* || $repo == *@* ]]; then repo=redacted; fi
        printf 'repository_rpm=apptainer evr=%s arch=%s repo=%s\n' "$evr" "$native" "$repo"
        if [[ -n $latest && $evr != "$latest" ]]; then
            [[ $manager == zypper ]] || die "Conflicting latest results from repoquery. Review the package list."
            rc=0
            zypper --non-interactive --no-refresh versioncmp "$evr" "$latest" >/dev/null 2>&1 || rc=$?
            case $rc in
                11) ;;  # First version is newer.
                12) continue ;;
                0) source="$source, $repo"; continue ;;
                *) die "zypper could not compare repository editions." ;;
            esac
        elif [[ -n $latest ]]; then
            source="$source, $repo"
            continue
        fi
        latest=$evr
        source=$repo
    done <<< "$rows"
    [[ -n $latest ]] || die "No native apptainer candidate confirmed in visible metadata. Check the site mirror and cache."
    upstream=${latest#*:}
    upstream=${upstream%-*}
    if [[ $upstream == "$VERSION" ]]; then pin_match=yes; fi
    if [[ $current == multiple ]]; then installed_match=multiple
    elif [[ $current == "$latest" ]]; then installed_match=yes
    elif [[ -n $current ]]; then installed_match=no; fi
    printf 'latest_visible_rpm=apptainer evr=%s arch=%s repo=%s\n' "$latest" "$arch" "$source"
    printf 'installed_matches_visible_evr=%s visible_version_matches_kit=%s\n' "$installed_match" "$pin_match"
    echo "Inventory only. Cache age, site policy, signatures, dependencies, runtime behavior and FIPS approval require separate review."
)
