# One survey for each HPC system

**Copy the entire block below using its copy button.** Paste into Bash as your regular user in the directory where you would build. Press Enter if needed. Start with the normal login environment. Repeat unchanged inside an allocated compute node later. Keep the two reports separate.

No checkout, network download, existing Apptainer, compiler or sudo is required. The script reads local metadata, calls the selected CLI's version, build configuration and help commands, tests temporary file execution, briefly creates namespaces and tries opening `/dev/fuse`. It leaves a private report under `$WORKDIR`, then tries `$HOME` or the current directory. The last line gives the path. Keep hostnames, paths and package details on site. It installs nothing, launches no containers and submits no jobs.

Read the three groups near the end.

| Group | Decision |
| --- | --- |
| **USER OR APPLICATION TEAM** | Load a module, build in a private or shared prefix, or choose permitted storage. Older Go affects compiling the new release. |
| **HOST ADMIN** | Ask for a change only if a permitted node cannot already provide the protected capability you need. A restricted login host may still be suitable for staging inputs. |
| **REVIEW** | Resolve uncertain results with the site. The FIPS flag, CLI options and package version each provide limited evidence. |

A **candidate** is ready for deeper checks. **Review** means this account has a gap or unknown on that path. Assess source compilation, image tools and direct SIF mounts independently. Reference-only helpers may be absent from your own PATH. `unlisted` means the command's help omits a flag. Hidden and backported options exist.

Next use [START-HERE.md](START-HERE.md) or [ASSESS.md](ASSESS.md) for an existing checkout. See [UPGRADE.md](UPGRADE.md) for the tested differences and [PATCHES.md](PATCHES.md) for backports. The same script is [survey.sh](survey.sh) if you already have the kit.

## Copy this block

