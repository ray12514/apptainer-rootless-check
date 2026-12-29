# Apptainer across HPC systems

**Use this README as the runbook on every machine.** The question is whether a user can run the distribution package and a private non-setuid build on the same FIPS-enabled host, with the installed Apptainer as the baseline. Each result describes a specific executable, configuration, image and node class.

| Phase | What runs | What it establishes |
| --- | --- | --- |
| 1. System | The site's existing Apptainer | What works today |
| 2. Distribution RPM | A signed package extracted into private storage | Whether those packaged binaries run here without rebuilding them |
| 3. Our build | Apptainer 1.6.1 built from verified source in a fresh private prefix | Whether the account can build it and run the identical workload |

The same SIF and launch checks apply to all three. A missing compiler, unavailable package or absent system installation leaves its own result visible. No sudo, system RPM transaction or batch submission occurs. The standard output is **one private `fleet-results/REPORT.md`** plus a portable JSON record per trial.

## Continue an existing three-way comparison

In the checkout where `./try-rpm summary` showed both images, use a short alias such as `site01`. Keep that alias for this system. The import reads the saved evidence, including the native rebuild when present. It starts no containers and makes no downloads beyond the Git update.

```bash
git pull --ff-only &&
export WORKDIR &&
./fleet collect site01
```

**Only if the private build failed on plain with the required OpenSSL backend error and you have not run the native rebuild yet**, use this block instead. It keeps the original result and retests the same images with a second private build using the same Red Hat Go 1.26 compiler. Run the collection even if a launch failed.

```bash
git pull --ff-only &&
export WORKDIR &&
{
    ./rebuild-native
    ./fleet collect site01
}
```

## Run on a new system

