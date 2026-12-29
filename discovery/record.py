"""Summarize a single pinned finish trial and one independent RPM observation."""
import hashlib
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
from datetime import datetime, timezone


SHA = r"[a-f0-9]{64}"
UNKNOWN = "UNTESTED"
WORKERS = ("one", "two", "extras")
OWNERS = ("HOST_ADMIN", "USER_SPACE", "SITE_REVIEW", "SECURITY_REVIEW")
ALIASES = {"installed-metadata": "rpm-fips-installed", "installed-test": "rpm-test",
           "candidate-metadata": "rpm-fips", "bases": "stage-images", "tar-data": "feature"}
PRIMARY = {"storage", "hello", "linkage", "login", "smoke", "test", "test-1", "test-2", "mpi-1", "mpi-2", "rpm-test"}


def read(path):
    # Only fixed filenames under the supplied private roots. Never follow paths
    # from checksums, status, discovery fields, comparison logs or receipts.
    if path.parent.is_symlink():
        raise ValueError("symlink in evidence path")
    try:
        fd = os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    except FileNotFoundError:
        return ""
    with os.fdopen(fd, encoding="utf-8", errors="replace") as stream:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_uid != os.getuid():
            raise ValueError("expected an owned regular record")
        return stream.read()


def fields(text, sep="\t"):
    result = {}
    for line in text.splitlines():
        name, split, value = line.partition(sep)
        if split and re.fullmatch(r"[a-zA-Z0-9_-]+", name):
            if name in result:
                raise ValueError("duplicate field " + name)
            result[name] = value
    return result


def get(text, pattern, default=""):
    found = re.search(pattern, text, re.M)
    return found[1] if found else default


def show(value):
    if not value:
        return UNKNOWN
    if re.search(r"://|@|-----BEGIN ", value):
        return "see local record"
    return re.sub(r"[^a-zA-Z0-9 +:.,~()_/-]", " ", value)[:145]


def digest(text):
    return hashlib.sha256(text.encode()).hexdigest()


def pinned(work, checks, name):
    path = work / (name + ".sha256")
    rows = read(path)
    saved = set(checks.splitlines())
    if rows and digest(rows) + "  " + str(path) in saved and set(rows.splitlines()) <= saved:
        return rows
    return ""


def history(work, phase, manifest, uid, cutoff, source="", image_row=""):
    # Old builds predate the manifest header. Require their actual emitted
    # checksum rows, the same user and a completed production-gated check.
    logs = work / "logs"
    if not manifest or not cutoff or logs.is_symlink() or not logs.is_dir():
        return "", ""
    for path in sorted(logs.glob("*-" + phase + "-*"), reverse=True):
        if not re.fullmatch(r"\d{8}T\d{6}Z-" + phase + r"-[a-zA-Z0-9]{8}", path.name):
            continue
        log = read(path)
        header = re.match(r"stage=" + phase + r" host=(\S+) uid=(\d+) utc=(\S+)\n", log)
        if not header or header[2] != uid or header[3] > cutoff or not log.rstrip().endswith("\nPASS " + phase):
            continue
        if not re.search("^host_fips=1 require_host_fips=1$", log, re.M):
            continue
        if phase == "image":
            headers = re.findall(r"^evidence_v=.*$", log, re.M)
            if headers:
                matched = (len(headers) == 1 and headers[0].startswith("evidence_v=1 ") and
                           "installation_sha256=" + digest(manifest) in headers[0].split())
            else:
                # Earlier verify_install printed the complete manifest.
                matched = set(manifest.splitlines()) <= set(log.splitlines())
            if matched and image_row in log.splitlines():
                return log, ""
            continue
        archive = get(log, r"^Verified (" + SHA + r")  .*/apptainer-[0-9.]+\.tar\.gz$")
        if not archive or (source and archive != source):
            continue
        if set(manifest.splitlines()) <= set(log.splitlines()):
            return log, archive
    return "", ""


def build_details(build, work):
    entry = re.search(r"^libseccomp (\S+) from (/[^\n]+)$", build, re.M)
    origin = UNKNOWN
    if entry:
        version, folder = entry.groups()
        private = str(work / "libseccomp/lib/pkgconfig")
        origin = show(version) + " from " + ("WORK/libseccomp/lib/pkgconfig" if folder == private else show(folder))
    scratch = "executable" if "build_tmp_exec=ok" in build.splitlines() else UNKNOWN
    return "- Build libseccomp via pkg-config  {} · build scratch {}".format(origin, scratch)


