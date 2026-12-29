"""Summarize existing evidence only. Never execute or source log contents."""
from pathlib import Path
from datetime import datetime, timezone
import re
import sys
import tempfile

STAGES = ("can-build", "preflight", "verify", "build", "image", "linkage", "hello", "login", "test", "test-1",
          "test-2", "stage-images", "matrix", "python-image", "python", "python-build",
          "feature", "rpm", "rpm-test", "storage", "smoke", "mpi-1", "mpi-2")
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
    return dict(stage=stage, result=result[1] if result else "INCOMPLETE",
                host=first(r"^stage=\S+ host=(\S+)", text, "?"),
                utc=first(r"^stage=.*? utc=(\S+)", text, "?"),
                job=first(r"^slurm_job=(.*)", text, "unknown").replace(" pbs_job=", "/"),
                flag=first(r"^host_fips=(\S+)", text, "unrecorded"),
                selected=selected, path=log, text=text)


def summarize(work, image, selected):
    latest = {}
    counts = {}
    other = 0
    logs = sorted((work / "logs").glob("*"), key=lambda p: (p.stat().st_mtime_ns, p.name))
    for file in logs:
        if not file.is_file():
            continue
        rec = read_attempt(file)
        if not rec:
            continue
        stage = rec["stage"]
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
                        r"go_fips_enabled=|fips_backend=|sha256_provider=|inside_image_fips_probe=|"
                        r"image_probe_xpmem=|MPI_RESULT=|image_source=|rpm_candidate=|installed_package=|existing_apptainer=|"
                        r"overlay_mode=|inside_uid=|root_filesystem=|Writable bind round trip|"
                        r"selected_sif_sha256=|storage role=|ERROR |FATAL:|\| [\w-]+ \| |"
                        r"Advertised commands|Helper names)", line):
                detail.append("    " + line)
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
    return lines, detail


if __name__ == "__main__":
    if sys.argv[4:] == ["0"]:
        CORE = {"preflight", "build", "smoke", "mpi-1", "mpi-2"}
    work = Path(sys.argv[1])
    lines, detail = summarize(work, sys.argv[2], sys.argv[3])
    out = Path(tempfile.mkdtemp(prefix="site-evidence.", dir=str(work))) / "summary.md"
    out.write_text("\n".join(lines + detail) + "\n")
    print("\n".join(lines))
    print("\nPrivate site summary", out)
