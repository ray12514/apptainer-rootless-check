"""Produce one portable receipt per login trial and one offline fleet report."""
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
from datetime import datetime

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "fleet-results"
HASH = r"[0-9a-f]{64}"
SITE = r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,31}"
ROLES = ("system", "rpm", "build")
TITLES = {"system": "System", "rpm": "RPM", "build": "Our build", "original": "Original build"}
SCHEMA = "apptainer-login-v1"
STATES = ("PASS", "FAIL", "BLOCKED", "UNTESTED")
UNKNOWN = "unknown"


def require(ok, why):
    if not ok:
        raise ValueError(why)


def text(path):
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def field(pattern, data, default=UNKNOWN):
    match = re.search(pattern, data, re.M)
    return match[1] if match else default


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":"),
                                     ensure_ascii=True).encode()).hexdigest()


def atomic(path, data):
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=str(path.parent), delete=False) as stream:
        stream.write(data)
    os.replace(stream.name, str(path))


def reason(log, code):
    for marker, description in (
        ("required openssl backend is unavailable", "Required OpenSSL backend unavailable"),
        ("can't initialize openssl", "OpenSSL initialization failed"),
        ("libxpmem.so", "Check the image probe and Cray XPMEM linkage"),
        ("host fips flag is not 1", "Host FIPS flag unavailable or off"),
        ("fips test override", "Host test override present"),
        ("go >=1.26.10", "Go compiler below minimum or unrecognized"),
        ("load a go toolchain", "Go toolchain missing"),
        ("go_fips_enabled=false", "Native Go FIPS probe inactive"),
        ("sha-256 mismatch", "Digest verification failed"),
        ("cannot execute in", "Scratch execution blocked"),
        ("cannot open /dev/fuse", "FUSE device unavailable"),
        ("namespace_probe=failed", "Namespace probe failed"),
        ("invalid argument", "Invalid argument during launch, check overlay and storage"),
        ("error while loading shared libraries", "Shared library unavailable"),
        ("could not resolve host", "Download host unreachable"),
        ("failed to connect", "Download connection failed"),
        ("missing libseccomp development", "Missing libseccomp development files"),
    ):
        if marker in log.lower():
            return description
    return {"runtime-selection": "No usable selected executable", "rpm-source": "Matching signed RPM input needed",
            "runtime-startup": "The executable did not start or resolve its configuration",
            "build-manifest": "Private installation identity check failed",
            "overlay-selection": "The requested overlay configuration could not be applied",
            "image-checksum": "Image identity check failed", "inputs-changed": "Inputs changed during execution",
            "rpm-tools": "RPM tools unavailable", "image-creation": "Could not assemble control SIF",
            "rpm-acquire": "RPM or extraction tools unavailable", "rpm-signature": "RPM signature check failed",
            "rpm-payload": "Package layout or payload checks failed", "runtime-prerequisites": "Runtime prerequisites missing",
            "compile": "Source verification or compilation stopped", "host-policy": "Host FIPS check stopped",
            "smoke": "Launch or in-image check failed", "ok": "UID, namespaces and writable bind verified"}.get(code, code)


def runtime(folder, role, sha):
    path = folder / role
    raw = text(path / "lane.tsv")
    values = dict(line.split("\t", 1) for line in raw.splitlines())
    log = text(path / "run.log")
    if role == "build" and text(folder / "compile").strip() != "PASS":
        values = dict(result="BLOCKED", reason="compile")
        log = text(folder / "compile.log")
    status = values.get("result", "BLOCKED")
    if status in ("PASS", "FAIL"):
        require(sha and values["sif_sha256"] == sha, "Inconsistent SIF selection")
    if status == "PASS":
        # Recheck the shell evidence before turning a status into a portable result.
        ids = re.search(r"^inside_uid=(\d+) host_userns=(\S+) inside_userns=(\S+) "
                        r"host_mntns=(\S+) inside_mntns=(\S+)$", log, re.M)
        require(ids and ids[1] == str(os.getuid()) and ids[1] != "0" and ids[2] != ids[3]
                and ids[4] != ids[5] and "selected_sif_sha256=" + sha in log.splitlines()
                and "Writable bind round trip passed on " in log, "Missing shell evidence")
    lane = {k: values.get(k, UNKNOWN) for k in ("version", "sha256", "starter_sha256", "go",
            "provider", "suid", "overlay", "rpm_source", "rpm_sha256", "rpm_nevra")}
    lane["go"] = field(r"^(go\d+\.\d+(?:\.\d+)?)", lane["go"])
    code = values.get("reason", "missing-receipt")
    lane.update(result=status, reason=reason("" if status == "PASS" else log, code))
    return lane


