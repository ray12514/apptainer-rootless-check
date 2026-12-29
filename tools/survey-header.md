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
