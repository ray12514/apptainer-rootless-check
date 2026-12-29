#!/usr/bin/env bash
# Offline rehearsal only. This calls the payload and smoke functions directly
# in a disposable EL9 test environment. It cannot produce a site qualification.
set -euo pipefail
umask 077
[[ $UID != 0 && $UID == "$EUID" && $# == 1 && $1 == /* ]] || exit 2
cd "$(dirname "$0")/.."
die() { printf 'ERROR %s\n' "$*" >&2; exit 1; }
source scripts/release.sh
source scripts/build.sh
source scripts/runtime.sh
source discovery/rpm.sh
export LC_ALL=C
echo "Offline rehearsal only. No FIPS claim."
id
grep -E '^(CapEff|NoNewPrivs)' /proc/self/status
grep -E '^(ID|VERSION_ID)=' /etc/os-release
# shellcheck source=/dev/null
source /etc/os-release
os_id=$ID
os_major=${VERSION_ID%%.*}
arch=$(uname -m)
WORK=$(mktemp -d "$HOME/lab.XXXXXXXX")
chmod 2700 "$WORK"
attempt=$(mktemp -d "$WORK/rpm-discovery.XXXXXXXX")
prefix=$attempt/prefix
pkg=$attempt/input.rpm
mode=epel9
input_dir=$1
db=(--dbpath "$attempt/keydb")
expected_pkg=$epel_sha
standalone=1
acquire
check_signature
inspect_payload
extract_payload
candidate=$prefix/bin/apptainer
candidate_starter=$prefix/libexec/apptainer/bin/starter
export APPTAINER_CONFIG_FILE=$attempt/unused.conf
(check_placement)
echo "Verified private RPM layout."
APP=$candidate
IMAGE=$attempt/proof.sif
IMAGE_MANIFEST=$attempt/proof.sha256
PROOF_OPENSSL=0
SIF=''
plain=''
mkdir "$attempt/tmp"
export TMPDIR=$attempt/tmp
export WORKDIR=$WORK
(standalone_image)
primary=$(image_checksum)
comparison=PASS
compare_image launch "$primary"
verify_after
cat "$attempt/candidate_launch.log"
if [[ -f $attempt/candidate_launch_driver.log ]]; then cat "$attempt/candidate_launch_driver.log"; fi
echo "Default comparison $comparison"
grep -Eq '^candidate_launch(_driver)?[[:space:]]PASS$' "$attempt/findings.tsv"
