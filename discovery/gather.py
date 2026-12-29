"""Preview or retrieve previously exported receipts. No remote kit is executed."""
import argparse
import base64
from datetime import datetime, timezone
import hashlib
import inspect
import json
import os
from pathlib import Path
import re
import runpy
import select
import stat
import subprocess
import sys
import tempfile
import time

FLEET = runpy.run_path(str(Path(__file__).with_name("fleet.py").resolve()))
OUT = FLEET["OUT"]
CONFIG = FLEET["ROOT"] / "fleet.local.json"
HEADER = "utc\tsite\tstatus\tnew\tduplicate\trejected\tlatest_utc"
LIMIT = 4 * 1024 * 1024
TIMEOUT = 120


def unique(items):
    result = dict(items)
    if len(items) != len(result):
        raise ValueError("Duplicate JSON key")
    return result


def receipt(site, name, data):
    # Filter on the source host too. Do not transfer arbitrary JSON, private
    # site mappings, raw logs, or files from another alias in a shared kit.
    record = data.copy()
    checksum = record.pop("record_sha256")
    encoded = json.dumps(record, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    if (record["site"] != site or not record["schema"].startswith("apptainer-")
            or not re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", record["utc"])
            or checksum != hashlib.sha256(encoded.encode("ascii")).hexdigest()
            or name != site + "-" + record["utc"].replace(":", "") + "-" + checksum[:12] + ".json"
            or len(encoded) > 262144 or re.search(r"[/@\\<>]", encoded)
            or re.search(r'"(password|secret|token|username|user|uid|host|hostname|ssh|path|directory)":', encoded, re.I)):
        raise ValueError("Not a matching portable receipt")
    return record


def reader():
    site, kit = sys.argv[1:]
    folder = os.path.join(os.path.expanduser("~"), kit, "fleet-results")
    info = os.lstat(folder)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        sys.exit(2)
    pattern = re.escape(site) + r"-\d{4}-\d{2}-\d{2}T\d{6}Z-[a-f0-9]{12}\.json"
    batch, rejected, total = [], 0, 0
    with os.scandir(folder) as entries:
        for entry in entries:
            if not re.fullmatch(pattern, entry.name):
                continue
            if len(batch) + rejected >= 64:
                sys.exit(3)
            try:
                fd = os.open(entry.path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                with os.fdopen(fd, "rb") as stream:
                    s = os.fstat(fd)
                    if (not stat.S_ISREG(s.st_mode) or s.st_uid != os.getuid() or s.st_nlink != 1
                            or s.st_size > 262144 or s.st_mode & 0o077):
                        raise ValueError()
                    blob = stream.read(262145)
                    if len(blob) > 262144:
                        raise ValueError()
                total += len(blob)
                if total > 4194304:
                    sys.exit(3)
                data = json.loads(blob.decode("utf-8"), object_pairs_hook=unique)
                receipt(site, entry.name, data)
                batch.append([entry.name, data])
            except (OSError, KeyError, ValueError, TypeError, AttributeError, RecursionError):
                rejected += 1
    print("FLEET1 " + json.dumps([batch, rejected], separators=(",", ":")))


def sites(names):
    s = CONFIG.lstat()
    if (not stat.S_ISREG(s.st_mode) or s.st_uid != os.getuid() or s.st_mode & 0o077
            or s.st_nlink != 1 or s.st_size > 65536):
        raise ValueError("Use a private fleet.local.json (chmod 600)")
    config = json.loads(CONFIG.read_text(encoding="utf-8"), object_pairs_hook=unique)
    if set(config) != {"sites"} or not isinstance(config["sites"], dict) or not config["sites"]:
        raise ValueError("Expected a nonempty sites object")
    entries = config["sites"]
    for alias, entry in entries.items():
        if (not re.fullmatch(FLEET["SITE"], alias) or set(entry) != {"ssh", "directory"}
                or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._-]{0,127}", entry["ssh"])
                or not re.fullmatch(r"/?[A-Za-z0-9_.+-]+(?:/[A-Za-z0-9_.+-]+)*", entry["directory"])
                or any(p in (".", "..") for p in entry["directory"].split("/"))):
            raise ValueError("Invalid site, SSH alias or remote kit path")
    selected = names or sorted(entries)
    if set(selected) - set(entries):
        raise ValueError("Unknown site alias")
    return [(alias, entries[alias]) for alias in dict.fromkeys(selected)]


def fetch(site, entry):
    # Send a fixed stdlib reader as a single shell-safe argument. No login
    # profile or remote interpreter may consume receipt data from stdin.
    code = "import hashlib,json,os,re,stat,sys\n"
    code += "\n".join(inspect.getsource(fn) for fn in (unique, receipt, reader))
    code += "\ntry:\n    reader()\nexcept OSError:\n    sys.exit(4)\n"
    payload = base64.b64encode(code.encode()).decode("ascii")
    command = 'python3 -I -S -B -c "import base64;exec(base64.b64decode(\'{}\'))" {} {}'.format(
        payload, site, entry["directory"])
    args = ["ssh", "-T", "-o", "StrictHostKeyChecking=yes", "-o", "UpdateHostKeys=no",
            "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes", "-o", "ConnectTimeout=15"]
    if not sys.stdin.isatty():
        args += ["-o", "BatchMode=yes"]
    data = bytearray()
    end = time.monotonic() + TIMEOUT
    with subprocess.Popen(args + [entry["ssh"], command], stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE) as child:
        try:
            while True:
                left = end - time.monotonic()
                if left <= 0 or not select.select([child.stdout], [], [], left)[0]:
                    raise TimeoutError()
                chunk = os.read(child.stdout.fileno(), 65536)
                if not chunk:
                    break
                data.extend(chunk)
                if len(data) > LIMIT + 65536:
                    raise ValueError("Transfer limit exceeded")
            if child.wait(timeout=max(0, end - time.monotonic())):
                raise ValueError("Remote reader or SSH failed")
        finally:
            if child.poll() is None:
                child.kill()
    frames = [line[7:] for line in data.splitlines() if line.startswith(b"FLEET1 ")]
    if len(frames) != 1:
        raise ValueError("Missing receipt frame")
    batch, rejected = json.loads(frames[0].decode("ascii"), object_pairs_hook=unique)
    if (not isinstance(batch, list) or type(rejected) is not int or rejected < 0
            or len(batch) + rejected > 64):
        raise ValueError("Invalid reply")
    return batch, rejected


def store(site, name, data):
    record = receipt(site, name, data)
    target = OUT / name
    with tempfile.NamedTemporaryFile(dir=str(OUT), mode="w", encoding="utf-8") as tmp:
        json.dump(data, tmp, sort_keys=True, indent=2)
        tmp.write("\n")
        tmp.flush()
        if tmp.tell() > 262144:
            raise ValueError("Oversized receipt")
        FLEET["load"](Path(tmp.name))
        try:
            os.link(tmp.name, str(target))
        except FileExistsError:
            if target.is_symlink() or FLEET["load"](target) != record:
                raise ValueError("Local record conflict")
            return False
    return True


def measured(record):
    return record.get("measured_utc", record["utc"]) if record["schema"] == FLEET["SCHEMA"] else record["utc"]


INVALID = (OSError, KeyError, ValueError, TypeError, AttributeError, RecursionError, IndexError)


def pull(selected, configured):
    OUT.mkdir(mode=0o700, exist_ok=True)
    s = OUT.lstat()
    if not stat.S_ISDIR(s.st_mode) or s.st_uid != os.getuid() or s.st_mode & 0o077:
        raise ValueError("Use an owner-only fleet-results directory")
    rows, valid, newest = [HEADER], set(), {}
    # A retry of one site must not silently requalify an older failure elsewhere.
    prior = FLEET["gather_status"]()
    chosen = {site for site, _ in selected}
    for site in sorted((set(prior) | set(configured)) - chosen):
        alias, stamp, *values = prior.get(site, [site, "-", "PENDING", "0", "0", "0", "-"])
        rows.append("\t".join([stamp, alias] + values))
    failed = False
    for path in OUT.glob("*.json"):
        try:
            if not stat.S_ISREG(path.lstat().st_mode):
                raise ValueError()
            record = FLEET["load"](path)
            alias = record["site"]
            newest[alias] = max(newest.get(alias, ""), measured(record))
            valid.add(str(path))
        except INVALID:
            print("Excluded invalid local receipt.", file=sys.stderr)
            failed = True
    for site, entry in selected:
        print("Reading saved receipts for", site, flush=True)
        new = duplicate = rejected = 0
        latest = "-"
        try:
            batch, rejected = fetch(site, entry)
            for item in batch:
                try:
                    name, data = item
                    if store(site, name, data):
                        new += 1
                    else:
                        duplicate += 1
                    latest = max(latest, measured(data))
                    valid.add(str(OUT / name))
                except INVALID:
                    rejected += 1
            if rejected:
                status = "PARTIAL"
            elif not batch:
                status = "EMPTY"
            elif latest < newest.get(site, ""):
                status = "STALE"
            else:
                status = "OK"
        except (TimeoutError, subprocess.TimeoutExpired):
            status = "TIMEOUT"
        except INVALID:
            status = "ERROR"
        failed |= status != "OK"
        rows.append("\t".join(map(str, (datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                                      site, status, new, duplicate, rejected, latest))))
        print("{} {}   new {}   duplicate {}   rejected {}   latest trial {}".format(
            site, status, new, duplicate, rejected, latest))
    FLEET["atomic"](OUT / "gather-status.tsv", "\n".join(rows) + "\n")
    if valid:
        FLEET["main"](["report"] + sorted(valid))
    else:
        # Replace any previously rendered claims even on the first failed pull.
        FLEET["reports"]([])
        print("No validated receipts. See collection status.", file=sys.stderr)
    return int(failed or not valid)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--pull", action="store_true", help="Read existing receipts over SSH")
    modes.add_argument("--plan", action="store_true", help="Preview only (default)")
    parser.add_argument("sites", nargs="*")
    args = parser.parse_args()
    selected = sites(args.sites)
    if args.pull:
        return pull(selected, dict(sites([])))
    print("Preview only. No SSH connections.")
    for site, entry in selected:
        print("{}  {}  {}/fleet-results/".format(site, entry["ssh"], entry["directory"]))
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    try:
        sys.exit(main())
    except FileNotFoundError:
        sys.exit("Missing fleet.local.json or local files.")
    except INVALID as exc:
        sys.exit("Could not gather receipts. " + str(exc))
