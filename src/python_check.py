"""Run inside the SIF. Network access is opt-in and requires TLS verification."""
import hashlib
import os
from pathlib import Path
import ssl
import subprocess
import sys
import urllib.request


def main():
    base = Path("/proof")
    cert = str(base / "ca.pem")
    pip, url, expected = (base / "lock").read_text().splitlines()
    wheel = base / url.rsplit("/", 1)[1]
    target = base / "packages"
    os.environ.update(SSL_CERT_FILE=cert, REQUESTS_CA_BUNDLE=cert, PIP_CERT=cert,
                      PIP_CONFIG_FILE=os.devnull, PYTHONNOUSERSITE="1")
    ctx = ssl.create_default_context(cafile=cert)
    count = ctx.cert_store_stats()["x509_ca"]
    if not count or not ctx.check_hostname or ctx.verify_mode != ssl.CERT_REQUIRED:
        raise SystemExit("No usable CA trust store or TLS verification unavailable.")
    print(f"python={sys.version.split()[0]} ssl={ssl.OPENSSL_VERSION} trusted_ca_count={count}", flush=True)
    if sys.argv[1] == "python-online":
        # Refuse redirects. One fixed HTTPS artifact, no additional package index.
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, *args):
                return None

        opener = urllib.request.build_opener(NoRedirect, urllib.request.HTTPSHandler(context=ctx))
        with opener.open(url, timeout=25) as response:
            wheel.write_bytes(response.read(2_000_000))
        print("Verified HTTPS download from files.pythonhosted.org", flush=True)
    else:
        print("Using staged wheel offline. HTTPS untested.", flush=True)
    if hashlib.sha256(wheel.read_bytes()).hexdigest() != expected:
        raise SystemExit("Python wheel digest mismatch")
    # Bootstrap pip from its verified wheel without changing the interpreter.
    subprocess.run([sys.executable, "-I", "-S", "-c",
                    "import runpy,sys; sys.path.insert(0,sys.argv.pop(1)); runpy.run_module('pip',run_name='__main__')",
                    str(base / pip), "--isolated", "--disable-pip-version-check", "--no-cache-dir",
                    "install", "--no-index", "--no-deps", "--only-binary=:all:", "--target",
                    str(target), str(wheel)], check=True)
    sys.path.insert(0, str(target))
    import idna
    if not Path(idna.__file__).resolve().is_relative_to(target) or idna.encode("bücher.example") != b"xn--bcher-kva.example":
        raise SystemExit("Fresh package import or functional check failed.")
    print(f"idna={idna.__version__} import={idna.__file__} uid={os.getuid()}")


if __name__ == "__main__":
    main()
