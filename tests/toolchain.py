"""Exercise the fleet toolchain inventory without using a host compiler or MPI."""
from contextlib import redirect_stdout
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import sys
import tempfile
from unittest.mock import patch

script = Path(__file__).resolve().parents[1] / "discovery/toolchain.py"
inventory = runpy.run_path(str(script))["inventory"]
available = ("cpe/26.03\ncraype/2.7.35\ncraype-network-ofi\n"
             "\x1b[32mgcc-native/14.2\x1b[0m(D) gcc-native/9.3\n"
             "gcc/10.3(default) cray-mpich/9.1.0\n/private/gcc/99 gcc/12.3-custom\n")
empty = inventory({"CRAYPE_VERSION": "2.7.30"}, available)
assert empty["cpe"] == empty["gcc-native"] == empty["cray-mpich"] == "unknown"
assert empty["craype"] == "2.7.30" and empty["visible"]["gcc"] == ["10.3"]
assert inventory({"CPE_VERSION": "2.7.31"}, "")["cpe"] == "unknown"
assert inventory({"CPE_VERSION": "25.09"}, "")["cpe"] == "25.09"
mixed = inventory({"LOADEDMODULES": "cray-mpich/9.1:cray-mpich-abi/8.1.33:gcc/9:gcc/10"}, "")
assert mixed["cray-mpich"] == mixed["gcc"] == "unknown"

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    out, trace, scratch = root/"toolchain.json", root/"trace", root/"scratch"
    scratch.mkdir()
    exe = root/"compiler"
    exe.write_text("""#!/bin/sh
set -eu
name=${0##*/}
echo "$name $1" >> "$TRACE"
test "$TMP" = "$TMPDIR" && test "$TEMP" = "$TMPDIR" && test -d "$TMPDIR"
if test "$1" = -E; then
    case "$name" in
        base) echo FLEET_FRONTEND GCC 11 5 0 ;;
        gcc) echo FLEET_FRONTEND GCC 14 2 1 ;;
        cc) echo FLEET_FRONTEND GCC 12 3 0 ;;
        mpicc) echo FLEET_FRONTEND Clang 19 0 0 ;;
        alternate) echo FLEET_FRONTEND GCC 13 1 0 ;;
    esac
    exit 0
fi
test "$2" = -o
case "$name" in
    cc) ;;
    mpicc) exit 1 ;;
    noop) exit 0 ;;
    *) exit 3 ;;
esac
printf '%s\\n' '#!/bin/sh' 'echo EXECUTED >> "$TRACE"' > "$3"
/bin/chmod 700 "$3"
""")
    exe.chmod(0o700)
    for name in ("base", "gcc", "cc", "mpicc", "alternate", "noop"):
        (root/name).symlink_to(exe)

    which = shutil.which

    def check(**changes):
        env = dict(PATH=tmp, BUILD_TMPDIR=str(scratch), TRACE=str(trace),
                   LOADEDMODULES="cpe/25.09:craype/2.7.30:PrgEnv-gnu/8.5:gcc-native/12.3:cray-mpich-abi/8.1.33")
        env.update(changes)
        trace.write_text("")
        stream = io.StringIO()
        with patch.dict(os.environ, env, clear=True), patch.object(sys, "stdin", io.StringIO(available)), \
                patch.object(sys, "argv", [str(script), str(out)]), redirect_stdout(stream), \
                patch.object(shutil, "which", lambda s: str(root/"base") if s == "/usr/bin/gcc" else which(s)):
            runpy.run_path(str(script), run_name="__main__")
        assert not list(scratch.iterdir())
        assert "EXECUTED" not in trace.read_text()
        assert tmp not in out.read_text()
        return json.loads(out.read_text())

    plan = check(FLEET_MPI_MODE="observe")
    assert plan["selection"] == "PATH" and plan["minimum"] == "none"
    assert plan["cpe"] == "25.09" and plan["craype"] == "2.7.30" and plan["cray-mpich"] == "8.1.33"
    assert plan["suite"] == "gnu" and plan["module"] == "abi" and plan["gcc-native"] == "12.3"
    assert plan["visible"]["gcc-native"] == ["9.3", "12.3", "14.2"]
    assert plan["base"] == "GCC 11.5.0" and plan["path"] == plan["selected"] == "GCC 14.2.1"
    assert plan["cc"] == "GCC 12.3.0" and plan["mpicc"] == "Clang 19.0.0"
    assert plan["cc_link"] == "PASS" and plan["mpicc_link"] == "FAIL"
    delayed = check(FLEET_MPI_MODE="defer", FLEET_GCC=str(root/"alternate"), FLEET_GCC_MIN="11.5")
    assert delayed["cc_link"] == delayed["mpicc_link"] == "UNTESTED"
    assert delayed["selection"] == "FLEET_GCC" and delayed["minimum"] == "11.5"
    assert delayed["selected"] == "GCC 13.1.0" and delayed["path"] == plan["path"]
    assert delayed["cc"] == plan["cc"] and delayed["mpicc"] == plan["mpicc"]
    assert all(line.endswith(" -E") for line in trace.read_text().splitlines())
    assert check(MPICC="cc")["mpicc_link"] == "PASS"
    assert check(MPICC="noop")["mpicc_link"] == "FAIL"
    missing = check(MPICC="missing", FLEET_GCC_MIN="anything")
    assert missing["mpicc"] == "absent" and missing["mpicc_link"] == "UNTESTED"
    assert missing["minimum"] == "invalid"
print("PASS independent release, compiler and wrapper identity, link-only probes and deferred MPI")
