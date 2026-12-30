#!/usr/bin/env bash
# Never put the real package managers on the fixture PATH.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source scripts/release.sh
# shellcheck disable=SC1091
source discovery/site-rpm.sh
temp=$(mktemp -d)
trap 'rm -rf -- "$temp"' EXIT
bin=$temp/bin
mkdir "$bin"
for tool in mkdir find awk; do ln -s "$(type -P "$tool")" "$bin/$tool"; done
if command -v sha256sum >/dev/null; then
    ln -s "$(type -P sha256sum)" "$bin/sha256sum"
else
    ln -s "$(type -P shasum)" "$bin/shasum"
fi
cat > "$bin/zypper" <<'SH'
#!/bin/bash
set -eu
echo "${0##*/}" >> "$fixture/calls"
case ${0##*/} in
    zypper) [[ $* == "--non-interactive --no-refresh --pkg-cache-dir $fixture/packages download apptainer" ]] ;;
    dnf) [[ $* == "download --destdir $fixture/packages apptainer" ]] ;;
esac
[[ $PWD == "$fixture/packages" ]]
echo "private-repo" >&2
echo 'apptainer-suid|x86_64' > apptainer-suid.rpm
echo 'apptainer|aarch64' > other.rpm
if [[ $kind == empty ]]; then exit 0; fi
mkdir nested
echo 'apptainer|x86_64' > nested/native.rpm
case $kind in
    duplicate) echo 'apptainer|x86_64' > another.rpm ;;
    broken) echo invalid > unreadable.rpm ;;
    error) exit 1 ;;
esac
SH
cp "$bin/zypper" "$bin/dnf"
cat > "$bin/rpm" <<'SH'
#!/bin/bash
[[ $# == 4 && $1 == -qp && $2 == --qf && $3 == '%{NAME}|%{ARCH}' ]] || exit 9
read -r info < "$4"
[[ $info != invalid ]] || exit 1
echo "$info"
SH
chmod +x "$bin"/{zypper,dnf,rpm}
trial() (
    # shellcheck disable=SC2034
    local os_id=$1 os_version=$2 arch=x86_64 FLEET_OFFLINE=0 FLEET_RPM=none session
    session=$(mktemp -d "$temp/trial.XXXXXXXX")
    session=$(cd "$session" && pwd -P)
    export fixture=$session kind=$3
    unset FLEET_RPM_PATH FLEET_RPM_SHA256 FLEET_RPM_ORIGIN
    case $kind in
        offline) FLEET_OFFLINE=1 ;;
        preset) FLEET_RPM=epel9 ;;
        manual) FLEET_RPM_PATH=/input/native.rpm ;;
    esac
    local original=$FLEET_RPM
    PATH=$bin fleet_site_rpm > "$session/out" 2>&1
    if grep -q 'private-repo' "$session/out"; then exit 1; fi
    if [[ $4 == skip ]]; then
        [[ ! -f $session/calls && $FLEET_RPM == "$original" && -z ${FLEET_RPM_ORIGIN:-} ]]
    elif [[ $4 == none ]]; then
        [[ $FLEET_RPM == none && -z ${FLEET_RPM_PATH:-}${FLEET_RPM_SHA256:-}${FLEET_RPM_ORIGIN:-} ]]
        [[ -s $session/out ]]
    else
        [[ $(<"$session/calls") == "$4" && $FLEET_RPM_ORIGIN == "$4" && $FLEET_RPM == local ]]
        [[ $FLEET_RPM_PATH == "$session/packages/nested/native.rpm" && $FLEET_RPM_SHA256 == "$(digest "$FLEET_RPM_PATH")" ]]
    fi
)
trial sles 15.7 offline skip
trial sles 15.7 manual skip
trial rhel 8.10 preset skip
trial rocky 9.8 default skip
trial debian 12 default skip
if [[ $UID == 0 ]]; then trial sles 15.7 default skip; echo "Run as a non-root account to test discovery."; exit 0; fi
trial sles 15.7 default zypper
trial sles_sap 15 default zypper
trial opensuse-leap 15.6 default zypper
trial almalinux 8.10 default dnf
trial rhel 10.1 default dnf
for change in empty duplicate broken error; do trial sles 15.7 "$change" none; done
mv "$bin/dnf" "$bin/disabled"
trial rocky 8.10 default none
echo 'PASS automatic native RPM selection, offline, error and ambiguity handling'
