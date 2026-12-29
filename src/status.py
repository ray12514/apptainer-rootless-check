"""Summarize existing evidence only. Never execute or source log contents."""
from pathlib import Path
from datetime import datetime, timezone
from hashlib import sha256
import os
import re
import sys
import tempfile

ASSESS = ("assess-login", "assess-build", "assess-compute")
RPM_METADATA = ("rpm-fips", "rpm-fips-installed")
RESEARCH = ("research-1", "research-2")
STAGES = ASSESS + ("packages", "host", "fips", "can-build", "preflight", "verify", "build", "version",
          "image", "linkage", "hello", "login", "test", "mpi-build", "test-1",
          "test-2", "stage-images", "matrix", "python-image", "python", "python-online", "python-build",
          "feature", "rpm", "rpm-plan", "rpm-test", "storage", "smoke", "mpi-1", "mpi-2") + RPM_METADATA + RESEARCH
SCOPED = {"image", "linkage", "hello", "login", "test", "test-1", "test-2",
          "storage", "smoke", "mpi-1", "mpi-2"}
PYTHON = {"python-image", "python", "python-online", "python-build"}
PAIRED = {"login", "test", "test-1", "test-2"}
OPTIONAL_PAIR = {"matrix", "python-build", "feature", *RESEARCH}
MPI = {"mpi-1", "mpi-2", "test-1", "test-2"}
CORE = {"verify", "build", "login", "test", "test-1", "test-2"}
SHA = "[0-9a-f]{64}"


def first(pattern, text, default=""):
    match = re.search(pattern, text, re.M)
    return match.group(1) if match else default


def read_attempt(log):
    text = log.read_text(errors="replace").rstrip()
    # Logs can include complete nested stages (e.g. mpi-build and ranks).
    # Only the outer header identifies the launcher and the stage under test.
    header, scheduler, evidence = (text.split("\n", 3) + ["", ""])[:3]
    stage = first(r"^stage=(\S+)", header)
    if stage not in STAGES:
        return None
    last = text.rsplit("\n", 1)[-1]
    outcome = "PASS" if last == "PASS " + stage else "INCOMPLETE"
    if re.fullmatch("FAIL " + re.escape(stage) + r"(?: \(exit \d+\))?", last):
        outcome = "FAIL"
    digests = set(re.findall(r"^(?:selected_sif_sha256=|SIF SHA-256 )(" + SHA + r")(?:$|\. )", text, re.M))
    if stage in ("image", "python-image"):
        digests.update(re.findall(r"^(" + SHA + r")  /.*\.sif$", text, re.M))
    if stage in RESEARCH:
        digests.update(re.findall(r"^research_sif_sha256=(" + SHA + r")$", text, re.M))
    job_re = r"^slurm_job=(\S+ pbs_job=\S+)$"
    job = first(job_re, scheduler, "unknown")
    if outcome == "PASS":
        if len(digests) > 1:
            outcome = "MIXED IMAGES"
        elif (any(record != job for record in re.findall(job_re, text, re.M)) or
              (job != "unknown" and "none" not in job.split(" pbs_job="))):
            outcome = "MIXED JOBS"
        elif re.search(r"^host_fips=\S+ require_host_fips=0$", text, re.M) and stage not in ASSESS:
            outcome = "LAB ONLY"
    if stage in ASSESS and outcome == "PASS":
        outcome = "ASSESSED"
    if stage == "packages":
        outcome = {"PASS": "INVENTORIED", "FAIL": "UNKNOWN"}.get(outcome, outcome)
    if stage in RPM_METADATA:
        outcome = {"PASS": "METADATA MATCH", "FAIL": "REVIEW"}.get(outcome, outcome)
    return dict(stage=stage, result=outcome,
                host=first(r"^stage=\S+ host=(\S+)", header, "?"),
                utc=first(r"^stage=.*? utc=(\S+)", header, "?"),
                uid=first(r"^stage=.*? uid=(\d+)", header, "?"),
                job=job.replace(" pbs_job=", "/"),
                flag=first(r"^host_fips=(\S+)", text, "unrecorded"),
                evidence=evidence if evidence.startswith("evidence_v=") else "",
                selected=next(iter(digests)) if len(digests) == 1 else "", path=log, text=text)


