#!/usr/bin/env bash
# Query only the fixture tools. No repositories, RPM installation or credentials.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release.sh
source scripts/packages.sh
source scripts/rpm.sh
source scripts/installed.sh
die() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
temp=$(mktemp -d)
temp=$(cd "$temp" && pwd -P)
trap '/bin/rm -rf -- "$temp"' EXIT
bin=$temp/bin
APP=$temp/not-installed
unset RPM_APPTAINER SYSTEM_APPTAINER
mkdir "$bin"
for cmd in python3 readlink; do ln -s "$(type -P "$cmd")" "$bin/$cmd"; done
cat > "$bin/uname" <<'EOF'
#!/bin/bash
echo x86_64
EOF
cat > "$bin/apptainer" <<'EOF'
#!/bin/bash
[[ $1 == version ]] || exit 9
echo 1.3.6
EOF
cat > "$bin/rpm" <<'EOF'
#!/bin/bash
case "$1" in
    -qf) exit 1 ;;
    -qa)
        if [[ ${NO_RPMS:-0} == 0 ]]; then
            echo 'apptainer|0:1.4.2-1.el9|x86_64|Vendor|apptainer-1.4.2-1.el9.src.rpm'
            echo 'apptainer-suid|0:1.4.2-1.el9|x86_64|Vendor|apptainer-1.4.2-1.el9.src.rpm'
        fi ;;
    *) exit 9 ;;
esac
EOF
cat > "$bin/dnf" <<'EOF'
#!/bin/bash
[[ $1 == -q && $3 == repoquery && $4 == --available && $5 == --latest-limit=1 && $8 == apptainer ]] || exit 9
[[ $2 == "${EXPECTED_FLAG:---cacheonly}" ]] || exit 9
echo 'apptainer|2.0.1-1.el10|aarch64|other'
echo 'apptainer-suid|2.0.2-1.el10|x86_64|other'
case ${RESULT:-valid} in
    empty) exit 0 ;;
    stale) echo 'apptainer|1.4.2-1.el9|x86_64|old' ;;
    valid) echo "apptainer|0:$VERSION-2.el9|x86_64|epel" ;;
    error) echo 'https://user:private@repo/' >&2; exit 1 ;;
    invalid) echo 'apptainer|not an EVR|x86_64|broken' ;;
    *) exit 9 ;;
esac
EOF
export VERSION
chmod +x "$bin"/{uname,apptainer,rpm,dnf}
PATH=$bin package_inventory > "$temp/dnf"
grep -Fq 'version=1.3.6 rpm_owner=unconfirmed' "$temp/dnf"
grep -Fq 'installed_rpm=apptainer-suid ' "$temp/dnf"
grep -Fq "latest_visible_rpm=apptainer evr=$VERSION-2.el9 arch=x86_64 repo=epel" "$temp/dnf"
grep -Fq 'installed_matches_visible_evr=no visible_version_matches_kit=yes' "$temp/dnf"
PATH=$bin RESULT=stale EXPECTED_FLAG=--refresh package_inventory --refresh > "$temp/same"
grep -Fq 'installed_matches_visible_evr=yes visible_version_matches_kit=no' "$temp/same"
for kind in error empty invalid; do
    if PATH=$bin RESULT=$kind package_inventory > "$temp/err" 2>&1; then die "False candidate for $kind"; fi
    if grep -Fq 'private@' "$temp/err"; then die "Leaked private details"; fi
done
mv "$bin/dnf" "$bin/yum"
PATH=$bin NO_RPMS=1 package_inventory > "$temp/yum"
grep -Fq 'package_manager=yum metadata=cache-only' "$temp/yum"
grep -Fq 'installed_apptainer_native=absent' "$temp/yum"

cat > "$bin/zypper" <<'EOF'
#!/bin/bash
[[ $1 == --non-interactive && $2 == --no-refresh ]] || exit 9
if [[ $3 == versioncmp ]]; then
    [[ $4 == 1.10.0-2.1 && $5 == 1.9.0-1.2 ]] && exit 11
    [[ $4 == 1.8.0-2.1 && $5 == 1.10.0-2.1 ]] && exit 12
    exit 9
fi
[[ $3 == --xmlout && $4 == search && $9 == apptainer ]] || exit 9
echo '<stream><search-result><solvable-list>'
echo '<solvable status="installed" name="apptainer" kind="package" edition="2.0.0-1" arch="x86_64" repository="(System Packages)"/>'
if [[ ${INSTALLED_ONLY:-0} == 0 ]]; then
    for evr in 1.9.0-1.2 1.10.0-2.1 1.8.0-2.1; do
        printf '<solvable status="other-version" name="apptainer" kind="package" edition="%s" arch="x86_64" repository="Updates &amp; Pool"/>\n' "$evr"
    done
