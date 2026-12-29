# What the Linux rehearsal established

**28–29 December 2026** · Linux x86_64 environments on Docker Desktop's Linux 6.12.76 VM

## Prebuilt EPEL RPM in a private directory

On 29 December the [signed EPEL 9 package](RPM-DISCOVERY.md#what-the-command-gets) was tested separately from the managed RPM tests. AlmaLinux 9.8 supplied RPM, GNU cpio, shell utilities and runtime libraries. UID 1001 ran offline with zero effective capabilities, no privilege elevation, and the outer lab configured for FUSE and nested user namespaces. The host FIPS flag was unavailable. The production command stopped at its policy check as expected.

The [separate offline rehearsal](tests/epel9-lab.sh) verified the pinned key and RPM, RSA/SHA-256 signature and extracted file digests. The unmodified CLI reported `1.6.1-1.el9` and `APPTAINER_SUID_INSTALL=0`. It located the private starter, configuration and session directory and created a plain SIF. The package default failed with `exec /bin/sh failed: invalid argument`. A temporary FUSE overlay configuration ran the same SIF, preserved UID 1001, changed both namespace IDs and returned the writable bind challenge. The default remains a failure. This nested lab observation does not resolve a physical host's FIPS behavior or certify an upgrade.

The [discovery tests](tests/rpm-discovery.sh) and [report tests](tests/discovery_record.py) use simulated trial data for rejection, comparison, standalone mode and historical attribution. They are separate from the signed package run.

## Standalone survey on enterprise Linux

The [single paste](SURVEY.md#copy-this-block) ran in interactive Bash with simulated tool availability, an older compiler, a backported flag and a separate private work directory. The [same script](survey.sh) produced a private report as an ordinary user on clean AlmaLinux 8.10, Red Hat UBI 9.9 and SLES 15 SP7 images without Apptainer or Go. A separate AlmaLinux 9.8 trial observed executable `nodev` work storage and a `noexec` `/tmp`. No network access was available during these surveys.

We then tested the extracted CLI and configuration from each [evaluation RPM](#enterprise-linux-and-suse-package-builds) on its corresponding base. UBI reported 1.6.1 immediately. On minimal SLES the survey identified a missing runtime library, `libseccomp.so.2`. In a separate staging step, UID 65534 used SUSE's SLE_BCI repository to download `libseccomp2-2.5.4-150400.4.3.1.x86_64`. Its RPM signature and digests passed `rpm -K`. With the extracted library in a private directory on the process library path, the offline survey read version 1.6.1, `APPTAINER_SUID_INSTALL=0` and all seven selected help flags on SLES.

This demonstrates a user-space library fix for the extracted CLI. It does not register an RPM dependency, install the package, test a SIF launch on SLES or establish FIPS compliance. A managed installation still needs dependency resolution through the site's package manager.

## Three-release builder comparison

On 29 December the [standalone survey](SURVEY.md) and [offline builder comparison](tests/builders.sh) ran under UID 65534 in an isolated Debian 12 environment with networking disabled, all capabilities dropped and no privilege elevation. The test used one input directory and one gzip tar archive with the same marker. For each successful build it extracted the SquashFS partition from the SIF and compared the file byte for byte. The test environment supplied SquashFS tools. No privileged starter or running container was needed for the successful conversions.

| Actual CLI | Directory to SIF | Tar to data SIF | Selected options in help |
| --- | --- | --- | --- |
| Upstream 1.3.6-1 | Exact match | Rejected `--data` | `exec --userns` present. No `build --mksquashfs-args`, `build --overlay` or `exec --basepath`. |
| Packaged 1.5.3 | Exact match | Blocked at namespace creation | Adds `--mksquashfs-args`, `--data`, `exec --no-env` and `exec --device`. |
| Site evaluation 1.6.1 | Exact match | Exact match | Also lists `build --overlay` and `exec --basepath`. |

The harness returned failure overall to preserve both nonzero results. The 1.5.3 diagnostic does not establish how it would behave under another policy. The [1.6 release history](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L35-L92) documents the addition of tar input. [Container execution and MPI](#side-by-side-comparison) were tested separately on 1.5.3 and 1.6.1. We have no 1.3.6 execution result, site FIPS approval or physical-cluster measurements from this experiment.

The 1.3.6 CLI and configuration came from [the upstream RPM](https://github.com/apptainer/apptainer/releases/tag/v1.3.6). Its SHA-256 matched the [published checksum](https://github.com/apptainer/apptainer/releases/download/v1.3.6/sha256sums) `1890dd3df87b06b0a9b2845b81b5709c0033fcca5673b03cc69ce9cb755e9605`. A separate AlmaLinux 9.8 parser check confirmed the unsupported build flags. The 1.6.1 CLI came from the UBI evaluation RPM below. Both RPMs were extracted for this comparison. This experiment did not install them or validate signatures.

| CLI | SHA-256 of tested executable |
| --- | --- |
| 1.3.6-1 | `6ef98814c7ac6d35d8a3a05c7b467003d928856e425ba804d7dfafcf59c4e7a9` |
| 1.5.3 | `2cbfdcbc53a0a1eb56a1327cc42c4cfbdb48beaa03b9a26547df9e4556d3b673` |
| 1.6.1 | `45524618c7422e77db9a17cc55d2f2eaeb6144630a260e4b493b4c31f56ab466` |

For a repeat in a CPU-limited lab, pass trusted absolute CLI paths as separate arguments to `bash tests/builders.sh`. It prints the private evidence directory and each exit status. On production systems use the [site trial](UPGRADE.md#a-short-site-trial) and keep the FIPS checks enabled.

## Older default Go and private build tools

An isolated, disconnected Linux environment started with Go 1.25.13 on PATH and no visible libseccomp development metadata. The [host survey](ASSESS.md) flagged the compiler as too old for Apptainer 1.6.1. The source preflight rejected it. UID 1001 then built private libseccomp 2.6.2 and selected the staged Go 1.26.12 toolchain. The C link check, source checks and native FIPS probe passed. The shell still reported the original Go 1.25.13 afterward.

The lab lacked a host FIPS flag. This was a lab-only source preflight with the gate disabled. It did not build a second Apptainer or qualify a production host. Direct container execution was still blocked. This separates the [toolchain upgrade path](HISTORY.md#first-survey-on-an-older-system) from kernel and device access.

## Offline RPM and FIPS comparison

With networking disabled and no effective capabilities, an ordinary account [inspected the actual RPMs](RPM-FIPS.md). All six CLI and starter files agreed with their SHA-256 records. The inspection found distinct profiles for the same Apptainer release.

| Apptainer 1.6.1 package | Compiler in CLI and starter | Compiled setting |
| --- | --- | --- |
| EPEL `apptainer-1.6.1-1.el9.x86_64` | Red Hat Go 1.27.4-1.el9_9 | `strictfipsruntime` and `fips140=auto` |
| Lab UBI 9.9 `apptainer-site` | Upstream Go 1.26.12 | `fips140=on` |
| Lab SLES 15 SP7 `apptainer-site` | Upstream Go 1.26.12 | `fips140=on` |

All three recorded `GOFIPS140=v1.0.0-c2097c7c`. The EPEL RPM passed the package signature and digest check. Its SHA-256 was `12c3dced22270b2af8a1169cec939e754c9d9946f52ae8d19efda07a19ae6bcf`. The installed EPEL CLI and starter matched the files in that RPM. The two site RPMs were unsigned.

In the disconnected AlmaLinux 9 environment the [vendor simulation](RPM-FIPS.md#optional-disconnected-lab-rehearsal) used the same Red Hat Go 1.27.4 patch as the EPEL binaries. The native probe reported inactive on the ordinary kernel and active under the vendor's positive host-detection test. It returned the expected SHA-256 for `abc`. Under simulation the installed CLI reported `1.6.1-1.el9` and non-setuid mode. The normal site gate rejected the simulation override in a separate negative test. The probe measures its own process. The rehearsal did not exercise the starter inside an image or demonstrate which provider the CLI actually used for a cryptographic operation.

## Enterprise Linux and SUSE package builds

On 29 December we used separate clean [Red Hat UBI 9](https://developers.redhat.com/articles/ubi-faq) and [SUSE Linux Enterprise 15 SP7 base images](https://registry.suse.com/repositories/suse-sle15sp7). An administrator provisioned build tools from each base's own repositories. Each offline build ran as UID 1001 with zero effective capabilities, no network, no FUSE device and no previous Apptainer installation. The kernel did not expose the FIPS flag. These lab-only builds kept the Go probe and binary checks enabled with upstream Go 1.26.12. The results cannot establish a site's FIPS approval, vendor Go behavior, or policy on physical Cray nodes.

Both targets used the same verified [Apptainer 1.6.1 source release](https://github.com/apptainer/apptainer/releases/tag/v1.6.1). The [site spec](scripts/apptainer-site.spec) builds a separate package under `/opt`. These are unsigned evaluation outputs. Their identifiers are included for traceability. The repository contains the build instructions and tests only.

| Environment | Observed result | Follow-up |
| --- | --- | --- |
| UBI 9.9 | Built source and binary RPMs. The binary payload audit passed and the CLI reported non-setuid mode. | The local transaction test reported missing `squashfs-tools` and `squashfuse` on this minimal builder. |
| AlmaLinux 9, separate EL environment | The same UBI-built binary passed `./check rpm-plan` with both helpers provisioned. The RPM database still showed no site package installed after the test. | See the separate installed package exercise below. |
| SLES 15 SP7 | The first transaction check exposed a dependency naming difference. Rebuilt from clean sources using the SUSE package name `squashfs`. Both RPMs were created and the binary passed its payload and non-setuid checks. | With SUSE's `squashfs` installed the only remaining dependency error was `squashfuse`. No installation or SIF run on SLES. Check the approved site channels for the helper. |

SHA-256 identifiers for the evaluated packages

```text
efe43a9fc5107f78956f8370c8726d4a9048727fe60e56af140f5df41e61e4eb  UBI9/apptainer-site-1.6.1-1.el9.x86_64.rpm
656032c91bbcb7e0080ed2942b077150aba1d9a7411e0346e3b3931fb3e78626  UBI9/apptainer-site-1.6.1-1.el9.src.rpm
15557795b9361382072d5a6e988567584de2ce20a01ee04393798af8e6e113d7  SLES15SP7/apptainer-site-1.6.1-1.x86_64.rpm
c7f4757406a3f82d1c177b9c29a8c726db81ad8f9e9606ec3d3770fccb4da3fd  SLES15SP7/apptainer-site-1.6.1-1.src.rpm
```

The EL repository check on AlmaLinux 9 reported `apptainer-1.6.1-1.el9.x86_64` from EPEL. The refreshed SUSE BCI repository returned no match for `apptainer` or `squashfuse`. That limited repository supplied `squashfs-4.6.1-150300.3.3.1`. Run [the inventory](PACKAGES.md) on each site to check its actual configured channels, mirrors and custom versions.

The SUSE assessment demonstrated the separation of concerns. The lab flagged compiling and building RPMs as `LAB_ONLY` while direct SIF execution was `BLOCKED`. With the default production host policy, the missing FIPS flag blocked readiness even after installing SquashFS. Neither assessment launched a production job.

### MPI and application checks

The [MPI program](src/mpi.c) ran with two local ranks under MPICH 4.0.2 on Linux. It verified the sum of 3, reported the linked MPI and mapped libraries, completed the latency and throughput checks and rejected a two-host request on a single host. Open MPI 5.0.10 on macOS also passed local correctness and timing checks. These measurements describe a local test environment.

Separately, two local Linux MPI ranks ran [the LAMMPS input](src/lj.in) natively. The calculation completed ten steps with 384 atoms and reported energy `-6.07565873326`. Test fixtures covered dispatch, mismatched energy, digest changes, duplicate calculations and incorrect placement. The new LAMMPS container jobs, Python derivative SIF, site CA chain, fabric selection and actual cluster performance still need site validation.

## Clean AlmaLinux build and installed RPMs

On 29 December the AlmaLinux 9 x86_64 build environment had no Apptainer on PATH and `rpm -q apptainer` reported it absent. UID 1001 had no effective capabilities, no network and no FUSE device. The outer runtime denied `unshare -Ur -m true`. [The source build check](FLEET.md#first-install-on-a-fresh-host) still reported `existing_apptainer=absent` and `PASS can-build`. This separates the ability to compile from permission to execute a container.

The unprivileged account compiled Apptainer 1.6.1 and produced an [evaluation RPM and source RPM](ADMIN.md#build-a-separate-candidate) using the verified release and upstream Go 1.26.12. The first audit tried to open the future installation's configuration under `/etc/opt`. It stopped before installation. The corrected audit used the configuration extracted from the package. Rechecking that payload and its CLI, starter, privilege bits and Go metadata succeeded.

In a separate disposable AlmaLinux environment the admin step installed the distribution's `apptainer-1.6.1-1.el9.x86_64` from EPEL without `apptainer-suid`. The isolated lab also installed the locally built, hash-checked `apptainer-site-1.6.1-1.el9.x86_64` under `/opt`. Both packages remained available. These are two packages of the same release.

The nested runtime test enabled FUSE and namespaces in the outer lab, with no network, no effective capabilities and no-new-privileges. The default EPEL overlay path built a SIF but its shell failed with `invalid argument`. With a per-run FUSE overlay driver, UID 1001 used the site package to create a SIF, then executed the same bytes through both packages. The digest before and after was `92e5c3f8665ef17e9ff0dae4ea942456072f579dcab682532c1c49014ac4d0d6`. Both reported `APPTAINER_SUID_INSTALL=0`, preserved UID 1001, changed both namespaces, returned the bind challenge and printed `PASS rpm-test`. The EPEL binary also recovered a known file byte for byte from a tar-based data SIF.

With CPython 3.11.13 and the EPEL runtime, installing the staged idna 3.22 wheel into a writable bind succeeded. The default definition build failed when the nested environment denied `newgidmap`. The single-UID option built a new SIF offline. The resulting workload imported `/opt/packages/idna/__init__.py`, passed the functional check and ran as UID 1001. This exercise used the recipe functions with the installed runtime. Both directions of the full distribution matrix and scheduler submissions were tested with simulated commands. The three public base image pulls and actual cluster jobs still require on-site tests.

The lab used the explicit lab-only host gate setting because its kernel did not expose the host FIPS flag. The native Go probe ran in FIPS mode. These unsigned locally built RPMs are evaluation artifacts only. The kit publishes the recipe and checks. This evidence does not approve a deployment, cover SUSE or attest to a Cray site's crypto configuration.

## Isolated probe linkage

An offline Linux test used a compiler wrapper that added a test-only shared library to a Go 1.26.12 probe. With the module directory visible the original probe passed. Without that directory the loader reported `libproofextra.so => not found`. Using the [separate GCC probe](START-HERE.md#cray-xpmem) removed the dependency. The new probe ran without that directory and reported native FIPS mode enabled and the expected SHA-256 result. The original file hash and compiler setting were unchanged.

This test simulated an extra dependency. It used upstream Go and did not use Cray hardware, a Cray module, Red Hat Go or the site SIF. The on-site loader, greeting and paired login checks are still required.

## OpenSSL inside the SIF

The [OpenSSL proof](START-HERE.md#test-the-openssl-image) was assembled from an AlmaLinux 9 filesystem with OpenSSL 3.5.5 and its FIPS provider. The embedded probe was compiled with the signed EL9 Red Hat Go 1.26.10 toolchain. The VM lacked a host FIPS flag, so this isolated test required OpenSSL FIPS in the probe process and used the kit's lab-only host setting. The kit does not set a process override on site.

With `libcrypto.so.3` omitted, the shell started but the probe failed to initialize OpenSSL. With the library included, the same probe reported `openssl_fips_enabled=true` and verified the OpenSSL SHA-256 implementation. The private runtime printed the cow and `hello_uid=1001`. The system 1.5.3 and private 1.6.1 runtimes both returned `inside_image_fips_probe=passed` and matched on the namespace and writable-bind check. Both SIF digests verified. The original minimal SIF remained available.

This was a split lab test. The EL9 files were staged separately and packed using the private Apptainer built on Debian with upstream Go 1.26.12. The lab used FUSE overlay and a `noexec` mount on `/tmp`. Editing the live lab script during the build interrupted its final status line after installation. An unchanged script snapshot verified the installation hashes and version and passed image creation, hello and login. This exercise does not establish startup with a Red Hat-built starter on a FIPS-enabled cluster, or formal compliance.

## Version recovery inside a clone

Using the default `work/` inside a Git clone, Apptainer's unmodified `mconfig` wrote the enclosing kit revision `465a788` into the Makefile, although the verified source archive contained `VERSION=1.6.1`. Earlier lab builds placed `WORK` outside the clone and missed this case.

The [recovery test](START-HERE.md#recover-an-unexpected-apptainer-version) used that real Makefile and a simulated failed installation reporting its value. A second checkout updated with `git pull --ff-only` recognized the earlier commit and printed `version_issue=kit-git`. The old installation and probe remained intact during compilation. The backup copies matched the originals byte for byte.

The replacement was a full Apptainer build from the verified archive. UID 1001 built and installed it using upstream Go 1.26.12, private libseccomp and executable `WORKDIR` scratch with `/tmp` mounted `noexec`. The installed CLI and `buildcfg PACKAGE_VERSION` both reported `1.6.1`. The check found no file capabilities, and `APPTAINER_SUID_INSTALL=0`. A second recovery attempt stopped without changing the recorded files. The replacement built a SIF and verified its digest.

The lab VM lacked the host FIPS flag, so this rehearsal used `REQUIRE_HOST_FIPS=0`. It covered version selection, recovery, installation and SIF creation. On-site FIPS, login and compute checks remain separate.

## Build with noexec on tmp

On 29 December the lab mounted `/tmp` with `noexec`. A Go test run failed with `fork/exec /tmp/go-build…/exe/fips: permission denied`. The same program ran after selecting private scratch under [`WORKDIR`](START-HERE.md#build-with-workdir). Directing scratch back to the restricted mount made the kit stop before compilation. The mount stayed `noexec` throughout.

| Check | Observed result |
| --- | --- |
| Compiler scratch | Go created its temporary build tree inside the private directory under `WORKDIR`. Build and image stages each cleaned up their own directory. |
| Existing dependencies | Private libseccomp 2.6.2 headers, static library and pkg-config metadata retained their original SHA-256 checksums. |
| `PASS build` | UID 1001 built Apptainer 1.6.1 with upstream Go 1.26.12. CLI and starter were owned by UID 1001 with mode 0755. `APPTAINER_SUID_INSTALL=0`. |
| Installation audit | No set-ID files. With `getcap` unavailable, a separate extended attribute scan found no `security.capability` on the 237 installed regular files. |
| `PASS image` | UID 1001 built a local SquashFS SIF. Its SHA-256 verified against `87e98d58452224278b1dbb0283c0e5ca5f7bf17e7165d58eb8914d286782c84b`. |

The lab provided a local account record for the test UID. No administrator privileges were used for compilation, installation or SIF creation. The VM lacked the host FIPS flag, so the default host check stopped as expected and the lab used `REQUIRE_HOST_FIPS=0` for these build tests only. The container restricted user namespace creation. This run covered build and image creation. It did not exercise a login or compute workload.

## Red Hat Go 1.26.10 provider probe

The signed AlmaLinux 9.8 Go RPMs reported `go1.26.10 (Red Hat 1.26.10-1.el9_8)`. The original native-only check printed `go_fips_enabled=false module=v1.0.0` even when the process requested OpenSSL FIPS. The compiled settings included cgo, `strictfipsruntime` and `GOFIPS140=v1.0.0-c2097c7c`, with no native FIPS-on default.

The revised probe ran as UID 1001 on AlmaLinux 9 with the OpenSSL 3.5.5 FIPS provider installed. It rejected the inactive backend. With OpenSSL FIPS required for the isolated test process, it reported `openssl_fips_enabled=true go_native_fips_enabled=false` and verified both the vendor OpenSSL SHA-256 implementation and the expected digest. Upstream Go 1.26.12 separately passed the native probe.

The lab VM lacked the kernel FIPS flag. The default `./check fips` correctly stopped there. These separate provider tests do not establish host compliance or a Red Hat Go build of Apptainer on a qualified system. Use [Check Go FIPS](START-HERE.md#check-go-fips) on site.

## Build without system libseccomp development files

On 29 December the compiler reproduced `seccomp.h: No such file or directory`. The system Apptainer was available and `pkg-config` could not find libseccomp. UID 1001 built a private static libseccomp 2.6.2. Apptainer 1.6.1 then configured with `libseccomp+headers... yes`, passed the installation checks, built a SIF and matched the system runtime in `./check login`. Neither the CLI nor the starter required a shared libseccomp at runtime.

The first library build had a locally compiled `gperf` available. A separate [two-archive run](START-HERE.md#fix-a-missing-seccomph) used only the Apptainer and libseccomp releases, with no network access or `gperf` available. It passed `./check seccomp` and `./check verify`. The two static libraries were byte-identical after removing debug information. Apptainer's vendored Go bindings linked to the second library and correctly resolved the `read` syscall. Both runs used Go 1.26.12 and the lab-only `REQUIRE_HOST_FIPS=0` setting because the VM lacked the host flag.

## Login check from the browser instructions

The [paste block](PASTE.md) recreated 21 files in interactive Bash. A clean offline build following [START-HERE.md](START-HERE.md) used staged Go 1.26.12 and the Apptainer 1.6.1 release source. UID 1001 owned the CLI and starter. Both had mode 0755 and the build reported `APPTAINER_SUID_INSTALL=0`. The same user created `proof.sif` from local programs.

| Login check | System 1.5.3 | User 1.6.1 | Result |
| --- | --- | --- | --- |
| Host UID preserved, new user and mount namespaces, writable bind round trip | PASS | PASS | MATCH |

The successful login check used a single SIF with SHA-256 `81c6e40661439ce5a4a4db394fc96202008858489dc79ad6057cde1f9fb7a013`. A deliberate attempt before creating the image stopped as expected. Neither attempt built an image or launched MPI. This was a single-host rehearsal. The lab selected the FUSE overlay driver. Its missing host FIPS flag stopped the default check, so the rehearsal used `REQUIRE_HOST_FIPS=0`. The Go probe and binary metadata checks remained enabled.

## Side-by-side comparison

UID 1001 built Apptainer 1.6.1 from source in a private directory and ran the same workloads with a separately provisioned Apptainer 1.5.3 under `/usr`. Both reported `APPTAINER_SUID_INSTALL=0`. The account built a local SIF and ran it without sudo. The UID stayed 1001 while the user and mount namespace IDs changed. The host FIPS flag was unavailable. These lab runs explicitly set `REQUIRE_HOST_FIPS=0`.

| Workload group | Packaged 1.5.3 | User 1.6.1 |
| --- | --- | --- |
| Local SIF creation, execution, repacking, binds, temporary overlay and Python | 11/12 | 12/12 |
| Existing Python SIF selected by digest, no image build | 10/10 | 10/10 |
| One host including Python and two connected MPI ranks | 11/11 | 11/11 |
| Two isolated Docker hosts including one MPI rank each | 8/8 | 8/8 |

The groups repeat some checks. In both MPI runs each rank received its peer's value and the sum was 3. The two Docker hosts shared one VM and kernel. Each launched a real MPI process inside Apptainer. The additional application case used a locally generated Python SIF with a separate arithmetic assertion.

**The one remaining failure** occurred on 1.5.3 during extraction for the SIF-to-SIF rebuild. The nested `/proc` mount returned `operation not permitted`. Both versions successfully built and executed a SIF from the same directory. The local comparison returned a nonzero status to preserve the reference failure.

**A missing capability surfaced on the first pass.** With the distribution's SquashFUSE 0.1.105, writing under `--writable-tmpfs` failed only on the user build. Building SquashFUSE 0.6.5 as the ordinary user and selecting it for that runtime resolved the failure. The disposable reference image was provisioned with `enable overlay = driver`. The user build used `OVERLAY_MODE=driver`. The kit leaves system configuration untouched.

**Inventory differences still matter.** Only the packaged installation supplied `fuse2fs`, `gocryptfs` and `proot` in the discovered paths. The reference listed one additional option, `--build-config`. Both accepted it, though 1.6.1 hid it from help. The user build advertised 22 additional command or option entries. The results establish coverage for the workloads shown. They leave encrypted images, EXT filesystems, GPUs and other site features open.

SHA-256 identifiers for the side-by-side run

```text
2cbfdcbc53a0a1eb56a1327cc42c4cfbdb48beaa03b9a26547df9e4556d3b673  system apptainer
35f2045a8e417ed90b7e9989c3f89350b8e99913226509e9f53c11d76f6cdc32  user apptainer
a4c0a8d1d0bf318d1bd66e241dc29b60b99d2489d5f761b094015ae507fc9d85  user starter
64b2f53f6c583c2747f75b77ec5571dcde148e66457b28b62ec2823f8bef4424  private squashfuse_ll
f8046d5725aad992ec4f6f87e108e2639ea72cef204606d1dfea4bdeefca534a  proof.sif
1896b615d1cac59e9eb3b78fded2d7e22b69a753b91f50658adb8b94cdaca4d4  python.sif
```

## Earlier standalone run

An ordinary Linux account built Apptainer from the verified source release, created two local SIF images, ran a shell and Python, and completed a two-rank MPI exchange. The test required preconfigured user namespaces and FUSE. The account never invoked sudo. No system Apptainer was on PATH.

| Check | Observed result |
| --- | --- |
| Build | Apptainer 1.6.1, Go 1.26.12, offline build as UID 1001. Both the CLI and starter were owned by UID 1001 with mode 0755. |
| Privileges | `APPTAINER_SUID_INSTALL=0`. No privileged starter, set-ID files or file capabilities in the prefix. Effective capabilities were zero and `NoNewPrivs` was 1. |
| Go | The probe reported `go_fips_enabled=true module=v1.0.0`. Both installed binaries recorded `GOFIPS140=v1.0.0-c2097c7c` and `DefaultGODEBUG=fips140=on`. |
| Host FIPS | Unknown. The VM did not expose the host flag. The default host gate rejected it. Lab runs used `REQUIRE_HOST_FIPS=0`. |
| SIF execution | UID 1001 stayed unchanged. Both namespace IDs changed and the writable bind challenge passed. The root filesystem reported `fuse.fuse-overlayfs`. |
| Python | CPython 3.11.2 installed and imported idna 3.22 from a private directory offline and after an HTTPS download. The Debian bundle loaded 142 CAs. |
| One host | Two MPICH ranks exchanged 1 and 2, then reduced to 3. Requesting two distinct hosts on the same host failed as intended. |
| Two isolated hosts | One rank in each of two Docker containers, each running the new Apptainer inside it. Distinct hostnames and network namespaces, MPICH over TCP, correct exchange and sum of 3. Both shared the same physical computer and kernel. |

### Conditions that changed the result

The lab base image was provisioned separately with development libraries, MPICH, SquashFS and FUSE tools. Docker's default policy blocked the namespace probe and had no FUSE device. The disposable outer containers ran as UID 1001 with all capabilities dropped and no-new-privileges set. They exposed `/dev/fuse` and used a container-specific seccomp exception to allow nested namespaces. This setup did not change cluster policy or the Mac's system configuration.

A private build umask initially left image directories inaccessible. The image generator now gives directories normal traversal permissions while keeping the staging area private. Kernel overlay execution then returned `invalid argument`. The successful runs selected `OVERLAY_MODE=driver` and used the distribution's SquashFUSE and fuse-overlayfs. The test did not need a system Apptainer installation, fakeroot, newuidmap or newgidmap.

UCX's default local shared-memory transport could not open peer file descriptors across separate user namespaces. The one-host lab used `UCX_TLS=sysv,self,tcp`. The two-host lab used `UCX_TLS=tcp,self` over an isolated internal bridge. MPICH Hydra launched the ranks manually. The same executable and image digests were checked on both hosts.

### Standalone build identifiers

These SHA-256 values identify this run. Different absolute prefixes or build inputs can change the output.

```text
0cd5ec3e774a0f18dba05563a3497b598ae7a364915c68d7a4a42c3dcbefaf7b  apptainer
b3e220596be20237ea1c7ec42682a6912c913158a52bc3647866b2997b76921b  starter
a3ca8bde24e2d22b7807c702cbd373e1480084f94bd295985f47f6959e0af799  proof.sif
```

## Still open on site

Repeat on the actual RHEL or SUSE login and compute hosts. Check the site-approved Go and FIPS configuration, permissions, trusted CA bundle, shared storage, scheduler allocation and native MPI fabric. Slurm and PBS command construction was tested with mock front ends. No production scheduler job ran, and no DoD-specific trust chain or formal FIPS assessment was available in the lab.
