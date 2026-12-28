# Non-setuid Apptainer on an HPC cluster

**Can a regular user build Apptainer and run an MPI workload across compute nodes?** This kit tests that claim on Linux with an existing, site-approved namespace and FUSE configuration. It never invokes sudo or alters system settings. A system Apptainer installation is optional.

The kit pins [Apptainer 1.6.1](https://github.com/apptainer/apptainer/releases/tag/v1.6.1), installs it under a private prefix, and uses that exact path for every test. It records the Linux host FIPS flag, the Go cryptographic module, binary checksums, user and mount namespaces, package installation, and MPI communication. **A green run is evidence for the tested configuration. Formal FIPS compliance requires a separate review.**

See [lab results](LAB.md) for the completed Linux rehearsal and [site notes](SITE.md) for prerequisites, trust stores, and troubleshooting.

## 1. Stage the kit

If you have the offline tarball, extract it into an empty directory on shared storage, enter `apptainer-rootless-check` and skip the downloads. Otherwise, on a connected machine run

```bash
git clone git@github.com:ray12514/apptainer-rootless-check.git
cd apptainer-rootless-check
./check fetch --go --python
```

Transfer the kit **including `dist/`** using the approved site transfer process. The Git repo excludes downloaded files. `--go` adds Go 1.26.12 for Linux x86_64. Omit it for another architecture or a required site Go module. `--python` adds two pure Python wheels. Hashes are pinned in [scripts/release.sh](scripts/release.sh). Staging needs Bash, curl and sha256sum or shasum.

## 2. Choose site settings

Work from the kit root in Bash. Keep the same absolute kit and work paths on every node. Start a new private `WORK` for each system or build. The default is `work/` under the kit. Use executable storage with several GiB free. Keep temporary files on local scratch where possible.

```bash
cp site.example.sh site.local.sh
# Edit site.local.sh once for the site's modules, paths and MPI settings.
source ./site.local.sh
./check host
```

- Select a site-approved Go 1.26.10 or newer. If the staged Go distribution is acceptable, set `export USE_STAGED_GO=1` in `site.local.sh`.
- Set `export RUN_PYTHON=1` there for optional offline Python in the build and one-node jobs. For centrally managed DoD trust, leave `CA_BUNDLE` unset to use the detected host PEM bundle. A separate approved bundle can be selected with `export CA_BUNDLE=/path/to/combined-ca.pem`.
- The default `REQUIRE_HOST_FIPS=1` stops if the host flag is missing or off. Use `REQUIRE_HOST_FIPS=0` only for an explicitly labeled non-qualifying lab run. Both paths keep the same Go module and FIPS-on build settings.
- `./check host` checks the current host without compiling. It identifies any Apptainer on PATH, tries a real user and mount namespace, opens `/dev/fuse`, and checks for a SquashFUSE helper. A successful SIF run is the decisive runtime test.

## 3. Build once, then test the login node

Where compilation is allowed, run

```bash
./check preflight
./check build
./check image
./check smoke
```

Preflight compiles small C and Go probes. The build rechecks the toolchain, verifies the source digest, runs `./mconfig --without-suid`, builds from vendored sources and audits both installed binaries. The image step converts a small local filesystem into a SquashFS SIF without a registry or a definition-file build. Smoke verifies that the original numeric UID is preserved, both namespaces change and a writable bind returns a unique challenge.

If the site restricts compilation to compute nodes, submit **one** build job from the kit root instead. Use `sbatch jobs/build.slurm` or `qsub jobs/build.pbs`. The batch script sources `site.local.sh` and runs through smoke. After it finishes, run `./check smoke` on the login node if permitted. If the build host cannot run containers, `./check build` can run separately from the runtime checks. Record any prohibited or skipped stage as untested.

For an approved existing SIF, set `SIF` and `SIF_SHA256` in `site.local.sh` and skip image creation. See [image requirements](SITE.md#images-and-filesystems).

## 4. Exercise Python and the site CA bundle

```bash
./check python-image    # once, unless the batch job already built it
./check python          # offline install and import
./check python-online   # optional, only with permitted HTTPS egress
```

The Python image uses local CPython 3.10+ and its standard library. You can also use a trusted Python SIF and skip `python-image`. The test mounts the selected CA file read-only, checks the trust store, and installs a hash-pinned `idna` wheel with pip into a new user-owned directory. It imports the installed package and checks an internationalized domain conversion. The output shows where the packages persist. Only `python-online` makes an HTTPS request, to the pinned wheel on `files.pythonhosted.org`. Each batch job stays offline.

## 5. Verify two ranks on one node, then on two nodes

Load the site MPI environment used by the jobs and compile the small [MPI application](src/mpi.c) once where compiling is permitted.

```bash
source ./site.local.sh
./check mpi-build
```

Submit the one-node job first. Wait for a pass before submitting the two-node job. Add your site's account, queue or partition flags as usual.

| Scheduler | One compute node, two ranks | Two compute nodes, one rank each |
| --- | --- | --- |
| Slurm | `sbatch jobs/one.slurm` | `sbatch jobs/two.slurm` |
| PBS Pro / OpenPBS | `qsub jobs/one.pbs` | `qsub jobs/two.pbs` |

Inside a suitable interactive allocation, the equivalents are `./check mpi 1` and `./check mpi 2`. The host launcher runs a fresh Apptainer process for each rank. Every rank checks the binaries, image, user identity, namespaces and writable bind. The MPI program requires one two-rank world, a correct peer exchange, a collective sum of 3, and exactly the requested number of distinct short hostnames. Two independent singleton launches or two ranks placed on one host cannot satisfy the two-node check.

## 6. Show the evidence

```bash
./check report
```

The report summarizes every attempted stage, including failures and incomplete logs. Compare timestamps, scheduler job IDs, hostnames and SHA-256 values in `$WORK/logs/`. On a qualifying site run, look for the following evidence together.

| Claim | Evidence |
| --- | --- |
| User-owned install | Nonzero UID, correct prefix and owner, `APPTAINER_SUID_INSTALL=0`, no set-ID files or starter-suid. Check the getcap result. |
| Go configuration | Host flag 1, `go_fips_enabled=true`, `GOFIPS140=v1.0.0…` and `DefaultGODEBUG=fips140=on` in both binaries. |
| Login and compute execution | Separate host and job records, changed user/mount namespaces, same nonzero UID, successful bind round trips. |
| Python | Actual imported path and version, CA bundle digest, and a verified HTTPS line if that test ran. |
| MPI | `MPI_RESULT=PASS expected_nodes=2 actual_nodes=2`, both assigned compute names, rank exchange and `sum=3`. Confirm placement against scheduler accounting. |

Logs may contain hostnames, job IDs and installation paths. Review them before sharing. The kit keeps site settings, images, downloads and default work directories out of Git.
