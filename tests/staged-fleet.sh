#!/usr/bin/env bash
# Test the command dispatcher with no host probes, downloads, SSH or schedulers.
set -euo pipefail
if [[ $UID == 0 || $(uname -s) != Linux ]]; then echo 'SKIP use unprivileged Linux'; exit; fi
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp fleet "$tmp/"
cd "$tmp"
unset WORK FLEET_RPM_PATH FLEET_RPM_SHA256 FLEET_RPM_DIR SLURM_JOB_ID PBS_JOBID SIF SIF_SHA256
export FLEET_OFFLINE=1 FLEET_RPM=epel9
mkdir scripts discovery dist
printf 'export OVERLAY_MODE=auto\n' > site.local.sh
printf 'export RESEARCH_SIF=/example.sif\n' > portable.local.sh
cat > check <<'SH'
#!/usr/bin/env bash
echo "$*" >> calls
case "$1" in
    assess|packages) exit ;;
    *) exit 2 ;;
esac
SH
chmod +x check
echo 'host_policy() { :; }' > scripts/build.sh
echo 'VERSION=example ARCHIVE=missing SOURCE_SHA=unknown; verify() { return 1; }' > scripts/release.sh
touch discovery/native.sh
cat > discovery/lane.sh <<'SH'
echo "$1 ${FLEET_RPM_DIR:-missing}" >> roles
SH
cat > discovery/fleet.py <<'PY'
import sys
assert sys.argv[1:3] == ["save", "sample"]
PY
cat > discovery/application.py <<'PY'
import os, sys
assert sys.argv[1:] == ["sample", "build", "python"]
assert os.environ["RESEARCH_SIF"] == "/example.sif"
PY
./fleet run sample > /dev/null
[[ $(cat calls) == $'assess login\npackages' ]]
[[ $(cat roles) == "system $PWD/dist"$'\n'"rpm $PWD/dist" ]]
./fleet app sample build python
if ./fleet app sample rpm https > output 2>&1; then exit 1; fi
grep -q 'disabled by FLEET_OFFLINE=1' output
echo 'PASS staged fleet inputs, local application profile and offline gates'
