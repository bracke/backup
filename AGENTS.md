# Agent instructions

This repository is an Ada 2022 command-line backup utility.

## Toolchain

Use Alire GNAT 15 only. Do not run plain system `gnat*`, `gnatmake`, `gnatls`,
`gnatprove`, `gprbuild`, or `gprinstall` in this workspace. Use
`alr exec -- ...` for compiler, prover, installer, and builder commands so PATH
cannot select a different GNAT installation.

The root and tests manifests must pin:

```toml
[[depends-on]]
gnat_native = "=15.2.1"
```

Confirm the selected compiler with:

```sh
alr exec -- gnatls --version
```

## Validation

Run from the repository root. Before running any compatibility gate,
including through `check_all`, check whether a live remote is configured.
For offline validation leave `BACKUP_S3_COMPAT_REMOTE`,
`BACKUP_GOOGLE_DRIVE_COMPAT_REMOTE`, `BACKUP_PCLOUD_COMPAT_REMOTE` and
`BACKUP_PROTON_DRIVE_COMPAT_REMOTE` unset. In strict CI set the corresponding
`*_COMPAT_ALLOW_FIXTURE=1` variables. Fixture permission does not override
a configured remote.

Preferred full validation:

```sh
alr build
cd tests && alr build && ./bin/tests
cd ..
alr exec -- gprbuild -P tools/tools.gpr
tools/bin/check_all
```

Use `tools/bin/check_all --fresh` to rerun cached proof and test steps.
For focused checks, run the relevant compiled tools directly. The
`--only` filter selects step labels, but the checklist still checks installed
and packaged files. Include "install smoke" and "release package smoke"
when using it. Report which checks ran and any skipped coverage.

When GNAT/GPRBuild/GNATprove are unavailable through Alire, state that clearly
and run the static checks the environment supports.

`backup_desktop` and, on Windows, `backup_tray` control the Proton sync. They
use `guikit`, which needs Vulkan and GLFW. Keep `backup` and `backup_complete`
free of these libraries at run time; `check_all` checks this. After changes to
the desktop programs or the sync commands they run, build the tests and run:

```sh
tests/bin/backup_desktop_tests bin/backup
bin/backup_desktop --program bin/backup --smoke PRIVATE_STATE_DIR
```

`--smoke` draws the window once and needs a display.

## Proton Drive

Keep experimental native access usable without the Proton Drive CLI.
Preserve the separate external CLI and descriptor-provider flows.
Use [the backend guide](docs/PROTON_DRIVE.md) for protocol behavior and
[the operations guide](docs/PROTON_OPERATIONS.md) for user workflows.

The general AUnit executable omits standalone Proton fixtures. After
building the application, tests and tools, run the offline gate from the
root. It covers argument rejection, HTTP fixtures, multipart recovery,
native accounts and transfers, and the external CLI stand-in.

```sh
env -u BACKUP_PROTON_DRIVE_COMPAT_REMOTE BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE=1 tools/bin/check_proton_drive_compatibility
```

For focused changes use `tests/bin/backup_proton_recovery_tests` or
`tests/bin/backup_proton_native_tests`. Linux CI adds `BACKUP_TEST_SODIUM=1`
and `BACKUP_TEST_PROTON_FILE_LIMIT=1`. For endurance and large restores,
see [testing](docs/TESTING.md#interrupted-and-large-restores) for
`BACKUP_TEST_PROTON_STRESS=1`, `BACKUP_TEST_PROTON_LARGE=1` and resource limits.
Check platform changes against the Linux, macOS and Windows jobs in
[`ci.yml`](.github/workflows/ci.yml). Distinguish source checks from tests
run on the target OS.

Use live tests only for authorized account testing. The compatibility
gate writes an archive and inventory to Drive. Use a dedicated test
account and disposable folder. For [interactive sign-in](docs/TESTING.md#interactive-proton-sign-in-and-interoperability)
use `tests/bin/backup_proton_live_tests --live` in a terminal. Report
hardware-key, CAPTCHA and live interoperability results separately.
Keep sessions and credential files private and outside backup sources.
Keep passwords, tokens, session data and secret link fragments out of
logs, commits, fixtures and examples.

## CLI and documentation

When behavior changes, update the relevant guide with invocation examples,
defaults, option restrictions and recovery steps. For Proton, include
each flag on a matching single-line command starting with `backup ` in
either guide and document environment names in backticks.

Edit `tools/cli_surface.conf` for the CLI contract and
`tools/src/generate_manpage.adb` for the man page. Rebuild the tools after
generator changes. From the root, regenerate and check the artifacts:

```sh
alr exec -- gprbuild -P tools/tools.gpr
tools/bin/generate_cli_surface
tools/bin/check_cli_surface
tools/bin/check_manpage
```

Review the generated changes to `docs/CLI_SURFACE.md`, the Ada CLI surface,
message catalog and man page. Rebuild the application after generated Ada
changes. The documentation checks match examples statically. Exercise
changed argument handling with the compiled tests.

## Boundaries

Use repository tooling through `tools/` and `project_tools`. Do not introduce
system zlib, Python-generated fixtures, or system GNAT/GPR toolchain
dependencies.

## Ada automation

Use Ada 2022 for automation, including builds, tests, fixture generators,
benchmarks, release checks and CI helpers. Do not create, generate, restore
or run scripts. This includes temporary wrappers and inline interpreter
commands. Use the existing compiled tools and pass arguments directly.
If a tool is missing, implement it in Ada and document how to build and
test it. Keep test inputs as data and use compiled helpers for executable
fixtures.

Use the compiled `backup_complete` for completions. Keep existing shell
bindings limited to registration and shell-specific interaction.