def storage_details(logs):
    rows = []
    for phase in ("login",) + WORKERS:
        log = logs.get((phase, "storage"), "")
        if not log.rstrip().endswith("\nPASS storage"):
            continue
        flags = []
        for role, label in (("system-tmp", "/tmp"), ("work", "WORK"), ("build-scratch", "scratch")):
            opts = get(log, r"^storage role=" + role + r" path=.* mount=\S+\s+([^\n]+)$")
            relevant = [opt for opt in opts.strip().split(",") if opt in ("noexec", "nodev", "ro")]
            if relevant:
                flags.append(label + " " + ",".join(relevant))
        if flags:
            rows.append(phase + " " + " · ".join(flags))
    if not rows:
        return []
    return ["", "**Observed mount restrictions**", ""] + ["- " + row for row in rows] + [
        "", "nodev disables device files on that mount. noexec restricts direct execution there. "
        "Use permitted executable scratch for compiler probes. The build scratch test applies only to its original host."]


def checked_step(log, status, stage, host, uid, job, pins, primary, research):
    if not log:
        return "NO LOG"
    if stage == "wheels":  # fetch is the single step without a check wrapper
        return status
    header = get(log, r"^(stage=\S+ host=\S+ uid=\d+) utc=")
    jobs = set(re.findall(r"^slurm_job=(\S+) pbs_job=", log, re.M))
    if header != "stage={} host={} uid={}".format(stage, host, uid) or jobs != {job}:
        return "CHECK RECEIPT"
    evidence = re.findall(r"^evidence_v=1 .*$", log, re.M)
    if not evidence or not all(tag + "=" + sha in row.split() for row in evidence for tag, sha in pins.items()):
        return "CHECK BUILD"
    ids = set(re.findall(r"^(?:selected_sif_sha256=|SIF SHA-256 )(" + SHA + r")(?:$|\. )", log, re.M))
    if stage in PRIMARY and ids and ids != {primary}:
        return "CHECK SIF"
    if status in ("FAIL", "REVIEW"):
        return status
    if not log.rstrip().endswith("\nPASS " + stage):
        return "INCOMPLETE"
    if stage in PRIMARY and not ids:
        return "CHECK SIF"
    if stage.startswith("research-") and (not research or get(log, r"^research_sif_sha256=(" + SHA + r")$") != research):
        return "CHECK RESEARCH SIF"
    if "require_host_fips=0" in log:
        return "LAB ONLY"
    return status


def trial_rows(trial, paired, uid, pins, primary, research):
    jobs = fields(read(trial / "jobs.tsv"))
    phases = {
        "login": "storage assess-login version host linkage hello packages " +
                 ("installed-metadata login" if paired else "smoke"),
        "stage": "wheels bases",
        "one": "storage assess-compute mpi-build " + ("test-1" if paired else "mpi-1") + " research-1",
        "two": "storage assess-compute " + ("test-2" if paired else "mpi-2") + " research-2",
        "extras": "storage assess-build fips local tar-data python-build python matrix installed-test",
        "https": "python-online",
        "rpm": "rpm candidate-metadata rpm-plan",
    }
    lines, assessments, logs = [], [], {}
    for phase, labels in phases.items():
        folder = trial / phase
        host = read(folder / "host.txt")
        job = jobs.get(phase, "") if phase in WORKERS else get(host, r"^slurm_job=(\S+)")
        where = get(host, r"^phase=" + phase + r" host=(\S+) uid=" + re.escape(uid) + r" utc=")
        state, results = "", []
        if not host:
            state = "NO RECEIPT" if job else UNKNOWN
        elif not where or not job or job != get(host, r"^slurm_job=(\S+)"):
            state = "CHECK HOST OR JOB"
        elif phase in WORKERS:
            if not job.isdigit() or list(jobs.values()).count(job) != 1:
                state = "CHECK JOB"
            else:
                completion = read(folder / "completed").strip()
                if completion == "1":
                    results.append("job had failures")
                elif completion != "0":
                    state = "INCOMPLETE"
        if not state:
            receipt = fields(read(folder / "result.tsv"))
            for key in labels.split():
                if key not in receipt:
                    continue
                stage = ("test" if paired else "smoke") if key == "local" else ALIASES.get(key, key)
                status = receipt[key]
                if status in ("UNTESTED", "UNCONFIGURED", "UNSTAGED", "REUSED"):
                    results.append(key + " " + status)
                    continue
                log = read(folder / (key + ".log"))
                status = checked_step(log, status, stage, where, uid, job, pins, primary, research)
                if status in ("PASS", "ASSESSED", "METADATA", "INVENTORIED", "REVIEW", "FAIL"):
                    logs[phase, key] = log
                if status == "ASSESSED":
                    values = dict(re.findall(r"^assessment=([\w-]+) result=([A-Z_]+) ", log, re.M))
                    actions = re.findall(r"^action=([\w-]+) owner=([A-Z_]+) ", log, re.M)
                    checks = [values.get(k, UNKNOWN) for k in ("source-build", "sif-assembly", "direct-runtime")]
                    owners = [", ".join(name for name, group in actions if group == owner) or "—"
                              for owner in OWNERS]
                    assessments.append("| " + " | ".join([phase] + checks + owners) + " |")
                results.append(key + " " + show(status))
        lines.append("| {} | {} | {} | {} |".format(phase, show(where), show(job) if job != "none" else "—",
                     state or ", ".join(results) or UNKNOWN))
    return lines, assessments, logs


