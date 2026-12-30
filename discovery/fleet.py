"""Produce private summary and technical reports from login and application records."""
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import stat
import sys
import tempfile
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "fleet-results"
HASH = r"[0-9a-f]{64}"
SITE = r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,31}"
ROLES = ("system", "rpm", "build")
TITLES = {"system": "System", "rpm": "RPM", "build": "Our build", "original": "Original build"}
SCHEMA = "apptainer-login-v1"
APPLICATION = "apptainer-application-v1"
PROGRESS = "apptainer-progress-v1"
PHASES = ("login", "python", "one", "two")
PROGRESS_STATES = ("PASS", "REVIEW", "BLOCKED", "SUBMITTED", "RUNNING", "INTERRUPTED",
                   "NO RESULT", "SUBMISSION ERROR", "NOT REQUESTED", "NO SCHEDULER")
STAGES = ("python", "https", "one", "two")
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
    if (folder / "prereqs.log").is_file():
        prereqs = text(folder / "prereqs.log")
        gcc = field(r"^gcc_version=([0-9.]+) ", prereqs)
        selected = field(r"^selected_go=(system|staged)\b", prereqs)
        scheduler = text(folder / "scheduler").strip()
        package = text(folder / "package-source").strip()
        blocked = text(folder / "build-reason").strip()
        notes.append("Automatic selection. GCC {}, Go {}, RPM source {}, scheduler {}.".format(
            gcc, selected, package, scheduler))
        if blocked != "ok":
            notes.append("Private build prerequisite blocked. " + blocked)
        if "scratch_rejected=" in prereqs:
            notes.append("Rejected unusable compiler scratch and checked alternate storage.")
        if text(folder / "seccomp-choice").strip() == "private":
            notes.append("The host libseccomp compile, link or execution check failed. Selected private libseccomp.")
        if (folder / "helper").is_file():
            notes.append("SquashFUSE helper selection. " + text(folder / "helper").strip())
    if compiled == "PASS":
        require(archive and "APPTAINER_SUID_INSTALL=0" in build_log.splitlines(), "Missing non-setuid build evidence")
        notes.append("Private source build passed the non-setuid audit.")
        if "go_fips_enabled=true module=v1.0.0 sha256=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" in build_log:
            notes.append("The private Go control on the build host reported FIPS mode active with module v1.0.0 and the expected SHA-256.")
        elif "openssl_fips_enabled=true go_native_fips_enabled=false" in build_log:
            notes.append("The private control on the build host reported Red Hat OpenSSL FIPS mode active.")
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
    toolchain = json.loads(text(folder / "toolchain.json") or "{}")
    return dict(os=os_release, arch=arch, host_fips=mode, utc=utc, source_sha256=archive,
                images=[image], assessment=dict(checks=checks, actions=actions), notes=notes,
                settings=dict(rpm=rpm_source, overlay=overlay, target=target, cached_rpm=cached,
                              toolchain=toolchain,
                              path_go=field(r"^path_go=.* version=(go[0-9.]+)", survey),
                              compile=compiled))


def target_met(record):
    mode = record.get("mpi_target", "observe")
    if mode == "observe":
        return True
    ranks = record.get("rank_stack", [])
    if len(ranks) != 2 or [s[0] for s in ranks] != ["0", "1"]:
        return False
    if mode == "bundled":
        return all(s[1:3] == ["mpich", "bundled"] for s in ranks) and ranks[0][4] == ranks[1][4]
    return mode == "cray" and all(s[1:4] == ["cray-mpich", "host", "host"] for s in ranks) and (
        ranks[0][4:6] == ranks[1][4:6])