def manifests(work):
    """Snapshot the workspace records once. They do not revalidate installed files."""
    result = {}
    for key, name in (("installation", "installation"), ("reference", "system"), ("mpi", "mpi")):
        path = work / (name + ".sha256")
        if path.is_file() and not path.is_symlink():
            data = path.read_bytes()
            result[key] = (sha256(data).hexdigest(), data.decode(errors="replace").splitlines())
    return result


def check_inputs(rec, records, paired):
    """Do not promote a successful result from another executable or comparison mode."""
    stage, text = rec["stage"], rec["text"]
    header = dict(re.findall(r"(\w+)=(\S+)", rec["evidence"]))
    if rec["evidence"] and (header.get("evidence_v") != "1" or header.get("compare_system") not in ("0", "1")):
        return "CHECK HEADER"
    if stage in OPTIONAL_PAIR:
        standalone = re.search(r"^System UNTESTED and user build |^\| .* \| Standalone \|$", text, re.M)
        if paired and (standalone or header.get("compare_system") == "0"):
            return "STANDALONE ONLY"
        if not paired and header.get("compare_system") == "1":
            return "PAIRED ONLY"
    uses = []
    if stage in (SCOPED - {"storage"}) | PYTHON | OPTIONAL_PAIR | {"build", "version"}:
        uses.append("installation")
    if stage in PAIRED or stage == "verify" or (stage in OPTIONAL_PAIR and paired):
        uses.append("reference")
    if stage in MPI or stage == "mpi-build":
        uses.append("mpi")
    for key in uses:
        recorded = header.get(key + "_sha256")
        current, rows = records.get(key, (None, []))
        # These stages create their own output after the header. The first
        # paired MPI job can also invoke mpi-build inside its own transcript.
        creates = (stage in ("build", "verify", "mpi-build") or
                   (key == "mpi" and recorded == "none" and stage in ("test-1", "test-2")))
        if header:
            if creates:
                if not rows or not set(rows).issubset(text.splitlines()):
                    return "CHECK " + key.upper()
            elif not recorded or recorded != current:
                return "CHECK " + key.upper()
            elif any(value != current for value in re.findall(
                    r"^evidence_v=1 .* " + key + r"_sha256=(\S+)", text, re.M)):
                return "CHECK " + key.upper()
        # Older transcripts often include the private binary hashes directly.
        # Retain valid historical results, but reject contradictory records.
        for row in rows:
            digest, sep, path = row.partition("  ")
            if sep and re.fullmatch(SHA, digest):
                hashes = set(re.findall(r"^(" + SHA + r")  " + re.escape(path) + "$", text, re.M))
                if hashes and hashes != {digest}:
                    return "CHECK " + key.upper()
    return "PASS"


def python_selection(image, selected):
    path = os.environ.get("PYTHON_IMAGE")
    if path == str(image):
        return selected
    manifest = os.environ.get("PYTHON_MANIFEST")
    if path and manifest and Path(path).is_file() and Path(manifest).is_file():
        line = Path(manifest).read_text(errors="replace").strip()
        match = re.fullmatch("(" + SHA + ")  " + re.escape(path), line)
        if match:
            digest = sha256()
            with Path(path).open("rb") as stream:
                for block in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(block)
            if digest.hexdigest() == match[1]:
                return match[1]
    return ""


def action_summary(scans):
    if not scans:
        return []
    owners = ("HOST_ADMIN", "SITE_REVIEW", "SECURITY_REVIEW", "USER_SPACE")
    lines = ["", "## Who can address the findings", "",
             "A missing tool can be supplied by a user or application manager. Only changes to protected host resources need host privileges.",
             "An empty host column means no privileged change was identified by these probes. Verify deferred and optional workloads separately.",
             "", "| Role and host | Host operator | Site review | Security review | User or application manager |",
             "| --- | --- | --- | --- | --- |"]
    for (stage, host), rec in scans.items():
        actions = re.findall(r"^action=([\w-]+) owner=([A-Z_]+) note=", rec["text"], re.M)
        row = [stage[7:] + " " + host]
        for owner in owners:
            values = [name for name, group in actions if group == owner]
            if rec["result"] != "ASSESSED" or "assessment_actions=" not in rec["text"]:
                row.append("RESCAN")
            else:
                row.append(", ".join(values) or "—")
        lines.append("| " + " | ".join(row) + " |")
    return lines