def diagnostics(attempt, f):
    notes = []
    patterns = (
        ("required openssl backend is unavailable", "Required OpenSSL backend unavailable. Check whether execution reached the image and compare the two SIFs."),
        ("libxpmem.so", "XPMEM loader message. Check the named executable and its dependencies inside or outside the image."),
        ("error while loading shared libraries", "The dynamic loader reported a library error. Check the named executable and linkage.log."),
        ("namespace_probe=failed", "The namespace probe failed before container execution. Check permissions on this host."),
        ("fuse_device=", "The FUSE device probe failed before container execution. Review device access on this host."),
        ("permission denied", "Permission denied. Review executable storage, file permissions and host policy."),
        ("invalid argument", "Invalid argument. Compare the default and FUSE overlay results."),
    )
    for name in ("placement", "assembly", "system_launch", "private_launch", "candidate_launch",
                 "candidate_launch_driver", "system_plain", "private_plain", "candidate_plain", "candidate_plain_driver"):
        if f.get(name) != "FAIL":
            continue
        log = read(attempt / (name + ".log")).lower().replace("fuse_device=ok", "")
        reason = next((message for key, message in patterns if key in log), "Review the first error in this log.")
        notes.append("- `{}.log`  {}".format(name, reason))
    if f.get("unchanged") == "PASS" and f.get("outcome") in ("PASS", "REVIEW"):
        if f.get("candidate_launch") == "PASS" and f.get("candidate_plain") == "FAIL":
            notes.append("- The candidate worked with the selected image only. Compare image dependencies before recommending a default.")
        if f.get("candidate_plain") == "PASS" and "FAIL" in (f.get("system_plain"), f.get("private_plain")):
            notes.append("- The stock RPM ran the plain control where another runtime failed. Confirm the exact historical workload before closing the incident.")
        if f.get("candidate_launch") == "FAIL" and f.get("system_launch") == f.get("private_launch") == "PASS":
            notes.append("- Only the candidate failed on the selected SIF. Investigate its package, private layout and defaults.")
        if any(f.get(k + "_driver") == "PASS" and f.get(k) == "FAIL" for k in ("candidate_launch", "candidate_plain")):
            notes.append("- A FUSE retry succeeded. Overlay selection affected this result. Retain the default failure.")
    return ["", "### Failure evidence", ""] + notes if notes else []


