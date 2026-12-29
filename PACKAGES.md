# Which Apptainer can this host see?

**To actually run a downloaded RPM**, use [RPM-DISCOVERY.md](RPM-DISCOVERY.md). On EL9 x86_64 this can fetch the signed Fedora EPEL comparator without DNF. A matching signed site package is also supported.

Run the inventory under your normal account in the kit directory. Repeat on each relevant login, build and compute host. If a node lacks the package manager or metadata, collect the repository evidence on its matching administration or image-build host. Keep the node's own runtime and capability results separate.

## Check local metadata

```bash
if [[ -f site.local.sh ]]; then source ./site.local.sh; fi
./check packages
```

This works before a private build and does not need an installed Apptainer. It queries installed RPMs and cached repository metadata. It runs `version` on available Apptainer executables. It does not invoke the host FIPS gate or test container execution.

## Check for newer EL packages

Where repository access is allowed, an Enterprise Linux user can request a metadata refresh during the query.

```bash
./check packages --refresh
```

[DNF](https://dnf.readthedocs.io/en/latest/command_ref.html) and DNF-compatible `yum` use `repoquery --available --latest-limit=1`. The default `--cacheonly` can use expired metadata. The explicit refresh can contact enabled repositories and populate the user's metadata cache. Neither command installs packages or changes repository configuration. A legacy `yum` without this query interface needs an administrator's repository report.

On SUSE, [zypper](https://manpages.opensuse.org/Tumbleweed/zypper/zypper.8.en.html) uses `--no-refresh`, XML search results and `versioncmp`. Python 3 reads the XML. The inventory excludes installed-only system entries. Ask the administrator to refresh the site's caches if necessary, then repeat `./check packages`. The kit declines `--refresh` on SUSE.

## Read the result

| Output | Meaning |
| --- | --- |
| `kit_source_target` | Upstream source release pinned by this checkout |
| `package_cli` | Executable on PATH, any configured reference or RPM test override, and private CLI if built. A loaded module can select a different version from the installed distribution package. `rpm_owner=unconfirmed` means the host RPM database did not establish ownership. |
| `installed_rpm` | Installed `apptainer*` packages, including site and optional setuid packages, with vendor and source RPM where available |
| `latest_visible_rpm` | Highest visible native-architecture `apptainer` edition from the enabled repositories and metadata available to this account. EVR means epoch, version and release. |
| `installed_matches_visible_evr` | Exact edition match for the installed native `apptainer` RPM, ignoring epoch zero. `absent` and `multiple` require separate interpretation. |
| `visible_version_matches_kit` | Comparison of the repository version field with the kit's source version, excluding RPM epoch and release |

`PASS packages` means the query identified a candidate. A version mismatch alone does not fail inventory. An unavailable cache, a query error or no visible native candidate leaves the question open. These results apply only to the repositories visible here. A site mirror can lag upstream. Repository priorities, vendor policy, exclusions, dependencies and signatures can change what the package manager would actually install. A matching version can still have a different toolchain or feature set. Keep the log private until site paths and repository identifiers have been reviewed.

## Evaluate a candidate

1. Save the installed baseline. Where permitted, run the [installed RPM check](ADMIN.md#test-the-installed-rpm-as-an-ordinary-user) on the current package. For an approved module or other installation use [the paired comparison](START-HERE.md).
2. Ask admins to review the exact candidate on a test node or a copy of the managed image. [The admin guide](ADMIN.md) covers the site package and the separate evaluation RPM. Keep the existing evidence intact.
3. Repeat with the candidate on a compatible host in a fresh `WORK`. Record the actual package edition and binary digest. Use the same approved SIF and its trusted SHA-256 for both runs. Compare [site workloads, MPI and Python](FLEET.md#automated-compute-checks). Separate operating-system package availability, cryptographic approval and successful workload tests.
