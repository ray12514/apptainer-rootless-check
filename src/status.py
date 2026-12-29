"""Summarize existing evidence only. Never execute or source log contents."""
from pathlib import Path
from datetime import datetime, timezone
import os
import re
import sys
import tempfile

ASSESS = ("assess-login", "assess-build", "assess-compute")
RPM_METADATA = ("rpm-fips", "rpm-fips-installed")
RESEARCH = ("research-1", "research-2")
STAGES = ASSESS + ("packages", "can-build", "preflight", "verify", "build", "image", "linkage", "hello", "login", "test", "test-1",
          "test-2", "stage-images", "matrix", "python-image", "python", "python-online", "python-build",
          "feature", "rpm", "rpm-plan", "rpm-test", "storage", "smoke", "mpi-1", "mpi-2") + RPM_METADATA + RESEARCH
SCOPED = {"image", "linkage", "hello", "login", "test", "test-1", "test-2",
          "storage", "smoke", "mpi-1", "mpi-2"}
CORE = {"verify", "build", "login", "test", "test-1", "test-2"}
SHA = "[0-9a-f]{64}"


def first(pattern, text, default=""):
    match = re.search(pattern, text, re.M)
    return match.group(1) if match else default


def read_attempt(log):
    text = log.read_text(errors="replace").rstrip()
    stage = first(r"^stage=(\S+)", text.split("\n", 1)[0])
    if stage not in STAGES:
        return None
    result = re.fullmatch(r"(PASS|FAIL) " + re.escape(stage) + r"(?: \(exit \d+\))?", text.split("\n")[-1])
    selected = first(r"^selected_sif_sha256=(" + SHA + r")$", text)
    if not selected:
        selected = first(r"^SIF SHA-256 (" + SHA + r")\b", text)
    if not selected:
        selected = first(r"^(" + SHA + r")  /.*\.sif$", text)
    outcome = result[1] if result else "INCOMPLETE"
    if stage in ASSESS and outcome == "PASS":
        outcome = "ASSESSED"
    if stage == "packages":
        outcome = {"PASS": "INVENTORIED", "FAIL": "UNKNOWN"}.get(outcome, outcome)
    if stage in RPM_METADATA:
        outcome = {"PASS": "METADATA MATCH", "FAIL": "REVIEW"}.get(outcome, outcome)
    return dict(stage=stage, result=outcome,
                host=first(r"^stage=\S+ host=(\S+)", text, "?"),
                utc=first(r"^stage=.*? utc=(\S+)", text, "?"),
                job=first(r"^slurm_job=(.*)", text, "unknown").replace(" pbs_job=", "/"),
                flag=first(r"^host_fips=(\S+)", text, "unrecorded"),
                selected=selected, path=log, text=text)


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
             "Latest evidence in this workspace. Confirm the host classes and inputs before signing off.",
             "", "| Check | Result | Host | UTC | UID | Host FIPS flag |",
             "| --- | --- | --- | --- | --- | --- |"]
    fields = [("can-build", "Source prerequisites"), ("build", "Private installation"),
              ("image", "Local SIF assembly")]
    if "login" in CORE:
        fields += [("login", "Paired login check"), ("test", "Paired local capabilities"),
                   ("test-1", "Paired one-node MPI"), ("test-2", "Paired two-node MPI")]
    else:
        fields += [("smoke", "Single-host smoke test"), ("mpi-1", "One-node MPI"), ("mpi-2", "Two-node MPI")]
    fields += [("matrix", "Distribution images"), ("python", "Python install"),
               ("python-online", "Python HTTPS"), ("python-build", "Python recipe and install"),
               ("feature", "Data SIF feature"), ("research-1", "One-node LAMMPS"),
               ("research-2", "Two-node LAMMPS"), ("packages", "Repository inventory"),
               ("rpm", "Build and audit RPM"), ("rpm-plan", "Local transaction dry run"),
               ("rpm-fips", "Candidate RPM crypto metadata"), ("rpm-fips-installed", "Installed RPM crypto metadata"),
               ("rpm-test", "Installed RPM execution")]
    for stage, label in fields:
        rec = latest.get(stage)
        if not rec:
            lines.append("| {} | UNTESTED | | | | |".format(label))
            continue
        uid = first(r"^stage=.*? uid=(\d+)", rec["text"], "?")
        lab = " (lab)" if "require_host_fips=0" in rec["text"] else ""
        lines.append("| {} | {}{} | {} | {} | {} | {} |".format(
            label, rec["result"], lab, rec["host"], rec["utc"], uid, rec["flag"]))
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
    counts = {}
    other = 0
    research_other = 0
    scans = {}
    logs = sorted((work / "logs").glob("*"), key=lambda p: (p.stat().st_mtime_ns, p.name))
    for file in logs:
        if not file.is_file():
            continue
        rec = read_attempt(file)
        if not rec:
            continue
        stage = rec["stage"]
        if stage in RESEARCH:
            digest = first(r"^research_sif_sha256=(" + SHA + r")$", rec["text"])
            if research_sha and digest and digest != research_sha:
                research_other += 1
                continue
            if rec["result"] == "PASS" and (not digest or not research_sha):
                rec["result"] = "CHECK RESEARCH IMAGE"
        if stage in ASSESS:
            scans[stage, rec["host"]] = rec
        if stage in SCOPED and rec["selected"] and rec["selected"] != selected:
            other += 1
            continue
        if stage in SCOPED and not rec["selected"] and rec["result"] == "PASS":
            rec["result"] = "UNVERIFIED IMAGE"
        latest[stage] = rec
        counts[stage] = counts.get(stage, 0) + 1
    stamp = datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")
    lines = ["# Apptainer site evidence", "", "Generated " + stamp, "",
             "Primary image  " + str(image), "SHA-256  " + (selected or "no verified image"),
             "", "Latest recorded attempt per stage in this WORK. Primary image checks are filtered by digest.",
             "Other stages have separate inputs. See the logs for exact toolchains, images and settings.",
             "Omitted earlier attempts ({}), runs on other primary images ({}). Run ./check report for history.".format(
                 sum(counts.values()) - len(latest), other), "",
             "| Stage | Result | Host | UTC | Host FIPS | Job Slurm/PBS |",
             "| --- | --- | --- | --- | --- | --- |"]
    detail = ["", "## Recorded binaries", ""]
    if research_sha or research_other:
        detail.extend(["Research SIF selection  " + research_sha,
                       "Other research images omitted  " + str(research_other)])
    for name in ("system.sha256", "installation.sha256"):
        record = work / name
        if record.is_file():
            detail.extend("    " + line for line in record.read_text(errors="replace").splitlines())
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
            if re.match(r"^(?:PRETTY_NAME=|Existing Apptainer on PATH:|System .* and user build |"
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
    if login and login["result"] == "PASS":
        lines.extend(["", "Login passed on this image. Both runtimes kept the host UID, changed namespaces and returned the writable bind."])
        if login["text"].count("inside_image_fips_probe=passed") >= 2:
            lines.append("Both login runs recorded the in-image FIPS probe passing.")
    for stage in ("build", "can-build", "preflight", "verify"):
        rec = latest.get(stage)
        if rec and rec["result"] == "PASS":
            mode = first(r"^(fips_backend=redhat-openssl openssl_fips_enabled=true.*|go_fips_enabled=true .*)$", rec["text"])
            if mode:
                lines.extend(["", "Host probe during " + stage + "  " + mode])
                if "require_host_fips=0" in rec["text"]:
                    lines.append("LAB ONLY. The host FIPS requirement was disabled.")
                break
    if not latest:
        lines.extend(["", "No matching records found. Check WORK and the image settings."])
    lines.extend(["", "FIPS evidence covers recorded host flags and probe processes only. Formal approval requires site review.",
                  "A pass applies only to the tested workload. Inspect version, helper and policy differences before recommending deployment."])
    return lines, detail, site_brief(latest, stamp, selected, research_sha, actions)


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