def validate_stack(record):
    require(re.fullmatch(r"unknown|custom|mpiexec|pbsdsh|slurm-[A-Za-z0-9_+-]{1,40}", record.get("launcher", UNKNOWN)),
            "Invalid launcher evidence")
    require(record.get("mpi_target", "observe") in ("observe", "bundled", "cray", "defer"), "Invalid MPI target")
    require(record.get("collective") in (None, "PASS"), "Invalid collective observation")
    if "rank_stack" in record:
        ranks = record["rank_stack"]
        require(isinstance(ranks, list) and len(ranks) == 2 and record["stage"] in ("one", "two"),
                "Missing MPI rank evidence")
        for index, s in enumerate(ranks):
            require(isinstance(s, list) and len(s) == 8 and s[0] == str(index) and
                    s[1] in ("cray-mpich", "mpich", "intel-mpi", "openmpi", UNKNOWN) and
                    s[6] in ("gnu", "cray", "intel", "aocc", "nvidia", "amd", "mixed", UNKNOWN) and
                    s[7] in ("regular", "abi", "mixed", UNKNOWN), "Invalid MPI rank observation")
            for origin, sha in zip(s[2:4], s[4:6]):
                require(origin in ("host", "bundled", "absent", "ambiguous", "maps-only", UNKNOWN)
                        and (re.fullmatch(HASH, sha) or (origin not in ("host", "bundled") and sha == UNKNOWN)),
                        "Invalid loaded library identity")
    if "go_probe_sha256" in record:
        require(re.fullmatch(HASH, record["go_probe_sha256"]), "Invalid control digest")
    for k in ("tls_fips", "hash_fips"):
        require(record.get(k, UNKNOWN) in ("0", "1", UNKNOWN, "mixed"), "Invalid Python FIPS state")
    for k in ("image_go", "sha256_test", "tls_context", "ca_load"):
        require(record.get(k, UNKNOWN) in ("PASS", "FAIL", "BLOCKED", "SKIP", "UNTESTED", UNKNOWN, "mixed"),
                "Invalid crypto observation")
    if "openssl" in record:
        require(re.fullmatch(r"[0-9.]{1,20}|unknown|mixed", record["openssl"]), "Invalid OpenSSL version")
    if record.get("scope") == "nonmpi":
        require(record["stage"] in ("one", "two") and record["mpi_target"] == "defer" and
                "collective" not in record and "rank_stack" not in record, "Invalid non-MPI task")
        if record["result"] == "PASS":
            require(re.fullmatch(HASH, record["ca_sha256"]), "Missing compute CA digest")
    elif record["stage"] in ("one", "two") and record["result"] == "PASS":
        require(target_met(record), "Requested MPI stack unconfirmed")


