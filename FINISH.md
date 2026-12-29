# Finish a Slurm site trial

**Already saw `Login workload passed` from `./finish login`?** Keep the trial and [run the prebuilt RPM comparison](RPM-DISCOVERY.md#resume-after-a-passing-login) before scheduling jobs. Skip step 1.

Use this page **after a successful login test**. Start in the same shared `apptainer-rootless-check` directory on that system. Keep the installed binaries, `work` directory, images and `site.local.sh`. The commands below never rebuild Apptainer, replace the proof SIF or install a system package.

**Starting another system?** Use [SURVEY.md → Copy this block](SURVEY.md#copy-this-block) in its own terminal first. Then use a fresh checkout and private `WORK` on that system. Follow [START-HERE.md](START-HERE.md). Leave the EL9-only proof options unset on a new SUSE build. For PBS see [FLEET.md](FLEET.md#automated-compute-checks).

## 1 Resume on the login node

With no jobs using the checkout, paste this block into Bash. The first command updates the kit. Every `./finish` command loads `site.local.sh` when present. Use the same modules you used for the passing run.

```bash
git pull --ff-only &&
export WORKDIR &&
./finish login
```

Look for **Login workload passed**. This checks the selected SIF, host, version, non-setuid installation, greeting and original bind challenge. It records OS, kernel, loaded modules, storage, compiler inventory, package visibility and any installed RPM build metadata. Each host reports its own OS. The EL9 OpenSSL image also gets a library check.

- Without an explicit choice, the script can recover the OpenSSL image from a prior successful paired login with matching OS ID, OS version and saved image checksum. It verifies the actual file and runs the challenge again. It leaves your settings alone.
- `REVIEW` beside packages or installed metadata can reflect a module outside the RPM database, limited repository access or a different crypto profile. Keep the evidence. Those findings do not prevent the login workload.
- If the workload stops, skip to [step 4](#4-collect-the-evidence). Check the original `WORK` and [saved image settings](START-HERE.md#save-the-image-choice). Do not recreate the working SIF to fix a selection error.

### Two RPM reviews after a passing login

**Keep the current trial.** To evaluate the distribution RPM, follow [RPM-DISCOVERY.md → Resume after a passing login](RPM-DISCOVERY.md#resume-after-a-passing-login) now. The older console hint about `stage` and `submit` is for later workloads. Neither command tests a downloaded package.

| Message | What the kit checked | What remains open |
| --- | --- | --- |
| `No native apptainer candidate confirmed in visible metadata` | Looked for an available `apptainer` package for this CPU architecture in cached repository data. The installed RPM database is separate. | Which version the enabled repositories can currently supply. The query did not download an RPM. |
| `Review unrecognized cli compiler` in `rpm-fips-installed` | Read the Go build record in the installed Apptainer executable after matching its bytes against the local RPM database. | The kit recognizes specific Red Hat Go 1.26 and 1.27 profiles. A Red Hat Go 1.25 build stops this check before starter inspection. Its crypto configuration needs vendor or site evidence. |

<details>
<summary>Optional offline inspection of the two existing Go versions</summary>

The RPM comparison records these versions automatically. This separate read-only block uses the saved trial paths, checks the two executable hashes and reads their [embedded Go versions](https://go.dev/ref/mod#go-version-m). It starts no container and makes no repository request. Keep paths and package details private.

```bash
(
    set -eo pipefail
    if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
    w=$(cd "${WORK:-$PWD/work}" && pwd -P)
    trial=$(cat "$w/finish.current")
    export GOTOOLCHAIN=local GOWORK=off GOPROXY=off
    echo "Go on the host today"
    type -P go
    go version
    echo "Installed RPM selected at login"
    grep -E '^(package_cli=installed |installed_package=|ERROR )' "$trial/login/installed-metadata.log" || :
    for role in system private; do
        if [[ $role == system ]]; then
            cli=$(cut -d' ' -f3- "$w/system.sha256")
        else
            cli=$w/install/bin/apptainer
        fi
        row=$(sha256sum "$cli")
        if grep -Fxq -- "$row" "$trial/checksums.sha256"; then
            echo "Go used to build the $role Apptainer CLI"
            go version -m "$cli" | sed -n '1p'
        else
            echo "REVIEW  $role CLI differs from this trial"
        fi
    done
)
```

Look for `reference_pin=matched` to associate the inspected RPM with the system side of the login test. `separate-evaluation` identifies a different package. The standalone `go version` reports the current toolchain. The other two lines describe how each executable was built. An older compiler need not still be installed. No compiler version alone establishes FIPS compliance.

</details>

## 2 Stage the application inputs

On the connected host, if permitted, allow several GB for the distribution images. This gets the pinned Python wheels and stages Rocky Linux 9, AlmaLinux 9 and Ubuntu 24.04 from the [configured sources](FLEET.md#typical-images-and-python). The compute tests use local files. If a download fails, step 3 can still test MPI and the local image. Unavailable workload inputs are marked `UNSTAGED`.

```bash
./finish stage
```

## 3 Run the compute checks

The first command asks [Slurm to validate the requests](https://slurm.schedmd.com/sbatch.html) without submitting. The second submits **three jobs** if the preview succeeds. No account or partition is hardcoded. Slurm applies the site's defaults. Check the actual assignment in step 4.

```bash
./finish preview && ./finish submit
```

| Job | Resources requested | Checks |
| --- | --- | --- |
| `one` | One node, two ranks, 20 minutes | Compute assessment, existing or newly compiled MPI program, native timing, system and private runtimes, rank placement and communication |
| `two` | Two nodes, one rank each, 20 minutes | Same MPI program and SIF, two distinct hosts, native and container comparisons. Slurm runs it after `one` succeeds. |
| `extras` | One node, two CPUs, 45 minutes | Independent build assessment, Go FIPS probe, local feature and build comparison, tar data SIF, offline Python install and recipe, staged distribution matrix and installed RPM test where applicable |

Keep the checkout and inputs unchanged while jobs run. The separate `extras` job lets an unsupported feature or image failure leave the MPI dependency intact. A failed row remains visible even if later tests pass. The default paired mode compares system and private Apptainer. In standalone mode only the private runtime runs.

If the preview specifically requires the standard partition, use this **instead** of the previous block. Do not submit again if you already have job IDs.

```bash
./finish preview --partition=standard && ./finish submit --partition=standard
```

If the scheduler asks for an account, check the site association with the command below. Only use an authorized allocation. Add `--account=YOUR_ACCOUNT` to both preview and submit if necessary. Avoid guessing among multiple projects.

```bash
sacctmgr -nP show user "$USER" format=DefaultAccount
```

## 4 Collect the evidence

If you ran the prebuilt RPM comparison, `./try-rpm report` updates its private **site-record.md** with the trial receipts. The snapshots below cover the original trial. The separately extracted RPM runs only in discovery.

Run this whenever you want to check progress and **again after all jobs finish**. Each call creates another private snapshot. No new jobs are submitted.

```bash
./finish results
```

Read **Short results** at the bottom. In a pair, the first value is the system runtime and the second is the user build. `FAIL/PASS` can be an added capability. Review the failing log to establish why. `PASS/FAIL` is a gap in the candidate. `NO_RECEIPT`, `INCOMPLETE`, `UNSTAGED` and `UNCONFIGURED` are open items. Check queue and accounting records for a pending or cancelled dependency. If sharing results for troubleshooting, review the short lines first. Keep raw logs on site.

The **Private snapshot** path contains the following files.

| File | What to use it for |
| --- | --- |
| `trial/results.md` | Start here. Results from this trial and Slurm job IDs only. |
| `trial/jobs.tsv`, `trial/accounting.txt`, `trial/queue.txt` | Requested jobs and actual Slurm records where available |
| `trial/one/`, `trial/two/`, `trial/extras/` | Operating system, modules, job settings and individual check logs |
| `comparisons/` and `assessment.*/` | Side-by-side tables, helper and configuration differences, underlying probe logs, who can address each issue |
| `site-evidence.*/brief.md` and `summary.md` | Wider workspace history, including earlier build results. Cross-check against this trial before review. |
| `SHA256SUMS` and optional `missing.txt` | Integrity manifest and skipped evidence. Snapshots exclude SIFs, executables and the local settings file. |

**Check the proof.** Confirm matching image and installation digests, unchanged nonzero UID, different user and mount namespaces and the writable bind return. Confirm two ranks, `sum=3`, the expected host count and native and container timings. Inspect both sides of each builder and runtime combination. Check the host flag, Go provider records, installed RPM metadata and any in-image probe separately. Keep [security patch evidence](PATCHES.md) and site FIPS approval separate from workload results. MPI success alone cannot verify the high-speed data path.

## 5 Close the remaining checks

**Python over HTTPS.** After the compute Python fixture exists, run on a connected node where small containers and the configured HTTPS destination are permitted. The private runtime uses the system or approved `CA_BUNDLE` to retrieve the pinned wheel and check its digest. This only validates the chain presented for that connection. No certificate files are uploaded.

```bash
./finish https
./finish results
```

**RPM for administrators.** Where `assess-build` identifies suitable RPM tooling and registered dependencies, run this on the matching authorized build host. It builds a separate evaluation RPM, inspects metadata and performs a local transaction dry run. The ordinary private libseccomp installation does not satisfy RPM BuildRequires. [Signing, actual installation and post-install workload testing](ADMIN.md) remain separate.

```bash
./finish rpm
./finish results
```

**MPI and LAMMPS.** The MPI probe uses `MPICC` when configured, otherwise `cc` in a detected Cray environment or `mpicc` elsewhere. To prebuild on a permitted compatible host, use [the MPI preparation block](FLEET.md#automated-compute-checks) before submission. If the site requires custom launcher, process manager, fabric or library paths, use [SITE.md](SITE.md#mpi-options). The native comparison uses the same MPI executable. A verified existing MPI executable is reused. Recompile before submission if the source, wrapper or MPI module changed.

The [LAMMPS calculation](RESEARCH.md) runs on both placements only when `RESEARCH_SIF` and its trusted `RESEARCH_SHA256` are configured before step 1. Otherwise record it as untested and schedule [separate research jobs](RESEARCH.md#submit-the-calculation) once you have a compatible base. Use site-approved provider diagnostics or counters to verify actual fabric use.

**Repeating a trial.** Preserve step 4's snapshot before changing settings. After all jobs have ended, start again at step 1. Existing downloads are verified and reused. A submission attempt is recorded once per trial to prevent duplicate charges. After a partial submission inspect `jobs.tsv` and Slurm before starting another trial. Each trial has its own directory. Earlier receipts are retained.
