"""Observe Python's OpenSSL defaults in the workload process. No policy changes."""
import os
import re
import stat

CA_FILE = "/proof/ca.pem"
UNKNOWN = "unknown"


def flag(value):
    return "1" if value == 1 else "0" if value == 0 else UNKNOWN


def ssl_default(ssl):
    """Query only the loaded _ssl extension and its dependencies on OpenSSL 3."""
    try:
        path = getattr(ssl._ssl, "__file__", None)
        if (not path or not os.path.isabs(path) or not getattr(os, "RTLD_NOLOAD", 0)
                or not ssl.OPENSSL_VERSION.startswith("OpenSSL 3.")):
            return UNKNOWN
        import ctypes
        # Never open another libcrypto or use process-global symbol lookup.
        # A static interpreter with hidden OpenSSL symbols is inconclusive.
        handle = ctypes.CDLL(path, mode=os.RTLD_NOLOAD | os.RTLD_LOCAL)
        version = handle.OpenSSL_version_num
        version.argtypes = []
        version.restype = ctypes.c_ulong
        if version() != ssl.OPENSSL_VERSION_NUMBER:
            return UNKNOWN
        query = handle.EVP_default_properties_is_fips_enabled
        query.argtypes = [ctypes.c_void_p]
        query.restype = ctypes.c_int
        return flag(query(None))
    except (ImportError, OSError, AttributeError, ValueError):
        return UNKNOWN


def measure():
    # The hash backend may be distinct from the TLS backend. A known-answer
    # test and a configured FIPS default do not establish module validation.
    row = dict(openssl=UNKNOWN, enabled=UNKNOWN, sha256="FAIL", tls="FAIL",
               ca="FAIL", hashlib_fips=UNKNOWN)
    try:
        import hashlib
        if hashlib.sha256(b"abc").hexdigest() == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad":
            row["sha256"] = "PASS"
    except (ImportError, OSError, ValueError, RuntimeError):
        pass
    try:
        import _hashlib
        row["hashlib_fips"] = flag(_hashlib.get_fips_mode())
    except (ImportError, OSError, AttributeError, ValueError, RuntimeError):
        pass

    try:
        regular_ca = stat.S_ISREG(os.lstat(CA_FILE).st_mode)
    except FileNotFoundError:
        regular_ca = False
        row["ca"] = "SKIP"
    except OSError:
        regular_ca = False

    try:
        import ssl
    except (ImportError, OSError, ValueError, RuntimeError):
        return row
    match = re.match(r"OpenSSL ([0-9]{1,2}\.[0-9]{1,3}\.[0-9]{1,4})[a-z]*(?:[ +\-]|$)", ssl.OPENSSL_VERSION)
    if match:
        row["openssl"] = match[1]
    try:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        if (context.verify_mode == ssl.CERT_REQUIRED and context.check_hostname
                and context.minimum_version >= ssl.TLSVersion.TLSv1_2 and context.get_ciphers()):
            # Memory BIOs create the client object locally. No connection or handshake.
            context.wrap_bio(ssl.MemoryBIO(), ssl.MemoryBIO(), server_hostname="localhost")
            row["tls"] = "PASS"
        if regular_ca:
            context.load_verify_locations(cafile=CA_FILE)
            if context.cert_store_stats().get("x509_ca", 0) > 0:
                row["ca"] = "PASS"
    except (OSError, ValueError, AttributeError, RuntimeError):
        pass
    row["enabled"] = ssl_default(ssl)
    return row


if __name__ == "__main__":
    print("PYTHON_FIPS", *("{}={}".format(k, v) for k, v in measure().items()), flush=True)