def fresh(folder):
    os_release, arch, utc, kind, rpm_source, overlay, target = text(folder / "profile").splitlines()
    survey = text(folder / "assessment.log")
    checks = dict(re.findall(r"^assessment=([a-z-]+) result=([A-Z_]+) ", survey, re.M))
    actions = dict(re.findall(r"^action=([a-z-]+) owner=([A-Z_]+) ", survey, re.M))
    mode = field(r"^host_fips=([01]) ", survey)
    sha = text(folder / "image-digest").strip() or None
    image = dict(kind=kind, sha256=sha)
    for role in ROLES:
        image[role] = runtime(folder, role, sha)
    build_log = text(folder / "compile.log")
    archive = text(folder / "source-digest").strip() or None
    compiled = text(folder / "compile").strip()
    notes = []
    if compiled == "PASS":
        require(archive and "APPTAINER_SUID_INSTALL=0" in build_log.splitlines(), "Missing non-setuid build evidence")
        notes.append("Private source build passed the non-setuid audit.")
    if (folder / "source/libseccomp/files.sha256").is_file():
        notes.append("The user supplied private libseccomp development files.")
    assembler = text(folder / "assembled-by").strip()
    if assembler in ROLES:
        notes.append(TITLES[assembler] + " assembled this local control image.")
    if re.search(r"^storage role=system-tmp .*noexec", survey, re.M):
        notes.append("System temp is noexec. Build scratch was selected separately.")
    if not checks:
        notes.append("No complete host inventory was available.")
    cached = field(r"^latest_visible_rpm=apptainer evr=([a-zA-Z0-9._+~:-]+) ", text(folder / "packages.log"))
    return dict(os=os_release, arch=arch, host_fips=mode, utc=utc, source_sha256=archive,
                images=[image], assessment=dict(checks=checks, actions=actions), notes=notes,
                settings=dict(rpm=rpm_source, overlay=overlay, target=target, cached_rpm=cached,
                              path_go=field(r"^path_go=.* version=(go[0-9.]+)", survey),
                              compile=compiled))


def validate(record):
    require(record["schema"] == SCHEMA and re.fullmatch(SITE, record["site"]), "Unknown schema or site alias")
    require(record["method"] in ("collect", "run"), "Invalid trial origin")
    datetime.strptime(record["utc"], "%Y-%m-%dT%H:%M:%SZ")
    require(record["host_fips"] in ("0", "1", UNKNOWN), "Invalid host flag")
    require(isinstance(record["images"], list) and 1 <= len(record["images"]) <= 2, "Invalid image count")
    require(record["source_sha256"] is None or re.fullmatch(HASH, record["source_sha256"]), "Invalid source digest")
    require(len(set(i["kind"] for i in record["images"])) == len(record["images"]), "Duplicate image rows")
    for image in record["images"]:
        require(image["kind"] in ("plain", "openssl", "external"), "Unrecognized control")
        sha = image["sha256"]
        require(sha is None or re.fullmatch(HASH, sha), "Invalid SIF digest")
        for key in ROLES + (("original",) if "original" in image else ()):
            lane = image[key]
            require(lane["result"] in STATES, "Invalid result")
            if lane["result"] in ("PASS", "FAIL"):
                require(record["host_fips"] == "1" and sha and re.fullmatch(HASH, lane["sha256"]),
                        "Missing FIPS host, image or executable identity")
                if key == "rpm":
                    require(re.fullmatch(HASH, lane["rpm_sha256"]), "Missing RPM digest")
            for name in ("version", "reason", "go", "provider"):
                require(isinstance(lane[name], str), "Invalid runtime field")
    return record


def verdict(image, record):
    pair = (image["rpm"]["result"], image["build"]["result"])
    if all(x in ("PASS", "FAIL") for x in pair) and (record.get("different_host") or
            image["rpm"].get("overlay", UNKNOWN) not in ("default", "driver") or
            image["rpm"].get("overlay") != image["build"].get("overlay")):
        return "MIXED"
    if pair == ("PASS", "PASS"):
        return "MATCH"
    if pair == ("FAIL", "FAIL"):
        return "BOTH FAIL"
    return "DIFFER" if set(pair) == {"FAIL", "PASS"} else "OPEN"


def show(value):
    # Never treat fields from an imported file as Markdown, HTML, or links.
    return re.sub(r"[^a-zA-Z0-9 ._+():,~-]", " ", str(value or UNKNOWN))[:180]


def load(path):
    require(path.is_file() and path.stat().st_size <= 262144, "Missing or oversized record")
    data = json.loads(text(path))
    checksum = data.pop("record_sha256")
    require(checksum == digest(data), "Record checksum changed")
    return validate(data)


def table(rows, title, headings):
    out = ["", "## " + title, "", "| " + " | ".join(headings) + " |", "| " + " | ".join(["---"] * len(headings)) + " |"]
    for values in rows:
        out.append("| " + " | ".join(show(x) for x in values) + " |")
    return out


