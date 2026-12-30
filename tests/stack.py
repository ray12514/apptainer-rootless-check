"""Separate provenance from performance, including equal bytes in two files."""
import contextlib
import hashlib
import io
from pathlib import Path
import runpy
import tempfile

root = Path(__file__).resolve().parents[1]
stack = runpy.run_path(str(root / "discovery/stack.py"))
app = runpy.run_path(str(root / "discovery/application.py"))
fleet = app["fleet"]


def observe(rank, kind, file, how, name="cray-mpich"):
    s = file.stat()
    return ("MPI_PROVENANCE rank={} library={} family={} origin=other method={} sha256={} dev={} ino={}"
            .format(rank, kind, name, how, hashlib.sha256(file.read_bytes()).hexdigest(), s.st_dev, s.st_ino))


def parse(log, mode="cray"):
    row = dict(mpi_target=mode, host_fips="unknown", mpi_family="unknown", result="BLOCKED", overlay="default",
               sif_sha256="a"*64, stage="two")
    app["interpret"](row, "host_fips=1 require_host_fips=1\n" + log +
                     "PORTABLE_RESULT=PASS stage=two sif_sha256={} nodes=2 ranks=2 sum=3\n".format("a"*64), 0)
    fleet["validate_stack"](row)
    return row


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    host = base / "lib"
    host.mkdir()
    (base / "image").mkdir()
    mpi, fabric, copy = host/"libmpi.so.12", host/"libfabric.so.1", base/"image/libfabric.so.1"
    mpi.write_bytes(b"test MPI")
    fabric.write_bytes(b"identical bytes")
    copy.write_bytes(fabric.read_bytes())
    env = dict(LOADEDMODULES="PrgEnv-gnu/8:cray-mpich-abi/8.1.32", MPICH_DIR=tmp,
               MPI_BINDS=tmp + ":/inside:ro", MPI_LIBDIRS="/inside/lib")
    assert stack["modules"](env) == ("gnu", "abi")
    assert stack["modules"]({"PE_ENV": "CRAY", "LOADEDMODULES": "cray-mpich/8.1"}) == ("cray", "regular")
    assert stack["modules"]({}) == ("unknown", "unknown")

    def rank_line(i, lib=fabric, method="symbol", cfg=env):
        info = "\n".join([observe(i, "mpi", mpi, method), observe(i, "fabric", lib, "maps")])
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            stack["compare"](info, cfg)
        assert tmp not in out.getvalue()
        return out.getvalue()

    diag = "PYTHON_FIPS openssl=3.5.10 enabled=unknown sha256=PASS tls=PASS ca=SKIP hashlib_fips=0\n"
    good = rank_line(0)+rank_line(1)
    row = parse("MPI_LAUNCH=slurm-cray_shasta\n"+good+2*diag+"IMAGE_GO_CONTROL=PASS\n"*2)
    assert row["result"] == "PASS" and row["mpi_family"] == "cray-mpich"
    assert row["tls_fips"] == "unknown" and row["hash_fips"] == "0" and row["image_go"] == "PASS"
    assert row["launcher"] == "slurm-cray_shasta"
    for bad in (rank_line(0)+rank_line(1, copy), rank_line(0), rank_line(0)*2, "",
                rank_line(0)+rank_line(1, method="maps"), good.replace("cray-mpich", "mpich"),
                rank_line(0)+rank_line(1, cfg=dict(env, FLEET_HOST_FABRIC=str(copy))),
                good.replace("mpi_sha=", "mpi_sha=bad", 1)):
        assert parse(bad)["result"] == "FAIL" and parse(bad)["collective"] == "PASS", parse(bad)
        assert parse(bad, "observe")["result"] == "PASS"
    assert parse(good, "bundled")["result"] == "FAIL"
    labeled = "0: " + rank_line(0) + "[1] " + rank_line(1)
    assert parse(labeled)["result"] == "PASS"
    bundled = good.replace("cray-mpich", "mpich").replace("mpi=host", "mpi=bundled")
    assert parse(bundled, "bundled")["result"] == "PASS"
    line = observe(0, "mpi", mpi, "symbol").replace("origin=other", "origin=bundled")
    assert stack["classify"](stack["MAP"].fullmatch(line), {}) == "unknown"
    line = line.replace(hashlib.sha256(mpi.read_bytes()).hexdigest(), stack["BUNDLED"]["mpi"])
    assert stack["classify"](stack["MAP"].fullmatch(line), {}) == "bundled"
    assert parse(good+diag)["hash_fips"] == "unknown"
    assert parse(good+diag+diag.replace("hashlib_fips=0", "hashlib_fips=1"))["hash_fips"] == "mixed"
    assert parse(good+"IMAGE_GO_CONTROL=PASS\nIMAGE_GO_CONTROL=FAIL\n")["image_go"] == "mixed"
def site(versions):
    return {"settings": {"toolchain": {"craype": "2.7.3", "visible": {"cpe": versions}}}}


profiles = {"a": site(["25.09", "24.03", "26.03"]), "b": site(["25.09", "24.03"])}
assert "| cpe | 25.09 | - |" in fleet["compiler_tables"](profiles, {})
profiles["c"] = site([])
assert "| cpe | incomplete | c |" in fleet["compiler_tables"](profiles, {})
assert "| cpe | 25.09 | - |" in fleet["compiler_tables"](profiles, {"c": ["", "", "TIMEOUT"]})
print("PASS host inode, digest, family, selection gates, launcher and independent crypto evidence")
