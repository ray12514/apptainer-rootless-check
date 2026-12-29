# shellcheck shell=bash
# Fetch once on a connected host. The comparison never needs registry access.
stage_images() {
    local label uri temp dir file kind runtime
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; runtime=$SYSTEM_BIN
    else verify_install; runtime=$APP; fi
    kind=${BASE_FORMAT:-auto}
    if [[ $kind == auto ]]; then
        if command -v skopeo >/dev/null; then kind=archive; else kind=sif; fi
    fi
    [[ $kind == archive || $kind == sif ]] || die "Use BASE_FORMAT=archive or sif."
    mkdir -p "$WORK/bases"
    for label in rocky alma ubuntu; do
        case $label in
            rocky) uri=${ROCKY_URI:-docker://docker.io/library/rockylinux:9} ;;
            alma) uri=${ALMA_URI:-docker://docker.io/library/almalinux:9} ;;
            ubuntu) uri=${UBUNTU_URI:-docker://docker.io/library/ubuntu:24.04} ;;
        esac
        [[ $uri =~ ^docker://[a-zA-Z0-9._:/-]+(@sha256:[0-9a-f]{64})?$ ]] ||
            die "Use a docker:// reference without credentials."
        dir=$WORK/bases/$label
        if [[ -e $dir ]]; then
            [[ $(cat "$dir/uri") == "$uri" ]] || die "Changed $label source. Use a fresh WORK."
            (cd "$dir" && sha256sum -c input.sha256) || die "Staged $label input changed."
            continue
        fi
        temp=$(mktemp -d "$WORK/bases/.stage.XXXXXXXX")
        printf 'image_source=%s %s format=%s\n' "$label" "$uri" "$kind"
        printf '%s\n' "$uri" > "$temp/uri"
        if [[ $kind == archive ]]; then
            file=input.tar
            skopeo copy "$uri" "docker-archive:$temp/$file"
        else
            file=input.sif
            "$runtime" pull --disable-cache "$temp/$file" "$uri"
        fi
        [[ -s $temp/$file ]] || die "Empty image input."
        (cd "$temp" && sha256sum "$file" uri | tee input.sha256)
        mv -T "$temp" "$dir"
    done
}

workload_row() {
    local name=$1
    shift
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then pair "$name" "$@"; return; fi
    run_probe user "$comparison/$name.user.log" "$@"
    if [[ ${probe_result:?run_probe must set probe_result} != PASS ]]; then failed=$((failed+1)); fi
    total=$((total+1))
    printf '| %s | UNTESTED | %s | Standalone |\n' "$name" "$probe_result" | tee -a "$summary"
}

workload_build() {
    local output=$comparison/$1-${runtime_role:?}.sif
    local -a build=(build --disable-cache --notest --mksquashfs-args='-processors 1 -comp gzip')
    if [[ $1 == python && ${PYTHON_SINGLE_UID:-0} == 1 ]]; then
        echo "Python recipe uses only the caller's UID mapping, with no external fakeroot command."
        build+=(--ignore-subuid --ignore-fakeroot-command)
    fi
    "$APP" "${build[@]}" "$output" "$2"
    "$APP" sif list "$output"
    sha256sum "$output" | tee "$output.sha256"
}

workload_run() {
    local label=$1 dir
    local -a cli opts=(--userns --cleanenv --no-home --no-mount cwd --pwd /)
    container_test smoke
    dir=$(mktemp -d "$WORK/app.XXXXXXXX")
    configure_exec "$dir"
    if [[ $label == python ]]; then
        "${cli[@]}" exec "${opts[@]}" "$IMAGE" python3 -I -S -c "$import_check"
    else
        # shellcheck disable=SC2016
        "${cli[@]}" exec "${opts[@]}" "$IMAGE" /bin/sh -ec '
            . /etc/os-release
            echo "image_os=$ID image_version=$VERSION_ID"
            case "$1:$ID:$VERSION_ID" in
                rocky:rocky:9|rocky:rocky:9.*|alma:almalinux:9|alma:almalinux:9.*|ubuntu:ubuntu:24.04) ;;
                *) exit 44 ;;
            esac
        ' check "$label"
    fi
}

workload_sif() {
    local label=$1 origin=$2 file=$3 sha
    sha=$(digest "$file")
    printf '%s  %s\n' "$sha" "$file" | tee -a "$comparison/images.sha256"
    IMAGE=$file SIF=$file SIF_SHA256=$sha workload_row "$label-from-$origin" workload_run "$label"
}

cross_build() {
    local label=$1 input=$2 side file
    workload_row "$label-build" workload_build "$label" "$input"
    for side in system user; do
        file=$comparison/$label-$side.sif
        [[ -s $file.sha256 ]] || continue
        sha256sum -c "$file.sha256"
        workload_sif "$label" "$side" "$file"
    done
}

