#!/usr/bin/env bash
# Isolate the runner from the host RPM database, FUSE and real containers.
set -euo pipefail
umask 077
[[ $UID != 0 && $(uname -s) == Linux ]] || { echo "Run under a regular Linux account."; exit 1; }
cd "$(dirname "$0")/.."
ROOT=$(mktemp -d)
trap 'rm -rf -- "$ROOT"' EXIT
mkdir "$ROOT"/{scripts,discovery,bin,work}
cp scripts/{release,build,compare,runtime,rpm}.sh "$ROOT/scripts/"
cp discovery/{rpm,native,lane}.sh "$ROOT/discovery/"
cd "$ROOT"
export ROOT PATH=$ROOT/bin:$PATH WORK=$ROOT/work REQUIRE_HOST_FIPS=1 BUILD_TMPDIR=$ROOT
unset FLEET_GO_READER USE_STAGED_GO
session=$WORK/session
mkdir -p "$session"/{system,rpm,build}
export SYSTEM_APPTAINER=$ROOT/site/bin/apptainer FLEET_BUILD_WORK=$session/source
export FLEET_IMAGE=$session/plain.sif FLEET_IMAGE_KIND=plain FLEET_IMAGE_SHA256=''
export FLEET_RPM=local FLEET_RPM_PATH=$ROOT/files.rpm
echo fixture > "$FLEET_RPM_PATH"
FLEET_RPM_SHA256=$(sha256sum "$FLEET_RPM_PATH" | cut -d' ' -f1)
export FLEET_RPM_SHA256
cat >> scripts/build.sh <<'MOCK'
host_policy() { [[ ${FIX:-} != policy ]]; }
MOCK
cat >> scripts/runtime.sh <<'MOCK'
runtime_checks() { :; }
populate_rootfs() { :; }
build_sif() {
    [[ ${FIX:-} != no-builder ]]
    if [[ $runtime_role == system ]]; then
        [[ $(type -P mksquashfs) == "$("$APP" buildcfg LIBEXECDIR)/apptainer/bin/mksquashfs" ]]
    fi
    echo image > "$3"
}
container_test() {
    [[ $1 == smoke && $2 == 0 && $3 == "$(digest "$IMAGE")" ]]
    verify_image "$3"
    case $role in
        system) [[ $APP == "$SYSTEM_APPTAINER" && $runtime_role == system ]] ;;
        build) [[ $WORK == "$FLEET_BUILD_WORK" && $runtime_role == user ]] ;;
        rpm) [[ $APP == "$lane/prefix/bin/apptainer" && $runtime_role == system ]] ;;
    esac
    case $FLEET_IMAGE_KIND in
        external) [[ $SIF == "$IMAGE" ]] ;;
        openssl) [[ $PROOF_OPENSSL == 1 && -z $SIF ]] ;;
        plain) [[ $PROOF_OPENSSL == 0 && -z $SIF ]] ;;
    esac
    if [[ $runtime_role == system && ${OVERLAY_MODE:-auto} == driver ]]; then
        [[ $stage_name == rpm-test && $RPM_OVERLAY_MODE == driver ]]
    else
        [[ -z ${RPM_OVERLAY_MODE:-} ]]
    fi
    [[ ${FIX:-} != fail ]]
}
MOCK
cat > bin/rpm <<'MOCK'
#!/bin/bash
[[ $1 == -qf ]] || exit 9
echo apptainer-0:1.6.1-1.el9.x86_64
MOCK
cat > bin/go <<'MOCK'
#!/bin/bash
[[ ${FIX:-} != no-go ]] || exit 1
printf '%s: go1.26.10 (Red Hat 1.26.10-1.el9_8) X:strictfipsruntime\n' "$3"
printf '\tbuild\t%s\n' -tags=seccomp,no_openssl GOOS=linux CGO_ENABLED=1 GOFIPS140=v1.0.0 \
    DefaultGODEBUG=fips140=auto GOEXPERIMENT=strictfipsruntime