def validate(record):
    require(record["schema"] in (SCHEMA, APPLICATION, PROGRESS) and re.fullmatch(SITE, record["site"]), "Unknown schema or site alias")
    datetime.strptime(record["utc"], "%Y-%m-%dT%H:%M:%SZ")
    if record["schema"] == PROGRESS:
        require(re.fullmatch(HASH, record["parent_sha256"]) and
                record["scheduler"] in ("none", "ambiguous", "slurm", "pbs") and
                all(record[k] in PROGRESS_STATES for k in PHASES) and
                re.fullmatch("[0-9]{6}", record["fraction"]), "Invalid automatic run status")
        return record
    if record["schema"] == APPLICATION:
        scope = record.get("scope", "portable")
        require(scope in ("portable", "control", "smoke", "nonmpi"), "Invalid application scope")
        if scope in ("portable", "nonmpi"):
            validate_stack(record)
        if scope == "smoke":
            require(record["stage"] in ("one", "two"), "Invalid compute smoke test")
        if scope == "control" and record["stage"] in ("one", "two") and record["result"] == "PASS":
            require(re.fullmatch(HASH, record["mpi_probe_sha256"]), "Missing locally compiled MPI probe")
        require(record.get("wheel_source") in (None, "public", "site mirror"), "Invalid wheel source")
        require("ca_sha256" not in record or re.fullmatch(HASH, record["ca_sha256"]), "Invalid CA bundle hash")
        require(record["role"] in ROLES and record["stage"] in STAGES and
                record["result"] in ("PASS", "FAIL", "BLOCKED"), "Invalid application test")
        for k in ("parent_sha256", "cli_sha256", "sif_sha256", "test_sha256"):
            require(re.fullmatch(HASH, record[k]), "Invalid application identity")
        require(record["overlay"] in ("default", "driver") and record["host_fips"] in ("0", "1", UNKNOWN),
                "Invalid application settings")
        expected = (0, 0, 0)
        if record["result"] == "PASS":
            require(record["host_fips"] == "1", "Unconfirmed host FIPS flag")
            if record["stage"] in ("python", "https"):
                require(re.fullmatch(HASH, record["ca_sha256"]), "Missing CA bundle hash")
                expected = (1, 0, 0)
            else:
                nodes = 2 if record["stage"] == "two" else 1
                expected = (nodes, 0, 0) if scope in ("smoke", "nonmpi") else (nodes, 2, 3)
        require(tuple(record[k] for k in ("nodes", "ranks", "sum")) == expected, "Unexpected rank or placement evidence")
        return record
    require(record["method"] in ("collect", "run"), "Invalid trial origin")
    require(isinstance(record["os"], str) and isinstance(record["arch"], str), "Invalid OS or architecture")
    require(isinstance(record.get("settings", {}), dict) and isinstance(record.get("assessment", {}), dict)
            and all(isinstance(record.get("assessment", {}).get(k, {}), dict) for k in ("checks", "actions"))
            and isinstance(record.get("notes", []), list)
            and all(isinstance(n, str) for n in record.get("notes", [])), "Invalid inventory")
    measured = record.get("measured_utc", record["utc"])
    datetime.strptime(measured, "%Y-%m-%dT%H:%M:%SZ")
    require(measured >= record["utc"], "Invalid measurement order")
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
    return re.sub(r"[^a-zA-Z0-9 ._+():,~-]", " ", str(value if value is not None and value != "" else UNKNOWN))[:180]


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
        tc = cfg.get("toolchain")
        if isinstance(tc, dict) and tc:
            details.append("GCC selection {} with configured minimum {}. cc MPI link {}. MPI wrapper link {}.".format(
                tc.get("selection"), tc.get("minimum"), tc.get("cc_link"), tc.get("mpicc_link")))
            details.append("Loaded modules. gcc-native {}, gcc {}, Cray MPICH mode {}.".format(
                tc.get("gcc-native"), tc.get("gcc"), tc.get("module")))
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
                "The login baseline covers shell launches. The application section reports Python and MPI separately. "
                "LAMMPS, transport selection and performance require their own workloads."]
    summary += table(identities, "Run and source identities", ["Trial", "UTC", "Method", "Kit revision at export", "Source SHA-256"])
    summary += table(rows, "Image identities", ["SIF SHA-256", "Trials"])
    return "\n".join(summary) + "\n"


def latest(records):
    """Never prefer a pass over a newer failure. Decline distinct tied observations."""
    if not records:
        return None
    when = max(r.get("measured_utc", r["utc"]) for r in records)
    tied = [r for r in records if r.get("measured_utc", r["utc"]) == when]
    if len(tied) > 1 and all(r.get("method") == "collect" for r in tied):
        # Re-exporting the same saved trial after a kit update may add
        # previously absent starter or source hashes. Never resolve a conflict.
        def identity(r):
            clone = json.loads(json.dumps(r))
            clone.pop("kit", None)
            clone.pop("source_sha256", None)
            for image in clone["images"]:
                for lane in ROLES + ("original",):
                    image.get(lane, {}).pop("starter_sha256", None)
            return digest(clone)

        def extra(r):
            return {(i["kind"], k, i[k]["starter_sha256"]) for i in r["images"]
                    for k in ROLES + ("original",) if i.get(k, {}).get("starter_sha256")} | (
                    {("source", r["source_sha256"])} if r["source_sha256"] else set())

        if len({identity(r) for r in tied}) == 1:
            all_hashes = set().union(*(extra(r) for r in tied))
            tied = [r for r in tied if extra(r) == all_hashes]
            if tied:
                return max(tied, key=digest)
    return tied[0] if len(tied) == 1 else None


def gather_status():
    rows = {}
    for line in text(OUT / "gather-status.tsv").splitlines()[1:]:
        stamp, site, status, added, duplicate, rejected, last = line.split("\t")
        require(re.fullmatch(SITE, site) and status in ("OK", "PARTIAL", "ERROR", "TIMEOUT", "EMPTY", "STALE", "PENDING"),
                "Invalid collection status")
        rows[site] = [site, stamp, status, added, duplicate, rejected, last]
    return rows