def site_brief(latest, stamp, selected, research_sha, actions):
    lines = ["# Site trial for Apptainer", "", "Prepared " + stamp + ". Private draft for site review.",
             "", "Primary SIF  " + (selected or "unselected"),
             "Research SIF  " + (research_sha or "unselected"), "",
             "Each row is an independent attempt. Confirm the hosts, job IDs and inputs before signing off.",
             "", "| Check | Result | Host | UTC | UID | Host FIPS flag | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- | --- |"]
    fields = [("host", "Runtime prerequisites"), ("fips", "Go provider probe"),
              ("can-build", "Source prerequisites"), ("build", "Private installation"),
              ("version", "Installation audit"), ("image", "Local SIF assembly"),
              ("linkage", "Image loader"), ("hello", "Image greeting"), ("mpi-build", "MPI compilation")]
    if "login" in CORE:
        fields += [("login", "Paired login check"), ("test", "Paired local capabilities"),
                   ("test-1", "Paired one-node MPI"), ("test-2", "Paired two-node MPI")]
    else:
        fields += [("smoke", "Single-host smoke test"), ("mpi-1", "One-node MPI"), ("mpi-2", "Two-node MPI")]
    fields += [("matrix", "Distribution images"), ("python-image", "Python SIF assembly"), ("python", "Python install"),
               ("python-online", "Python HTTPS"), ("python-build", "Python recipe and install"),
               ("feature", "Data SIF feature"), ("research-1", "One-node LAMMPS"),
               ("research-2", "Two-node LAMMPS"), ("packages", "Repository inventory"),
               ("rpm", "Build and audit RPM"), ("rpm-plan", "Local transaction dry run"),
               ("rpm-fips", "Candidate RPM crypto metadata"), ("rpm-fips-installed", "Installed RPM crypto metadata"),
               ("rpm-test", "Installed RPM execution")]
    for stage, label in fields:
        rec = latest.get(stage)
        if not rec:
            lines.append("| {} | UNTESTED | | | | | |".format(label))
            continue
        lines.append("| {label} | {result} | {host} | {utc} | {uid} | {flag} | {job} |".format(label=label, **rec))
    lines.extend(actions)
    lines.extend(["", "Each result covers its own inputs. See [the evidence](summary.md) for versions, "
                  "per-host prerequisites, comparison logs and any differences between installations.",
                  "Lab runs are excluded from site qualification. FIPS approval and fabric use require independent review.",
                  "", "## Instructions to confirm for this system", "",
                  "- Connected host and trusted sources for downloads, wheels and public CAs",
                  "- Permitted compiler host, executable scratch, shared installation and SIF location",
                  "- Approved base image digest, Python requirements and image build procedure",
                  "- MPI module, process manager, provider, approved binds and scheduler options",
                  "- Native performance baseline, observed transport and application acceptance criteria",
                  "- Admin changes, approved RPM, security determination, rollout owner and rollback plan",
                  "", "## Recommendation pending review", "",
                  "Document the workloads supported, unresolved gaps, owner and next review date."])
    return lines


