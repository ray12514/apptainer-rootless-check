"""Diagnostic-only Python crypto checks, without network or provider changes."""
import contextlib
import ctypes
import io
import os
from pathlib import Path
import re
import runpy
import socket
import ssl
import sys
import tempfile
from types import SimpleNamespace
from unittest.mock import Mock, patch

SCRIPT = str(Path(__file__).resolve().parents[1] / "discovery/fips_probe.py")
probe = runpy.run_path(SCRIPT)
measure = probe["measure"]
query = probe["ssl_default"]

# A real measurement in the same process must not terminate its caller, use
# arguments, contact the network, or emit raw platform configuration.
out = io.StringIO()
with patch.object(sys, "argv", [SCRIPT, "two", "private-host", "1001"]), contextlib.redirect_stdout(out), \
        patch.object(socket, "socket", side_effect=AssertionError("network")):
    runpy.run_path(SCRIPT, run_name="__main__")
assert re.fullmatch(r"PYTHON_FIPS openssl=(?:[0-9]+\.[0-9]+\.[0-9]+|unknown) enabled=(?:0|1|unknown) "
                    r"sha256=PASS tls=PASS ca=(?:SKIP|PASS|FAIL) hashlib_fips=(?:0|1|unknown)\n", out.getvalue()), out.getvalue()
print(out.getvalue(), end="")

# The only allowable native handle is the one for the already loaded _ssl.
path = "/fixture/_ssl.so"
backend = SimpleNamespace(_ssl=SimpleNamespace(__file__=path), OPENSSL_VERSION="OpenSSL 3.5.10 fixture",
                          OPENSSL_VERSION_NUMBER=0x305000A0)
lib = Mock()
lib.OpenSSL_version_num.return_value = backend.OPENSSL_VERSION_NUMBER
native = lib.EVP_default_properties_is_fips_enabled
with patch.object(os, "RTLD_NOLOAD", 4, create=True), patch.object(ctypes, "CDLL", return_value=lib) as loader:
    for result, expected in ((1, "1"), (0, "0"), (-1, "unknown")):
        native.return_value = result
        assert query(backend) == expected
        loader.assert_called_once_with(path, mode=4 | os.RTLD_LOCAL)
        native.assert_called_once_with(None)
        assert native.argtypes == [ctypes.c_void_p] and native.restype == ctypes.c_int
        assert lib.OpenSSL_version_num.restype == ctypes.c_ulong
        loader.reset_mock()
    lib.OpenSSL_version_num.return_value += 1
    assert query(backend) == "unknown"
    native.assert_not_called()
    loader.side_effect = OSError("private path")
    assert query(backend) == "unknown"
    loader.reset_mock()
    with patch.object(os, "RTLD_NOLOAD", 0):
        assert query(backend) == "unknown"
    with patch.object(backend, "OPENSSL_VERSION", "OpenSSL 1.1.1w"):
        assert query(backend) == "unknown"
    del backend._ssl.__file__
    assert query(backend) == "unknown"
    loader.assert_not_called()

with tempfile.TemporaryDirectory() as temp:
    bundle = Path(temp) / "ca.pem"
    with patch.dict(measure.__globals__, CA_FILE=str(bundle)):
        assert measure()["ca"] == "SKIP"
        bundle.write_text("not a trust anchor")
        assert measure()["ca"] == "FAIL"
        with patch.object(ssl, "SSLContext") as make:
            context = make.return_value
            context.verify_mode = ssl.CERT_REQUIRED
            context.check_hostname = True
            context.minimum_version = ssl.TLSVersion.TLSv1_2
            context.cert_store_stats.return_value = {"x509_ca": 1}
            row = measure()
            assert row["ca"] == row["tls"] == "PASS"
            context.load_verify_locations.assert_called_once_with(cafile=str(bundle))
            context.check_hostname = False
            context.cert_store_stats.return_value = {"x509_ca": 0}
            row = measure()
            assert row["ca"] == row["tls"] == "FAIL"
        with patch("hashlib.sha256", side_effect=ValueError("private failure")), \
                patch.dict(sys.modules, {"_hashlib": None}):
            row = measure()
            assert row["sha256"] == "FAIL" and row["hashlib_fips"] == "unknown"

print("PASS Python FIPS defaults, isolated TLS context and CA diagnostics")
