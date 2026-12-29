"""Offline aggregation tests using only synthetic records in an isolated copy."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]
CLI = "b" * 64
SIF = "c" * 64
RPM = "d" * 64
DATE = "2026-04-01T00:00:00Z"


def execute(*args, ok=True):
    p = subprocess.run(args, cwd=str(root), universal_newlines=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert ok == (p.returncode == 0), (p.stdout, p.stderr)
    return p.stdout


def save(alias, kind="run", ok=True):
    return execute(sys.executable, "-I", "-S", "discovery/fleet.py", "save", alias, str(trial), kind, ok=ok)


def put(path, val):
    (trial / path).write_text(val)


def mock_lane(key, status="PASS", sha=SIF, overlay="default"):
    path = trial / key
    path.mkdir(exist_ok=True)
    values = dict(result=status, reason="ok" if status == "PASS" else "smoke", version="1.6.1",
                  go="go1.26.10 (Red Hat PRIVATE)", provider="redhat-native-auto",
                  sha256=CLI, sif_sha256=sha, overlay=overlay, rpm_sha256=RPM if key == "rpm" else "unknown")
    (path / "lane.tsv").write_text("".join("{}\t{}\n".format(k, v) for k, v in values.items()))
    (path / "run.log").write_text("selected_sif_sha256={}\ninside_uid={} host_userns=a inside_userns=b "
                                  "host_mntns=c inside_mntns=d\nWritable bind round trip passed on PRIVATE\n".format(
                                      sha, os.getuid()))


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    trial = root / "session"
    trial.mkdir()
    (root / "discovery").mkdir()
    shutil.copy2(REPO / "discovery/fleet.py", root / "discovery")
    shutil.copy2(REPO / "fleet", root)
    put("profile", "rhel 9.6\nx86_64\n{}\nplain\nepel9\nauto\n1.6.1\n".format(DATE))
    put("assessment.log", "host_fips=1 require_host_fips=1\nassessment=namespaces result=OBSERVED note=PRIVATE\n"
                          "action=libseccomp owner=USER_SPACE note=PRIVATE\n")
    put("image-digest", SIF)
    put("source-digest", "f" * 64)
    put("compile", "PASS")
    put("compile.log", "APPTAINER_SUID_INSTALL=0\n")
    for role in ("system", "rpm", "build"):
        mock_lane(role)
    out = root / "fleet-results"
    report = out / "REPORT.md"
    assert "MATCH" in save("one")
    first = next(out.glob("*.json"))
    assert "PRIVATE" not in first.read_text() and first.stat().st_mode & 0o777 == 0o600
    assert "MATCH" in save("one")
    assert len(list(out.glob("*.json"))) == 1
    mock_lane("rpm", "FAIL")
    put("profile", "sles 15.7\nx86_64\n{}\nplain\nlocal\nauto\n1.6.1\n".format(DATE))
    assert "DIFFER" in save("two", ok=False)
    assert "Sites 2" in report.read_text() and "shared by multiple sites — 1" in report.read_text()
    mock_lane("build", "FAIL")
    assert "BOTH FAIL" in save("three", ok=False)
    mock_lane("rpm", "BLOCKED")
    assert "OPEN" in save("four", ok=False)
    mock_lane("rpm", overlay="driver")
    assert "MIXED" in save("five", ok=False)
    mock_lane("build", sha=RPM)
    assert "Site record" not in save("invalid", ok=False)
    mock_lane("build")
    put("build/run.log", "No launch\n")
    assert "Site record" not in save("incomplete", ok=False)
    prior = json.loads(first.read_text())
    del prior["record_sha256"]
    img = prior["images"][0]
    img["original"] = dict(img["build"], result="FAIL", reason="Required OpenSSL backend unavailable")
    put("prior.json", json.dumps(prior))
    save("six", "collect")
    assert "Original build FAIL" in report.read_text()
    assert "PRIVATE" not in report.read_text()
    saved = report.read_text()
    execute("./fleet", "report")
    assert report.read_text() == saved
    files = list(out.glob("*.json"))
    execute("./fleet", "report", *[str(f) for f in files + files])
    assert report.read_text() == saved
    execute("./fleet", "report", str(first))
    one = report.read_text()
    assert "Sites 1" in one
    first.write_text(first.read_text().replace('"PASS"', '"FAIL"'))
    execute("./fleet", "report", ok=False)
    assert report.read_text() == one
print("PASS fleet report, identities, controls, blocked tests, deduplication and integrity")
