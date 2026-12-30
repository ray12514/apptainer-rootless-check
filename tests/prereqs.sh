#!/usr/bin/env bash
# Offline fixtures. Only the tiny C check uses a real compiler on GNU/Linux.
# shellcheck disable=SC1091,SC2034
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
ROOT=$PWD
source scripts/release.sh
source scripts/build.sh
source discovery/prereqs.sh
die() { echo "STOP $*" >&2; exit 1; }
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
tools=$WORK/tools
mkdir "$tools" "$WORK/preferred" "$WORK/alternate"
unset CGO_ENABLED GOOS GOARCH GOROOT GOEXPERIMENT JOBS FLEET_GCC FLEET_GCC_MIN
unset SLURM_JOB_ID PBS_JOBID
native=$(type -P gcc || :)
system_path=$PATH
for cmd in cat true cp chmod mkdir mktemp rmdir rm ln make tar gzip awk sed grep install; do
    ln -s "$(type -P "$cmd")" "$tools/$cmd"
done
ln -s "$(type -P true)" "$tools/sha256sum"
ln -s "$(type -P false)" "$tools/pkg-config"
cat > "$WORK/gcc-13" <<'SH'
#!/bin/bash
set -eu
[[ $1 == -x && $2 == c && $3 == - && $4 == -o && $5 == "$TMPDIR/exec-test" ]]
src=$(cat)
[[ $src == *linux/capability.h* && $src == *linux/magic.h* && $src == *'int main('* ]] || exit 2
[[ ${BAD_GCC:-} != compile ]] || exit 3
printf '#!/bin/bash\necho 13.10.1\n' > "$5"
if [[ ${BAD_GCC:-} != run ]]; then chmod +x "$5"; fi
SH
cat > "$WORK/fake-go" <<'SH'
#!/bin/bash
set -eu
[[ $GOTOOLCHAIN == local && $GOPROXY == off && $GOWORK == off ]]
case $* in
    version) echo "go version $TEST_GO linux/amd64" ;;
    'env GOVERSION') echo "$TEST_GO" ;;
    'env GOOS') echo linux ;;
    'env GOARCH') echo "${TEST_GOARCH:-amd64}" ;;
    'env CGO_ENABLED') echo "${TEST_CGO:-1}" ;;
    'env -json '*) echo '{}' ;;
    *) exit 3 ;;
esac
SH
chmod +x "$WORK/gcc-13" "$WORK/fake-go"
ln -s "$WORK/gcc-13" "$tools/gcc"

# Exercise an actual failed execution, without changing the host's mount flags.
cp() {
    command cp "$@"
    if [[ $2 == "$WORK/preferred/"* ]]; then chmod -x "$2"; fi
}
uname() {
    if [[ $1 == -m ]]; then echo "${MACHINE:-x86_64}"; else echo Linux; fi
}
probe() {
    local expected=$1 staged=$2
    session=$(mktemp -d "$WORK/fleet.XXXXXXXX")
    PATH=$tools
    USE_STAGED_GO=${FORCE:-0}
    CC=unused
    fleet_prereqs > "$session/log" 2>&1
    if [[ $FLEET_BUILD_REASON != "$expected" || $USE_STAGED_GO != "$staged" ]]; then
        cat "$session/log"
        die "Expected $expected and USE_STAGED_GO=$staged"
    fi
    if [[ $expected == ok ]]; then
        [[ $FLEET_BUILD_READY == 1 && $PATH == "$session/bin:$tools" ]]
        [[ $CC -ef $WORK/gcc-13 && $CC -ef "$session/bin/cc" && $CC -ef "$session/bin/gcc" ]]
    else
        [[ $FLEET_BUILD_READY == 0 ]]
    fi
    PATH=$system_path
}
BUILD_TMPDIR=$WORK/preferred
WORKDIR=$WORK/alternate
probe ok 1
[[ $BUILD_TMPDIR == "$WORKDIR" ]]
grep -q 'scratch_rejected=' "$session/log"
grep -q 'libseccomp_plan=private-build' "$session/log"
BUILD_TMPDIR=$WORK/preferred
unset WORKDIR
ln -s "$WORK/fake-go" "$tools/go"
export TEST_GO='go1.26.10 (Red Hat fixture)'
FLEET_GCC=$WORK/gcc-13
FLEET_GCC_MIN=13.9
probe ok 0
[[ $BUILD_TMPDIR == "$session" && $CC == "$FLEET_GCC" ]]
grep -q 'checking_fips_backend=redhat-openssl' "$session/log"
TEST_GO='go1.27.4 (Red Hat fixture)' probe ok 0
grep -q 'checking_fips_backend=redhat-native-auto' "$session/log"
TEST_GO='go1.28.0 (Red Hat fixture)' probe ok 1
TEST_GO=go1.26.9 probe ok 1
TEST_GO=go1.26.10 probe ok 0
TEST_CGO=0 probe ok 1
FORCE=1 probe ok 1
CGO_ENABLED=0 probe go-settings 0
MACHINE=aarch64 TEST_GOARCH=arm64 probe ok 0
MACHINE=aarch64 TEST_GO=go1.26.8 probe go-architecture 0
FLEET_GCC_MIN=13.10.1 probe ok 0
FLEET_GCC_MIN=13.10.2 probe gcc-version 0
FLEET_GCC_MIN=14 probe gcc-version 0
FLEET_GCC_MIN=bogus probe gcc-version 0
FLEET_GCC=relative probe gcc 0
FLEET_GCC=$WORK/missing probe gcc 0
BAD_GCC=compile probe gcc-probe 0
BAD_GCC=run probe gcc-probe 0
mv "$tools/make" "$WORK/hidden-make"
probe build-tools 0
if [[ $(command uname -s) == Linux && -x $native && -r /usr/include/linux/capability.h &&
      -r /usr/include/linux/magic.h ]] && "$native" --version | grep -qi 'free software foundation'; then
    session=$(mktemp -d "$WORK/fleet.XXXXXXXX")
    FLEET_GCC=$native FLEET_GCC_MIN=1 FLEET_BUILD_READY=1
    fleet_gcc
    [[ $FLEET_BUILD_READY == 1 ]]
fi
[[ -z $(find "$WORK" -name 'apptainer-tmp.*' -print) ]]
echo 'PASS scratch fallback, GCC selection, header and linker checks, local Go and staging plans'