def discovery_rows(work, f, uid, image_name, primary, system_hash, private_hash):
    if not f:
        return ["UNTESTED. No discovery findings recorded in this attempt."]
    lines = [
        "Host {} · {} · {} · UID {} · host FIPS flag {}".format(
            *(show(f.get(k)) for k in ("host", "os", "arch", "uid", "host_fips"))),
        "", "- Discovery time  {} to {}".format(show(f.get("start_utc")), show(f.get("end_utc"))),
        "- Go on PATH  " + show(f.get("path_go")),
        "- Site CLI {} · RPM {} · embedded Go {}".format(
            show(f.get("system_version")), show(f.get("host_rpm")), show(f.get("system_go"))),
        "- Private CLI {} · embedded Go {}".format(show(f.get("private_version")), show(f.get("private_go"))),
        "- RPM candidate  {} · source {} · vendor {} · source RPM {}".format(
            *(show(f.get(k)) for k in ("candidate_nevra", "source", "vendor", "source_rpm"))),
        "- Candidate RPM SHA-256  " + show(f.get("candidate_sha256")),
        "- Embedded Go in candidate CLI {} · starter {}".format(show(f.get("cli_go")), show(f.get("starter_go"))),
        "- Candidate reports version " + show(f.get("cli_version")),
        "- " + " · ".join(k + " " + show(f.get(k)) for k in
                          ("policy", "acquire", "signature", "inspect", "extracted", "placement", "metadata", "unchanged")),
        "- Tools  " + ", ".join(k + " " + show(f.get("tool_" + k)) for k in
                               ("rpm", "rpmbuild", "rpm2cpio", "cpio", "dnf", "zypper")),
    ]
    if f.get("candidate_cli_sha256") or f.get("candidate_starter_sha256"):
        lines.extend(["- Candidate CLI SHA-256  " + show(f.get("candidate_cli_sha256")),
                      "- Candidate starter SHA-256  " + show(f.get("candidate_starter_sha256"))])
    lines.append("")
    lines.extend(image_table(work, f, uid, image_name, primary, system_hash, private_hash))
    lines.extend(["", "Only a failed candidate launch triggers a private FUSE overlay retry. "
                  "The default result stands even when that diagnostic succeeds."])
    if f.get("plain_sha256"):
        lines.extend(["", "Plain proof SHA-256  " + show(f.get("plain_sha256"))])
    lines.extend(["", "Reported discovery outcome  " + show(f.get("outcome")) + " · " + show(f.get("detail"))])
    return lines


def image_table(work, f, uid, image_name, primary, system_hash, private_hash, checked=None):
    lines = ["| Image | Site | Private | Candidate default | Candidate FUSE retry |",
             "| --- | --- | --- | --- | --- |"]
    plain = ""
    if f.get("standalone") != "1":
        plain = get(read(work / "proof.sha256"), "^(" + SHA + ")  " + re.escape(str(work / "proof.sif")) + "$")
    images = [("Pinned " + image_name, "launch", primary)]
    if image_name == "OpenSSL" or f.get("plain_sha256"):
        images.append(("Original plain proof", "plain", plain))
    for label, key, expected in images:
        actual = f.get("sif_sha256" if key == "launch" else "plain_sha256")
        values = []
        for role, binary, retry in (("system", system_hash, ""), ("private", private_hash, ""),
                                    ("candidate", None, ""), ("candidate", None, "_driver")):
            value = f.get(role + "_" + key + retry, UNKNOWN)
            if value in ("PASS", "FAIL"):
                if f.get("outcome") not in ("PASS", "REVIEW") or f.get("unchanged") != "PASS":
                    value = "CHECK INPUTS"
                elif not expected or actual != expected or not re.fullmatch(SHA, actual or ""):
                    value = "CHECK SIF"
                elif role == "candidate" and not re.fullmatch(SHA, f.get("candidate_sha256", "")):
                    value = "CHECK RPM"
                elif role != "candidate" and (not binary or f.get(role + "_sha256") != binary):
                    value = "CHECK IDENTITY"
                elif not uid or uid != f.get("uid"):
                    value = "CHECK USER"
                elif retry and f.get("candidate_" + key) != "FAIL":
                    value = "CHECK RETRY"
            values.append(show(value))
            if checked is not None:
                checked[role + "_" + key + retry] = value
        lines.append("| " + " | ".join([label] + values) + " |")
    return lines


