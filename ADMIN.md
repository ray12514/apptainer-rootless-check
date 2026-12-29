# Admin evaluation of Apptainer RPMs

A system installation is optional for the user build. The fleet decision is whether a centrally managed package gives users the same tested behavior with less maintenance. See [the privilege and prerequisites table](FLEET.md#what-requires-privileges) and [the Linux evidence](LAB.md).

## Start with the distribution package

Use the site's approved repositories on a disposable or designated test host. Record the offered version, vendor, dependencies, signatures and transaction plan. Check for an existing Singularity installation, setuid subpackages and site-specific config before accepting changes. The main RPM and the optional privileged component are separate upstream. See [Apptainer installation](https://apptainer.org/docs/admin/main/installation.html) and [upstream packaging instructions](https://github.com/apptainer/apptainer/blob/v1.6.1/INSTALL.md).

**Admin only, Enterprise Linux with an approved repository such as an EPEL mirror.** Review the proposed transaction before confirming. Do not add an unapproved repository to production.

```bash
dnf info apptainer
dnf install apptainer
```

**Admin only, SUSE with an approved repository providing Apptainer.** Check the available package name and release on the target product. Skip installation if the repository or candidate is unsuitable.

```bash
zypper info apptainer
zypper install apptainer
```

These commands do not request `apptainer-suid`. Confirm the final installed state. Package availability and crypto build flags vary by platform. A signed RPM identifies its publisher and integrity. It does not confer FIPS approval.

## Test the installed RPM as an ordinary user

Use a fresh checkout from [START-HERE.md](START-HERE.md#1-download-the-kit-and-apptainer) or the existing shared kit. The installed RPM test itself needs neither Go nor an existing private build. It checks the RPM owner and file verification, CLI and starter, version and reported install mode. It then runs a namespace and writable-bind workload. Where no SIF exists and the default fixture is selected, it builds a small local SIF with the package being tested. Existing proof images are reused with their recorded digests.

```bash
source ./site.local.sh &&
export WORKDIR &&
RPM_APPTAINER=/usr/bin/apptainer ./check rpm-test
```

Review any RPM verification differences, including deliberate site configuration changes. A failure means review is required. If the tiny image lacks libraries required by a vendor build, repeat with the same approved SIF as the reference test. For a nested overlay failure, an approved diagnostic can use `RPM_OVERLAY_MODE=driver` with `fuse-overlayfs`. This creates an isolated configuration for that run. Record both the default and the override results. It leaves the installed configuration untouched.

## Build a separate candidate

Use this when the approved repositories do not supply a suitable version or build. [The evaluation spec](scripts/apptainer-site.spec) builds Apptainer 1.6.1 from the verified release, installs under `/opt/apptainer-site/1.6.1`, and places config and state under `/etc/opt/apptainer-site` and `/var/opt/apptainer-site`. It uses `--without-suid` and produces one binary package and a source RPM. It leaves `/usr/bin/apptainer` and the system configuration alone. The package does not bundle the upstream helper collection. Check the target distribution's packages for SquashFUSE, SquashFS tools, FUSE overlay, optional helpers and associated policies.

**Build account, no sudo.** Use a clean matching RPM build environment. Install build prerequisites through normal provisioning, including `rpm-build`, `rpm2cpio`, `cpio`, C compiler, GNU make, Git, binutils, Linux headers, pkg-config, libseccomp development RPM and a site-approved Go 1.26.10+ with cgo. Build separately for each OS family, architecture and crypto configuration. This recipe has been exercised on AlmaLinux 9 x86_64. For SUSE review package names, license metadata, paths, compiler and packaging macros before use.

```bash
source ./site.local.sh &&
export WORKDIR &&
./check fetch &&
./check can-build &&
./check rpm
```

Use the wrapper for the provider checks. A private libseccomp archive does not satisfy RPM BuildRequires. The wrapper uses a new directory under `WORK`, verifies sources, runs the Go probe, builds the source and binary RPMs, checks the binary payload for set-ID modes, capabilities and a privileged starter, examines package scripts, extracts the CLI and starter, inspects their Go metadata and checks the CLI version and non-setuid build setting. Review `files.txt`, `requires.txt`, `scripts.txt` and `packages.sha256` at the printed `rpm_workspace` path. Retain the spec, build log, exact toolchain, package versions and hashes with the approval record.

**Admin handoff.** The candidate is unsigned. Review it, sign it using the site process and publish to a controlled test repository only after authorization. Recompute hashes after signing. Install the approved candidate on a test host using the normal package manager, with signature checks enabled. For example, on EL use the following once the site repository offers it.

```bash
dnf info apptainer-site
dnf install apptainer-site
```

**Back to an ordinary user.** Select the exact new binary and repeat on login and compute with the same SIF.

```bash
source ./site.local.sh &&
export WORKDIR &&
RPM_APPTAINER=/opt/apptainer-site/1.6.1/bin/apptainer ./check rpm-test
```

To compare this package against the private build, start with a fresh `WORK` and set `SYSTEM_APPTAINER=/opt/apptainer-site/1.6.1/bin/apptainer` in the site file before `./check verify`. Export the variable. Compare that run with the distribution package baseline using the same approved SIF and inputs. Do not silently substitute a different system executable into an existing evidence set.

## Rollout decision

Require a reviewed [per-site decision record](FLEET.md#decision-record-for-each-site) covering the actual package, site workloads and security determination. If approved, expose a versioned module that prepends the candidate's `bin` directory. Canary on one login and representative compute nodes first. Preserve the old module, site configuration and rollback instructions. Switch users back to the old module and retest before making the new version the default. On immutable compute nodes update the managed node image using the site's deployment tooling.