def linked(app, parent):
    if not parent or parent["site"] != app["site"]:
        return False
    role = app["role"]
    if app.get("scope") in ("smoke", "control") and app["stage"] in ("one", "two"):
        if app["sif_sha256"] != parent["images"][0]["sha256"]:
            return False
    choices = {i[role].get("sha256") for i in parent["images"]}
    overlays = {i[role].get("overlay") for i in parent["images"]}
    return (choices == {app["cli_sha256"]} and overlays == {app["overlay"]}
            and app["utc"] >= parent.get("measured_utc", parent["utc"]))


def stack_label(ranks, index):
    if len(ranks) != 2:
        return UNKNOWN
    if ranks[0][index] != ranks[1][index]:
        return "mixed"
    if index in (2, 3) and ranks[0][index + 2] != ranks[1][index + 2]:
        return "mixed"
    return ranks[0][index]


def application_tables(apps, logins, current, polls, snapshot=None):
    """Compare by full immutable SIF, workload and runtime role within a baseline."""
    rounds, rows, environments, downloads, controls = {}, [], [], [], {}
    stacks, rank_files, checks, crypto, go_controls, independent = [], [], [], [], {}, {}
    for app in sorted(apps, key=lambda x: (x["site"], x["utc"], digest(x))):
        site, role = app["site"], app["role"]
        scope = app.get("scope", "portable")
        parent = logins.get(app["parent_sha256"])
        if not linked(app, parent):
            label = "Unlinked"
        elif parent is not current.get(site):
            label = "Older baseline"
        elif site in polls and polls[site][2] != "OK":
            label = "Historical only"
        else:
            label = "Linked"
            key = (app["sif_sha256"], app["test_sha256"], role, site)
            if scope == "portable":
                rounds.setdefault(key, {}).setdefault(app["stage"], []).append(app)
            elif scope == "nonmpi":
                independent.setdefault(key, {}).setdefault(app["stage"], []).append(app)
            else:
                controls.setdefault((site, role), {}).setdefault((scope, app["stage"]), []).append(app)
        trial = site + " A" + str(len(rows) + 1)
        if scope in ("portable", "nonmpi") and "mpi_target" in app:
            if "go_probe_sha256" in app:
                go_controls.setdefault(app["go_probe_sha256"], []).append(trial)
            checks.append([trial, role, app["stage"], app["host_fips"], app.get("image_go", "-"),
                           app.get("openssl", "-"), app.get("hash_fips", "-"), app.get("tls_fips", "-"),
                           app.get("sha256_test", "-"), app.get("tls_context", "-"), app.get("ca_load", "-")])
            for rank, family, mpi, fabric, msha, fsha, pe, module in app.get("rank_stack", []):
                rank_files.append([trial, rank, app.get("launcher", "-"), family, pe, module, mpi, fabric, msha, fsha])
        rows.append([trial, app["utc"], role, scope, app["stage"], app["result"], label,
                     app["sif_sha256"][:12], app["test_sha256"][:12], app["cli_sha256"][:12], app.get("reason", "-")])
        if app["stage"] in ("one", "two") and scope != "nonmpi":
            environments.append([trial, app.get("os"), app.get("compute_os", "-"), app.get("mpi4py", "-"),
                                 app.get("mpi_family", "-"), app.get("mpi_version", "-")] +
                                [str(app[k]) if app["result"] == "PASS" else "-" for k in ("nodes", "ranks", "sum")])
        else:
            downloads.append([trial, app.get("os"), app.get("wheel_source", "offline" if scope == "nonmpi" or app["stage"] == "python"
                                                                else UNKNOWN), app.get("ca_sha256", "-")])
    detail = ["", "## Application evidence", "",
              "Each result is linked by full baseline and executable digests. Only the latest unambiguous result per "
              "stage, role, image and test version on a current baseline counts. A failed collection leaves earlier results as history."]
    brief, coverage = [], {}
    for (sif, test, role, site), stages in sorted(rounds.items()):
        states = []
        for stage in STAGES:
            attempt = latest(stages.get(stage, []))
            states.append(attempt["result"] if attempt else ("TIE" if stage in stages else "UNTESTED"))
            if not attempt or "mpi_target" not in attempt:
                continue
            target = attempt["mpi_target"]
            if stage in ("one", "two"):
                ranks = attempt.get("rank_stack", [])
                stacks.append([site, role, sif[:12], stage, target, attempt.get("collective", "UNTESTED"),
                               stack_label(ranks, 1), stack_label(ranks, 2), stack_label(ranks, 3), attempt["result"]])
            if stage != "https":
                crypto.append([site, role, sif[:12], stage, attempt["host_fips"], attempt.get("image_go", "-"),
                               attempt.get("hash_fips", "-"), attempt.get("tls_fips", "-"),
                               attempt.get("sha256_test", "-"), attempt.get("tls_context", "-")])
        brief.append([site, role, sif[:12], test[:12]] + states)
        if all(states[i] == "PASS" for i in (0, 2, 3)):
            coverage.setdefault((sif, test, role), set()).add(site)
    independent_rows = []
    for (sif, test, role, site), phases in sorted(independent.items()):
        results = []
        for stage in ("one", "two"):
            app = latest(phases.get(stage, []))
            results.append(app["result"] if app else ("TIE" if stage in phases else "UNTESTED"))
            if app:
                crypto.append([site, role, sif[:12], stage, app["host_fips"], app.get("image_go", "-"),
                               app.get("hash_fips", "-"), app.get("tls_fips", "-"),
                               app.get("sha256_test", "-"), app.get("tls_context", "-")])
        independent_rows.append([site, role, sif[:12], test[:12]] + results)
    if rows:
        detail += table(rows, "Application attempts", ["Trial", "UTC", "Runtime", "Scope", "Stage", "Result", "Link",
                        "SIF", "Test", "CLI", "Reason"])
        if environments:
            detail += table(environments, "MPI environments and results", ["Trial", "Launch OS", "Compute OS",
                            "mpi4py", "MPI", "MPI version", "Nodes", "Ranks", "Sum"])
        if rank_files:
            detail += table(rank_files, "Runtime libraries by compute rank", ["Trial", "Rank", "Launcher", "Family", "PrgEnv",
                            "Cray module", "MPI", "libfabric", "MPI SHA-256", "libfabric SHA-256"])
        if checks:
            detail += table(checks, "Crypto observations by workload", ["Trial", "Runtime", "Stage", "Host flag",
                            "Go in SIF", "OpenSSL", "Hash FIPS", "TLS FIPS", "SHA-256", "TLS setup", "CA load"])
        if go_controls:
            detail += table([(sha, ", ".join(t)) for sha, t in sorted(go_controls.items())],
                            "Bound Go controls", ["Probe SHA-256", "Trials"])
        if downloads:
            detail += table(downloads, "Python package tests", ["Trial", "OS", "Wheel source", "CA bundle SHA-256"])
        hashes = sorted({(a["sif_sha256"], a["test_sha256"]) for a in apps})
        detail += table(hashes, "Application digests", ["Full SIF SHA-256", "Full test SHA-256"])
    else:
        detail += ["", "No application attempts supplied."]
    status = []
    if snapshot is not None:
        snapshot["reach"] = max((len(s) for s in coverage.values()), default=0)
        snapshot["stack_count"] = len(stacks)
        snapshot["host_cray"] = sum(s[5:9] == ["PASS", "cray-mpich", "host", "host"] for s in stacks)
        snapshot["crypto_count"] = len(crypto)
        snapshot["python_off"] = sum("0" in c[6:8] for c in crypto)
        snapshot["go_in_image"] = sum(c[5] == "PASS" for c in crypto)
        snapshot["python_on"] = sum(c[6:8] == ["1", "1"] for c in crypto)
    for (sif, test, role), sites in sorted(coverage.items()):
        if len(sites) >= 2:
            status.append("Image `{}` with the {} runtime passed offline Python installation and both MPI placements "
                          "on {} of {} listed sites ({}).".format(sif[:12], TITLES[role], len(sites), len(current),
                                                                ", ".join(sorted(sites))))
    if not status:
        status.append("Cross-site portability remains unproven. It requires one unchanged SIF and the same test version "
                      "and runtime role passing Python installation and both MPI placements on at least two sites.")
    if independent_rows:
        status += table(independent_rows, "Compute Python without MPI", ["Site", "Runtime", "SIF", "Test",
                        "1 node", "2 nodes"])
        status += ["", "Two independent tasks installed and imported the offline wheel on each passing placement. "
                   "MPI remains deferred. These results do not count towards MPI portability."]
    if brief:
        status += table(brief, "Latest application tests", ["Site", "Runtime", "SIF", "Test", "Python", "HTTPS", "MPI 1 node", "MPI 2 nodes"])
    if stacks:
        status += table(stacks, "Which MPI actually ran", ["Site", "Runtime", "SIF", "Stage", "Target", "Sum 3",
                        "MPI family", "MPI source", "libfabric mapped", "Result"])
        status += ["", "Host means both ranks matched their own node's reference file by device, inode and SHA-256. "
                   "Bundled means the image path and pinned MPICH wheel bytes matched. Mixed means the ranks disagreed. "
                   "Unknown or maps-only cannot confirm the requested library. The MPI source follows a resolved MPI symbol. "
                   "A mapped libfabric does not establish active CXI traffic."]
    if crypto:
        status += table(crypto, "FIPS evidence inside the application image", ["Site", "Runtime", "SIF", "Stage",
                        "Host flag", "Go in SIF", "Hash FIPS", "TLS FIPS", "SHA-256", "TLS setup"])
        status += ["", "1 means enabled and 0 means disabled. Unknown means the runtime did not expose a reliable reading. "
                   "Go in SIF runs a separate program from the private build through each runtime. Hash FIPS and TLS FIPS "
                   "measure Python's OpenSSL defaults. SHA-256 checks a known digest. TLS setup creates a verified client context. "
                   "A successful workload alone cannot establish FIPS mode for these components."]
    if controls:
        stages = [("smoke", "one"), ("smoke", "two")] + [("control", stage) for stage in STAGES]
        local = []
        for (site, role), attempts in sorted(controls.items()):
            values = []
            for key in stages:
                attempt = latest(attempts.get(key, []))
                values.append(attempt["result"] if attempt else ("TIE" if key in attempts else "UNTESTED"))
            local.append([site, role] + values)
        status += table(local, "Local controls", ["Site", "Runtime", "Shell 1 node", "Shell 2 nodes",
                        "Local Python", "Local HTTPS", "Host MPI 1 node", "Host MPI 2 nodes"])
        status += ["", "Shell controls check identity, namespaces, writable binds and placement. "
                   "Locally assembled Python images and site-compiled MPI probes are excluded from cross-site image coverage. "
                   "A submitted job with no result remains untested."]
    status += ["", "The MPI test requires two communicating ranks and a sum of 3 on the requested number of hosts. "
               "It does not measure network speed or identify the active fabric. HTTPS verifies a download with the selected "
               "CA bundle. An endpoint with a known DoD trust chain is needed to establish DoD-specific trust."]
    return status, detail