def summary(attempt, work, f, uid, image_name, primary, system_hash, private_hash):
    # Use only the saved attempt, with the same identity checks as the long
    # report. Do not emit raw paths, hostnames, UIDs, hashes or log excerpts.
    checked = {}
    table = image_table(work, f, uid, image_name, primary, system_hash, private_hash, checked)
    lines = ["Comparison {}   Host FIPS flag {}   RPM signature {}   Build metadata {}   Unchanged {}".format(
        *(show(f.get(k)) for k in ("outcome", "host_fips", "signature", "metadata", "unchanged")))]
    versions = []
    for title, version, compiler in (("Site", "system_version", "system_go"),
                                     ("Private", "private_version", "private_go"),
                                     ("Candidate", "cli_version", "cli_go")):
        if f.get(version):
            app = get(f[version], r"^([0-9]+\.[0-9]+\.[0-9]+)", "unknown")
            go = get(f.get(compiler, ""), r"^go([0-9]+\.[0-9]+(?:\.[0-9]+)?)", "unknown")
            versions.append("{} {} (Go {})".format(title, app, go))
    if versions:
        lines.append("   ".join(versions))
    lines.extend(table)
    if f.get("outcome") == "BLOCKED":
        lines.append("Comparison blocked. See the saved site record for the failed prerequisite.")
    if checked.get("candidate_launch") == checked.get("candidate_plain") == "PASS":
        lines.append("The extracted RPM passed both images with its default configuration.")
    if f.get("metadata") == "PASS":
        profiles = re.findall(r"^rpm_profile=([\w-]+) component=(cli|starter)$", read(attempt / "metadata.log"), re.M)
        if profiles == [("redhat-native-auto", "cli"), ("redhat-native-auto", "starter")]:
            lines.append("RPM CLI and starter were built for native Go FIPS with automatic host detection.")
    for role, label in (("system", "Site"), ("private", "Private"), ("candidate", "Candidate")):
        if checked.get(role + "_plain") != "FAIL":
            continue
        log = read(attempt / (role + "_plain.log"))
        error = log.lower().find("required openssl backend is unavailable")
        if error < 0:
            continue
        before = log[:error]
        stage = "The failure stage is uncertain."
        pin = "selected_sif_sha256=" + f["plain_sha256"]
        if pin in before.splitlines() and re.search(r"^overlay_mode=", before.split(pin, 1)[1], re.M):
            if re.search(r"^inside_uid=", before, re.M):
                stage = "The container shell had reported its UID."
            else:
                stage = "The image was verified. No shell UID was recorded before the error."
        lines.append(label + " plain run required an unavailable OpenSSL backend. " + stage)
    lines.append("Scope covers local launch checks. Managed installation and FIPS approval remain open.")
    return "\n".join(lines)


