# Can a regular user run the site's Apptainer workloads?

**Private build failed only on the plain SIF with an OpenSSL error?** [NATIVE-BUILD.md → Rebuild and test both images](NATIVE-BUILD.md#rebuild-and-test-both-images) uses the same Red Hat Go 1.26 compiler and creates a second private Apptainer.

**Passed `./finish login`?** [RPM-DISCOVERY.md → Resume after a passing login](RPM-DISCOVERY.md#resume-after-a-passing-login) tests the prebuilt RPM beside the site and private copies before compute. It uses your existing image, saves a private site record and stops. [Test the RPM first on a fresh host](RPM-DISCOVERY.md#test-the-rpm-first-on-another-system) needs no prior build.

**Passed `./check login` only?** [FINISH.md → Resume on the login node](FINISH.md#1-resume-on-the-login-node) records the existing installation for comparison. For PBS use [the PBS job sequence](FLEET.md#automated-compute-checks).

**First visit to a system? Open [SURVEY.md → Copy this block](SURVEY.md#copy-this-block).** Copy the one Bash block and paste it on the login node. It records what is installed, what the application team can supply and which host changes need site authority. Repeat unchanged in a compute allocation. No prior checkout or setup needed.

**Deciding whether to upgrade?** See [UPGRADE.md — 1.3.6 through 1.6.1](UPGRADE.md) for capabilities and actual test results, and [PATCHES.md — security coverage and backports](PATCHES.md) for package-specific checks.

**You can compile and install Apptainer into your own directory without an existing Apptainer.** A system copy is used for comparisons. The ability to execute containers depends on host policy and helpers.

- [HISTORY.md — older systems, Go requirements by release and the FIPS incidents](HISTORY.md)
- [RPM-FIPS.md — inspect the installed or proposed package offline](RPM-FIPS.md)
- [FLEET.md — prerequisites, first installation and who needs privileges](FLEET.md#what-requires-privileges)
- [After a passing login — current results and automated compute jobs](FLEET.md#after-a-passing-login)
- [ASSESS.md — which login, build and compute hosts are candidates](ASSESS.md)
- [PACKAGES.md — compare installed and available RHEL or SUSE versions](PACKAGES.md)
- [RESEARCH.md — Cray and other MPI profiles, Python bases, LAMMPS and fabric checks](RESEARCH.md)
- [Rocky Linux, AlmaLinux, Ubuntu and Python builds](FLEET.md#typical-images-and-python)
- [ADMIN.md — evaluate and test an RPM](ADMIN.md)

**[Ready to build → START-HERE.md](START-HERE.md)**. SSH into your Linux host and paste this block into Bash in a writable project directory. The first command gets the scripts from this public repo. The last command downloads and verifies [Apptainer 1.6.1](https://github.com/apptainer/apptainer/releases/tag/v1.6.1) from the upstream GitHub release.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
./check fetch
```

When you see `Verified`, **[continue at step 2](START-HERE.md#2-load-your-site-environment)** to check your host and build as a regular user. Stop after image creation or run `./check login` to compare both installations on the same host with the same SIF. Save compute testing for later.

If `./check login` reports `the required OpenSSL backend is unavailable`, [make a second SIF locally and run a cow greeting](START-HERE.md#test-the-openssl-image). Keep the original image and installed binaries.

If `/usr/bin/proof-fips` cannot load `libxpmem.so.0`, use [START-HERE.md → Cray XPMEM](START-HERE.md#cray-xpmem). After a successful EL9 login test, [save the image choice for compute jobs](START-HERE.md#save-the-image-choice).

If you see `Unexpected Apptainer version` after installation, [inspect the private executable and recover a Git version mismatch](START-HERE.md#recover-an-unexpected-apptainer-version) from the same checkout.

If you see `Permission denied` under `/tmp`, [build with WORKDIR](START-HERE.md#build-with-workdir) from the same checkout.

If `./check verify` stops at `seccomp.h: No such file or directory`, [build the missing libseccomp development files without sudo](START-HERE.md#fix-a-missing-seccomph).

If verification stops at `go_fips_enabled=false module=v1.0.0`, [check the Go FIPS provider](START-HERE.md#check-go-fips). Red Hat Go 1.26 and 1.27 use different provider checks.

**Why this can work.** The compiler only needs write access to the user's own directories. At execution time Linux user namespaces let Apptainer assemble a private mount view without granting host root privileges. SquashFUSE can expose the filesystem in the SIF. The program still runs under the user's host UID. The site controls whether namespaces, FUSE, user binds and execution from shared storage are allowed. See the [upstream namespace guide](https://apptainer.org/docs/admin/main/user_namespace.html).

## Prepare once

1. Use the download block above on the target host. Optional flags for `./check fetch` include `--go` for Linux x86_64 Go, `--python` for the test wheels and `--squashfuse` for the helper source. Existing archives are checked and reused.
2. Keep preloaded tools. Load modules for missing tools only. Copy `site.example.sh` to `site.local.sh` once and edit the module lines and paths for the cluster. Run `source ./site.local.sh` in Bash before manual commands. Batch jobs source this file themselves.
3. The system reference defaults to `apptainer` on PATH. If necessary, set `SYSTEM_APPTAINER` to the absolute site binary. Keep the same module and path across nodes. Use a fresh private `WORK` per build, defaulting to `work/` under the kit. Keep the kit and `WORK` at the same absolute paths across nodes.
4. Use an approved Go 1.26.10+ toolchain. Set `export USE_STAGED_GO=1` to select the staged Go. Default `REQUIRE_HOST_FIPS=1` stops if the host flag is missing or off. For a clearly labeled lab only, `REQUIRE_HOST_FIPS=0` leaves the module, provider and binary checks in place. A successful test is evidence for the tested configuration. Formal compliance requires separate review.
5. Start with the site SquashFUSE module if available. If the helper is missing, run `./check squashfuse` on an approved build host before verification. This optional step [builds the helper privately](SITE.md#private-squashfuse-helper). You can also run it after an overlay failure and repeat `./check test` without rebuilding Apptainer.

[Site requirements and troubleshooting](SITE.md) cover RHEL/SUSE prerequisites, CA bundles, filesystem constraints and MPI settings. [Lab results](LAB.md) describe what has already run.

## Verify, build, test

| Step | What it establishes |
| --- | --- |
| `./check assess login`, `./check assess build`, `./check assess compute` | Checks individual prerequisites. The build role also compiles probes. Read each row in `./check status`. |
| `./check packages` | Identifies installed binaries, RPM owners and the latest visible native repository candidate using the local cache. |
| `./check rpm`, `./check rpm-plan`, `./check rpm-test` | Build a separate RPM, test its local dependencies, then exercise an administrator-installed package. See [ADMIN.md](ADMIN.md). |
| `./check rpm-fips installed` or `./check rpm-fips` | Compare the CLI and starter's recorded Go versions and crypto settings in the installed or candidate RPM. This is a static check. |
| `./check research 1` or `./check research 2` | Runs the same approved LAMMPS image under the selected runtimes in a matching allocation. |
| `./check fips` | Optional isolated check of the host and the Go crypto provider. It runs automatically during verification and build. |
| `./check verify` | Checks the system executable, real user and mount namespace creation, access to FUSE, image tools, source hashes, C headers, and a compiled Go FIPS probe. Validates configured image hashes, workload paths and optional Python inputs. Records the system path, digest and build configuration. |
| `./check build` | Builds from vendored sources with `--without-suid` under `$WORK/install`. Checks ownership, set-ID bits, absence of starter-suid, file capabilities if getcap is available, and Go metadata on the CLI and starter. |
| `./check version` | Checks the private executable's ownership, privilege bits and prefix. Prints the expected, configured and reported versions. A mismatch fails the audit. |
| `./check image` | Builds a new local SIF offline. Skip this step when supplying a trusted SIF and digest. |
| `./check storage` | Shows mount flags for the working and temporary filesystems. Checks the selected image digest when present. No execution or FIPS test. |
| `./check linkage` | Lists host dependencies and checks the dynamic loader inside a kit OpenSSL SIF. |
| `./check hello` | Runs a cow greeting and checks your UID inside the existing SIF with your private installation. The optional OpenSSL image also runs the compiled Go probe inside the container. |
| `./check login` | Uses the existing SIF for one smoke test per runtime. Verifies the UID, user and mount namespaces and a writable bind. No builds or scheduler calls. |
| `./check test` | Runs the full local comparison. Creates a small local SIF if needed, inventories features, saves separate logs and explains the result. |
| `./check status` | Writes a private [review draft and technical summary](FLEET.md#decision-record-for-each-site) for the selected image. |
| `./check report` | Lists all attempted stages, including earlier failures and other images. |

If the login host restricts compilation, use `./check host` there first. On an approved build host, follow [START-HERE.md](START-HERE.md#5-verify-and-build) to stop after image creation. The optional batch build jobs run verification, the build and the full local comparison together. Return to the login host for `./check login` if permitted.

To show that the account can **build a container**, leave `SIF` unset on the build host. Both installations convert the same small directory into separate SIFs and run the results. A second check rebuilds the same existing SIF with each runtime. These tests cover local image assembly without root. Installing arbitrary OS packages from a definition file can require additional host support.

## Use the containers you actually run

**One primary image.** Set `SIF` to the approved image's absolute path and `SIF_SHA256` to its trusted lower-case digest. Use the same settings during verification and testing. This skips generation and rebuilding of the fixture. The primary image must support `/bin/sh`, `id`, `cat` and `readlink`. For MPI, provide compatible libraries or site binds. The small built-in fixture works without a registry.

**Several images or application-specific checks.** Keep the built-in fixture for the standard checks and add `SITE_CASES`. Copy `site-cases.example` to `site-cases.local`, set `export SITE_CASES=/absolute/path/to/site-cases.local` and put one case per line in that file.

```text
label|sha256|absolute SIF path|optional absolute script path|optional mode
```

Use a unique label with letters, digits, hyphens or underscores. Omit trailing optional fields. Use only trusted images and scripts. Each case runs a namespace and writable-bind test with both installations. An optional shell script runs inside both containers with `/bin/sh -e`. It must exit nonzero on a wrong result. For example, a Python workload can actually test the calculation that matters.

```sh
python3 - <<'PY'
import numpy as np
if np.dot([2, 3], [4, 5]) != 23:
    raise SystemExit("Unexpected result")
PY
```

The optional fifth field accepts `nv`, `rocm` or `contain` for the application script. Use accelerator cases only on allocated GPU nodes and assert real device access in the script. Set `SITE_CASES` only in the relevant jobs if your login node lacks those devices. A matching result means both assertions passed. Each runtime has its own log with stdout and stderr.

## Compare compute nodes

Submit from the kit root. Add your site's project, partition or queue flags. Wait for the one-node result before requesting two nodes.

| Scheduler | Build once if required | One node, two ranks | Two nodes, one rank each |
| --- | --- | --- | --- |
| Slurm | `sbatch jobs/build.slurm` | `sbatch jobs/one.slurm` | `sbatch jobs/two.slurm` |
| PBS Pro / OpenPBS | `qsub jobs/build.pbs` | `qsub jobs/one.pbs` | `qsub jobs/two.pbs` |

The one- and two-node jobs run `./check test 1` or `./check test 2`. These commands also work in matching interactive allocations. Prepare the primary image beforehand. Both jobs require the existing file, and every rank must verify the same SIF digest as the launcher. Compare `selected_sif_sha256` in `./check report` with the passing login result. Load the same MPI environment in each. Run `./check mpi-build` ahead of time if compute nodes lack the compiler. Otherwise the first compute test builds the program once.

The host launcher runs the same [MPI program](src/mpi.c) with the system runtime and the user build in successive job steps. Each rank verifies the image, identity, namespace and bind. Two connected ranks must exchange values and reduce to 3. The test checks distinct hostnames against the requested count. Compare the names in the MPI logs with scheduler accounting. Ordinary shell checks run on the batch host. Each MPI rank tests its own compute host.

## Python and the system or DoD trust bundle

Set `export RUN_PYTHON=1` to include a paired offline installation and import. The default fixture uses local CPython 3.10+ and its standard library. A primary site SIF must supply Python if you enable this option. The kit uses the host PEM bundle or a site-approved combined file selected by `CA_BUNDLE`. It binds that file read-only and keeps certificate verification on.

Where HTTPS is allowed, `./check python-online` separately exercises a verified download from `files.pythonhosted.org` using the user installation. It needs the Python image from a preceding Python test or `./check python-image`. No batch job needs external package access. See [certificate details](SITE.md#system-or-dod-ca-certificates).

## Read the proof

Look for `Comparison summary` in the output. Each run has its own `$WORK/comparisons/…/summary.md`. It identifies the binaries, UID, host, job and SIF digest. Review these results together.

- **MATCH** means both installations passed that row. **GAP** means only the system passed. A failed reference or two failures remain unresolved. Any failed workload returns a nonzero exit.
- `system-only.txt` and `user-only.txt` compare documented commands and long options. `*.helpers`, `system-helpers-only.txt`, `*.policy` and `*.buildcfg` show installed helpers, selected configuration and compiled settings. These are inventory differences for review. They are separate from workload pass/fail. A user build with missing helpers cannot be claimed to have full feature parity without further testing.
- `userns-rw-bind.user.log` shows host and container namespace IDs, the unchanged UID, root filesystem type, hashes, and writable bind. For two nodes, inspect `mpi-2.system.log` and `mpi-2.user.log` for two distinct hosts and `sum=3`.
- Results apply only to the tested rows. Signing, encryption, GPU libraries, special filesystems and privileged features need appropriate additional cases. Review logs for hostnames, job IDs and site paths before sharing.

For a standalone test without an installed reference, use `./check preflight`, `./check build`, `./check image` and `./check smoke`. Setting `COMPARE_SYSTEM=0` selects the standalone scheduler jobs. This path supplies no side-by-side evidence.
