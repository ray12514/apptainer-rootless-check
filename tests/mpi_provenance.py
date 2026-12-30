"""Offline synthetic rank provenance checks. No launcher, modules or MPI required."""
from contextlib import redirect_stdout
import ctypes
import hashlib
import importlib.util
import io
import os
from pathlib import Path
import runpy
import socket
import sys
import tempfile
from types import SimpleNamespace
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("rank", str(Path(__file__).resolve().parents[1]
                                                         / "discovery/portable_mpi.py"))
rank = importlib.util.module_from_spec(spec)
spec.loader.exec_module(rank)


def entry(path, lo, perms="r-xp"):
    st = path.stat()
    return ("{:x}-{:x} {} 00000000 {:02x}:{:02x} {}   {}\n").format(
        lo, lo + 256, perms, os.major(st.st_dev), os.minor(st.st_dev), st.st_ino, path)


def missing(origin):
    return origin, "none", "unknown", 0, 0


assert rank.family("MPICH", "MPICH Version: 4\nCray MPICH version 8\n\x00") == "cray-mpich"
assert rank.family("Cray MPICH", "MPICH") == "cray-mpich"
assert rank.family("MPICH", "MPICH Configure: --prefix=/opt/cray/mpich") == "mpich"
assert rank.family("MPICH", "Intel(R) MPI Library") == "intel-mpi"
assert rank.family("Open MPI", "Open MPI\x00Cray MPICH") == "openmpi"
assert rank.family("Other", "unknown") == "unknown"
assert rank.symbol_address(object()) is None
assert rank.identify(None, "mpi") == missing("unknown")

# Resolve the address of a real native function using the process's dladdr.
# Only the extension handle is simulated, so no MPI object gets loaded.
if hasattr(os, "RTLD_NOLOAD") and hasattr(ctypes.CDLL(None), "dladdr"):
    real = ctypes.CDLL
    fn = real(None).getpid

    def lookup(path, **kwargs):
        if path is None:
            return real(None)
        assert path == "mpi4py-ext" and kwargs["mode"] & os.RTLD_NOLOAD
        return SimpleNamespace(MPI_Get_library_version=fn)

    with patch.object(ctypes, "CDLL", lookup):
        assert rank.symbol_address(SimpleNamespace(__file__="mpi4py-ext")) == ctypes.cast(fn, ctypes.c_void_p).value

with tempfile.TemporaryDirectory(prefix="private path ") as td:
    folder = Path(td)
    paths = [folder / name for name in ("libmpi.so.12", "libmpi_gnu_91.so.12", "libfabric.so.1.2",
                                        "libmpi_usempif08.so", "libfabric-fi.so")]
    for path in paths:
        path.write_bytes(b"\x7fELF\x02\x01\x01" + bytes(9) + b"\x03\x00" + bytes(46) + path.name.encode())
    core, cray, fabric, helper, plugin = paths
    rows = [entry(p, i * 256) for i, p in enumerate(paths, 1)]
    rows += [entry(core, 1536, "r--p"), entry(cray, 1792)]
    maps = rank.parse_maps(rows)
    assert len(maps) == 6
    assert rank.identify(maps, "mpi") == missing("ambiguous")
    assert rank.identify(maps, "mpi", 1024) == missing("unknown")
    assert rank.identify(maps[3:5], "fabric") == missing("absent")
    assert rank.identify(maps[3:5], "mpi") == missing("absent")
    for lib, path, address, how in (("mpi", cray, 513, "symbol"), ("fabric", fabric, None, "maps")):
        identity = rank.identify(maps, lib, address)
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        st = path.stat()
        assert identity == ("other", how, digest, st.st_dev, st.st_ino)
        assert rank.evidence(1, lib, "cray-mpich", identity) == (
            f"MPI_PROVENANCE rank=1 library={lib} family=cray-mpich origin=other "
            f"method={how} sha256={digest} dev={st.st_dev} ino={st.st_ino}")
    assert rank.identify([maps[1], maps[-1]], "mpi")[1] == "maps"
    for change in (dict(device=(555, 777)), dict(inode=0), dict(inode=core.stat().st_ino + 1),
                   dict(path=str(core) + " (deleted)")):
        assert rank.identify([maps[0]._replace(**change)], "mpi") == missing("unknown")
    with patch.object(rank, "fingerprint", return_value=("f" * 64, 2, 3)):
        for path, origin in (("/opt/mpich/lib/libmpi.so", "bundled"), ("/opt/mpich-x/libmpi.so", "other")):
            assert rank.identify([maps[0]._replace(path=path)], "mpi")[0] == origin
    core.write_bytes(b"Not ELF")
    assert rank.identify([maps[0]], "mpi") == missing("unknown")
    core.unlink()
    assert rank.identify([maps[0]], "mpi") == missing("unknown")

    comm = SimpleNamespace(Get_rank=lambda: 1, Get_size=lambda: 2, allgather=lambda x: [x, x],
                           allreduce=lambda n, op: 3)
    mpi = SimpleNamespace(COMM_WORLD=comm, SUM=None, get_vendor=lambda: ("MPICH", (4, 1, 3)),
                          Get_library_version=lambda: "Cray MPICH\nprivate-host " + td + "\x00")
    log = io.StringIO()
    with patch.dict(sys.modules, mpi4py=SimpleNamespace(MPI=mpi, __version__="4.1.2")), \
            patch.object(rank, "read_maps", return_value=maps), \
            patch.object(rank, "symbol_address", return_value=513), \
            patch.object(socket, "gethostname", return_value="private-host"), \
            patch.object(os, "getuid", return_value=1234), \
            patch.object(runpy, "run_path") as probe, \
            patch.object(sys, "argv", ["probe", "1", "private-host", "1234"]), redirect_stdout(log):
        rank.main()
        probe.assert_not_called()
        with patch.object(rank, "__file__", "/proof/portable_mpi.py"), \
                patch.object(os.path, "isfile", return_value=True), redirect_stdout(io.StringIO()):
            rank.main()
        probe.assert_called_once_with("/proof/fips_probe.py", run_name="__main__")
    output = log.getvalue()
    assert "private-host" not in output and td not in output and "\x00" not in output
    assert "vendor=MPICH version=4.1.3 Cray MPICH" in output
    assert output.count("MPI_PROVENANCE rank=1") == 2 and "MPI_MAPPED rank=1" in output
    assert output.endswith("PORTABLE_RANK=1 nodes=1 size=2 sum=3\n")
print("PASS per-rank symbol, mapping, identity, ambiguity, family and private output checks")
