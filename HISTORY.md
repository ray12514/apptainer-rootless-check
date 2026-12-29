# Apptainer, Go and FIPS on older systems

**An existing Apptainer 1.3.6 installation can work on a host whose default Go cannot build 1.6.1.** The installed executable was compiled earlier. Its version alone cannot identify the compiler or the crypto provider. Establish three facts separately — whether the selected Go can compile the release, which crypto provider the binary uses and whether that provider works when launching the intended image.

## First survey on an older system

For a single paste before downloading the kit, open [SURVEY.md](SURVEY.md#copy-this-block). Compare [release capabilities and measured results](UPGRADE.md) and [supplier patch evidence](PATCHES.md) separately from the compiler history below.

Start in an approved, executable project directory on a new site. Preserve the default modules for the baseline. This first block downloads the kit and inventories the login host without compiling, installing or replacing anything.

```bash
git clone https://github.com/ray12514/apptainer-rootless-check.git &&
cd apptainer-rootless-check &&
cp site.example.sh site.local.sh &&
source ./site.local.sh &&
export WORKDIR &&
./check assess login &&
./check status
```

For an existing clone, keep `site.local.sh` and use this block instead when no jobs are using that checkout.

```bash
git pull --ff-only &&
source ./site.local.sh &&
export WORKDIR &&
./check assess login &&
./check status
```

Compare `path_go` (the environment), `selected_go` (what the kit will build with) and `reference_build_go` (the existing Apptainer executable, if readable). A blocked `go-compiler` row applies to this source build only. If the old Go reader cannot decode the binary, repeat the inventory using an approved newer reader. Record the current package separately.

```bash
./check packages
```

An unknown repository candidate can mean unavailable metadata. If the system binary is RPM-owned, follow [RPM-FIPS.md](RPM-FIPS.md) to inspect its build. Older packages can lack the new metadata. Ask for the original spec, source RPM, distribution patches and build logs when the binary cannot answer a question.

**Where the compiler is too old**, first load a compatible approved Go module or select an application-managed prefix. Keep the site system FIPS setting enabled. Download the verified sources on the connected host, then run the compiler probes only where permitted.

```bash
./check fetch
```

```bash
source ./site.local.sh && export WORKDIR &&
./check assess build && ./check status
```

If a suitable module is unavailable and the site approves upstream Go on Linux x86_64, the following alternative stages Go and private libseccomp inputs on the connected host. This changes the compiler provider relative to a Red Hat Go build. Record the choice and check the site's approved configuration. Omit `--seccomp` and the `./check seccomp` line if the headers and library are already supplied.

```bash
./check fetch --go --seccomp
```

On the permitted build host in the same shared checkout run the following. This selects the private Go toolchain for the kit in this shell only.

```bash
source ./site.local.sh && export WORKDIR USE_STAGED_GO=1 &&
./check seccomp &&
./check assess build &&
./check status
```

If successful and approved, save `export USE_STAGED_GO=1` in the private `site.local.sh` for later jobs. Continue with [paired verification and build](START-HERE.md#5-verify-and-build) or [first installation](FLEET.md#first-install-on-a-fresh-host). Use a separate build for different OS or ABI targets. Test the result on both login and compute nodes.

## Source build requirements

The table covers all 15 stable upstream tags from 1.3.6 through 1.6.1. The `go` directive and the normal `mconfig` check agree in each tag. Links point to the tagged source at each change and the ends of ranges.

| Apptainer | Minimum Go | Module declaration | Configure check |
| --- | --- | --- | --- |
| 1.3.6 | 1.21 | [go.mod](https://github.com/apptainer/apptainer/blob/v1.3.6/go.mod#L3) | [mconfig](https://github.com/apptainer/apptainer/blob/v1.3.6/mconfig#L27-L28) lists 1.21.9 as preferred |
| 1.4.0 | 1.22.7 | [go.mod](https://github.com/apptainer/apptainer/blob/v1.4.0/go.mod#L3) | [mconfig](https://github.com/apptainer/apptainer/blob/v1.4.0/mconfig#L27-L28) |
| 1.4.1–1.4.5 | 1.23.6 | [1.4.1](https://github.com/apptainer/apptainer/blob/v1.4.1/go.mod#L3) · [1.4.5](https://github.com/apptainer/apptainer/blob/v1.4.5/go.mod#L3) | [1.4.1](https://github.com/apptainer/apptainer/blob/v1.4.1/mconfig#L27-L28) · [1.4.5](https://github.com/apptainer/apptainer/blob/v1.4.5/mconfig#L27-L28) |
| 1.5.0–1.5.4 | 1.25.7 | [1.5.0](https://github.com/apptainer/apptainer/blob/v1.5.0/go.mod#L3) · [1.5.4](https://github.com/apptainer/apptainer/blob/v1.5.4/go.mod#L3) | [1.5.0](https://github.com/apptainer/apptainer/blob/v1.5.0/mconfig#L27-L28) · [1.5.4](https://github.com/apptainer/apptainer/blob/v1.5.4/mconfig#L27-L28) |
| 1.5.5, 1.6.0 and 1.6.1 | 1.26.10 | [1.5.5](https://github.com/apptainer/apptainer/blob/v1.5.5/go.mod#L3) · [1.6.0](https://github.com/apptainer/apptainer/blob/v1.6.0/go.mod#L3) · [1.6.1](https://github.com/apptainer/apptainer/blob/v1.6.1/go.mod#L3) | [1.5.5](https://github.com/apptainer/apptainer/blob/v1.5.5/mconfig#L27-L28) · [1.6.0](https://github.com/apptainer/apptainer/blob/v1.6.0/mconfig#L27-L28) · [1.6.1](https://github.com/apptainer/apptainer/blob/v1.6.1/mconfig#L27-L28) |

Upstream cites [Go availability on EL8 and EL9 for 1.4.1](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L550-L558) and [a fix blocking compromised emSign intermediate certificates for 1.5.5](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L258-L261). These minimums apply to source builds. They say nothing about a site's decision to retain a release or whether a particular build satisfies its FIPS requirements.

**RPM builds can involve two Go versions.** In 1.6.1, [upstream packaging](https://github.com/apptainer/apptainer/blob/v1.6.1/mconfig#L885-L889) can include Go source when the host compiler is too old. The [upstream spec](https://github.com/apptainer/apptainer/blob/v1.6.1/dist/rpm/apptainer.spec.in#L206-L226) can then compile a newer toolchain. Check the actual compiler, patches and options in the build record. The [kit's evaluation RPM](ADMIN.md#build-a-separate-candidate) requires an approved compiler up front.

## What the FIPS reports established

**April–May 2025, Apptainer 1.4.0.** On a FIPS-enabled RHEL 8.10 host, [issue 2893](https://github.com/apptainer/apptainer/issues/2893) reported that a Rocky Linux 9 image ran under 1.3.6. Both EPEL and locally built 1.4.0 encountered an OpenSSL initialization panic during execution. The reporter [confirmed a successful rebuild using instructions for upstream Go 1.24.3](https://github.com/apptainer/apptainer/issues/2893#issuecomment-2890642491). That observation established functionality in that environment. It did not establish the active provider or prove why earlier builds failed. Go 1.24.3 is too old for the current kit.

**February–June 2026, EPEL.** [Bug 2437258](https://bugzilla.redhat.com/show_bug.cgi?id=2437258) began with `apptainer-1.4.5-2.el8`. The [maintainer's reproduction](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c67) showed different results with Red Hat and upstream Go at the same version. In the Alpine case the image lacked the required crypto library. [Red Hat's Go Toolset guidance](https://developers.redhat.com/articles/2025/01/23/fips-mode-red-hat-go-toolset) explains how its OpenSSL implementation uses cgo and dynamic loading and requires the matching OpenSSL version at runtime.

**June 2026, Apptainer 1.5.2.** The [upstream RPM spec](https://github.com/apptainer/apptainer/blob/v1.5.2/dist/rpm/apptainer.spec.in#L191-L197) began setting `GOEXPERIMENT=strictfipsruntime` when it detected Red Hat Go. This [improved the failure message](https://github.com/apptainer/apptainer/blob/v1.6.1/CHANGELOG.md#L306-L313). It supplies no missing libraries. With 1.5.2-1.el8 on RHEL 8.10, [one tester](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c81) reported success with UBI 8 and an unavailable OpenSSL backend with both Alpine and UBI 9. The [maintainer's trace](https://bugzilla.redhat.com/show_bug.cgi?id=2437258#c82) showed `starter` looking for `libcrypto.so.1.1`. Even the same distribution family can span incompatible versions.

## How to evaluate an older host today

- **Compiler too old.** Keep the working installation. [Select an approved toolchain](START-HERE.md#4-select-go) from a module or private prefix on a compatible build host. A newer compiler can satisfy the source requirement without changing the system Go. This kit targets 1.6.1. Use the table to interpret older builds.
- **Provider uncertain.** [Upstream Go introduced native FIPS mode in 1.24](https://go.dev/doc/security/fips140). On [Red Hat Go 1.26 OpenSSL targets](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/012-default-fips-snapshot.patch#L139-L147), native mode can be inactive while the vendor OpenSSL backend is active. The [1.27 fork](https://github.com/golang-fips/go/blob/dda0e0e2dfc2e6dac07c7111c0bba833704da73f/README.md#L15-L33) moved to native Go with host-aware activation. A module version string alone cannot identify the active provider. Use the [provider checks](SITE.md#fips-evidence-and-the-go-toolchain) on the exact toolchain selected for each OS.
- **Host passes, image fails.** Compare both runtimes with the same SIF digest. Record which process failed and where it looked for libraries. The [EL9 OpenSSL fixture](SITE.md#openssl-in-the-proof-image) isolates one configuration. Evaluate each research image and each SUSE or EL target separately. Only the site security authority can approve the exact module, configuration, operating environment and services.

Record package release, compiler provenance, build options, host policy, image digest and results in the [site decision record](FLEET.md#decision-record-for-each-site). To explain a local version pin, use that site's package history and change records. Upstream reports alone cannot establish the reason.
