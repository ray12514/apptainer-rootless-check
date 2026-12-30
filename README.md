# Apptainer across HPC systems

**Use this README as the runbook on every machine.** First compare the installed Apptainer, a signed distribution package and a private non-setuid build on each FIPS-enabled host. Then take one unchanged application image across the fleet and test Python and MPI with each runtime.

| Phase | What runs | What it establishes |
| --- | --- | --- |
| 1. System | The site's existing Apptainer | What works today |
| 2. Distribution RPM | A signed package extracted into private storage | Whether those packaged binaries run here without rebuilding them |
| 3. Our build | Apptainer 1.6.1 built from verified source in a fresh private prefix | Whether the account can build it and run the identical workload |

The kit uses no sudo and changes no system packages. Use **one alias per real system** throughout. Keep the same alias when you rerun a system. The GitHub examples are for the connected proof of concept. For internal GitLab and staged inputs, use [the internal workflow](#use-an-internal-copy).

For a quick check, [see which RPM supplies each helper](#which-rpm-supplies-the-helpers), [run an existing SquashFS image](#quick-squashfs-check) or [compare EPEL 1.5.3](#compare-epel-153). These checks are separate from the fleet run.

## Start here for an automatic run

Use an ordinary account on the Linux login host. Start outside an allocation, in a project directory shared with compute nodes. Keep the preloaded environment. You need Bash, Python 3.6+, executable private storage and permission to run small checks here. No existing Apptainer installation is required for the source build.

**Start without MPI.** The first two blocks below keep MPI out of the tests. They exercise container startup, Python and FIPS on login and compute nodes. After reviewing those results, follow [the separate Cray MPI checks](#test-mpi-and-fips-on-cray) with the same SIF.

### Build the common image on one system

**On the first system only**, paste this in the existing kit directory. Keep the alias you already use for that system. This starts a fresh three-way comparison and preserves previous trials. It picks a verified non-setuid builder, makes one Python and MPICH SIF from pinned inputs and tests it under every eligible runtime. You do not need a base SIF or a definition file. The MPI packages are staged for later use. The first run skips MPI linking, imports, initialization and collectives.

**The default run requests two batch jobs** with two tasks each, up to ten minutes per job. The first uses one node and the second uses two. The login-only alternative below lets you defer both jobs.

```bash
git pull --ff-only &&
export WORKDIR &&
FLEET_HTTPS=1 ./fleet auto site01 --build-image --no-mpi
```

The login tests install a pinned Python wheel offline and then try a certificate-verified HTTPS download. Set `CA_BUNDLE` in `site.local.sh` for a combined public system and DoD trust bundle if needed. Omit `FLEET_HTTPS=1` to skip the live download. A verified public download tests public trust. For DoD trust use the [site endpoint option](#run-one-application-image-across-sites).

On compute nodes the kit uses `srun --mpi=none` or `pbsdsh`. It runs two independent tasks on one node and then one task per node on two nodes. It verifies the small shell control and repeats the offline Python install and crypto checks against the common SIF on each task. No compute internet is needed. Look for **Compute Python without MPI**, **FIPS evidence inside the application image** and **Local controls** in the report. The MPI columns stay untested.

<details>
<summary>Build and test on the login host now, submit later</summary>

Use this block in place of the default run.

```bash
git pull --ff-only &&
export WORKDIR &&
FLEET_HTTPS=1 ./fleet auto site01 --build-image --no-mpi --login-only
```

When ready, submit the saved trial without repeating the build.

```bash
export WORKDIR &&
./fleet auto site01 --resume
```

</details>

**Keep the printed `export COMMON_SHA256=...` line.** The output is `dist/common/portable.sif`. Transfer the **entire `dist/common/` directory** through trusted internal storage, including the checksum, input list and two offline Python test wheels. If your sites share files, copy the directory from that storage. Otherwise use your normal file transfer service. The kit does not send your image or results to GitHub.

### Use the same image on every other system

Get the same kit revision on each Linux host. For a new checkout use the following block.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
mkdir -p dist
```

Place the transferred directory at `dist/common/` in this checkout. Paste the original `export COMMON_SHA256=...` line to check against the build site's digest independently of the transferred file. Use a different alias for this system. Append `--login-only` to the last line to defer both jobs.

```bash
export WORKDIR &&
FLEET_HTTPS=1 ./fleet auto site02 --use-image --no-mpi
```

`--use-image` never builds the application. Missing or changed inputs stop the run. `--build-image` also checks and reuses an existing bundle. It never replaces it. Keep a separate checkout for another image version. Without `COMMON_SHA256`, the kit trusts the transferred sidecar as the source of the expected digest. Keep `RESEARCH_SIF` and `RESEARCH_SHA256` unset for these two commands. The host comparison still builds Apptainer itself on each machine.

| Command from the kit directory | What happens |
| --- | --- |
| `FLEET_MPI_MODE=defer ./fleet auto site01 --plan` | Detect OS, scheduler, compiler, Linux headers, Go, libseccomp metadata, scratch and FIPS status. The plan runs small local probes. It skips MPI linking in deferred mode. No downloads, Apptainer build or submission. |
| `./fleet auto site01 --build-image --no-mpi` | Build or reuse the application image and run the non-MPI tests on login and compute. Add `FLEET_HTTPS=1` before the command for an HTTPS test. |
| `./fleet auto site01 --login-only` | Start a new comparison, stage inputs and prepare the Python and MPI tests. Stop before submitting jobs. |
| `./fleet auto site01` | Test local controls or a separately configured SIF. Use the explicit image flags above for the shared bundle. The second job waits for the first to finish, even if one test failed. |
| `./fleet status site01` | Show the latest saved stages and refresh local reports. This reads files. Use the scheduler to check a job that has no completion record. |
| `./fleet auto site01 --resume` | Use the last automatic comparison and submit only missing jobs after a login-only run or a corrected scheduler rejection. It does not rebuild or repeat accepted jobs. |

**After the jobs**, [collect results across systems](#collect-results-across-systems). Open **`fleet-results/REPORT.html`** locally for the overview and supporting evidence. Use your browser's Print command to save a PDF. Each worker refreshes the reports and leaves private logs in the printed evidence directory. A partial run can return a nonzero exit even when jobs were submitted. Check status before starting another run. Keep the kit and workload settings unchanged until both jobs finish.

### Compare compilers across systems

`FLEET_GCC` selects an explicit absolute compiler for the private Apptainer build. Otherwise the kit takes the first `gcc` on `PATH` after site settings load. It compiles, links and executes a small C program. It also checks any configured `FLEET_GCC_MIN`. That optional setting applies only to building Apptainer. The tool does not search for the newest GCC.

The plan compares `/usr/bin/gcc`, `gcc` on PATH, the selected build compiler and the backends of the original `cc` and `mpicc` wrappers. `MPICC` overrides the last wrapper. It checks compiler macros before relying on a version string. The default plan additionally tries to link a tiny MPI program with each wrapper, without launching it. The link check is informational. Use this block to omit MPI linking before and after a module change.

```bash
export WORKDIR &&
FLEET_MPI_MODE=defer ./fleet auto site01 --plan
```

The report from actual trials records these settings per site and shows the newest exact module versions visible in common across current Cray inventories. A plan only prints local evidence. The [CPE release selector](https://h41374.www4.hpe.com/docs/25.09/getting_started/CPE-General-User-Guide-CSM.html), `craype` compiler driver, GNU compiler and Cray MPI versions are distinct. The visible intersection can miss hidden modules and does not establish that the modules work together.

For example, HPE lists GNU 11.2 or later on [RHEL 9.6](https://h41374.www4.hpe.com/docs/25.09/release_notes/rhel_9_6_release_notes.html) and GNU 12.3 or later on [SLES 15 SP7](https://h41374.www4.hpe.com/docs/25.09/release_notes/sles_15_7_release_notes.html) for Cray MPI 9.0.1 in CPE 25.09. Use the release notes for each actual OS and MPI pair. An application built elsewhere also needs a compatible ABI. A version in a library directory alone cannot establish which compiler was used.

### Test MPI and FIPS on Cray

**1. Inspect the login environment.** From the existing checkout, keep your current site alias. The plan runs local prerequisite probes, reads the host FIPS flag, checks for a transferred bundle and lists the visible programming environment, Cray module and library candidates. It does not change modules, contact a scheduler, build Apptainer or run a container. A missing compiler can make the plan return nonzero even when another runtime is usable.

```bash
git pull --ff-only &&
export WORKDIR &&
FLEET_MPI_MODE=bundled ./fleet auto site01 --plan
```

**2. Test the bundled MPI after the non-MPI trial.** This starts a fresh runtime comparison with the existing SIF, runs the Python installation, attempts a certificate-verified download on login and requests both Slurm or PBS jobs. Omit `FLEET_HTTPS=1` for offline Python installation only. To defer submissions, append `--login-only` and later run `./fleet auto site01 --resume`.

```bash
export WORKDIR &&
FLEET_MPI_MODE=bundled FLEET_HTTPS=1 ./fleet auto site01 --use-image
```

**3. Read the evidence.** After the jobs finish, use the command below and open `fleet-results/REPORT.html`. The one-node job places two ranks on one host. The two-node job puts one rank on each of two hosts. Both verify the same SIF digest, nonzero UID, rank count, placement and a sum of 3. Each rank checks its own host policy. A pair of disconnected singletons fails.

```bash
export WORKDIR &&
./fleet status site01
```

| Report section | How to read it |
| --- | --- |
| **Which MPI actually ran** | A passing collective and confirmed libraries are separate facts. `host` requires the same device, inode and SHA-256 as a reference on that compute host. `bundled` requires the expected image path and the pinned wheel's library digest. Missing or conflicting evidence stays visible. |
| **Runtime libraries by compute rank** | Check both ranks for the MPI family, source, libfabric mapping, launcher, programming environment, ABI module and full digests. The kit traces the version symbol through mpi4py's loaded extension and its executable memory mapping. A filename or loaded module alone cannot establish selection. |
| **FIPS evidence inside the application image** | The host flag must be 1. When the private build produced a verified Go control, the kit executes it separately inside the same SIF using each runtime. It checks that program's FIPS status and SHA-256 known answer. See [Go's FIPS guide](https://go.dev/doc/security/fips140). The login history shows the Apptainer binaries' build metadata separately. |
| **Crypto observations by workload** | Python checks its hash and TLS libraries' FIPS defaults, a SHA-256 known answer, TLS client setup and the login CA bundle. `0` means off. `unknown` can indicate hidden symbols. `mixed` means the ranks differ. See [OpenSSL default properties](https://docs.openssl.org/3.5/man3/EVP_set_default_properties/). Only the HTTPS stage exercises a live TLS connection. Use a [site endpoint](#run-one-application-image-across-sites) with a known DoD chain for DoD trust. |

**What a pass means.** The checks establish whether these workloads run on hosts with FIPS enabled. Each application has its own crypto libraries. Python can install a wheel and pass its hash test while reporting FIPS off. A successful Go control does not attest the running CLI, starter or Python process. The report preserves separate findings even if the workload passes.

**Launcher choice.** With `FLEET_MPI_MODE=bundled` the kit selects the common image's MPICH 4.1.3. If Slurm advertises `pmi2` at job time it tries that plugin, unless you configured `SRUN_MPI` or `MPI_LAUNCHER`. Otherwise it uses the scheduler default. Direct launch requires a compatible process manager. A working local `mpiexec` does not establish [Slurm PMI compatibility](https://slurm.schedmd.com/mpi_guide.html). PBS uses the site `mpiexec` by default. Check the private log for a singleton or initialization error.

**4. Test the site MPI separately when the site configuration is ready.** An ordinary run uses `FLEET_MPI_MODE=observe` and records the actual libraries without requiring a specific MPI. The stricter `cray` setting below requires the Cray MPI family, a host MPI symbol and a host libfabric mapping on both ranks with matching digests. It enables HPE's [MPICH_OFI_VERBOSE](https://cpe.ext.hpe.com/docs/26.03/mpt/mpich/intro_mpi.html) for the private rank logs. Check the provider there. A mapped libfabric cannot prove CXI traffic or bandwidth. This setting checks the connection you configure. It does not guess a compiler or install the Cray stack.

- **CPE systems with the ABI module.** [HPE's MPICH ABI instructions](https://cpe.ext.hpe.com/docs/25.09/mpt/mpich/intro_mpi.html#using-mpich-abi-compatibility) require a dynamically linked compatible application, OS and compiler environment. Use the compatible `PrgEnv-*` for that application, often `PrgEnv-gnu` for a GNU build. The compiler used to build Apptainer does not select the application's ABI. Where supported, replace the loaded `cray-mpich` module with `module swap cray-mpich cray-mpich-abi`. Put site-specific module commands in `site.local.sh` so the batch worker repeats them. Check [mpi4py's Cray guidance](https://mpi4py.readthedocs.io/en/stable/install.html#hpe-cray-os).
- **SUPS systems.** Follow the site's [compiler-specific Cray MPICH packaging](https://cpe.ext.hpe.com/docs/latest/sups/docs/user/cray-mpich.html) and [container integration](https://cpe.ext.hpe.com/docs/latest/sups/docs/user/sups-utility.html). The SUSE OS alone does not identify the programming stack. This kit creates a generic application SIF. It does not supply HPE libraries or automatically invoke `hpc-container-wrapper`. If the site requires that wrapper or a vendor base, establish that integration separately. A Cray library shipped only inside a vendor image will not count as host injection.
- **Expose the libraries.** Use the site's read-only `MPI_BINDS`, `MPI_LIBDIRS` and launcher settings in `portable.local.sh` as [described below](#run-one-application-image-across-sites). Account for PMI, XPMEM, libfabric, its provider and any site dependencies. The host lookup checks module paths, bind sources and standard library directories. To require a specific pair, set `FLEET_HOST_MPI` and `FLEET_HOST_FABRIC` in that file to the exact absolute host library filenames. These are comparison references, not additional mounts. Keep host paths private.

After the first trial finishes, use the existing bundle for the second comparison. The saved history preserves the earlier run. The MPI target is part of the test identity, so a bundled run cannot supply the missing half of a Cray run.

```bash
export WORKDIR &&
FLEET_MPI_MODE=cray FLEET_HTTPS=1 ./fleet auto site01 --use-image
```

### What the automatic run handles

| Check | Automatic action |
| --- | --- |
| Storage and compiler | Test execution in the installation directory and try `BUILD_TMPDIR`, `WORKDIR` and private trial scratch. Compile, link and run a GCC probe with Linux headers. Use that GCC for the private build and restore the site MPI wrapper for the MPI test. GCC itself is never built. |
| Go and FIPS | Check the loaded Go first. If absent, too old or unsupported, select the pinned, checksum-verified **prebuilt Go 1.26.12** on Linux x86_64. Other architectures need a compatible local Go. The private build checks cgo and the crypto provider. Red Hat Go 1.26 uses the native FIPS path to avoid the image OpenSSL startup dependency. A failed FIPS test is never retried with relaxed settings. |
| libseccomp and SquashFUSE | Compile, link and run a libseccomp probe. Build private libseccomp if the installed files do not work, even when metadata exists. Try a private SquashFUSE helper for the private build if missing. Kernel policy and device access still apply. |
| Native package | Use pinned EPEL on supported EL9 x86_64 hosts. Try [Zypper download](https://manpages.opensuse.org/Tumbleweed/zypper/zypper.8.en.html) with existing metadata on SUSE, or DNF download on supported older EL hosts. Verify the RPM signature and payload before private extraction. An unavailable or incompatible package leaves its own row blocked. A [local signed RPM and digest](#run-on-a-new-system) override discovery. |
| Login and compute | Try system, RPM and private build independently. Eligible non-setuid runtimes repeat the shell, identity, namespace and writable bind checks on compute nodes. A login namespace or FUSE restriction can still permit a compute test. The kit needs a usable control SIF and verified executable. |
| No application SIF yet | Try to assemble a local Python image using the private build and host CPython 3.10+. Install a pinned wheel offline. Compile the local MPI program with `mpicc` or the site `cc` wrapper and retry missing compiler support in the allocation. These local checks do not count toward shared-image portability. |
| [One application SIF](#run-one-application-image-across-sites) configured | Test the same pinned SIF with each eligible runtime. Run Python on login and the in-image mpi4py collective in both allocations. Configure a site wheel URL to test HTTPS with your selected public CA bundle. An invalid image digest blocks this test. |

### Only if a site needs overrides

**PBS needs no hand-written job template.** The kit generates [PBS Pro or OpenPBS](https://help.altair.com/2024.1.0/PBS%20Professional/PBSUserGuide2024.1.pdf#page=42) and [Slurm](https://slurm.schedmd.com/sbatch.html) scripts. It omits the queue, partition and account by default. The site must supply usable defaults or you must supply the required fields. If both `qsub` and `sbatch` are visible, select the scheduler explicitly. If neither is visible, load the site environment before resuming.

Put only the settings you need in **`scheduler.local.sh`**. This file is private and can be edited before `--resume`. The example values below are placeholders.

```bash
FLEET_SCHEDULER=pbs
FLEET_ACCOUNT=your_account
FLEET_QUEUE=your_queue
FLEET_WALLTIME=00:10:00
# FLEET_PBS_ARGS=(-P your_project)
# FLEET_SLURM_ARGS=(--constraint=cpu --qos=normal)
```

For Slurm use `FLEET_SCHEDULER=slurm` and put the partition in `FLEET_QUEUE` if required. After a rejection, inspect the private error file printed by the command. An ambiguous reply is left for queue inspection to avoid submitting a duplicate.

For compiler or module choices, use **`site.local.sh`** before starting the trial. A different GCC path and a site-specific minimum are optional. For example, set `FLEET_GCC=/opt/gcc/bin/gcc` and `FLEET_GCC_MIN=11` if that is your site's choice. Supply `MPICC=cc` if the Cray wrapper is preferred. Keep any needed module setup here so batch workers can load it too. The three private settings files stay out of Git.

For an existing saved trial that you only want to import, use the next section. For manual testing, [run the login comparison](#run-on-a-new-system) and [application checks](#run-one-application-image-across-sites) separately.

## Continue an existing three-way comparison

In the checkout where `./try-rpm summary` showed both images, use a short alias such as `site01`. Keep that alias for this system. The import reads the saved evidence, including the native rebuild when present. It starts no containers and makes no downloads beyond the Git update.

```bash
git pull --ff-only &&
export WORKDIR &&
./fleet collect site01
```

**Only if the private build failed on plain with the required OpenSSL backend error and you have not run the native rebuild yet**, use this block instead. It keeps the original result and retests the same images with a second private build using the same Red Hat Go 1.26 compiler. Run the collection even if a launch failed.

```bash
git pull --ff-only &&
export WORKDIR &&
{
    ./rebuild-native
    ./fleet collect site01
}
```

## Run on a new system

On the login node, start in a writable project directory on executable storage. This is the standard sequence on RHEL, compatible EL hosts and SUSE. Use a different alias for each machine. Keep your preloaded modules. You need Bash, Python 3.6 or newer and Git for the entry point.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
cp site.example.sh site.local.sh
```

Only change the inputs below when required. Keep site-specific values in the private `site.local.sh`. The script loads it automatically.

| Input | Default and allowed site variations |
| --- | --- |
| RPM source | On supported EL9 x86_64 hosts the kit checks the pinned Fedora EPEL 9 Apptainer 1.6.1-1 package. EPEL is a supplemental repository. For SUSE, other OS releases or a different site channel, supply the matching signed RPM and trusted digest below. Without a suitable source, phase 2 records BLOCKED. No EL9 package is selected automatically for SUSE. |
| Compiler | Use the preloaded compiler. The source requires Go 1.26.10 or later. Load a compatible module when needed. Where allowed, `export USE_STAGED_GO=1` selects the kit's pinned upstream toolchain on Linux x86_64. The report records the embedded Go separately for each binary. |
| Storage | The kit uses `BUILD_TMPDIR`, then `WORKDIR`, then private work storage. Select an executable path if `/tmp` is `noexec`. A `nodev` warning alone does not establish a failed launch. |
| Image | Leave `SIF` unset for a small plain SIF created once per trial. To test **the exact same bytes across sites**, supply a trusted, compatible SIF and its SHA-256 below. The shell challenge needs `/bin/sh`, `id`, `readlink` and `cat`. |
| Overlay | Keep the defaults for the first run. If testing `export OVERLAY_MODE=driver`, use a separate run. The command applies that choice to all three phases and records a block where a runtime cannot use the temporary configuration. |
| Other inputs | Set `SYSTEM_APPTAINER` only to select a different existing CLI. Use `CA_BUNDLE` for an approved public CA bundle if downloads need it. Missing libseccomp development metadata triggers a verified private build of libseccomp. |

<details>
<summary>Optional settings for a local distribution RPM or shared SIF</summary>

Use the relevant pair in `site.local.sh`. Replace the example paths and digest strings. Obtain the trusted hashes independently. A local RPM must have a signature recognized by the host and a compatible relocatable layout. `rpm`, `rpm2cpio` and GNU `cpio` suffice for the package step. DNF and Zypper are not required for extraction.

```bash
export FLEET_RPM_PATH=/absolute/path/to/apptainer.rpm
export FLEET_RPM_SHA256=replace_with_trusted_lowercase_sha256
```

```bash
export SIF=/absolute/path/to/shared.sif
export SIF_SHA256=replace_with_trusted_lowercase_sha256
```

</details>

**Run the three phases.** Replace `site02` with the alias for this machine. Reuse this command from the checkout for each fresh trial. It can take several minutes.

```bash
export WORKDIR &&
./fleet run site02
```

The kit records the initial inventory, checks the host FIPS flag, tests the system and the RPM, then builds and tests our copy. The first usable builder can assemble the control SIF. If a later builder supplies the image, the kit retries any earlier phase blocked only by image creation. The source build itself has no dependency on an installed Apptainer. The kit preserves all earlier work directories. A nonzero exit can indicate a partial run with usable records. Read the printed table and the named private logs.

## Collect results across systems

**No machine discovers the others.** Run the tests in each site's terminal. Those commands save private JSON records in that checkout's `fleet-results/`. Choose **one** reporting checkout on a machine you already use for internal transfers. It needs Bash and Python 3.6+, with no Apptainer requirement. Pick one of the two ways below to get the records there.

### Option A — files only

Use this when systems cannot SSH to one another. On the reporting machine, from the kit directory, create the destination once.

```bash
mkdir -p -m 700 fleet-results
```

Copy the `fleet-results/*.json` files from each site into that directory using your usual file transfer or shared storage. Preserve their names. Include the login record for each application test. Skip logs, configuration, images and generated reports. Then run this offline on the reporting machine.

```bash
./fleet report
```

### Option B — pull saved records over SSH

Use an existing gateway or workstation **that can already reach the login hosts**. Each connection starts there. A site never needs access to another site. Use your existing OpenSSH aliases, authentication and jump-host settings. Known host keys and a working remote `python3` are required. No credentials belong in this file.

On the reporting machine only, replace the sample aliases and paths first. The left-hand labels must match the aliases used for the tests. Each `directory` is the remote kit directory, absolute or relative to your remote home. Omit `~/` and the trailing `fleet-results`.

```bash
umask 077
if [[ ! -e fleet.local.json ]]; then
    cat > fleet.local.json <<'JSON'
{
  "sites": {
    "site01": {"ssh": "first-login", "directory": "apptainer-rootless-check"},
    "site02": {"ssh": "second-login", "directory": "projects/apptainer-rootless-check"}
  }
}
JSON
fi
./fleet gather --plan
```

The preview opens no connections. Once the mapping is right, pull and regenerate both reports.

```bash
./fleet gather --pull
```

Retry one site with `./fleet gather --pull site02`. The collector runs a small read-only Python reader over SSH at each selected site. It retrieves matching JSON records only. It does not distribute the kit, transfer the SIF, run tests or request allocations. It limits each site to 120 seconds, 64 records and 4 MiB per pull. For larger histories, use file transfer.

### Read the results

| Private output | What to look for |
| --- | --- |
| `fleet-results/REPORT.html` | Printable overview, site-by-site results and detailed evidence. Open offline in a browser. No web server or external assets needed. |
| `fleet-results/SUMMARY.md` | Latest login comparison per alias, which packages ran without a rebuild, where results diverged and how many systems demonstrated the same application image. |
| `fleet-results/REPORT.md` | Every trial, OS, host FIPS flag, prerequisites, package and source identities, embedded Go and crypto profiles, image hashes, original failures, rebuilds, application attempts and collection status. |

The reporter checks digests and removes identical copies. It never contacts a host. File checksums detect changes but cannot identify the sender. A manually assembled report counts only supplied sites. A pull also lists pending sites, errors and incomplete transfers in `gather-status.tsv`. Previously retrieved results stay visible as history if the latest pull failed. Retrying another site preserves that status. A fresh pull still describes the **original test date**. A tie between conflicting results needs a new measurement. For a separate file-only analysis use a separate reporting checkout.

| RPM vs our build | Meaning on one image |
| --- | --- |
| MATCH | Both passed with comparable settings. Each preserved the nonzero UID, created user and mount namespaces, and returned the writable bind challenge. |
| DIFFER | One passed and the other failed. Read the failure and compare package release, embedded Go, provider and storage. |
| BOTH FAIL | Neither passed the launch. |
| MIXED | Different hosts or unconfirmed or different overlay selections limit the comparison. |
| OPEN | A phase was blocked or untested. |

The system column stays independent. A plain control built separately on each site may contain different host libraries. Even a login MATCH everywhere cannot establish that one application traveled between systems.

## Run one application image across sites

**[Build once](#build-the-common-image-on-one-system), transfer the finished SIF, then run the identical file everywhere.** The small login proof tests shell startup separately. Keep the kit, work directory, selected executable and SIF at paths accessible from the allocated nodes. The common image and the login proof have different hashes and purposes.

The [automatic recipe](discovery/common.sh) targets Linux x86_64. It stages [CPython 3.11.18](https://github.com/astral-sh/python-build-standalone/releases/tag/20261215), [MPICH 4.1.3](https://pypi.org/project/mpich/4.1.3/) and [mpi4py 4.1.2](https://pypi.org/project/mpi4py/4.1.2/) with SHA-256 checks. It installs the wheels offline, checks their versions and packages a directory using the build host's shell and system libraries. It tries the verified private build first, then the RPM or system runtime if the previous role is unavailable. This needs executable scratch, a compatible C library and `mksquashfs`. It uses no fakeroot or container registry. See `common.log` in the evidence directory for assembly errors. For an offline **builder**, stage the five files listed in `common_inputs` in `dist/` plus the normal [offline inputs](#use-an-internal-copy). Receiving sites need only the bundle for the application.

The interpreter ships its own OpenSSL. Binding the site's public certificates tests trust separately from Apptainer's Go provider. The interpreter and MPICH use separate prefixes so compatible [site MPI libraries](https://mpi4py.readthedocs.io/en/stable/install.html#hpe-cray-os) can take priority. The bundled MPI alone does not guarantee a working Slurm or PBS launch, Cray ABI compatibility or use of the high-speed network. Inspect `MPI_LIBRARY` and `MPI_MAPPED` in each rank log and compare both placements. Supply site binds if needed below.

<details>
<summary>Optional one-time offline build from a local MPICH base</summary>

Use [examples/portable.def](examples/portable.def) on one Linux builder that supports user-space definition builds with fakeroot. This can require additional UID mapping support beyond the login proof. Start from a trusted local base that already has compatible dynamic MPICH, CPython, SSL and venv. Use a CPU target and a [supported MPICH ABI](https://www.mpich.org/abi/) common to the intended hosts. Stage the pinned pip wheel and one compatible, trusted mpi4py wheel in `dist/`. Supply the original wheel filename and independently obtained digest. Set `APP` to the chosen builder's absolute Apptainer path. Verify the base image before use.

```bash
"$APP" build --fakeroot --disable-cache \
  --build-arg "base=$BASE_SIF" --build-arg "wheels=$PWD/dist" \
  --build-arg "mpi4py_wheel=$MPI4PY_WHEEL" --build-arg "mpi4py_sha256=$MPI4PY_SHA256" \
  "$PWD/portable.sif" examples/portable.def &&
sha256sum portable.sif
```

Keep that digest in the internal image record. Distribute the final SIF through shared storage or your file transfer service, independently of Git. Use that recorded digest for every copy.

</details>

**Only for a custom SIF or the manual `./fleet app` commands**, first complete the login comparison. For a custom image use CPython 3.10+, SSL and `mpi4py` importable by `python3 -I`. Set both values in a private `portable.local.sh`. Skip this block for automatic bundle runs.

```bash
umask 077
if [[ ! -e portable.local.sh ]]; then
    cat > portable.local.sh <<'SH'
export RESEARCH_SIF=/shared/images/portable.sif
export RESEARCH_SHA256=replace_with_original_lowercase_sha256
SH
fi
```

**Python and certificates.** Stage the wheels once with `./check fetch --python` on a connected host or use the staged inputs below. The default CA search covers common EL and SUSE paths. If needed set `export CA_BUNDLE=/absolute/path/to/public-ca-bundle.pem` in `portable.local.sh` to use a combined system and DoD trust bundle. The kit binds public certificates read-only. It verifies the pinned wheel and installs and imports `idna` in fresh user storage. The image never changes.

```bash
./fleet app site01 rpm python
```

Where HTTPS is permitted, `./fleet app site01 rpm https` also downloads the pinned wheel with certificate and hostname verification. The default endpoint is `files.pythonhosted.org`. For the internal test, set `PORTABLE_WHEEL_URL` in `portable.local.sh` to a direct, credential-free HTTPS URL for the identical `idna-3.22-py3-none-any.whl` on a site mirror. Use an endpoint with a known DoD chain to demonstrate that trust path. Offline installation exercises the certificate file and pip. It does not exercise HTTPS.

**MPI.** The launcher comes from the site. The Python interpreter and mpi4py come from the SIF. If required, set `SRUN_MPI` to the site's Slurm plugin, `MPI_BINDS` to comma-separated `/host/path:/image/path:ro` entries and `MPI_LIBDIRS` to colon-separated in-image library paths in `portable.local.sh`. A site-specific `MPI_LAUNCHER` can select a two-rank launcher or wrapper. Check [MPI and process manager compatibility](https://apptainer.org/docs/user/main/mpi.html). UCX and libfabric cannot make unrelated MPI implementations interchangeable. Treat [HPE SUPS](https://cpe.ext.hpe.com/docs/latest/sups/docs/user/cray-mpich.html) as a separate programming environment from the host OS. Verify the supported launch method and libraries on each system.

The automatic workflow reads `portable.local.sh` and submits both jobs for you. The allocation commands below are for manual testing only.

From the kit directory, request **one allocation at a time**. These Slurm examples use the default account and partition and run the command in that allocation.

```bash
salloc --nodes=1 --ntasks=2 --time=00:10:00 ./fleet app site01 rpm one
```

```bash
salloc --nodes=2 --ntasks=2 --ntasks-per-node=1 --time=00:10:00 ./fleet app site01 rpm two
```

For PBS Pro or OpenPBS, request `qsub -I -l select=1:ncpus=2:mpiprocs=2 -l walltime=00:10:00`. Inside the allocation use `cd "$PBS_O_WORKDIR" && ./fleet app site01 rpm one`, then exit. Repeat with `qsub -I -l select=2:ncpus=1:mpiprocs=1 -l place=scatter -l walltime=00:10:00` and `cd "$PBS_O_WORKDIR" && ./fleet app site01 rpm two`. The default PBS launcher is `mpiexec -n 2`.

Replace `site01` at each site. Repeat the same commands with `system` and `build` in place of `rpm` to compare all three. The application runner verifies the executable against the latest login record. If multiple local copies match, set `FLEET_APP` to the exact absolute executable for that role only. Each test writes its own JSON. [Collect again](#collect-results-across-systems) after the jobs.

**What counts as portable?** The summary groups successful offline Python, one-node MPI and two-node MPI by full SIF digest, test digest and runtime role. It requires at least two distinct site aliases. Check the numerator against the entire intended fleet. HTTPS is reported independently. Two ranks must communicate, sum 1 and 2 to 3 and confirm the requested number of hosts. A pair of unrelated single-rank processes fails. The local job log records the MPI library and mapped libraries. Network transport, native performance and LAMMPS need their own measurements.

## Use an internal copy

Keep the generic kit in your internal GitLab. Distribute the same reviewed revision internally. Store private settings, results, logs, images and staged files outside version control. The kit never pushes results. No GitHub remote is required on the systems.

1. On a connected staging host run `./check fetch --seccomp --python`. Add `--go` if using the staged Go option. Transfer the verified source archives and pinned wheels to each kit's `dist/`.
2. For EPEL 9 x86_64 stage `apptainer-1.6.1-1.el9.x86_64.rpm` and `RPM-GPG-KEY-EPEL-9` in `dist/` or set `FLEET_RPM_DIR` to their directory. For another channel use the local RPM and digest settings above.
3. Set `export FLEET_OFFLINE=1` before `./fleet auto site02` or `./fleet run site02` to use staged inputs. It skips the automatic source, package and wheel downloads and disables the optional HTTPS test. For automatic fallback on x86_64 include `--go --squashfuse` in the staging command. Standalone `./check fetch` is an explicit download command. File-only reporting remains available everywhere.

## Which RPM supplies the helpers

Paste this into Bash on any RPM system, even without a kit checkout or an image. Use the same modules as the user running the container. It checks the active executable and the local RPM database. It does not install anything or run a container.

```bash
(
  export LC_ALL=C
  app=${SYSTEM_APPTAINER:-$(type -P apptainer)}
  [[ -x "$app" ]] || { echo "No Apptainer found"; exit 1; }
  exe=$(readlink -f -- "$app") || exit 1
  ( . /etc/os-release && echo "$PRETTY_NAME  $(uname -m)" )
  echo "Active CLI = $exe"
  "$app" version || echo "CLI failed to start"
  printf 'Kernel FIPS flag = '
  cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown
  sha256sum -- "$exe"
  if rpm -qf --qf 'CLI RPM = %{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}  Vendor = %{VENDOR}\n' "$exe" 2>/dev/null; then
    echo "Helper files listed in the CLI RPM"
    rpm -qlf "$exe" | grep -E '/(gocryptfs|fuse2fs)$' || echo "  none listed"
  else
    echo "CLI RPM ownership unknown. This could be a separate installation."
  fi
  lib=$("$app" buildcfg LIBEXECDIR 2>/dev/null) || lib=
  for h in gocryptfs fuse2fs; do
    echo "--- $h ---"
    for where in bundled PATH; do
      if [[ $where == bundled ]]; then
        [[ $lib == /* ]] || { echo "bundled = unknown"; continue; }
        path="$lib/apptainer/bin/$h"
      else
        path=$(type -P "$h") || path=
      fi
      [[ -x $path ]] || { echo "$where = absent"; continue; }
      echo "$where = $path"
      rpm -qf "$path" || echo "RPM owner unknown"
    done
  done
)
```

**Read the CLI RPM file list first.** A matching entry means that RPM ships the helper. If the helper appears only on PATH, the package printed under its path tells you who supplies it. A separate package can provide it even when `bundled = absent`. An unowned CLI may coexist with a different installed RPM. Compare the OS, CLI RPM release, vendor and executable SHA-256 between hosts.

These are file locations. Apptainer's configured search path can differ. Neither a file on disk nor silence at startup proves that the site supports encrypted mounts. For ordinary execution, use the next check.

## Quick SquashFS check

Paste this block into Bash on the login node. It uses the existing kit and its original plain `work/proof.sif`. No Git pull, rebuild, download or job submission is needed. To compare systems with the same trusted SIF, set `QUICK_SIF` to its absolute path before pasting and compare the printed SHA-256 values.

```bash
(
  cd "$HOME/apptainer-rootless-check" || exit 1
  if [[ -f site.local.sh ]]; then source ./site.local.sh || exit 1; fi
  app=${SYSTEM_APPTAINER:-$(type -P apptainer)}
  img=${QUICK_SIF:-${WORK:-$PWD/work}/proof.sif}
  [[ -x "$app" ]] || { echo "Check SYSTEM_APPTAINER or PATH"; exit 1; }
  [[ -f "$img" ]] || { echo "Missing proof.sif. Set QUICK_SIF to a trusted local SIF."; exit 1; }

  echo "System executable = $app"
  "$app" version || exit 1
  printf 'Kernel FIPS flag = '
  cat /proc/sys/crypto/fips_enabled 2>/dev/null || echo unknown

  lib=$("$app" buildcfg LIBEXECDIR 2>/dev/null) || lib=
  for helper in fuse2fs gocryptfs; do
    bundled=unknown
    if [[ $lib == /* ]]; then
      bundled=no
      if [[ -x "$lib/apptainer/bin/$helper" ]]; then bundled=yes; fi
    fi
    echo "$helper  bundled=$bundled  PATH=$(type -P "$helper" || echo absent)"
  done

  list=$("$app" sif list "$img") || exit 1
  echo "$list"
  [[ $list == *'FS (Squashfs/*System/'* ]] || { echo "Skipping non-plain or unknown image"; exit 1; }
  sha256sum -- "$img" || exit 1
  rc=0
  "$app" exec "$img" /bin/sh -c 'echo CONTAINER_SUCCESS' || rc=$?
  echo "Exit code = $rc"
  exit "$rc"
)
```

**Pass** means you see both `CONTAINER_SUCCESS` and `Exit code = 0`. The [two INFO messages](https://github.com/apptainer/apptainer/issues/3484) concern EXT3 mounts through `fuse2fs` and [encrypted images using `gocryptfs`](https://apptainer.org/docs/user/1.5/encryption.html). Neither helper is needed for this plain SquashFS test. Those messages alone do not indicate a FIPS failure. If execution fails, keep the first fatal error and exit code.

The helper rows check the installation's bundled directory and your shell PATH. Apptainer may have additional search paths. Finding a helper does not prove an encrypted image will run. This check covers only execution of the selected plain image with `/bin/sh`.

## Compare EPEL 1.5.3

On **EL9 x86_64 only**, run the same existing plain SIF with the site executable and Fedora's `apptainer-1.5.3-1.el9.x86_64`. This specific RPM includes `gocryptfs` and `fuse2fs` in `/usr/libexec/apptainer/bin`. Its CLI SHA-256 is `f87a7538d723c30d16f9427a4a56b0877c006bba68e5ca0556817463423e2486`. Compare that with the installed CLI hash above to see whether the binaries match. Settings and helper packages can still differ.

Use your existing checkout and `work/proof.sif`, or export `QUICK_SIF` with the absolute path of a trusted unencrypted SIF containing `/bin/sh`. Update the checkout when no job is using it.

```bash
(
  cd "$HOME/apptainer-rootless-check" &&
  git pull --ff-only &&
  ./quick-rpm-153
)
```

Look for **Site PASS** and **EPEL PASS**. Each requires `CONTAINER_SUCCESS` and zero exit status. Compare any INFO or FATAL lines in `Site.log` and `EPEL.log` under the printed private directory. If preparation stops, see `package.log`. The host FIPS flag is recorded as context. This tests execution only. It leaves builds, encrypted mounts and other operating systems untested.

The script checks the OS before downloading and stops on SUSE or other incompatible hosts. It gets the [exact archived RPM](https://kojipkgs.fedoraproject.org/packages/apptainer/1.5.3/1.el9/x86_64/) and [Fedora's original signing header](https://kojipkgs.fedoraproject.org/packages/apptainer/1.5.3/1.el9/data/sigcache/3228467c/x86_64/) from Koji, which stores those files separately. It checks both SHA-256 pins, restores the header, checks the complete signed RPM digest and verifies the signature against the pinned EPEL 9 key in a private RPM database. The extracted copy uses its packaged configuration. No system installation, image build, job submission or fleet run occurs. The regular `./try-rpm epel9` version stays unchanged.

## Why the upgrade became difficult

A private source installation writes to directories owned by the user. Compilers, development headers, libseccomp and filesystem helpers can often come from an application team. Linux [user namespaces](https://apptainer.org/docs/admin/main/user_namespace.html) allow a process to create its own mount view while retaining its host identity. The site controls kernel limits, device access and mount policy. A failed namespace or FUSE test warrants checking local access and node class before attributing it to a missing administrator change.

The general FIPS issue affected particular binaries and image libraries. In [the EPEL investigation](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c82), the starter looked for a particular version of `libcrypto` inside the container. [Apptainer 1.5.2 changed the Red Hat Go build settings](https://github.com/apptainer/apptainer/pull/3579) to give a clearer strict-mode failure. [Some images still failed](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c81). The Go compiler loaded in your shell cannot change how a prebuilt binary was compiled.

The current private build selects [native Go FIPS on Red Hat Go 1.26](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/012-default-fips-snapshot.patch#L142-L186) with strict mode and automatic host detection. [Red Hat Go 1.27](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md#L15-L33) also supports the native path. That removes the Go startup dependency on image OpenSSL libraries. Applications may still need their own libraries. The three phases show whether a packaged binary already works on that host and where a private build makes a measurable difference.

<details>
<summary>Reference for individual commands, previous trials and additional workloads</summary>

The commands below are independent tools. The older two-runtime comparisons use their own working directory and do not automatically switch to a fleet build. For background see [release history](HISTORY.md), [version features](UPGRADE.md), [security backports](PATCHES.md), [build troubleshooting](START-HERE.md), [RPM details](RPM-DISCOVERY.md) and [native rebuild internals](NATIVE-BUILD.md).

## Prepare once

1. Use the download block above on the target host. Optional flags for `./check fetch` include `--go` for Linux x86_64 Go, `--python` for the test wheels and `--squashfuse` for the helper source. Existing archives are checked and reused.
2. Keep preloaded tools. Load modules for missing tools only. Copy `site.example.sh` to `site.local.sh` once and edit the module lines and paths for the cluster. Run `source ./site.local.sh` in Bash before manual commands. Batch jobs source this file themselves.
3. The system reference defaults to `apptainer` on PATH. If necessary, set `SYSTEM_APPTAINER` to the absolute site binary. Keep the same module and path across nodes. Use a fresh private `WORK` per build, defaulting to `work/` under the kit. Keep the kit and `WORK` at the same absolute paths across nodes.
4. Use an approved Go 1.26.10+ toolchain. Set `export USE_STAGED_GO=1` to select the staged Go. Default `REQUIRE_HOST_FIPS=1` stops if the host flag is missing or off. For a clearly labeled lab only, `REQUIRE_HOST_FIPS=0` leaves the module, provider and binary checks in place. A successful test is evidence for the tested configuration.
5. Start with the site SquashFUSE module if available. If the helper is missing, run `./check squashfuse` on an approved build host before verification. This optional step [builds the helper privately](SITE.md#private-squashfuse-helper). You can also run it after an overlay failure and repeat `./check test` without rebuilding Apptainer.

[Site requirements and troubleshooting](SITE.md) cover RHEL/SUSE prerequisites, CA bundles, filesystem constraints and MPI settings. [Lab results](LAB.md) describe what has already run.

## Verify, build, test

| Step | What it establishes |
| --- | --- |
| `./check assess login`, `./check assess build`, `./check assess compute` | Checks individual prerequisites. The build role also compiles probes. Read each row in `./check status`. |
| `./check packages` | Identifies installed binaries, RPM owners and the latest visible native repository candidate using the local cache. |
| `./check rpm`, `./check rpm-plan`, `./check rpm-test` | Build a separate RPM, test its local dependencies, then exercise an administrator-installed package. See [ADMIN.md](ADMIN.md). |
| `./check rpm-fips installed` or `./check rpm-fips` | Compare the CLI and starter's recorded Go versions and crypto settings in the installed or candidate RPM. This is a static check. |
| `./check research 1` or `./check research 2` | Runs the same approved LAMMPS image under the selected runtimes in a matching allocation. |
| `./check fips` | Optional isolated check of the host and the Go crypto provider. It runs automatically during verification and build. |
| `./check verify` | Checks the system executable, real user and mount namespace creation, access to FUSE, image tools, source hashes, C headers, and a compiled Go FIPS probe. Validates configured image hashes, workload paths and optional Python inputs. Records the system path, digest and build configuration. |
| `./check build` | Builds from vendored sources with `--without-suid` under `$WORK/install`. Checks ownership, set-ID bits, absence of starter-suid, file capabilities if getcap is available, and Go metadata on the CLI and starter. |
| `./check version` | Checks the private executable's ownership, privilege bits and prefix. Prints the expected, configured and reported versions. A mismatch fails the audit. |
| `./check image` | Builds a new local SIF offline. Skip this step when supplying a trusted SIF and digest. |
| `./check storage` | Shows mount flags for the working and temporary filesystems. Checks the selected image digest when present. No execution or FIPS test. |
| `./check linkage` | Lists host dependencies and checks the dynamic loader inside a kit OpenSSL SIF. |
| `./check hello` | Runs a cow greeting and checks your UID inside the existing SIF with your private installation. The optional OpenSSL image also runs the compiled Go probe inside the container. |
| `./check login` | Uses the existing SIF for one smoke test per runtime. Verifies the UID, user and mount namespaces and a writable bind. No builds or scheduler calls. |
| `./check test` | Runs the full local comparison. Creates a small local SIF if needed, inventories features, saves separate logs and explains the result. |
| `./check status` | Writes a private [review draft and technical summary](FLEET.md#decision-record-for-each-site) for the selected image. |
| `./check report` | Lists all attempted stages, including earlier failures and other images. |

If the login host restricts compilation, use `./check host` there first. On an approved build host, follow [START-HERE.md](START-HERE.md#5-verify-and-build) to stop after image creation. The optional batch build jobs run verification, the build and the full local comparison together. Return to the login host for `./check login` if permitted.

To show that the account can **build a container**, leave `SIF` unset on the build host. Both installations convert the same small directory into separate SIFs and run the results. A second check rebuilds the same existing SIF with each runtime. These tests cover local image assembly without root. Installing arbitrary OS packages from a definition file can require additional host support.

## Use the containers you actually run

**One primary image.** Set `SIF` to the approved image's absolute path and `SIF_SHA256` to its trusted lower-case digest. Use the same settings during verification and testing. This skips generation and rebuilding of the fixture. The primary image must support `/bin/sh`, `id`, `cat` and `readlink`. For MPI, provide compatible libraries or site binds. The small built-in fixture works without a registry.

**Several images or application-specific checks.** Keep the built-in fixture for the standard checks and add `SITE_CASES`. Copy `site-cases.example` to `site-cases.local`, set `export SITE_CASES=/absolute/path/to/site-cases.local` and put one case per line in that file.

```text
label|sha256|absolute SIF path|optional absolute script path|optional mode
```

Use a unique label with letters, digits, hyphens or underscores. Omit trailing optional fields. Use only trusted images and scripts. Each case runs a namespace and writable-bind test with both installations. An optional shell script runs inside both containers with `/bin/sh -e`. It must exit nonzero on a wrong result. For example, a Python workload can actually test the calculation that matters.

```sh
python3 - <<'PY'
import numpy as np
if np.dot([2, 3], [4, 5]) != 23:
    raise SystemExit("Unexpected result")
PY
```

The optional fifth field accepts `nv`, `rocm` or `contain` for the application script. Use accelerator cases only on allocated GPU nodes and assert real device access in the script. Set `SITE_CASES` only in the relevant jobs if your login node lacks those devices. A matching result means both assertions passed. Each runtime has its own log with stdout and stderr.

## Compare compute nodes

Submit from the kit root. Add your site's project, partition or queue flags. Wait for the one-node result before requesting two nodes.

| Scheduler | Build once if required | One node, two ranks | Two nodes, one rank each |
| --- | --- | --- | --- |
| Slurm | `sbatch jobs/build.slurm` | `sbatch jobs/one.slurm` | `sbatch jobs/two.slurm` |
| PBS Pro / OpenPBS | `qsub jobs/build.pbs` | `qsub jobs/one.pbs` | `qsub jobs/two.pbs` |

The one- and two-node jobs run `./check test 1` or `./check test 2`. These commands also work in matching interactive allocations. Prepare the primary image beforehand. Both jobs require the existing file, and every rank must verify the same SIF digest as the launcher. Compare `selected_sif_sha256` in `./check report` with the passing login result. Load the same MPI environment in each. Run `./check mpi-build` ahead of time if compute nodes lack the compiler. Otherwise the first compute test builds the program once.

The host launcher runs the same [MPI program](src/mpi.c) with the system runtime and the user build in successive job steps. Each rank verifies the image, identity, namespace and bind. Two connected ranks must exchange values and reduce to 3. The test checks distinct hostnames against the requested count. Compare the names in the MPI logs with scheduler accounting. Ordinary shell checks run on the batch host. Each MPI rank tests its own compute host.

## Python and the system or DoD trust bundle

Set `export RUN_PYTHON=1` to include a paired offline installation and import. The default fixture uses local CPython 3.10+ and its standard library. A primary site SIF must supply Python if you enable this option. The kit uses the host PEM bundle or a site-approved combined file selected by `CA_BUNDLE`. It binds that file read-only and keeps certificate verification on.

Where HTTPS is allowed, `./check python-online` separately exercises a verified download from `files.pythonhosted.org` using the user installation. It needs the Python image from a preceding Python test or `./check python-image`. No batch job needs external package access. See [certificate details](SITE.md#system-or-dod-ca-certificates).

## Read the proof

Look for `Comparison summary` in the output. Each run has its own `$WORK/comparisons/…/summary.md`. It identifies the binaries, UID, host, job and SIF digest. Review these results together.

- **MATCH** means both installations passed that row. **GAP** means only the system passed. A failed reference or two failures remain unresolved. Any failed workload returns a nonzero exit.
- `system-only.txt` and `user-only.txt` compare documented commands and long options. `*.helpers`, `system-helpers-only.txt`, `*.policy` and `*.buildcfg` show installed helpers, selected configuration and compiled settings. These are inventory differences for review. They are separate from workload pass/fail. A user build with missing helpers cannot be claimed to have full feature parity without further testing.
- `userns-rw-bind.user.log` shows host and container namespace IDs, the unchanged UID, root filesystem type, hashes, and writable bind. For two nodes, inspect `mpi-2.system.log` and `mpi-2.user.log` for two distinct hosts and `sum=3`.
- Results apply only to the tested rows. Signing, encryption, GPU libraries, special filesystems and privileged features need appropriate additional cases. Review logs for hostnames, job IDs and site paths before sharing.

For a standalone test without an installed reference, use `./check preflight`, `./check build`, `./check image` and `./check smoke`. Setting `COMPARE_SYSTEM=0` selects the standalone scheduler jobs. This path supplies no side-by-side evidence.

</details>
