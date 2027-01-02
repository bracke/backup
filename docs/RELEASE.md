# Release Verification

Use Alire GNAT 15 only. The root and tests manifests pin
`gnat_native = "=15.2.1"`. Confirm with:

```sh
alr exec -- gnatls --version
```

Do not run plain system `gnat*`, `gnatmake`, `gnatls`, `gnatprove`,
`gprbuild`, or `gprinstall` in this workspace. Use `alr exec -- ...` for
compiler, prover, installer, and builder commands so PATH cannot select a
different GNAT installation.

Run the aggregate release checker from the repository root:

```sh
tools/bin/check_all
```

The checker requires:

- the Windows platform source-selection check compiles with `BACKUP_TARGET_OS=windows`
- root `alr build` succeeds and produces `bin/backup`, which must not need the graphics libraries of `bin/backup_desktop`
- `tests/bin/backup_desktop_tests` passes; drawing the window is a step of the Linux job in CI
- `alr exec -- gprinstall -p -P backup.gpr --prefix=/tmp/backup-install-smoke` succeeds
- the installed `backup --version` executable runs from the temporary install prefix
- installed project/source artifacts exist under `bin`, `include/backup`, and `share/gpr`
- installed user support files exist under `share/backup`, `share/man`, `share/completions`, `share/examples/backup`, and `share/doc/backup` with the licence and changelog
- Bash completion smoke runs the installed `bin/backup_complete` and checks option, inline and separate values
- Fish, Zsh, and PowerShell completion smoke scripts run; Linux CI installs all three shells first, and the scripts fail instead of skipping when `CI=true` or `BACKUP_COMPLETION_STRICT=1`
- the S3, Google Drive, pCloud, and Proton Drive compatibility gates pass, against a real provider or the local fixtures as described in [Provider Gates In CI](#provider-gates-in-ci)
- release package smoke creates a staged tarball and checksum under `/tmp`
- `alr exec -- gnatprove -P backup_spark.gpr --no-subprojects --level=4` succeeds
- `tests/alire.toml` pins the root crate and `tests/tests.gpr` builds the active runner for all 16 test procedures
- `tests/bin/tests` passes the active stable test suite
- `tests/bin/backup_http_remote_live_tests` runs the deterministic local Ada HTTP/HTTPS fixture for upload, download, verify, index, delete, auth, TLS, and retry coverage
- CI is wired to run `tools/bin/check_all` on Linux; an ARM Linux job builds the programs and runs the tests without the proofs
- CI checks out every local sibling pin, including `terminal_styles` and `i18n`
- CI builds the main project and runs the general, HTTP and native Proton tests on `windows-latest` and `macos-15-intel`
- the release checker is built through `tools/tools.gpr` against the sibling `project_tools` library
- generated Alire, config, object, binary, proof, and temporary test artifacts are ignored
- checked-in man page, advanced-help catalog entries, shell completions, generated Ada help-order package, and `docs/CLI_SURFACE.md` command-mode contract match `tools/cli_surface.conf` through `tools/bin/generate_cli_surface`
- `docs/CLI_COMPATIBILITY.md` documents the compatibility policy for released options, command modes, enum values, deprecations, and breaking changes
- historical phase-completeness notes live under `docs/history` instead of the repository root

`docs/LEGACY_TESTS.md` documents that no repaired test is currently outside the active release runner.

## Provider Gates In CI

Linux CI sets `BACKUP_S3_COMPAT_ALLOW_FIXTURE=1`, `BACKUP_GOOGLE_DRIVE_COMPAT_ALLOW_FIXTURE=1`, `BACKUP_PCLOUD_COMPAT_ALLOW_FIXTURE=1`, and `BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE=1` for the release checker. Each gate then depends on its `*_COMPAT_REMOTE` value:

- Remote unset: the gate runs the local fixtures and passes without contacting the provider. A green CI run is then no evidence of live compatibility.
- Remote set: the gate runs against the real provider, even though the fixture is allowed. Missing or rejected credentials fail the job.

The S3, Google Drive, and pCloud remotes come from the repository secrets below. The release checker step receives no Proton Drive remote, so that gate always uses fixtures there. A separate step runs the native Proton Drive round trip on scheduled runs when the repository variable `PROTON_LIVE_TESTS` is `enabled`.

The job log shows which mode ran: `compatibility fixture passed` for fixtures, `compatibility gate passed` for a real provider. Before claiming live compatibility in a release, confirm the second message for that provider.

To require a real provider, leave its `*_ALLOW_FIXTURE` variable unset. With `CI=true` or `*_COMPAT_STRICT=1`, a missing remote then fails the gate. Strict mode does not override `*_ALLOW_FIXTURE=1`.

## S3 CI Provider Secrets

Set these repository secrets to run the S3 compatibility gate against a real provider in Linux CI:

- `BACKUP_S3_COMPAT_REMOTE`, an isolated `s3://BUCKET/PREFIX/` namespace used only by CI
- `BACKUP_S3_COMPAT_ENDPOINT`, the S3-compatible endpoint URL
- `BACKUP_S3_COMPAT_ACCESS_KEY` and `BACKUP_S3_COMPAT_SECRET_KEY`, scoped to that test namespace

Optional secrets are `BACKUP_S3_COMPAT_REGION`, `BACKUP_S3_COMPAT_ADDRESSING`, `BACKUP_S3_COMPAT_SSE`, and `BACKUP_S3_COMPAT_KMS_KEY_ID`.

## Google Drive CI Provider Secrets

Set these repository secrets to run the Google Drive compatibility gate against the real provider in Linux CI:

- `BACKUP_GOOGLE_DRIVE_COMPAT_REMOTE`, an isolated `gdrive://FOLDER_ID/PREFIX/` namespace used only by CI
- `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN`, an OAuth access token scoped to that test namespace

Instead of `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN`, the gate can read an access token
from `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN_FILE`, or exchange
`BACKUP_GOOGLE_DRIVE_COMPAT_REFRESH_TOKEN` with
`BACKUP_GOOGLE_DRIVE_COMPAT_CLIENT_ID` and
`BACKUP_GOOGLE_DRIVE_COMPAT_CLIENT_SECRET`. Optional settings are
`BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN_URI`, `BACKUP_GOOGLE_DRIVE_COMPAT_SUPPORTS_ALL_DRIVES`,
and `BACKUP_GOOGLE_DRIVE_COMPAT_DRIVE_ID` for shared-drive coverage.


## pCloud CI Provider Secrets

Set these repository secrets to run the pCloud compatibility gate against the real provider in Linux CI:

- `BACKUP_PCLOUD_COMPAT_REMOTE`, an isolated `pcloud://FOLDER_ID/PREFIX/` or folder-path namespace used only by CI
- `BACKUP_PCLOUD_COMPAT_PATH_REMOTE`, optional but recommended, an isolated folder-path namespace used only by CI
- `BACKUP_PCLOUD_COMPAT_TOKEN`, an OAuth access token scoped to that test namespace
- `BACKUP_PCLOUD_COMPAT_REGION`, optional, usually `auto`, `us`, or `eu`
- `BACKUP_PCLOUD_COMPAT_STRICT`, optional, a repository variable rather than a secret in CI; set it to `1` for local release runs that must use the real provider, with `BACKUP_PCLOUD_COMPAT_ALLOW_FIXTURE` unset

Instead of `BACKUP_PCLOUD_COMPAT_TOKEN`, the gate can read an access token from `BACKUP_PCLOUD_COMPAT_TOKEN_FILE`. Optional settings are `BACKUP_PCLOUD_COMPAT_PATH_REMOTE` for an additional folder-path provider run, `BACKUP_PCLOUD_COMPAT_REGION=auto/us/eu`, `BACKUP_PCLOUD_COMPAT_STRICT=1` to require real-provider coverage, and `BACKUP_PCLOUD_COMPAT_API_BASE`, normally `https://api.pcloud.com` for US accounts or `https://eapi.pcloud.com` for EU accounts.