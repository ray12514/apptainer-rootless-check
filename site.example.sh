# shellcheck shell=bash
# Copy to site.local.sh. Use this same configuration on the login node and in jobs.
# Put the kit and WORK on shared, executable storage. Pick a new WORK per build.
# export WORK=/shared/scratch/$USER/apptainer-validation-01
# Login builds automatically use the site's exported WORKDIR for scratch.
# Optional override for all builds, including Slurm and PBS jobs.
# export BUILD_TMPDIR=/path/to/existing/executable/scratch
export REQUIRE_HOST_FIPS=1
export JOBS=2

# Load site modules, or enable the optional staged Linux amd64 Go toolchain.
# module load go/1.26.12 squashfs-tools squashfuse
# export USE_STAGED_GO=1

# EL9 only, for the separate proof-openssl.sif. See START-HERE.md.
# export PROOF_OPENSSL=1
# Only for a separate EL9 proof without the Cray XPMEM dependency.
# Requires PROOF_OPENSSL=1. See START-HERE.md under Cray XPMEM.
# export PROOF_GCC=1

# Optional user-space overlay driver when the kernel overlay path fails.
# export OVERLAY_MODE=driver
# To include offline Python in the comparisons, stage wheels first.
# export RUN_PYTHON=1
# Optional single-UID retry only for ./check python-build. See FLEET.md.
# export PYTHON_SINGLE_UID=1
# Use your approved combined public CA bundle or leave unset for host detection.
# export CA_BUNDLE=/shared/site/ca-bundle.pem

# Match the site MPI compiler, runtime libraries, process manager and launcher.
# module load <site-mpi>
# export MPICC=cc
# export MPI_BINDS=/opt/mpi:/opt/mpi:ro,/opt/fabric:/opt/fabric:ro
# export MPI_LIBDIRS=/opt/mpi/lib:/opt/fabric/lib
# export SRUN_MPI=pmix
# export MPI_LAUNCHER="mpiexec -n 2"
# Optional native and container timings after rebuilding the MPI probe.
# export AP_MPI_TIMING=1

# Separate approved application image. See RESEARCH.md for this site's MPI ABI.
# export RESEARCH_SIF=/shared/images/lammps.sif
# export RESEARCH_SHA256=replace_with_trusted_lowercase_sha256
# export LAMMPS_BIN=/usr/bin/lmp
# Optional host executable instead of the in-image LAMMPS.
# export LAMMPS_HOST_BIN=/shared/apps/lammps/bin/lmp
# export LAMMPS_HOST_SHA256=replace_with_trusted_lowercase_sha256
# Optional check only on sites expecting this provider.
# export RESEARCH_FI_INFO=/opt/fabric/bin/fi_info
# export RESEARCH_FI_PROVIDER=cxi

# To use your site's approved SIF instead of creating the minimal test image:
# export SIF=/shared/images/site.sif
# export SIF_SHA256=<trusted-lowercase-sha256>

# Comparison mode. Use the same module on login, build and compute nodes.
# export SYSTEM_APPTAINER=/usr/bin/apptainer
# export SITE_CASES=/absolute/path/to/site-cases.local
# Set to 0 for the original standalone scheduler jobs without a reference.
export COMPARE_SYSTEM=1
