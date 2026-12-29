# Is this host a candidate?

**For one self-contained paste on a new system use [SURVEY.md](SURVEY.md#copy-this-block).** Continue below when you have the kit and want deeper checks against its selected files, compiler and build settings.

**A missing dependency does not by itself require root.** Find out whether the account can use an approved tool from a module or private directory, whether the host permits the operation, and whether the site authorizes this workload on this node. Record separate answers for compilation, SIF creation, execution and multi-node jobs. No preinstalled Apptainer is required to assess or compile the source.

## 1 Inspect the login host

Use a separate checkout and private `WORK` for each site, architecture and OS family. In Bash, from the [downloaded kit](START-HERE.md#1-download-the-kit-and-apptainer), keep your normal site modules and any existing settings.

```bash
if [[ ! -e site.local.sh ]]; then cp site.example.sh site.local.sh; fi
source ./site.local.sh && export WORKDIR && ./check assess login
```

The check tries creating user and mount namespaces, opens `/dev/fuse` and executes a copy of `true` in private work and temporary directories. It inspects tools, mount flags, trust and local inputs. It does not download packages, edit host policy, launch a container or submit a job. Login and compute checks omit compilation by default.

On [older hosts](HISTORY.md#first-survey-on-an-older-system), compare the current Go version, selected build compiler and embedded reference compiler. The `go-compiler` finding is about building from source. It never blocks the direct-runtime row by itself.

## 2 Check a permitted build host

Stage the source with `./check fetch` on the connected host. Where compilation is permitted, use the same shared directory and run this separately.

```bash
source ./site.local.sh && export WORKDIR && ./check assess build
```

When storage and policy checks permit it, this runs `./check can-build`, including the C, libseccomp and Go provider probes. An available MPI wrapper is tested separately. Run one compiling assessment at a time per `WORK`. A failed MPI compile or a blocked namespace test can coexist with a successful Apptainer source check.

**Example — missing `seccomp.h` or `libseccomp.pc`.** Check for a site module first. If no suitable module is available and local dependencies are permitted, stage the verified source on the connected host.

```bash
./check fetch --seccomp
```

On the build host, use the following once in the same shared checkout.

```bash
source ./site.local.sh && export WORKDIR &&
./check seccomp &&
./check assess build
```

This builds [libseccomp](https://github.com/seccomp/libseccomp) under `$WORK/libseccomp`. The kit selects its headers, static library and pkg-config metadata for the private build. This leaves the host's syscall filtering policy and RPM database unchanged. If the development RPM is absent, the private source build can still qualify while the separate RPM build remains blocked. See [private dependency details](SITE.md#private-libseccomp).

## 3 Inspect compute nodes

Submit one assessment from the shared kit directory. Add required account, queue or partition flags. Choose the compiling job only where permitted.

| One-node assessment | Slurm | PBS Pro or OpenPBS |
| --- | --- | --- |
| Execution prerequisites | `./submit slurm assess` | `./submit pbs assess` |
| Build and execution prerequisites | `./submit slurm assess-build` | `./submit pbs assess-build` |

In an interactive allocation, run this block instead.

```bash
source ./site.local.sh && ./check assess compute
```

For an interactive compute assessment that also compiles the probes, use the following.

```bash
source ./site.local.sh && ASSESS_COMPILE=1 ./check assess compute
```

Repeat on materially different node classes. `./check assess` labels the current host according to the supplied role or scheduler environment. Only `./submit` requests an allocation. After jobs finish, run `./check status` and match the host and scheduler ID to your request.

## 4 Read the findings

A completed assessment means the inventory ran. **Read each capability and the suggested owner separately.** A candidate still needs a real workload test. A deferred compiler probe leaves the build question open. A lab run with the host FIPS gate disabled cannot qualify a production site.

| Owner on an `action=` line | Next step |
| --- | --- |
| `USER_SPACE` | The user can choose an approved prefix, module or scratch directory. An application manager with delegated write access can maintain a shared software tree and modulefile. |
| `HOST_ADMIN` | Protected host state may need provisioning, such as kernel namespace settings, device access or subordinate ID mappings. Confirm the restriction with the host team. |
| `SITE_REVIEW` | Check the permitted node class, scheduler policy, network access, shared software arrangements or filesystem choices. This can be a placement or configuration decision. |
| `SECURITY_REVIEW` | Verify the exact crypto provider, operating environment, permitted trust roots and site approval. A passing probe is one piece of evidence. |

**Common decisions**

- **Can compile, cannot run.** Build the private executable on the permitted build host. Test it on a compatible compute node. A working Go toolchain cannot grant permission to create namespaces.
- **Missing helper or denied device.** Load SquashFUSE or use the [private helper](SITE.md#private-squashfuse-helper) for missing software. If the account cannot open `/dev/fuse`, check device policy with the site. A user-space library cannot grant device access.
- **Restricted scratch.** Choose an existing permitted executable path. Prefer node-local temporary storage for assembly. Keep the installation and SIF accessible across nodes. [Storage guidance](SITE.md#temporary-storage) distinguishes `nodev` from `noexec`.
- **Missing subordinate IDs.** Try the basic SIF first. Only recipes needing multiple owners require the corresponding mapping support. Check local or centrally managed mappings and the effective permissions of `newuidmap` and `newgidmap` with the site.
- **Python or MPI prerequisites visible.** Confirm a real package import, approved HTTPS trust where needed, two-node MPI placement and the transport used by the application. A CA count or `fi_info` command alone cannot establish those results.

Keep the private `results.tsv` and `actions.tsv` alongside the probe logs. The lines `assessment_file=` and `assessment_actions=` show their paths. Match each assessment with the [corresponding build, execution and workload evidence](FLEET.md#decision-record-for-each-site). Redact identifiers and site configuration before sharing.

Run `./check status` to see **Who can address the findings** in both private reports. A `RESCAN` entry means the assessment is incomplete or predates the owner breakdown. Reassess that host to refresh the row.
