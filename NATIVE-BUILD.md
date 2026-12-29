# Fix the private build's OpenSSL startup error

**For the three-phase report, use [README.md](README.md#continue-an-existing-three-way-comparison).** This page explains the rebuild in detail.

Use this page when the original **Private** column passed the OpenSSL SIF and failed the plain SIF with `the required OpenSSL backend is unavailable`. This replay uses the existing paired login and RPM comparison, the cached Apptainer 1.6.1 source and the same Red Hat Go 1.26 compiler.

## Rebuild and test both images

On the original login host, paste this block in the same `apptainer-rootless-check` directory where you ran `./try-rpm summary`. Keep your current modules and `site.local.sh`. No image rebuild, downloads beyond the Git update, sudo or batch jobs.

```bash
git pull --ff-only &&
export WORKDIR &&
./rebuild-native
```

The command loads your site settings, uses executable scratch, checks the host FIPS flag and verifies the original files. It builds a second non-setuid Apptainer under a new private directory. The compile can take several minutes. The full build output goes to `build.log` in the printed directory.

**Look for `PASS native rebuild` and the new executable path.** This is the expected change for the failure above.

| Image or check | Original private build | Rebuilt private copy |
| --- | --- | --- |
| Plain SIF | FAIL | PASS |
| OpenSSL SIF including its original probe | PASS | PASS |
| Native Go FIPS probe bound read-only inside the plain SIF | — | PASS |

The original column comes from your saved comparison. Both new launches use those same image paths and SHA-256 digests. Each must keep your nonzero UID, enter new user and mount namespaces, and return the writable bind challenge. The OpenSSL image keeps its original probe, including the GCC variant if selected. A third launch separately runs the new probe inside the plain image.

If a check fails, the last lines and log path appear on screen. The two image checks run independently after a successful build. `result.txt` holds the comparison. `plain.log`, `openssl.log` and `native_in_plain.log` identify the failing test. The original installation, site configuration and earlier evidence stay in place.

## Use the new executable

After a pass, this selects the new command in a shell variable and prints its version. Use `"$APP"` for this copy. Your default `apptainer`, `./check` and the original `./finish` trial keep their existing selections.

```bash
source ./site.local.sh &&
APP=$(./rebuild-native path) &&
"$APP" version
```

If compilation passed, repeat the checks on the most recently built copy without compiling again. This works even if a launch failed. Only a complete pass updates the path returned above.

```bash
./rebuild-native test
```

## Why the plain image exposed the problem

The default Red Hat Go 1.26 build can [load OpenSSL at startup](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/000-fips.patch#L1222-L1248). [Apptainer's starter](https://github.com/apptainer/apptainer/blob/v1.6.1/cmd/starter/c/starter.c#L1513-L1556) can initialize Go after switching into the image filesystem and before launching the shell. A plain SIF can lack the library even though the login host has it. That explains how startup can fail before the UID line. The plain shell test never invokes `/usr/bin/proof-fips`.

The rebuild adds `no_openssl` to the Go tags used for the CLI and starter. With the pinned `GOFIPS140=v1.0.0`, [this compiler selects native Go FIPS with automatic host detection](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/012-default-fips-snapshot.patch#L142-L186). This removes the Go backend's dependency on the image's OpenSSL libraries. Programs in the image can still use OpenSSL themselves.

The script verifies the compiler identity, cgo, seccomp, `strictfipsruntime`, `fips140=auto` and the crypto module recorded in the binaries. [Strict mode checks for inactive native FIPS on a FIPS host](https://github.com/golang-fips/go/blob/9ebc41617bd7c346e15c7a2238e7619caf736fb5/patches/009-strictfips-no-openssl.patch#L50-L62). The separate native probe checks that the module is active and computes a known SHA-256 result on the host and inside the plain SIF. No host crypto settings or SIF contents change.

## Linux lab result

An ordinary user built Apptainer 1.6.1 with Red Hat Go 1.26.10 on AlmaLinux 9.8 x86_64 using private libseccomp and executable scratch with `/tmp` mounted `noexec`. The CLI and starter both retained seccomp and strict mode. The non-setuid build passed both SIF launches using the FUSE overlay driver. Each kept the UID, changed both namespaces and completed the writable bind check.

With that rebuilt runtime held constant, the original OpenSSL-backed probe failed to initialize OpenSSL in the plain SIF and passed in the OpenSSL SIF. The native probe passed in both. Both image digests remained unchanged.

The disposable lab simulated FIPS detection in test processes. The site command rejects these overrides and requires a real host FIPS flag of 1. Your result comes from the runs in your own private directory.