On the login node, start in a writable project directory on executable storage. This is the standard sequence on RHEL, compatible EL hosts and SUSE. Use a different alias for each machine. Keep your preloaded modules. You need Bash, Python 3.6 or newer and Git for the entry point.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
cp site.example.sh site.local.sh
```

Only change the inputs below when required. Keep site-specific values in the private `site.local.sh`. The script loads it automatically.

| Input | Default and allowed site variations |
| --- | --- |
| RPM source | On supported EL9 x86_64 hosts the kit checks the pinned Fedora EPEL 9 Apptainer 1.6.1-1 package. EPEL is a supplemental repository. For SUSE, other OS releases or a different site channel, supply the matching signed RPM and trusted digest below. Without a suitable source, phase 2 records BLOCKED. No EL9 package is selected automatically for SUSE. |
| Compiler | Use the preloaded compiler. The source requires Go 1.26.10 or later. Load a compatible module when needed. Where allowed, `export USE_STAGED_GO=1` selects the kit's pinned upstream toolchain on Linux x86_64. The report records the embedded Go separately for each binary. |
| Storage | The kit uses `BUILD_TMPDIR`, then `WORKDIR`, then private work storage. Select an executable path if `/tmp` is `noexec`. A `nodev` warning alone does not establish a failed launch. |
| Image | Leave `SIF` unset for a small plain SIF created once per trial. To test **the exact same bytes across sites**, supply a trusted, compatible SIF and its SHA-256 below. The shell challenge needs `/bin/sh`, `id`, `readlink` and `cat`. |
| Overlay | Keep the defaults for the first run. If testing `export OVERLAY_MODE=driver`, use a separate run. The command applies that choice to all three phases and records a block where a runtime cannot use the temporary configuration. |
| Other inputs | Set `SYSTEM_APPTAINER` only to select a different existing CLI. Use `CA_BUNDLE` for an approved public CA bundle if downloads need it. Missing libseccomp development metadata triggers a verified private build of libseccomp. |

<details>
<summary>Optional settings for a local distribution RPM or shared SIF</summary>

Use the relevant pair in `site.local.sh`. Replace the example paths and digest strings. Obtain the trusted hashes independently. A local RPM must have a signature recognized by the host and a compatible relocatable layout. `rpm`, `rpm2cpio` and GNU `cpio` suffice for the package step. DNF and Zypper are not required for extraction.

```bash
export FLEET_RPM_PATH=/absolute/path/to/apptainer.rpm
export FLEET_RPM_SHA256=replace_with_trusted_lowercase_sha256
```

```bash
export SIF=/absolute/path/to/shared.sif
export SIF_SHA256=replace_with_trusted_lowercase_sha256
```

</details>

**Run the three phases.** Replace `site02` with the alias for this machine. Reuse this command from the checkout for each fresh trial. It can take several minutes.

```bash
export WORKDIR &&
./fleet run site02
```

The kit records the initial inventory, checks the host FIPS flag, tests the system and the RPM, then builds and tests our copy. The first usable builder can assemble the control SIF. If a later builder supplies the image, the kit retries any earlier phase blocked only by image creation. The source build itself has no dependency on an installed Apptainer. The kit preserves all earlier work directories. A nonzero exit can indicate a partial run with usable records. Read the printed table and the named private logs.

## Combine the results

Use one checkout on an approved reporting machine. Transfer only the desired JSON files from each machine's `fleet-results/` directory using your normal internal transfer method. Keep the original filenames and site aliases. The files contain software versions, hashes and test results. Keep them private. Never put them in the public repository.

```bash
mkdir -p -m 700 fleet-results
```

After placing the JSON files there, run this offline.

```bash
./fleet report
```

Open **`fleet-results/REPORT.md`**. The report combines all records in that directory, checks their digests and removes identical copies. To select particular runs, pass their JSON paths after `./fleet report`. A checksum detects accidental changes. It cannot authenticate a file's sender. Raw logs, full paths and the original binaries remain on each machine.

| RPM vs our build | Meaning on one image |
| --- | --- |
| MATCH | Both passed with comparable settings. Each preserved the nonzero UID, created user and mount namespaces, and returned the writable bind challenge. |
| DIFFER | One passed and the other failed. Read the failure and compare package release, embedded Go, provider and storage. |
| BOTH FAIL | Neither passed the launch. |
| MIXED | Different hosts or unconfirmed or different overlay selections limit the comparison. |
| OPEN | A phase was blocked or untested. |

The system column stays independent. The report retains a failed original build when a native rebuild succeeds. Compare full SIF digests across sites. Two locally generated plain images use the same recipe but may contain different host libraries. This login report covers the specified workload. Python installs, single-node and two-node MPI, fabric use and LAMMPS need separate measurements.

## Why the upgrade became difficult

A private source installation writes to directories owned by the user. Compilers, development headers, libseccomp and filesystem helpers can often come from an application team. Linux [user namespaces](https://apptainer.org/docs/admin/main/user_namespace.html) allow a process to create its own mount view while retaining its host identity. The site controls kernel limits, device access and mount policy. A failed namespace or FUSE test warrants checking local access and node class before attributing it to a missing administrator change.

The general FIPS issue affected particular binaries and image libraries. In [the EPEL investigation](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c82), the starter looked for a particular version of `libcrypto` inside the container. [Apptainer 1.5.2 changed the Red Hat Go build settings](https://github.com/apptainer/apptainer/pull/3579) to give a clearer strict-mode failure. [Some images still failed](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c81). The Go compiler loaded in your shell cannot change how a prebuilt binary was compiled.

The current private build selects [native Go FIPS on Red Hat Go 1.26](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/012-default-fips-snapshot.patch#L142-L186) with strict mode and automatic host detection. [Red Hat Go 1.27](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md#L15-L33) also supports the native path. That removes the Go startup dependency on image OpenSSL libraries. Applications may still need their own libraries. The three phases show whether a packaged binary already works on that host and where a private build makes a measurable difference.

<details>
<summary>Reference for individual commands, previous trials and additional workloads</summary>

The commands below are independent tools. The older two-runtime comparisons use their own working directory and do not automatically switch to a fleet build. For background see [release history](HISTORY.md), [version features](UPGRADE.md), [security backports](PATCHES.md), [build troubleshooting](START-HERE.md), [RPM details](RPM-DISCOVERY.md) and [native rebuild internals](NATIVE-BUILD.md).

## Prepare once

1. Use the download block above on the target host. Optional flags for `./check fetch` include `--go` for Linux x86_64 Go, `--python` for the test wheels and `--squashfuse` for the helper source. Existing archives are checked and reused.
2. Keep preloaded tools. Load modules for missing tools only. Copy `site.example.sh` to `site.local.sh` once and edit the module lines and paths for the cluster. Run `source ./site.local.sh` in Bash before manual commands. Batch jobs source this file themselves.
3. The system reference defaults to `apptainer` on PATH. If necessary, set `SYSTEM_APPTAINER` to the absolute site binary. Keep the same module and path across nodes. Use a fresh private `WORK` per build, defaulting to `work/` under the kit. Keep the kit and `WORK` at the same absolute paths across nodes.
4. Use an approved Go 1.26.10+ toolchain. Set `export USE_STAGED_GO=1` to select the staged Go. Default `REQUIRE_HOST_FIPS=1` stops if the host flag is missing or off. For a clearly labeled lab only, `REQUIRE_HOST_FIPS=0` leaves the module, provider and binary checks in place. A successful test is evidence for the tested configuration.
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

</details>
