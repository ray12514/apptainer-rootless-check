# Check the RPM before a cluster rollout

**Start with the actual package.** The compiler on PATH today can differ from the one embedded in an older binary. A compiler check, an RPM audit, a dependency test, a real launch and a security determination answer different questions. [HISTORY.md](HISTORY.md) covers the release changes and the reported RHEL failures.

## Inspect the installed package

In the shared checkout, load the private site settings from [START-HERE.md](START-HERE.md#2-load-your-site-environment). The installed check needs Linux, RPM, a recent Go metadata reader and a private writable `WORK`. It can run without access to repositories, a compiler build, FUSE or permission to start a container.

```bash
source ./site.local.sh && export WORKDIR &&
./check rpm-fips installed
```

Both this command and `./check rpm-test` use the first configured choice in this order — `RPM_APPTAINER`, `SYSTEM_APPTAINER`, then `apptainer` on `PATH`. A bad configured path stops the check. Compare the `package_cli=installed` lines in both logs. Look for the same resolved path and SHA-256 before combining evidence. Also compare the package release and starter digest.

When `./check verify` has recorded a site CLI, `reference_pin=matched` confirms the path and digest. A mismatch stops the check. Restore the verified reference or start a new `WORK` after an upgrade. To evaluate an additional installed RPM at a different path, set `RPM_APPTAINER` explicitly for both commands. The log marks that choice `separate-evaluation` and preserves the original reference. With no recorded reference, `reference_pin=absent` permits an independent RPM check.

For a module with no owning RPM, use `./check assess login` to collect the compiler string if available. Ask for the module build log and original source. Keep working installations in place.

## Inspect a proposed RPM offline

Use a matching Linux architecture, `rpm2cpio` and GNU `cpio` on the inspection host. An application manager can supply the tools. With exactly one [audited build](ADMIN.md#build-a-separate-candidate) under the current `WORK`, run this as an ordinary account.

```bash
source ./site.local.sh &&
./check rpm-fips
```

For an approved downloaded package, or more than one candidate, substitute the absolute path and trusted SHA-256 from the release record. The check accepts the native `apptainer` and `apptainer-site` binary RPMs. Review the provenance separately. A matching digest on a locally built unsigned file provides no publisher authentication.

```bash
./check rpm-fips /absolute/path/to/apptainer.rpm replace_with_trusted_lowercase_sha256
```

Run the [separate transaction check](ADMIN.md#check-local-dependencies-before-installation) on a host with the target RPM database. Missing SquashFUSE in that test is a dependency issue. It says nothing about the crypto provider.

## Read the metadata

The kit reads the exact CLI and non-setuid starter from one RPM. It compares both files with the RPM's SHA-256 file records and uses [Go's binary information reader](https://pkg.go.dev/cmd/go#hdr-Print_Go_version) without running the packaged code. It checks for the kit's pinned module and verifies agreement on the embedded toolchain and settings. It never enables FIPS mode in the target. These inspections run independently of the host FIPS gate because an inspection host need not be the eventual execution host.

| Reported profile | Evidence the kit looks for | Next check |
| --- | --- | --- |
| `redhat-openssl` | Red Hat Go 1.26, Linux cgo, strict mode and the expected vendor OpenSSL initialization code | Confirm the vendor provider on the real host. Run the intended SIF and check compatible libraries after container entry. |
| `redhat-native-auto` | Red Hat Go 1.27, Linux cgo, strict mode and compiled `fips140=auto` | Check actual activation on the intended FIPS-enabled kernel. |
| `go-native` | Native profile with a compiled `fips140=on` default | Confirm the exact module, approved operating environment and provider behavior. |
| `REVIEW` in the status report | Missing metadata, unsupported build, unknown owner, inconsistent pair or failed verification | Inspect the diagnostic and obtain the packaging records. Older releases can predate these fields. |

`PASS rpm-fips` or `PASS rpm-fips-installed` means the metadata matched one of these profiles. Neither establishes the provider used at runtime. The kit checks a defined set of profiles. Other valid vendor or site builds may need manual review.

## Test on the actual system

On a designated test installation, keep the site FIPS gate enabled. An installed RPM needs no Go compiler to run. Choose the exact installed CLI in `RPM_APPTAINER` if needed. Use the same trusted SIF and repeat on each approved node class.

```bash
source ./site.local.sh && export WORKDIR &&
./check rpm-test
```

On the matching build host, separately measure the selected Go compiler with `./check fips`. Compare its release with each `rpm_component=` line. This probe runs in its own process. An installed package can contain a different compiler, and its starter can see different libraries after entering a SIF. Check [the host and image provider evidence](SITE.md#fips-evidence-and-the-go-toolchain) and obtain the applicable vendor or security authority determination.

Run this even after failures. It writes the latest candidate and installed metadata checks separately. Keep the detailed log for each SHA-256 so different package editions remain distinguishable.

```bash
./check status
```

## Optional disconnected lab rehearsal

[Red Hat's Go fork](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md) documents a positive test for automatic host detection. The [lab script](tests/fips-lab.sh) is for a disposable Linux lab with an absent or inactive host FIPS flag, the approved distribution RPM and an exact matching Red Hat Go 1.27 compiler. It is independent of the production workflow. Use a Git clone with the tests present. Prepare the package, compiler and dependencies before disconnecting the lab.

```bash
./tests/fips-lab.sh --disposable-lab
```

The script checks the installed package and both binaries, tests the same small native probe before and during the vendor simulation, then checks CLI startup and non-setuid mode under that simulation. Only those child processes receive the test setting. No kernel flag changes. The script never writes site qualification results. A normal kit workload rejects simulation overrides.

The [RHEL 9 container requirements](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/security_hardening/switching-rhel-to-fips-mode_security-hardening) and [SUSE container guide](https://documentation.suse.com/container/all/single-html/Container-guide/) explain how the host and userspace affect vendor FIPS behavior. For a more representative predeployment rehearsal, provision an isolated matching OS or VM with its own correctly configured FIPS kernel and approved modules. Test the signed package, real starter and representative images there without simulation, then repeat on the target hardware. A normal Docker container shares its Linux host kernel. Passing an environment flag or using a distribution image alone cannot establish system compliance.
