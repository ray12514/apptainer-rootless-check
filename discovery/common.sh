# shellcheck shell=bash
# Build one transferable application image. The other sites need only the bundle.
# shellcheck disable=SC1091,SC2154,SC2034
common_inputs() {
    local base url hash
    base=https://files.pythonhosted.org/packages
    python_archive=cpython-3.11.18+20261215-x86_64-unknown-linux-gnu-install_only.tar.gz
    mpich_wheel=mpich-4.1.3-py3-none-manylinux_2_28_x86_64.whl
    mpi4py_wheel=mpi4py-4.1.2-cp311-cp311-manylinux1_x86_64.manylinux_2_5_x86_64.whl
    while read -r url hash; do
        if [[ $FLEET_OFFLINE == 0 ]]; then fetch "$url" "$hash"; fi
        verify "$ROOT/dist/${url##*/}" "$hash"
        printf '%s  %s\n' "$hash" "${url##*/}" >> "$1"
    done <<PINS
https://github.com/astral-sh/python-build-standalone/releases/download/20261215/$python_archive ef9f5f57239a37e2b2cb0d8b46224e0d42726a6cf052eb66031674138bc35388
$base/cb/00/49933c2db6387f04b70424372176a5c3cb7d3982bf4475d75758cd1bcc84/$mpich_wheel d7e53f367fbc20315660cf76d7c12a7d9c003a37ae8a2754798ed6c4b8cc3ddb
$base/4f/6f/ce96e87eaec49e5dfb45cda0e600effda485d9909aa978cfb1526ce88b13/$mpi4py_wheel de484475b80f9e1ffe98cb85e1b776eb9f42bb73ae4d79449d42953f80025bf4
$PIP_URL $PIP_SHA
$IDNA_URL $IDNA_SHA
PINS
}

common_assemble() (
    set -eu -o pipefail
    local scratch=$1 bundle=$2 dir=$1/rootfs lib prefix wheel
    local PROOF_OPENSSL=0
    [[ $(uname -m) == x86_64 ]] || die "The common recipe targets Linux x86_64."
    common_inputs "$bundle/inputs.sha256"
    cp "$ROOT/dist/$PIP_WHEEL" "$ROOT/dist/$IDNA_WHEEL" "$bundle/"
    # Keep compiler library paths out of the base files. Restore them for the builder.
    local builder_libs=${LD_LIBRARY_PATH:-}
    unset LD_LIBRARY_PATH LD_PRELOAD PYTHONPATH PYTHONHOME
    umask 022
    mkdir "$dir" "$scratch/wheels"
    populate_rootfs "$dir"
    mkdir -p "$dir/opt" "$dir/usr/local/bin"
    tar --no-same-owner -xzf "$ROOT/dist/$python_archive" -C "$dir/opt"
    for lib in libpthread.so.0 libdl.so.2 libutil.so.1 libm.so.6 librt.so.1 libc.so.6 \
               libresolv.so.2 libgcc_s.so.1 libnss_dns.so.2 libnss_files.so.2; do
        if [[ -f /lib64/$lib ]]; then install -D -m755 "/lib64/$lib" "$dir/lib64/$lib"; fi
    done
    # Use a verified offline index. Explicit file URLs would record private build paths.
    cp "$ROOT/dist/$mpich_wheel" "$ROOT/dist/$mpi4py_wheel" "$scratch/wheels/"
    export PIP_CONFIG_FILE=/dev/null
    for prefix in mpich python; do
        if [[ $prefix == mpich ]]; then wheel=mpich==4.1.3; else wheel=mpi4py==4.1.2; fi
        "$dir/opt/python/bin/python3" -I -S -B -c \
            'import runpy,sys; sys.path.insert(0,sys.argv.pop(1)); runpy.run_module("pip",run_name="__main__")' \
            "$ROOT/dist/$PIP_WHEEL" --isolated --no-cache-dir --disable-pip-version-check \
            install --no-index --no-deps --no-compile --only-binary=:all: --no-warn-script-location \
            --find-links="$scratch/wheels" --prefix="$dir/opt/$prefix" "$wheel"
    done
    # mpi4py searches Python's own prefix first. Keep MPICH outside it so a
    # compatible runtime bind can supply the MPI library without changing the SIF.
    cat > "$dir/usr/bin/python3" <<'PYTHON'
#!/bin/sh
export LD_LIBRARY_PATH=${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}/opt/mpich/lib
exec /opt/python/bin/python3 "$@"
PYTHON
    chmod 755 "$dir/usr/bin/python3"
    ln -s /usr/bin/python3 "$dir/usr/local/bin/python3"
    ln -s /usr/bin/python3 "$dir/usr/bin/python"
    ln -s /opt/mpich/bin/mpiexec "$dir/usr/bin/mpiexec"
    touch "$dir/proof/portable_mpi.py"
    install -m644 "$ROOT/discovery/portable_mpi.py" "$dir/opt/portable_mpi.py"
    install -m644 "$bundle/inputs.sha256" "$dir/opt/inputs.sha256"
    if [[ ${FLEET_MPI_MODE:-observe} == defer ]]; then
        # Stage the same pinned wheels without loading the MPI runtime.
        "$dir/opt/python/bin/python3" -I -B - <<'PY'
import importlib.metadata, ssl, sys
if sys.version_info[:3] != (3, 11, 18) or importlib.metadata.version("mpi4py") != "4.1.2":
    raise SystemExit("Unexpected application packages")
print(sys.version, ssl.OPENSSL_VERSION, "MPI execution deferred")
PY
    else
        LD_LIBRARY_PATH="$dir/opt/mpich/lib" "$dir/opt/python/bin/python3" -I -B - <<'PY'
import mpi4py, ssl, sys
mpi4py.rc.initialize = False
from mpi4py import MPI
print(sys.version, ssl.OPENSSL_VERSION, mpi4py.__version__, MPI.get_vendor())
if (sys.version_info[:3] != (3, 11, 18) or mpi4py.__version__ != "4.1.2"
        or MPI.get_vendor() != ("MPICH", (4, 1, 3))):
    raise SystemExit("Unexpected common application stack")
PY
    fi
    umask 077
    if [[ -n $builder_libs ]]; then export LD_LIBRARY_PATH=$builder_libs; fi
    cd "$scratch"
    build_sif --disable-cache --notest "$bundle/portable.sif" rootfs
    "$APP" sif list "$bundle/portable.sif"
    (cd "$bundle"; sha256sum portable.sif > portable.sif.sha256)
)

