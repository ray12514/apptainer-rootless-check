"""Check application receipts using synthetic inputs and an isolated fake launcher."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]
FAKE = r"""
set -eu
echo "private file $SIF"
[[ $APP == "$WANT" && $EXPECTED_APP_SHA256 == "$WANT_SHA" && $EXPECTED_STARTER_SHA256 == "$START" ]]
[[ $WORK == "$BASE"/application.* && $ROOT == "$PWD" && $REQUIRE_HOST_FIPS == 1 ]]
if [[ $MODE == host ]]; then echo 'host_fips=0 require_host_fips=1'; exit 1; fi
echo 'host_fips=1 require_host_fips=1'
echo "overlay_mode=$OVERLAY_MODE"
nodes=1 ranks=0 sum=0
case $1 in
  python|https) if [[ $MODE != noca ]]; then echo "CA bundle SHA-256 $CA"; fi ;;
  one|two) ranks=2 sum=3
    if [[ $1 == two ]]; then nodes=2; fi
    for rank in 0 1; do
        echo 'RANK_OS=sles 15.7'
        echo "MPI_LIBRARY rank=$rank mpi4py=4.1 vendor=MPICH version=4.0 Cray MPICH"
    done ;;
esac
case $MODE in
  image) echo changed >> "$SIF" ;;
  cli) echo changed >> "$APP" ;;
  overlay) echo overlay_mode=driver ;;
  wrong) sum=8 ;;
esac
echo "PORTABLE_RESULT=PASS stage=$1 sif_sha256=$SIF_SHA256 nodes=$nodes ranks=$ranks sum=$sum"
if [[ $MODE == trailing ]]; then echo extra; fi
if [[ $MODE == fail ]]; then exit 2; fi
"""


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(data)
    path.chmod(0o700)
    return path


def save(day, site="first", method="run", measured=None, missing=False):
    entry = dict(schema="apptainer-login-v1", site=site, method=method, os="rhel 9.6", arch="x86_64",
                 host_fips="1", source_sha256="c" * 64, utc="2025-01-{}T00:00:00Z".format(day))
    if measured:
        entry["measured_utc"] = "2025-01-{}T00:00:00Z".format(measured)
    image = dict(kind="plain", sha256="d" * 64)
    for role, app in paths.items():
        image[role] = dict(version="1.6.1", sha256=sha(app), starter_sha256=env["START"], go="go1.26.10",
                           provider="redhat-native-auto", result="PASS", reason="ok", rpm_sha256="e" * 64,
                           overlay="driver" if role == "rpm" else "default")
    if missing:
        image["build"].update(result="BLOCKED", sha256=None)
    entry["images"] = [image]
    key = entry["record_sha256"] = kit["digest"](entry)
    put(out / (site + "-" + key[:12] + ".json"), json.dumps(entry))
    if method == "run" and site == "first" and not missing:
        put(session / "baseline.sha256", key + "\n")
    return key


def run(stage="python", role="build", status="PASS", **settings):
    cfg = dict(env, WANT=str(paths[role]), WANT_SHA=sha(paths[role]))
    cfg.update(settings)
    proc = subprocess.run([sys.executable, "-I", "-S", "discovery/application.py", "first", role, stage],
                          cwd=str(root), env=cfg, universal_newlines=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    assert (proc.returncode == 0) == (status == "PASS"), (proc.stdout, proc.stderr)
    if status is None:
        assert "Application record" not in proc.stdout and "Cannot run application" in proc.stderr
        return
    path = Path(proc.stdout.split("Application record ")[1].splitlines()[0])
    assert path.parent == out and path.stat().st_mode & 0o777 == 0o600 and str(root) not in path.read_text()
    row = kit["fleet"]["load"](path)
    assert (row["stage"], row["role"], row["result"]) == (stage, role, status), row
    if status != "PASS":
        assert row["nodes"] == row["ranks"] == row["sum"] == 0
    return row


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    out, work = root / "fleet-results", root / "work"
    for path in (out, work, root / "discovery"):
        path.mkdir(mode=0o700)
    for file in ("fleet.py", "application.py"):
        shutil.copyfile(REPO / "discovery" / file, root / "discovery" / file)
    kit = runpy.run_path(str(root / "discovery/application.py"))
    sha = kit["sha"]
    for name in kit["CODE"]:
        put(root / name, FAKE if name == "discovery/portable.sh" else "")
    session = work / "fleet.12345678"
    paths = dict(build=put(session / "source/install/bin/apptainer", "build"),
                 rpm=put(session / "rpm/prefix/bin/apptainer", "rpm"),
                 system=put(root / "system/bin/apptainer", "system"))
    image = put(root / "common.sif", "common")
    env = dict(PATH=os.environ["PATH"], WORK=str(work), BASE=str(work), START="a" * 64, CA="f" * 64, MODE="",
               SYSTEM_APPTAINER=str(paths["system"]), RESEARCH_SIF=str(image), RESEARCH_SHA256=sha(image),
               REQUIRE_HOST_FIPS="1")
    save("09", "other")
    parent = save("02")
    rows = [run(s) for s in ("python", "https", "one", "two")]
    assert len({r["test_sha256"] for r in rows}) == 1
    assert all(r["parent_sha256"] == parent and r["sif_sha256"] == sha(image) for r in rows)
    assert rows[1]["ca_sha256"] == env["CA"] and rows[3]["mpi_family"] == "cray-mpich"
    assert rows[3]["compute_os"] == "sles 15.7" and rows[3]["mpi_version"] == "4.0"
    assert rows[1]["wheel_source"] == "public"
    assert run("https", PORTABLE_WHEEL_URL="https://example.invalid/")["wheel_source"] == "site mirror"
    assert run(role="rpm")["overlay"] == "driver"
    assert run(role="system")["cli_sha256"] == sha(paths["system"])
    for mode in ("noca", "fail", "trailing", "wrong"):
        run(status="FAIL", MODE=mode)
    for mode in ("host", "overlay", "cli", "image"):
        run(status="BLOCKED", MODE=mode)
        put(paths["build"], "build")
        put(image, "common")
    run(status="BLOCKED", FLEET_APP=str(paths["rpm"]))
    run(status="BLOCKED", OVERLAY_MODE="driver")
    run("https", status="BLOCKED", FLEET_OFFLINE="1")
    run(status=None, RESEARCH_SHA256="")
    paths["build"] = put(work / "native.abcdefgh/install/bin/apptainer", "native")
    for day in ("02", "01"):
        folder = work / ("finish.abcdefgh/rpm-discovery.ABCDEF" + day)
        put(folder / "findings.tsv", "start_utc\t2025-01-{}T00:00:00Z\n".format(day))
        paths["rpm"] = put(folder / "prefix/bin/apptainer", "extracted")
    collected = save("01", method="collect", measured="03")
    assert run()["parent_sha256"] == run(role="rpm")["parent_sha256"] == collected
    save("03", method="collect")
    run(status=None)
    run(BASELINE_SHA256=collected)
    save("04", missing=True)
    run(status=None)
    run(BASELINE_SHA256=collected, FLEET_APP=str(paths["build"]))
    print("Application receipt checks passed")