base_matrix() {
    local label dir input
    for label in rocky alma ubuntu; do
        dir=$WORK/bases/$label
        [[ -f $dir/input.sha256 ]] || die "Use ./check stage-images on the connected host first."
        (cd "$dir" && sha256sum -c input.sha256) || die "Staged $label input changed."
        [[ $(wc -l < "$dir/input.sha256") -eq 2 ]] || die "Unexpected input manifest."
        if [[ -s $dir/input.tar ]]; then
            grep -Eq '^[0-9a-f]{64}  input\.tar$' "$dir/input.sha256" || die "Unverified archive."
        else
            grep -Eq '^[0-9a-f]{64}  input\.sif$' "$dir/input.sha256" || die "Unverified SIF."
        fi
        printf 'image_source=%s %s\n' "$label" "$(cat "$dir/uri")" | tee -a "$comparison/sources.txt"
        cp "$dir/input.sha256" "$comparison/$label.sha256"
        if [[ -s $dir/input.tar ]]; then
            input=docker-archive:$dir/input.tar
        else
            input=$dir/input.sif
            workload_sif "$label" staged "$input"
        fi
        cross_build "$label" "$input"
        (cd "$dir" && sha256sum -c "$comparison/$label.sha256")
    done
}

python_recipe() {
    # verify_image reads the caller's local manifest.
    # shellcheck disable=SC2034
    local IMAGE=$PYTHON_IMAGE IMAGE_MANIFEST=$PYTHON_MANIFEST
    local import_check='import sys,ssl; sys.path.insert(0,"/opt/packages"); import idna; assert idna.__file__.startswith("/opt/packages/") and idna.encode("bücher.example")==b"xn--bcher-kva.example"; print(idna.__version__, idna.__file__, ssl.OPENSSL_VERSION)'
    local recipe=$comparison/python.def
    [[ -z ${SIF:-} ]] || die "python-build uses the kit Python fixture. For your own SIF use RUN_PYTHON=1 with ./check test."
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
    if [[ ! -e $IMAGE ]]; then "$ROOT/check" python-image; fi
    verify_image
    sha256sum "$IMAGE" >> "$comparison/images.sha256"
    workload_row python-install container_test python
    cp "$ROOT/dist/$PIP_WHEEL" "$ROOT/dist/$IDNA_WHEEL" "$comparison/"
    verify "$comparison/$PIP_WHEEL" "$PIP_SHA"
    verify "$comparison/$IDNA_WHEEL" "$IDNA_SHA"
    cat > "$recipe" <<EOF
Bootstrap: localimage
From: $IMAGE

%files
    $comparison/$PIP_WHEEL /opt/$PIP_WHEEL
    $comparison/$IDNA_WHEEL /opt/$IDNA_WHEEL

%post
    python3 -I -S -c 'import sys,runpy; sys.path.insert(0,"/opt/$PIP_WHEEL"); runpy.run_module("pip",run_name="__main__")' --isolated --disable-pip-version-check --no-cache-dir install --no-index --no-deps --only-binary=:all: --target /opt/packages /opt/$IDNA_WHEEL
EOF
    sha256sum "$recipe" "$comparison/"*.whl >> "$comparison/images.sha256"
    cross_build python "$recipe"
}

data_feature() {
    local dir=$comparison/$runtime_role-data part
    mkdir "$dir"
    "$APP" build --data --mksquashfs-args='-processors 1 -comp gzip' "$dir/data.sif" "$comparison/inputs.tar.gz"
    "$APP" sif list "$dir/data.sif" | tee "$dir/list"
    part=$(awk '/FS [(]Squashfs/ {print $1}' "$dir/list")
    [[ $part =~ ^[0-9]+$ ]] || die "Expected one SquashFS descriptor."
    "$APP" sif dump "$part" "$dir/data.sif" > "$dir/data.sqfs"
    unsquashfs -processors 1 -d "$dir/unpacked" "$dir/data.sqfs" marker
    cmp "$comparison/marker" "$dir/unpacked/marker"
    echo "Recovered the exact marker from the tar data partition."
}

extra_workloads() {
    local comparison summary total=0 failed=0 user_path=$PATH system=UNTESTED
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; system=$("$SYSTEM_BIN" version); fi
    verify_install
    # run_probe uses the caller's user_path for the private binary.
    # shellcheck disable=SC2034
    if [[ -f $WORK/squashfuse.sha256 ]]; then user_path=$WORK/squashfuse/bin:$PATH; fi
    mkdir -p "$WORK/comparisons"
    comparison=$(mktemp -d "$WORK/comparisons/$(date -u +%Y%m%dT%H%M%SZ)-$1-XXXXXXXX")
    summary=$comparison/summary.md
    printf 'Comparison summary %s\n' "$summary"
    {
        printf '# %s on %s\n\n' "$1" "$(hostname)"
        printf 'System %s and user build %s. UID %s.\n\n' "$system" "$("$APP" version)" "$UID"
        printf '| Workload | System | User | Result |\n| --- | --- | --- | --- |\n'
    } | tee "$summary"
    case $1 in
        matrix) base_matrix ;;
        python-build) python_recipe ;;
        feature)
            printf 'data-%s\n' "${comparison##*/}" > "$comparison/marker"
            tar -C "$comparison" -czf "$comparison/inputs.tar.gz" marker
            sha256sum "$comparison/inputs.tar.gz" > "$comparison/images.sha256"
            workload_row tar-data data_feature ;;
    esac
    sha256sum -c "$comparison/images.sha256"
    if [[ ${COMPARE_SYSTEM:-1} == 1 ]]; then check_system; fi
    sha256sum -c "$WORK/installation.sha256"
    printf '\n%d of %d rows passed. Review logs and images.sha256 in this directory.\n' "$((total-failed))" "$total" | tee -a "$summary"
    ((failed == 0)) || die "Unmatched rows in $summary. Inspect reference and user logs separately."
}
