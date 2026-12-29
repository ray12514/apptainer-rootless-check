# shellcheck shell=bash
VERSION=1.6.1
ARCHIVE=apptainer-$VERSION.tar.gz
SOURCE_SHA=93f6ac63d59ab68ec618b857c38be8faf7e12d857c1129c40e01661fa39ba8b9
GO_ARCHIVE=go1.26.12.linux-amd64.tar.gz
GO_SHA=625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f

SQUASH_ARCHIVE=squashfuse-0.6.5.tar.gz
SQUASH_SHA=d7c324bd320c4e36de72b2b9db1d5c04c7c04ec57b03c29c7a4870e1ec58a018
SECCOMP_VERSION=2.6.2
SECCOMP_ARCHIVE=libseccomp-$SECCOMP_VERSION.tar.gz
SECCOMP_SHA=6b845d352c6d7887d8d134c43d86850d40f5dcee11ad1675c18197ae4d869d42
# Used before and after compilation by build_seccomp in scripts/build.sh.
# shellcheck disable=SC2034
SECCOMP_TABLE_SHA=da6bbc583a1867fa101486a020c370bbe77397cae70c2ec738e3f5f52ae00f9e
PIP_WHEEL=pip-26.3.1-py3-none-any.whl
PIP_SHA=5a08f47025d7d2502ca1434017098ba9ad26ab253cbfde8065aa4accc0d22afb
PIP_URL=https://files.pythonhosted.org/packages/81/58/267b69da183283de67d6f1567dca30b7725f556a5a96451a096e426097e4/$PIP_WHEEL
IDNA_WHEEL=idna-3.22-py3-none-any.whl
IDNA_SHA=31a31af1332d71003834bba75d6ace36b5c68932a27e803d745d3fb0e78988e4
IDNA_URL=https://files.pythonhosted.org/packages/30/a7/caf58945e4b58d65a2e1600a58874c054186ed409c4ea39de423a0862dcb/$IDNA_WHEEL

digest() {
    if command -v sha256sum >/dev/null; then sha256sum "$1" | awk '{print $1}'
    else shasum -a 256 "$1" | awk '{print $1}'
    fi
}

verify() {
    [[ -f $1 ]] || die "Missing $1. Stage it with ./check fetch on a connected machine."
    [[ $(digest "$1") == "$2" ]] || die "SHA-256 mismatch for $1"
    printf 'Verified %s  %s\n' "$2" "$1"
}

fetch() {
    mkdir -p "$ROOT/dist"
    local dest="$ROOT/dist/${1##*/}" partial
    if [[ -e $dest ]]; then verify "$dest" "$2"; return; fi
    partial=$(mktemp "$dest.XXXXXXXX")
    if [[ -n ${CA_BUNDLE:-} ]]; then export CURL_CA_BUNDLE=$CA_BUNDLE; fi
    curl --proto '=https' --proto-redir '=https' -fLsS --retry 2 -o "$partial" "$1"
    verify "$partial" "$2"
    mv "$partial" "$dest"
}

stage() {
    local flag
    for flag in "$@"; do
        [[ $flag == --go || $flag == --python || $flag == --squashfuse || $flag == --seccomp ]] || die "Usage: ./check fetch [--go] [--python] [--squashfuse] [--seccomp]"
    done
    fetch "https://github.com/apptainer/apptainer/releases/download/v$VERSION/$ARCHIVE" "$SOURCE_SHA"
    for flag in "$@"; do
        case $flag in
            --go) fetch "https://dl.google.com/go/$GO_ARCHIVE" "$GO_SHA" ;;
            --seccomp)
                fetch "https://github.com/seccomp/libseccomp/releases/download/v$SECCOMP_VERSION/$SECCOMP_ARCHIVE" "$SECCOMP_SHA"
                ;;
            --squashfuse) fetch "https://github.com/vasi/squashfuse/archive/0.6.5/$SQUASH_ARCHIVE" "$SQUASH_SHA" ;;
            --python)
                fetch "$PIP_URL" "$PIP_SHA"
                fetch "$IDNA_URL" "$IDNA_SHA" ;;
        esac
    done
}
