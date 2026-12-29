"""Run the recipe scriptlets offline with real pip and a synthetic mpi4py wheel."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
recipe = (ROOT / "examples/portable.def").read_text()
pins = dict(re.findall(r"^(PIP_WHEEL|PIP_SHA)=(\S+)$", (ROOT / "scripts/release.sh").read_text(), re.M))
assert recipe.startswith("Bootstrap: localimage\nFrom: {{ base }}\n")
assert pins["PIP_SHA"] in recipe and pins["PIP_WHEEL"] in recipe
assert "PYTHONPATH" not in recipe and "python3 -I -B -" in recipe
if sys.version_info < (3, 10):
    print("SKIP recipe execution requires Python 3.10+")
    sys.exit(0)
pip = ROOT / "dist" / pins["PIP_WHEEL"]
if not pip.is_file():
    # A clean checkout may lack dist. Exercise the same logic with bundled pip.
    try:
        import ensurepip
        pip = next((Path(ensurepip.__file__).parent / "_bundled").glob("pip-*.whl"))
    except (ImportError, StopIteration):
        print("SKIP stage the pinned pip wheel in dist to run this recipe test")
        sys.exit(0)
    recipe = recipe.replace(pins["PIP_WHEEL"], pip.name).replace(
        pins["PIP_SHA"], hashlib.sha256(pip.read_bytes()).hexdigest())


def script(body, ok=True):
    result = subprocess.run(["/bin/sh", "-ec", body], env=env, cwd=str(root),
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    assert (result.returncode == 0) == ok, result.stdout
    return result.stdout


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    env = dict(PATH=str(Path(sys.executable).parent) + os.pathsep + os.environ["PATH"],
               HOME=str(root), PYTHONPATH=str(root))
    (root / "mpi4py.py").write_text("raise SystemExit('outside import')\n")
    wheels = root / "dist"
    wheels.mkdir()
    shutil.copyfile(pip, wheels / pip.name)
    mpi = wheels / "mpi4py-0.0.1-py3-none-any.whl"
    with zipfile.ZipFile(str(mpi), "w") as whl:
        meta = "mpi4py-0.0.1.dist-info/"
        whl.writestr("mpi4py/__init__.py", "__version__ = 'fixture'\nclass rc: initialize = True\n")
        whl.writestr("mpi4py/MPI.py", "from . import rc\nassert not rc.initialize\n"
                     "def get_vendor(): return 'MPICH', (4, 0)\n")
        whl.writestr(meta + "METADATA", "Metadata-Version: 2.1\nName: mpi4py\nVersion: 0.0.1\n")
        whl.writestr(meta + "WHEEL", "Wheel-Version: 1.0\nRoot-Is-Purelib: true\nTag: py3-none-any\n")
        whl.writestr(meta + "RECORD", "".join(name + ",,\n" for name in whl.namelist() + [meta + "RECORD"]))
    # Redirect image paths into this isolated tree and simulate %files.
    data = recipe.replace("/opt/", str(root) + "/opt/").replace("/proof", str(root) + "/proof")
    data = data.replace("{{ wheels }}", str(wheels)).replace("{{ mpi4py_wheel }}", mpi.name)
    files, rest = data.split("%files\n")[1].split("%post\n")
    for line in files.strip().splitlines():
        source, dest = map(Path, line.split())
        assert source.parent == wheels and dest.parent == root / "opt/portable-wheels"
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest)
    post, rest = rest.split("%environment\n")
    setup, test = rest.split("%test\n")
    pin = hashlib.sha256(mpi.read_bytes()).hexdigest()
    assert "Unexpected wheel digest" in script(post.replace("{{ mpi4py_sha256 }}", "0" * 64), False)
    shutil.rmtree(root / "opt/portable-python")
    staged = root / "opt/portable-wheels" / pip.name
    staged.write_bytes(b"wrong")
    assert "Unexpected wheel digest" in script(post.replace("{{ mpi4py_sha256 }}", pin), False)
    shutil.rmtree(root / "opt/portable-python")
    shutil.copyfile(pip, staged)
    script(post.replace("{{ mpi4py_sha256 }}", pin))
    assert (root / "proof/portable_mpi.py").is_file()
    assert "mpi4py fixture MPICH" in script(setup + test)
    print("PASS offline wheel checks and isolated import with synthetic MPI")
