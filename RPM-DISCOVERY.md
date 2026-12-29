# Test a prebuilt Apptainer RPM as an ordinary user

**Goal for each system** — decide whether the approved distribution package can run the required images under site policy, whether the private source build covers any gaps, and which changes actually require host authority.

## Resume after a passing login

Use this block **once** on an EL9 x86_64 login host where `./finish login` reported **Login workload passed**. Run it in the same checkout, as the same user, with the same modules and no jobs using the checkout. Use the public Fedora EPEL package where allowed. For a particular site package or SUSE use [the local package option](#use-a-site-package).

```bash
git pull --ff-only &&
export WORKDIR &&
./try-rpm epel9
```

**Stop at the results table.** No rebuild, edit of `site.local.sh`, sudo, DNF, scheduler request or system package change. The update introducing this command leaves the original `finish` pins intact. If a later checkout or binary changed, the check stops. Preserve the old evidence.

- **Site** is the system executable selected at login. **Private** is your existing non-setuid source build with its selected overlay setting. **Candidate default** is the signed RPM extracted under a separate private prefix. Only the candidate clears inherited `APPTAINER_CONFIG_FILE` and `SINGULARITY_CONFIG_FILE` to test the supplied configuration. Use the trial where site policy permits this.
- **Pinned** is the same SIF by SHA-256. For the kit's OpenSSL fixture the challenge also runs `/usr/bin/proof-fips` inside the image. **Original plain proof** uses the retained `work/proof.sif` only if its own saved digest matches. The plain image runs the shell challenge without that extra probe. Missing or changed controls stay untested.
- Each launch checks unchanged nonzero UID, new user and mount namespaces, and a read/write bind round trip. A failed candidate launch gets a separate **FUSE retry** using a temporary configuration. A retry never replaces a failed default. `UNTESTED` in the retry column is expected when the default passed.

## Read the short result

**Already ran the RPM comparison?** With no jobs using this checkout, paste this block in the original directory. Git updates the kit. The summary verifies the saved evidence and reads the last attempt without launching containers, changing site settings or rewriting the report. No need to repeat the RPM test. For an RPM-only run use `./try-rpm standalone summary`.

```bash
git pull --ff-only &&
./try-rpm summary
```

Read **Candidate default** separately from **Comparison**. If the candidate passed both rows and `Private` failed the plain image, `REVIEW` preserves the private failure. The signed RPM cleared both launch checks. The installation and security decisions remain separate. A missing `zypper` is immaterial for the direct EPEL test.

For a plain-image OpenSSL error, the summary checks whether the selected image digest and overlay setting appeared before the error and whether the container shell had reported its UID. The plain test never invokes the image's `proof-fips` helper. The private runtime also has a host-side check before launch. These markers narrow the failing stage without identifying the exact process.

Compare the embedded Go builds. The [older Red Hat OpenSSL backend](https://developers.redhat.com/articles/2025/01/23/fips-mode-red-hat-go-toolset) needs compatible runtime libraries. The [Red Hat Go 1.27 toolchain](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md#L15-L33) supports native Go FIPS with automatic host detection. The short result identifies that configuration only when both the candidate CLI and starter passed the corresponding metadata checks. Different behavior at the same Apptainer version warrants comparing toolchains, packaging and configuration. Actual provider use requires separate evidence.

To refresh the complete private report, including the earlier phases, run this from the same checkout. It performs no downloads or launches.

```bash
./try-rpm report
```

## Interpret this result

| Evidence | What to conclude |
| --- | --- |
| Cached package query found no candidate | The visible metadata could not answer the question. The direct EPEL download is independent of that cache. |
| Installed compiler review | `go version` describes the shell. `go version -m` reads the compiler recorded in each binary. A Red Hat Go 1.25 build may need review even on a host with Go 1.26. A review alone says nothing about launch success. |
| `BLOCKED` | Check the named log for policy, input, connectivity, signature, payload, missing library or relocation errors. A blocked download gives no runtime result. A CLI startup failure is distinct from a failed SIF launch. |
| Default fails, FUSE retry passes | Overlay selection affected execution. Investigate storage, helper versions and host policy before attributing a failure to crypto. |
| OpenSSL fixture passes and plain fails | Image-sensitive behavior remains. Compare `candidate_plain.log` with the site and private runs. Look for missing libraries, the required OpenSSL backend or errors before the shell started. |
| Only the RPM fails on the same image | Inspect `placement.log`, `linkage.log`, `requires.txt` and the failed launch. A missing dependency, different default or private layout can explain a difference. Confirm on a designated managed test host before excluding the RPM. |
| All three pass | These binaries ran these exact bytes on this host. The earlier issue was not observed for those combinations. Unknown images, broader feature parity, package upgrades and formal FIPS approval remain open. |

**Can we call the old incident fixed?** Compare the same triggering image, command, OS, policy and configuration against the exact affected RPM and the new one. Retain the package release and hash, image hash and first error. If the old RPM or original reproducer is unknown, report only what ran here. The system binary may be a site rebuild. Check for vendor backports and the [package history](HISTORY.md) before attributing a fix to an upstream version.

The final outcome concerns the launches. `REVIEW` keeps any default failures or an unusable second control visible. Both `BLOCKED` and `REVIEW` exit nonzero. An independent static `metadata REVIEW` does not prevent a runtime check. A working probe in the SIF measures that probe. It cannot attest to every cryptographic service used by Apptainer. See [RPM-FIPS.md](RPM-FIPS.md) and the [Go FIPS documentation](https://go.dev/doc/security/fips140).

## What the command gets

The public EL9 comparator is [Fedora EPEL 9 stable](https://packages.fedoraproject.org/pkgs/apptainer/apptainer/epel-9.html), checked 29 December 2026. The pin is intentional so later changes cannot silently change an experiment. Site mirrors may supply a different build. The kit checks the host OS and architecture and never selects EPEL automatically on SUSE.

| Input | Verification |
| --- | --- |
| [apptainer-1.6.1-1.el9.x86_64.rpm](https://dl.fedoraproject.org/pub/epel/9/Everything/x86_64/Packages/a/apptainer-1.6.1-1.el9.x86_64.rpm) | SHA-256 `12c3dced22270b2af8a1169cec939e754c9d9946f52ae8d19efda07a19ae6bcf` |
| [RPM-GPG-KEY-EPEL-9](https://dl.fedoraproject.org/pub/epel/RPM-GPG-KEY-EPEL-9) | [Fedora fingerprint](https://fedoraproject.org/security/) `FF8A D134 4597 106E CE81 3B91 8A38 72BF 3228 467C`. The key file has its own SHA-256 pin. |

HTTPS uses host trust or the configured `CA_BUNDLE`. RPM verifies the signature with the pinned key in a new private database. The program uses `rpm2cpio` and GNU `cpio` to extract just the runtime, checks the extracted files against the signed header, rejects privileged payloads and checks the resolved starter, configuration and session paths. It follows the [upstream private layout](https://github.com/apptainer/apptainer/blob/v1.6.1/tools/install-unprivileged.sh). It runs no install scriptlets, registers no RPM, and leaves your shell's PATH and the system database unchanged. Check `requires.txt` separately because extraction does not install dependencies.

Use a writable, executable private work area and allow several hundred MB per attempt. Bash, standard Linux utilities, Python 3.6+, RPM, `rpm2cpio` and GNU `cpio` are required. Online retrieval also needs curl. Go is useful for metadata only. `rpmbuild` is for creating RPMs. If direct HTTPS is unavailable, stage both linked files unchanged via an approved route in one directory, then use `./try-rpm epel9 /absolute/directory`.

## Use a site package

For a site mirror, an older release or a SUSE channel, obtain the **native signed main apptainer RPM** and an independent trusted SHA-256 from the approved channel. Replace the two arguments below. The local path uses existing RPM trust. A missing signing key or unsupported layout stops the attempt. Keep signature checks enabled. Release tags cannot always identify the target OS, so confirm the product and release with the provider.

```bash
./try-rpm local /absolute/path/to/apptainer.rpm TRUSTED_LOWERCASE_SHA256
```

The local mode accepts conventional non-setuid relocatable packages with SHA-256 file records. It rejects an incompatible EL major version or architecture. A site-specific prefix or split package may need an [administrator's isolated installation](ADMIN.md). Each attempt has a new directory. The report command selects the most recent one. Keep the previous path for side-by-side review.

## Test the RPM first on another system

Use this **instead of** the resume block on a fresh EL9 x86_64 host. No system Apptainer, source build, compiler or prior image is required. Start on writable executable storage. This uses the candidate to create a tiny plain SIF from local files and launch it. The site and private columns remain untested.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
./try-rpm standalone epel9
```

For SUSE or another approved native build in an existing checkout, use `./try-rpm standalone local /absolute/path/to/apptainer.rpm TRUSTED_LOWERCASE_SHA256`. Redisplay with `./try-rpm standalone report`. The [independent source build](FLEET.md#first-install-on-a-fresh-host) is a separate experiment.

## Evidence for a site decision

Each attempt prints the path to **site-record.md**. Keep the directory private. It includes hostnames, paths, hashes, logs and the extracted software. `evidence.sha256` checks saved discovery records and logs. `report.sha256` checks the current report. These local checksums help detect changes and provide no independent attestation.

| Stage | Evidence and responsibility |
| --- | --- |
| 1. Survey | Record OS, kernel, account, FIPS policy, package sources and mount flags per node class. [SURVEY.md](SURVEY.md) works before any build. Record an unknown supplier as unknown. |
| 2. Verify and build | Match the source digest, toolchain, libseccomp selection, compile probe and private binaries. A user or application team can supply approved Go, C compiler, headers, pkg-config, libseccomp, SquashFS tools and executable space. Compilation needs no prior Apptainer, user namespace or FUSE mount. The paired verification command additionally needs its reference. |
| 3. Assemble and run | Pin image and runtime hashes. Administrators control host namespace policy, device access, mount restrictions and system FIPS configuration. A user can select allowed executable scratch and supply helpers. This direct SIF path needs working user and mount namespaces and access to FUSE. Multi-ID builds add mapping requirements. |
| 4. Test the stock RPM | Save the three-way results above before scheduling compute. Separate packaging, image and runtime errors. |
| 5. Later workloads | [FINISH.md](FINISH.md) compares the original site and source runtimes on one and two nodes and records Python, image builds and optional LAMMPS. The extracted RPM stays outside those jobs. An MPI result alone cannot identify the fabric. |
| 6. Deployment and approval | Users can build an evaluation RPM with registered build dependencies. Host operators manage system packages, keys, rollback and policy. Validate the actual [managed installation](ADMIN.md) and obtain a security decision for the exact provider and environment. |

After later jobs finish, refresh with `./try-rpm report`. It matches the pinned trial and recorded jobs. Missing historical evidence stays unknown. A successful private install alongside a system copy demonstrates coexistence. A clean host or isolated builder with no existing copy gives separate [independence evidence](LAB.md).
