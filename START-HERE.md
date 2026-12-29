# Build Apptainer directly on your HPC host

**[README.md](README.md) is the fleet runbook.** This page is the reference for individual build steps and troubleshooting.

**Already compared both SIFs and only Private failed on plain?** For the required OpenSSL backend error, open [NATIVE-BUILD.md → Rebuild and test both images](NATIVE-BUILD.md#rebuild-and-test-both-images).

**Already passed `./finish login`?** [Test the prebuilt RPM on that image](RPM-DISCOVERY.md#resume-after-a-passing-login) before compute. If you have only run `./check login`, first [record the paired login](FINISH.md#1-resume-on-the-login-node).

**Just checking this system?** Use [SURVEY.md → Copy this block](SURVEY.md#copy-this-block) before downloading anything. See [UPGRADE.md](UPGRADE.md) to compare older installations and [PATCHES.md](PATCHES.md) for the evidence needed to confirm security fixes.

**No existing Apptainer is required.** Use [First install on a fresh host](FLEET.md#first-install-on-a-fresh-host) to test the independent path. The steps below compare a new private installation against a site installation. Already passed login? [Check current results and automate compute jobs](FLEET.md#after-a-passing-login).

Open this page in your browser and SSH into the target Linux host. **Copy the short Bash blocks below into that terminal, one at a time.** The host downloads the kit and Apptainer source directly from GitHub. No GitHub sign-in, manual file transfer or sudo is required.

## 1 Download the kit and Apptainer

Start in a writable project directory with a few GB free where you can run programs. If your site provides an executable `$WORKDIR`, you can run `cd "$WORKDIR"` before cloning. Use a path without spaces on shared storage if you'll test compute nodes later. The first block needs Git and curl.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
./check fetch
```

- `git clone` downloads the scripts, test programs and job templates from this public repository.
- `./check fetch` downloads the [Apptainer 1.6.1 source release](https://github.com/apptainer/apptainer/releases/tag/v1.6.1) from the Apptainer project's GitHub releases. It checks the SHA-256 and saves `dist/apptainer-1.6.1.tar.gz`.

Wait for `Verified`. **You're now inside `apptainer-rootless-check`.** Stay there for the remaining steps. Stop if a command fails.

Already cloned this repo? In the existing checkout, use `git pull --ff-only && ./check fetch` before a new run. To resume an existing build, return to its directory and keep the same version.

## 2 Load your site environment

Keep the site's preloaded environment. Load modules only for missing tools. See [site prerequisites](SITE.md#platform-requirements) for the required headers and libraries. The next block creates your local settings file if needed and shows the system Apptainer path.

```bash
if [[ ! -e site.local.sh ]]; then cp site.example.sh site.local.sh; fi
source ./site.local.sh
command -v apptainer
```

The last command should print the system Apptainer path. If your site has no Apptainer, follow [Without a system installation](#without-a-system-installation). You can save your module commands in `site.local.sh` for future sessions.

## 3 Check the host

For a new site, run [the per-host assessment](ASSESS.md) first. The inventory can still identify missing tools on a restricted login node. A system Apptainer is optional for this step.

```bash
export WORKDIR && ./check assess login && ./check status
```

On a host where you plan to run containers, check the direct SIF path.

```bash
./check host
```

Look for `PASS host`. This checks host FIPS mode, user and mount namespaces, FUSE access and mount helpers without compiling. Keep the host FIPS check enabled on site. See [FIPS checks](SITE.md#fips-evidence-and-the-go-toolchain) or [SquashFUSE setup](SITE.md#private-squashfuse-helper) if it stops here.

## 4 Select Go

On an older system start with [HISTORY.md — first survey](HISTORY.md#first-survey-on-an-older-system). Check `path_go=`, `selected_go=` and, where available, `reference_build_go=` before replacing anything. The last field describes the compiler recorded in the existing executable.

Use the site's approved Go 1.26.10 or newer if available. Check the loaded version with `go version` and proceed to step 5.

If you need Go and your site approves the upstream Linux x86_64 toolchain, this optional block downloads Go 1.26.12 from Google, verifies the archive and selects it for this session.

```bash
./check fetch --go && export USE_STAGED_GO=1
```

To keep that choice across sessions, add `export USE_STAGED_GO=1` to `site.local.sh`. The [site guide](SITE.md#fips-evidence-and-the-go-toolchain) explains Go and FIPS requirements.

## 5 Verify and build

Run this step where the site allows compilation. Leave `SIF` unset to create a small container. Verification checks the system executable, headers, Go FIPS probe and source hash. On login hosts the kit uses an exported `WORKDIR` for temporary build files when available.

```bash
./check verify
```

**If you saw `Permission denied` under `/tmp`**, use [Build with WORKDIR](#build-with-workdir). This also applies to the build and image steps.

**If verification fails on `seccomp.h` or `libseccomp.pc`**, see [Fix a missing seccomp.h](#fix-a-missing-seccomph). You can keep your existing checkout, Go compiler and work directory.

**If you saw `go_fips_enabled=false module=v1.0.0`**, use [Check Go FIPS](#check-go-fips) below.

After `PASS verify`, build Apptainer under your own account.

```bash
./check build
```

If installation ended with `Unexpected Apptainer version`, [inspect the private installation](#recover-an-unexpected-apptainer-version) before starting another build.

After `APPTAINER_SUID_INSTALL=0` and `PASS build`, create the SIF from local programs.

```bash
./check image
```

**You can stop at `PASS image`.** By default your executable is `work/install/bin/apptainer` and the image is `work/proof.sif`. Keep the build directory private. To start another build, choose a new `WORK`.

## 6 Run the login check

**If you saw `FIPS mode is enabled, but the required OpenSSL backend is unavailable`**, [test the OpenSSL image](#test-the-openssl-image) to isolate the dependency. If you already have the paired RPM comparison, [rebuild the private runtime](NATIVE-BUILD.md#rebuild-and-test-both-images).

Where permitted, run this on the login host. In a new session, return to the same kit directory, load the same modules and run `source ./site.local.sh`. The system executable path and digest must match step 5.

For a quick greeting using only your private Apptainer, run the following. It checks the image marker and user ID without requesting a writable test bind.

```bash
./check hello
```

Look for the cow, `hello_uid=` and `PASS hello`. Then compare the two runtimes.

```bash
./check login
```

Look for `MATCH` and `PASS login`. Both installations run the same SIF and check the UID, namespace changes and a writable bind. This command does no compilation or image creation and submits no jobs.

## 7 Read the results

```bash
./check status
```

The complete history from `./check report` includes unsuccessful early attempts. A later success does not remove them.

Open the `summary.md` path printed beside the login check. Review hostnames, job IDs and paths before sharing. A login pass covers one workload on one host. Other features and formal FIPS approval remain open.

Save [site workload comparisons](README.md#use-the-containers-you-actually-run) and [Slurm or PBS compute tests](README.md#compare-compute-nodes) for later. The `./check test 1` and `./check test 2` commands use MPI allocations.

## Without a system installation

Use `./check preflight` in place of `./check verify` and continue with `./check build` and `./check image`. Use `./check smoke` in place of `./check login`. A side-by-side comparison needs a reference installation.

## Test the OpenSSL image

Use this if the original `proof.sif` passed with the system runtime but your build stopped with **`the required OpenSSL backend is unavailable`**. The tiny shell image can lack the OpenSSL library that Red Hat Go needs after entering the container. The `OK` lines for the binaries and SIF confirm file hashes.

**1. Make a second image locally.** Stay in the existing kit directory. In a new session, source `./site.local.sh` first. Use the same `WORK` and the EL9 build host where image creation succeeded. No registry image, sudo or Apptainer rebuild is needed.

```bash
git pull --ff-only &&
export WORKDIR PROOF_OPENSSL=1 &&
./check image
```

Wait for `PASS image`. The new file is `$WORK/proof-openssl.sif` (normally `work/proof-openssl.sif`). The original `proof.sif` stays in place. Keep both private. This test uses the host's OpenSSL 3 libraries, FIPS provider, selected configuration files and the previously verified Go probe. See [what goes in the image](SITE.md#openssl-in-the-proof-image).

**2. Run the cow greeting** where small containers are allowed. Stay in the same shell, or set `export PROOF_OPENSSL=1` again after loading your site settings. Skip step 1 if the new image already exists.

```bash
./check hello
```

Look **after `hello_stage=exec`** for `openssl_fips_enabled=true` on Red Hat Go, `inside_image_fips_probe=passed`, the cow and `PASS hello`. This runs a shell inside the SIF without the writable bind challenge. If `/usr/bin/proof-fips` cannot load `libxpmem.so`, go to [Cray XPMEM](#cray-xpmem) before proceeding.

**3. Compare both installations** on the same new SIF.

```bash
./check login
```

Look for `userns-rw-bind | PASS | PASS | MATCH` and `PASS login`. A greeting alone does not establish that the writable bind works. If either step fails, stop and note the first `ERROR` or `FATAL` line and the comparison row if shown. Omit site paths. Keep the host FIPS settings unchanged.

If both passed, [save the image choice](#save-the-image-choice).

## Cray XPMEM

**Use this when `./check hello` reached `hello_stage=exec` and `/usr/bin/proof-fips` reported a missing `libxpmem.so` or `libxpmem.so.0`.** That path is inside the SIF. Keep the site's normal modules loaded. You do not need to install XPMEM or rebuild Apptainer for this test.

**1. Check the original image.** From your existing Git checkout on the EL9 build host, paste this block.

```bash
git pull --ff-only &&
source ./site.local.sh &&
export WORKDIR PROOF_OPENSSL=1 PROOF_GCC=0 &&
./check linkage
```

The `host_binary=` sections describe the private Apptainer, starter and host probe. Look **below `inside_image_loader=/usr/bin/proof-fips`**. If you see `libxpmem.so.0 => not found` or another `libxpmem.so` version missing there, `FAIL linkage` confirms the symptom. Continue to step 2. For a different failure, stop and keep that line. `libXpm.so` is a different library.

**2. Make a separate image.** Stay in the same shell. The kit uses the same Go toolchain and crypto checks, with `/usr/bin/gcc` as the C compiler for the new image probe only. The original host probe and images stay intact.

```bash
export WORKDIR PROOF_OPENSSL=1 PROOF_GCC=1 &&
./check image
```

Look for `image_probe_xpmem=absent`, `proof-openssl-gcc.sif` and `PASS image`. If the file already exists from a successful build, set the two options and skip image creation. If the new probe still requires XPMEM, stop and retain the dependency lines. See [Cray library paths](SITE.md#cray-library-paths).

**3. Test the new image.** On a host that permits small containers, run this in the same session.

```bash
./check linkage && ./check hello && ./check login
```

Look for `PASS linkage`, `inside_image_fips_probe=passed`, the cow, `PASS hello`, `userns-rw-bind | PASS | PASS | MATCH` and `PASS login`. The commands stop on the first failure. Only save the new choice after the login test passes.

## Save the image choice

**After `PASS login` with an EL9 OpenSSL image**, stay in that shell. This block saves the current choice in the existing private `site.local.sh`, then checks the selected file. It keeps your module lines and other settings. Leave `SIF` unset.

```bash
if [[ -f site.local.sh && ${PROOF_OPENSSL:-0} == 1 && ${PROOF_GCC:-0} =~ ^[01]$ ]]; then
    choice="export PROOF_OPENSSL=1 PROOF_GCC=${PROOF_GCC:-0}"
    if [[ $(tail -n 1 site.local.sh) != "$choice" ]]; then printf '\n%s\n' "$choice" >> site.local.sh; fi
    source ./site.local.sh && export WORKDIR && ./check storage && ./check status
fi
```

Check `selected-sif` and `selected_sif_sha256` against your passing login run. `PROOF_GCC=1` selects `proof-openssl-gcc.sif`. With `PROOF_GCC=0` the file is `proof-openssl.sif`. Keep this checkout and the same absolute `WORK` on shared storage. If you set a custom `WORK`, save that export in `site.local.sh` too. In later Bash sessions run `source ./site.local.sh` before manual checks. Both schedulers source it automatically.

**Before compute**, [record the paired login](FINISH.md#1-resume-on-the-login-node) once, then [test the prebuilt RPM](RPM-DISCOVERY.md#resume-after-a-passing-login). See [temporary storage](SITE.md#temporary-storage) if you saw `nodev`.

## Continue on compute

For the simplest batch workflow, [submit the compute tests directly](FLEET.md#automated-compute-checks). The interactive check below is an alternative.

Keep the existing installation. Skip the `jobs/build.*` scripts and `./check image`. Run the next block **inside an approved interactive compute allocation** in the shared kit directory. This is the broader local comparison without MPI. It uses scratch space and tests building and rebuilding separate small SIFs on that host.

```bash
source ./site.local.sh &&
./check storage &&
./check test
```

Look for the same `selected_sif_sha256` as login, `MATCH` on `build-sif` and `rebuild-sif`, and `PASS test`. The site Apptainer path and hash must match the reference saved during verification. Keep the two logs for any failed row.

Later, submit **one** command below from the kit directory on your submission host. Add any required account or queue flags. The job uses two MPI ranks on one compute node.

**Slurm**

```bash
sbatch jobs/one.slurm
```

**PBS**

```bash
qsub jobs/one.pbs
```

After the job finishes, run `./check report`. Wait for `PASS test-1` before [requesting two nodes](README.md#compare-compute-nodes). A scheduler job ID means the job was submitted. Look for `PASS test-2` and two distinct hosts in the MPI output for the cross-node result.

For a site where only the login host has internet, see [staged builds and Python](SITE.md#stage-on-login-and-run-on-compute). On SUSE, start at [step 1](#1-download-the-kit-and-apptainer) in a fresh shell, checkout and `WORK`. Keep both EL9 proof options unset. Run the site checks there before drawing conclusions about portability.

## Recover an unexpected Apptainer version

`No file capabilities detected` is a successful check. Earlier builds inside the kit checkout could use the enclosing Git commit ID as Apptainer's version. Installation could finish and the version check would then fail. Changing nodes alone cannot correct the embedded version.

**1. Inspect the existing installation.** In the same checkout with the same `WORK`, copy this block. In a new shell, run `source ./site.local.sh` first. This check leaves the installation untouched and runs no image.

```bash
git pull --ff-only &&
export WORKDIR &&
./check version
```

- **`version_issue=kit-git` followed by `FAIL version`** confirms this specific mismatch. Continue below. The failure keeps the old build from passing validation.
- **`PASS version`** means the private version matches. Skip recovery. If the previous build never printed `PASS build`, inspect its log before using it.
- **Any other failure** means stop and keep the files. Share the line starting with `expected_version=` and the first error, omitting site paths.

**2. Choose a build host.** Use an interactive compute allocation for a long compile if your site prefers that. If compilation is allowed on the current host and you want to stay there, go straight to step 3.

To switch hosts, request an interactive compute node as usual. These examples assume default accounts and queues. Use only the block for your scheduler and skip it if already in an allocation.

**Slurm**

```bash
srun --nodes=1 --ntasks=1 --cpus-per-task=2 --time=00:45:00 --pty bash -l
```

**PBS Pro or OpenPBS**

```bash
qsub -I -l select=1:ncpus=2 -l walltime=00:45:00
```

In the allocation, return to the **same shared checkout at the same absolute path**. Load the same Go and Apptainer environment. Run this block and stop unless you see `PASS verify`.

```bash
source ./site.local.sh &&
./check verify
```

**3. Rebuild only the affected installation.** Run once on one host after confirming `version_issue=kit-git`. Keep the old source tree. Allow room for another build.

```bash
./check build --recover
```

Look for `configured_version=1.6.1` before compilation. The kit verifies the archive and reuses the private libseccomp files. After compiling the replacement, it saves the old installation and probe under `$WORK/previous.XXXXXXXX/`, prints `previous_install=` and installs at the original path. It refuses recovery for a recorded installation or an unrelated version.

Look for `expected_version=1.6.1 package_version=1.6.1 cli_version=1.6.1`, `APPTAINER_SUID_INSTALL=0` and **`PASS build`**. Continue at [step 5](#5-verify-and-build) with `./check image`. Run [the login check](#6-run-the-login-check) only where small container workloads are allowed. These steps launch no MPI workload.

## Build with WORKDIR

For a login host with `/tmp` mounted `noexec`, use the existing kit directory. In a **new** shell, first run `source ./site.local.sh`. Keep your current Go compiler and private libseccomp build.

**If verification or the Apptainer build stopped**, paste this block. It makes the site's existing `$WORKDIR` visible to the kit.

```bash
git pull --ff-only &&
export WORKDIR &&
./check verify
```

Look for `build_tmp=` under your work directory, `build_tmp_exec=ok` and `PASS verify`. If the path is missing or the check fails, stop. Check that `echo "$WORKDIR"` shows an existing, writable directory where programs can run.

**After `PASS verify`**, if you have not already seen `PASS build`, run this block.

```bash
./check build
```

**If you already saw `PASS build` and only the image step failed**, run `git pull --ff-only && export WORKDIR` and retry `./check image`. Keep any existing installation and evidence. The kit refuses to overwrite a previous installation or SIF.

The kit creates a private temporary directory under `$WORKDIR` for each build step. It leaves `WORK`, your site settings and the system mount options unchanged. Jobs use their normal scheduler scratch settings by default. See [temporary storage](SITE.md#temporary-storage) and [the noexec lab results](LAB.md#build-with-noexec-on-tmp).

## Fix a missing seccomp.h

The installed Apptainer can run without the C development headers needed for a new build. If the site provides `libseccomp-devel` or an equivalent module, load it and retry `./check verify`.

If those files are unavailable and your site permits user builds, run this from your existing `apptainer-rootless-check` directory on the build host. **If a previous fetch stopped at `mirrors.kernel.org`, use this same block.** It reuses the verified archives and needs only GitHub for missing downloads. No separate `gperf` download is needed.

```bash
git pull --ff-only &&
./check fetch --seccomp &&
./check seccomp &&
./check verify
```

Look for `PASS seccomp` and `PASS verify`. Resume [step 5](#5-verify-and-build) at `./check build`. No edits to `site.local.sh` are needed. The kit builds [private libseccomp](SITE.md#private-libseccomp) inside `WORK` and keeps seccomp support enabled.

## Check Go FIPS

If you have Red Hat Go 1.26.10 and the earlier check stopped at `go_fips_enabled=false module=v1.0.0`, **keep the site Go compiler and the existing libseccomp build**. In a new session, return to the same kit directory and run `source ./site.local.sh` first. In the same session, just copy this block.

```bash
git pull --ff-only &&
./check fips &&
./check verify
```

The first check compiles a small probe and prints the relevant Go build settings. It needs no new dependency downloads. The full verification runs only if that check passes.

- **Red Hat Go 1.26** can use OpenSSL. Look for `fips_backend=redhat-openssl openssl_fips_enabled=true` and `PASS fips`. In this case `go_native_fips_enabled=false` is expected. The module version alone says which Go code was built.
- **Red Hat Go 1.27** uses the native module with automatic host detection. Expect `checking_fips_backend=redhat-native-auto` and `go_fips_enabled=true module=v1.0.0` on the approved FIPS host. A false native result here requires investigation. Keep all test overrides out of the site environment.
- **Upstream Go** must still show `go_fips_enabled=true module=v1.0.0` and `PASS fips`.
- **After `PASS verify`**, resume [step 5](#5-verify-and-build) at `./check build`. The kit also checks the installed CLI and starter.
- **If either check fails**, stop. Keep host FIPS enabled and leave `GODEBUG` and `GOLANG_FIPS` alone. Share only the `checking_fips_backend=`, `fips_backend=`, `sha256_provider=` and first error lines that appear, with any site paths removed. See [what the checks measure](SITE.md#fips-evidence-and-the-go-toolchain).

## Other ways to get the kit

If Git is unavailable, [PASTE.md](PASTE.md) recreates the scripts in a new directory. After `PASS setup`, run `cd apptainer-rootless-check && ./check fetch` and continue at [step 2](#2-load-your-site-environment). If you already extracted the complete offline kit, enter its directory and run `./check fetch` to verify the source already in `dist/`.
