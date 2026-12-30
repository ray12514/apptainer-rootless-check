"""Run one optional workload against a measured local runtime."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import runpy
import shutil
import stat
import subprocess
import sys
import tempfile

fleet = runpy.run_path(str(Path(__file__).with_name("fleet.py").resolve()))
ROOT, OUT, HASH = fleet["ROOT"], fleet["OUT"], fleet["HASH"]
require, digest = fleet["require"], fleet["digest"]
COUNTS = {"python": (1, 0, 0), "https": (1, 0, 0), "one": (1, 2, 3), "two": (2, 2, 3)}
CODE = ("discovery/portable.sh", "discovery/portable_mpi.py", "discovery/mirror.py", "scripts/build.sh",
        "discovery/stack.py", "discovery/fips_probe.py",
        "scripts/runtime.sh", "scripts/mpi.sh", "scripts/python.sh", "scripts/release.sh",
        "src/python_check.py")


def sha(path):
    require(path.is_file(), "Expected a regular file")
    hasher = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            hasher.update(block)
    return hasher.hexdigest()


def test_digest():
    inputs = {name: sha(ROOT / name) for name in CODE + ("discovery/application.py",)}
    inputs["mpi_target"] = os.environ.get("FLEET_MPI_MODE", "observe")
    return digest(inputs)


def baseline(site, role):
    requested = os.environ.get("BASELINE_SHA256")
    matches = {}
    for path in OUT.glob("*.json"):
        record = fleet["load"](path)
        if record["site"] == site and record["schema"] == fleet["SCHEMA"]:
            key = digest(record)
            if not requested or key == requested:
                matches[key] = record
    require(matches, "No matching login baseline for this site")
    record = fleet["latest"](matches.values())
    require(record, "Multiple latest baselines. Select one full BASELINE_SHA256.")
    # A collected trial may contain a second image and an older 'original' build.
    lanes = [image[role] for image in record["images"]]
    identities = {(row.get("sha256"), row.get("overlay")) for row in lanes}
    require(len(identities) == 1, "Ambiguous runtime identity across the selected baseline")
    cli, overlay = identities.pop()
    require(re.fullmatch(HASH, cli or "") and overlay in ("driver", "default"),
            "The selected baseline lacks this runtime or its overlay selection")
    starters = {row.get("starter_sha256") for row in lanes} - {None, "", "unknown"}
    require(len(starters) <= 1 and all(re.fullmatch(HASH, s) for s in starters), "Ambiguous starter identity")
    return record, cli, overlay, next(iter(starters), "")


def executable(work, role, record, expected):
    explicit = os.environ.get("FLEET_APP")
    if explicit or role == "system":
        selected = explicit or os.environ.get("SYSTEM_APPTAINER") or shutil.which("apptainer")
        require(selected and os.path.isabs(selected), "Set FLEET_APP to an absolute local executable")
        return Path(selected).resolve()
    # Candidate locations come from the local kit layout only, never from JSON.
    if record["method"] == "run":
        parent = digest(record)
        suffix = "source/install/bin/apptainer" if role == "build" else "rpm/prefix/bin/apptainer"
        candidates = [p.parent / suffix for p in work.glob("fleet.????????/baseline.sha256")
                      if p.resolve() == p and p.is_file() and p.read_text().strip() == parent]
    elif role == "build":
        candidates = [work / "install/bin/apptainer"] + list(work.glob("native.????????/install/bin/apptainer"))
    else:
        # Several attempts may have extracted exactly the same RPM. Match the
        # original comparison time, not the most recently used private prefix.
        stamp = "start_utc\t" + record["utc"]
        candidates = [p / "prefix/bin/apptainer" for p in work.glob("finish.????????/rpm-discovery.????????")
                      if p.resolve() == p and stamp in fleet["text"](p / "findings.tsv").splitlines()]
    found = [p for p in candidates if p.is_file() and p.resolve() == p and sha(p) == expected]
    require(len(found) == 1, "Set FLEET_APP to the exact recorded executable")
    return found[0]


def platform_fields():
    os_release = fleet["text"](Path("/etc/os-release"))
    distro = fleet["field"](r'^ID=["\x27]?([a-zA-Z0-9_.-]+)', os_release)
    release = fleet["field"](r'^VERSION_ID=["\x27]?([0-9.]+)', os_release)
    return dict(os=distro + " " + release, arch=platform.machine())


def observations(row, log):
    compute = row["stage"] in ("one", "two")
    count = 2 if compute else 1

    def agree(values):
        if len(values) != count:
            return "unknown"
        return values[0] if len(set(values)) == 1 else "mixed"

    readings = re.findall(
        r"^PYTHON_FIPS openssl=([0-9.]+|unknown) enabled=([01]|unknown) sha256=(PASS|FAIL) "
        r"tls=(PASS|FAIL) ca=(PASS|FAIL|SKIP) hashlib_fips=([01]|unknown)$", log, re.M)
    fields = ("openssl", "tls_fips", "sha256_test", "tls_context", "ca_load", "hash_fips")
    for index, key in enumerate(fields):
        row[key] = agree([r[index] for r in readings])
    go = re.findall(r"^IMAGE_GO_CONTROL=(PASS|FAIL|BLOCKED|UNTESTED)$", log, re.M)
    row["image_go"] = agree(go)
    if os.environ.get("FLEET_PROBE_SHA"):
        row["go_probe_sha256"] = os.environ["FLEET_PROBE_SHA"]
    if not compute:
        return
    if row.get("scope") == "nonmpi":
        row["launcher"] = fleet["field"](r"^NONMPI_LAUNCH=(slurm-none|pbsdsh)$", log)
        return
    row["launcher"] = fleet["field"](r"^MPI_LAUNCH=(custom|mpiexec|slurm-[A-Za-z0-9_+-]{1,40})$", log)
    stack = re.findall(
        r"^RANK_STACK rank=([01]) family=([a-z-]+) mpi=([a-z-]+) fabric=([a-z-]+) "
        r"mpi_sha=([a-f0-9]{64}|unknown) fabric_sha=([a-f0-9]{64}|unknown) "
        r"pe=([a-z]+) module=([a-z]+)$", log, re.M)
    if len(stack) == 2 and {s[0] for s in stack} == {"0", "1"}:
        row["rank_stack"] = [list(v) for v in sorted(stack)]
        row["mpi_family"] = agree([s[1] for s in stack])


def interpret(row, log, rc):
    # Strip only recognized two-task launcher prefixes in private log copies.
    log = re.sub(r"^(?:[01]:\s*|\[[01]\]\s*)", "", log, flags=re.M)
    flags = set(re.findall(r"^host_fips=(\S+) require_host_fips=1$", log, re.M))
    if flags in ({"0"}, {"1"}):
        row["host_fips"] = flags.pop()
    bundles = set(re.findall(r"^CA bundle SHA-256 (" + HASH + r")$", log, re.M))
    if len(bundles) == 1:
        row["ca_sha256"] = bundles.pop()
    vendors = re.findall(r"MPI_LIBRARY rank=[01] .*? vendor=(.*)$", log, re.M)
    families = {next((name for key, name in (("cray", "cray-mpich"), ("intel", "intel-mpi"),
                                             ("open mpi", "openmpi"), ("mpich", "mpich"))
                      if key in vendor.lower()), "unknown") for vendor in vendors}
    if len(families) == 1:
        row["mpi_family"] = families.pop()
    # Keep versions and OS identifiers without exporting hostnames or library paths.
    hosts = re.findall(r"^RANK_OS=([a-zA-Z0-9_.-]+ [0-9.]+)$", log, re.M)
    if len(hosts) == 2:
        row["compute_os"] = ", ".join(sorted(set(hosts)))
    versions = re.findall(r"MPI_LIBRARY rank=([01]) mpi4py=([0-9.]+) vendor=.*? version=([0-9.]+)(?: |$)", log, re.M)
    if len(versions) == 2 and {v[0] for v in versions} == {"0", "1"}:
        row["mpi4py"] = ", ".join(sorted({v[1] for v in versions}))
        row["mpi_version"] = ", ".join(sorted({v[2] for v in versions}))
    modes = set(re.findall(r"^overlay_mode=(\S+)$", log, re.M))
    expected = {"driver"} if row["overlay"] == "driver" else {"auto", "site"}
    stage = row["stage"]
    portable = row.get("scope", "portable") == "portable"
    nonmpi = row.get("scope") == "nonmpi"
    if portable or nonmpi:
        observations(row, log)
    nodes, ranks, total = COUNTS[stage]
    if row.get("scope") == "smoke" or nonmpi:
        ranks = total = 0
    marker = "PORTABLE_RESULT=PASS stage={} sif_sha256={} nodes={} ranks={} sum={}".format(
        stage, row["sif_sha256"], nodes, ranks, total)
    lines = log.splitlines()
    if row["host_fips"] != "1":
        row["reason"] = "Host FIPS gate unavailable or failed"
    elif modes - expected:
        row["reason"] = "Overlay changed during execution"
    elif rc or not lines or lines[-1] != marker or sum(s.startswith("PORTABLE_RESULT=") for s in lines) != 1:
        row.update(result="FAIL", reason="Workload failed or completion evidence missing")
        if "Expected one MPI world" in log:
            row["reason"] = "MPI did not form a two-rank world. Check launcher and PMI compatibility."
        elif "error while loading shared libraries" in log or "cannot load MPI library" in log:
            row["reason"] = "A required library could not load. Check ABI, binds and dependencies."
    elif (stage in ("python", "https") or nonmpi) and "ca_sha256" not in row:
        row.update(result="FAIL", reason="CA bundle evidence missing or inconsistent")
    else:
        if portable and stage in ("one", "two"):
            row["collective"] = "PASS"
            if not fleet["target_met"](row):
                row.update(result="FAIL", reason="Collective passed. Requested MPI stack unconfirmed on both ranks.")
                return
        row.update(result="PASS", reason="Workload completed", nodes=nodes, ranks=ranks, sum=total)


def run(site, role, stage):
    work = Path(os.environ["WORK"])
    for folder in (work, OUT):
        s = folder.lstat()
        require(folder.is_absolute() and stat.S_ISDIR(s.st_mode) and s.st_uid == os.getuid()
                and not s.st_mode & 0o077, "Use private WORK and fleet-results directories")
    record, cli, overlay, starter = baseline(site, role)
    image = Path(os.environ.get("RESEARCH_SIF", ""))
    expected = os.environ.get("RESEARCH_SHA256", "")
    require(re.fullmatch(HASH, expected), "Supply the trusted RESEARCH_SHA256 for your common SIF")
    row = dict(schema=fleet["APPLICATION"], site=site, utc=datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
               scope=os.environ.get("FLEET_TEST_SCOPE", "portable"),
               parent_sha256=digest(record), role=role, cli_sha256=cli, sif_sha256=expected, stage=stage,
               result="BLOCKED", reason="Runtime selection failed", nodes=0, ranks=0, sum=0,
               test_sha256=test_digest(), overlay=overlay, host_fips="unknown", mpi_family="unknown",
               **platform_fields())
    trial = Path(tempfile.mkdtemp(prefix="application.", dir=str(work)))
    if row["scope"] in ("portable", "nonmpi"):
        row["mpi_target"] = os.environ.get("FLEET_MPI_MODE", "observe")
    if row["scope"] in ("smoke", "control") and stage in ("one", "two"):
        require(record["images"][0]["sha256"] == expected, "Compute control differs from login control")
    if stage == "https":
        row["wheel_source"] = "site mirror" if os.environ.get("PORTABLE_WHEEL_URL") else "public"
    log = trial / "run.log"
    print("Private log", log, flush=True)
    try:
        app = executable(work, role, record, cli)
        require(os.access(str(app), os.X_OK) and sha(app) == cli, "Runtime identity changed")
        row["reason"] = "Application SIF missing or digest mismatch"
        require(image.is_absolute() and sha(image) == expected, "Check the selected image and digest")
        row["reason"] = "Application settings conflict with the selected baseline"
        mode = "driver" if overlay == "driver" else "auto"
        require(os.environ.get("OVERLAY_MODE") in (None, "", mode), "Overlay selection changed")
        require(os.environ.get("REQUIRE_HOST_FIPS") == "1", "Keep the FIPS gate enabled")
        require(stage != "https" or os.environ.get("FLEET_OFFLINE") != "1", "Offline mode selected")
        env = dict(os.environ, APP=str(app), ROOT=str(ROOT), WORK=str(trial), SIF=str(image),
                   SIF_SHA256=expected, OVERLAY_MODE=mode, EXPECTED_APP_SHA256=cli,
                   EXPECTED_STARTER_SHA256=starter)
        if row["scope"] == "control" and stage in ("one", "two"):
            row["reason"] = "Local MPI probe missing or changed"
            source = Path(os.environ["FLEET_LOCAL_MPI"])
            check = sha(source)
            require(check == os.environ["FLEET_LOCAL_MPI_SHA"], row["reason"])
            (trial / "mpi").mkdir()
            binary = trial / "mpi/proof"
            shutil.copy2(source, binary)
            require(sha(binary) == check, row["reason"])
            (trial / "mpi.sha256").write_text(check + "  " + str(binary) + "\n")
            row["mpi_probe_sha256"] = check
        row["reason"] = "Workload could not start"
        with log.open("xb") as output:
            rc = subprocess.call(["bash", "discovery/portable.sh", stage], cwd=str(ROOT), env=env,
                                 stdout=output, stderr=subprocess.STDOUT)
        row["reason"] = "Inputs changed during execution"
        require(sha(app) == cli and sha(image) == expected and test_digest() == row["test_sha256"],
                "Identity check failed after execution")
        interpret(row, fleet["text"](log), rc)
    except (OSError, ValueError) as exc:
        with log.open("a", encoding="utf-8") as output:
            print(exc, file=output)
    fleet["validate"](row)
    row["record_sha256"] = digest(row)
    path = OUT / "{}-{}-{}.json".format(site, row["utc"].replace(":", ""), row["record_sha256"][:12])
    fleet["atomic"](path, json.dumps(row, indent=2, sort_keys=True) + "\n")
    print(stage, row["result"], row["reason"])
    print("Application record", path)
    fleet["report"]([])
    return 0 if row["result"] == "PASS" else 1


if __name__ == "__main__":
    os.umask(0o077)
    try:
        require(os.getuid() == os.geteuid() != 0 and len(sys.argv) == 4 and re.fullmatch(fleet["SITE"], sys.argv[1])
                and sys.argv[2] in fleet["ROLES"] and sys.argv[3] in COUNTS, "Expected a non-root site, role and stage")
        sys.exit(run(*sys.argv[1:]))
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit("Cannot run application. " + str(error))
