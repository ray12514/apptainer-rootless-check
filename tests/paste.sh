#!/usr/bin/env bash
# Exercise what a person copies out of the Markdown code block.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd -P)
python3 "$ROOT/tools/make_paste.py" --check
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
# Markdown code fences are literal backticks.
# shellcheck disable=SC2016
sed -n '/^```bash$/,/^```$/{ /^```/d; p; }' "$ROOT/PASTE.md" > paste.sh
bash -n paste.sh
# Interactive shells may treat a pasted tab as a completion request.
HISTFILE=/dev/null INPUTRC=/dev/null TERM=dumb bash --noprofile --norc -i \
    < paste.sh > transcript 2> prompts
grep -qx 'PASS setup' transcript
kit=apptainer-rootless-check
test -x "$kit/check"
"$kit/check" help | grep -F './check login'
(
    cd "$kit"
    test -x finish
    for name in .gitignore check submit finish survey.sh site.example.sh site-cases.example scripts/* src/* jobs/* examples/research.def; do
        cmp "$ROOT/$name" "$name"
    done
    [[ ! -e work && ! -e site.local.sh && -d dist ]]
)
# A second paste must leave an existing installation alone.
echo keep > "$kit/check"
if bash paste.sh > repeated 2>&1; then exit 1; fi
grep -qx keep "$kit/check"
mkdir damaged
(
    cd damaged
    sed 's/^VERSION=.*/VERSION=corrupted/' ../paste.sh > bad.sh
    if bash bad.sh > failed 2>&1; then exit 1; fi
    grep -Fq 'scripts/release.sh: FAILED' failed
    [[ ! -x $kit/check ]]
)
echo "PASS interactive paste, content checks and overwrite protection"
