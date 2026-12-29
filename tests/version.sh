#!/usr/bin/env bash
# Model a release unpacked in a Git checkout, then advance the kit revision
# as git pull would do before the operator inspects the failed install.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "$*" >&2; exit 1; }
source scripts/release.sh
source scripts/build.sh
release=$PWD/dist/$ARCHIVE
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
ROOT=$(pwd -P)
WORK=$ROOT/work
PREFIX=$WORK/install
APP=$PREFIX/bin/apptainer
STARTER=$PREFIX/libexec/apptainer/bin/starter
tree=$WORK/source.00000001
src=$tree/apptainer-$VERSION
mkdir -p "$src/builddir" "$(dirname "$APP")" "$(dirname "$STARTER")"
git init -q
advance_checkout() {
    git -c user.name=Fixture -c user.email=fixture@example.invalid -c core.hooksPath=/dev/null \
        commit -qm fixture --no-gpg-sign --allow-empty
}
advance_checkout
revision=$(git rev-parse --short HEAD)
echo "$VERSION" > "$src/VERSION"
if [[ -r $release ]]; then
    verify "$release" "$SOURCE_SHA"
    tar -xzf "$release" -C "$tree" "apptainer-$VERSION/scripts/get-version" "apptainer-$VERSION/VERSION"
    (cd "$src"; [[ $(scripts/get-version) == "$revision" && $(cat VERSION) == "$VERSION" ]])
fi
cat > "$src/mconfig" <<'CONFIG'
#!/usr/bin/env bash
set -eu
[[ $1 == -V && $3 == --without-suid && $4 == --prefix=* ]]
[[ $GOFLAGS == '-mod=vendor -buildvcs=false' ]]
if [[ -e scripts/get-version ]]; then [[ $(scripts/get-version) == "$2" ]]; fi
echo "VERSION := ${WRONG_VERSION:-$2}" > builddir/Makefile
CONFIG
chmod 700 "$src/mconfig"
go() { [[ $* == 'env GOFLAGS' ]]; echo -mod=vendor; }
(cd "$src"; configure_release)
if (cd "$src"; export WRONG_VERSION=$revision; configure_release) >/dev/null 2>&1; then
    die "Unexpected configured version accepted"
fi
grep -Fxq "VERSION := $revision" "$src/builddir/Makefile"
advance_checkout
export TEST_PREFIX=$PREFIX TEST_BUILD=$src/builddir TEST_VERSION=$revision
cat > "$APP" <<'CLI'
#!/usr/bin/env bash
case "$*" in
    'buildcfg APPTAINER_SUID_INSTALL') echo 0 ;;
    'buildcfg PREFIX') echo "$TEST_PREFIX" ;;
    'buildcfg BUILDDIR') echo "$TEST_BUILD" ;;
    'buildcfg PACKAGE_VERSION') echo "$TEST_VERSION" ;;
    version) echo "${TEST_CLI:-$TEST_VERSION}" ;;
    *) exit 1 ;;
esac
CLI
cp "$APP" "$STARTER"
chmod 700 "$APP" "$STARTER"
touch "$WORK/fips-check"
if (audit_install) > diagnostic 2>&1; then die "Git ID passed normal audit"; fi
grep -Fxq 'version_issue=kit-git' diagnostic
(audit_install --recover)
if (TEST_CLI=other audit_install --recover) >/dev/null 2>&1; then die "Disagreement accepted"; fi
if (TEST_VERSION=1.5.3 audit_install --recover) >/dev/null 2>&1; then die "Foreign release accepted"; fi
if (TEST_VERSION=$VERSION audit_install --recover) >/dev/null 2>&1; then die "Correct release accepted for replacement"; fi
if (TEST_BUILD=/other audit_install --recover) >/dev/null 2>&1; then die "External tree accepted"; fi
echo 'VERSION := differing' > "$src/builddir/Makefile"
if (audit_install --recover) >/dev/null 2>&1; then die "Mismatched Makefile accepted"; fi
echo "VERSION := $revision" > "$src/builddir/Makefile"
echo 'existing evidence' > "$WORK/installation.sha256"
if (audit_install --recover) >/dev/null 2>&1; then die "Recorded installation accepted"; fi
grep -Fxq 'existing evidence' "$WORK/installation.sha256"
echo "PASS release selection and version recovery guards"
