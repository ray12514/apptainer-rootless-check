"""Add a local CPython runtime to a throwaway, private test rootfs."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import sysconfig


def main():
    if sys.version_info < (3, 10) or sys.implementation.name != "cpython":
        raise SystemExit("Use CPython 3.10+ or an approved Python SIF.")
    root = Path(sys.argv[1])
    interpreter = Path(sys.executable).resolve()
    shutil.copy2(interpreter, root / "usr/bin/python3")
    libs = {Path(sysconfig.get_path(p)) for p in ("stdlib", "platstdlib")}
    exclude = shutil.ignore_patterns("site-packages", "dist-packages", "__pycache__",
                                     "test", "tests", "ensurepip", "idlelib", "sitecustomize.py")
    binaries = [interpreter]
    for library in sorted(libs):
        if not library.is_dir():
            continue
        target = root / "usr" / library.parent.name / library.name
        shutil.copytree(library, target, ignore=exclude, symlinks=True, dirs_exist_ok=True)
        binaries.extend(sorted((library / "lib-dynload").glob("*.so")))
    # Only run ldd on the selected, trusted interpreter and its own extensions.
    deps = subprocess.check_output(["ldd", *map(str, binaries)], text=True,
                                   env=dict(os.environ, LC_ALL="C"))
    for line in deps.splitlines():
        if "=> not found" in line:
            raise SystemExit("Missing Python dependency " + line)
        name = line.split("=>")[-1].strip().split(" (0x")[0].strip()
        if not name.startswith("/") or name.endswith(":"):
            continue
        path = Path(name)
        if not path.is_file():
            raise SystemExit("Unresolved library " + name)
        target = root / path.relative_to("/")
        target.parent.mkdir(parents=True, exist_ok=True)
        if not target.exists():
            shutil.copy2(path, target)
    print("Packed", interpreter, sys.version.split()[0])


if __name__ == "__main__":
    main()
