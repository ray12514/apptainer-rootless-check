"""Generate the GitHub copy block from an explicit list of distributable files."""
import hashlib
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
FILES = """
.gitignore check submit finish survey.sh site.example.sh site-cases.example
jobs/finish.slurm scripts/results.sh src/snapshot.py
scripts/assess.sh scripts/packages.sh scripts/research.sh src/lj.in examples/research.def
scripts/rpm.sh scripts/installed.sh scripts/apptainer-site.spec scripts/workloads.sh
scripts/compute.sh jobs/compute.slurm jobs/compute.pbs src/status.py
scripts/release.sh scripts/build.sh scripts/runtime.sh scripts/python.sh
scripts/mpi.sh scripts/compare.sh scripts/report.sh
src/fips.go src/fips_redhat.go src/mpi.c src/pack_python.py src/python_check.py
jobs/build.slurm jobs/build.pbs jobs/one.slurm jobs/one.pbs jobs/two.slurm jobs/two.pbs
""".split()

HEADER = """# Copy the kit into Bash

Use the **copy button** on the one block below. Paste into Bash in a writable, executable project directory. Press Enter if needed. If the paste stops halfway, press Ctrl+C and use the download or transfer option in [START-HERE.md](START-HERE.md).

This writes the scripts, source files and job templates into a **new** `apptainer-rootless-check` directory. It checks the files and stops. It never downloads dependencies, builds software, changes shell settings in your login session or submits jobs. The large source archives still need an approved download or transfer.

After `PASS setup` run `cd apptainer-rootless-check && ./check fetch` to download and verify the source, then go to [START-HERE.md, Step 2](START-HERE.md#2-load-your-site-environment). [Generator](tools/make_paste.py)

```bash
bash <<'END_APPTAINER_KIT'
set -euo pipefail
umask 077
mkdir apptainer-rootless-check
cd apptainer-rootless-check
mkdir scripts src jobs dist examples
"""


def render():
    parts = [HEADER]
    hashes = []
    for name in FILES:
        data = (ROOT / name).read_bytes()
        source = data.decode("utf-8")
        if not source.endswith("\n") or any(line in {"END_FILE", "END_APPTAINER_KIT", "```"}
                                              for line in source.splitlines()):
            raise ValueError(name)
        # Interactive Bash may use literal tabs for completion during paste.
        writer = "cat"
        if "\t" in source:
            if "@TAB@" in source:
                raise ValueError(name)
            writer = r"sed $'s/@TAB@/\t/g'"
            source = source.replace("\t", "@TAB@")
        parts.append(f"{writer} > '{name}' <<'END_FILE'\n{source}END_FILE\n")
        hashes.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")
    parts.append("sha256sum -c <<'END_HASHES'\n")
    parts.extend(hashes)
    parts.append("""END_HASHES
chmod 700 check submit finish survey.sh scripts/report.sh jobs/*
echo 'PASS setup'
END_APPTAINER_KIT
```
""")
    return "".join(parts)


def survey():
    script = (ROOT / "survey.sh").read_text(encoding="utf-8")
    if "\t" in script or {"END_APPTAINER_SURVEY", "```"}.intersection(script.splitlines()):
        raise ValueError("survey.sh contains an unsafe paste delimiter or a tab")
    header = (ROOT / "tools/survey-header.md").read_text(encoding="utf-8")
    return (header.rstrip() + "\n\n```bash\n"
            "WORKDIR=\"${WORKDIR:-}\" bash <<'END_APPTAINER_SURVEY'\n"
            + script + "END_APPTAINER_SURVEY\n```\n")


if __name__ == "__main__":
    if sys.argv[1:] not in ([], ["--check"]):
        raise SystemExit("Usage: python3 tools/make_paste.py [--check]")
    for name, content in (("PASTE.md", render()), ("SURVEY.md", survey())):
        target = ROOT / name
        if sys.argv[1:]:
            if target.read_bytes() != content.encode("utf-8"):
                raise SystemExit(f"{name} has drifted. Run python3 tools/make_paste.py")
        else:
            target.write_text(content, encoding="utf-8")
