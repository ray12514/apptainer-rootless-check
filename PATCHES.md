# Does Apptainer 1.3.6 still get security fixes?

**Do not count on upstream patches for 1.3.6.** The [Apptainer security policy](https://github.com/apptainer/apptainer/security/policy) directs security fixes to the latest open-source release. An advisory can identify an affected older version while the fix ships only in a newer release. A distribution or site maintainer can separately backport a fix to older source. Ask whoever supplied the executable for evidence covering that exact build.

On 29 December 2026, the [latest upstream release](https://github.com/apptainer/apptainer/releases/latest) was [1.6.1](https://github.com/apptainer/apptainer/releases/tag/v1.6.1). The [release history](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md) lists [1.3.6](https://github.com/apptainer/apptainer/releases/tag/v1.3.6) from December 2024 as the last 1.3.x release.

## Which advisories apply?

These examples cover unmodified upstream releases. Check both the version range and the configuration. The 1.3.6 column answers only whether that version falls in range.

| Upstream advisory | Affected versions | 1.3.6 in range? | Configuration to review | First fixed release |
|---|---|---|---|---|
| [GHSA-j3rw-fx6g-q46j](https://github.com/apptainer/apptainer/security/advisories/GHSA-j3rw-fx6g-q46j) | Before 1.4.5 | Yes | SELinux or AppArmor enforcement through `--security`, including some unprivileged uses | 1.4.5 |
| [GHSA-cr2j-534f-mf3g](https://github.com/apptainer/apptainer/security/advisories/GHSA-cr2j-534f-mf3g) | Before 1.5.1 | Yes | Setuid installations relying on `limit container paths` | 1.5.1 |
| [GHSA-4wg8-vhjg-jq8p](https://github.com/apptainer/apptainer/security/advisories/GHSA-4wg8-vhjg-jq8p) | 1.5.0–1.5.3 | No | Setuid installations and CDI device configuration | 1.5.4 |
| [GHSA-52rx-ccm8-39xv](https://github.com/apptainer/apptainer/security/advisories/GHSA-52rx-ccm8-39xv) | 1.0.0–1.6.0 | Yes | Setuid installations with subordinate user and group ID mappings for fakeroot | 1.6.1 |
| [GHSA-8mmh-fcmf-f73r](https://github.com/apptainer/apptainer/security/advisories/GHSA-8mmh-fcmf-f73r) | 1.6.0 only | No | Setuid installations and CDI hooks | 1.6.1 |

Upstream 1.6.1 contains all five fixes. Recheck the [full advisory list](https://github.com/apptainer/apptainer/security/advisories) before each rollout. A private build with `--without-suid` omits the setuid starter. Any older privileged starter installed alongside it still needs review, even if the new CLI comes first on `PATH`.

## Verify a site package

From the kit directory, repeat this on each host class under an ordinary account.

```bash
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
./check packages
```

1. Use the [package inventory](PACKAGES.md) to distinguish the active executable from the installed RPM and the newest visible repository package. Record the path, OS product and service pack, package name, epoch, version, release, architecture, source and channel. Confirm provenance with the administrator for a module or shared installation.
2. Match that exact product and package to the supplier's security notice. Record the fixed package release or the supplier's explanation of why the issue does not apply. A changelog entry can help locate a patch. Silence in the changelog or an empty update queue leaves the question open.
3. For site builds, name a maintainer to track upstream advisories and toolchain updates. Keep the source revision, applied patches, rebuild records and validation results. Treat missing evidence as **unverified** and plan a maintained replacement.

**Enterprise Linux.** [Red Hat backports](https://access.redhat.com/security/updates/backporting) can preserve an older upstream version while changing the RPM release. Check the actual supplier. [EPEL is community maintained](https://access.redhat.com/kb/3358). For an EPEL build, start with the [Fedora Apptainer package records](https://packages.fedoraproject.org/pkgs/apptainer/apptainer/). An `.el9` suffix alone does not establish Red Hat coverage.

**SUSE and Cray.** Check [SUSE's backport policy](https://documentation.suse.com/en-us/sles/15-SP7/html/SLES-all/cha-update-backport.html) and the precise product or module. For example, [SUSE's CVE-2025-65105 record](https://www.suse.com/security/cve/CVE-2025-65105.html) lists `apptainer >= 1.4.5-150600.4.12.1` for the HPC module on 15 SP7. That threshold covers this issue and product only. Obtain separate evidence for HPE or site-supplied binaries.

Follow the [upgrade trial](UPGRADE.md) and [installed RPM test](ADMIN.md#test-the-installed-rpm-as-an-ordinary-user). Record functional results, patch status and [FIPS evidence](RPM-FIPS.md) separately. A successful container run establishes functionality for that test.
