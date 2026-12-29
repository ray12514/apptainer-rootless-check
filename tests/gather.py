"""Use a fake ssh executable and disposable kit trees. No network or SSH server."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]
FLEET = runpy.run_path(str(REPO / "discovery/fleet.py"))


def invoke(*args, ok=True):
    p = subprocess.run([sys.executable, "-I", "-S", "discovery/gather.py"] + list(args),
                       cwd=str(root), env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, timeout=10, universal_newlines=True)
    assert (p.returncode == 0) == ok, (args, p.stdout, p.stderr)
    return p.stdout


def write(site, day, **extra):
    lane = dict(result="BLOCKED", reason="FUSE device unavailable", sha256="b" * 64,
                go="go1.26.10", provider="redhat-native-auto", version="1.6.1")
    image = dict(kind="plain", sha256="a" * 64, system=lane, rpm=lane, build=lane)
    record = dict(site=site, schema=FLEET["SCHEMA"], utc="2026-02-{:02d}T01:02:03Z".format(day),
                  images=[image], method="run", os="sles 15.7", arch="x86_64", host_fips="1",
                  source_sha256="c" * 64, notes=[])
    record.update(extra)
    return save(record)


def save(record):
    record["record_sha256"] = FLEET["digest"](record)
    site = record["site"]
    path = remote / (site + "-" + record["utc"].replace(":", "") + "-" + record["record_sha256"][:12] + ".json")
    path.write_text(json.dumps(record))
    return path


def result(alias, status, new=0, dupe=0, rejected=0):
    rows = [line.split("\t") for line in (out / "gather-status.tsv").read_text().splitlines()[1:]]
    assert any(row[1:6] == [alias, status, str(new), str(dupe), str(rejected)] for row in rows), rows


os.umask(0o077)
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    kit = root / "kit"
    remote = kit / "fleet-results"
    remote.mkdir(parents=True)
    out = root / "fleet-results"
    log = root / "calls"
    config = root / "fleet.local.json"
    (root / "discovery").mkdir()
    for script in ("gather.py", "fleet.py"):
        shutil.copy2(REPO / "discovery" / script, root / "discovery")
    ssh = root / "ssh"
    ssh.write_text("#!" + sys.executable + "\n" + r'''
import os, shlex, sys
assert {"-T", "StrictHostKeyChecking=yes", "BatchMode=yes", "ForwardAgent=no"} <= set(sys.argv)
with open("calls", "a") as stream:
    stream.write(sys.argv[-2] + "\n")
if sys.argv[-2] == "slow":
    import time
    time.sleep(5)
if sys.argv[-2] == "down":
    sys.exit(255)
if sys.argv[-2] == "oversize":
    os.write(1, b"x" * 5000000)
    sys.exit()
args = shlex.split(sys.argv[-1])
assert args[:5] == ["python3", "-I", "-S", "-B", "-c"]
print("Login banner", flush=True)
os.execv(sys.executable, [sys.executable] + args[1:])
''')
    ssh.chmod(0o700)
    # Only the mock executable is on PATH, even if a test fails.
    env = dict(PATH=str(root), HOME=str(root))
    sites = dict(one=dict(ssh="login", directory="kit"), two=dict(ssh="alias", directory=str(kit)),
                 three=dict(ssh="down", directory="kit"), four=dict(ssh="oversize", directory="kit"))
    for entry in (dict(ssh="-oProxyCommand", directory="kit"), dict(ssh="login", directory="../kit"),
                  dict(ssh="login", directory="kit;touch foo"), dict(ssh="login", directory="kit", password="bad")):
        config.write_text(json.dumps(dict(sites=dict(one=entry))))
        invoke("--pull", ok=False)
    config.write_text(json.dumps(dict(sites=sites)))
    config.chmod(0o644)
    invoke("--pull", ok=False)
    config.chmod(0o600)
    invoke("--pull", "absent", ok=False)
    assert "Preview" in invoke() and "login" in invoke("--plan", "one")
    assert not out.exists() and not log.exists()

    invoke("--pull", "three", ok=False)
    assert "ERROR" in (out / "SUMMARY.md").read_text()
    assert "PENDING" in (out / "REPORT.md").read_text()
    log.write_text("")

    first = write("one", 1)
    write("one-more", 1)
    second = write("two", 1)
    original = {p.name: p.read_bytes() for p in remote.iterdir()}
    invoke("--pull", "one", "one")
    assert log.read_text() == "login\n"
    result("one", "OK", new=1)
    result("three", "ERROR")
    assert {p.name for p in out.glob("*.json")} == {first.name}
    assert (out / first.name).stat().st_mode & 0o777 == 0o600
    assert original == {p.name: p.read_bytes() for p in remote.iterdir()}

    latest = write("one", 2)
    invoke("--pull", ok=False)
    result("one", "OK", new=1, dupe=1)
    result("two", "OK", new=1)
    result("three", "ERROR")
    result("four", "ERROR")
    report = (out / "REPORT.md").read_text()
    assert "sles 15.7" in report and "FUSE device unavailable" in report
    latest.unlink()
    invoke("--pull", "one", ok=False)
    result("one", "STALE", dupe=1)
    assert (out / latest.name).is_file()

    write("two", 2).write_text('{"tampered":true}')
    write("two", 3, schema="apptainer-unknown")
    wrong = write("other", 4)
    wrong.rename(remote / wrong.name.replace("other-", "two-"))
    write("two", 5, notes=["/private/should-not-be-transferred"])
    (remote / "two-2026-02-06T010203Z-aaaaaaaaaaaa.json").symlink_to(first)
    invoke("--pull", "two", ok=False)
    result("two", "PARTIAL", dupe=1, rejected=5)
    result("one", "STALE", dupe=1)
    assert len(list(out.glob("*.json"))) == 3
    for path in remote.glob("two-*.json"):
        path.unlink()
    invoke("--pull", "two", ok=False)
    result("two", "EMPTY")
    assert (out / second.name).is_file()
    (out / first.name).write_text("unchanged")
    invoke("--pull", "one", ok=False)
    assert (out / first.name).read_text() == "unchanged"
    mock = root / "discovery/gather.py"
    mock.write_text(mock.read_text().replace("TIMEOUT = 120", "TIMEOUT = 1"))
    sites["three"]["ssh"] = "slow"
    config.write_text(json.dumps(dict(sites=sites)))
    invoke("--pull", "three", ok=False)
    result("three", "TIMEOUT")

    # A second supported schema travels through the same reader and loader.
    app = save(dict(schema="apptainer-application-v1", site="two", utc="2026-02-03T01:02:03Z",
                    parent_sha256=json.loads((out / second.name).read_text())["record_sha256"],
                    role="build", cli_sha256="b" * 64, sif_sha256="c" * 64, stage="two", result="PASS",
                    reason="Workload completed", nodes=2, ranks=2, sum=3, test_sha256="d" * 64,
                    overlay="default", host_fips="1", os="sles 15.7", arch="x86_64", mpi_family="mpich"))
    (out / first.name).unlink()
    invoke("--pull", "two")
    result("two", "OK", new=1)
    assert (out / app.name).is_file()
print("PASS offline gather preview, SSH arguments, partial pulls, historical receipts and integrity checks")