def compiler_tables(current, polls):
    rows, cray = [], []
    for site, record in sorted(current.items()):
        if not record or site in polls and polls[site][2] != "OK":
            continue
        profile = record.get("settings", {}).get("toolchain")
        if not isinstance(profile, dict) or not profile:
            continue
        visible = profile.get("visible", {})
        if not isinstance(visible, dict):
            continue
        if (any(profile.get(k, UNKNOWN) != UNKNOWN for k in ("suite", "craype", "cpe", "cray-mpich"))
                or any(visible.get(k) for k in ("cpe", "craype", "cray-mpich", "cray-mpich-abi"))):
            cray.append((site, visible))
        rows.append([site] + [profile.get(k, UNKNOWN) for k in
                             ("cpe", "craype", "suite", "cray-mpich", "base", "path", "selected", "cc", "mpicc")])
    if not rows:
        return []
    out = table(rows, "Compiler and programming environment", ["Site", "CPE", "craype", "PrgEnv", "Cray MPICH",
                "Base GCC", "PATH gcc", "Build GCC", "cc backend", "MPI wrapper"])
    out += ["", "These login observations precede any temporary compiler aliases. CPE is the selected release. "
            "The craype driver and the Cray MPI library each have their own versions."]
    if len(cray) >= 2:
        common = []
        for key in ("cpe", "craype", "cray-mpich", "cray-mpich-abi", "gcc-native", "gcc"):
            sets = []
            for site, visible in cray:
                values = visible.get(key)
                versions = {v for v in values if isinstance(v, str) and re.fullmatch(
                    r"[0-9]{1,4}(?:\.[0-9]{1,4}){0,3}", v)} if isinstance(values, list) else set()
                sets.append(versions)
            shared = set.intersection(*sets)
            newest = max(shared, key=lambda v: (tuple(map(int, v.split("."))), v)) if shared else "none"
            common.append([key, newest if all(sets) else "incomplete", ", ".join(
                s for (s, _), versions in zip(cray, sets) if not versions) or "-"])
        out += table(common, "Newest exact module versions in common", ["Module", "Newest visible", "Missing inventory"])
        out += ["", "Current Cray inventories include " + ", ".join(s for s, _ in cray) +
                ". Each row is an independent intersection. Visibility alone establishes neither a supported compiler "
                "minimum nor a working combination. Hidden modules or an incomplete set of sites can change the result."]
    return out


