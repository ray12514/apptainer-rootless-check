"""Exercise mpi4py and identify mapped MPI and fabric libraries on each rank."""
import hashlib
import os
import re
import socket
import stat
import sys
from collections import namedtuple


Mapping = namedtuple("Mapping", "lo hi device inode path")
NAMES = {
    "mpi": re.compile(r"libmpi(?:ch)?(?:[-_](?:abi|gnu|cray|intel|nvidia|nvhpc|aocc|pgi|clang)(?:[_-]\d+)*"
                      r"|-[0-9a-f]{8,})?\.so(?:\.\d+)*"),
    "fabric": re.compile(r"libfabric(?:-[0-9a-f]{8,})?\.so(?:\.\d+)*")
}
LABEL = {"cray-mpich": "Cray MPICH", "intel-mpi": "Intel MPI", "openmpi": "Open MPI",
         "mpich": "MPICH", "unknown": "unknown"}


def family(vendor, details):
    # A compiler or --prefix in the configure transcript does not identify a vendor.
    lines = details.partition("\x00")[0].splitlines()
    labels = [line for line in lines if not re.search(r"configure|compiler|/|=", line, re.I)]
    description = "\n".join([vendor] + labels).lower()
    if vendor.strip().lower() == "cray" or re.search(r"\bcray[ _-]*mpi(?:ch)?\b", description):
        return "cray-mpich"
    if re.search(r"\bintel(?:\(r\))?[ _-]*mpi\b", description):
        return "intel-mpi"
    if re.search(r"\bopen[ _-]*mpi\b", description):
        return "openmpi"
    return "mpich" if re.search(r"\bmpich\b", description) else "unknown"


def symbol_address(module):
    """Resolve the version symbol via the loaded mpi4py extension, never load another MPI."""
    try:
        import ctypes

        class Info(ctypes.Structure):
            _fields_ = [(name, ctypes.c_void_p) for name in ("fname", "base", "sname", "addr")]

        mode = os.RTLD_NOLOAD | os.RTLD_NOW
        ext = ctypes.CDLL(module.__file__, mode=mode)
        pointer = ctypes.cast(ext.MPI_Get_library_version, ctypes.c_void_p)
        try:
            lookup = ctypes.CDLL(None).dladdr
        except AttributeError:
            lookup = ctypes.CDLL("libdl.so.2", mode=mode).dladdr
        lookup.argtypes = (ctypes.c_void_p, ctypes.POINTER(Info))
        lookup.restype = ctypes.c_int
        info = Info()
        if lookup(pointer, ctypes.byref(info)) and info.base:
            return pointer.value
    except (AttributeError, ImportError, OSError, TypeError, ValueError):
        pass
    return None


def parse_maps(lines):
    entries = []
    for line in lines:
        fields = line.split(None, 5)
        if len(fields) < 5:
            raise ValueError("Incomplete map")
        if len(fields) == 6 and "x" in fields[1] and fields[5].startswith("/"):
            lo, hi = (int(n, 16) for n in fields[0].split("-"))
            major, minor = (int(n, 16) for n in fields[3].split(":"))
            entries.append(Mapping(lo, hi, (major, minor), int(fields[4]), fields[5].rstrip("\n")))
    return entries or None


def read_maps():
    try:
        with open("/proc/self/maps", errors="surrogateescape") as maps:
            return parse_maps(maps)
    except (OSError, ValueError):
        return None


def mapped(entries):
    """Retain the legacy diagnostic. Mapping a provider does not prove transport."""
    if entries is None:
        return "unavailable"
    prefixes = ("libmpi", "libpmi", "libpals", "libfabric", "libcxi", "libibverbs",
                "libxpmem", "libucp", "libucs", "libuct", "libopen-pal", "libopen-rte")
    names = {os.path.basename(e.path) for e in entries}
    return ",".join(sorted(n for n in names if re.fullmatch(r"[\w.+-]+\.so(?:\.[\w.-]+)?", n)
                           and (n.startswith(prefixes) or "-fi.so" in n)))[:768] or "none"


