"""Exercise the prior trial importer with synthetic local receipts."""
import hashlib
import json
import os
import shutil
from pathlib import Path
import subprocess
import sys
import tempfile

SCRIPT = Path(__file__).resolve().parents[1] / "discovery/prior.py"
SOURCE = "93f6ac63d59ab68ec618b857c38be8faf7e12d857c1129c40e01661fa39ba8b9"
HOST = "hidden-host"
UID = str(os.getuid())
FLAG = "host_fips=1 require_host_fips=1\n"
DATE = "2026-01-02T00:00:00Z"


def put(path, value):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    path.write_text(value)
    return path


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def rows(paths, relative=None):
    return "".join(sha(p) + "  " + str(p.relative_to(relative) if relative else p) + "\n" for p in paths)


def seal(folder, facts):
    put(folder / "findings.tsv", "".join("{}\t{}\n".format(k, v) for k, v in facts))
    put(folder / "evidence.sha256", rows([p for p in folder.iterdir() if p.is_file() and
        p.name not in ("input.rpm", "evidence.sha256")], folder))


def run(ok=True, target=None):
    out = target or work / "fleet.12345678" / "prior.json"
    r = subprocess.run([sys.executable, "-I", "-S", str(SCRIPT), str(work), str(out)], stderr=subprocess.PIPE)
    if not ok:
        assert r.returncode and HOST not in r.stderr.decode()
        return
    assert not r.returncode, r.stderr
    text = out.read_text()
    assert HOST not in text and str(work) not in text and "PRIVATE" not in text
    assert out.stat().st_mode & 0o777 == 0o600
    run(False, out)
    out.unlink()
    return json.loads(text)


def installation(base):
    app = put(base / "install/bin/apptainer", base.name)
    starter = put(base / "install/libexec/apptainer/bin/starter", "starter")
    probe = put(base / "fips-check", "probe")
    put(base / "installation.sha256", rows([app, starter, probe]))
    return app


def challenge(image):
    body = ("selected_sif_sha256={}\noverlay_mode=auto\ninside_uid={} host_userns=a inside_userns=b "
            "host_mntns=c inside_mntns=d\nWritable bind round trip passed on {}\n").format(sha(image), UID, HOST)
    if image == primary:
        body += "inside_image_fips_probe=passed\n"
    return body


if os.getuid() == 0:
    sys.exit("Use a non-root test account")