fi
echo '</solvable-list></search-result></stream>'
EOF
chmod +x "$bin/zypper"
PATH=$bin package_inventory > "$temp/suse"
grep -Fq 'latest_visible_rpm=apptainer evr=1.10.0-2.1 arch=x86_64 repo=Updates & Pool' "$temp/suse"
if PATH=$bin INSTALLED_ONLY=1 package_inventory > "$temp/nooffer" 2>&1; then die "System-only package counted as an offer"; fi
if PATH=$bin package_inventory --refresh > "$temp/norefresh" 2>&1; then die "SUSE refresh requested"; fi
if PATH=$bin package_inventory --bogus > "$temp/bad" 2>&1; then die "Bad option accepted"; fi
echo 'PASS native RPM inventory, repository visibility and candidate selection'

WORK=$temp
# Stop both installed commands at the RPM ownership query. No fixture CLI
# should run and a changed reference must fail before the query.
(
    PATH=$bin:$PATH
    export IMAGE=$temp/test.sif IMAGE_MANIFEST=$temp/test.sha256
    cp "$bin/apptainer" "$temp/site"
    cp "$bin/apptainer" "$temp/other"
    ln -s "$temp/site" "$temp/reference"
    rpm() {
        [[ $1 == -qf ]] || die "Unexpected RPM operation"
        printf 'queried %s\n' "$4" >&2
        return 1
    }
    assert_selection() {
        local expected=$1 choice=$2 pin=$3 mode
        for mode in metadata runtime; do
            if (
                if [[ $mode == metadata ]]; then rpm_fips installed; else installed_test; fi
            ) > "$temp/selection" 2>&1; then die "Unexpected $mode success"; fi
            grep -Fq "package_cli=installed path=$expected selected_by=$choice reference_pin=$pin sha256=$(digest "$expected")" "$temp/selection"
            if [[ $pin == mismatch ]]; then
                if grep -q '^queried ' "$temp/selection"; then die "Changed reference reached RPM"; fi
            else
                grep -Fxq "queried $expected" "$temp/selection"
            fi
        done
    }
    assert_selection "$bin/apptainer" PATH absent
    SYSTEM_APPTAINER=$temp/reference
    assert_selection "$temp/site" SYSTEM_APPTAINER absent
    printf '%s  %s\n' "$(digest "$temp/site")" "$temp/site" > "$WORK/system.sha256"
    assert_selection "$temp/site" SYSTEM_APPTAINER matched
    SYSTEM_APPTAINER='' assert_selection "$bin/apptainer" PATH mismatch
    SYSTEM_APPTAINER=$temp/other assert_selection "$temp/other" SYSTEM_APPTAINER mismatch
    RPM_APPTAINER=$temp/other assert_selection "$temp/other" RPM_APPTAINER separate-evaluation
    RPM_APPTAINER=$temp/reference assert_selection "$temp/site" RPM_APPTAINER matched
    echo changed >> "$temp/site"
    assert_selection "$temp/site" SYSTEM_APPTAINER mismatch
    RPM_APPTAINER=$temp/reference assert_selection "$temp/site" RPM_APPTAINER mismatch
)
echo 'PASS installed RPM selection, reference pin and explicit candidate'

top=$WORK/rpm.abcdefgh
fixture_rpm=$top/RPMS/x86_64/apptainer-site-fixture.rpm
mkdir -p "${fixture_rpm%/*}"
echo fixture > "$fixture_rpm"
sha=$(digest "$fixture_rpm")
printf '%s  %s\n' "$sha" "$fixture_rpm" > "$top/packages.sha256"
rpm() {
    case "$*" in
        "-K $fixture_rpm") return 0 ;;
        "-qp --qf %{NAME} $fixture_rpm") echo apptainer-site ;;
        "-qp --qf %{ARCH} $fixture_rpm") uname -m ;;
        "-qp --qf planned_package="*) echo planned_package=test ;;
        "-U --test $fixture_rpm") echo dry-run >> "$WORK/transactions"; return "${RPM_RESULT:-0}" ;;
        *) die "Unexpected RPM operation" ;;
    esac
}
rpm_plan >/dev/null
if RPM_RESULT=1 rpm_plan "$fixture_rpm" "$sha" >/dev/null 2>&1; then die "Missing dependency ignored"; fi
echo changed >> "$fixture_rpm"
if rpm_plan >/dev/null 2>&1; then die "Changed RPM accepted"; fi
[[ $(wc -l < "$WORK/transactions") == 2 ]]
echo 'PASS dry-run only and RPM digest checks'
