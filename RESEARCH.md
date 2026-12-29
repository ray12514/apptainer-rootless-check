# Research containers and two-rank LAMMPS

First run the [ordinary MPI tests](FLEET.md#automated-compute-checks). They establish whether the launcher can connect two processes inside containers. This separate test runs a small molecular dynamics calculation with the same approved application image under each runtime. It uses `RESEARCH_SIF` independently of the login image. Keep the original `PROOF_OPENSSL`, `PROOF_GCC` and `WORK` settings. Leave the primary `SIF` unset if using the EL9 proof.

## Pick the site profile

Start with a working native job and its existing modules or preloaded environment. An application manager with a [writable managed prefix](SITE.md#who-can-provide-a-missing-dependency) can install Python, LAMMPS, [Open MPI](https://docs.open-mpi.org/en/v5.0.x/installing-open-mpi/quickstart.html#building-from-source) and [libfabric with compatible userspace providers](https://github.com/ofiwg/libfabric/blob/main/README.md#configure-options) without host root. Use the MPI and transport combination supported for the target workload. A site using a vendor stack can keep it in place.

The platform team manages kernel drivers, device permissions, scheduler services and fabric access. For example, on Slingshot the [CXI provider](https://ofiwg.github.io/libfabric/main/man/fi_cxi.7.html#authorization-keys) uses resources that a privileged job launcher can assign to an ordinary job. Installing a library or binding it into a SIF cannot grant that access. Test on the right compute node class inside an allocation.

| Site | Image contents | Site settings |
| --- | --- | --- |
| Cray on SLES or EL | Approved Cray-compatible base with userspace and an MPI-enabled LAMMPS executable built for the site's supported MPI ABI, or a compatible base with the host executable bound below | Use `MPICC=cc` for the earlier MPI proof if that is the site wrapper. Identify the launcher and process manager. Include Cray MPICH, XPMEM, fabric libraries and provider plugins where the selected stack needs them. |
| Other HPC systems | Approved Rocky, AlmaLinux, Ubuntu or other base with the correct CPU architecture, loader and libraries | Use the matching site MPI implementation and launcher. Check the MPI family, ABI, PMI/PMIx version and fabric before replacing libraries. Preserve the site's supported UCX or OFI setup. |

The [Apptainer MPI guide](https://apptainer.org/docs/user/main/mpi.html) describes both hybrid and host-bind models. An Open MPI executable cannot generally switch to Cray MPICH by changing the search path. The [ARCHER2 example](https://docs.archer2.ac.uk/user-guide/containers/) illustrates why the paths and support libraries depend on the machine. A single Apptainer release can support multiple site profiles. Record each profile's exact versions with the test result.

## Choose an existing application SIF

Replace the example path and digest with those from the approved image record. Save these exports in the private `site.local.sh` so Slurm and PBS load the same profile. The compute nodes need access to the same paths. The image needs a POSIX shell, `id`, `cat`, a readable `/proc`, and support for file binds under `/proof`. The [optional derivative](#build-a-python-derivative-offline) reserves the file destinations.

```bash
export RESEARCH_SIF=/shared/approved/lammps.sif
export RESEARCH_SHA256=replace_with_trusted_lowercase_sha256
export LAMMPS_BIN=/usr/bin/lmp
```

**Optional host LAMMPS.** If the base omits LAMMPS, supply an approved native ELF executable and its digest in `site.local.sh`. These override `LAMMPS_BIN`. Only that file is bound at `/proof/lmp`. Include its shared libraries separately if needed. Avoid wrapper scripts that start their own MPI launcher.

```bash
export LAMMPS_HOST_BIN=/shared/apps/lammps/bin/lmp
export LAMMPS_HOST_SHA256=replace_with_trusted_lowercase_sha256
```

**Optional library and provider binds.** These are illustrative paths. Replace them with the administrator's approved subset and keep binds read-only. Include provider plugin and configuration directories as required. Avoid replacing the image's loader or C library. The settings below also affect the ordinary MPI proof.

```bash
export MPI_BINDS=/shared/mpi:/opt/mpi:ro,/shared/fabric:/opt/fabric:ro
export MPI_LIBDIRS=/opt/mpi/lib:/opt/fabric/lib64
```

If the site expects libfabric and supplies a matching `fi_info` tool, you can require a particular provider to be advertised inside each container. For example, only where the expected provider is `cxi`, add the following to `site.local.sh`.

```bash
export RESEARCH_FI_INFO=/opt/fabric/bin/fi_info
export RESEARCH_FI_PROVIDER=cxi
```

This optional query uses `fi_info -p` and leaves the site's transport selection unchanged. It does not force MPI to use a provider. Export required module and site variables to the ranks. The startup logs record `FI_PROVIDER` and, where available, the in-image `ldd` output for the trusted executable. Loaded plugins may be absent from that list.

## Optional native and container MPI timing

This check uses [the small MPI program](src/mpi.c) independently of LAMMPS. It is off by default. To enable it, first update the checkout and recompile the probe on a permitted build host with the compute nodes' MPI wrapper. Wait until existing jobs using that `WORK` have finished because this refreshes the shared executable and digest. In the kit root run the following.

```bash
git pull --ff-only &&
source ./site.local.sh &&
export WORKDIR &&
./check mpi-build
```

Save `export AP_MPI_TIMING=1` in `site.local.sh` so both schedulers export it to the ranks. This block appends that line only if it is absent. If other lines set this variable, keep a single active setting. To return to the default remove the export and run `unset AP_MPI_TIMING` in the current shell.

```bash
if [[ -f site.local.sh ]] && ! grep -Fxq 'export AP_MPI_TIMING=1' site.local.sh; then
    printf '\nexport AP_MPI_TIMING=1\n' >> site.local.sh
fi
```

Submit the standard [compute tests](FLEET.md#automated-compute-checks) with one of these commands. Each allocation runs the same two-rank binary natively first, then inside the selected primary SIF with each configured runtime. The native baseline still checks the UID, MPI exchange, rank count and distinct host count. The container runs additionally check each host's name inside the SIF.

Slurm

```bash
./submit slurm both
```

PBS Pro or OpenPBS

```bash
./submit pbs both
```

Compare results within the same job, placement and binding policy. The normal `MPI_RESULT` line still reports correctness. A requested timing run also needs one `MPI_TIMING=PASS` record per launch.

| Field | What it measures |
| --- | --- |
| `latency_us` | Mean half round-trip time for 1,000 eight-byte ping-pongs after 32 warm-ups. |
| `throughput_mib_s` | MiB per second over 32 one-MiB ping-pongs after four warm-ups. Counts useful bytes on both outward and return legs, with a single message in flight. |
| `MPI_LIBRARY` | First line of [MPI_Get_library_version](https://docs.open-mpi.org/en/main/man-openmpi/man3/MPI_Get_library_version.3.html) on each rank, truncated to 160 characters. |
| `MPI_MAPPED` | Selected MPI and transport library basenames from [Linux process mappings](https://man7.org/linux/man-pages/man5/proc_pid_maps.5.html) after the exchange, where available. Static linking or restricted procfs may leave no evidence here. |

Rank zero measures elapsed time using [MPI_Wtime](https://docs.open-mpi.org/en/main/man-openmpi/man3/MPI_Wtime.3.html) after a barrier. This excludes process launch and SIF startup. Repeat runs under comparable load, record the spread and compare one-node and two-node results separately. A mapping shows library presence. A single ping-pong sample establishes neither peak throughput nor use of a particular interconnect.

If the native baseline fails, check rank placement, the MPI wrapper and launcher, and the allocation's device access first. Paired mode still attempts both container runs. Wait for a successful native baseline before drawing performance conclusions. If native passes and only a container fails, compare its MPI identity, library paths, provider plugins and permitted binds with the working native job.

## Submit the calculation

Use **one** of these blocks in the shared kit root. Add required scheduler flags at the end. Preview with `./submit --dry-run slurm research-both` or `./submit --dry-run pbs research-both`.

Slurm

```bash
./submit slurm research-both
```

PBS Pro or OpenPBS

```bash
./submit pbs research-both
```

Use `research-one` or `research-two` to request only that allocation. The chained submission starts the two-node job only after successful completion of the one-node job. Inside matching interactive allocations, use `source ./site.local.sh && ./check research 1` or `source ./site.local.sh && ./check research 2`. The host launcher starts two processes. Do not wrap these commands in another launcher.

The [input](src/lj.in) requires a [2 × 1 × 1 MPI processor grid](https://docs.lammps.org/processors.html), 384 atoms and ten integration steps. The kit requires one calculation, two process completions, the expected distinct host count and a finite final energy. It checks the SIF, input and selected launch settings on both ranks. In paired mode both runs must succeed and the energy difference must be within `1e-8 × max(1, |system energy|)`. That tolerance is a reproducibility check for this small fixture. `COMPARE_SYSTEM=0` reports the reference as untested.

After completion run `./check status` and open the printed comparison summary. Compare the job IDs, hostnames, `RESEARCH_RESULT` lines and `energy_comparison`. Keep both runtime logs under `WORK/comparisons` private. A successful result shows functional execution. For actual interconnect evidence use approved [libfabric diagnostics](https://ofiwg.github.io/libfabric/main/man/fi_setup.7.html), vendor MPI transport logs or counters and a separate native versus container benchmark on the same allocation. A provider listing alone cannot distinguish a high-speed data path from fallback TCP.

## Build a Python derivative offline

[examples/research.def](examples/research.def) extends an approved, locally available base. Supply CPython 3.10+ with SSL in the base and either include a compatible MPI LAMMPS or configure the host bind. The example reserves `/proof/lj.in`, `/proof/lmp`, `/opt/site-ca.pem` and uses `/opt/site-wheels` and `/opt/site-python`. Start from a base where these are unused. It stages a small pure Python package and no MPI binaries, private keys or certificates.

**Connected login host.** In the shared kit root, stage the verified pip and idna wheels. See [system or DoD CA settings](SITE.md#system-or-dod-ca-certificates).

```bash
source ./site.local.sh && ./check fetch --python
```

**Approved build node.** Set these values to the trusted base path and release digest. Use absolute paths without whitespace.

```bash
export BASE_SIF=/shared/approved/python-mpi.sif
export BASE_SHA256=replace_with_trusted_lowercase_sha256
```

Run the following with the already verified private Apptainer. The build uses the site's permitted temporary storage and the [local definition](https://apptainer.org/docs/user/main/definition_files.html). The single-ID flags on 1.6.1 request a root-mapped user namespace without subordinate mappings or an external fakeroot command. No OS package installation or changing file owners is needed. Leave the published site profile untouched until the output passes review.

```bash
(
    set -eo pipefail
    source ./site.local.sh
    umask 077
    export WORKDIR
    ./check version
    source ./scripts/release.sh
    source ./scripts/build.sh
    die() { echo "$*" >&2; exit 1; }
    prepare_build_tmp
    verify "$BASE_SIF" "$BASE_SHA256"
    prefix=${WORK:-$PWD/work}
    dest=$(mktemp -d "$prefix/research-base.XXXXXXXX")
    "$prefix/install/bin/apptainer" build --disable-cache \
        --ignore-subuid --ignore-fakeroot-command \
        --mksquashfs-args='-processors 1 -comp gzip' \
        --build-arg "base=$BASE_SIF" --build-arg "wheels=$PWD/dist" \
        "$dest/research.sif" examples/research.def
    sha256sum "$dest/research.sif" | tee "$dest/research.sha256"
)
```

**After approval**, set `built` below to the absolute output path printed by the successful build. The block checks the saved digest and appends the path and hash as Bash exports in the local site file. It preserves the original login SIF. A locally generated digest identifies the bytes you tested. Its presence does not confer publisher trust.

```bash
(
    set -eo pipefail
    built=/absolute/output/directory/research.sif
    test -f site.local.sh
    test -f "$built"
    actual=$(sha256sum "$built")
    test "$actual" = "$(cat "${built%.sif}.sha256")"
    printf '\nexport RESEARCH_SIF=%q\nexport RESEARCH_SHA256=%q\n' \
        "$built" "${actual%% *}" >> site.local.sh
)
```

**Runtime trust check.** On a permitted node the recipe uses a read-only host bundle when supplied. The command below checks the selected digest, only accepts a public PEM bundle, imports idna and loads the selected trust anchors with certificate validation enabled. It does not contact an external server. If the approved base already carries the required CA store, use its normal trust settings instead. Test a real approved HTTPS endpoint separately where permitted.

```bash
(
    set -eo pipefail
    source ./site.local.sh
    source ./scripts/release.sh
    source ./scripts/python.sh
    die() { echo "$*" >&2; exit 1; }
    verify "$RESEARCH_SIF" "$RESEARCH_SHA256"
    select_ca
    "${WORK:-$PWD/work}/install/bin/apptainer" exec --userns --cleanenv \
        --no-home --no-mount cwd --pwd / --bind "$CA_BUNDLE:/opt/site-ca.pem:ro" \
        "$RESEARCH_SIF" python3 -I -S -c '
import os, ssl, sys
sys.path.insert(0, "/opt/site-python")
import idna
ctx = ssl.create_default_context(cafile=os.environ["SSL_CERT_FILE"])
assert ctx.cert_store_stats()["x509_ca"] and ctx.check_hostname and ctx.verify_mode == ssl.CERT_REQUIRED
print(idna.__file__, ssl.OPENSSL_VERSION, ctx.cert_store_stats())
'
)
```

For additional packages, use an approved wheelhouse and hash-locked requirements for the image's architecture, CPython and C library. A successful pure Python install cannot establish compatibility for native extensions, GPU libraries or MPI-enabled Python. Keep a record of each base digest, recipe, wheel hashes, module versions, library bindings and the tests actually performed.
