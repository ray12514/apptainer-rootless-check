"""Compare one rank's mapped objects with files on that same compute node.

Read-only. Search only module paths, explicit references and standard system
directories. A checksum match alone cannot distinguish a copy from a bind.
"""
import hashlib
import os
from pathlib import Path
import re
import sys

NAMES = {"mpi": ("libmpi.so.12", "libmpi.so", "libmpich.so.12", "libmpich.so", "libmpi.so.40"),
         "fabric": ("libfabric.so.1", "libfabric.so")}
REFS = {"mpi": "FLEET_HOST_MPI", "fabric": "FLEET_HOST_FABRIC"}
# Extracted objects from the pinned MPICH 4.1.3 wheel in discovery/common.sh.
BUNDLED = {"mpi": "0e0bd8d9d711016c11b1cdde28c055f539df61173595f258430c4e572f34773a",
           "fabric": "33eb3ea3c5820f343dd367ab6cb2ae73cbd7055f9971569de861cfd2d7b7bf0c"}
MAP = re.compile(
    r"MPI_PROVENANCE rank=([01]) library=(mpi|fabric) family=(cray-mpich|mpich|intel-mpi|openmpi|unknown) "
    r"origin=(bundled|other|absent|ambiguous|unknown) method=(symbol|maps|none) "
    r"sha256=([0-9a-f]{64}|unknown) dev=(\d+) ino=(\d+)")


def modules(env):
    loaded = [s.split("/")[0].lower() for s in env.get("LOADEDMODULES", "").split(":")]
    pe = set(s[7:] for s in loaded if s.startswith("prgenv-"))
    suite = next(iter(pe)) if len(pe) == 1 else env.get("PE_ENV", "").lower() if not pe else "mixed"
    if suite not in ("gnu", "cray", "intel", "aocc", "nvidia", "amd", "mixed"):
        suite = "unknown"
    abi = "cray-mpich-abi" in loaded
    regular = "cray-mpich" in loaded
    return suite, ("mixed" if abi and regular else "abi" if abi else "regular" if regular else "unknown")


def regular(path):
    try:
        return path.is_file()
    except OSError:
        return False


def candidates(kind, env):
    explicit = env.get(REFS[kind])
    if explicit:
        path = Path(explicit)
        if path.is_absolute() and regular(path):
            yield path
        return
    dirs = []
    for var in ("LD_LIBRARY_PATH", "CRAY_LD_LIBRARY_PATH", "LIBRARY_PATH",
                "LIBFABRIC_LIB_DIR" if kind == "fabric" else "MPICH_LIB_DIR"):
        dirs.extend(Path(p) for p in env.get(var, "").split(":") if p.startswith("/"))
    roots = (("CRAY_MPICH_ROOTDIR", "CRAY_MPICH_DIR", "MPICH_DIR", "MPICH_ROOT", "MPI_HOME")
             if kind == "mpi" else ("LIBFABRIC_DIR", "LIBFABRIC_HOME", "LIBFABRIC_ROOT", "CRAY_LIBFABRIC_DIR"))
    for var in roots:
        if env.get(var, "").startswith("/"):
            dirs.extend(Path(env[var]) / name for name in ("lib-abi-mpich", "lib64", "lib"))
    # Include only source directories or files the operator explicitly bound.
    for bind in env.get("MPI_BINDS", "").split(","):
        src = Path(bind.split(":")[0])
        if src.is_absolute():
            if (src.name in NAMES[kind] or (kind == "mpi" and src.name.startswith("libmpi"))) and regular(src):
                yield src
            dirs.append(src)
            for dest in env.get("MPI_LIBDIRS", "").split(":"):
                fields = bind.split(":")
                if len(fields) == 3 and dest.startswith("/") and ".." not in Path(dest).parts:
                    try:
                        dirs.append(src / Path(dest).relative_to(fields[1]))
                    except ValueError:
                        pass
    dirs.extend(map(Path, ("/usr/lib64", "/lib64", "/usr/lib/x86_64-linux-gnu", "/usr/lib/aarch64-linux-gnu")))
    for directory in dict.fromkeys(dirs):
        for name in NAMES[kind]:
            path = directory / name
            if regular(path):
                yield path


def classify(match, env):
    rank, kind, family, origin, method, digest, dev, ino = match.groups()
    if method == "none" or digest == "unknown":
        return origin if origin in ("ambiguous", "absent") else "unknown"
    if kind == "mpi" and method != "symbol":
        return "maps-only"
    for candidate in candidates(kind, env):
        try:
            s = candidate.stat()
            if (s.st_dev, s.st_ino) != (int(dev), int(ino)):
                continue
            hasher = hashlib.sha256()
            with candidate.open("rb") as fp:
                opened = os.fstat(fp.fileno())
                if (opened.st_dev, opened.st_ino) != (s.st_dev, s.st_ino):
                    continue
                for block in iter(lambda: fp.read(1024 * 1024), b""):
                    hasher.update(block)
            if hasher.hexdigest() == digest:
                return "host"
        except OSError:
            continue
    return "bundled" if origin == "bundled" and digest == BUNDLED[kind] else "unknown"


def compare(log, env):
    maps = [MAP.fullmatch(x) for x in log.splitlines() if x.startswith("MPI_PROVENANCE ")]
    if len(maps) != 2 or not all(maps):
        return
    rank, _, family = maps[0].groups()[:3]
    if any(m[1] != rank or m[3] != family for m in maps):
        return
    libs = {m[2]: m for m in maps}
    if set(libs) != set(NAMES):
        return
    suite, abi = modules(env)
    print("RANK_STACK rank={} family={} mpi={} fabric={} mpi_sha={} fabric_sha={} pe={} module={}".format(
        rank, family, classify(libs["mpi"], env), classify(libs["fabric"], env),
        libs["mpi"][6], libs["fabric"][6], suite, abi), flush=True)


def plan(env):
    suite, abi = modules(env)
    print("MPI target={}  PrgEnv={}  Cray MPICH module={}".format(
        env.get("FLEET_MPI_MODE", "observe"), suite, abi))
    print("MPI binds={}  library path override={}  Slurm MPI plugin={}".format(
        "set" if env.get("MPI_BINDS") else "unset", "set" if env.get("MPI_LIBDIRS") else "unset",
        env.get("SRUN_MPI") or "site default"))
    for kind in NAMES:
        paths = list(dict.fromkeys(str(p) for p in candidates(kind, env)))
        print("Host {} candidates: {}".format(kind, ", ".join(paths[:5]) or "none visible"))
    print("Login inventory only. Actual MPI and libfabric require a separate MPI workload.")
    if abi == "regular":
        print("Regular cray-mpich is loaded. Check whether the site provides cray-mpich-abi for external MPICH binaries.")


if __name__ == "__main__":
    if sys.argv[1:] == ["plan"]:
        plan(os.environ)
    elif len(sys.argv) == 3 and sys.argv[1] == "rank":
        compare(Path(sys.argv[2]).read_text(errors="replace"), os.environ)
    else:
        raise SystemExit("Expected plan or rank LOG")
