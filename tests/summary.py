"""Synthetic reports for unchanged applications across independent sites."""
import json
from pathlib import Path
import runpy
import shutil
import tempfile


def site(alias, system):
    lane = dict(sha256="b" * 64, rpm_sha256="e" * 64, version="1.6.1", go="go1.27.4",
                provider="redhat-native-auto", result="PASS", overlay="default", reason="verified")
    img = dict(kind="plain", sha256="a" * 64, system=lane, rpm=lane, build=lane,
               original=dict(lane, result="FAIL", reason="Required OpenSSL backend unavailable"))
    return dict(schema=kit["SCHEMA"], site=alias, os=system, arch="x86_64", host_fips="1",
                utc="2026-03-01T01:00:00Z", method="collect", source_sha256=None, images=[img])


def attempt(baseline, stage):
    mpi = stage in ("one", "two")
    return dict(schema=kit["APPLICATION"], site=baseline["site"], stage=stage, role="rpm",
                utc="2026-03-02T01:00:00Z", parent_sha256=kit["digest"](baseline), result="PASS",
                sif_sha256="d" * 64, cli_sha256="b" * 64, test_sha256="c" * 64,
                host_fips="1", overlay="default", nodes=2 if stage == "two" else 1,
                ranks=2 if mpi else 0, sum=3 if mpi else 0, ca_sha256="f" * 64)


def reject(row):
    try:
        kit["validate"](row)
    except (ValueError, KeyError):
        return
    raise AssertionError(row)


with tempfile.TemporaryDirectory() as temp:
    tree = Path(temp) / "discovery"
    tree.mkdir()
    shutil.copyfile(Path(__file__).resolve().parents[1] / "discovery/fleet.py", tree / "fleet.py")
    kit = runpy.run_path(str(tree / "fleet.py"))
    out = kit["OUT"]
    out.mkdir(mode=0o700)
    a, b = site("alpha", "rhel 9.6"), site("beta", "sles 15.7")
    trials = [attempt(base, stage) for base in (a, b) for stage in ("python", "one", "two")]
    for n, r in enumerate([a, b] + trials):
        (out / (str(n) + ".json")).write_text(json.dumps(dict(r, record_sha256=kit["digest"](r))))
    kit["main"](["report"])
    summary, report = (out / "SUMMARY.md").read_text(), (out / "REPORT.md").read_text()
    assert "on 2 of 2 listed sites" in summary and "UNTESTED" in summary
    assert "openssl" in summary.lower() and "native Go cryptography" in summary
    assert "rebuilt runtime" in summary and "Original build FAIL" in report and "d" * 64 in report
    assert "sles 15.7" in summary and "1.6.1 PASS" in summary
    for change in (dict(sif_sha256="e" * 64), dict(test_sha256="e" * 64), dict(role="system"),
                   dict(overlay="driver"), dict(parent_sha256="c" * 64), dict(cli_sha256="f" * 64),
                   dict(site="alpha"), dict(utc="2025-12-29T00:00:00Z")):
        brief, _ = kit["summarize"]([a, b], trials[:-1] + [dict(trials[-1], **change)])
        assert "remains unproven" in brief, change
    failed = dict(trials[-1], result="FAIL", ranks=0, sum=0, nodes=0)
    for when in (failed["utc"], "2026-03-03T01:00:00Z"):
        assert "remains unproven" in kit["summarize"]([a, b], trials + [dict(failed, utc=when)])[0]
    assert "Older baseline" in kit["summarize"]([a, b, dict(b, measured_utc="2026-03-04T00:00:00Z")], trials)[1]
    assert "UTC tie" in kit["summarize"]([a, b, dict(b, os="other")], trials)[0]
    richer = dict(a, source_sha256="a" * 64, kit="old")
    assert kit["latest"]([a, richer]) is richer
    assert kit["latest"]([richer, dict(richer, source_sha256="f" * 64)]) is None
    reject(dict(trials[0], ca_sha256=""))
    for change in (dict(host_fips="0"), dict(nodes=1), dict(ranks=1), dict(sum=0)):
        reject(dict(trials[-1], **change))
    (out / "gather-status.tsv").write_text("header\nnow\tbeta\tTIMEOUT\t0\t0\t0\t-\n")
    brief, detail = kit["summarize"]([a, b], trials)
    assert "Historical only" in brief and "remains unproven" in brief and "TIMEOUT" in detail
print("PASS summary and evidence, changed workload, newer failure, ties and failed collection")
