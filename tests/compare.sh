#!/usr/bin/env bash
# Verify classification and failure propagation without a running Apptainer.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/compare.sh
die() { echo "$*" >&2; exit 1; }
comparison=$(mktemp -d)
trap 'rm -rf -- "$comparison"' EXIT
summary=$comparison/summary.md
failed=0
total=0
APP=/mock/user
SYSTEM_BIN=/mock/system
fail_on() {
    if [[ $APP == "$1" ]]; then false; fi
    echo "An earlier failure must terminate this probe."
}
pair first true
pair gap fail_on /mock/user
pair reference fail_on /mock/system
pair both false
pair last true
[[ $APP == /mock/user && $total == 5 && $failed == 3 ]]
grep -Fq '| gap | PASS | FAIL | GAP |' "$summary"
grep -Fq '| reference | FAIL | PASS | Reference failed |' "$summary"
grep -Fq '| both | FAIL | FAIL | Both failed |' "$summary"
grep -Fq '| last | PASS | PASS | MATCH |' "$summary"

# The help parser only visits the documented command tree.
fake_help() {
    case "$*" in
        help) printf 'Options:\n  -v, --verbose  extra output\nAvailable Commands:\n  exec   Run\n  cache   Manage\n\nExamples:\n  x\n' ;;
        'help exec') printf 'Options:\n  -B, --bind strings\n      --cleanenv[=true]\n' ;;
        'help cache') printf 'Available Commands:\n  list   Show\n\n' ;;
        'help cache list') printf 'Options:\n      --all  show all\n' ;;
        *) return 1 ;;
    esac
}
APP=fake_help collect_help > "$comparison/help"
grep -Fxq 'command cache list' "$comparison/help"
grep -Fxq 'option cache list --all' "$comparison/help"
grep -Fxq 'option exec --bind' "$comparison/help"
grep -Fxq 'option exec --cleanenv' "$comparison/help"
grep -Fxq 'option global --verbose' "$comparison/help"

# Only inspect the workload script during verification. Its execution
# belongs inside the two runtimes during the comparison.
source scripts/release.sh
SITE_CASES=$comparison/cases
printf 'abc' > "$comparison/fixture.sif"
printf 'exit 55\n' > "$comparison/assert.sh"
sha=$(digest "$comparison/fixture.sif")
row="math|$sha|$comparison/fixture.sif|$comparison/assert.sh|nv"
printf '%s\n' "$row" > "$SITE_CASES"
site_cases verify
[[ ! -d $comparison/case-math ]]
printf '%s\n' "$row" >> "$SITE_CASES"
if (site_cases verify) >/dev/null 2>&1; then die "Duplicate test label accepted"; fi
printf '%s\n' "$row" > "$SITE_CASES"
printf 'changed' >> "$comparison/fixture.sif"
if (site_cases verify) >/dev/null 2>&1; then die "Changed image accepted"; fi

if [[ $(uname -s) == Linux ]]; then
    WORK=$comparison
    PREFIX=$WORK/install
    mkdir "$PREFIX"
    APP=$PREFIX/me
    cp /bin/true "$APP"
    ln -s "$APP" "$WORK/alias"
    if (SYSTEM_APPTAINER=$WORK/alias resolve_system) 2>/dev/null; then die "Self-comparison accepted"; fi
    SYSTEM_APPTAINER=$WORK/system
    cp /bin/true "$SYSTEM_APPTAINER"
    sha256sum "$SYSTEM_APPTAINER" > "$WORK/system.sha256"
    check_system
    printf x >> "$SYSTEM_APPTAINER"
    if (check_system) 2>/dev/null; then die "Changed reference accepted"; fi

    # A login check must only exercise the two existing runtimes and image.
    cp /bin/true "$SYSTEM_APPTAINER"
    IMAGE=$WORK/existing.sif
    REQUIRE_HOST_FIPS=1
    verify_install() { :; }
    verify_image() { [[ $IMAGE == "$WORK/existing.sif" ]]; }
    container_test() {
        [[ $* == smoke ]] || die "Unexpected workload"
        printf '%s %s\n' "$runtime_role" "$APP" >> "$WORK/ran"
        echo 'Writable bind round trip passed'
    }
    if (login_check) >/dev/null 2>&1; then die "Missing SIF accepted"; fi
    [[ ! -e $WORK/ran && ! -e $IMAGE ]]
    touch "$IMAGE"
    login_check > "$WORK/login.out"
    printf 'system %s\nuser %s\n' "$SYSTEM_APPTAINER" "$APP" > "$WORK/expected"
    cmp "$WORK/expected" "$WORK/ran"
    grep -Fq '| userns-rw-bind | PASS | PASS | MATCH |' "$WORK/login.out"
fi
echo "PASS comparison tests"