def fingerprint(entry):
    """Hash only a regular ELF shared object with the device and inode observed in maps."""
    with open(entry.path, "rb", opener=lambda p, flags: os.open(p, flags | os.O_NONBLOCK)) as stream:
        before = os.fstat(stream.fileno())
        if (not stat.S_ISREG(before.st_mode) or not entry.inode or before.st_ino != entry.inode or
                (os.major(before.st_dev), os.minor(before.st_dev)) != entry.device):
            return None
        header = stream.read(20)
        if (len(header) < 20 or header[:4] != b"\x7fELF" or header[4] not in (1, 2)
                or header[5] not in (1, 2) or int.from_bytes(header[16:18], "little" if header[5] == 1 else "big") != 3):
            return None
        digest = hashlib.sha256(header)
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
        after = os.fstat(stream.fileno())
        if (before.st_size, before.st_mtime_ns, before.st_ctime_ns) != (
                after.st_size, after.st_mtime_ns, after.st_ctime_ns):
            return None
        return digest.hexdigest(), before.st_dev, before.st_ino


def identify(entries, library, address=None):
    """Use the symbol's actual executable mapping or a single unambiguous mapped file."""
    def unavailable(origin):
        return origin, "none", "unknown", 0, 0

    if entries is None:
        return unavailable("unknown")
    candidates = [e for e in entries if NAMES[library].fullmatch(
        os.path.basename(e.path).partition(" (deleted)")[0])]
    if address is not None:
        candidates = [e for e in candidates if e.lo <= address < e.hi]
    if not candidates:
        return unavailable("absent" if address is None else "unknown")
    unique = {(e.device, e.inode, e.path) for e in candidates}
    if len(unique) != 1:
        return unavailable("ambiguous")
    entry = candidates[0]
    if entry.path.endswith(" (deleted)"):
        return unavailable("unknown")
    try:
        identity = fingerprint(entry)
    except (OSError, ValueError, OverflowError):
        identity = None
    if identity is None:
        return unavailable("unknown")
    origin = "bundled" if entry.path.startswith("/opt/mpich/") else "other"
    return (origin, "symbol" if address is not None else "maps") + identity


def evidence(rank, library, name, identity):
    origin, method, sha, dev, ino = identity
    return (f"MPI_PROVENANCE rank={rank} library={library} family={name} origin={origin} "
            f"method={method} sha256={sha} dev={dev} ino={ino}")


def main():
    if __file__ == "/proof/portable_mpi.py" and os.path.isfile("/proof/fips_probe.py"):
        import runpy
        runpy.run_path("/proof/fips_probe.py", run_name="__main__")
    import mpi4py
    from mpi4py import MPI

    nodes, host, uid = sys.argv[1:]
    comm = MPI.COMM_WORLD
    rank = comm.Get_rank()
    if comm.Get_size() != 2:
        raise SystemExit("Expected one MPI world containing exactly two ranks.")
    inside = socket.gethostname().split(".")[0]
    observed = comm.allgather((inside, inside == host and os.getuid() == int(uid) != 0))
    total = comm.allreduce(rank + 1, op=MPI.SUM)
    if (total != 3 or len({name for name, _ in observed}) != int(nodes)
            or not all(ok for _, ok in observed)):
        raise SystemExit("Unexpected MPI sum, host placement or UID.")
    vendor, version = MPI.get_vendor()
    name = family(vendor, MPI.Get_library_version())
    address = symbol_address(MPI)
    entries = read_maps()
    # Library descriptions may contain paths, build hosts or a trailing NUL.
    if not re.fullmatch(r"[a-zA-Z0-9 ()_-]{1,40}", vendor):
        vendor = LABEL[name]
    print(f"MPI_LIBRARY rank={rank} mpi4py={mpi4py.__version__} vendor={vendor} "
          f"version={'.'.join(map(str, version))} {LABEL[name]}")
    print(f"MPI_MAPPED rank={rank} libraries={mapped(entries)}")
    print(evidence(rank, "mpi", name, identify(entries, "mpi", address)))
    print(evidence(rank, "fabric", name, identify(entries, "fabric")))
    print(f"PORTABLE_RANK={rank} nodes={nodes} size=2 sum={total}", flush=True)


if __name__ in ("__main__", "<run_path>"):
    main()