os.umask(0o077)
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp).resolve()
    (work / "fleet.12345678").mkdir()
    trial = work / "finish.abcdefgh"
    prior = trial / "rpm-discovery.ABCDEFGH"
    put(work / "finish.current", str(trial))
    put(trial / "rpm-discovery.current", prior.name)
    put(trial / "ready", "")
    login = put(trial / "login/host.txt", "phase=login host={} uid={} utc={}\n".format(HOST, UID, DATE))
    app = installation(work)
    system = put(work / "site/bin/apptainer", "system")
    put(work / "system.sha256", rows([system]))
    primary = put(work / "proof-openssl-gcc.sif", "primary")
    plain = put(work / "proof.sif", "plain")
    for path in (primary, plain):
        put(path.with_suffix(".sha256"), rows([path]))
    profile = put(trial / "profile.txt", "WORK={}\nCOMPARE_SYSTEM=1\nREQUIRE_HOST_FIPS=1\n"
                  "PROOF_OPENSSL=1\nPROOF_GCC=1\nSIF=\n".format(work))
    manifests = [work / "installation.sha256", work / "system.sha256"]
    checks = put(trial / "checksums.sha256", rows([primary] + manifests + [primary.with_suffix(".sha256")])
                 + "".join(p.read_text() for p in manifests))
    scripts = "".join("a" * 64 + "  scripts/" + s + ".sh\n" for s in ("build", "runtime", "rpm", "compare", "release"))
    setup = put(trial / "setup.sha256", scripts)
    put(trial / "login/assess-login.log", ("stage=assess-login host={} uid={} utc={}\n"
        "evidence_v=1 compare_system=1 installation_sha256={} reference_sha256={} mpi_sha256=none\n"
        "action=multi-id owner=SITE_REVIEW note=example\nassessment=source-build result=CANDIDATE note=PRIVATE\n"
        "PASS assess-login\n").format(HOST, UID, DATE, sha(manifests[0]), sha(manifests[1])))
    put(prior / "inputs.txt", scripts + rows([setup, profile, checks]))
    pkg = put(prior / "input.rpm", "fixture")
    candidate = put(prior / "prefix/bin/apptainer", "candidate")
    starter = put(prior / "prefix/libexec/apptainer/bin/starter", "starter")
    put(prior / "payload.sha256", rows([candidate, starter], prior / "prefix"))
    put(prior / "policy.log", FLAG)
    put(prior / "metadata.log", "rpm_profile=redhat-native-auto component=cli\n"
        "rpm_profile=redhat-native-auto component=starter\n")
    facts = dict(standalone=0, host=HOST, uid=UID, start_utc=DATE, os="rhel 9.6", arch="x86_64", host_fips=1,
                 outcome="REVIEW", candidate_nevra="apptainer-0:1.6.1-1.el9.x86_64", private_sha256=sha(app),
                 system_sha256=sha(system), candidate_sha256=sha(pkg), candidate_cli_sha256=sha(candidate),
                 candidate_starter_sha256=sha(starter), private_go="go1.26.10 (Red Hat PRIVATE)",
                 system_go="go1.25.3", cli_go="go1.27.2", system_version="1.3.6-PRIVATE",
                 cli_version="1.6.1-1.el9", private_version="1.6.1", plain_sha256=sha(plain), sif_sha256=sha(primary))
    for key in "policy pins acquire signature inspect extracted placement unchanged metadata".split():
        facts[key] = "PASS"
    for label, image in (("launch", primary), ("plain", plain)):
        for role, path in (("system", system), ("private", app), ("candidate", candidate)):
            tag = role + "_" + label
            facts[tag] = "PASS"
            body = "comparison_role={} executable={}\n".format(role, path)
            if tag == "private_plain":
                facts[tag] = "FAIL"
                body += "selected_sif_sha256={}\nrequired OpenSSL backend is unavailable\n".format(sha(plain))
            else:
                body += challenge(image)
            put(prior / (tag + ".log"), body)
    seal(prior, facts.items())
    data = run()
    assert data["assessment"]["actions"]["multi-id"] == "SITE_REVIEW"
    assert data["images"][1]["build"]["result"] == "FAIL" and data["source_sha256"] is None
    assert data["images"][0]["rpm"]["rpm_nevra"] == facts["candidate_nevra"]
    assert data["images"][0]["rpm"]["provider"] == "redhat-native-auto"
    login.write_text(login.read_text().replace(HOST, "other"))
    assert "assessment" not in run()
    base = work / "native.21345678"
    current = put(work / "native.current", base.name)
    origin = put(base / "origin", str(trial) + " " + prior.name)
    new = installation(base)
    manifest = base / "installation.sha256"
    prior_inputs = [prior / "findings.tsv", setup, checks, manifest]
    put(base / "origin.sha256", rows(prior_inputs + [profile, origin]))
    attempt = base / "run.12345678"
    put(attempt / "inputs.sha256", rows(prior_inputs))
    put(attempt / "host.log", FLAG)
    put(attempt / "result.txt", "PASS")
    put(attempt / "build.log", "go version go1.26.10 (Red Hat PRIVATE)\n"
        "Verified {}  /dist/apptainer-1.6.1.tar.gz\nAPPTAINER_SUID_INSTALL=0\n"
        "rebuild_fips_backend=redhat-native-auto tag=no_openssl\n".format(SOURCE) + manifest.read_text())
    for label, path in (("plain", plain), ("openssl", primary)):
        put(attempt / (label + ".log"), "runtime=user executable={}\n".format(new) + challenge(path))
    put(attempt / "native_in_plain.log", challenge(plain) + "go_fips_enabled=true module=v1.0.0 sha256=" +
        hashlib.sha256(b"abc").hexdigest() + "\n")
    n = dict(host=HOST, utc=DATE, prior=prior, uid=UID, sif_sha256=sha(primary), plain_sha256=sha(plain),
             build="PASS", plain="PASS", openssl="PASS", native_in_plain="PASS")
    seal(attempt, list(n.items()) + [("host", "PASS")])
    data = run()
    assert data["source_sha256"] == SOURCE
    assert data["images"][1]["original"]["result"] == "FAIL"
    assert data["images"][1]["build"]["result"] == "PASS"
    assert data["images"][1]["build"]["sha256"] == sha(new)
    if sys.platform.startswith("linux"):
        kit = work / "test-kit"
        (kit / "discovery").mkdir(parents=True)
        shutil.copy2(SCRIPT.parents[1] / "fleet", kit)
        for tool in (SCRIPT, SCRIPT.with_name("fleet.py")):
            shutil.copy2(tool, kit / "discovery")
        subprocess.run(["./fleet", "collect", "test01"], cwd=str(kit), env=dict(os.environ, WORK=str(work)),
                       check=True, stdout=subprocess.PIPE)
        report = (kit / "fleet-results/REPORT.md").read_text()
        assert report.count("| MATCH |") == 2 and "Original build FAIL" in report
        assert HOST not in report and "PRIVATE" not in report
    for p in (plain, new, pkg, setup, checks, prior / "private_plain.log", attempt / "plain.log"):
        before = p.read_bytes()
        p.write_bytes(b"changed")
        run(False)
        p.write_bytes(before)
    current.rename(work / "native.built")
    n.update(plain="FAIL", host="other")
    put(attempt / "plain.log", "Launch failed during setup\n")
    seal(attempt, list(n.items()) + [("host", "PASS")])
    data = run()
    assert data["images"][1]["build"]["result"] == "FAIL"
    assert any("different host" in note for note in data["notes"])
    origin.write_text("unrelated")
    assert run()["images"][1]["build"]["result"] == "UNTESTED"
    run(False, work / "unsafe.json")
print("PASS paired trial import, native origin, private fields and integrity")
