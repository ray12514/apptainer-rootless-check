"""Collect compiler versions without altering the programming environment."""
import json
import os
from pathlib import Path
import re
import runpy
import shutil
import subprocess
import sys
import tempfile

VERSION = r"[0-9]{1,4}(?:\.[0-9]{1,4}){0,3}"
MODULES = ("cpe", "craype", "gcc-native", "gcc", "cray-mpich", "cray-mpich-abi")
FRONTEND = """\
#if defined(__INTEL_LLVM_COMPILER) || defined(__INTEL_COMPILER)
FLEET_FRONTEND Intel
#elif defined(__cray__) || defined(_CRAYC)
FLEET_FRONTEND CCE
#elif defined(__NVCOMPILER)
FLEET_FRONTEND NVHPC
#elif defined(__clang__)
FLEET_FRONTEND Clang __clang_major__ __clang_minor__ __clang_patchlevel__
#elif defined(__GNUC__)
FLEET_FRONTEND GCC __GNUC__ __GNUC_MINOR__ __GNUC_PATCHLEVEL__
#endif
"""
LINK = """\
#include <mpi.h>
int main(int argc, char **argv) {
    MPI_Init(&argc, &argv);
    return MPI_Finalize();
}
"""


def versions(raw):
    items = {name: set() for name in MODULES}
    # Module systems may colour names and append (D), (default) or (L).
    raw = re.sub(r"\x1b\[[0-9;]*m", "", raw)
    for name, version in re.findall(r"(?:^|[\s:])(" + "|".join(MODULES) + r")/(" + VERSION +
                                    r")(?=$|[\s:(])", raw, re.M):
        items[name].add(version)
    return items


def inventory(env, available):
    loaded = versions(env.get("LOADEDMODULES", ""))
    visible = versions(available)
    profile = {}
    # A loaded cpe/YY.MM selects a release. craype/X.Y.Z identifies the
    # wrapper driver. The highest visible version proves neither.
    for name, var in (("cpe", "CPE_VERSION"), ("craype", "CRAYPE_VERSION"),
                      ("cray-mpich", "CRAY_MPICH_VERSION"), ("gcc-native", None), ("gcc", None)):
        values = loaded[name].copy()
        if name == "cray-mpich":
            values.update(loaded["cray-mpich-abi"])
        if var and not values and re.fullmatch(VERSION, env.get(var, "")):
            values.add(env[var])
        profile[name] = next(iter(values)) if len(values) == 1 else "unknown"
    if not re.fullmatch(r"[0-9]{2}\.(?:0[1-9]|1[0-2])", profile["cpe"]):
        profile["cpe"] = "unknown"
    profile["visible"] = {name: sorted(visible[name] | loaded[name],
                                       key=lambda v: (tuple(map(int, v.split("."))), v))[-100:] for name in MODULES}
    return profile


def probe(compiler, directory, link=False):
    if not compiler:
        return "absent", "UNTESTED"
    env = dict(os.environ, TMPDIR=directory, TMP=directory, TEMP=directory)
    source = Path(directory) / "compiler.c"
    source.write_text(FRONTEND)
    cmd = dict(cwd=directory, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
               stderr=subprocess.DEVNULL, timeout=12)
    frontend, outcome = "unknown", "UNTESTED"
    try:
        result = subprocess.run([compiler, "-E", str(source)], **cmd)
        match = re.search(r"^FLEET_FRONTEND[ \t]+(GCC|Clang|Intel|CCE|NVHPC)"
                          r"(?:[ \t]+(\d+)[ \t]+(\d+)[ \t]+(\d+))?[ \t]*$",
                          result.stdout.decode("ascii", "replace"), re.M)
        if match and not result.returncode:
            frontend = match[1] + (" " + ".".join(match.groups()[1:]) if match[2] else "")
        if link:
            source.write_text(LINK)
            output = Path(directory) / "link-test"
            result = subprocess.run([compiler, str(source), "-o", str(output)], **cmd)
            # A wrapper may accept arguments but never create the executable.
            ok = (not result.returncode and output.is_file() and output.stat().st_size
                  and output.stat().st_mode & 0o111)
            outcome = "PASS" if ok else "FAIL"
    except (OSError, subprocess.TimeoutExpired):
        pass
    return frontend, outcome


def main():
    from_stack = runpy.run_path(str(Path(__file__).with_name("stack.py")))
    profile = inventory(os.environ, sys.stdin.read())
    profile["suite"], profile["module"] = from_stack["modules"](os.environ)
    print("CPE release={cpe}  craype={craype}  Cray MPICH={cray-mpich}  PrgEnv={suite}".format(**profile))
    print("Loaded compiler modules  gcc-native={gcc-native}  gcc={gcc}".format(**profile))
    profile["selection"] = "FLEET_GCC" if os.environ.get("FLEET_GCC") else "PATH"
    profile["minimum"] = os.environ.get("FLEET_GCC_MIN") or "none"
    if os.environ.get("FLEET_GCC_MIN") and not re.fullmatch(r"[0-9]{1,4}(?:\.[0-9]{1,4}){0,2}", profile["minimum"]):
        profile["minimum"] = "invalid"
    print("Apptainer GCC selection={}  configured minimum={}".format(profile["selection"], profile["minimum"]))
    for name, versions_found in profile["visible"].items():
        if versions_found:
            print("Visible {} modules: {}".format(name, " ".join(versions_found)))
    deferred = os.environ.get("FLEET_MPI_MODE") == "defer"
    scratch = os.environ.get("BUILD_TMPDIR") or str(Path(sys.argv[1]).resolve().parent)
    cache = {}
    for key, name in (("base", "/usr/bin/gcc"), ("path", "gcc"),
                      ("selected", os.environ.get("FLEET_GCC") or "gcc"),
                      ("cc", "cc"), ("mpicc", os.environ.get("MPICC") or "mpicc")):
        binary = shutil.which(name)
        if binary:
            binary = os.path.abspath(binary)
        wrapper = key in ("cc", "mpicc")
        link = wrapper and not deferred
        # Different wrapper names may resolve to one symlink target but
        # dispatch differently by argv[0]. Cache only identical invocations.
        if (binary, link) not in cache:
            try:
                with tempfile.TemporaryDirectory(dir=scratch) as directory:
                    cache[binary, link] = probe(binary, directory, link)
            except OSError:
                cache[binary, link] = ("unknown" if binary else "absent", "UNTESTED")
        version, status = cache[binary, link]
        profile[key] = version
        extra = ""
        if wrapper:
            profile[key + "_link"] = status
            extra = "  MPI header+link=" + status
        print("{}  {}  {}{}".format(key, binary or "absent", version, extra))
    if profile["path"].startswith("GCC ") and profile["cc"].startswith("GCC ") and profile["path"] != profile["cc"]:
        print("The GNU compiler behind cc differs from gcc on PATH.")
    if deferred:
        print("MPI link checks deferred. Only compiler preprocessing was requested.")
    else:
        print("MPI link checks do not run MPI or establish vendor support.")
    Path(sys.argv[1]).write_text(json.dumps(profile, sort_keys=True))


if __name__ == "__main__":
    main()