def summarize(work, image, selected, research_sha=""):
    latest = {}
    hosts = {}
    records = manifests(work)
    python_sha = python_selection(image, selected)
    counts = {}
    other = 0
    python_other = 0
    research_other = 0
    logs = (work / "logs").glob("*")
    for file in logs:
        if not file.is_file() or file.is_symlink():
            continue
        rec = read_attempt(file)
        if not rec:
            continue
        stage = rec["stage"]
        # Prefer the start recorded by the launcher. Copying a log or a
        # long-running old job finishing late should not mask a newer attempt.
        modified = file.stat().st_mtime_ns
        when = rec["utc"]
        if not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ", when):
            when = datetime.fromtimestamp(modified / 1e9, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        rec["order"] = (when, modified, file.name)
        digest = rec["selected"]
        if stage in RESEARCH:
            if research_sha and digest and digest != research_sha:
                research_other += 1
                continue
            if rec["result"] == "PASS" and (not digest or not research_sha):
                rec["result"] = "CHECK RESEARCH IMAGE"
        if stage in PYTHON:
            if python_sha and digest and digest != python_sha:
                python_other += 1
                continue
            if rec["result"] == "PASS" and (not digest or not python_sha):
                rec["result"] = "CHECK PYTHON IMAGE"
        if stage in SCOPED or stage in ("verify", "preflight"):
            if digest and digest != selected:
                other += 1
                continue
            if stage in SCOPED and not digest and rec["result"] == "PASS":
                rec["result"] = "UNVERIFIED IMAGE"
        if stage == "rpm-test" and rec["result"] == "PASS" and (not digest or (selected and digest != selected)):
            rec["result"] = "CHECK RPM IMAGE"
        if rec["result"] == "PASS":
            rec["result"] = check_inputs(rec, records, "login" in CORE)
        key = (stage, rec["host"])
        if key not in hosts or rec["order"] > hosts[key]["order"]:
            hosts[key] = rec
        if stage not in latest or rec["order"] > latest[stage]["order"]:
            latest[stage] = rec
        counts[stage] = counts.get(stage, 0) + 1
    scans = {key: rec for key, rec in sorted(hosts.items()) if key[0] in ASSESS}
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    lines = ["# Apptainer site evidence", "", "Generated " + stamp, "",
             "Primary image  " + str(image), "SHA-256  " + (selected or "no verified image"),
             "", "Latest recorded attempt per stage in this WORK. Primary image checks are filtered by digest.",
             "Each row describes one launch host and job. Rows may come from different attempts.",
             "CHECK results need review against the selected inputs. Older logs may lack manifest identities.",
             "Omitted earlier attempts ({}), runs on other primary images ({}). Run ./check report for history.".format(
                 sum(counts.values()) - len(latest), other), "",
             "| Stage | Result | Host | UTC | Host FIPS | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- |"]
    detail = ["", "## Recorded binaries", "",
              "Current workspace manifests. Status does not revalidate executable files.", ""]
    if python_sha or python_other:
        detail.extend(["Python SIF manifest selection  " + python_sha,
                       "Other Python images omitted  " + str(python_other)])
    if research_sha or research_other:
        detail.extend(["Research SIF selection  " + research_sha,
                       "Other research images omitted  " + str(research_other)])
    for key, (identity, rows) in records.items():
        detail.append("    {}_sha256={}".format(key, identity))
        detail.extend("    " + line for line in rows)
    for stage in STAGES:
        rec = latest.get(stage)
        if not rec:
            if stage in CORE:
                lines.append("| {} | UNTESTED | | | | |".format(stage))
            continue
        lines.append("| {stage} | {result} | {host} | {utc} | {flag} | {job} |".format(**rec))
        text = rec["text"]
        detail.extend(["", "## " + stage, "", "Log  " + str(rec["path"]), ""])
        summary = first(r"^Comparison summary (.+)$", text)
        if summary:
            detail.append("Comparison  " + summary)
        # Only quote the recorded result fields, never whole logs or shell settings.
        for line in dict.fromkeys(text.splitlines()):
            if re.match(r"^(?:evidence_v=|PRETTY_NAME=|Existing Apptainer on PATH:|System .* and user build |"
                        r"expected_version=|APPTAINER_SUID_INSTALL=|go version go|host_fips=|"
                        r"go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|planned_package=|"
                        r"\s*MPI_(?:RESULT=|TIMING=|LIBRARY |MAPPED |(?:native|system|user) run)|"
                        r"image_probe_xpmem=|MPI_RESULT=|image_source=|rpm_candidate=|installed_package=|existing_apptainer=|"
                        r"overlay_mode=|inside_uid=|root_filesystem=|Writable bind round trip|"
                        r"kit_source_target=|package_cli=|installed_rpm=|installed_apptainer_native=|"
                        r"package_manager=|repository_rpm=|latest_visible_rpm=|installed_matches_visible_evr=|"
                        r"assessment_role=|assessment_file=|assessment_actions=|action=|assessment=|RESEARCH_RESULT=|"
                        r"rpm_component=|rpm_profile=|rpm_metadata=|GOFIPS140=|GOEXPERIMENT=|DefaultGODEBUG=|"
                        r"path_go=|selected_go=|reference_build_go=|namespace_limit=|"
                        r"research_sif_sha256=|input_sha256=|profile_sha256=|energy_comparison=|"
                        r"selected_sif_sha256=|storage role=|ERROR |FATAL:|\| [\w-]+ \| |"
                        r"Advertised commands|Helper names)", line):
                detail.append("    " + line)
    warnings = []
    for (stage, host), rec in sorted(hosts.items()):
        if stage in ASSESS or rec is latest[stage] or rec["result"] in ("PASS", "INVENTORIED", "METADATA MATCH"):
            continue
        warnings.extend(["", "Other host to review  {stage} on {host}, job {job}, {utc}, {result}.".format(**rec)])
        detail.extend(["", "Log for {} on {}  {}".format(stage, host, rec["path"])])
    # A site may have installed more than one RPM. Metadata from one CLI
    # cannot describe the binary exercised by an independent runtime test.
    rpm_ids = {first(r"^package_cli=installed .* sha256=(" + SHA + r")$", latest[name]["text"])
               for name in ("rpm-fips-installed", "rpm-test") if name in latest}
    if len(rpm_ids - {""}) > 1:
        warnings.extend(["", "Installed RPM metadata and execution refer to different CLI hashes. Review both logs."])
    lines.extend(warnings)
    if scans:
        lines.extend(["", "## Host readiness", "",
                      "Latest assessment per role and host. CANDIDATE still needs a workload test.",
                      "", "| Role | Host | Source | RPM | SIF | Runtime | Python CA | MPI compile | Fabric | Go version | Namespaces | FUSE device | Helpers |",
                      "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |"])
        for (stage, host), rec in scans.items():
            values = dict(re.findall(r"^assessment=([\w-]+) result=([A-Z_]+) ", rec["text"], re.M))
            if rec["result"] != "ASSESSED":
                values = {}
            keys = ("source-build", "rpm-build", "sif-assembly", "direct-runtime", "python-ca", "mpi-compile", "libfabric",
                    "go-compiler", "namespaces", "fuse-device", "mount-helpers")
            row = [stage[7:], host] + [values.get(k, "UNKNOWN") for k in keys]
            lines.append("| " + " | ".join(row) + " |")
            if latest[stage] is not rec:
                detail.extend(["", "## {} on {}".format(stage, host), "", "Log  " + str(rec["path"]), ""])
                detail.extend("    " + x for x in rec["text"].splitlines() if x.startswith(
                    ("assessment", "action=", "selected_go=", "path_go=", "reference_build_go=", "namespace_limit=")))
    actions = action_summary(scans)
    lines.extend(actions)
    for stage in RPM_METADATA:
        if stage in latest:
            rec = latest[stage]
            profile = first(r"^rpm_profile=([a-z0-9-]+) ", rec["text"])
            if rec["result"] == "METADATA MATCH" and profile:
                lines.extend(["", stage + " build profile " + profile + ". Runtime activation and approval are untested."])
    if "packages" in latest:
        lines.extend(["", first(r"^(latest_visible_rpm=.*)$", latest["packages"]["text"],
                                "Repository candidate unknown. See the package inventory log.")])
    login = latest.get("login")
    if "login" in CORE and login and login["result"] == "PASS":
        lines.extend(["", "Login passed on this image on {}. Both runtimes kept the host UID, changed namespaces and returned the writable bind.".format(login["host"])])
        if all(re.search(r"^" + side + r" runtime\n(?:\n|    .*\n)*?    inside_image_fips_probe=passed$",
                         login["text"], re.M) for side in ("system", "user")):
            lines.append("Both login runs recorded the in-image FIPS probe passing.")
    for stage in ("build", "fips", "can-build", "preflight", "verify"):
        rec = latest.get(stage)
        if rec and rec["result"] == "PASS":
            mode = first(r"^(fips_backend=redhat-openssl openssl_fips_enabled=true.*|go_fips_enabled=true .*)$", rec["text"])
            if mode:
                lines.extend(["", "Host probe during {} on {}  {}".format(stage, rec["host"], mode)])
                break
    if not latest:
        lines.extend(["", "No matching records found. Check WORK and the image settings."])
    lines.extend(["", "FIPS evidence covers recorded host flags and probe processes only. Formal approval requires site review.",
                  "A pass applies only to the tested workload. Inspect version, helper and policy differences before recommending deployment."])
    return lines, detail, site_brief(latest, stamp, selected, research_sha, warnings + actions)


if __name__ == "__main__":
    if sys.argv[4:] == ["0"]:
        CORE = {"preflight", "build", "smoke", "mpi-1", "mpi-2"}
    work = Path(sys.argv[1])
    lines, detail, brief = summarize(work, sys.argv[2], sys.argv[3], os.environ.get("RESEARCH_SHA256", ""))
    out = Path(tempfile.mkdtemp(prefix="site-evidence.", dir=str(work))) / "summary.md"
    out.write_text("\n".join(lines + detail) + "\n")
    out.with_name("brief.md").write_text("\n".join(brief) + "\n")
    print("\n".join(lines))
    print("\nPrivate site summary", out)
    print("Private review draft", out.with_name("brief.md"))
