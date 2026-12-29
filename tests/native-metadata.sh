#!/usr/bin/env bash
# shellcheck disable=SC1091
# Exercise the native rebuild's metadata gates without Go or Apptainer.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/release.sh
source scripts/build.sh
source discovery/native.sh
die() { echo "$*" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
APP=$tmp/apptainer
STARTER=$tmp/starter
probe=$tmp/fips-check
touch "$APP" "$STARTER" "$probe"
go_release='go1.26.10 (Red Hat 1.26.10-1.el9_8)'
fixture_tags=seccomp,linux,no_openssl
fixture_mode=auto
fixture_module=v1.0.0-c2097c7c
fixture_experiment=strictfipsruntime
go() {
    [[ $# == 3 && $1 == version && $2 == -m ]] || die "Unexpected Go invocation"
    printf '%s: %s X:strictfipsruntime\n' "$3" "$go_release"
    printf '\tbuild\t%s\n' "-tags=$fixture_tags" "GOFIPS140=$fixture_module" \
        "DefaultGODEBUG=fips140=$fixture_mode,panicnil=1" "GOEXPERIMENT=$fixture_experiment" \
        GOOS=linux CGO_ENABLED=1
}
reject() {
    if (native_metadata "$1") > "$tmp/log" 2>&1; then die "Accepted invalid metadata for $1"; fi
    grep -Fq "$2" "$tmp/log" || { cat "$tmp/log" >&2; die "Expected rejection for $2"; }
}

native_metadata "$APP" >/dev/null
native_metadata "$STARTER" >/dev/null
fixture_tags=no_openssl native_metadata "$probe" >/dev/null
fixture_tags=no_openssl reject "$STARTER" 'Missing seccomp'
fixture_tags=no_openssl reject "$APP" 'Missing seccomp'
fixture_tags=seccomp reject "$APP" 'Missing no_openssl'
fixture_mode=on reject "$probe" 'host-auto'
fixture_experiment=nostrictfipsruntime reject "$STARTER" 'Missing strictfipsruntime'
fixture_module=off reject "$APP" 'Unexpected Go crypto module'
printf 'vendor/github.com/golang-fips/openssl/v2.Init\n' > "$STARTER"
reject "$STARTER" 'OpenSSL initialization'
echo 'PASS synthetic Red Hat native Go metadata, crypto and seccomp gates'
