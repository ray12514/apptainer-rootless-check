"""Exercise the image's mpi4py with the site's launcher and selected MPI libraries."""
import os
import socket
import sys

import mpi4py
from mpi4py import MPI


def mapped():
    """Return selected mapped basenames only. A mapping does not prove transport."""
    prefixes = ("libmpi", "libpmi", "libpals", "libfabric", "libcxi", "libibverbs",
                "libxpmem", "libucp", "libucs", "libuct", "libopen-pal", "libopen-rte")
    try:
        with open("/proc/self/maps", errors="replace") as maps:
            names = {line.rsplit("/", 1)[1].split()[0] for line in maps if "/" in line}
    except OSError:
        return "unavailable"
    return ",".join(sorted(name for name in names if ".so" in name and
                           (name.startswith(prefixes) or "-fi.so" in name)))[:768] or "none"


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
details = MPI.Get_library_version().partition("\x00")[0].partition("\n")[0].strip()[:160]
print(f"MPI_LIBRARY rank={rank} mpi4py={mpi4py.__version__} vendor={vendor} "
      f"version={'.'.join(map(str, version))} {details}")
print(f"MPI_MAPPED rank={rank} libraries={mapped()}")
print(f"PORTABLE_RANK={rank} nodes={nodes} size=2 sum={total}", flush=True)
