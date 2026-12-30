#!/usr/bin/env bash
# One isolated runtime in a fresh-machine trial. The driver loaded site.local.sh.
# shellcheck disable=SC1091,SC2034
set -euo pipefail
umask 077
exec 2>&1
die() { printf 'STOP %s\n' "$*"; exit 1; }
role=${1:-}
session=${2:-}
lane=$session/$role
private_dir() {
    [[ $1 == /* && -d $1 && ! -L $1 && -O $1 && $(stat -c %a "$1") =~ ^[02]?700$ ]]
}
[[ $# == 2 && $role =~ ^(system|rpm|build)$ && $EUID != 0 && $EUID == "$UID" ]] ||
    die "Run one lane as an ordinary account."
if ! private_dir "$session" || ! private_dir "$lane"; then die "Expected a private session and lane."; fi

result=BLOCKED reason=setup
version=unknown cli_sha=unknown starter_sha=unknown compiler=unknown provider=unknown
rpm_source=unknown rpm_sha=unknown rpm_nevra=unknown image_sha=unknown suid=unknown
overlay=default
if [[ ${OVERLAY_MODE:-auto} == driver ]]; then overlay=driver; fi
unset RPM_OVERLAY_MODE
record_lane() {
    local rc=$? tmp
    trap - EXIT
    tmp=$(mktemp "$lane/receipt.XXXXXXXX")
    {
        printf 'version\t%s\nsha256\t%s\nstarter_sha256\t%s\n' "$version" "$cli_sha" "$starter_sha"
        printf 'go\t%s\nprovider\t%s\nsuid\t%s\n' "$compiler" "$provider" "$suid"
        printf 'rpm_source\t%s\nrpm_nevra\t%s\nrpm_sha256\t%s\n' "$rpm_source" "$rpm_nevra" "$rpm_sha"
        printf 'sif_sha256\t%s\noverlay\t%s\n' "$image_sha" "$overlay"
        printf 'result\t%s\nreason\t%s\n' "$result" "$reason"
    } > "$tmp"
    mv -T "$tmp" "$lane/lane.tsv"
    printf 'lane=%s result=%s reason=%s\n' "$role" "$result" "$reason"
    exit "$rc"
}
trap record_lane EXIT
cd "$ROOT"
export LC_ALL=C GOTOOLCHAIN=local GOWORK=off GOPROXY=off
source scripts/release.sh
source scripts/build.sh
source scripts/runtime.sh
source scripts/compare.sh
source scripts/rpm.sh
source discovery/rpm.sh
source discovery/native.sh
attempt=$(mktemp -d "$lane/run.XXXXXXXX")
echo "Lane $role evidence $attempt"
private_dir "$WORK" || die "Use a private WORK."
if [[ $role == rpm && ${FLEET_RPM:-none} =~ ^(epel9|local|none)$ ]]; then rpm_source=${FLEET_RPM:-none}; fi
reason=host-policy
[[ ${REQUIRE_HOST_FIPS:-} == 1 ]] || die "This trial requires the site FIPS gate."
host_policy

# Retry a verified extraction offline. Recreate the input manifest from the
# signed RPM on each invocation before trusting the cached executable.
check_cache() (
    private_dir "$prefix" || die "Invalid RPM prefix."
    cd "$prefix"
    bad=$(find . \( ! -user "$UID" -o ! \( -type f -o -type d \) -o \( -type f -perm /6000 \) \) -print)
    [[ -z $bad ]] || die "Unexpected files or privileges in RPM prefix."
    if type -P getcap >/dev/null; then
        bad=$(getcap -r .)
        [[ -z $bad ]] || die "File capabilities in RPM prefix."
    fi
    sha256sum --quiet -c "$attempt/payload.sha256"
    find . -type f -print | sort > "$attempt/current.txt"
    cut -c67- "$attempt/payload.sha256" | sort > "$attempt/expected.txt"
    [[ $(<"$attempt/current.txt") == "$(<"$attempt/expected.txt")" ]] || die "Unexpected RPM contents."
)

rpm_setup() {
    mode=$rpm_source
    reason=rpm-source
    db=()
    case $mode in
        epel9) expected_pkg=$epel_sha
               input_dir=${FLEET_RPM_DIR:-}
               db=(--dbpath "$attempt/keydb") ;;
        local) input_rpm=${FLEET_RPM_PATH:-}
               input_sha=${FLEET_RPM_SHA256:-}
               [[ $input_rpm == /*.rpm && $input_sha =~ ^[0-9a-f]{64}$ ]] || die "Supply a local RPM and digest."
               expected_pkg=$input_sha ;;
        *) die "No RPM selected." ;;
    esac
    reason=rpm-tools
    command -v rpm
    os_id=$( . /etc/os-release; echo "$ID" )
    os_major=$( . /etc/os-release; echo "${VERSION_ID%%.*}" )
    arch=$(uname -m)
    pkg=$lane/input.rpm
    prefix=$lane/prefix
    reason=rpm-acquire
    if [[ -e $prefix ]]; then
        verify "$pkg" "$expected_pkg"
        if [[ $mode == epel9 ]]; then
            cp "$lane/$key_name" "$attempt/$key_name"
            verify "$attempt/$key_name" "$key_sha"
        fi
    else
        reason=rpm-tools
        command -v rpm2cpio
        cpio --version | grep -F 'GNU cpio'
        reason=rpm-acquire
        acquire
        if [[ $mode == epel9 ]]; then cp "$attempt/$key_name" "$lane/$key_name"; fi
    fi
    rpm_sha=$expected_pkg
    reason=rpm-signature
    check_signature
    reason=rpm-payload
    inspect_payload
    read_owner "$(awk -F '\t' '$1=="candidate_nevra" {print $2}' "$attempt/findings.tsv")"
    if [[ -e $prefix ]]; then check_cache; else extract_payload; fi
    APP=$prefix/bin/apptainer
    STARTER=$prefix$(awk '$2 ~ /\/bin\/starter$/ {print substr($2,2)}' "$attempt/payload.sha256")
    candidate=$APP
    candidate_starter=$STARTER
    runtime_role=system
    stage_name=rpm-test
}

read_owner() {
    if [[ $1 =~ ^[[:alnum:]_.+~:-]+$ ]]; then rpm_nevra=$1; fi
}

# Metadata is diagnostic only. A missing reader or an older compiler profile
# must not suppress an ordinary launch. Never infer activation from a version.
lane_profile() {
    local candidate=$APP candidate_starter=$STARTER go_release=$compiler
    if [[ $compiler == go1.26.*" (Red Hat "* && ,$tags, == *,no_openssl,* ]]; then
        native_metadata "$APP"
        native_metadata "$STARTER"
        echo 'rpm_profile=redhat-native-auto component=starter'
    else
        metadata_check
    fi
}

inspect_binaries() {
    local info header tags value PATH=$PATH
    cli_sha=$(digest "$APP")
    if [[ -f $STARTER ]]; then starter_sha=$(digest "$STARTER"); fi
    if [[ -n ${FLEET_GO_READER:-} && -x $FLEET_GO_READER/bin/go ]]; then
        local GOROOT=$FLEET_GO_READER
        export GOROOT
        PATH=$GOROOT/bin:$PATH
    elif [[ $role == build && ${USE_STAGED_GO:-0} == 1 && -x $WORK/toolchain/bin/go ]]; then
        local GOROOT=$WORK/toolchain
        export GOROOT
        PATH=$GOROOT/bin:$PATH
    fi
    if ! info=$(go version -m "$APP" 2>/dev/null); then echo "Embedded Go metadata unavailable."; return; fi
    header=${info%%$'\n'*}
    header=${header#*: }
    value=${header%% X:*}
    if [[ $value =~ ^go[0-9][a-zA-Z0-9._+()[:space:]-]*$ && $value != *$'\t'* ]]; then compiler=$value; fi
    tags=$(awk '$1=="build" && $2 ~ /^-tags=/ {sub(/^-tags=/,"",$2); print $2}' <<<"$info")
    if [[ -f $STARTER ]]; then
        probe metadata lane_profile
        if [[ $state == PASS ]]; then
            value=$(awk '$2=="component=starter" && $1 ~ /^rpm_profile=/ {print substr($1,13)}' "$attempt/metadata.log")
            if [[ $value =~ ^(redhat-openssl|redhat-native-auto|go-native)$ ]]; then provider=$value; fi
        fi
    fi
    printf 'go=%s metadata_profile=%s\n' "$compiler" "$provider"
}

reason=runtime-selection
PREFIX=${FLEET_BUILD_WORK:-$WORK}/install
APP=$PREFIX/bin/apptainer
STARTER=$PREFIX/libexec/apptainer/bin/starter
stage_name=login
case $role in
    system)
        runtime_role=system
        if [[ -e $WORK/system.sha256 ]]; then check_system; else resolve_system; fi
        APP=$SYSTEM_BIN
        if owner=$(rpm -qf --qf '%{NAME}-%{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}' "$APP" 2>/dev/null); then
            read_owner "$owner"
            if [[ $rpm_nevra != unknown ]]; then rpm_source=installed; fi
        fi
        lib=$("$APP" buildcfg LIBEXECDIR 2>/dev/null || :)
        STARTER=''
        if [[ $lib == /* ]]; then STARTER=$lib/apptainer/bin/starter; fi ;;
    rpm) rpm_setup ;;
    build)
        runtime_role=user
        WORK=${FLEET_BUILD_WORK:-$WORK}
        private_dir "$WORK" || die "Missing private build directory."
        if [[ ${USE_STAGED_GO:-0} == 1 && -x $WORK/toolchain/bin/go ]]; then
            export PATH=$WORK/toolchain/bin:$PATH
            unset GOROOT
        fi
        reason=build-manifest
        sha256sum "$APP" "$STARTER" "$WORK/fips-check" > "$attempt/build.sha256"
        [[ $(<"$attempt/build.sha256") == "$(<"$WORK/installation.sha256")" ]] || die "Installation manifest mismatch." ;;
esac
reason=runtime-startup
inspect_binaries
if [[ $role == rpm ]]; then check_placement; fi
reported=$("$APP" version)
if [[ $reported =~ ^[a-zA-Z0-9_.+~-]+$ ]]; then version=$reported; fi
reported=$("$APP" buildcfg APPTAINER_SUID_INSTALL 2>/dev/null || :)
if [[ $reported =~ ^[01]$ ]]; then suid=$reported; fi
echo "version=$version sha256=$cli_sha suid=$suid"
reason='overlay-selection'
[[ ${OVERLAY_MODE:-auto} =~ ^(auto|driver)$ ]] || die "Expected OVERLAY_MODE=auto or driver."
if [[ $overlay == driver && $runtime_role == system ]]; then
    [[ $suid == 0 ]] || die "A temporary overlay configuration requires a confirmed non-setuid install."
    stage_name=rpm-test
    RPM_OVERLAY_MODE=driver
fi

# A failed build stays in its private staging directory. A later runtime can
# create the common image at the intended location without overwriting it.
plain_image() (
    prepare_build_tmp
    runtime_helpers
    dir=$(mktemp -d "${IMAGE%/*}/.plain.XXXXXXXX")
    mkdir "$dir/rootfs"
    (populate_rootfs "$dir/rootfs")
    build_sif --disable-cache --notest "$dir/proof.sif" "$dir/rootfs"
    "$APP" sif list "$dir/proof.sif"
    [[ -s $dir/proof.sif ]] || die "Missing generated image."
    mv -Tn "$dir/proof.sif" "$IMAGE"
    [[ ! -e $dir/proof.sif ]] || die "A different image appeared."
    sha256sum "$IMAGE" > "$IMAGE.sha256"
)

reason=image-selection
IMAGE=${FLEET_IMAGE:-}
[[ $IMAGE == /* ]] || die "Use an absolute image path."
SIF='' PROOF_OPENSSL=0 PROOF_GCC=0
expected=${FLEET_IMAGE_SHA256:-}
case ${FLEET_IMAGE_KIND:-} in
    plain)
        if [[ -z $expected ]]; then
            reason=image-creation
            IMAGE_MANIFEST=$IMAGE.sha256
            if [[ ! -e $IMAGE && ! -L $IMAGE && ! -e $IMAGE_MANIFEST && ! -L $IMAGE_MANIFEST ]]; then plain_image; fi
            expected=$(image_checksum)
        fi ;;
    external) SIF=$IMAGE SIF_SHA256=$expected ;;
    openssl) PROOF_OPENSSL=1 ;;
    *) die "Unknown image kind." ;;
esac
reason=image-checksum
verify "$IMAGE" "$expected"
image_sha=$expected
IMAGE_MANIFEST=$attempt/image.sha256
printf '%s  %s\n' "$image_sha" "$IMAGE" > "$IMAGE_MANIFEST"
reason=runtime-prerequisites
runtime_checks
result=FAIL reason=smoke
# Keep the scratch cleanup trap inside a child so every failure still writes a receipt.
(prepare_build_tmp; container_test smoke 0 "$image_sha")
result=BLOCKED reason=inputs-changed
verify "$IMAGE" "$image_sha"
verify "$APP" "$cli_sha"
if [[ $starter_sha != unknown ]]; then verify "$STARTER" "$starter_sha"; fi
if [[ $role == rpm ]]; then verify "$pkg" "$rpm_sha"; check_cache; fi
if [[ $role == build ]]; then sha256sum --quiet -c "$WORK/installation.sha256"; fi
result=PASS reason=ok
