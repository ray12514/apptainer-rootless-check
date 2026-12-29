"""Offline regression checks for the site summary. Run with python3 -I -S tests/status.py."""
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


STATUS = Path(__file__).resolve().parents[1] / "src" / "status.py"
PRIMARY, OTHER = "a" * 64, "b" * 64
SELECTED = "selected_sif_sha256=" + PRIMARY


class StatusTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name).resolve()
        self.logs = self.work / "logs"
        self.logs.mkdir()
        self.installed = self.manifest("installation", "install/bin/apptainer")
        self.system = self.manifest("system", "system-cli")
        self.mpi = self.manifest("mpi", "mpi/proof")
        self.sequence = 0

    def manifest(self, name, filename):
        record = "{}  {}\n".format(OTHER, self.work / filename)
        (self.work / (name + ".sha256")).write_text(record)
        return hashlib.sha256(record.encode()).hexdigest()

    def log(self, stage, body, host="alpha", job="42", mode="1", result="PASS", second=None, **inputs):
        self.sequence += 1
        when = self.sequence if second is None else second
        header = ("stage={} host={} uid=1001 utc=2026-01-01T00:00:{:02d}Z\n"
                  "slurm_job={} pbs_job=none\n").format(stage, host, when, job)
        if mode is not None:
            header += ("evidence_v=1 compare_system={} installation_sha256={} "
                       "reference_sha256={} mpi_sha256={}\n").format(
                mode, inputs.get("install", self.installed), inputs.get("reference", self.system),
                inputs.get("mpi", self.mpi))
        (self.logs / str(self.sequence)).write_text(header + body + "\n" + result + " " + stage + "\n")

    def report(self, mode="1", **env):
        output = subprocess.check_output(
            [sys.executable, "-I", "-S", str(STATUS), str(self.work), str(self.work / "proof.sif"), PRIMARY, mode],
            env=env, universal_newlines=True)
        brief = Path(output.split("Private review draft ")[1].strip()).read_text()
        return output, brief

    def test_identifies_current_and_replaced_manifests(self):
        for stage, name, key in (("build", "installation", "install"), ("verify", "system", "reference"),
                                 ("mpi-build", "mpi", "mpi")):
            self.log(stage, (self.work / (name + ".sha256")).read_text(), **{key: "none"})
        self.log("login", SELECTED, reference=PRIMARY)
        self.log("hello", SELECTED, install=PRIMARY)
        self.log("test-1", SELECTED + "\n" + (self.work / "mpi.sha256").read_text(), mpi="none")
        self.log("test-2", SELECTED, mpi=PRIMARY)
        summary, brief = self.report()
        for stage in ("build", "verify", "mpi-build", "test-1"):
            self.assertIn("| {} | PASS |".format(stage), summary)
        self.assertIn("Paired login check | CHECK REFERENCE", brief)
        self.assertIn("Image greeting | CHECK INSTALLATION", brief)
        self.assertIn("Paired two-node MPI | CHECK MPI", brief)
        self.assertNotIn("Login passed", summary)

    def test_latest_by_start_and_separate_hosts(self):
        self.log("host", "", host="beta", result="FAIL")
        self.log("host", "", second=25)
        self.log("host", "", result="FAIL", second=5)
        self.log("fips", "host_fips=unknown require_host_fips=0")
        self.log("version", "")
        summary, brief = self.report()
        self.assertIn("Other host to review  host on beta", summary)
        self.assertIn("Runtime prerequisites | PASS | alpha | 2026-01-01T00:00:25Z | 1001 | unrecorded | 42/none", brief)
        self.assertIn("Go provider probe | LAB ONLY", brief)
        self.assertIn("Installation audit | PASS", brief)

    def test_nested_stages_and_mixed_inputs(self):
        self.log("test", SELECTED + "\nSIF SHA-256 " + OTHER)
        self.log("mpi-2", SELECTED + "\nstage=rank-2 host=beta uid=1001 utc=02\nslurm_job=43 pbs_job=none")
        self.log("hello", PRIMARY + "  /tmp/unrelated.sif")
        self.log("feature", "System UNTESTED and user build 1.6.1", mode="0")
        self.log("matrix", "| rocky | UNTESTED | PASS | Standalone |", mode=None)
        self.log("login", SELECTED + "\nsystem runtime\n    inside_image_fips_probe=passed\n"
                 "    inside_image_fips_probe=passed\nuser runtime\n", mode=None)
        summary, brief = self.report()
        self.assertIn("test | MIXED IMAGES", summary)
        self.assertIn("mpi-2 | MIXED JOBS | alpha", summary)
        self.assertIn("hello | UNVERIFIED IMAGE", summary)
        self.assertIn("Data SIF feature | STANDALONE ONLY", brief)
        self.assertIn("Distribution images | STANDALONE ONLY", brief)
        self.assertIn("Paired login check | PASS", brief)
        self.assertNotIn("Both login runs recorded", summary)
        self.assertNotIn("Login passed", self.report(mode="0")[0])

    def test_separate_python_and_primary_digests(self):
        image = self.work / "python.sif"
        manifest = self.work / "python.sha256"
        image.write_bytes(b"python")
        digest = hashlib.sha256(image.read_bytes()).hexdigest()
        manifest.write_text("{}  {}\n".format(digest, image))
        self.log("image", PRIMARY + "  /tmp/proof.sif")
        self.log("python-image", "{}  {}".format(digest, image))
        self.log("python", "selected_sif_sha256=" + digest)
        self.log("python-online", SELECTED)
        self.log("rpm-test", "selected_sif_sha256=" + OTHER)
        _, brief = self.report(PYTHON_IMAGE=str(image), PYTHON_MANIFEST=str(manifest))
        self.assertIn("Local SIF assembly | PASS", brief)
        self.assertIn("Python SIF assembly | PASS", brief)
        self.assertIn("Python install | PASS", brief)
        self.assertIn("Python HTTPS | UNTESTED", brief)
        self.assertIn("Installed RPM execution | CHECK RPM IMAGE", brief)
        image.write_bytes(b"replaced")
        _, brief = self.report(PYTHON_IMAGE=str(image), PYTHON_MANIFEST=str(manifest))
        self.assertIn("Python install | CHECK PYTHON IMAGE", brief)

    def test_conflicting_executable_records(self):
        self.log("build", PRIMARY + "  " + str(self.work / "install/bin/apptainer"), mode=None)
        self.log("mpi-1", SELECTED + "\nevidence_v=1 compare_system=1 installation_sha256=" + OTHER)
        self.log("rpm-fips-installed", "package_cli=installed path=/a sha256=" + PRIMARY)
        self.log("rpm-test", SELECTED + "\npackage_cli=installed path=/b sha256=" + OTHER)
        self.log("login", SELECTED + "\nsystem runtime\n\n    inside_image_fips_probe=passed\n"
                 "\nuser runtime\n\n    inside_image_fips_probe=passed")
        summary, brief = self.report()
        self.assertIn("Private installation | CHECK INSTALLATION", brief)
        self.assertIn("mpi-1 | CHECK INSTALLATION", summary)
        self.assertIn("different CLI hashes", brief)
        self.assertIn("Both login runs recorded", summary)


if __name__ == "__main__":
    unittest.main()