```bash
WORKDIR="${WORKDIR:-}" bash <<'END_APPTAINER_SURVEY'
#!/usr/bin/env bash
# Standalone inventory. No site files sourced or Go toolchain downloads.
set -o pipefail
umask 077
export LC_ALL=C GOTOOLCHAIN=local GOPROXY=off GOWORK=off
target=1.6.1
minimum=1.26.10
[[ $(uname -s) == Linux ]] || { echo "Run on the target Linux node."; exit 2; }
(( EUID != 0 && UID != 0 )) || { echo "Use an ordinary account for this survey."; exit 2; }

has() { type -P "$1" >/dev/null; }
value() { if [[ -r $1 ]]; then cat "$1"; else echo unknown; fi; }
paths() {
    local t
    for t in "$@"; do
        printf '  %-17s %s\n' "$t" "$(type -P "$t" || echo 'absent from PATH')"
    done
}
user_steps=()
host_steps=()
reviews=()
user() { user_steps+=("$*"); }
admin() { host_steps+=("$*"); }
review() { reviews+=("$*"); }
section() {
    printf '\n%s\n' "$1"
    shift
    if (( $# )); then printf '  - %s\n' "$@"; else echo "  No specific gap identified."; fi
}

# Match an option in help, not an example or a longer flag.
options() {
    local cmd=$1 page flag state
    shift
    page=$("$app" help "$cmd" 2>/dev/null) || page=
    for flag in "$@"; do
        if [[ -z $page ]]; then state=unknown
        elif grep -Eq "^[[:space:]]+(-., +)?--$flag([[:space:]=]|\[|$)" <<<"$page"; then state=listed
        else state=unlisted; fi
        printf '  %-26s %s\n' "$cmd --$flag" "$state"
    done
}

reference() {
    local app real info version meta lib flag starter helper
    app=${SYSTEM_APPTAINER:-$(type -P apptainer)}
    if [[ -z $app ]]; then
        echo "Apptainer absent from PATH."
        user "Use COMPARE_SYSTEM=0 for a first installation. No reference is needed to compile."
        return
    fi
    if [[ ! -f $app || ! -x $app ]]; then
        review "Selected Apptainer is not executable. Verify the module or SYSTEM_APPTAINER."
        return
    fi
    real=$(readlink -f "$app") || real=$app
    if version=$("$app" version 2>&1); then
        version=${version##*$'\n'}
    else
        if [[ $version =~ error\ while\ loading\ shared\ libraries:\ ([[:alnum:]_.+-]+): ]]; then
            user "CLI loader needs ${BASH_REMATCH[1]}. Check matching runtime libraries in a module or approved private prefix."
        elif [[ $version == *FIPS* || $version == *OpenSSL* ]]; then
            review "CLI startup reported FIPS or OpenSSL trouble. Check provider and package records before proceeding."
        else
            review "CLI version check failed. Inspect its startup diagnostics."
        fi
        version=unavailable
    fi
    echo "Apptainer $version   $real"
    if info=$(rpm -qf --qf '%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}  vendor=%{VENDOR}  source=%{SOURCERPM}\n' "$real" 2>/dev/null); then
        echo "Owning RPM  $info"
    else echo "Owning RPM unknown or unmanaged."; fi
    if has sha256sum; then printf 'CLI SHA256  %s\n' "$(sha256sum "$real" | cut -d' ' -f1)"; fi
    meta=$(go version -m "$real" 2>/dev/null) || meta=
    if [[ -n $meta ]]; then
        printf 'Compiler recorded in CLI  %s\n' "$(head -1 <<<"$meta" | cut -f2-)"
        grep -Eo 'GOFIPS140=[^[:space:]]+|fips140=[^,[:space:]]+' <<<"$meta" | sort -u
    else echo "Compiler recorded in CLI  unknown"; fi
    flag=$("$app" buildcfg APPTAINER_SUID_INSTALL 2>/dev/null) || flag=unknown
    echo "APPTAINER_SUID_INSTALL=$flag"
    lib=$("$app" buildcfg LIBEXECDIR 2>/dev/null) || lib=
    if [[ $lib == /* ]]; then
        starter=$lib/apptainer/bin/starter-suid
        if [[ -e $starter ]]; then
            echo "Privileged starter path present  $starter"
            review "Check the separate starter's mode, ownership, configuration and patch coverage."
        fi
        for helper in squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs; do
            if [[ -x $lib/apptainer/bin/$helper ]]; then echo "  Reference helper  $helper"; fi
        done
    fi
    echo "Advertised options only. A listed --data does not establish tar support."
    options build mksquashfs-args data overlay
    options exec userns no-env device basepath
    review "Match this exact package to supplier advisories or site patches. See PATCHES.md."
}

toolchain() {
    local version cmd missing='' inc pc
    echo "Source tools for Apptainer $target"
    paths go gcc make pkg-config
    for cmd in gcc make pkg-config tar gzip sha256sum awk sed grep; do
        has "$cmd" || missing+=" $cmd"
    done
    if [[ -n $missing ]]; then build=review; user "Load or supply build tools$missing."; fi
    version=$(go version 2>/dev/null) || version=unavailable
    echo "Current Go  $version   Required >= $minimum"
    if [[ ${USE_STAGED_GO:-0} == 1 ]]; then
        build=review
        review "Staged Go requested. Verify that compiler with ./check assess build. PATH Go may differ."
    elif [[ $version =~ ^go\ version\ go([0-9]+)\.([0-9]+)(\.([0-9]+))?($|[-+\ ]) ]] &&
       (( BASH_REMATCH[1] > 1 || (BASH_REMATCH[1] == 1 && (BASH_REMATCH[2] > 26 ||
          (BASH_REMATCH[2] == 26 && ${BASH_REMATCH[4]:-0} >= 10))) )); then
        echo "Go version meets the source minimum."
    else
        build=review
        user "Choose an approved Go >= $minimum via module or private prefix. Existing binaries have their own compiler history."
    fi
    pc=$(pkg-config --modversion libseccomp 2>/dev/null) || pc=unknown
    inc=$(pkg-config --variable=includedir libseccomp 2>/dev/null) || inc=
    echo "libseccomp (pkg-config)  $pc"
    if [[ -e $kit_work/libseccomp ]]; then
        build=review
        review "Private libseccomp directory already present. Use ./check assess build to verify its hashes and linkage."
    elif pkg-config --atleast-version=2.3.1 libseccomp 2>/dev/null && [[ -n $inc && -r $inc/seccomp.h ]]; then
        echo "Readable header  $inc/seccomp.h"
    else
        build=review
        user "Supply libseccomp >= 2.3.1 with headers and .pc via module or ./check fetch --seccomp and ./check seccomp."
    fi
    for cmd in libseccomp/lib/pkgconfig/libseccomp.pc toolchain/bin/go squashfuse/bin/squashfuse_ll install/bin/apptainer; do
        if [[ -f $kit_work/$cmd ]]; then echo "  Kit file present, unverified  $cmd"; fi
    done
}

# Test execution in a fresh private directory. Never change a mount.
storage() {
    local label=$1 base=$2 dir flags result=unavailable
    flags=$(findmnt -n -o FSTYPE,VFS-OPTIONS -T "$base" 2>/dev/null) || flags=unknown
    if [[ ,${flags##* }, == *,noexec,* ]]; then result=noexec
    elif [[ -d $base && -w $base && -x $base ]] && dir=$(mktemp -d -- "$base/.ap-test.XXXXXXXX" 2>/dev/null); then
        if cp -- "$(type -P true)" "$dir/true" 2>/dev/null && "$dir/true" 2>/dev/null; then result=ok
        else result=failed; fi
        rm -f -- "$dir/true" && rmdir -- "$dir"
    fi
    printf '  %-14s %-12s %s  %s\n' "$label" "$result" "$base" "$flags"
    if [[ $result != ok && $label != /tmp ]]; then
        user "Choose allowed writable, executable storage for $label. Check WORK, WORKDIR or BUILD_TMPDIR."
        case $label in
            project|scratch) build=review; assembly=review ;;
            compiler) build=review ;;
            image) assembly=review ;;
        esac
    fi
}

runtime() {
    local n m u
    n=$(value /proc/sys/user/max_user_namespaces)
    m=$(value /proc/sys/user/max_mnt_namespaces)
    u=$(value /proc/sys/kernel/unprivileged_userns_clone)
    echo "Limits  user=$n mount=$m unprivileged_userns_clone=$u"
    if has unshare && unshare -Ur -m true 2>/dev/null; then echo "User + mount namespace creation succeeded."
    else
        direct=review
        if ! has unshare; then user "Load util-linux unshare and repeat. Namespace creation is untested."; fi
        if [[ $n == 0 || $m == 0 || $u == 0 ]]; then
            admin "A namespace control is zero. Use a permitted node or request a host policy change for rootless execution."
        elif has unshare; then
            review "Namespace trial failed. Check allocation, policy, tool options and quotas before requesting changes."
        fi
    fi
    if [[ ! -c /dev/fuse ]]; then
        direct=review
        admin "No /dev/fuse device visible. Use a permitted node or request device exposure for direct SIF mounts."
    elif (exec 3<>/dev/fuse) 2>/dev/null; then echo "Opened /dev/fuse."
    else
        direct=review
        review "Cannot open /dev/fuse. Check allocation, device access and groups."
    fi
    paths squashfuse_ll squashfuse fuse-overlayfs mksquashfs unsquashfs
    if [[ -f $kit_work/squashfuse.sha256 ]]; then
        direct=review
        review "Private SquashFUSE manifest present. Run ./check host to verify the helper and host."
    elif ! has squashfuse_ll && ! has squashfuse; then
        direct=review
        user "Supply SquashFUSE for private direct mounts via module or ./check fetch --squashfuse and ./check squashfuse."
    fi
    if ! has mksquashfs; then assembly=review; user "Supply squashfs-tools for ./check image."; fi
    if ! has unsquashfs; then user "Supply unsquashfs to extract the tar-data test result."; fi
    if ! grep -qw overlay /proc/filesystems && ! has fuse-overlayfs; then
        user "For overlays, check the kernel driver or provide fuse-overlayfs."
    fi
}

extras() {
    local name file ca t
    paths newuidmap newgidmap fakeroot rpmbuild rpm rpm2cpio cpio python3 openssl \
          mpicc cc mpiexec srun sbatch qsub fi_info lmp
    name=$(id -un 2>/dev/null) || name=
    for file in /etc/subuid /etc/subgid; do
        if awk -F: -v u="$name" -v n="$UID" '(($1==u && u!="") || $1==n) && $2~/^[0-9]+$/ && $3~/^[0-9]+$/ && $3>=65536 {ok=1} END {exit !ok}' "$file" 2>/dev/null; then
            echo "  Local range of at least 65536 visible in $file"
        else echo "  No confirmed 65536-ID range in $file. Central mappings possible."; fi
    done
    for t in rpmbuild rpm rpm2cpio cpio; do
        if ! has "$t"; then user "For RPM evaluation select a prepared build environment. A private source build can proceed separately."; break; fi
    done
    ca=${CA_BUNDLE:-}
    if [[ -z $ca ]]; then
        for file in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/ca-bundle.pem /var/lib/ca-certificates/ca-bundle.pem /etc/ssl/certs/ca-certificates.crt; do
            if [[ -s $file ]]; then ca=$file; break; fi
        done
    fi
    if [[ -f $ca && -r $ca ]] && grep -q '^-----BEGIN CERTIFICATE-----' "$ca" && ! grep -q 'PRIVATE KEY' "$ca"; then
        echo "  Public CA bundle candidate  $ca  (DoD chain and HTTPS untested)"
    else user "Select an approved public PEM CA_BUNDLE for Python HTTPS."; fi
    echo "  Multi-owner recipes may require site-delegated IDs and authorized mapping helpers."
    echo "  MPI, launchers, Python, fabric libraries and applications can use site modules or managed prefixes."
}

main() {
    local build=candidate assembly=candidate direct=candidate scratch project mode role kit_work=${WORK:-$PWD/work}
    role="unallocated or unknown"
    if [[ -n ${SLURM_JOB_ID:-} ]]; then role="Slurm allocation"
    elif [[ -n ${PBS_JOBID:-} ]]; then role="PBS allocation"; fi
    echo "Target Apptainer $target   $(date -u +%FT%TZ)   $(uname -nrm)   $role"
    grep '^PRETTY_NAME=' /etc/os-release 2>/dev/null
    mode=$(value /proc/sys/crypto/fips_enabled)
    echo "Kernel FIPS flag  $mode"
    case $mode in
        1) echo "Host flag observed. Compiler, provider, starter and image still need verification." ;;
        0) admin "Host FIPS flag is off. Use an approved host or request authorized provisioning for FIPS qualification." ;;
        *) review "Host FIPS flag unknown. Ask security to verify policy before qualification." ;;
    esac
    if [[ ,${GODEBUG:-}, == *,fips140=* || -n ${GOLANG_NATIVE_HOSTFIPS_OVERRIDE+x}${OPENSSL_FORCE_FIPS_MODE+x}${GOLANG_FIPS+x} ]]; then
        review "FIPS override present. Repeat in the unmodified site environment."
        mode=override
    fi
    reference
    echo
    toolchain
    echo
    echo "Storage trials  (nodev alone permits normal executable files)"
    project=$kit_work
    [[ ! -d $project && -d ${project%/*} ]] && project=${project%/*}
    scratch=${BUILD_TMPDIR:-}
    if [[ -z $scratch && -z ${SLURM_JOB_ID:-}${PBS_JOBID:-} ]]; then scratch=${WORKDIR:-}; fi
    storage project "$project"
    storage scratch "${scratch:-${TMPDIR:-/tmp}}"
    storage compiler "${scratch:-${GOTMPDIR:-${TMPDIR:-/tmp}}}"
    storage image "${scratch:-${APPTAINER_TMPDIR:-${TMPDIR:-/tmp}}}"
    storage /tmp /tmp
    echo
    runtime
    echo
    echo "Optional workflows"
    extras
    section "USER OR APPLICATION TEAM  |  No host privilege needed" "${user_steps[@]}"
    section "HOST ADMIN  |  Only if this node must provide the missing capability" "${host_steps[@]}"
    echo "  System RPM installation, protected mount changes and driver or scheduler policy need site authority."
    section "REVIEW  |  Evidence still needed" "${reviews[@]}"
    echo
    echo "Technical inventory   source=$build   proof-image tools=$assembly   direct SIF=$direct"
    if [[ $mode != 1 ]]; then echo "FIPS qualification on hold. The kit requires an unmodified host flag of 1."; fi
    echo "Candidates still need preflight and real workloads. This survey confers no security approval."
    echo "Next in the kit   ./check assess build   (where compilation is allowed)"
    echo "Upgrade and patch evidence   UPGRADE.md and PATCHES.md"
}

report=
for base in "${WORKDIR:-}" "${HOME:-}" "$PWD"; do
    [[ $base == /* && -d $base && -w $base ]] || continue
    if report=$(mktemp -- "$base/apptainer-survey.XXXXXXXX" 2>/dev/null); then break; fi
done
if [[ -n $report ]] && has tee; then
    main </dev/null | tee "$report" || { echo "Incomplete survey. Check storage." >&2; exit 1; }
    echo "Private report   $report"
else
    main </dev/null
    echo "No private report saved. Use the terminal output."
fi
END_APPTAINER_SURVEY
```