common_builder() {
    local role lane starter
    for role in build rpm system; do
        grep -Fxq "$role" "$session/roles" || continue
        case $role in
            build) APP=$session/source/install/bin/apptainer ;;
            rpm) APP=$session/rpm/prefix/bin/apptainer ;;
            system) APP=${SYSTEM_APPTAINER:-$(type -P apptainer)} ;;
        esac
        lane=$session/$role/lane.tsv
        [[ $APP == /* && -x $APP && ! -u $APP && ! -g $APP ]] || die "Invalid builder."
        verify "$APP" "$(awk '$1=="sha256"{print $2}' "$lane")"
        [[ $("$APP" buildcfg APPTAINER_SUID_INSTALL) == 0 ]] || die "Expected a non-setuid builder."
        starter=$("$APP" buildcfg LIBEXECDIR)/apptainer/bin/starter
        [[ -x $starter && ! -u $starter && ! -g $starter ]] || die "Invalid starter."
        verify "$starter" "$(awk '$1=="starter_sha256"{print $2}' "$lane")"
        echo "Builder $role $("$APP" version)"
        echo "$role" > "$session/common-builder"
        return
    done
    die "No verified non-setuid builder available."
}

common_verify() {
    local bundle=$1 item hash
    local -a lines
    [[ -d $bundle && ! -L $bundle ]] || die "Transfer the complete dist/common directory first."
    for item in portable.sif portable.sif.sha256 "$PIP_WHEEL" "$IDNA_WHEEL"; do
        [[ -f $bundle/$item && ! -L $bundle/$item ]] || die "Missing regular bundle file $item."
    done
    mapfile -t lines < "$bundle/portable.sif.sha256"
    [[ ${#lines[@]} == 1 && ${lines[0]} =~ ^([a-f0-9]{64})[[:space:]]{2}portable\.sif$ ]] ||
        die "Invalid application checksum file."
    hash=${BASH_REMATCH[1]}
    [[ ${COMMON_SHA256:-$hash} == "$hash" ]] || die "Bundle differs from the original COMMON_SHA256."
    verify "$bundle/portable.sif" "$hash"
    verify "$bundle/$PIP_WHEEL" "$PIP_SHA"
    verify "$bundle/$IDNA_WHEEL" "$IDNA_SHA"
    verified_image_hash=$hash
}

common_publish() (
    set -euo pipefail
    local bundle=$ROOT/dist/common
    [[ ! -e $bundle && ! -L $bundle ]] || die "A common bundle already exists."
    [[ -z ${COMMON_SHA256:-} ]] || die "A digest is already selected. Transfer the original bundle."
    common_builder
    prepare_build_tmp
    (
        scratch=$(mktemp -d "$TMPDIR/application.XXXXXXXX")
        pending=$(mktemp -d "$ROOT/dist/.common.XXXXXXXX")
        trap 'rm -rf -- "$scratch" "$pending"' EXIT
        common_assemble "$scratch" "$pending"
        common_verify "$pending"
        mv -Tn "$pending" "$bundle"
        [[ ! -d $pending ]] || die "Another process created the bundle. Check its digest."
    )
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    umask 077
    die() { echo "STOP $*" >&2; exit 1; }
    cd "${ROOT:?}"
    source scripts/release.sh
    source scripts/build.sh
    source scripts/runtime.sh
    session=$1
    [[ $UID == "$EUID" && $EUID != 0 && ${REQUIRE_HOST_FIPS:-} == 1 ]] || die "Use fleet auto."
    host_policy
    mkdir -p "$ROOT/dist"
    bundle=$ROOT/dist/common
    if [[ $2 == --build-image && ! -e $bundle ]]; then common_publish; fi
    common_verify "$bundle"
    # Copy only the two verified test inputs into the standard offline cache.
    for item in "$PIP_WHEEL" "$IDNA_WHEEL"; do
        if [[ ! -e $ROOT/dist/$item ]]; then
            cp -n "$bundle/$item" "$ROOT/dist/$item"
        fi
    done
    verify "$ROOT/dist/$PIP_WHEEL" "$PIP_SHA"
    verify "$ROOT/dist/$IDNA_WHEEL" "$IDNA_SHA"
    printf '%s\n' "$verified_image_hash" > "$session/common.sha256"
fi
