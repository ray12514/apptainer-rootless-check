#!/usr/bin/env bash
# Optional offline lab comparison. Pass absolute paths to trusted Apptainer
# CLIs. Use a CPU-limited environment for older builders. No starter required.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
die() { echo "$*" >&2; exit 1; }
(( EUID != 0 && $# )) || die "Run as a normal user with one or more absolute CLI paths."
source scripts/runtime.sh
source scripts/workloads.sh
lab=$(mktemp -d)
echo "Builder evidence $lab"
mkdir -p "$lab/rootfs"/{bin,etc,tmp}
echo "directory and tar marker" > "$lab/rootfs/marker"
tar -C "$lab/rootfs" -czf "$lab/inputs.tar.gz" marker
sha256sum "$lab/rootfs/marker" "$lab/inputs.tar.gz"

# Called by name in the comparison loop.
# shellcheck disable=SC2329
directory_test() {
    local dest=$comparison/directory.sif part
    build_sif --disable-cache --notest "$dest" "$lab/rootfs"
    "$APP" sif list "$dest" | tee "$comparison/list"
    part=$(awk '/FS [(]Squashfs/ {print $1}' "$comparison/list")
    [[ $part =~ ^[0-9]+$ ]] || die "Expected one SquashFS descriptor."
    "$APP" sif dump "$part" "$dest" > "$comparison/image.sqfs"
    unsquashfs -processors 1 -d "$comparison/out" "$comparison/image.sqfs" marker
    cmp "$comparison/marker" "$comparison/out/marker"
}
failed=0
# Used by data_feature in scripts/workloads.sh.
# shellcheck disable=SC2034
runtime_role=user
for APP in "$@"; do
    [[ $APP == /* && -x $APP ]] || die "Invalid CLI path."
    version=$("$APP" version)
    sha256sum "$APP"
    comparison=$(mktemp -d "$lab/cli.XXXXXXXX")
    cp "$lab/rootfs/marker" "$lab/inputs.tar.gz" "$comparison"
    for test_case in directory_test data_feature; do
        log=$comparison/$test_case.log
        set +e
        (set -e; "$test_case") > "$log" 2>&1
        rc=$?
        set -e
        if (( rc )); then failed=1; fi
        echo "version=$version test=$test_case exit=$rc log=$log"
    done
done
exit "$failed"