def summarize(records, apps, progress=(), snapshot=None):
    polls = gather_status()
    sites = sorted(set(polls) | {r["site"] for r in records + apps})
    current, rows, findings = {}, [], []
    for site in sites:
        history = [r for r in records if r["site"] == site]
        r = current[site] = latest(history)
        contact = polls[site][2] if site in polls else "Local file"
        if not r:
            rows.append([site, contact, "-", "-", "-", "-", "-", "UTC tie" if history else "No baseline"])
            continue
        images = r["images"]
        def result(role):
            counts = [i[role]["result"] for i in images]
            outcome = counts[0] if len(set(counts)) == 1 else "{} of {} pass".format(counts.count("PASS"), len(images))
            version = images[0][role]["version"]
            return outcome if version in ("", UNKNOWN) else version + " " + outcome
        verdicts = {verdict(img, r) for img in images}
        summary = ", ".join(sorted(verdicts))
        if site in polls and contact != "OK":
            summary = "Historical only"
        rows.append([site, contact, r.get("measured_utc", r["utc"])[:10], r["os"],
                     result("system"), result("rpm"), result("build"), summary])
        if summary == "Historical only":
            continue
        if any(i.get("original", {}).get("result") == "FAIL" and i["build"]["result"] == "PASS" for i in images):
            findings.append("**{}** — The rebuilt runtime ran an image that failed with the earlier private build.".format(site))
        if all(i["rpm"]["result"] == "PASS" for i in images):
            findings.append("**{}** — The tested package ran all {} login image checks without recompiling Apptainer.".format(
                site, len(images)))
            rpm = images[0]["rpm"]
            if rpm["provider"] in ("redhat-native-auto", "go-native") and any(i["kind"] == "plain" for i in images):
                findings.append("**{}** — Package metadata indicates native Go cryptography. The plain control ran "
                                "without adding OpenSSL to the image.".format(site))
        if any(i["rpm"]["result"] == "PASS" and i["build"]["result"] == "FAIL" for i in images):
            findings.append("**{}** — A packaged binary ran an image where our build failed. Compare the embedded Go and crypto profiles.".format(site))
        if any(i["rpm"]["result"] == "FAIL" and i["build"]["result"] == "PASS" for i in images):
            findings.append("**{}** — Our build ran an image where the tested package failed.".format(site))
    high = ["# Can one Apptainer workflow serve the fleet?", "",
            "We compare the installed software, a signed distribution package and a private build on identical images at each site. "
            "Login results cover the user ID, namespaces and a writable bind. A site can pass those checks before any MPI job runs.",
            "", "Earlier FIPS failures occurred when a runtime needed an OpenSSL library missing from the container. "
            "Some newer packages use native Go cryptography and can avoid that startup dependency. "
            "The package, toolchain and image together determine which results carry over."]
    high += table(rows, "Latest login evidence per site", ["Site", "Collection", "Test date UTC", "OS",
                            "System", "RPM", "Our build", "RPM vs build"])
    high += ["", "MATCH means both candidates passed the corresponding image under comparable conditions. "
             "DIFFER means just one passed. BOTH FAIL means neither passed. OPEN means incomplete. "
             "MIXED flags different hosts or overlay choices. Historical rows reflect a previous file after an incomplete pull. "
             "Collection dates describe file retrieval, not a fresh test run."]
    if findings:
        high += [""] + ["- " + x for x in findings]
    if snapshot is not None:
        snapshot["sites"] = len(sites)
        snapshot["current"] = [r for s, r in current.items() if r and (s not in polls or polls[s][2] == "OK")]
    status, detail = application_tables(apps, {digest(r): r for r in records}, current, polls, snapshot)
    if progress:
        stages, history = {}, []
        for event in sorted(progress, key=lambda t: (t["utc"], t["fraction"])):
            site = event["site"]
            values = [site, event["utc"], event["scheduler"]] + [event[k] for k in PHASES]
            history.append(values + [event["parent_sha256"][:12]])
            if (current.get(site) and digest(current[site]) == event["parent_sha256"] and
                    (site not in polls or polls[site][2] == "OK")):
                stages[site] = values
        headers = ["Site", "Snapshot UTC", "Scheduler", "Login", "Python", "1 node", "2 nodes"]
        if stages:
            high += table([stages[k] for k in sorted(stages)], "Automatic run progress", headers)
            high += ["", "These are saved observations. SUBMITTED and RUNNING do not confirm completion. "
                     "Compute outcomes cover eligible runtimes only. Check the individual workload rows below."]
        detail += table(history, "Automatic run history", headers + ["Baseline"])
    high += ["", "## One image across sites", ""] + status
    high += compiler_tables(current, polls)
    high += ["", "[Technical evidence and historical results](REPORT.md)"]
    if polls:
        detail += table([polls[s] for s in sorted(polls)], "Latest SSH collection",
                        ["Site", "Attempt UTC", "Status", "New", "Duplicate", "Rejected", "Latest file UTC"])
    return "\n".join(high) + "\n", "\n".join(detail) + "\n"


