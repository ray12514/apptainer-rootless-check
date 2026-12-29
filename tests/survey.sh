#!/usr/bin/env bash
# Exercise the actual GitHub paste and its offline classification on Linux.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 tools/make_paste.py --check
grep -Fxq "target=$(sed -n 's/^VERSION=//p' scripts/release.sh)" survey.sh
grep -Fq "Need Go >=$(sed -n 's/^minimum=//p' survey.sh)." scripts/build.sh
if [[ $(uname -s) != Linux || $EUID == 0 ]]; then
    echo "Run as a normal Linux user for the interactive survey fixtures."
    exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
# shellcheck disable=SC2016
sed -n '/^```bash$/,/^```$/{ /^```/d; p; }' SURVEY.md > "$tmp/paste"
bash -n "$tmp/paste"
mkdir "$tmp/bin" "$tmp/home" "$tmp/work dir"
for tool in awk bash cat cp cut date grep gzip head id mktemp readlink rm rmdir sed sha256sum sort tar tee true uname; do
    ln -s "$(type -P "$tool")" "$tmp/bin/$tool"
done
cat > "$tmp/bin/go" <<'EOF'
#!/bin/bash
[[ $GOTOOLCHAIN == local && $GOPROXY == off && $GOWORK == off ]] || exit 9
if [[ $2 == -m ]]; then printf '%s:\tgo1.21.0\n' "$3"
else echo "go version $FIXTURE linux/amd64"; fi
EOF
cat > "$tmp/bin/findmnt" <<'EOF'
#!/bin/bash
if [[ $5 == /tmp ]]; then echo "tmpfs rw,nodev,noexec"; else echo "xfs rw,nodev"; fi
EOF
chmod +x "$tmp"/bin/{go,findmnt}
trial() {
    local version=$1
    (cd "$tmp" && env -i TERM=dumb HISTFILE=/dev/null INPUTRC=/dev/null HOME="$tmp/home" \
        PATH="$tmp/bin" FIXTURE="$version" bash --noprofile --norc -i \
        < <(printf 'WORKDIR="%s/work dir"\n' "$tmp"; cat paste; echo "echo \"PARENT \$GOPROXY\"") >result 2>prompts)
    grep -Fxq 'PARENT ' "$tmp/result"
}
out=$tmp/result
trial go1.25.13
grep -q 'No reference is needed' "$out"
grep -q 'Choose an approved Go' "$out"
grep -q 'Namespace creation is untested' "$out"
grep -q 'Supply libseccomp' "$out"
grep -Eq '  /tmp +noexec' "$out"
grep -Eq '  scratch +ok' "$out"
grep -Fq "Private report   $tmp/work dir/apptainer-survey." "$out"
[[ $(stat -c %a "$tmp/work dir"/apptainer-survey.*) == 600 ]]
! grep -q 'namespace control is zero' "$out" || grep -qE '(user|mount|clone)=0( |$)' "$out"

cat > "$tmp/bin/apptainer" <<'EOF'
#!/bin/bash
case "$*" in
    version) echo 1.3.6-site ;;
    'buildcfg APPTAINER_SUID_INSTALL') echo 0 ;;
    'help build') printf 'Options:\n      --data[=true|false]   backport\n      --overlay-extra   unrelated\n' ;;
    'help exec') printf '  -u, --userns[=true|false]    test\n' ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/rpm" <<'EOF'
#!/bin/bash
[[ $1 == -qf && $2 == --qf ]] || exit 2
echo 'apptainer 0:1.3.6-7.x86_64 vendor=fixture source=test.src.rpm'
EOF
cat > "$tmp/bin/pkg-config" <<'EOF'
#!/bin/bash
case $1 in
    --modversion) echo 2.6.2 ;;
    --variable=includedir) echo "$PWD" ;;
    --atleast-version=2.3.1) exit 0 ;;
esac
EOF
touch "$tmp/seccomp.h"
chmod +x "$tmp"/bin/{apptainer,rpm,pkg-config}
for tool in gcc make mksquashfs; do ln -s "$(type -P true)" "$tmp/bin/$tool"; done
trial go1.26.9
grep -q 'Choose an approved Go' "$out"
trial go1.26.10-1.el9
grep -q 'source=candidate' "$out"
grep -q 'Compiler recorded in CLI  go1.21.0' "$out"
grep -q 'Owning RPM  apptainer 0:1.3.6-7' "$out"
grep -Eq 'build --data +listed' "$out"
grep -Eq 'build --overlay +unlisted' "$out"
grep -Eq 'exec --userns +listed' "$out"
if grep -q 'Supply libseccomp' "$out"; then exit 1; fi
[[ -z $(find "$tmp" -name '.ap-test.*' -print) ]]
mkdir -p "$tmp/work/libseccomp"
touch "$tmp/work/squashfuse.sha256"
trial go1.27.0
grep -q 'Private libseccomp directory already present' "$out"
grep -q 'Private SquashFUSE manifest present' "$out"
if grep -Eq 'Supply (libseccomp|SquashFUSE)' "$out"; then exit 1; fi
cat > "$tmp/bin/apptainer" <<'EOF'
#!/bin/bash
echo 'error while loading shared libraries: libseccomp.so.2: cannot open shared object file' >&2
exit 127
EOF
trial go1.27.0
grep -Fq 'CLI loader needs libseccomp.so.2' "$out"
grep -Eq 'build --overlay +unknown' "$out"
echo "PASS standalone paste, old and new Go, RPM, backported flag, nodev, noexec and private reports"
