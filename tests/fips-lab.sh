#!/usr/bin/env bash
# Rehearsal for a disposable, disconnected EL lab. Never writes site evidence.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
ROOT=$PWD
source scripts/release.sh
source scripts/build.sh
source scripts/rpm.sh
die() { echo "ERROR $*" >&2; exit 1; }
[[ $UID != 0 && $EUID == "$UID" && $(uname -s) == Linux ]] || die "Use an ordinary Linux lab account."
[[ ${1:-} == --disposable-lab && $# == 1 ]] || die "See RPM-FIPS.md for this optional lab-only test."
[[ ! -r /proc/sys/crypto/fips_enabled || $(cat /proc/sys/crypto/fips_enabled) == 0 ]] ||
    die "Use the normal host-gated tests on a FIPS host."
[[ -z ${GOLANG_NATIVE_HOSTFIPS_OVERRIDE+x}${OPENSSL_FORCE_FIPS_MODE+x}${GOLANG_FIPS+x}${GODEBUG:-} ]] ||
    die "Start with a clean lab environment."
echo "LAB ONLY. This simulates vendor host detection in selected child processes. No site qualification."
WORK=$(mktemp -d)
lab_cleanup() {
    # Go's module cache creates read-only directories under this disposable path.
    if [[ -d $WORK/gopath ]]; then chmod -R u+w -- "$WORK/gopath"; fi
    rm -rf -- "$WORK"
}
trap lab_cleanup EXIT
export GOMODCACHE=$WORK/gopath/pkg/mod
export USE_STAGED_GO=0
prepare_go
[[ $go_backend == redhat-native-auto ]] || die "Use a Red Hat Go 1.27 lab toolchain."
RPM_APPTAINER=$(type -P apptainer)
[[ $(rpm -qf --qf '%{NAME}' "$RPM_APPTAINER") == apptainer ]] || die "Use the approved distribution package."
rpm -V --noscripts apptainer || die "Check the installed package."
rpm_fips installed
metadata=$(go version -m "$RPM_APPTAINER")
[[ ${metadata%%$'\n'*} == *": $go_release "* ]] || die "Use the same compiler patch as the installed package for this rehearsal."
go build -trimpath -buildmode=pie -o "$WORK/probe" "$ROOT/src/fips.go"
check_metadata "$WORK/probe"
if "$WORK/probe" > "$WORK/initial"; then die "Expected the automatic probe to start inactive in this lab."; fi
cat "$WORK/initial"
grep -q '^go_fips_enabled=false module=v1.0.0 ' "$WORK/initial" || die "Unrecognized initial state."
echo "Vendor simulation follows"
GOLANG_NATIVE_HOSTFIPS_OVERRIDE=1 "$WORK/probe"
GOLANG_NATIVE_HOSTFIPS_OVERRIDE=1 "$RPM_APPTAINER" version
[[ $(GOLANG_NATIVE_HOSTFIPS_OVERRIDE=1 "$RPM_APPTAINER" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] ||
    die "Unexpected install mode."
echo "LAB ONLY. Probe activated and the RPM CLI started. Actual CLI provider use, starter execution and host approval remain untested."
