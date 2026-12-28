# What the Linux rehearsal established

**28 December 2026** · Debian 12 x86_64 on Docker Desktop's Linux 6.12.76 VM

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

## Conditions that changed the result

The lab base image was provisioned separately with development libraries, MPICH, SquashFS and FUSE tools. Docker's default policy blocked the namespace probe and had no FUSE device. The disposable outer containers ran as UID 1001 with all capabilities dropped and no-new-privileges set. They exposed `/dev/fuse` and used a container-specific seccomp exception to allow nested namespaces. This setup did not change cluster policy or the Mac's system configuration.

A private build umask initially left image directories inaccessible. The image generator now gives directories normal traversal permissions while keeping the staging area private. Kernel overlay execution then returned `invalid argument`. The successful runs selected `OVERLAY_MODE=driver` and used the distribution's SquashFUSE and fuse-overlayfs. The test did not need a system Apptainer installation, fakeroot, newuidmap or newgidmap.

UCX's default local shared-memory transport could not open peer file descriptors across separate user namespaces. The one-host lab used `UCX_TLS=sysv,self,tcp`. The two-host lab used `UCX_TLS=tcp,self` over an isolated internal bridge. MPICH Hydra launched the ranks manually. The same executable and image digests were checked on both hosts.

## Final build identifiers

These SHA-256 values identify this run. Different absolute prefixes or build inputs can change the output.

```text
0cd5ec3e774a0f18dba05563a3497b598ae7a364915c68d7a4a42c3dcbefaf7b  apptainer
b3e220596be20237ea1c7ec42682a6912c913158a52bc3647866b2997b76921b  starter
a3ca8bde24e2d22b7807c702cbd373e1480084f94bd295985f47f6959e0af799  proof.sif
```

## Still open on site

Repeat on the actual RHEL or SUSE login and compute hosts. Check the site-approved Go and FIPS configuration, permissions, trusted CA bundle, shared storage, scheduler allocation and native MPI fabric. Slurm and PBS command construction was tested with mock front ends. No production scheduler job ran, and no DoD-specific trust chain or formal FIPS assessment was available in the lab.