def render(records):
    records.sort(key=lambda r: (r["site"], r["utc"], digest(r)))
    sites = {r["site"] for r in records}
    results, artifacts, inventory, identities, findings = [], [], [], [], []
    by_image = {}
    for index, r in enumerate(records, 1):
        label = r["site"] + " R" + str(index)
        details = []
        seen = set()
        cfg = r.get("settings", {})
        survey = r.get("assessment", {})
        actions = survey.get("actions", {})
        checks = survey.get("checks", {})
        inventory.append([label, r["os"], r["arch"], r["host_fips"], cfg.get("path_go"),
                          checks.get("go-compiler"), checks.get("namespaces"), checks.get("fuse-device"),
                          checks.get("libseccomp"), cfg.get("compile", "saved")])
        identities.append([label, r["utc"], r["method"], r.get("kit"), r["source_sha256"]])
        for image in r["images"]:
            key = image["sha256"]
            kind = image["kind"]
            if key:
                by_image.setdefault(key, []).append((label, kind, verdict(image, r), r["site"]))
            results.append([label, kind, (key or "missing")[:12]] +
                           [image[name]["result"] for name in ROLES] + [verdict(image, r)])
            for name in ROLES + (("original",) if "original" in image else ()):
                v = image[name]
                identity = (name, v.get("sha256"), v.get("provider"), v.get("version"), v.get("overlay"))
                if identity not in seen:
                    seen.add(identity)
                    artifacts.append([label, TITLES[name], v.get("version"), v.get("go"), v.get("provider"),
                                      v.get("overlay"), v.get("rpm_nevra") if v.get("rpm_nevra") not in (None, UNKNOWN)
                                      else v.get("rpm_source"),
                                      (v.get("sha256") or UNKNOWN)[:12]])
                if v["result"] != "PASS" or name == "original":
                    details.append("{} {} {}. {}".format(kind, TITLES[name], v["result"], v["reason"]))
            rpm, build = image["rpm"], image["build"]
            if "original" in image and image["original"]["result"] == "FAIL" and build["result"] == "PASS":
                details.append("The rebuilt runtime passed the same {} SIF that failed with the original build.".format(kind))
            if verdict(image, r) == "MATCH":
                a, b = [field(r"^(\d+\.\d+\.\d+)", v["version"]) for v in (rpm, build)]
                if a != b:
                    details.append("Both passed the {} workload at different or unidentified release versions.".format(kind))
            elif verdict(image, r) == "DIFFER":
                details.append("The two candidates behaved differently on the identical {} SIF.".format(kind))
            if rpm.get("overlay") != build.get("overlay"):
                details.append("Check the recorded overlay choices before attributing a difference to the compiler.")
        findings.extend(["", "### " + show(label), ""])
        if cfg:
            details.append("Selected RPM input {}. Latest cached version {}. Source target {}.".format(
                cfg.get("rpm"), cfg.get("cached_rpm"), cfg.get("target")))
        details.extend(r.get("notes", []))
        if any("openssl backend unavailable" in x.lower() for x in details):
            details.append("The runtime reported an unavailable OpenSSL backend. The plain shell challenge runs no image crypto probe.")
        if not checks:
            details.append("Prerequisite inventory unavailable for this trial.")
        for owner, label_text in (("HOST_ADMIN", "Host controls"), ("USER_SPACE", "User or application team"),
                                  ("SITE_REVIEW", "Check local access"), ("SECURITY_REVIEW", "Check provider settings")):
            items = sorted(k for k, v in actions.items() if v == owner)
            if items:
                details.append(label_text + " at inventory time - " + ", ".join(items) + ".")
        findings.extend("- " + show(x) for x in dict.fromkeys(details))
        if not details:
            findings.append("- No additional findings recorded.")
        hashes = r["images"][0]["rpm"].get("rpm_sha256")
        if hashes and hashes != UNKNOWN:
            findings.append("- RPM SHA-256 `" + show(hashes) + "`")
    rows = []
    common = 0
    for sha, group in sorted(by_image.items()):
        if len(set(t[3] for t in group)) > 1:
            common += 1
        rows.append([sha, ", ".join(t[0] + " " + t[1] for t in group)])
    summary = ["# Apptainer login comparison", "",
               "**Sites {} · Trials {} · Image comparisons {}**".format(len(sites), len(records), len(results)), "",
               "RPM vs our build — " + " · ".join("{} {}".format(key, sum(row[-1] == key for row in results))
                   for key in ("MATCH", "DIFFER", "BOTH FAIL", "MIXED", "OPEN")), "",
               "The same workload checks the nonzero user ID, new user and mount namespaces and a writable bind. "
               "The OpenSSL fixture also runs its own crypto probe. MATCH requires both candidates to pass that image. "
               "MIXED flags different hosts or unmatched overlay settings. OPEN includes missing inputs and untested launches. The installed system result stays visible independently.",
               "", "Each completed row uses one image digest across all three phases. "
               "Distinct image digests shared by multiple sites — {}. Compare full digests to confirm portability.".format(common)]
    summary += table(results, "Three phases", ["Trial", "SIF", "SHA-256 prefix", "1 System", "2 RPM", "3 Our build", "RPM vs build"])
    summary += table(inventory, "Host and build prerequisites",
                     ["Trial", "OS", "CPU", "FIPS flag", "Go on PATH", "Go check", "Namespaces", "FUSE", "libseccomp", "Build"])
    summary += ["", "The inventory precedes user-supplied dependencies on new runs. A saved trial may have a later inventory. "
                "Users can supply compilers, headers, libseccomp and SquashFUSE. Host operators control kernel namespace limits, "
                "device access and system mount policy. A missing helper alone does not establish a host restriction."]
    summary += table(artifacts, "Executable identities",
                     ["Trial", "Runtime", "Version", "Embedded Go", "Crypto profile", "Overlay", "Package", "CLI SHA-256 prefix"])
    summary += ["", "The Go version on PATH affects compilation. Embedded Go identifies a binary's build. A profile describes "
                "build settings or a paired probe. An unknown profile can still have a measured launch result.",
                "", "## Findings by trial"] + findings
    summary += ["", "## Why the results can differ", "",
                "Linux user namespaces allow an ordinary account to create a private mount view. The shell checks that the "
                "host UID stays unchanged. Building the private executable requires a working toolchain and writable, executable "
                "storage. Direct SIF execution additionally needs usable namespaces and filesystem helpers.", "",
                "The [EPEL investigation](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c82) traced an Apptainer starter "
                "looking for a matching libcrypto inside a container. [Apptainer 1.5.2](https://github.com/apptainer/apptainer/pull/3579) "
                "improved the strict-mode error. A container could still lack the required library. "
                "[Red Hat Go 1.26 with the native selection](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/012-default-fips-snapshot.patch#L142-L186) "
                "and [the 1.27 native toolchain](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md#L15-L33) "
                "can remove that Go startup dependency. The table tests this behavior for specific packages and images.", "",
                "This baseline measures login launches. Python package installation, compute placement, MPI, LAMMPS, "
                "fabric performance and wider feature compatibility require their own workload results."]
    summary += table(identities, "Run and source identities", ["Trial", "UTC", "Method", "Kit revision at export", "Source SHA-256"])
    summary += table(rows, "Image identities", ["SIF SHA-256", "Trials"])
    return "\n".join(summary) + "\n"


