"""Run the standalone record writer with offline, synthetic trial receipts."""
from hashlib import sha256
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


SCRIPT = Path(__file__).resolve().parents[1] / "discovery" / "record.py"
SIF, PRIVATE, SITE, ARCHIVE, PLAIN, CANDIDATE = (x * 64 for x in "abcdef")


def put(path, text):
    path.parent.mkdir(exist_ok=True)
    path.write_text(text, encoding="utf-8")


def pin(path, text):
    put(path, text)
    return sha256(text.encode()).hexdigest()


def save(ok=True, destination=None):
    target = destination or attempt
    result = subprocess.run([sys.executable, "-I", "-S", str(SCRIPT), str(work), str(trial), str(target)],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE, universal_newlines=True)
    if not ok:
        assert result.returncode != 0, result.stdout
        return
    assert result.returncode == 0, result.stderr
    report = target / "site-record.md"
    assert report.stat().st_mode & 0o777 == 0o600
    out = report.read_text(encoding="utf-8")
    assert "UNRELATED" not in out
    return out


def receipt(phase, host, job, table):
    put(trial / phase / "host.txt", "phase={} host={} uid=1001 utc=2026-01-03T00:00:00Z\n"
        "slurm_job={} partition=example account=private nodes=1\n".format(phase, host, job))
    put(trial / phase / "result.tsv", table)


def log(stage, host, job, body):
    return ("stage={} host={} uid=1001 utc=2026-01-03T00:00:00Z\nslurm_job={} pbs_job=none\n"
            "evidence_v=1 compare_system=1 installation_sha256={} reference_sha256={} mpi_sha256=none\n"
            "host_fips=1 require_host_fips=1\n{}\nPASS {}\n").format(stage, host, job, private, site, body, stage)


