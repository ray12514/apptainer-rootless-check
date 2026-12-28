# Copy from GitHub to a remote terminal

**Goal for today** — verify the host, build Apptainer and a small SIF as your own account, then optionally try that SIF once with each installation on the login node. No job submissions, MPI, Python packages or registry pulls are part of this walkthrough.

Use Bash as a regular Linux user. Start in a writable, executable project directory with a few GB free and a path without spaces. Use shared storage if you plan to test compute nodes later. Run each block separately. **Stop on an error.** Keep the browser open to this page.

## 1 Put the kit on the host

Choose **one** method.

- **Copy and paste only** — open [PASTE.md](PASTE.md) in another browser tab. Use the copy button on its single code block, paste it into Bash, and press Enter. Wait for `PASS setup`. This method needs no Git, SSH key, token or network access to create the scripts. The Apptainer source archive is a separate input in step 4.
- **Git available and GitHub reachable** — paste the short command below. No GitHub sign-in is required.

```bash
GIT_TERMINAL_PROMPT=0 git clone --depth 1 https://github.com/ray12514/apptainer-rootless-check.git
```

- **Offline kit already transferred** — extract `apptainer-rootless-check-linux-amd64.tar.gz` on shared storage and proceed to step 2. Use the approved site transfer route. The generic GitHub source ZIP contains only the project files.

All three methods expect a new directory named `apptainer-rootless-check`. For an existing installation, resume in that directory. The paste block refuses to overwrite it.

## 2 Enter the kit

```bash
cd apptainer-rootless-check &&
pwd -P &&
./check help
```

Save the printed absolute path for your next session. Load your usual site modules for Apptainer, a C compiler, Go, SquashFS and SquashFUSE. [SITE.md](SITE.md#platform-requirements) lists the required headers and libraries. Put any site-specific module loads and settings into the private file `site.local.sh` if you need them again.

```bash
if [[ ! -e site.local.sh ]]; then cp site.example.sh site.local.sh; fi
source ./site.local.sh
command -v apptainer
```

If no site installation is available, the [standalone instructions](#without-a-system-installation) below cover that case.

## 3 Check the host

```bash
./check host
```

Look for `PASS host`. This checks the host FIPS setting, actual namespace creation, FUSE access and mount helpers. It does no compilation. If a helper is missing, see [Private SquashFUSE helper](SITE.md#private-squashfuse-helper). Keep the default host FIPS check enabled on site. See [FIPS evidence](SITE.md#fips-evidence-and-the-go-toolchain) for a failed or missing flag.

**Use a host where compilation is permitted for steps 4 and 5.** If you change hosts, use the same kit path, reload the modules, source `./site.local.sh` and repeat the host check. If the site only permits builds on a compute node, pause here until you have an allocation.

## 4 Stage the source

Choose one Go toolchain allowed by the site. Both options verify existing archives in `dist/` and download only missing files over HTTPS. A preloaded kit can run entirely offline.

**Site Go 1.26.10 or newer**

```bash
go version && ./check fetch
```

**Staged Go 1.26.12 for Linux x86_64** if the site permits this toolchain

```bash
./check fetch --go && export USE_STAGED_GO=1
```

If using the staged compiler again, put `export USE_STAGED_GO=1` in `site.local.sh`. For a site-approved CA bundle see [SITE.md](SITE.md#system-or-dod-ca-certificates).

### If the terminal cannot download

Use the browser on your connected machine to download [the Apptainer 1.6.1 source release](https://github.com/apptainer/apptainer/releases/download/v1.6.1/apptainer-1.6.1.tar.gz) and, only if you selected staged Go, [Go 1.26.12 for Linux x86_64](https://dl.google.com/go/go1.26.12.linux-amd64.tar.gz). The Apptainer release includes vendored dependencies. Keep the original filenames.

On the cluster run `mkdir -p dist` from the kit directory. Use the approved transfer process to put the archives there, then repeat your chosen fetch block. It will verify the [pinned hashes](scripts/release.sh) locally. With neither network access nor a way to stage the source, you can still complete the host check.

## 5 Verify and build

```bash
./check verify
```

Wait for `PASS verify`. This checks the system binary, source, compiler, headers, Go FIPS probe and runtime prerequisites. Then build Apptainer in your own directory.

```bash
./check build
```

Look for `APPTAINER_SUID_INSTALL=0` and `PASS build`. Leave `SIF` unset for this walkthrough. Create the tiny test container from local programs.

```bash
./check image
```

**You can stop at `PASS image`.** The defaults are `work/install/bin/apptainer` and `work/proof.sif`. A custom `WORK` changes both paths. Keep this build directory and its images private. Reuse a completed build in step 6. To start another build, choose a new `WORK`.

## 6 Run the login check

Use the login host only where local container execution is allowed. In a new session, return to the saved kit path, load the same modules and source `./site.local.sh`. The system executable path and digest must match step 5.

```bash
./check login
```

Look for `MATCH` and `PASS login`. This command runs the same SIF with each installation, once per runtime. It checks that your UID stays unchanged, that both namespace IDs change and that a file written inside the container reaches the host. It does no compilation or image creation. It never requests compute nodes.

## 7 Read the results

```bash
./check report
```

The report lists every attempt. Open the `summary.md` path printed beside the login check for the two results and namespace evidence. Review hostnames, job IDs and paths before sharing. A login pass covers one workload on one host. Other features and formal FIPS approval remain open.

**Later** — use [README.md → Use the containers you actually run](README.md#use-the-containers-you-actually-run) for site workloads and [README.md → Compare compute nodes](README.md#compare-compute-nodes) for Slurm and PBS. The commands `./check test 1` and `./check test 2` are MPI tests for allocations. Save them for that stage.

## Without a system installation

Complete the host check and staging in steps 3 and 4. Use `./check preflight` in place of `./check verify` and continue with `./check build` and `./check image`. Run `./check smoke` in place of `./check login`. This proves the user build runs by itself. A side-by-side comparison needs a reference installation.
