# shellcheck shell=bash
# The fleet driver sources scripts/{release,build}.sh and creates a private session.
# shellcheck disable=SC2154

fleet_block_build() {
    printf 'build_prerequisite=blocked reason=%s\n' "$1"
    if [[ $FLEET_BUILD_READY == 1 ]]; then FLEET_BUILD_REASON=$1; fi
    FLEET_BUILD_READY=0
}

fleet_scratch() {
    local candidate previous='' picked=''
    # Test the installation filesystem even when the compiler uses other scratch.
    # Each subshell owns prepare_build_tmp's EXIT cleanup and temporary environment.
    if ( BUILD_TMPDIR=$session prepare_build_tmp ) >/dev/null 2>&1; then
        echo 'session_exec=ok'
        picked=$session
    else
        echo 'session_exec=failed'
        fleet_block_build scratch
    fi
    for candidate in "${BUILD_TMPDIR:-}" "${WORKDIR:-}"; do
        [[ -n $candidate && $candidate != "$previous" ]] || continue
        previous=$candidate
        if [[ $candidate == "$session" && -n $picked ]]; then break; fi
        if ( BUILD_TMPDIR=$candidate prepare_build_tmp ) >/dev/null 2>&1; then
            picked=$candidate
            break
        fi
        printf 'scratch_rejected=%s\n' "$candidate"
    done
    export BUILD_TMPDIR=${picked:-$session}
    printf 'selected_build_tmpdir=%s\n' "$BUILD_TMPDIR"
}

fleet_gcc_floor() {
    local -a have want
    local i a b
    [[ $1 =~ ^[0-9]{1,4}(\.[0-9]{1,4}){2}$ && $2 =~ ^[0-9]{1,4}(\.[0-9]{1,4}){0,2}$ ]] || return 1
    IFS=. read -r -a have <<< "$1"
    IFS=. read -r -a want <<< "$2"
    for i in 0 1 2; do
        a=$((10#${have[i]}))
        b=$((10#${want[i]:-0}))
        if (( a != b )); then (( a > b )); return; fi
    done
    return 0
}

fleet_gcc_test() (
    prepare_build_tmp >&2
    rm -f -- "$stage_tmp/exec-test" || exit 1
    "$1" -x c - -o "$stage_tmp/exec-test" <<'C' || exit 1
#include <linux/capability.h>
#include <linux/magic.h>
#include <stdio.h>
#if !defined(__GNUC__) || defined(__clang__) || defined(__INTEL_COMPILER) || defined(__NVCOMPILER)
#error Select GNU GCC
#endif
int main(void) {
    printf("%d.%d.%d\n", __GNUC__, __GNUC_MINOR__, __GNUC_PATCHLEVEL__);
    return 0;
}
C
    "$stage_tmp/exec-test"
)

fleet_gcc() {
    local compiler=${FLEET_GCC:-$(type -P gcc || :)} bin=$session/bin version
    printf 'selected_gcc=%s gcc_minimum=%s\n' "${compiler:-absent}" "${FLEET_GCC_MIN:-none}"
    if [[ ! $compiler =~ ^/[a-zA-Z0-9_./+-]+$ || ! -f $compiler || ! -x $compiler ]]; then
        fleet_block_build gcc
        return
    fi
    # mconfig searches cc before gcc. Point both and cgo at the tested compiler.
    if ! (mkdir "$bin" && ln -s "$compiler" "$bin/gcc" && ln -s "$compiler" "$bin/cc"); then
        fleet_block_build gcc
    elif ! version=$(fleet_gcc_test "$bin/gcc") || [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        fleet_block_build gcc-probe
    else
        printf 'gcc_version=%s compile_link_run=ok linux_headers=ok\n' "$version"
        if ! fleet_gcc_floor "$version" "${FLEET_GCC_MIN:-0}"; then
            fleet_block_build gcc-version
        else
            export CC=$compiler PATH=$bin:$PATH
        fi
    fi
}

fleet_go() {
    local machine target reason=selected
    machine=$(uname -m)
    case $machine in
        x86_64) target=amd64 ;;
        aarch64) target=arm64 ;;
        *) target=$machine ;;
    esac
    if [[ ! ${USE_STAGED_GO:-0} =~ ^[01]$ || ${GOOS:-linux} != linux ||
          ${GOARCH:-$target} != "$target" || ${CGO_ENABLED:-1} != 1 ]]; then
        fleet_block_build go-settings
        return
    fi
    # Inspect only metadata on PATH. Never stage, build or run a FIPS probe here.
    if [[ ${USE_STAGED_GO:-0} == 0 ]]; then
        if ! type -P go >/dev/null; then reason=missing
        elif ( export WORK=$session GOTOOLCHAIN=local GOPROXY=off GOWORK=off
               prepare_go
               [[ $(go env GOOS) == linux && $(go env GOARCH) == "$target" ]] ); then
            export USE_STAGED_GO=0
            echo 'selected_go=system'
            return
        else reason=unsupported
        fi
    fi
    if [[ $machine == x86_64 && $(uname -s) == Linux ]]; then
        export USE_STAGED_GO=1
        printf 'selected_go=staged reason=%s archive=%s\n' "$reason" "$GO_ARCHIVE"
    else
        printf 'staged_go=unsupported machine=%s\n' "$machine"
        fleet_block_build go-architecture
    fi
}

fleet_prereqs() {
    local cmd
    FLEET_BUILD_READY=1
    FLEET_BUILD_REASON=ok
    fleet_scratch
    for cmd in make pkg-config tar gzip sha256sum awk sed grep install; do
        if ! type -P "$cmd"; then
            printf 'missing_tool=%s\n' "$cmd"
            fleet_block_build build-tools
        fi
    done
    if pkg-config --atleast-version=2.3.1 libseccomp 2>/dev/null; then
        echo 'libseccomp_plan=system-metadata'
    else
        echo 'libseccomp_plan=private-build'
    fi
    fleet_gcc
    fleet_go
    printf 'fleet_build_ready=%s reason=%s\n' "$FLEET_BUILD_READY" "$FLEET_BUILD_REASON"
}
