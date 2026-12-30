"""Exercise the offline print report with synthetic records only."""
from html.parser import HTMLParser
import json
from pathlib import Path
import runpy
import shutil
import tempfile


class Page(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.ids, self.links, self.tables = set(), set(), 0
        self.feed(text)
        self.close()
        assert self.links <= self.ids and self.tables > 5

    def handle_starttag(self, tag, attrs):
        attr = dict(attrs)
        assert tag not in ("script", "iframe", "img", "link", "object", "base")
        assert "src" not in attr and not any(k.startswith("on") for k in attr)
        if "href" in attr:
            assert attr["href"].startswith("#")
            self.links.add(attr["href"][1:])
        if "id" in attr:
            self.ids.add(attr["id"])
        if tag == "table":
            self.tables += 1


def add(row):
    sha = kit["digest"](row)
    dest = out / (sha + ".json")
    dest.write_text(json.dumps(dict(row, record_sha256=sha)))
    return sha


def generate():
    kit["main"](["report"])
    path = out / "REPORT.html"
    assert path.stat().st_mode & 0o777 == 0o600
    text = path.read_text()
    Page(text)
    assert "@media print" in text and "https://" not in text and "REPORT.md" not in text
    return text


with tempfile.TemporaryDirectory() as tmp:
    tree = Path(tmp) / "discovery"
    tree.mkdir()
    for name in ("fleet.py", "brief.py"):
        shutil.copyfile(Path(__file__).resolve().parents[1] / "discovery" / name, tree / name)
    kit = runpy.run_path(str(tree / "fleet.py"))
    view = runpy.run_path(str(tree / "brief.py"))
    assert view["inline"]("<script>&") == "&lt;script&gt;&amp;"
    out = kit["OUT"]
    out.mkdir(mode=0o700)
    lane = dict(version="1.6.1", sha256="1" * 64, rpm_sha256="2" * 64, reason="ok", result="PASS",
                go="go1.26.10", provider="go-native", overlay="default")
    img = dict(kind="plain", sha256="3" * 64, rpm=lane, build=lane, system=lane)
    for name in ("alpha", "beta"):
        baseline = dict(schema=kit["SCHEMA"], site=name, utc="2026-03-12T10:00:00Z", os="sles 15.7",
                        host_fips="1", arch="x86_64", method="run", source_sha256=None, images=[img],
                        notes=['<img src="x" onerror="bad()">'])
        parent = add(baseline)
        for stage in ("python", "one", "two"):
            app = dict(schema=kit["APPLICATION"], site=name, parent_sha256=parent, result="PASS",
                       role="rpm", stage=stage, utc="2026-03-13T10:00:00Z", overlay="default",
                       mpi_target="cray", hash_fips="0", tls_fips="unknown", sha256_test="PASS",
                       tls_context="PASS", image_go="PASS", openssl="3.5.10",
                       cli_sha256=lane["sha256"], sif_sha256="4" * 64, test_sha256="5" * 64,
                       host_fips="1", ca_sha256="6" * 64, nodes=2 if stage == "two" else 1,
                       ranks=0 if stage == "python" else 2, sum=0 if stage == "python" else 3)
            if stage != "python":
                app.update(collective="PASS", launcher="slurm-cray_shasta",
                           rank_stack=[[rank, "cray-mpich", "host", "host", "7"*64, "8"*64, "gnu", "abi"]
                                       for rank in ("0", "1")])
            add(app)
    page = generate()
    assert "Cross-site evidence on 2 of 2 sites" in page and "2026-03-12" in page
    assert "alpha" in page and "beta" in page and "4" * 64 in page and "3" * 64 in page
    assert "UNTESTED" in page and "sles 15.7" in page and "1.6.1 PASS" in page
    assert "on 2 of 2 listed sites" in (out / "SUMMARY.md").read_text()
    assert "Application attempts" in (out / "REPORT.md").read_text()
    assert "matched both ranks in 4 of 4" in page and "at least one off in 6" in page
    for field in ("Which MPI actually ran", "Runtime libraries by compute rank", "libfabric mapped",
                  "slurm-cray_shasta", "cray-mpich", "7"*64, "8"*64, "Hash FIPS", "TLS FIPS", "3.5.10"):
        assert field in page, field
    add(dict(app, utc="2026-03-14T10:00:00Z", result="FAIL", nodes=0, ranks=0, sum=0, reason="rank missing"))
    page = generate()
    assert "Cross-site testing remains open" in page and "rank missing" in page
    (out / "gather-status.tsv").write_text("header\nnow\tbeta\tTIMEOUT\t0\t0\t0\t-\n")
    page = generate()
    assert "Historical only" in page and "TIMEOUT" in page and "1 of 2 sites" in page
    assert "Cross-site evidence on" not in page
    (out / (parent + ".json")).write_text('{"record_sha256":"tampered"}')
    try:
        generate()
    except ValueError:
        assert (out / "REPORT.html").read_text() == page
    else:
        raise AssertionError("Accepted damaged receipt")
print("PASS printable report, local navigation, output permissions, stale evidence and failure precedence")