with TemporaryDirectory() as tmp:
    work = Path(tmp).resolve()
    trial = work / "finish.1abcDEF2"
    attempt = trial / "rpm-discovery.Abcd1234"
    trial.mkdir(mode=0o700)
    attempt.mkdir(mode=0o700)
    put(trial / "profile.txt", "WORK={}\nCOMPARE_SYSTEM=1\nPROOF_OPENSSL=1\nREQUIRE_HOST_FIPS=1\n".format(work))
    private_rows = PRIVATE + "  " + str(work / "install/bin/apptainer") + "\n"
    site_rows = SITE + "  /opt/example/bin/apptainer\n"
    private = pin(work / "installation.sha256", private_rows)
    site = pin(work / "system.sha256", site_rows)
    put(trial / "checksums.sha256", "{}  {}/proof-openssl.sif\n{}  {}/installation.sha256\n{}{}  {}/system.sha256\n{}"
        .format(SIF, work, private, work, private_rows, site, work, site_rows))
    put(work / "proof.sha256", PLAIN + "  " + str(work / "proof.sif") + "\n")
    put(trial / "ready", "")
    put(trial / "status.txt", "| test-2 | PASS | UNRELATED |\n")
    receipt("login", "front", "none", "storage\tPASS\nassess-login\tASSESSED\nversion\tPASS\ninstalled-metadata\tREVIEW\nlogin\tPASS\n")
    put(trial / "login/storage.log", log("storage", "front", "none",
        "storage role=work path={} mount=lustre rw,nosuid,nodev\n"
        "storage role=system-tmp path=/tmp mount=tmpfs   rw,noexec\nselected_sif_sha256={}".format(work, SIF)))
    put(trial / "login/version.log", log("version", "front", "none",
        "expected_version=1.6.1 package_version=1.6.1 cli_version=1.6.1\nAPPTAINER_SUID_INSTALL=0"))
    put(trial / "login/installed-metadata.log", log("rpm-fips-installed", "front", "none",
        "package_cli=installed path=/opt/example/bin/apptainer reference_pin=matched sha256=" + SITE +
        "\ninstalled_package=apptainer-1.3.6\n").replace("PASS rpm-fips-installed", "FAIL rpm-fips-installed (exit 1)"))
    put(trial / "login/assess-login.log", log("assess-login", "front", "none",
        "path_go=/bin/go version=go1.26.10\nreference_build_go=/opt/example/bin/apptainer: go1.25.3\n"
        "assessment=direct-runtime result=CANDIDATE note=probe\n"
        "action=fuse-device owner=HOST_ADMIN note=provision\n"
        "action=go-compiler owner=USER_SPACE note=module"))
    put(trial / "login/login.log", log("login", "front", "none",
        "selected_sif_sha256=" + SIF + "\n| userns-rw-bind | PASS | PASS | MATCH |"))
    put(trial / "jobs.tsv", "one\t10\ntwo\t11\n")
    receipt("one", "worker", "10", "test-1\tPASS\n")
    put(trial / "one/test-1.log", log("test-1", "worker", "10",
        "selected_sif_sha256=" + SIF + "\n| mpi-1 | PASS | PASS | MATCH |"))
    for stage, date, binary in (("verify", "01", site_rows), ("build", "02", private_rows)):
        put(work / "logs" / ("202601{}T000000Z-{}-12345678".format(date, stage)),
            "stage={} host=builder uid=1001 utc=2026-01-{}T00:00:00Z\nhost_fips=1 require_host_fips=1\n"
            "Verified {}  /dist/apptainer-1.6.1.tar.gz\ngo version go1.26.11 linux/amd64\n"
            "build_tmp_exec=ok\nlibseccomp 2.6.0 from {}/libseccomp/lib/pkgconfig\n{}PASS {}\n"
            .format(stage, date, ARCHIVE, work, binary, stage))
    created = log("image", "assembler", "none", "{}  {}/proof-openssl.sif".format(SIF, work))
    put(work / "logs/20260103T000000Z-image-12345678", created)
    put(work / "logs/20260103T000000Z-image-12345679", created.replace(private, site).replace("assembler", "UNRELATED"))
    put(work / "logs/20260103T000000Z-image-12345680", created.replace(SIF, PLAIN).replace("assembler", "UNRELATED"))
    put(work / "logs/20260102T220000Z-build-12345678", "stage=build host=UNRELATED uid=1001 "
        "utc=2026-01-02T22:00:00Z\nhost_fips=1 require_host_fips=1\nVerified " + ARCHIVE +
        "  /dist/apptainer-1.6.1.tar.gz\n" + site_rows + "PASS build\n")
    text = save()
    assert "login PASS" in text and "builder" in text and ARCHIVE in text
    assert "2.6.0 from WORK/libseccomp/lib/pkgconfig" in text and "build scratch executable" in text
    assert "assembler" in text and "/tmp noexec" in text and "WORK nodev" in text
    legacy = "".join(row for row in created.splitlines(True) if not row.startswith("evidence_v="))
    legacy = legacy.replace("assembler", "legacy").replace("host_fips=1", private_rows + "host_fips=1", 1)
    put(work / "logs/20260103T000000Z-image-12345678", legacy)
    assert "legacy" in save()
    assert "go1.26.10" in text and "go1.26.11" in text and "go1.25.3" in text
    assert "apptainer-1.3.6" in text and "reference identity matched" in text
    assert "APPTAINER_SUID_INSTALL=0" in text and "installed-metadata REVIEW" in text
    assert "No discovery findings" in text
    assert "fuse-device | go-compiler" in text and "INCOMPLETE" in text
    assert "NO RECEIPT" in text and "test-1 PASS" not in text
    put(trial / "one/completed", "0\n")
    receipt("two", "worker2", "99", "test-2\tPASS\n")
    put(trial / "two/completed", "0\n")
    data = dict(host="front", uid="1001", sif_sha256=SIF, plain_sha256=PLAIN,
                system_sha256=SITE, private_sha256=PRIVATE, candidate_sha256=CANDIDATE,
                system_go="go1.25.3", private_go="go1.26.11", cli_go="go1.27.2",
                system_launch="PASS", private_launch="PASS", candidate_launch="PASS",
                system_plain="FAIL", private_plain="PASS", candidate_plain="FAIL", candidate_plain_driver="PASS",
                signature="PASS", extracted="PASS", placement="PASS", unchanged="PASS", outcome="REVIEW",
                detail="https://UNRELATED.example/internal")
    put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in data.items()))
    text = save()
    assert "test-1 PASS" in text and "test-2 PASS" not in text and "CHECK HOST OR JOB" in text
    assert "go1.25.3" in text and "go1.27.2" in text
    assert "| Pinned OpenSSL | PASS | PASS | PASS | UNTESTED |" in text
    assert "| Original plain proof | FAIL | PASS | FAIL | PASS |" in text
    put(attempt / "candidate_plain.log", "fuse_device=ok\nFIPS mode is enabled but the required OpenSSL backend is unavailable\n")
    text = save()
    assert "Required OpenSSL backend unavailable" in text and "Overlay selection affected" in text
    assert "FUSE device probe failed" not in text
    assert "Reported discovery outcome  REVIEW" in text
    sample = dict(data, system_version="1.5.3", private_version="1.6.1", cli_version="1.6.1-1.el9",
                  system_plain="PASS", private_plain="FAIL", candidate_plain="PASS",
                  candidate_plain_driver="UNTESTED", metadata="PASS", host_fips="1")
    put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in sample.items()))
    put(attempt / "metadata.log", "rpm_profile=redhat-native-auto component=cli\n"
        "rpm_profile=redhat-native-auto component=starter\n")
    error = "FIPS mode is enabled but the required OpenSSL backend is unavailable\n"
    put(attempt / "private_plain.log", "selected_sif_sha256=" + PLAIN + "\noverlay_mode=auto\n" + error)

    def summary():
        return subprocess.check_output([sys.executable, "-I", "-S", str(SCRIPT), str(work), str(trial),
                                        str(attempt), "--summary"], universal_newlines=True)

    brief = summary()
    assert "Comparison REVIEW" in brief and "extracted RPM passed both" in brief
    assert "| Original plain proof | PASS | FAIL | PASS | UNTESTED |" in brief
    assert "Private plain run" in brief and "No shell UID" in brief and "automatic host detection" in brief
    assert "NATIVE-BUILD.md" in brief and "Managed installation" not in brief
    assert "front" not in brief and "1001" not in brief and PLAIN not in brief and str(work) not in brief
    assert (attempt / "site-record.md").read_text(encoding="utf-8") == text
    current = save()
    assert "historical workload" not in current and "FIPS approval" not in current
    put(attempt / "private_plain.log", error + "selected_sif_sha256=" + PLAIN + "\noverlay_mode=auto\n")
    assert "failure stage is uncertain" in summary()
    put(attempt / "metadata.log", "rpm_profile=redhat-native-auto component=cli\n")
    assert "automatic host detection" not in summary()
    put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in dict(sample, plain_sha256=SIF).items()))
    assert "extracted RPM passed both" not in summary() and "Private plain run" not in summary()
    for key, bad in (("unchanged", "FAIL"), ("outcome", "BLOCKED")):
        altered = dict(data)
        altered[key] = bad
        put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in altered.items()))
        assert "| Pinned OpenSSL | CHECK INPUTS | CHECK INPUTS | CHECK INPUTS | UNTESTED |" in save()
    data.update(candidate_launch="FAIL", candidate_launch_driver="PASS", plain_sha256=SIF)
    put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in data.items()))
    text = save()
    assert "| Pinned OpenSSL | PASS | PASS | FAIL | PASS |" in text
    assert "| Original plain proof | CHECK SIF | CHECK SIF | CHECK SIF | CHECK SIF |" in text
    put(trial / "one/test-1.log", log("test-1", "worker", "10", "selected_sif_sha256=" + PLAIN))
    data["system_sha256"] = PRIVATE
    put(attempt / "findings.tsv", "".join(k + "\t" + v + "\n" for k, v in data.items()))
    text = save()
    assert "test-1 CHECK SIF" in text and "CHECK IDENTITY" in text
    put(work / "installation.sha256", "changed\n")
    text = save()
    assert ARCHIVE not in text and "login PASS" not in text and "assembler" not in text
    assert "2.6.0" not in text and "build scratch executable" not in text and "WORK nodev" not in text
    alias = trial / "rpm-discovery.87654321"
    alias.symlink_to(attempt)
    save(False, alias)
    save(False, work)
    (attempt / "findings.tsv").unlink()
    (attempt / "findings.tsv").symlink_to(trial / "profile.txt")
    save(False)
print("PASS trial attribution, historical provenance, RPM image separation, refresh and path guards")
