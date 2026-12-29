# Admin evaluation of Apptainer RPMs

A system installation is optional for the user build. The fleet decision is whether a centrally managed package gives users the same tested behavior with less maintenance. See [the privilege and prerequisites table](FLEET.md#what-requires-privileges) and [the Linux evidence](LAB.md).

## Start with the distribution package

**Before any system transaction**, [test the signed prebuilt RPM under an ordinary account](RPM-DISCOVERY.md). Reuse the paired SIF or start on a fresh host with the package alone. Keep the private extraction results separate from the managed installation checks below.

Start with [the host assessment](ASSESS.md) and [the native RPM inventory](PACKAGES.md). Run the following as a normal user in the kit checkout, preserving the local site settings. Record the binary selected by the site's environment even when no RPM owns it. The locally visible edition can differ from [upstream releases](https://github.com/apptainer/apptainer/releases).

```bash
source ./site.local.sh && export WORKDIR && ./check packages
```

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

Before evaluating the package as a runtime, [check the actual CLI and starter build records](RPM-FIPS.md). Compare the system package, any custom rebuild and the candidate using their own digests. [HISTORY.md](HISTORY.md) explains why a host's current Go version cannot explain an earlier RPM build on its own.

## Test the installed RPM as an ordinary user

Use a fresh checkout from [START-HERE.md](START-HERE.md#1-download-the-kit-and-apptainer) or the existing shared kit. The installed RPM test itself needs neither Go nor an existing private build. It checks the RPM owner and file verification, CLI and starter, version and reported install mode. It then runs a namespace and writable-bind workload. Where no SIF exists and the default fixture is selected, it builds a small local SIF with the package being tested. Existing proof images are reused with their recorded digests.

Use the same [installed CLI selection](RPM-FIPS.md#inspect-the-installed-package) for both checks. The kit checks `RPM_APPTAINER` first, then `SYSTEM_APPTAINER`, then `PATH`. Compare the `package_cli=installed` path and digest with the metadata log.

```bash
source ./site.local.sh && export WORKDIR &&
./check rpm-test
```

Review any RPM verification differences, including deliberate site configuration changes. A failure means review is required. If the tiny image lacks libraries required by a vendor build, repeat with the same approved SIF as the reference test. For a nested overlay failure, an approved diagnostic can use `RPM_OVERLAY_MODE=driver` with `fuse-overlayfs`. This creates an isolated configuration for that run. Record both the default and the override results. It leaves the installed configuration untouched.

## Build a separate candidate

Use this when the approved repositories do not supply a suitable version or build. [The evaluation spec](scripts/apptainer-site.spec) builds Apptainer 1.6.1 from the verified release, installs under `/opt/apptainer-site/1.6.1`, and places config and state under `/etc/opt/apptainer-site` and `/var/opt/apptainer-site`. It uses `--without-suid` and produces one binary package and a source RPM. It leaves `/usr/bin/apptainer` and the system configuration alone. The package does not bundle the upstream helper collection. Check the target distribution's packages for SquashFUSE, SquashFS tools, FUSE overlay, optional helpers and associated policies.

**Build account, no sudo.** Use a clean matching RPM build environment. Provision `rpm-build`, `rpm2cpio`, `cpio`, GCC, GNU make, Git, binutils, Linux headers, pkg-config, libseccomp development RPM and a site-approved Go 1.26.10+ with cgo. Build separately for each OS family, architecture and crypto configuration. [Lab results](LAB.md#enterprise-linux-and-suse-package-builds) describe tests on Red Hat UBI 9 and SLES 15 SP7 base images. On SUSE the spec uses `squashfs` when the distribution defines `suse_version`. EL uses `squashfs-tools`. Both require `squashfuse`. Verify that the target repositories provide the runnable helpers.

Use a fresh private `WORK` on the build host. Stage sources on the connected node with `./check fetch` if necessary. The build assessment runs the same source probes as `can-build`. Continue only after reviewing the `source-build` and `rpm-build` rows. Where compute nodes are approved as builders, use `./submit slurm assess-build` or `./submit pbs assess-build` for the survey.

```bash
source ./site.local.sh && export WORKDIR && ./check assess build
```

```bash
source ./site.local.sh &&
export WORKDIR &&
./check can-build &&
./check rpm
```

Use the wrapper for the provider checks. A private libseccomp archive does not satisfy RPM BuildRequires. The wrapper uses a new directory under `WORK`, verifies sources, runs the Go probe, builds the source and binary RPMs, checks the binary payload for set-ID modes, capabilities and a privileged starter, examines package scripts, extracts the CLI and starter, inspects their Go metadata and checks the CLI version and non-setuid build setting. Review `files.txt`, `requires.txt`, `scripts.txt` and `packages.sha256` at the printed `rpm_workspace` path. Retain the spec, build log, exact toolchain, package versions and hashes with the approval record.

## Check local dependencies before installation

With one audited site RPM in `WORK`, run this as the regular account on the target host. It checks the recorded digest, RPM metadata, native architecture and a local `rpm -U --test` transaction. It never downloads dependencies or installs anything.

```bash
source ./site.local.sh && ./check rpm-plan
```

For multiple builds or an approved distribution RPM downloaded separately, supply the absolute file path and SHA-256 from a trusted record.

```bash
./check rpm-plan /absolute/path/to/package.rpm replace_with_trusted_lowercase_sha256
```

A missing dependency means it is absent from the local RPM database. The package manager may be able to resolve it from approved repositories. Ask the administrator to check repository availability, policy restrictions and signature trust. Keep the plan separate from the actual installation. Never force the transaction or skip dependencies.

## Admin handoff

The candidate is unsigned. Review it, sign it using the site process and publish to a controlled test repository only after authorization. Recompute hashes after signing. Install the approved candidate on a test host using the normal package manager, with signature checks enabled. On EL use the following once the site repository offers it.

```bash
dnf info apptainer-site
dnf install apptainer-site
```

On SUSE use the corresponding approved repository.

```bash
zypper info apptainer-site
zypper install apptainer-site
```

**Back to an ordinary user.** Select the exact new binary for both checks. A candidate at a different path from the verified reference is logged as `separate-evaluation`. Inspect the metadata where Go is available, then repeat the execution test on login and compute with the same SIF.

```bash
source ./site.local.sh &&
RPM_APPTAINER=/opt/apptainer-site/1.6.1/bin/apptainer ./check rpm-fips installed
```

```bash
source ./site.local.sh &&
export WORKDIR &&
RPM_APPTAINER=/opt/apptainer-site/1.6.1/bin/apptainer ./check rpm-test
```

To compare this package against the private build, start with a fresh `WORK` and set `SYSTEM_APPTAINER=/opt/apptainer-site/1.6.1/bin/apptainer` in the site file before `./check verify`. Export the variable. Compare that run with the distribution package baseline using the same approved SIF and inputs. Do not silently substitute a different system executable into an existing evidence set.

## Rollout decision

Require a reviewed [per-site decision record](FLEET.md#decision-record-for-each-site) covering the actual package, site workloads and security determination. If approved, expose a versioned module that prepends the candidate's `bin` directory. Canary on one login and representative compute nodes first. Preserve the old module, site configuration and rollback instructions. Switch users back to the old module and retest before making the new version the default. On immutable compute nodes update the managed node image using the site's deployment tooling.