MOCK
printf '#!/bin/bash\necho "GNU cpio fixture"\n' > bin/cpio
cp bin/cpio bin/rpm2cpio
chmod +x bin/*
cat > template <<'MOCK'
#!/bin/bash
prefix=${0%/bin/apptainer}
case "$*" in
    version|"buildcfg PACKAGE_VERSION") echo 1.6.1 ;;
    "buildcfg APPTAINER_SUID_INSTALL") echo "${MOCK_SUID:-0}" ;;
    "buildcfg LIBEXECDIR") echo "$prefix/libexec" ;;
    "buildcfg APPTAINER_CONF_FILE") echo "$prefix/etc/apptainer/apptainer.conf" ;;
    "buildcfg SESSIONDIR") echo "$prefix/var/session" ;;
    "sif list "*|buildcfg) echo ready ;;
    *) exit 9 ;;
esac
MOCK
chmod 700 template
mkdir -p "$ROOT/site/bin" "$ROOT/site/libexec/apptainer/bin"
cp template "$SYSTEM_APPTAINER"
echo starter > site/libexec/apptainer/bin/starter
chmod 700 site/libexec/apptainer/bin/starter
cp template site/libexec/apptainer/bin/mksquashfs
cat >> discovery/rpm.sh <<'MOCK'
check_signature() { [[ ${FIX:-} != unsigned ]]; }
inspect_payload() {
    fact candidate_nevra apptainer-0:1.6.1-1.el9.x86_64
    echo 1.6.1 > "$attempt/version"
    (cd "$ROOT/site" && sha256sum ./bin/apptainer ./libexec/apptainer/bin/{starter,mksquashfs} ./etc/apptainer/apptainer.conf) > "$attempt/payload.sha256"
}
extract_payload() { cp -R "$ROOT/site" "$prefix"; }
MOCK
mkdir -p site/etc/apptainer "$FLEET_BUILD_WORK"
touch site/etc/apptainer/apptainer.conf
cp -R site "$FLEET_BUILD_WORK/install"
touch "$FLEET_BUILD_WORK/fips-check"
sha256sum "$FLEET_BUILD_WORK/install"/{bin/apptainer,libexec/apptainer/bin/starter} "$FLEET_BUILD_WORK/fips-check" > "$FLEET_BUILD_WORK/installation.sha256"
run() {
    local role=$1 expect=$2 reason=$3 rc=0
    receipt=$session/$role/lane.tsv
    FIX=${4:-} bash discovery/lane.sh "$role" "$session" > runner.log 2>&1 || rc=$?
    if [[ $expect == PASS && $rc != 0 || $expect != PASS && $rc == 0 ]] ||
       ! grep -Fxq $'result\t'"$expect" "$receipt" || ! grep -Fxq $'reason\t'"$reason" "$receipt"; then
        cat runner.log "$receipt"
        exit 1
    fi
    if grep -Fq "$ROOT" "$receipt"; then exit 1; fi
}
SYSTEM_APPTAINER=$ROOT/missing run system BLOCKED runtime-selection
run system BLOCKED host-policy policy
run system BLOCKED image-creation no-builder
[[ ! -e $FLEET_IMAGE ]]
FLEET_RPM=none run rpm BLOCKED rpm-source
run rpm BLOCKED rpm-signature unsigned
run rpm PASS ok
grep -Fxq $'overlay\tdefault' "$receipt"
grep -Fxq $'rpm_nevra\tapptainer-0:1.6.1-1.el9.x86_64' "$receipt"
grep -Fxq $'provider\tredhat-native-auto' "$receipt"
sha256sum --quiet -c "$FLEET_IMAGE.sha256"
mv "$FLEET_RPM_PATH" offline.rpm
RPM_OVERLAY_MODE=driver run rpm PASS ok
MOCK_SUID=1 OVERLAY_MODE=driver run system BLOCKED overlay-selection
for runtime in rpm system build; do
    OVERLAY_MODE=driver run "$runtime" PASS ok
    grep -Fxq $'overlay\tdriver' "$receipt"
done
run system PASS ok no-go
grep -Fxq $'provider\tunknown' "$receipt"
mkdir -p "$FLEET_BUILD_WORK/toolchain/bin"
sed '/!= no-go/d' bin/go > "$FLEET_BUILD_WORK/toolchain/bin/go"
chmod 700 "$FLEET_BUILD_WORK/toolchain/bin/go"
for runtime in system rpm build; do
    FLEET_GO_READER=$FLEET_BUILD_WORK/toolchain run "$runtime" PASS ok no-go
    grep -Fxq $'provider\tredhat-native-auto' "$receipt"
done
run build FAIL smoke fail
FLEET_IMAGE_SHA256=$(cut -d' ' -f1 "$FLEET_IMAGE.sha256")
FLEET_IMAGE_KIND=external run build PASS ok
FLEET_IMAGE_KIND=openssl run system PASS ok
echo changed >> "$session/rpm/prefix/bin/apptainer"
run rpm BLOCKED rpm-payload
echo changed >> "$FLEET_IMAGE"
run build BLOCKED image-checksum
echo "PASS isolated runtime receipts, image handoff, metadata, cache checks and failures"
