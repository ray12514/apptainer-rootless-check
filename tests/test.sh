#!/usr/bin/env bash
# Fast tests for validation failures, launcher construction and reporting.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$ROOT"
die() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
source scripts/release.sh
source scripts/build.sh
source scripts/mpi.sh
source scripts/python.sh
source scripts/runtime.sh
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
expect_failure() {
    if "$@" >"$WORK/failure" 2>&1; then die "Unexpected success: $*"; fi
}
for f in check scripts/*.sh jobs/* tests/*.sh site.example.sh; do bash -n "$f"; done
./check help >/dev/null
expect_failure ./check invalid
expect_failure ./check fetch --bad
expect_failure ./check build --unknown
expect_failure ./check version extra
expect_failure ./check hello extra
expect_failure env PROOF_OPENSSL=1 SIF=/external.sif ./check hello
expect_failure env PROOF_OPENSSL=bad ./check image
expect_failure env PROOF_OPENSSL=0 PROOF_GCC=1 ./check image
expect_failure ./check storage extra
bash tests/version.sh
test_shared_storage() {
    local WORKDIR TMPDIR APPTAINER_TMPDIR IMAGE IMAGE_MANIFEST expected
    local SIF='' BUILD_TMPDIR='' SLURM_JOB_ID='' PBS_JOBID=''
    WORKDIR=$WORK/login
    TMPDIR=$WORK/node
    APPTAINER_TMPDIR=$WORK/apptainer
    IMAGE=$WORK/proof-openssl-gcc.sif
    IMAGE_MANIFEST=$WORK/proof-openssl-gcc.sha256
    echo first > "$IMAGE"
    expected=$(digest "$IMAGE")
    printf '%s  %s\n' "$expected" "$IMAGE" > "$IMAGE_MANIFEST"
    verify_image "$expected" | grep -Fx "selected_sif_sha256=$expected"
    if (verify_image "$(digest "$IMAGE_MANIFEST")") >/dev/null 2>&1; then die "Rank mismatch accepted"; fi
    echo changed > "$IMAGE"
    if (verify_image) >/dev/null 2>&1; then die "Modified image accepted"; fi
    IMAGE=$WORK/different.sif
    if (image_checksum) >/dev/null 2>&1; then die "Misdirected manifest accepted"; fi
    findmnt() { echo "test rw,nodev"; }
    storage_info > "$WORK/mounts"
    grep -Fq "role=image-scratch path=$WORKDIR mount=test rw,nodev" "$WORK/mounts"
    SLURM_JOB_ID=42 storage_info > "$WORK/mounts"
    grep -Fq "role=build-scratch path=$TMPDIR " "$WORK/mounts"
    grep -Fq "role=image-scratch path=$APPTAINER_TMPDIR " "$WORK/mounts"
    PBS_JOBID=42 BUILD_TMPDIR=$WORK storage_info > "$WORK/mounts"
    grep -Fq "role=image-scratch path=$WORK " "$WORK/mounts"
    unset -f findmnt
}
test_shared_storage
(
    source scripts/runtime.sh
    IMAGE=$WORK/proof-openssl.sif
    APP=mock_hello
    PROOF_OPENSSL=1
    unset SIF OVERLAY_MODE
    runtime_role=user
    verify_install() { echo verified-install; }
    verify_image() { echo verified-image; }
    runtime_helpers() { :; }
    # The greeting must avoid this heavier precheck. APP calls mock_hello indirectly.
    # shellcheck disable=SC2329
    runtime_checks() { die "Unexpected prerequisite probe"; }
    # shellcheck disable=SC2329
    mock_hello() {
        [[ $1 == exec && $2 == --userns && $* != *--bind* && $* == *"--cleanenv --pwd / $IMAGE /bin/sh -ec"* ]] ||
            die "Unexpected hello command"
        [[ $* == *'/usr/bin/proof-fips'* && $* == *"hello $UID built 1" ]] || die "Missing image check"
        if [[ ${omit_probe:-0} == 0 ]]; then echo 'inside_image_fips_probe=passed'; fi
        echo '< Hello from Apptainer! >'
        printf 'hello_uid=%s\n' "${mock_uid:-$UID}"
        return "${mock_status:-0}"
    }
    hello_check > "$WORK/hello.out"
    grep -qx verified-install "$WORK/hello.out"
    grep -qx verified-image "$WORK/hello.out"
    if (mock_uid=wrong hello_check) >/dev/null 2>&1; then die "Wrong greeting UID accepted"; fi
    if (mock_status=1 hello_check) >/dev/null 2>&1; then die "Failed runtime accepted"; fi
    if (omit_probe=1 hello_check) >/dev/null 2>&1; then die "Missing provider check accepted"; fi
    if (APP=true hello_check) >/dev/null 2>&1; then die "Missing greeting accepted"; fi
    # The loader diagnosis must distinguish a resolved library on the host
    # from an unresolved dependency inside the clean SIF.
    # shellcheck disable=SC2329
    mock_loader() {
        [[ $* == *"--cleanenv --pwd / $IMAGE /bin/sh"* && $* == *"LD_TRACE_LOADED_OBJECTS=1 /usr/bin/proof-fips"* ]] ||
            die "Wrong linkage command"
        echo 'libc.so.6 => /lib64/libc.so.6'
        if [[ ${missing_lib:-0} == 1 ]]; then echo 'libxpmem.so.0 => not found'; fi
    }
    APP=mock_loader
    STARTER=mock_starter
    readelf() { echo 'NEEDED libxpmem.so.0'; }
    ldd() { echo 'libxpmem.so.0 => /site/libxpmem.so.0'; }
    linkage_check > "$WORK/resolved"
    if (missing_lib=1 linkage_check) > "$WORK/missing-lib" 2>&1; then die "Missing in-image XPMEM accepted"; fi
    grep -Fxq 'libxpmem.so.0 => not found' "$WORK/missing-lib"
    grep -Fq 'Unresolved in-image dependency' "$WORK/missing-lib"
)
# Login scratch is private and per invocation. It must never replace WORK,
# delete surrounding files, or leak into subsequent scheduler commands.
(
    unset SLURM_JOB_ID PBS_JOBID WORKDIR BUILD_TMPDIR
    export TMPDIR=/tmp GOTMPDIR=/tmp APPTAINER_TMPDIR=/tmp
    prepare_build_tmp
    [[ $TMPDIR == /tmp ]]
    export WORKDIR=$WORK/project
    mkdir "$WORKDIR"
    echo keep > "$WORKDIR/keep"
    (
        prepare_build_tmp
        [[ $TMPDIR == "$WORKDIR"/apptainer-tmp.* && $GOTMPDIR == "$TMPDIR" && $APPTAINER_TMPDIR == "$TMPDIR" ]]
        [[ $TEMP == "$TMPDIR" && $TMP == "$TMPDIR" && $PROOT_TMP_DIR == "$TMPDIR" && -x $TMPDIR/exec-test ]]
        [[ $(LC_ALL=C ls -ld "$TMPDIR") == drwx------* || $(LC_ALL=C ls -ld "$TMPDIR") == drwx--S---* ]]
        bash -c '[[ $TMPDIR == "$GOTMPDIR" && $TMPDIR == "$APPTAINER_TMPDIR" ]]'
        echo "$TMPDIR" > "$WORK/chosen"
    )
    [[ ! -e $(cat "$WORK/chosen") && $(cat "$WORKDIR/keep") == keep && $TMPDIR == /tmp ]]
    SLURM_JOB_ID=42 prepare_build_tmp
    PBS_JOBID=42 prepare_build_tmp
    [[ $TMPDIR == /tmp && $GOTMPDIR == /tmp && $APPTAINER_TMPDIR == /tmp ]]
    if (WORKDIR=$WORK/missing prepare_build_tmp) >/dev/null 2>&1; then die "Missing scratch accepted"; fi
    (
        export SLURM_JOB_ID=42 BUILD_TMPDIR=$WORK
        prepare_build_tmp
        [[ $TMPDIR == "$WORK"/apptainer-tmp.* ]]
    )
)
# Even without gperf the release build must request only the two GitHub archives.
(
    fetch() { echo "$1"; }
    PATH=$WORK stage --seccomp > "$WORK/without-gperf"
)
printf '%s\n' "https://github.com/apptainer/apptainer/releases/download/v$VERSION/$ARCHIVE" \
    "https://github.com/seccomp/libseccomp/releases/download/v$SECCOMP_VERSION/$SECCOMP_ARCHIVE" > "$WORK/expected"
cmp "$WORK/expected" "$WORK/without-gperf"
if [[ -r $ROOT/dist/$SECCOMP_ARCHIVE ]]; then
    verify "$ROOT/dist/$SECCOMP_ARCHIVE" "$SECCOMP_SHA"
    tar -xOzf "$ROOT/dist/$SECCOMP_ARCHIVE" "libseccomp-$SECCOMP_VERSION/src/syscalls.perf.c" > "$WORK/table.c"
    verify "$WORK/table.c" "$SECCOMP_TABLE_SHA"
fi
(
    pkg-config() { return 1; }
    if (probe_seccomp) > "$WORK/diagnostic" 2>&1; then die "Missing libseccomp accepted"; fi
    grep -Fq './check fetch --seccomp' "$WORK/diagnostic"
)
printf 'abc' > "$WORK/data"
verify "$WORK/data" ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad
if (verify "$WORK/data" invalid) >/dev/null 2>&1; then die "Bad digest accepted"; fi

printf '%s\n' '-----BEGIN CERTIFICATE-----' '-----BEGIN PRIVATE KEY-----' > "$WORK/invalid.pem"
if (CA_BUNDLE="$WORK/invalid.pem" select_ca) >/dev/null 2>&1; then die "Private key bundle accepted"; fi
if (CA_BUNDLE="$WORK/data" select_ca) >/dev/null 2>&1; then die "Non-PEM bundle accepted"; fi
go() { cat "$WORK/meta"; }
(
    export REQUIRE_HOST_FIPS=0 GOLANG_NATIVE_HOSTFIPS_OVERRIDE=1
    if (host_policy) > "$WORK/vendor-override" 2>&1; then die "Lab override accepted by site checks"; fi
    grep -q 'FIPS test override' "$WORK/vendor-override"
)
go_backend=go-native
printf 'build GOFIPS140=v1.0.0-c2097c7c\nbuild DefaultGODEBUG=fips140=on\n' > "$WORK/meta"
check_metadata fixture
for meta in 'build GOFIPS140=v1.0.0' 'build DefaultGODEBUG=fips140=on'; do
    printf '%s\n' "$meta" > "$WORK/meta"
    if (check_metadata fixture) >/dev/null 2>&1; then die "Incomplete metadata accepted"; fi
done

# The vendor path must be bound to this toolchain, strict cgo settings
# and linked OpenSSL code. Metadata alone never makes the probe pass.
(
    go_release='go1.26.10 (Red Hat 1.26.10-1.el9_8)'
    fixture=$WORK/vendor
    printf '%s\n' 'vendor/github.com/golang-fips/openssl/v2.Init' > "$fixture"
    cat > "$WORK/vendor.meta" <<EOF
$fixture: $go_release X:strictfipsruntime
build -tags=seccomp,fips140v1.0
build GOEXPERIMENT=strictfipsruntime
build CGO_ENABLED=1
build GOFIPS140=v1.0.0-c2097c7c
build GOOS=linux
EOF
    cp "$WORK/vendor.meta" "$WORK/meta"
    if (check_metadata "$fixture") >/dev/null 2>&1; then die "Vendor settings accepted as native"; fi
    go_backend=redhat-openssl
    check_metadata "$fixture"
    for change in '/GOEXPERIMENT=/d' '/GOFIPS140=/d' 's/ X:strictfipsruntime/ X:other/' 's/CGO_ENABLED=1/CGO_ENABLED=0/' \
                  's/Red Hat/Other/' 's/seccomp/seccomp,no_openssl/' 's/linux/windows/' \
                  's/strictfipsruntime/nostrictfipsruntime/' 's/v1.0.0-/v1.1.0-/'; do
        sed "$change" "$WORK/vendor.meta" > "$WORK/meta"
        if (check_metadata "$fixture") >/dev/null 2>&1; then die "Invalid metadata accepted: $change"; fi
    done
    cp "$WORK/vendor.meta" "$WORK/meta"
    echo 'build DefaultGODEBUG=fips140=on' >> "$WORK/meta"
    if (check_metadata "$fixture") >/dev/null 2>&1; then die "Conflicting FIPS defaults accepted"; fi
    cp "$WORK/vendor.meta" "$WORK/meta"
    if (check_metadata "$WORK/data") >/dev/null 2>&1; then die "Missing vendor code accepted"; fi
    printf '#!/usr/bin/env bash\n# vendor/github.com/golang-fips/openssl/v2.Init\necho openssl_fips_enabled=false\nexit 1\n' > "$fixture"
    chmod 700 "$fixture"
    go() {
        case "$1" in
            build) [[ $* == *"/src/fips_redhat.go" ]] || die "Expected the vendor probe" ;;
            version) cat "$WORK/meta" ;;
        esac
    }
    if (probe_fips "$fixture") > "$WORK/rejected" 2>&1; then die "Inactive provider accepted"; fi
    grep -qx 'openssl_fips_enabled=false' "$WORK/rejected"
    grep -q 'redhat-openssl probe failed' "$WORK/rejected"
)

(
    source scripts/rpm.sh
    pair_id=
    cat > "$WORK/meta" <<EOF
$WORK/data: go1.27.4 (Red Hat 1.27.4-1.el9_9) X:strictfipsruntime
build GOEXPERIMENT=strictfipsruntime
build CGO_ENABLED=1
build GOFIPS140=v1.0.0-c2097c7c
build GOOS=linux
build DefaultGODEBUG=fips140=auto,tracebacklabels=0
EOF
    rpm_fips_file "$WORK/data" cli > "$WORK/parsed"
    grep -q 'rpm_profile=redhat-native-auto component=cli' "$WORK/parsed"
    rpm_fips_file "$WORK/data" starter >/dev/null
    cp "$WORK/meta" "$WORK/auto"
    for change in 's/fips140=auto/fips140=on/' 's/1.27.4/1.27.5/g' '/GOEXPERIMENT=/d' 's/1.27.4/1.28.0/g'; do
        sed "$change" "$WORK/auto" > "$WORK/meta"
        if (rpm_fips_file "$WORK/data" starter) >/dev/null 2>&1; then die "RPM metadata mismatch accepted"; fi
    done
)

# Mock scheduler front ends only. The actual two-rank check runs in integration.sh.
unset SLURM_JOB_ID PBS_JOBID MPI_LAUNCHER SRUN_MPI
SIF=$WORK/launch.sif
echo launch > "$SIF"
SIF_SHA256=$(digest "$SIF")
touch "$WORK/mpi.sha256"
mock_result() {
    echo "MPI_RESULT=PASS expected_nodes=$1 actual_nodes=$1 hosts=mock sum=3"
    echo 'Writable bind round trip passed'
    echo 'Writable bind round trip passed'
}
srun() {
    case "$*" in
        "--kill-on-bad-exit=1 -N 2 -n 2 --ntasks-per-node=1 --mpi=pmix $ROOT/check rank 2 user $SIF_SHA256") mock_result 2 ;;
        "--kill-on-bad-exit=1 -N 1 -n 2 --ntasks-per-node=2 $ROOT/check rank 1 system $SIF_SHA256") mock_result 1 ;;
        *) return 2 ;;
    esac
}
mpiexec() {
    case "$*" in
        "-n 2 $ROOT/check rank 1 user $SIF_SHA256") mock_result 1 ;;
        "-n 2 $ROOT/check rank 2 system $SIF_SHA256") mock_result 2 ;;
        *) return 2 ;;
    esac
}
SLURM_JOB_ID=12 SRUN_MPI=pmix mpi_run 2 >/dev/null
PBS_JOBID=34 mpi_run 1 >/dev/null
SLURM_JOB_ID=12 runtime_role=system mpi_run 1 >/dev/null
PBS_JOBID=34 runtime_role=system mpi_run 2 >/dev/null
if (MPI_LAUNCHER=true mpi_run 1) >/dev/null 2>&1; then die "Empty launch accepted"; fi
if (AP_MPI_TIMING=1 PBS_JOBID=34 mpi_run 1) >/dev/null 2>&1; then die "Missing timings accepted"; fi
echo 'MPI_TIMING=PASS latency_us=5 throughput_mib_s=100' > "$WORK/timing"
mpi_timing_check "$WORK/timing"
echo 'MPI_TIMING=PASS latency_us=5 throughput_mib_s=100' >> "$WORK/timing"
if (mpi_timing_check "$WORK/timing") >/dev/null 2>&1; then die "Duplicate timings accepted"; fi
mkdir "$WORK/logs"
printf 'stage=smoke\nPASS smoke\n' > "$WORK/logs/1"
printf 'stage=mpi-2\nPASS rank-2\nmore output\n' > "$WORK/logs/2"
printf 'stage=build\nFAIL build (exit 1)\n' > "$WORK/logs/3"
printf 'stage=login\nSIF SHA-256 %s\nPASS login\n' "$SIF_SHA256" > "$WORK/logs/4"
printf 'stage=test-1\nselected_sif_sha256=%s\nPASS test-1\n' "$SIF_SHA256" > "$WORK/logs/5"
bash scripts/report.sh "$WORK" > "$WORK/report"
[[ $(grep -Fc "selected_sif_sha256=$SIF_SHA256" "$WORK/report") == 2 ]]
grep -q '^PASS stage=smoke' "$WORK/report"
grep -q '^INCOMPLETE stage=mpi-2' "$WORK/report"
grep -q '^FAIL stage=build' "$WORK/report"
echo "PASS validation and launcher tests"
