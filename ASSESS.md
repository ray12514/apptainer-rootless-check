# Is this host a candidate?

**An existing Apptainer is optional.** A regular user can compile and install the runtime under a private prefix. Whether that host can also build an image, execute it, install packages and launch MPI are separate questions. Use this assessment on each host class before asking an administrator to change anything.

## 1 Inspect the login host

Use a separate checkout and private `WORK` for each site, operating system and architecture. From the kit directory in Bash, after [downloading the kit](START-HERE.md#1-download-the-kit-and-apptainer), run the following. This preserves any existing settings. Use the site's normal modules.

```bash
if [[ ! -e site.local.sh ]]; then cp site.example.sh site.local.sh; fi
source ./site.local.sh && export WORKDIR && ./check assess login
```

This opens `/dev/fuse`, tries a temporary user and mount namespace, and runs copies of `true` in private subdirectories to check execution. It inspects local tools, policy, trust bundles, staged wheels and storage. The login and compute assessments do not compile by default. No assessment downloads software, creates a SIF, launches MPI, submits jobs, edits host policy or installs an RPM.

## 2 Check a permitted build host

On the login host **only if compilation is permitted**, or in a suitable build allocation, return to the same shared checkout. Stage the verified release first using `./check fetch` on the connected host. To use private libseccomp, follow [the development header instructions](START-HERE.md#fix-a-missing-seccomph).

```bash
source ./site.local.sh && export WORKDIR && ./check assess build
```

This also runs `./check can-build` when policy and storage permit, compiling and executing the small libseccomp and Go provider probes. It compiles the example MPI program separately when the configured wrapper is available. Use `export MPICC=cc` only for a site where `cc` is the MPI wrapper. A failed MPI compile does not invalidate a successful source build check. Run one compiling assessment at a time in each `WORK`. These checks use the kit's regular build cache and probe paths.

## 3 Inspect compute nodes

To let the scheduler allocate the compute node, submit one command from the shared kit directory on the submission host. Add any required queue, partition or project flags at the end. Each command requests one node. Choose the compiling job only where permitted.

| Requested assessment | Slurm | PBS Pro or OpenPBS |
| --- | --- | --- |
| Compute execution prerequisites | `./submit slurm assess` | `./submit pbs assess` |
| Build tools and execution prerequisites | `./submit slurm assess-build` | `./submit pbs assess-build` |

After completion run `./check status` and match the job ID. Inspect the assessment log from that host.

Inside an authorized interactive allocation, start in the same shared directory and load the same site settings. Repeat on each materially different node class.

```bash
source ./site.local.sh && ./check assess compute
```

When the site permits compilation inside this allocation, use this block instead.

```bash
source ./site.local.sh && ASSESS_COMPILE=1 ./check assess compute
```

The role labels the current host. It never requests an allocation. With no role, `./check assess` labels a Slurm or PBS job as compute and other shells as login. Check the host and job ID in the log. Use [the compute workflow](FLEET.md#automated-compute-checks) separately for real workloads.

## 4 Read the findings

`PASS assess-login`, `PASS assess-compute` or `PASS assess-build` means the inventory completed. **Decide per row.** `CANDIDATE` means the measured prerequisites passed. The named workload still needs to run. `BLOCKED` indicates an unmet requirement for this kit on that host. `REVIEW` indicates an optional, incomplete or deferred check. `OBSERVED` records a fact with no claim about the full workflow. `LAB_ONLY` excludes the result from site qualification because the host FIPS gate was disabled.

Each run prints `assessment_file=` with a private `results.tsv` and individual diagnostic logs next to it. The main evidence log identifies the host, role, OS, time, scheduler job and mount settings. Compare the login, build and compute results alongside the actual [site decision record](FLEET.md#decision-record-for-each-site). Keep all evidence private until paths, names, job IDs and configuration are reviewed.

| Finding | What the user can do | What an administrator may need to provide |
| --- | --- | --- |
| `private-work` or scratch execution blocked | Choose an existing, executable, user-owned private `WORK` on shared storage. Use allowed node-local scratch for temporary files. | Provision executable space with sufficient quota and consistent mount paths. Review restrictions without remounting filesystems on the user's behalf by default. |
| `host-policy` blocked | Record the host flag, Go version and exact probe error. Keep the production gate enabled. | Verify the FIPS configuration, vendor crypto provider, operating environment and approved toolchain with security staff. A host flag alone cannot approve the container. |
| `source-build` candidate | Run `./check build` without sudo. Without a reference use the [first-install path](FLEET.md#first-install-on-a-fresh-host). | For failures, provide an appropriate Go toolchain with cgo, GCC, GNU make, binutils, Linux headers, pkg-config and libseccomp development files. Approved private headers may suffice. |
| `sif-assembly` candidate | After building the CLI run `./check image` once. This row checks local assembly utilities and scratch. External approved images can skip local assembly. | Supply SquashFS tools and appropriate scratch. Special OpenSSL or Python images have additional dependencies. |
| `direct-runtime` blocked | Check `runtime.log`. A build host may still compile the CLI. Try the same assessment on a compute node or load approved helpers. | Permit unprivileged user and mount namespaces, FUSE access and approved helpers. Check kernel or FUSE overlay support and bind policies. Actual mounts and binds need a real SIF test. |
| `multi-id` review | First try a simple local image or a single-owner workflow. Regular non-setuid execution does not require subordinate IDs. | For multi-owner recipes validate subordinate UID and GID ranges, `newuidmap`, `newgidmap`, scheduling restrictions and filesystem ownership support. The scan only sees local files and visible helper commands. |
| `rpm-build` blocked | Continue with the private installation where supported. Build RPMs on dedicated infrastructure. | Supply [an RPM build host](ADMIN.md) with matching development RPMs. A user-space static library cannot satisfy an RPM dependency. |
| `python-ca` or `offline-wheels` review | Load trusted CPython 3.10+ and stage wheels once with `./check fetch --python`. Select an approved public PEM bundle if needed. | Maintain public roots and required DoD intermediates, verified proxy access or an approved mirror. A positive certificate count does not establish a particular trust chain. |
| MPI or libfabric review | Select matching compiler and launcher modules. Run the two-node test on the intended fabric and an actual application. | Supply compatible MPI, process manager, driver, provider plugins, allowed device and library binds, and a known-good native baseline. A visible `fi_info` command never proves the fabric carried traffic. |

A useful split is to download sources and wheels on login, compile where execution and policy permit, store SIFs on shared storage, and run jobs on compute. Keep scratch appropriate for each node. [Apptainer's storage requirements](https://apptainer.org/docs/admin/main/installation.html) explain restrictions on network filesystems. [User namespace guidance](https://apptainer.org/docs/admin/main/user_namespace.html) describes the 65,536-ID ranges checked for multi-ID mappings. [Fakeroot modes](https://apptainer.org/docs/user/main/fakeroot.html) explain why a simple single-owner build can work even if a package recipe fails.
