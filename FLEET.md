# Apptainer across a fleet

**Use [README.md](README.md) for the standard three-phase workflow and the combined report.** This page explains prerequisites and the individual build and scheduler tools.

**A regular user can build Apptainer from source on a host with no Apptainer installed.** The same steps let a user try a newer version in a private directory without changing the site copy. The [standalone lab](LAB.md#earlier-standalone-run) exercised this path with no Apptainer on PATH. The host kernel and site policy determine which container operations the account can use.

- **Existing successful login test** — [continue with the current installation](#after-a-passing-login).
- **Fresh site** — [build independently](#first-install-on-a-fresh-host) or [compare with an existing runtime](START-HERE.md).
- **Fleet review** — [assess each host class](ASSESS.md), [identify available packages](PACKAGES.md) and [evaluate the RPM](ADMIN.md).

## What requires privileges

**Which resource needs to change, and who can change it?** A user or application manager can supply missing software in any approved directory they control. Changes to protected host resources require the appropriate authority.

| Task | User or application manager | Host or site action, if needed |
| --- | --- | --- |
| Compile Apptainer | Use an approved source archive, Go with cgo, GCC, make, binutils, Linux userspace headers, pkg-config and libseccomp development files. System paths, modules and private prefixes can supply these tools. | Authorize a build location and toolchain. A working source build needs no running Apptainer, MPI, FUSE or user namespace. |
| Supply libseccomp | [Build privately](ASSESS.md#2-check-a-permitted-build-host) or use a shared development module. The compiler needs `seccomp.h`, a linkable library and `libseccomp.pc`. | Host administrators control kernel support and enforced syscall filters. Installing a library cannot relax those filters. |
| Install the runtime | A user can install `--without-suid` under a private, executable `$WORK/install`. An application manager can maintain a separate versioned prefix where the site delegates write access. | Installing into protected system paths, changing the system RPM database or updating managed node images requires authorized provisioning. |
| Assemble a simple SIF | Use the new CLI, a user-owned directory of files, `mksquashfs` and sufficient temporary space. This test has no OS package-manager step. | Select permitted executable scratch. A mount-policy change is an administrative action. |
| Run a SIF directly | Load approved SquashFUSE and, where needed, `fuse-overlayfs`. Test actual execution and binds. | Permit unprivileged user and mount namespaces and access to `/dev/fuse`. Review security profiles, permitted binds and storage policy on each node class. |
| Install Python packages | Use staged wheels and a writable bind for a personal installation. To include them in a new SIF, test a definition file. A single-owner recipe may work in a root-mapped namespace. | Full multi-owner mapping needs subordinate UID and GID ranges and authorized mapping helpers. Check the filesystem supports those owners. |
| Launch MPI | Use an allocation, compatible launcher, MPI binary, libraries and approved binds. Compile once on a compatible host if compute nodes lack a compiler. | The site provisions the scheduler, device drivers, network fabric and permitted device access. Application staff can supply compatible user-space libraries. |
| Build or install RPMs | An unprivileged account can build a package in a prepared environment. The RPM recipe checks system build dependencies separately from private libraries. | Admins approve and deploy the system package. Security staff review signatures, crypto evidence and operating environments. |

**Why execution can work.** A user namespace scopes privileges. For a root-mapped build, UID 0 inside the namespace can map to the ordinary caller outside it. A mount namespace gives the process its own filesystem view. FUSE lets a userspace helper serve files from the SIF. The normal smoke test checks the caller's nonzero UID inside the SIF, different user and mount namespace IDs and a writable bind round trip. A successful smoke test establishes these operations only. See [Apptainer namespaces](https://apptainer.org/docs/admin/main/user_namespace.html), [FUSE requirements](https://apptainer.org/docs/admin/main/installation.html) and [fakeroot modes](https://apptainer.org/docs/user/main/fakeroot.html).

**Shared modules.** Keep `WORK` private. Build a [separate managed copy](SITE.md#who-can-provide-a-missing-dependency) with its intended prefix, writable only by maintainers. An [environment module](https://lmod.readthedocs.io/en/latest/010_user.html) can select that prefix and its dependencies. It grants no additional host privileges. Test the shared version under an ordinary account. Keep the previous module available for rollback.

## First install on a fresh host

Use a fresh shell and a new shared project directory per site, OS and architecture. The pinned Apptainer 1.6.1 requires Go 1.26.10 or newer. Use an approved toolchain and keep the host FIPS gate enabled. On a connected host run the following.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
cp site.example.sh site.local.sh &&
printf '\nexport COMPARE_SYSTEM=0\n' >> site.local.sh &&
source ./site.local.sh &&
export WORKDIR &&
./check fetch
```

**Build where compilation is permitted.** The build check tests the toolchain and records any existing Apptainer on PATH. These commands work independently of a reference runtime.

```bash
source ./site.local.sh && export WORKDIR &&
./check can-build &&
./check build
```

If a dependency is missing, use [the assessment guide](ASSESS.md#2-check-a-permitted-build-host), then retry the failed step. Confirm `APPTAINER_SUID_INSTALL=0` and `PASS build`. Keep the installed prefix at its original absolute path.

**Create the first SIF where assembly is permitted.** From the same checkout, run this once after the build succeeds.

```bash
source ./site.local.sh && export WORKDIR && ./check image
```

**Run on a permitted host.** If login policy restricts execution, move to a compatible compute allocation. Use the same shared checkout, image, installation and settings. Do not rerun a successful image build.

```bash
source ./site.local.sh && export WORKDIR &&
./check host &&
./check hello &&
./check smoke &&
./check status
```

Use `./check preflight` for a combined build and runtime check on a host intended to do both. To add a reference later, save `export COMPARE_SYSTEM=1` in `site.local.sh` and run `source ./site.local.sh && ./check verify && ./check login` with the matching settings. The paired verification checks build and runtime prerequisites together. Start fresh if the recorded reference changes.

## After a passing login

**Include the distribution package in discovery.** After `./finish login`, [try the signed RPM in a private directory](RPM-DISCOVERY.md#resume-after-a-passing-login) on the same SIF. Review that result before compute. The separate [RPM-only path](RPM-DISCOVERY.md#test-the-rpm-first-on-another-system) can run before any source build.

**Slurm shortcut.** Follow [FINISH.md](FINISH.md) to run a separate trial with pinned inputs, one-node and two-node jobs and a private evidence folder. The steps below remain available for PBS and for individual checks.

Keep the current installation and image. On EL9 preserve the settings used for the successful run, including `PROOF_OPENSSL=1` and `PROOF_GCC=1` if selected. For SUSE start a fresh evaluation with the approved local toolchain and leave the EL9-specific image options unset. With no jobs pending, run the following from the existing clone.

```bash
git pull --ff-only &&
source ./site.local.sh &&
export WORKDIR &&
./check assess login &&
./check status
```

The login assessment skips compilation by default. Where small compilations are permitted, run a separate build assessment. It leaves the installed Apptainer and SIF intact.

```bash
source ./site.local.sh && export WORKDIR && ./check assess build && ./check status
```

Identify the installed version and locally visible RPMs. A module can provide an executable with no owning RPM. See [package inventory](PACKAGES.md) for repository and refresh limitations.

```bash
./check packages
```

**Request one compute node for assessment.** Choose one scheduler. Add required account or queue flags. After completion run `./check status` and match the job and host. [Read the capability and action rows](ASSESS.md#4-read-the-findings) before running workloads.

Slurm

```bash
./submit slurm assess
```

PBS Pro or OpenPBS

```bash
./submit pbs assess
```

**What a login pass covers.** Both runtimes executed the selected SIF on one host. Check that the selected digest matches the passing run. `./check status` uses Python 3.6+ to show the latest results and filter primary image tests by digest. `./check report` keeps the history, including earlier failures. Repeat the affected tests after any relevant changes.

**FIPS evidence.** The host check, compiled probe, runtime build metadata and optional in-image probe answer different questions. On the supported Red Hat Go path look for `openssl_fips_enabled=true` and the OpenSSL SHA-256 provider. Seeing `inside_image_fips_probe=passed` in both runs applies to that probe in that SIF. A site security decision also needs the applicable validated module, exact version, configuration, environment and services. Keep findings for the system runtime, private binary, RPM candidate and applications separate. See [Go FIPS guidance](https://go.dev/doc/security/fips140) and [provider details](SITE.md#fips-evidence-and-the-go-toolchain).

## Automated compute checks

Use one scheduler from the shared kit root. Add site flags at the end. Set any [MPI options](SITE.md#mpi-options) in `site.local.sh`. Use `export MPICC=cc` on Cray systems where `cc` is the site's MPI wrapper. Keep the Go probe compiler setting independent.

**First, run a local comparison without MPI.** This job uses the existing installation. In paired mode it checks execution, features and, for the built-in fixture, building and rebuilding separate images. Standalone mode runs a smoke test.

Slurm

```bash
./submit slurm local
```

PBS Pro or OpenPBS

```bash
./submit pbs local
```

After completion run `./check status`. Inspect `test` or the standalone `smoke` result. A failed `build-sif` or `rebuild-sif` row can coexist with successful execution. Preserve both logs and check [temporary storage](SITE.md#temporary-storage).

**Prepare the MPI program.** Use the selected MPI module on a compatible host that permits compilation. Do this before submitting jobs and after changing wrappers or MPI source. The standalone jobs require the prebuilt program.

```bash
source ./site.local.sh && export WORKDIR && ./check mpi-build
```

**Then run MPI on one and two nodes.** The first job requests two ranks on one node. The dependent job requests one rank per node and runs only after successful completion. Replace `both` with `one` or `two` for a single submission. Use `./submit --dry-run slurm both` or `./submit --dry-run pbs both` to preview.

Slurm

```bash
./submit slurm both
```

PBS Pro or OpenPBS

```bash
./submit pbs both
```

Check `squeue -u "$USER"` or `qstat -u "$USER"`. After completion run `./check status` and match job IDs. A pending, cancelled or skipped job may have no new kit log. Keep settings and checkout unchanged while jobs are pending. See [Slurm](https://slurm.schedmd.com/sbatch.html) and [PBS](https://ncar-hpc-docs.readthedocs.io/en/latest/pbs/job-dependencies/) dependencies.

Paired runs should show `PASS test-1` and `PASS test-2`. Standalone runs report `mpi-1` and `mpi-2`. Check two connected ranks, `sum=3` and two distinct hosts on the second job. Compare the primary SIF digest with login. Each rank verifies the launcher's digest.

## Research workloads and network checks

Use [RESEARCH.md](RESEARCH.md) for a native MPI baseline, [paired LAMMPS jobs](RESEARCH.md#submit-the-calculation) and [a Python derivative of an approved image](RESEARCH.md#build-a-python-derivative-offline). Record compiler and MPI ABI compatibility, launcher and process manager, library binds, provider selection and timing on the same allocation. A successful exchange alone cannot show that MPI used the intended high-speed transport.

## Typical images and Python

Only fetch permitted public inputs. Allow several GB of free space. For an approved mirror, set `ROCKY_URI`, `ALMA_URI` and `UBUNTU_URI` to approved `docker://` references in `site.local.sh`. Prefer reviewed `@sha256:…` digests. Default tags can move. Local hashes establish identity for the comparison. Verify provenance separately.

**Rocky Linux 9, AlmaLinux 9 and Ubuntu 24.04.** On a connected host stage the [Rocky](https://hub.docker.com/_/rockylinux), [AlmaLinux](https://hub.docker.com/_/almalinux) and [Ubuntu](https://hub.docker.com/_/ubuntu) inputs once.

```bash
source ./site.local.sh && export WORKDIR && ./check stage-images
```

With `skopeo` both builders convert the same local Docker archive. Otherwise each repacks a SIF staged by the reference, or by the private CLI in standalone mode. The SIF route tests the original as well. Set `BASE_FORMAT=archive` to require archive inputs. For approved local SIFs use [SITE_CASES](README.md#use-the-containers-you-actually-run).

| Offline compute job | Slurm | PBS |
| --- | --- | --- |
| Build and execute three distributions | `./submit slurm images` | `./submit pbs images` |
| Python after staging wheels | `./submit slurm python` | `./submit pbs python` |
| Tar input for a data partition | `./submit slurm feature` | `./submit pbs feature` |

For each successful builder the paired matrix checks the SIF under both runtimes, including OS identity, UID, namespaces and writable bind. In `ubuntu-from-system` the system runtime built the SIF. Columns identify which runtime executed those bytes. Review `images.sha256`.

**Python.** Stage pinned wheels on a connected host. Use a compatible CPython 3.10+ and an [approved public CA bundle](SITE.md#system-or-dod-ca-certificates). The system bundle or a site-approved PEM can supply DoD trust. Test HTTPS separately where permitted. An offline import cannot verify a remote chain.

```bash
source ./site.local.sh && ./check fetch --python
```

Submit the Python job above. Where needed, create the separate fixture first with `./check python-image`. Compare `python-install` in a writable bind with `python-build`. The generated `python.def` installs the wheel during `%post` and the test checks the import from `/opt/packages`. Test native extensions separately.

If `newuidmap` or `newgidmap` fails, record the default result. For this one-owner recipe try the following in a permitted interactive allocation.

```bash
source ./site.local.sh && PYTHON_SINGLE_UID=1 ./check python-build
```

For batch jobs save `export PYTHON_SINGLE_UID=1` in `site.local.sh`. The [1.6.1 options](https://github.com/apptainer/apptainer/blob/v1.6.1/cmd/internal/cli/build.go#L307-L329) select a single mapping without changing host permissions. An older runtime may reject these options. Packages requiring multiple owners need an appropriate build environment.

**Additional feature.** The [1.6 release](https://github.com/apptainer/apptainer/releases/tag/v1.6.0) added [tar input for data partitions](https://apptainer.org/docs/user/main/build_a_container.html). The feature test builds a SIF from a compressed tar and compares the recovered file byte for byte. If only one side passes, inspect both logs for missing helpers or unsupported features. Mixed results require review. CLI help alone establishes advertised options only.

## Decision record for each site

Run `./check status` after each group of jobs. Keep the private `brief.md` draft with its matching `summary.md` and logs. Each call creates a new directory. Confirm placement, inputs and job IDs. Redact identifiers, paths and site configuration before external sharing.

| Record | Evidence to include |
| --- | --- |
| Host roles | Site alias, OS, architecture, login restrictions, scheduler, permitted build node, network access and scratch flags |
| Deployment | Release, package or module version, latest available package, build UID, binary hashes, private dependencies, non-setuid audit and update owner |
| User procedure | Exact modules, CA source, staging host, private prefix, shared SIF path and successful job commands |
| Compatibility | Builder × runtime results for identical inputs, feature differences, Python, MPI and LAMMPS |
| Performance | Native baseline, placement, linked libraries, observed transport and representative workload timings |
| Remaining actions | Which issues users or application managers can resolve, which need host provisioning, and which need policy or security review |
| Security | Host FIPS flag, Go and OpenSSL evidence, applicable validation, operating environment and approval decision |
| Decision | Supported workloads, exclusions, pending tests, fallback version, rollback test and rollout owner |

Use the same pinned source and reviewed inputs where possible. A consistent release can require different binaries across operating systems and architectures. Retest the exact package or shared module intended for deployment. Base production acceptance on representative workloads and agreed performance targets.