def report(files):
    paths = files or sorted(OUT.glob("*.json"))
    require(paths, "No records. Use ./fleet run SITE or ./fleet collect SITE.")
    unique = {}
    for path in paths:
        data = load(Path(path))
        unique[digest(data)] = data
    records = list(unique.values())
    report_text = render(records)
    atomic(OUT / "REPORT.md", report_text)
    print("Report {}   ({} records)".format(OUT / "REPORT.md", len(records)))


def main(argv):
    os.umask(0o077)
    OUT.mkdir(mode=0o700, exist_ok=True)
    s = OUT.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid == os.getuid() and not s.st_mode & 0o077,
            "Use an owner-only fleet-results directory.")
    if argv and argv[0] == "report":
        report(argv[1:])
        return
    require(len(argv) == 4 and argv[0] == "save" and argv[3] in ("run", "collect"), "Invalid command")
    _, alias, folder, method = argv
    folder = Path(folder)
    record = fresh(folder) if method == "run" else json.loads(text(folder / "prior.json"))
    record.update(schema=SCHEMA, site=alias, method=method,
                  kit=field(r"^([0-9a-f]{40,64})$", text(folder / "revision")))
    validate(record)
    record["record_sha256"] = digest(record)
    filename = "{}-{}-{}.json".format(alias, record["utc"].replace(":", ""), record["record_sha256"][:12])
    path = OUT / filename
    atomic(path, json.dumps(record, indent=2, sort_keys=True) + "\n")
    print("Site record", path)
    print("SIF           System     RPM        Our build   RPM vs build")
    for img in record["images"]:
        print("{:13} {:10} {:10} {:11} {}".format(img["kind"], *(img[k]["result"] for k in ROLES), verdict(img, record)))
    report([])
    if method == "run" and any(img[k]["result"] != "PASS" for img in record["images"] for k in ROLES):
        sys.exit("Partial results saved. See the named private logs.")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, KeyError, TypeError, ValueError, AttributeError) as exc:
        sys.exit("Cannot produce fleet report. " + str(exc))
