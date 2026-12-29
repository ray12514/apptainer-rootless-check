"""Exercise the snapshot command offline, including hostile paths."""
from hashlib import sha256
from pathlib import Path
import os
import subprocess
import sys
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).resolve().parents[1] / "src/snapshot.py"


def put(path, text="fixture\n"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def run(work, trial, success=True):
    proc = subprocess.run([sys.executable, "-I", "-S", str(SCRIPT), str(work), str(trial)],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    if not success:
        assert proc.returncode != 0 and "Private snapshot" not in proc.stdout
        return
    assert proc.returncode == 0, proc.stderr
    line = proc.stdout.splitlines()[-1]
    assert line.startswith("Private snapshot ")
    out = Path(line[len("Private snapshot "):])
    assert out.parent == work and out.name.startswith("evidence.")
    listed = {}
    for row in (out / "SHA256SUMS").read_text().splitlines():
        digest, relative = row.split("  ", 1)
        assert not Path(relative).is_absolute() and ".." not in Path(relative).parts
        listed[relative] = digest
    for path in out.rglob("*"):
        assert not path.is_symlink() and path.stat().st_mode & 0o077 == 0
        if path.is_file() and path.name != "SHA256SUMS":
            data = path.read_bytes()
            assert b"SENSITIVE" not in data
            assert listed.pop(str(path.relative_to(out))) == sha256(data).hexdigest()
    assert not listed
    return out


with TemporaryDirectory() as temp:
    base = Path(temp).resolve()
    work = base / "work"
    trial = work / "finish.12345678"
    work.mkdir(mode=0o700)
    trial.mkdir(mode=0o700)
    for name in ("history.txt", "slurm-4.log", "queue.txt", "setup.sha256", "results.md",
                 "jobs.tsv", "accounting.txt", "profile.txt", "checksums.sha256",
                 "build/host.txt", "build/result.tsv"):
        put(trial / name)
    status = work / "site-evidence.abc1234_"
    comp = work / "comparisons/20261229T000000Z-login-aBcD1234"
    audit = work / "rpm.abcdefgh"
    assess = work / "assessment.12345678"
    put(trial / "status.txt", "Private site summary {}/summary.md\n".format(status))
    put(trial / "build/assess-build.log", "Comparison summary {}/summary.md\n"
        "assessment_file={}/results.tsv\nrpm_workspace={}\n".format(comp, assess, audit))
    wanted = [status / "summary.md", status / "brief.md", comp / "summary.md",
              comp / "userns-rw-bind.system.log", comp / "images.sha256", audit / "packages.sha256",
              audit / "files.txt", assess / "results.tsv", assess / "actions.tsv", assess / "host-policy.log"]
    for path in wanted:
        put(path)
    put(work / "logs/20261229T000000Z-verify-XaZ12345")
    put(work / "installation.sha256")
    for path in (trial / "site.local.sh", trial / "build/cert.pem", trial / "build/secret.log", comp / "python.def",
                 comp / "python-user.sif", audit / "RPMS/candidate.rpm", assess / "mpi-probe",
                 work / "logs/20261229T000000Z-rank-1-XaZ12345", base / "secret"):
        put(path, "SENSITIVE")
    out = run(work, trial)
    assert not (out / "missing.txt").exists()
    for path in wanted:
        assert (out / path.relative_to(work)).is_file()
    for name in ("trial/build/assess-build.log", "trial/slurm-4.log", "trial/setup.sha256",
                 "trial/queue.txt", "manifests/installation.sha256", "historical/20261229T000000Z-verify-XaZ12345"):
        assert (out / name).is_file()

    (trial / "build/packages.log").symlink_to(base / "secret")
    (trial / "one").symlink_to(base)
    (work / "comparisons/redirect").symlink_to(base)
    put(base / "summary.md", "SENSITIVE")
    put(base / "host.txt", "SENSITIVE")
    os.link(str(base / "secret"), str(comp / "user.cli"))
    put(trial / "build/rpm.log", "Comparison summary {}/comparisons/redirect/summary.md\n"
        "Comparison summary {}/comparisons/../../summary.md\n"
        "assessment_file={}/assessment.missing0/results.tsv\n".format(work, work, work))
    put(trial / "build/host.log", "-----BEGIN CERTIFICATE-----\nSENSITIVE")
    put(trial / "build/login.log", "\0SENSITIVE")
    put(trial / "build/result.tsv", "verify\tPASS\nmpi-build\tREUSED\n")
    retry = run(work, trial)
    assert retry != out
    notices = (retry / "missing.txt").read_text()
    for name in ("packages.log", "trial/one", "redirect", "user.cli", "unexpected reference",
                 "missing0", "host.log", "login.log", "verify.log missing"):
        assert name in notices
    assert "mpi-build.log" not in notices
    alias = work / "finish.88888888"
    alias.symlink_to(trial)
    run(work, alias, False)
    run(work, base, False)
    trial.chmod(0o755)
    run(work, trial, False)
print("PASS private snapshot, checksums, missing records and unsafe inputs")
