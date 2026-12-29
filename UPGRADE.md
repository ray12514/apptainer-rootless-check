# Moving from Apptainer 1.3.6 to 1.6.1

**Pilot 1.6.1 alongside the site's current release.** A team can maintain one shared MPI and Python base while users store only their changes. Researchers can also package tar archives as data images. Before switching defaults, verify which MPI, fabric and GPU libraries existing workloads actually load.

On **29 December 2026**, [upstream's latest stable release](https://github.com/apptainer/apptainer/releases/latest) was [1.6.1, published 15 December](https://github.com/apptainer/apptainer/releases/tag/v1.6.1). Check [site repositories](PACKAGES.md) separately. See [security fixes and backports](PATCHES.md) and [Go and FIPS history](HISTORY.md) before recommending a package.

## What the survey showed on three releases

These are [lab observations](LAB.md#three-release-builder-comparison). Compare them to the [survey](SURVEY.md#copy-this-block) for each installed module. Help output can omit hidden flags. A listed option still needs an actual workload test.

| Capability | 1.3.6-1 | 1.5.3 | 1.6.1 |
| --- | --- | --- | --- |
| Convert a directory to a SIF and recover the same file | Passed | Passed | Passed |
| Request a user namespace with `exec --userns` | Listed | Listed | Listed |
| Control build compression with `--mksquashfs-args` | Absent | Listed | Listed |
| Exclude selected host variables with `exec --no-env` | Absent | Listed | Listed |
| Request devices with `exec --device` | Absent | Listed | Listed |
| Build from a tar archive with `build --data` and recover the same file | Flag rejected | Blocked by namespace policy | Passed |
| Build changes against a base with `build --overlay` and locate it with `exec --basepath` | Absent | Unlisted | Listed |

The 1.3.6 parser also accepted `exec --overlay`. Attaching an existing overlay is distinct from [building a new image of the differences](https://apptainer.org/docs/user/main/overlay_containers.html).

## What changed for researchers

| Release | Practical gain | What to check locally |
| --- | --- | --- |
| [1.3.6 baseline](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L705-L713) | Already used `fuse-overlayfs` for incompatible sandbox lower layers on Lustre or GPFS. | Compare mounts and helpers for the same sandbox workload on shared and local scratch. |
| [1.4.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L582-L618) | Optional `libsubid` integration for centrally managed subordinate IDs. `--mksquashfs-args` controls CPU use and compression. Multiple `--env-file` inputs let users layer job settings over defaults. | Test a multi-owner recipe and gzip compatibility. Check that the later environment file wins. |
| [1.5.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L390-L440) | `--no-env` excludes selected host variables. OCI registry builds can record source digests and preserve file ownership with PRoot. `--data` packages an existing SquashFS filesystem. | Verify PRoot availability and known non-root owners. Docker archives lack this digest metadata. |
| [1.6.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L35-L92) | `build --overlay` stores changes relative to a shared base. `build --data` accepts tar archives. `archive-src=` can mount an archive directly. | Keep the matching base available on every node. Direct archive mounts need a FUSE archiver. The kit's tar test checks conversion and recovery only. |
| [1.6.1](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L22-L27) | Repairs a 1.6.0 regression affecting relative wildcards and variable expansion in `%files`. | Test a relative `*.py` glob and a variable in another source path. Verify both file contents. |

**MPI.** Starting in [1.5.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L449-L460), glibc containers with `LD_LIBRARY_PATH` unset prefer default library paths over libraries bound into `/.singularity.d/libs`. Check the loaded MPI, provider and transport, then compare timings with a native run in the same allocation.

**Restricted nodes.** [1.6.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L201-L208) defaults to `/var/tmp` for image builds when `/tmp` is tmpfs. Some fakeroot definition builds can fall back to the host PID namespace if mounting `/proc` fails. Compare `./check storage` on login and compute, set [permitted scratch](SITE.md#temporary-storage) and review fallback messages.

**Accelerators.** [1.4.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L642-L647) shifted ROCm runtime and compute libraries to the image. [1.5.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L365-L377) added partial Container Device Interface (CDI) support. [1.6.0](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L115-L166) added configurable GPU library search paths and CDI startup hooks in the non-setuid flow. Run a small calculation with the site's assigned device and verify the library versions and result.

## Patch releases that affect day-to-day use

| Releases | Why the exact patch matters |
| --- | --- |
| [1.4.1–1.4.2](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L535-L574) | 1.4.1 fixed `libsubid` integration and improved archive handling. 1.4.2 restored registry mirror lookup, important on sites with restricted access. |
| [1.4.3–1.4.5](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L500-L533) | 1.4.3 included home in `--contain --workdir` and used `APPTAINER_TMPDIR` for ORAS. 1.4.4 restored read-only ext3 overlays. 1.4.5 kept terminal interrupts in interactive Python from killing FUSE helpers. |
| [1.5.1–1.5.3](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L297-L357) | 1.5.1 and 1.5.2 addressed SquashFS creation failures. 1.5.2 improved Red Hat Go RPM startup diagnostics. 1.5.3 skips PRoot if `ptrace` is unavailable, so inspect resulting owners even when the build succeeds. |
| [1.5.4–1.5.5](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L258-L295) | 1.5.4 fixed mixed-length `APPTAINER_MOUNT` entries. 1.5.5 fixed absolute pull destinations with `APPTAINER_PULLDIR` and raised the Go minimum to 1.26.10. |

## What the kit actually exercised

- **Built SIFs with 1.3.6, 1.5.3 and 1.6.1.** All three [converted a directory and preserved an exact marker](LAB.md#three-release-builder-comparison). Only 1.6.1 recovered the marker from a tar-based data SIF. 1.3.6 rejected `--data`. 1.5.3 stopped at a namespace restriction. The 1.3.6 test covered image creation and inspection only.
- **Compared 1.5.3 and 1.6.1.** The [Linux side-by-side run](LAB.md#side-by-side-comparison) passed 11 of 12 local checks on packaged 1.5.3 and 12 of 12 on private 1.6.1. Repacking a SIF failed on 1.5.3 at a restricted `/proc` mount. Updating SquashFUSE resolved an initial 1.6.1 overlay failure. Both completed two-rank MPI tests on two isolated hosts sharing one VM kernel.
- **Compared two packages of 1.6.1.** [EPEL and a site-built EL RPM](LAB.md#clean-almalinux-build-and-installed-rpms) executed the same SIF. EPEL recovered a file from a tar-based data SIF. The [extracted SUSE CLI](LAB.md#standalone-survey-on-enterprise-linux) started after we supplied its runtime library in user space. The [SUSE RPM transaction check](LAB.md#enterprise-linux-and-suse-package-builds) lacked SquashFUSE, so installation and SIF execution remain open.
- **Reviewed only.** The remaining 1.4.x and 1.5.x releases and 1.6.0 were researched from release records. Container execution on 1.3.6, physical multi-node performance, accelerators, production FIPS approval and site-specific compatibility remain [open tests](LAB.md#still-open-on-site).

## A short site trial

Start with the [one-block survey](SURVEY.md#copy-this-block). It records the selected executable, package and advertised options. Keep a record for each module or node class you want to compare.

After the [paired build and login test](START-HERE.md), choose one scheduler in the shared checkout. Run the jobs separately, adding site flags as required. Check `./check status` after each finishes.

| Purpose | Slurm | PBS |
| --- | --- | --- |
| Existing SIF, binds, temporary overlay and builds with the kit fixture | `./submit slurm local` | `./submit pbs local` |
| New tar-to-data-SIF capability and byte comparison | `./submit slurm feature` | `./submit pbs feature` |
| One-node and two-node MPI after [MPI setup](RESEARCH.md#optional-native-and-container-mpi-timing) | `./submit slurm both` | `./submit pbs both` |

**Read builder and runtime results separately.** The kit checks for [`--mksquashfs-args`](https://github.com/apptainer/apptainer/blob/v1.4.0/cmd/internal/cli/build.go#L199-L204) before using it with an older reference. Without it, [1.3.6 defaults to all available CPUs](https://github.com/apptainer/apptainer/blob/v1.3.6/pkg/util/apptainerconf/config.go#L532-L538) for compression. Use enforced allocation limits. A reference that lacks tar input can still run ordinary SIFs. Keep both logs and distinguish missing options from helper failures.

**Try a shared Python base.** First validate the [full offline Python derivative](RESEARCH.md#build-a-python-derivative-offline). Build the same definition to a fresh destination with [`build --overlay`](https://apptainer.org/docs/user/main/overlay_containers.html). For a `localimage` base, pass `--basepath` pointing to the matching base SIF at execution. Compare package imports, output and disk usage across both layouts. Keep the complete SIF for older runtimes.

Record known-good workflows, missing helpers, affected versions and a rollback plan in the [site decision record](FLEET.md#decision-record-for-each-site).
