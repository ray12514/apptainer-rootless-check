"""Fetch the kit's pinned wheel inside the SIF, then run its offline check."""
import hashlib
import http.client
import os
from pathlib import Path
import re
import ssl
import sys
from urllib.parse import urlsplit


def download(base, endpoint):
    # The kit generates this lock from scripts/release.sh before each launch.
    _, public_url, expected = (base / "lock").read_text(encoding="ascii").splitlines()
    name = public_url.rsplit("/", 1)[-1]
    if not re.fullmatch(r"idna-[0-9.]+-py3-none-any\.whl", name) or not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise SystemExit("Invalid staged IDNA lock.")
    # Check raw input before urlsplit can remove whitespace or empty query markers.
    allowed = r"https://(?:[A-Za-z0-9.-]+|\[[A-Fa-f0-9:.]+\])(?::[0-9]{1,5})?/(?:[A-Za-z0-9._+~-]+/)*"
    if not re.fullmatch(allowed + re.escape(name), endpoint):
        raise SystemExit("Expected the exact IDNA wheel over HTTPS without credentials, query or fragment.")
    url = urlsplit(endpoint)
    if not url.hostname or url.port == 0 or any(segment in (".", "..") for segment in url.path.split("/")):
        raise SystemExit("Invalid mirror address.")
    context = ssl.create_default_context(cafile=str(base / "ca.pem"))
    if not context.check_hostname or context.verify_mode != ssl.CERT_REQUIRED or not context.cert_store_stats()["x509_ca"]:
        raise SystemExit("No usable CA trust store or TLS verification unavailable.")
    # A single direct GET. HTTPSConnection does not follow redirects or use an
    # authentication handler. Never put the configured URL in an exception.
    conn = http.client.HTTPSConnection(url.hostname, url.port, context=context, timeout=25)
    try:
        conn.request("GET", url.path)
        response = conn.getresponse()
        if response.status != 200:
            raise SystemExit("Mirror did not return HTTP 200. Redirects are disabled.")
        body = response.read(2_000_001)
    finally:
        conn.close()
    if len(body) > 2_000_000 or hashlib.sha256(body).hexdigest() != expected:
        raise SystemExit("Mirror wheel size or SHA-256 mismatch.")
    with (base / name).open("xb") as out:
        out.write(body)
    print("Verified HTTPS download from site mirror", flush=True)


def main():
    try:
        raw = sys.stdin.buffer.read(4097)
        if len(raw) > 4096:
            raise SystemExit("Mirror URL too long.")
        download(Path("/proof"), raw.decode("ascii"))
    except ssl.SSLError:
        raise SystemExit("Mirror TLS verification failed. Check the site CA bundle.") from None
    except (OSError, ValueError, http.client.HTTPException):
        raise SystemExit("Mirror request failed. Check the URL, CA bundle and network access.") from None
    os.execv(sys.executable, [sys.executable, "-I", "-S", "/proof/python_check.py", "python"])


if __name__ == "__main__":
    main()
