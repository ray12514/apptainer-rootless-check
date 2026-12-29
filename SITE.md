# Site preparation and troubleshooting

## Platform requirements

The [upstream source installation guide](https://github.com/apptainer/apptainer/blob/v1.6.1/INSTALL.md) lists packages for RHEL derivatives and SLE/openSUSE. Ask for existing modules or preinstalled prerequisites where necessary. The kit does not run a package manager on the host.

| Stage | Requirements and boundaries |
| --- | --- |
| Build | Linux, Bash, GNU make and utilities, GCC, binutils, kernel headers, pkg-config, libseccomp headers and library, native Go with cgo. Look for `libseccomp-devel` on RHEL and SLE. The selected build requires seccomp support. |
| Runtime | User and mount namespaces available to the account, `unshare` from util-linux, accessible `/dev/fuse`, `squashfuse_ll` or `squashfuse` and its runtime libraries. A working overlay implementation helps with bind destinations. |
| Image | `mksquashfs` from squashfs-tools, `ldd` and local shell utilities. The optional Python image needs a trusted, dynamically linked CPython 3.10+ installation. |
| MPI | Matching site compiler wrapper, launcher, process manager, MPI libraries and fabric components. Site permission for application and library binds. |

The [namespace guide](https://apptainer.org/docs/admin/main/user_namespace.html) distinguishes ordinary non-setuid execution from full fakeroot with subordinate UID/GID maps. This demo uses no `--fakeroot`, subordinate ID allocation or setuid Apptainer helper. The administrator still controls kernel policy, filesystems, security profiles and permitted workloads. The kit makes no claims about privileged networking, GPU access, encrypted images, arbitrary package-manager builds, or all possible containers.

## Private libseccomp

The [Apptainer build requirements](https://github.com/apptainer/apptainer/blob/v1.6.1/INSTALL.md) list `libseccomp-devel` for RHEL and SLE. The development files include `seccomp.h`, the link library and `libseccomp.pc`. A runtime library alone is insufficient. The kit checks the flags from `pkg-config`, compiles a C program and runs it. For a nonstandard site prefix, make the directory containing `libseccomp.pc` available through `PKG_CONFIG_PATH` and load the corresponding runtime libraries.

If site development files are unavailable, follow [Fix a missing seccomp.h](START-HERE.md#fix-a-missing-seccomph) before building Apptainer. The optional `./check fetch --seccomp` command downloads [libseccomp 2.6.2](https://github.com/seccomp/libseccomp/releases/tag/v2.6.2) and, only if `gperf` is absent, [GNU gperf 3.3](https://mirrors.kernel.org/gnu/gperf/gperf-3.3.tar.gz). Fetch on the build host so tool detection matches. The kit verifies both archives against [pinned SHA-256 values](scripts/release.sh). Use the site's C and C++ development tools, make, pkg-config and Linux headers.

`./check seccomp` builds a position-independent static library under `$WORK/libseccomp`. The verification and build steps check its file hashes, select its metadata and pass its library directory to Apptainer's configuration check. These settings apply only inside those commands. The site installation and global library search paths stay unchanged. A private copy needs its own update review. To return to site libraries, use a fresh `WORK`. Keep the host FIPS gate enabled throughout.

## FIPS evidence and the Go toolchain

The [RHEL 8.10 startup report](https://github.com/apptainer/apptainer/issues/2893) concerned Apptainer 1.4.0 and a Go/OpenSSL interaction. The historic workaround is too old for [this release's go.mod](https://github.com/apptainer/apptainer/blob/v1.6.1/go.mod). The [upstream RPM recipe](https://github.com/apptainer/apptainer/blob/v1.6.1/dist/rpm/apptainer.spec.in) also uses `strictfipsruntime` when it recognizes Red Hat Go. The kit follows that conditional and stops if the toolchain rejects it.

This kit tests one specific Go path. It requests `GOFIPS140=v1.0.0`, disables automatic toolchain switching, builds and runs a separate `crypto/fips140` probe, inspects the CLI and starter with `go version -m` and checks their real startup. The probe is also re-run on each execution host. It describes its own process. The binary settings establish compiled defaults. Neither observes every cryptographic operation in Apptainer or its dependencies.

The [Go FIPS documentation](https://go.dev/doc/security/fips140) identifies the module covered by [NIST CMVP certificate 5247](https://csrc.nist.gov/projects/cryptographic-module-validation-program/certificate/5247). Review its security policy, exact module build, operating environment and approved services with the site security team. Confirm that this Go module is permitted where a vendor-specific crypto provider may be mandated. A vendor toolchain using a different backend may fail the kit's metadata checks even if it has a separate approved configuration. Do not substitute toolchains silently.

The host gate reads `/proc/sys/crypto/fips_enabled` and checks `fips-mode-setup --check` when present. It records available crypto-policy and OpenSSL version information. Review the corresponding [RHEL guidance](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/security_hardening/switching-rhel-to-fips-mode_security-hardening) or [SUSE hardening guidance](https://documentation.suse.com/compliance/all/pdf/article-stig_en.pdf) for the exact OS release. Python, its OpenSSL provider, the container image and any extra libraries require their own review. The small Python image copies runtime files for a functional test and does not reproduce vendor FIPS provisioning.

## Images and filesystems

Use private executable shared storage mounted at the same absolute path across all nodes. `WORK` is created with private permissions. A setgid parent directory is supported. Keep `TMPDIR` and `APPTAINER_TMPDIR` on writable node-local storage, particularly on NFS, GPFS or Lustre. The [installation guide](https://apptainer.org/docs/admin/main/installation.html) explains overlay limitations. No registry calls or concurrent pulls are needed on compute nodes.

The kit creates new images and installation prefixes. It refuses to overwrite an existing one. For another attempt use a fresh `WORK`. Keep the self-generated test images private. They contain host tools and libraries. If the site requires an approved image, supply an absolute `SIF` and its trusted lowercase SHA-256 in `SIF_SHA256`. That image needs `/bin/sh`, `id`, `readlink`, `cat` and optionally `python3`, plus user bind support for `/proof` and `/mpi`. Supply a compatible MPI runtime or explicit library binds for a custom SIF.

If the SIF mounts but execution returns `invalid argument` under a nested kernel overlay, try `export OVERLAY_MODE=driver` after loading `fuse-overlayfs`. This selects the image driver in a per-run configuration and records the root filesystem type. Default mode follows Apptainer's settings. An extraction-only run would provide weaker evidence about direct SIF use.

## Private SquashFUSE helper

The [Apptainer 1.6.1 RPM recipe](https://github.com/apptainer/apptainer/blob/v1.6.1/dist/rpm/apptainer.spec.in) provides a reference for the helper version. The kit pins [SquashFUSE 0.6.5](https://github.com/vasi/squashfuse/tree/0.6.5) by SHA-256. Stage it with `./check fetch --squashfuse` on a connected host. The complete offline kit includes the archive.

On the build host load autoconf, automake, libtool, pkg-config, a C compiler, make, FUSE 3 development files and compression libraries. Include zlib for the demo images and the relevant development files for the site's image compression formats, such as XZ or Zstandard. Run `./check squashfuse` as yourself with the same `WORK`. It builds only `squashfuse_ll`, installs it under `$WORK/squashfuse/bin` and records its digest. The kit selects this directory for user runs only. Check `user.helpers` and repeat the failed workload. This does not grant access to `/dev/fuse` or change the system installation.

## System or DoD CA certificates

By default the Python checks use the first readable system bundle among the common RHEL, SUSE and Debian locations in [scripts/python.sh](scripts/python.sh). To use another approved bundle, set

```bash
export CA_BUNDLE=/shared/site/approved-ca-bundle.pem
```

Use a PEM file containing public CA certificates. If HTTPS goes through a DoD inspection proxy, use the combined trust bundle supplied or approved by the site. If the bundle is already installed on each host, leave the variable unset. An explicitly selected file must be accessible to the node running the check. For offline handoff, transfer an approved public bundle separately if site policy allows it. Never include a user certificate with a private key, a CAC credential or a personal key file.

The check mounts the PEM at `/proof/ca.pem:ro`, records its digest and loaded CA count, and sets `SSL_CERT_FILE`, `REQUESTS_CA_BUNDLE` and `PIP_CERT` inside the test. Online mode uses a verifying TLS context with the selected bundle, checks the server hostname and wheel hash, and installs offline from the verified file. Offline mode confirms that Python can parse the trust bundle without proving reachability or a specific certificate chain. The same explicit `CA_BUNDLE` also applies to curl during `fetch`. See [pip HTTPS certificates](https://pip.pypa.io/en/stable/topics/https-certificates/).

If a download fails, distinguish DNS, egress policy, clock skew and an incomplete certificate chain. Avoid bypassing TLS verification. For your own packages, use a site-approved Python SIF, bind a user-writable directory for `pip install --target`, and use an approved wheelhouse with `--no-index --find-links` and hash-locked requirements. Set `PYTHONPATH` to that directory on subsequent runs.

## MPI options

The [Apptainer MPI guide](https://apptainer.org/docs/user/main/mpi.html) covers the bind and hybrid models. The small proof image uses the bind model. By default the kit inspects the locally compiled MPI program using `ldd` on each rank host and binds resolved libraries read-only, keeping the image's loader and libc. Runtime-loaded plugins, provider configuration and sockets may need additional site-specific binds.

- Set `MPICC=cc` for an appropriate Cray wrapper, or point `MPICC` at a single compiler executable.
- Slurm uses `srun`. Choose `SRUN_MPI` to match the installed PMI/PMIx plugin. Check `srun --mpi=list`. PBS uses `mpiexec -n 2` and the supplied requests assign MPI slots with scatter placement for two nodes.
- `MPI_LAUNCHER` replaces the launch command. It is split on whitespace without shell evaluation. Use an executable wrapper for complex arguments. Preserve the exported environment on both ranks.
- `MPI_BINDS` and `MPI_LIBDIRS` replace automatic library discovery. The first takes comma-separated Apptainer bind specifications. The second is a colon-separated container library path. Keep bind permissions read-only where possible.
- If UCX cannot access peer process file descriptors within separate user namespaces, check site guidance. The lab used `UCX_TLS=sysv,self,tcp` locally and `UCX_TLS=tcp,self` for isolated network hosts. These settings change transport selection. A TCP pass establishes communication only, leaving native fabric performance and RDMA untested.

## Development checks

After changing scripts, sources or job templates, run `python3 tools/make_paste.py` to regenerate [PASTE.md](PASTE.md). Run `./tests/paste.sh` to check that the published block matches the source, survives interactive Bash, detects a changed file and refuses to overwrite an existing directory.

`./tests/test.sh` checks script syntax, digest and metadata failures, mock scheduler argument construction, missing results and report handling. `./tests/compare.sh` exercises both directions of a failed comparison, help parsing, image drift and duplicate labels. On Linux it also rejects a self-comparison and a changed reference. Its simulated failures are intentional. `tests/integration.sh` is for a dedicated, prepared single-host Linux lab with the staged amd64 toolchain and MPICH. Give it a fresh `WORK`. Its final two-host request must fail when both ranks are on the same host. It never submits jobs.
