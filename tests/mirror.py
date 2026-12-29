"""Exercise the in-SIF mirror path with no real TLS, network or installation."""
from contextlib import redirect_stderr, redirect_stdout
import hashlib
import importlib.util
import io
from pathlib import Path
import re
import ssl
import sys
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("mirror", str(ROOT / "discovery/mirror.py"))
mirror = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mirror)
name = re.search(r"^IDNA_WHEEL=(.+)$", (ROOT / "scripts/release.sh").read_text(), re.M)[1]
host = "internal.invalid"
url = "https://{}:8443/wheels/{}".format(host, name)
body = b"local fixture"
marker = "Verified HTTPS download from site mirror"


def check(endpoint=url, accept=False):
    connect.reset_mock()
    install.reset_mock()
    output = io.StringIO()
    with patch.object(sys, "stdin", io.TextIOWrapper(io.BytesIO(endpoint.encode()))), \
            redirect_stdout(output), redirect_stderr(output):
        try:
            mirror.main()
        except SystemExit as ex:
            assert not accept and ex.code
            print(ex)
        else:
            assert accept
    assert host not in output.getvalue()
    if accept:
        assert output.getvalue().strip() == marker and wheel.read_bytes() == body
        install.assert_called_once_with(sys.executable, [sys.executable, "-I", "-S", "/proof/python_check.py", "python"])
        wheel.unlink()
    else:
        assert marker not in output.getvalue() and not wheel.exists()
        install.assert_not_called()


def lock(blob):
    (base / "lock").write_text("pip.whl\nhttps://example.invalid/{}\n{}\n".format(name, hashlib.sha256(blob).hexdigest()))


with tempfile.TemporaryDirectory() as tmp, patch.object(mirror, "Path") as path, \
        patch("ssl.create_default_context") as context, patch("http.client.HTTPSConnection") as connect, \
        patch("os.execv") as install, patch("socket.create_connection", side_effect=AssertionError("no network")):
    base = path.return_value = Path(tmp)
    wheel = base / name
    lock(body)
    ctx = context.return_value
    ctx.check_hostname, ctx.verify_mode = True, ssl.CERT_REQUIRED
    ctx.cert_store_stats.return_value = {"x509_ca": 3}
    response = connect.return_value.getresponse.return_value
    response.status, response.read.return_value = 200, body
    check(accept=True)
    context.assert_called_once_with(cafile=str(base / "ca.pem"))
    connect.assert_called_once_with(host, 8443, context=ctx, timeout=25)
    connect.return_value.request.assert_called_once_with("GET", "/wheels/" + name)
    response.read.assert_called_once_with(2_000_001)
    connect.return_value.close.assert_called_once_with()

    for bad in (url.replace("https:", "http:"), url + "?", url + "#fragment", url + "?token=x",
                url.replace(host, "user:secret@" + host), url.replace(host, "@" + host),
                url.replace("8443", "65536"), url.replace(name, "other.whl"), url.replace("/wheels/", "/../"),
                url + "\n", url + "\t", url.replace(host, host + " " * 4096)):
        check(bad)
        connect.assert_not_called()
    ctx.check_hostname = False
    check()
    connect.assert_not_called()
    ctx.check_hostname, ctx.verify_mode = True, ssl.CERT_NONE
    check()
    connect.assert_not_called()
    ctx.verify_mode = ssl.CERT_REQUIRED
    for response.status in (301, 302, 307, 308, 401, 206):
        check()
        connect.return_value.request.assert_called_once()
        response.read.assert_not_called()
    response.status = 200
    response.read.return_value = b"tampered"
    check()
    response.read.return_value = b"x" * 2_000_001
    lock(response.read.return_value)
    check()
    connect.side_effect = ssl.SSLError(host)
    check()
    connect.side_effect = OSError(host)
    check()
print("PASS mirror TLS, URL, size, digest, privacy and offline installer dispatch")