def record(work, trial, attempt, brief=False):
    standalone = trial == work
    if (not work.is_absolute() or attempt.parent != trial or
            (not standalone and (trial.parent != work or not re.fullmatch(r"finish\.[a-zA-Z0-9]{8}", trial.name))) or
            not re.fullmatch(r"rpm-discovery\.[a-zA-Z0-9]{8}", attempt.name)):
        raise ValueError("expected a private WORK, finish trial and its RPM discovery directory")
    for folder in (work, trial, attempt):
        info = folder.lstat()
        if (folder.resolve() != folder or not stat.S_ISDIR(info.st_mode) or
                info.st_uid != os.getuid() or info.st_mode & 0o077):
            raise ValueError("expected an owned private directory without symlinks")
    f = fields(read(attempt / "findings.tsv"))
    if standalone:
        if f.get("standalone") != "1":
            raise ValueError("expected an RPM-only run")
        primary = get(read(attempt / "proof.sha256"), "^(" + SHA + ")  " + re.escape(str(attempt / "proof.sif")) + "$")
        if brief:
            return summary(attempt, work, f, str(os.getuid()), "plain", primary, "", "")
        lines = ["# Private RPM-only test", "", "## Independent RPM observation", "",
                 "Started {} · plain SIF creation {} · SIF SHA-256 {}".format(
                     show(f.get("start_utc")), show(f.get("assembly")), primary or UNKNOWN),
                 "", "Only the prebuilt package was selected. Site and private builds remain untested.", ""]
        lines += discovery_rows(work, f, str(os.getuid()), "plain", primary, "", "")
        lines += diagnostics(attempt, f)
        lines += ["", "Operator review of package installation, host controls and FIPS approval remains open."]
        return save_record(attempt, lines)
    profile = fields(read(trial / "profile.txt"), "=")
    if profile.get("WORK") != str(work) or profile.get("COMPARE_SYSTEM") not in ("0", "1"):
        raise ValueError("profile does not identify this workspace")
    paired = profile["COMPARE_SYSTEM"] == "1"
    login = read(trial / "login" / "host.txt")
    uid = get(login, r"^phase=login host=\S+ uid=([1-9]\d*) utc=")
    cutoff = get(login, r"^phase=login .* utc=(\S+)$")
    checks = read(trial / "checksums.sha256")
    suffix = "-openssl" if profile.get("PROOF_OPENSSL") == "1" else ""
    if profile.get("PROOF_GCC") == "1":
        suffix += "-gcc"
    image = profile.get("SIF") or str(work / ("proof" + suffix + ".sif"))
    primary = get(checks.partition("\n")[0], "^(" + SHA + ")  " + re.escape(image) + "$")
    if profile.get("SIF") and primary != profile.get("SIF_SHA256"):
        primary = ""
    install = pinned(work, checks, "installation")
    system = pinned(work, checks, "system") if paired else ""
    private_hash = get(install, "^(" + SHA + ")  .*/install/bin/apptainer$")
    system_hash = get(system, "^(" + SHA + ")  /")
    image_name = "external" if profile.get("SIF") else (
        "OpenSSL" if profile.get("PROOF_OPENSSL") == "1" else "plain")
    if brief:
        return summary(attempt, work, f, uid, image_name, primary, system_hash, private_hash)
    pins = {"installation_sha256": digest(install), "compare_system": profile["COMPARE_SYSTEM"]}
    if paired:
        pins["reference_sha256"] = digest(system)
    build, source = history(work, "build", install, uid, cutoff)
    verify = history(work, "verify", system, uid, get(build, r"^stage=build .* utc=(\S+)$"), source)[0]
    created = ""
    if primary and not profile.get("SIF"):
        created = history(work, "image", install, uid, cutoff, image_row=primary + "  " + image)[0]
    rows, assessments, logs = trial_rows(trial, paired, uid, pins, primary, profile.get("RESEARCH_SHA256"))
    installed = logs.get(("login", "installed-metadata"), "")
    assess = logs.get(("login", "assess-login"), "")
    audit = logs.get(("login", "version"), "")
    paired_login = logs.get(("login", "login"), "")
    active = "matched" if system_hash and get(installed, r"^package_cli=installed .* reference_pin=matched sha256=(" +
                                             SHA + r")$") == system_hash else "unconfirmed"
    ref_path = get(system, "^" + SHA + "  (/.+)$")
    built_with = get(assess, "^reference_build_go=" + re.escape(ref_path) + r":[ \t]*(go[^\n]+)$") if ref_path else ""
    if active == "matched":
        built_with = get(installed, r"^rpm_component=cli .* compiler=(.*)$", built_with)
    login_os = get(login, r'^PRETTY_NAME="?([^"\n]+)"?$')
    version = get(audit, r"^expected_version=.* cli_version=(\S+)$")
    mode = get(audit, r"^APPTAINER_SUID_INSTALL=(\d)$")
    provider = UNKNOWN
    if "fips_backend=redhat-openssl openssl_fips_enabled=true" in build:
        provider = "Red Hat OpenSSL active"
    elif "go_fips_enabled=true" in build:
        provider = "native Go active"
    lines = ["# Private Apptainer trial", "", "{} UTC · {} · {}".format(
             datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M"), trial.name, attempt.name),
             "", "Login {} · UID {} · {} · {}".format(show(cutoff), show(uid), show(login_os),
                                                      "paired" if paired else "private only"),
             "", "## Installation and build evidence", "",
             "A regular account can compile and install a non-setuid copy under a private prefix without sudo or an existing Apptainer. "
             "A site installation provides the optional comparison.",
             "", "- Pinned {} SIF SHA-256  {}".format(image_name, primary or UNKNOWN),
             "- Private CLI SHA-256  " + (private_hash or UNKNOWN),
             "- System CLI SHA-256  " + (system_hash or UNKNOWN),
             "- Historical source build  " + (show(get(build, r"^stage=build host=(.*)$")) if build else "no matching record"),
             build_details(build, work),
             "- Image creation with this installation  " +
             (show(get(created, r"^stage=image host=(.*)$")) if created else "no matching record"),
             "- Private Apptainer {} · APPTAINER_SUID_INSTALL={}".format(show(version), show(mode)),
             "- Source archive SHA-256  " + (source or UNKNOWN),
             "- Earlier verification with the same source and reference CLI  " +
             (show(get(verify, r"^stage=verify host=(.*)$")) if verify else "no matching record"),
             "- Login RPM  {} · reference identity {}".format(show(get(installed, r"^installed_package=(\S+)")), active),
             "- Login shell Go  " + show(get(assess, r"^path_go=.* version=(.*)$")),
             "- Login reference CLI embedded Go  " + show(built_with),
             "- Private build Go  {} · build probe {}".format(show(get(build, r"^go version (.*)$")), provider),
             "- Host FIPS flag at login  " + show(get(assess, r"^host_fips=(\S+)")),
             "", "## Trial receipts", "", "Each host is a launch host. Only this trial's job IDs are included. "
             "A PASS describes the recorded step. Unlisted or unconfigured checks remain untested.",
             "", "| Phase | Host | Slurm | Recorded steps |", "| --- | --- | --- | --- |"] + rows
    lines.extend(storage_details(logs))
    if not primary or not install or (paired and not system):
        lines.extend(["", "**Review required.** The trial's image or installation records are missing or changed."])
    if paired_login.rstrip().endswith("\nPASS login") and "| userns-rw-bind | PASS | PASS | MATCH |" in paired_login:
        lines.extend(["", "On the pinned SIF, both login runtimes kept the user ID, changed user and mount "
                      "namespaces and returned the writable bind challenge."])
    pairs = []
    for (phase, key), log in logs.items():
        for test, ref, user in re.findall(r"^\| ([\w-]+) \| (PASS|FAIL|BLOCKED) \| (PASS|FAIL|BLOCKED) \|", log, re.M):
            if (ref != "PASS" or user != "PASS") and (phase, test, ref, user) not in pairs:
                pairs.append((phase, test, ref, user))
    if pairs:
        lines.extend(["", "**Rows to review (site/private)**", ""])
        lines.extend("- {} · {} · {}/{}".format(*row) for row in pairs)
    if "Private site summary " in read(trial / "status.txt"):
        lines.extend(["", "Workspace status is available for history. Its older jobs are excluded here."])
    lines.extend(["", "## Prerequisites and actions", "",
                  "| Phase | Source | SIF | Runtime | Host admin | User or application manager | Site review | Security review |",
                  "| --- | --- | --- | --- | --- | --- | --- | --- |"])
    lines += assessments or ["| No completed assessment | UNTESTED | UNTESTED | UNTESTED | — | — | — | — |"]
    lines.extend(["", "A candidate still needs a workload test. A dash means the assessment listed no action. "
                  "Users can supply an approved compiler with cgo, headers, libseccomp and SquashFS tools in personal "
                  "or managed prefixes and choose executable scratch. For direct SIF execution users can supply "
                  "SquashFUSE. Host administrators control user and mount namespace policy, access to /dev/fuse "
                  "and system RPM installation. Multi-ID builds additionally need delegated subordinate IDs and "
                  "authorized mapping helpers. A successful single-owner proof does not test those mappings.",
                  "", "## Independent RPM observation", ""])
    lines.extend(discovery_rows(work, f, uid, image_name, primary, system_hash, private_hash))
    lines += diagnostics(attempt, f)
    lines.extend(["", "**Decision pending.** A working OpenSSL image can supply libraries absent from a plain SIF. "
                  "Qualify each image separately. Repository visibility, RPM inspection and package installation are distinct. "
                  "Private extraction leaves the system RPM database unchanged. An embedded compiler version describes the original build. "
                  "Confirm transport separately and obtain security review of the exact crypto provider, operating environment "
                  "and services before claiming FIPS approval. Keep host and package identifiers private."])
    return save_record(attempt, lines)


def save_record(attempt, lines):
    target = attempt / "site-record.md"
    fd, tmp = tempfile.mkstemp(dir=str(attempt))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write("\n".join(lines) + "\n")
        os.replace(tmp, str(target))
    finally:
        if os.path.exists(tmp):
            os.unlink(tmp)
    return target


if __name__ == "__main__":
    os.umask(0o077)
    brief = sys.argv[4:] == ["--summary"]
    if len(sys.argv) != 4 and not brief:
        sys.exit("Usage: record.py WORK TRIAL ATTEMPT [--summary]")
    try:
        result = record(*map(Path, sys.argv[1:4]), brief=brief)
        if brief:
            print(result)
        else:
            print("Private site record", result)
    except (OSError, ValueError) as exc:
        sys.exit("Cannot generate site record. {}".format(exc))
