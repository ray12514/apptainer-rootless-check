# Apptainer across a fleet

**Does a host need Apptainer before a user can install Apptainer? No.** A regular account can compile the source and install it under a private prefix. The resulting executable can assemble its first SIF from local files. A preinstalled runtime is a reference for comparison only. The [standalone lab](LAB.md#earlier-standalone-run) did this with no Apptainer on PATH.

- **Already saw the cow and `PASS login`?** [Resume here](#after-a-passing-login). Keep your installation.
- **New host or no installed Apptainer?** [Start here](#first-install-on-a-fresh-host).
- **Surveying several systems?** [Assess each host class](ASSESS.md) and [identify available RPMs](PACKAGES.md). Keep one record per site.
- **Admins** can [evaluate an RPM](ADMIN.md). Installation into protected paths is a separate administrative action.

## What requires privileges

| Operation | Who does it | What must already work |
| --- | --- | --- |
| Download and compile Apptainer | Regular user | Approved vendored source, matching Go with cgo, C compiler, make, binutils, Linux headers, pkg-config, libseccomp development files, executable build and temporary storage. No installed Apptainer, MPI or container engine needed. |
| Install `--without-suid` | Regular user | Writable executable prefix owned by that account. The kit uses `$WORK/install` and checks the CLI and starter. |
| Assemble the first local SIF | Regular user using the new executable | Local user-owned directory of files, shared libraries, usable temporary space and `mksquashfs`. This route has no package-manager step. |
| Execute a SIF directly in this test | Regular user | Host policy must allow unprivileged user and mount namespaces, FUSE access and SquashFUSE. Missing bind points and writable overlays may need kernel overlay support or `fuse-overlayfs`. |
| Install packages during a definition build | User where permitted | A usable fakeroot mode, compatible package scripts, repositories or staged files. Full UID/GID mapping usually needs admin-provisioned subordinate IDs and mapping helpers. A successful directory build alone cannot establish this. |
| Run across nodes | User in an allocation | Shared executable paths, an MPI compiler, compatible launcher, process manager and fabric libraries. Both compute nodes must permit container execution. |
| Build a candidate RPM | Unprivileged build account | A matching RPM build environment with development packages and a reviewed Go provider. |
| Install a system RPM, set kernel policy, provide FUSE, change mounts or provision subordinate IDs | Administrator or authorized provisioning system | Site change controls. Users should report failed checks and request provisioning. |
| Approve a FIPS configuration | Site security authority | Evidence for the exact module, version, operating environment, mode and services used. |

**How it works.** A user namespace scopes a process's privileges to that namespace. UID 0 in a root-mapped namespace can correspond to an ordinary UID outside it. A mount namespace gives the process its own view of mounts. FUSE allows supported filesystems to be served in user space. The test reads the host and container namespace IDs, checks that the workload keeps the caller's nonzero UID and verifies a file written back through a bind. The kernel and the site's policies still control what the account may access. See [Apptainer namespaces](https://apptainer.org/docs/admin/main/user_namespace.html), [FUSE and filesystem requirements](https://apptainer.org/docs/admin/main/installation.html) and [the different fakeroot modes](https://apptainer.org/docs/user/main/fakeroot.html).

## First install on a fresh host

Use a new Bash session and a new shared project directory per OS, architecture and site. The kit defaults to `work/` inside the clone. Keep any custom `WORK` unique. The pinned version is 1.6.1. Its release requires Go 1.26.10 or newer. Keep the site's approved Go toolchain and host FIPS requirement. Start on a connected host.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
cp site.example.sh site.local.sh &&
printf '\nexport COMPARE_SYSTEM=0\n' >> site.local.sh &&
source ./site.local.sh &&
export WORKDIR &&
./check fetch
```

**Check only the ability to compile.** Run where compilation is permitted. This does not run a system Apptainer or require FUSE. Save the `existing_apptainer=` line. An installed copy on PATH is recorded if present.

```bash
./check can-build
```

If the headers are missing, follow [private libseccomp](START-HERE.md#fix-a-missing-seccomph) and rerun `./check can-build` instead of `verify`. If `/tmp` is restricted, see [scratch selection](SITE.md#temporary-storage). The compiler, Go provider and host policy checks are enforced even when comparison is off.

**Check execution prerequisites and build.** On a host where both jobs are permitted, use the following. Stop at any failed step.

```bash
./check preflight &&
./check build &&
./check image &&
./check hello &&
./check smoke &&
./check status
```

If the build host restricts namespaces, first run `./check can-build && ./check build` there. On a compatible compute node open the same kit, run `source ./site.local.sh && ./check host` and continue at `./check image`. Keep compatible runtime libraries and helper paths on both hosts. Do not repeat a completed build or overwrite an existing image.

**If there is a system copy**, use [START-HERE.md](START-HERE.md) for the paired path. To add a reference later, change the saved `COMPARE_SYSTEM` setting to `1` and run `source ./site.local.sh && ./check verify && ./check login` with the same toolchain and image. If the recorded system executable changes, start a fresh test directory.

## After a passing login

Stay in the existing clone. Keep your saved EL9 choices, including `PROOF_GCC=1` if that was the passing image. For SUSE start fresh using the site's approved Go provider and leave the EL9-specific options unset. If the Go provider is unrecognized, keep the failure for review.

```bash
git pull --ff-only &&
source ./site.local.sh &&
export WORKDIR &&
./check assess login &&
./check status
```

**No rebuild is needed.** The login assessment checks the host without compiling anything. In the private summary, `REVIEW` for source or RPM building can mean that you have not requested the compiler probes. Run this separate block on a permitted build host, including login if allowed. It checks the toolchain and headers using small programs and leaves the installed Apptainer and existing image in place.

```bash
source ./site.local.sh && export WORKDIR && ./check assess build && ./check status
```

**Identify the actual site version.** Run this separately. A custom installation can have no RPM owner. A missing package listing leaves the repository version unknown. It does not undo a successful login. See [PACKAGES.md](PACKAGES.md) for an explicit EL metadata refresh.

```bash
./check packages
```

**Next, request one compute node for a readiness check.** Choose one scheduler. The job checks prerequisites without compiling or starting an application. Add your site's required account or queue flags. Once the job finishes, run `./check status` again. Look for the compute host in **Host readiness** and inspect its log if a row is blocked. Follow [Automated compute checks](#automated-compute-checks) for the real jobs.

Slurm

```bash
./submit slurm assess
```

PBS Pro or OpenPBS

```bash
./submit pbs assess
```

Check the selected filename and digest, then find the `login` row. `./check status` uses Python 3.6+ to show the newest attempt for each stage, filtering primary SIF checks by digest. A failure without an identified image stays visible for review. The private Markdown summary under `WORK` points to the logs. `./check report` is the full history. A prior XPMEM failure can legitimately appear there after a later pass. An untested stage has no matching result. The summary reports recorded evidence, so repeat checks after changes to a host, site modules, or installation.

**FIPS progress.** The build checks the host flag, the compiled probe and build metadata. On the Red Hat path look for `openssl_fips_enabled=true` and the OpenSSL SHA-256 provider. The OpenSSL fixture additionally runs the probe inside the container. A successful login with `inside_image_fips_probe=passed` on both sides supplies evidence for that probe in that SIF. The system and private runtimes are distinct programs. This test cannot certify either binary or an arbitrary Ubuntu, Rocky, AlmaLinux or Python image. [What the Go documentation requires](https://go.dev/doc/security/fips140) and [provider details](SITE.md#fips-evidence-and-the-go-toolchain).

## Automated compute checks

These commands submit jobs and let the scheduler allocate and release nodes. Run from the shared kit root on the submission host. Use **one scheduler**. Add required account, queue, partition and constraint flags at the end. First set any required [MPI options](SITE.md#mpi-options) in `site.local.sh`. On Cray systems where the MPI wrapper is `cc`, set `export MPICC=cc`. Keep the C compiler for the Go probe separate.

**First run the local comparison on one compute node without MPI.** This uses the existing installation. It checks the same primary SIF, features, builds and rebuilds. With `COMPARE_SYSTEM=0` it runs a standalone smoke test.

Slurm

```bash
./submit slurm local
```

PBS Pro or OpenPBS

```bash
./submit pbs local
```

Wait for completion and run `./check status`. Look for `PASS` on `test`, or `smoke` in standalone mode. Review `build-sif` and `rebuild-sif`. A failed build row can coexist with successful execution. Check the site's scratch filesystem and helper availability in the failing runtime's log.

**Then run one node and two nodes automatically.** The first job requests two ranks on one node. The second requests one rank on each of two nodes and runs only if the first job succeeds. Use `one` or `two` in place of `both` to submit just one. `--dry-run` prints the commands without submitting.

Slurm

```bash
./submit slurm both
```

PBS Pro or OpenPBS

```bash
./submit pbs both
```

Check `squeue -u "$USER"` or `qstat -u "$USER"`. After completion run `./check status`. Match the job IDs to your submission. A queued, cancelled or unsatisfied dependent job can have no new kit log. A scheduler ID alone demonstrates submission only. [Slurm dependency semantics](https://slurm.schedmd.com/sbatch.html) and [PBS dependency examples](https://ncar-hpc-docs.readthedocs.io/en/latest/pbs/job-dependencies/).

For paired runs look for `PASS test-1` and `PASS test-2`. Both MPI logs must show two connected ranks, two distinct hosts for the second job and `sum=3`. Each rank verifies its launcher's SIF digest. Compare the primary digest with login. Standalone runs report `mpi-1` and `mpi-2`. Do not change site settings or update the checkout while jobs are pending.

## Research workloads and network checks

See [RESEARCH.md](RESEARCH.md) for the optional native and container MPI timing comparison, [paired LAMMPS jobs](RESEARCH.md#submit-the-calculation), and a [Python derivative of an approved site image](RESEARCH.md#build-a-python-derivative-offline). Record the MPI and provider versions and collect transport evidence on the same allocation. Compare the site's known-good native performance before recommending a fabric profile.

## Typical images and Python

These tests are independent. Only fetch public inputs where permitted. They can use several GB. To use an approved mirror, set `ROCKY_URI`, `ALMA_URI` and `UBUNTU_URI` in `site.local.sh` to approved `docker://` references. Prefer a reviewed `@sha256:…` digest. The default major-version tags can move. Recorded local checksums establish identity for the comparison, not publisher approval.

**Rocky Linux 9, AlmaLinux 9, Ubuntu 24.04.** On a connected host run this once. Defaults use the Docker Official Images for [Rocky](https://hub.docker.com/_/rockylinux), [AlmaLinux](https://hub.docker.com/_/almalinux) and [Ubuntu](https://hub.docker.com/_/ubuntu).

```bash
source ./site.local.sh && export WORKDIR && ./check stage-images
```

With `skopeo` the kit saves Docker archives. Both builders convert the same local archive to SIF. Otherwise the reference pulls a SIF once and both builders repack it. Standalone mode uses the private binary. Set `BASE_FORMAT=archive` to require the archive path. The SIF route also tests the original staged SIF. For already approved local images use [SITE_CASES](README.md#use-the-containers-you-actually-run). Builds and tests happen offline on compute. Choose one command per row.

| Purpose | Slurm | PBS |
| --- | --- | --- |
| Build and run the three distributions | `./submit slurm images` | `./submit pbs images` |
| Python, after fetching wheels below | `./submit slurm python` | `./submit pbs python` |
| Test tar input for a data partition | `./submit slurm feature` | `./submit pbs feature` |

For each successful builder, the matrix runs its SIF under **both** executables and checks OS identity, UID, namespaces and a writable bind. For example `ubuntu-from-system` means the system installation built the SIF. The columns indicate which runtime executed those exact bytes. Compare each digest in `images.sha256`. The EL9 diagnostic image remains separate. Never assume the same OpenSSL fix belongs inside another distribution.

**Python.** Stage verified wheels on the connected host, then submit the Python row above. Use a compatible local CPython 3.10+ and approved public CA bundle on compute. See [CA configuration](SITE.md#system-or-dod-ca-certificates). Build the separate Python fixture ahead of time with `./check python-image` where needed.

```bash
source ./site.local.sh && ./check fetch --python
```

`python-install` installs and imports a pinned package in a writable bind. `python-build` uses the generated `python.def` to install that package offline during `%post` and checks the import from `/opt/packages` in each resulting SIF. Compare the rows separately. Definition builds can need [fakeroot support](https://apptainer.org/docs/user/main/fakeroot.html) unavailable on a host where runtime installation works. A pure Python import does not test native extensions or all package repositories.

**If `newuidmap` or `newgidmap` fails**, record the default result. For this one-owner Python recipe, try the following in a permitted interactive compute allocation. This selects a lower-privilege path using the caller's single ID. It does not change host mappings, helper permissions or the site's security policy.

```bash
source ./site.local.sh && PYTHON_SINGLE_UID=1 ./check python-build
```

For a batch retry, save `export PYTHON_SINGLE_UID=1` in `site.local.sh` before submitting the Python job. The [1.6.1 build flags](https://github.com/apptainer/apptainer/blob/v1.6.1/cmd/internal/cli/build.go#L307-L329) used for this test are version-specific. An older reference may reject them. Packages requiring distinct owners need a different, provisioned environment. The original default result stays in the history.

**New functionality.** The [1.6 release](https://github.com/apptainer/apptainer/releases/tag/v1.6.0) added [tar input for data partitions](https://apptainer.org/docs/user/main/build_a_container.html). This test creates a compressed tar, builds a data SIF, extracts its SquashFS partition and compares the recovered file byte for byte. If only the user build passes, inspect the system error for lack of support versus a missing helper. A mixed result returns a failed comparison for review. The normal local comparison also inventories advertised CLI features. An option appearing in help alone is insufficient evidence.

## Decision record for each site

Run `./check status` after each group of jobs. It prints the paths to **brief.md**, a short draft for internal review with a checklist of site instructions to complete, and **summary.md**, the technical evidence with log locations. Each call creates a new private directory. Keep each edited draft with its matching summary. Only the latest recorded attempts are shown. Confirm the placement, inputs and job IDs before relying on a row.

Use the same pinned source and test inputs on every site. Keep one private summary per site and attach its comparison tables. Redact paths, hostnames, usernames, job identifiers and site configuration before external sharing. Nothing uploads results automatically.

| Record | Evidence to include |
| --- | --- |
| Environment | Site alias, OS and architecture, login vs compute restrictions, scheduler, compiler/MPI modules, network access, shared paths and scratch flags |
| Installation | System RPM or module version and hash, latest visible repository edition, private version and hash, build UID, non-setuid audit, missing prerequisites, admin provisioning |
| Instructions for users | Where to download, compile, assemble images, install wheels and launch jobs. Record the exact modules, CA source, scratch selection, shared paths and one successful submission for each class. |
| Research profile | Approved base digest, MPI ABI, compiler, launcher, process manager, library binds, native vs container measurements, transport evidence, Python and LAMMPS results |
| Compatibility | Input provenance and digest, builder × runtime results, Python runtime and recipe, one- and two-node MPI, per-workload gaps and additional features |
| Operations | Exact successful site settings, approved package source, rollout owner, fallback module and rollback test |
| Security | Host flag, Go and OpenSSL evidence, applicable validation certificate, approved environment and authority decision |
| Recommendation | Supported for specified workloads, blocked with reason, or pending tests. Describe untested features explicitly. |

A single release can have different binaries and provider requirements across distributions. Repeat the checks for the exact package admins will deploy. Run actual site applications before claiming workload parity. Optional MPI timing is a short comparison. Production acceptance needs representative inputs and agreed performance targets.