def report(files):
    paths = files or sorted(OUT.glob("*.json"))
    require(paths, "No records. Use ./fleet run SITE or ./fleet collect SITE.")
    unique = {}
    for path in paths:
        data = load(Path(path))
        unique[digest(data)] = data
    reports(list(unique.values()))


def reports(unique):
    records = [r for r in unique if r["schema"] == SCHEMA]
    apps = [r for r in unique if r["schema"] == APPLICATION]
    snapshot = {}
    high, detail = summarize(records, apps, [r for r in unique if r["schema"] == PROGRESS], snapshot)
    report_text = render(records) + detail
    # A standalone copy of this script can still produce both Markdown files.
    brief = Path(__file__).resolve().with_name("brief.py")
    if brief.is_file():
        page = runpy.run_path(str(brief))["document"](snapshot, high, report_text)
        atomic(OUT / "REPORT.html", page)
        print("Printable report", OUT / "REPORT.html")
    atomic(OUT / "REPORT.md", report_text)
    atomic(OUT / "SUMMARY.md", high)
    print("Summary", OUT / "SUMMARY.md")
    print("Report {}   ({} records)".format(OUT / "REPORT.md", len(unique)))


def progress_snapshot(alias, folder):
    now = datetime.now(timezone.utc)
    data = dict(schema=PROGRESS, site=alias, utc=now.strftime("%Y-%m-%dT%H:%M:%SZ"),
                fraction=now.strftime("%f"), parent_sha256=text(folder / "baseline.sha256").strip(),
                scheduler=text(folder / "queued-with").strip() or text(folder / "scheduler").strip())
    for key in PHASES:
        state = text(folder / (key + ".state")).strip()
        submitted = (folder / (key + ".id")).is_file()
        data[key] = state or ("SUBMITTED" if submitted else "NO RESULT")
    validate(data)
    value = data["record_sha256"] = digest(data)
    name = "{}-{}-{}.json".format(alias, data["utc"].replace(":", ""), value[:12])
    atomic(OUT / name, json.dumps(data, sort_keys=True, indent=2) + "\n")
    report([])


def main(argv):
    os.umask(0o077)
    OUT.mkdir(mode=0o700, exist_ok=True)
    s = OUT.lstat()
    require(stat.S_ISDIR(s.st_mode) and s.st_uid == os.getuid() and not s.st_mode & 0o077,
            "Use an owner-only fleet-results directory.")
    if argv and argv[0] == "report":
        report(argv[1:])
        return
    if len(argv) == 3 and argv[0] == "progress":
        progress_snapshot(argv[1], Path(argv[2]))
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
    atomic(folder / "baseline.sha256", record["record_sha256"] + "\n")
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
