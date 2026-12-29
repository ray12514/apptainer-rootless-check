"""Read a paired trial without executing its programs or sourcing its configuration."""
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import sys
from datetime import datetime

SHA = r"[a-f0-9]{64}"
SUFFIX = r"\.[A-Za-z0-9]{8}"
SOURCE = "93f6ac63d59ab68ec618b857c38be8faf7e12d857c1129c40e01661fa39ba8b9"
EPEL = "12c3dced22270b2af8a1169cec939e754c9d9946f52ae8d19efda07a19ae6bcf"
PROBE = "go_fips_enabled=true module=v1.0.0 sha256=" + hashlib.sha256(b"abc").hexdigest()


def require(condition, message="Inconsistent prior evidence"):
    if not condition:
        raise ValueError(message)


def private(folder):
    s = folder.lstat()
    require(folder.resolve() == folder and s.st_uid == os.getuid() and stat.S_ISDIR(s.st_mode)
            and not s.st_mode & 0o077, "Expected private owner-only evidence directories")
    return folder


def content(path, binary=False):
    require(path.resolve() == path, "Unexpected evidence link")
    with os.fdopen(os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        s = os.fstat(f.fileno())
        require(stat.S_ISREG(s.st_mode))
        if not binary:
            require(s.st_uid == os.getuid() and s.st_nlink == 1 and s.st_size <= 128 * 1024 * 1024)
            return f.read().decode("utf-8", errors="replace")
        h = hashlib.sha256()
        for part in iter(lambda: f.read(1024 * 1024), b""):
            h.update(part)
        return h.hexdigest()


def fields(path, sep="\t", native=False):
    rows = {}
    for line in content(path).splitlines():
        k, v = line.split(sep, 1)
        # rebuild-native records uname followed by the host_policy probe.
        if native and k == "host" and k in rows and v == "PASS":
            k = "policy"
        require(k not in rows)
        rows[k] = v
    return rows


def manifest(path):
    rows = {}
    for line in content(path).splitlines():
        sha, name = line.split("  ", 1)
        if name.startswith("./"):
            name = name[2:]
        require(re.fullmatch(SHA, sha) and name not in rows)
        rows[name] = sha
    return rows


def pin(rows, path):
    require(rows.get(str(path)) == content(path, True), "Saved digest mismatch")


def evidence(folder):
    # Only basename entries from this run. Never follow a checksum command.
    rows = manifest(folder / "evidence.sha256")
    for name, sha in rows.items():
        require(re.fullmatch(r"[\w-]+\.(?:txt|tsv|sha256|log)", name))
        require(content(folder / name, True) == sha, "Attempt evidence changed")
    require("findings.tsv" in rows)
    return rows


def stamp(value):
    return datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ").strftime("%Y-%m-%dT%H:%M:%SZ")


def version(value, prefix=""):
    m = re.match("(" + prefix + r"\d{1,3}\.\d{1,3}\.\d{1,3})(?:\D|$)", value)
    return m[1] if m else "unknown"


def install(folder):
    rows = manifest(folder / "installation.sha256")
    cli = folder / "install/bin/apptainer"
    for file in (cli, folder / "install/libexec/apptainer/bin/starter", folder / "fips-check"):
        pin(rows, file)
    require(len(rows) == 3)
    return rows[str(cli)]


def lane(result, log, sha, uid, kind, app, cli, go, provider="unknown"):
    chosen = re.findall("^selected_sif_sha256=(.*)$", log, re.M)
    require(not chosen or chosen == [sha])
    reason = "No launch record"
    if result == "PASS":
        ids = re.search(r"^inside_uid=(\d+) host_userns=(\S+) inside_userns=(\S+) "
                        r"host_mntns=(\S+) inside_mntns=(\S+)$", log, re.M)
        require(chosen and ids and ids[1] == uid and ids[2] != ids[3] and ids[4] != ids[5]
                and "Writable bind round trip passed on " in log
                and (kind != "openssl" or "inside_image_fips_probe=passed" in log.splitlines()),
                "Missing launch proof")
        reason = "UID, namespaces and writable bind verified"
    elif result == "FAIL":
        reason = "Launch check failed"
        if chosen and "required openssl backend is unavailable" in log.lower():
            reason = "Required OpenSSL backend unavailable"
    else:
        require(result in ("BLOCKED", "UNTESTED"))
    overlay = re.search(r"^overlay_mode=(auto|site|driver)$", log, re.M)
    return dict(version=version(app), sha256=cli, go=version(go, "go"), provider=provider,
                overlay=("driver" if overlay[1] == "driver" else "default") if overlay else "unknown",
                result=result, reason=reason)


def assessment(trial, uid, host, work):
    path = trial / "login/assess-login.log"
    if not path.is_file():
        return None
    log = content(path)
    header = "stage=assess-login host={} uid={} utc=".format(host, uid)
    pins = "evidence_v=1 compare_system=1 installation_sha256={} reference_sha256={} ".format(
        content(work / "installation.sha256", True), content(work / "system.sha256", True))
    if not (header in log and pins in log and log.rstrip().endswith("\nPASS assess-login")):
        return None
    keys = set(("direct-runtime fuse-device go-compiler go-environment host-fips host-policy libfabric "
                "libseccomp mount-helpers mpi-compile mpi-launch multi-id namespaces offline-wheels "
                "private-work python-ca rpm-build scratch sif-assembly sif-tools source-build "
                "source-inputs source-provider").split())
    return {
        "actions": {k: v for k, v in re.findall(
            r"^action=(\S+) owner=(HOST_ADMIN|USER_SPACE|SITE_REVIEW|SECURITY_REVIEW) ", log, re.M) if k in keys},
        "checks": {k: v for k, v in re.findall(
            r"^assessment=(\S+) result=(CANDIDATE|OBSERVED|REVIEW|BLOCKED|LAB_ONLY) ", log, re.M) if k in keys}
    }


def archive(log):
    return re.search("^Verified " + SOURCE + r"  /.+/apptainer-1\.6\.1\.tar\.gz$", log, re.M)


def source_history(work, uid, date):
    if not (work / "logs").is_dir():
        return None
    rows = set(content(work / "installation.sha256").splitlines())
    for path in sorted((work / "logs").glob("*-build-*"), reverse=True):
        if not re.fullmatch(r"\d{8}T\d{6}Z-build-[A-Za-z0-9]{8}", path.name):
            continue
        log = content(path)
        start = re.match(r"stage=build host=\S+ uid=(\d+) utc=(\S+)\n", log)
        if (start and start[1] == uid and start[2] <= date and log.rstrip().endswith("\nPASS build")
                and rows <= set(log.splitlines()) and archive(log) and "host_fips=1 require_host_fips=1" in log):
            return SOURCE
    return None


def native(work, trial, prior, f, result):
    # The newest compiled build can have failed launches. Only a successful
    # three-check run advances native.current. Never rescue new failures by
    # silently substituting the older successful build.
    choices = []
    for key in ("native.built", "native.current"):
        pointer = work / key
        if not pointer.exists():
            continue
        name = content(pointer).strip()
        require(re.fullmatch("native" + SUFFIX, name))
        choices.append(private(work / name))
    if not choices:
        return
    for image in result["images"]:
        image["original"] = image["build"]
        image["build"] = dict(version="unknown", sha256=None, go="unknown", provider="unknown",
                              result="UNTESTED", reason="No matching completed native run")
    expected = str(trial) + " " + prior.name
    base = next((folder for folder in choices if content(folder / "origin").strip() == expected), None)
    if not base:
        result["notes"].append("Native selection belongs to another attempt.")
        return
    origin = manifest(base / "origin.sha256")
    for file in (base / "origin", base / "installation.sha256", prior / "findings.tsv",
                 trial / "profile.txt", trial / "setup.sha256", trial / "checksums.sha256"):
        pin(origin, file)
    cli = install(base)
    require(cli != f["private_sha256"] and len(result["images"]) == 2)
    built, runs = [], []
    for folder in base.glob("run.*"):
        if not re.fullmatch("run" + SUFFIX, folder.name) or not (folder / "evidence.sha256").is_file():
            continue
        files = evidence(private(folder))
        require({"inputs.sha256", "host.log", "result.txt", "plain.log", "openssl.log",
                 "native_in_plain.log"} <= files.keys())
        inputs = manifest(folder / "inputs.sha256")
        for file in (prior / "findings.tsv", trial / "setup.sha256", trial / "checksums.sha256",
                     base / "installation.sha256"):
            pin(inputs, file)
        n = fields(folder / "findings.tsv", native=True)
        require(n["prior"] == str(prior) and n["policy"] == "PASS" and
                all(n[k] == f[k] for k in ("uid", "plain_sha256", "sif_sha256")))
        require("host_fips=1 require_host_fips=1" in content(folder / "host.log").splitlines())
        if n.get("build") == "PASS":
            require("build.log" in files)
            log = content(folder / "build.log")
            require(archive(log) and "rebuild_fips_backend=redhat-native-auto tag=no_openssl" in log
                    and set(content(base / "installation.sha256").splitlines()) <= set(log.splitlines())
                    and "APPTAINER_SUID_INSTALL=0" in log.splitlines())
            go = re.search(r"^go version (go1\.26\.\d+) \(Red Hat ", log, re.M)
            require(go and go[1] == version(f["private_go"], "go"))
            built.append(go[1])
        runs.append((stamp(n["utc"]), folder, n))
    if not runs:
        result["notes"].append("Native build has no complete comparison receipt.")
        return
    require(len(built) == 1)
    date, folder, n = max(runs, key=lambda run: run[0])
    result["measured_utc"] = date
    require(sum(run[0] == date for run in runs) == 1 and date >= f["start_utc"], "Ambiguous native run")
    if n["host"] != f["host"]:
        result["notes"].append("The native rerun used a different host with the same pinned images.")
        result["different_host"] = True
    for image in result["images"]:
        kind = image["kind"]
        log = content(folder / (kind + ".log"))
        if n[kind] == "PASS":
            require("runtime=user executable=" + str(base / "install/bin/apptainer") in log.splitlines())
        image["build"] = lane(n[kind], log, image["sha256"], f["uid"], kind,
                              "1.6.1", cli, built[0], "redhat-native-auto")
        image["build"]["starter_sha256"] = content(base / "install/libexec/apptainer/bin/starter", True)
    require(n["native_in_plain"] in ("PASS", "FAIL"))
    if n["native_in_plain"] == "PASS":
        inside = content(folder / "native_in_plain.log").splitlines()
        require("selected_sif_sha256=" + f["plain_sha256"] in inside and PROBE in inside[inside.index(
            "selected_sif_sha256=" + f["plain_sha256"]) + 1:])
        result["notes"].append("Separate native Go FIPS probe passed inside the plain image.")
    else:
        result["notes"].append("Separate native Go FIPS probe did not pass inside the plain image.")
    result["source_sha256"] = SOURCE
    result["notes"].append("Native comparison recorded " + date + ". Original launches retained.")


def load(work):
    private(work)
    uid = str(os.getuid())
    require(uid != "0", "Use the original non-root account")
    trial = Path(content(work / "finish.current").strip())
    require(trial.parent == work and re.fullmatch("finish" + SUFFIX, trial.name))
    private(trial)
    name = content(trial / "rpm-discovery.current").strip()
    require(re.fullmatch("rpm-discovery" + SUFFIX, name))
    prior = private(trial / name)
    files = evidence(prior)
    require({"inputs.txt", "payload.sha256", "metadata.log", "policy.log"} <= files.keys())
    inputs = manifest(prior / "inputs.txt")
    for file in (trial / "profile.txt", trial / "checksums.sha256", trial / "setup.sha256"):
        pin(inputs, file)
    setup = manifest(trial / "setup.sha256")
    # Compare archived receipts with one another. The live checkout may have moved on.
    for script in ("build", "release", "runtime", "compare", "rpm"):
        key = "scripts/" + script + ".sh"
        require(inputs[key] == setup[key])
    profile = fields(trial / "profile.txt", "=")
    require(profile["WORK"] == str(work) and profile["COMPARE_SYSTEM"] == profile["REQUIRE_HOST_FIPS"] == "1")
    f = fields(prior / "findings.tsv")
    require(f["standalone"] == "0" and f["uid"] == uid and f["host_fips"] == "1" and
            f["outcome"] in ("PASS", "REVIEW") and all(f[k] == "PASS" for k in
            ("policy", "pins", "acquire", "signature", "inspect", "extracted", "placement", "unchanged")),
            "Need a completed paired RPM trial with unchanged inputs")
    require("host_fips=1 require_host_fips=1" in content(prior / "policy.log").splitlines())
    require(re.fullmatch(r"(rhel|rocky|almalinux|ol|sles|sles_sap|opensuse-leap|centos) \d{1,2}(\.\d{1,2})?", f["os"])
            and f["arch"] in ("x86_64", "aarch64", "ppc64le", "s390x"))
    login = content(trial / "login/host.txt")
    login_host = re.match(r"phase=login host=(\S+) uid=(\d+) utc=(\S+)\n", login)
    require((trial / "ready").is_file() and login_host and login_host[2] == uid and
            stamp(login_host[3]) <= stamp(f["start_utc"]))
    checks = manifest(trial / "checksums.sha256")
    for file in (work / "installation.sha256", work / "system.sha256"):
        pin(checks, file)
        require(manifest(file).items() <= checks.items())
    system = manifest(work / "system.sha256")
    require(len(system) == 1 and list(system.values()) == [f["system_sha256"]])
    system_path = Path(next(iter(system)))
    require(system_path.is_absolute() and system_path.name == "apptainer")
    pin(system, system_path)
    require(install(work) == f["private_sha256"])
    require(content(prior / "input.rpm", True) == f["candidate_sha256"])
    payload = manifest(prior / "payload.sha256")
    starters = [p for p in payload if re.fullmatch(r"lib(exec|64)?/apptainer/bin/starter", p)]
    require(len(starters) == 1)
    for file, key in (("bin/apptainer", "cli"), (starters[0], "starter")):
        require(payload[file] == f["candidate_" + key + "_sha256"] == content(prior / "prefix" / file, True))

    result = dict(os=f["os"], arch=f["arch"], host_fips="1", utc=stamp(f["start_utc"]),
                  source_sha256=source_history(work, uid, f["start_utc"]), images=[], notes=[])
    survey = None
    if login_host[1] == f["host"]:
        survey = assessment(trial, uid, f["host"], work)
    else:
        result["notes"].append("Login inventory omitted because the RPM comparison ran on a different host.")
    if survey:
        result["assessment"] = survey
    metadata = content(prior / "metadata.log")
    rpm_provider = "unknown"
    if f["metadata"] == "PASS":
        for provider in ("redhat-native-auto", "redhat-openssl", "go-native"):
            if all("rpm_profile={} component={}".format(provider, role) in metadata.splitlines()
                   for role in ("cli", "starter")):
                rpm_provider = provider
    kind = "external" if profile["SIF"] else ("openssl" if profile["PROOF_OPENSSL"] == "1" else "plain")
    selected = "proof-openssl" + ("-gcc" if profile["PROOF_GCC"] == "1" else "") if kind == "openssl" else "proof"
    images = [(kind, selected, "launch", f["sif_sha256"])]
    if f.get("plain_sha256"):
        require(kind != "plain" and f["plain_sha256"] != f["sif_sha256"])
        images.append(("plain", "proof", "plain", f["plain_sha256"]))
    for kind, selected, key, sha in images:
        path = Path(profile["SIF"]) if kind == "external" else work / (selected + ".sif")
        if kind == "external":
            require(profile["SIF_SHA256"] == sha)
        else:
            receipt = work / (selected + ".sha256")
            require(manifest(receipt) == {str(path): sha})
            if key == "launch":
                pin(checks, receipt)
        require(path.is_absolute() and path.suffix == ".sif" and content(path, True) == sha)
        if key == "launch":
            require(next(iter(checks.items())) == (str(path), sha))
        image = dict(kind=kind, sha256=sha)
        roles = (("system", "system", system_path, "system_sha256", "system"),
                 ("private", "build", work / "install/bin/apptainer", "private_sha256", "private"),
                 ("candidate", "rpm", prior / "prefix/bin/apptainer", "candidate_cli_sha256", "cli"))
        for role, label, binary, digest, field in roles:
            tag = role + "_" + key
            require(tag + ".log" in files)
            log = content(prior / (tag + ".log"))
            require("comparison_role={} executable={}".format(role, binary) in log.splitlines())
            provider = "unknown"
            if role == "candidate":
                provider = rpm_provider
            elif role == "private":
                if "fips_backend=redhat-openssl openssl_fips_enabled=true" in log.partition("selected_sif_sha256=")[0]:
                    provider = "redhat-openssl"
            image[label] = lane(f[tag], log, sha, uid, kind, f[field + "_version"], f[digest],
                                f.get(field + "_go", ""), provider)
        image["rpm"].update(rpm_source="EPEL 9" if f["candidate_sha256"] == EPEL else "local",
                            rpm_sha256=f["candidate_sha256"], starter_sha256=f["candidate_starter_sha256"])
        image["build"]["starter_sha256"] = content(work / "install/libexec/apptainer/bin/starter", True)
        nevra = f.get("candidate_nevra", "")
        if re.fullmatch(r"apptainer-\d{1,3}:\d+\.\d+\.\d+-[0-9.]+(?:el[0-9_]+\.)?" +
                        re.escape(f["arch"]), nevra):
            image["rpm"]["rpm_nevra"] = nevra
        result["images"].append(image)
    native(work, trial, prior, f, result)
    return result


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 3:
        sys.exit("Usage: prior.py ABS_WORK output.json")
    try:
        base = Path(sys.argv[1])
        dest = Path(sys.argv[2])
        require(base.is_absolute())
        if base in dest.resolve().parents:
            require(dest.parent.parent == base and re.fullmatch("fleet" + SUFFIX, dest.parent.name)
                    and dest.suffix == ".json", "Choose a new fleet directory for the output")
            private(dest.parent)
        data = load(base)
        with dest.open("x", encoding="utf-8") as stream:
            json.dump(data, stream, indent=2, sort_keys=True)
            stream.write("\n")
    except ValueError as exc:
        sys.exit(str(exc) if type(exc) is ValueError and str(exc).startswith(
            ("Expected ", "Saved ", "Missing ", "Attempt ", "Need ", "Use ", "Choose ")) else "Invalid prior evidence")
    except (OSError, KeyError, IndexError, RuntimeError):
        sys.exit("Missing or unsupported prior evidence. Check the original trial and output location.")
