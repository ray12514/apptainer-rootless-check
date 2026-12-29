"""Save private trial records only. Never execute logs or follow paths from them."""
from contextlib import contextmanager, ExitStack
from hashlib import sha256
import os
from pathlib import Path
import re
import stat
import sys
import tempfile


PHASES = "login stage build one two extras rpm https".split()
RECEIPTS = (r"results\.md|jobs\.tsv|(?:setup|checksums)\.sha256|"
            r"(?:history|status|profile|accounting|queue)\.txt|(?:slurm|pbs)-[\w.-]+\.log")
STEPS = (r"result\.tsv|host\.txt|(?:storage|assess-(?:login|build|compute)|version|host|linkage|"
         r"hello|packages|installed-metadata|login|smoke|wheels|bases|python(?:-online|-build)?|"
         r"rpm|candidate-metadata|rpm-plan|local|tar-data|matrix|installed-test|mpi-build|mpi-pin|"
         r"(?:test|mpi|research)-[12]|build|verify|can-build|fips|preflight|image)\.log")
COMPARISON = (r"summary\.md|(?:system-only|user-only|system-helpers-only|sources)\.txt|"
              r"(?:user|system)\.(?:cli|version|helpers|policy|buildcfg|result|output)|"
              r"build-input\.log|[\w-]+\.(?:system|native|user)\.log|"
              r"(?:images|binaries|workloads|system|user|rocky|alma|ubuntu|"
              r"(?:rocky|alma|ubuntu|python)-(?:user|system)\.sif)\.sha256")
ASSESSMENT = (r"(?:results|actions)\.tsv|(?:namespaces|fuse-device|runtime|mpi-compile|"
              r"(?:work|build|go|image)-exec|host-policy|can-build|rpm-inputs|python|wheels)\.log")
RPM = r"(?:files|requires|scripts)\.txt|packages\.sha256"
MANIFESTS = r"(?:installation|system|mpi|squashfuse|(?:proof|python)(?:-openssl(?:-gcc)?)?)\.sha256"
HISTORY = r"\d{8}T\d{6}Z-(?:build|verify|preflight|can-build|fips)-\w{8}"
# Only these exact references are accepted from trial output. Never recurse.
REFERENCES = (
    ("Comparison summary ", r"comparisons/[\w-]+", "/summary.md", COMPARISON),
    ("assessment_file=", r"assessment\.\w{8}", "/results.tsv", ASSESSMENT),
    ("rpm_workspace=", r"rpm\.\w{8}", "", RPM),
    ("Private site summary ", r"site-evidence\.\w{8}", "/summary.md", r"(?:summary|brief)\.md"),
)


@contextmanager
def directory(path):
    """Open a canonical absolute directory without following any symlink."""
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", flags)
    try:
        for part in path.parts[1:]:
            child = os.open(part, flags, dir_fd=fd)
            os.close(fd)
            fd = child
        yield fd
    finally:
        os.close(fd)


def read_text(fd, name):
    with os.fdopen(os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd), "rb") as stream:
        info = os.fstat(stream.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1:
            raise ValueError("expected one regular file")
        data = stream.read().decode("utf-8")
        if "\0" in data or "-----BEGIN " in data:
            raise ValueError("binary or PEM data")
        return data


def snapshot(work, trial):
    if (not work.is_absolute() or ".." in work.parts or trial.parent != work
            or not re.fullmatch(r"finish\.\w{8}", trial.name, re.ASCII)):
        raise ValueError("expected an absolute WORK and its finish.XXXXXXXX directory")
    for path in (work, trial):
        with directory(path) as fd:
            info = os.fstat(fd)
            if info.st_uid != os.getuid() or info.st_mode & 0o077:
                raise ValueError("WORK and trial must be private directories you own")

    out = Path(tempfile.mkdtemp(prefix="evidence.", dir=str(work)))
    missing, hashes, related = [], [], {}

    def save(relative, text):
        target = out / relative
        target.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        data = text.encode("utf-8")
        with target.open("xb") as stream:
            stream.write(data)
        hashes.append("{}  {}\n".format(sha256(data).hexdigest(), relative))

    def references(text, receipt):
        for line in text.splitlines():
            for prefix, pattern, tail, allow in REFERENCES:
                if not line.startswith(prefix):
                    continue
                match = re.fullmatch(re.escape(prefix + str(work) + "/") + "(" + pattern + ")" +
                                     re.escape(tail), line, re.ASCII)
                if match:
                    related[match[1]] = (allow, tail)
                else:
                    missing.append("{} ignored an unexpected reference".format(receipt))

    def collect(path, dest, allow, required=(), scan=False):
        with ExitStack() as stack:
            try:
                fd = stack.enter_context(directory(path))
                names = set(os.listdir(fd))
            except OSError as exc:
                if required or not isinstance(exc, FileNotFoundError):
                    missing.append("{} unavailable or unsafe".format(dest))
                return set()
            for name in sorted(names | set(required)):
                if not re.fullmatch(allow, name, re.ASCII):
                    continue
                relative = Path(dest) / name
                try:
                    text = read_text(fd, name)
                except (OSError, ValueError):
                    missing.append("{} unavailable or unsafe".format(relative))
                    continue
                save(relative, text)
                if scan and (name.endswith(".log") or name == "status.txt"):
                    references(text, relative)
                if name == "result.tsv":
                    for row in text.splitlines():
                        label, _, state = row.partition("\t")
                        log = label + ".log"
                        if (state in ("PASS", "FAIL", "REVIEW", "METADATA", "DRY-RUN", "INVENTORIED", "ASSESSED")
                                and log not in names and re.fullmatch(STEPS, log, re.ASCII)):
                            missing.append("{} missing".format(Path(dest) / log))
            return names

    names = collect(trial, "trial", RECEIPTS, ("results.md", "status.txt", "history.txt"), True)
    for phase in PHASES:
        if phase in names:
            collect(trial / phase, "trial/" + phase, STEPS, ("result.tsv", "host.txt"), True)
    for folder, (allow, tail) in sorted(related.items()):
        needed = ("summary.md", "brief.md") if folder.startswith("site-evidence.") else (
            (tail[1:],) if tail else ("packages.sha256",))
        collect(work / folder, folder, allow, needed)
    collect(work, "manifests", MANIFESTS)
    collect(work / "libseccomp", "manifests/libseccomp", r"files\.sha256")
    collect(work / "logs", "historical", HISTORY)
    if missing:
        save("missing.txt", "\n".join(missing) + "\n")
        print("Review skipped or missing evidence in", out / "missing.txt")
    with (out / "SHA256SUMS").open("x", encoding="utf-8") as sums:
        sums.writelines(sorted(hashes))
    print("Private snapshot", out)


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 3:
        sys.exit("Usage: snapshot.py WORK TRIAL")
    try:
        snapshot(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError) as error:
        sys.exit("Cannot save snapshot. {}".format(error))
