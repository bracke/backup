# Backup jobs, scheduling, and retention policies

This document describes the Phase 20 automated-job layer. It is intentionally separate from the one-shot archive creation, verification, extraction, incremental-planning, and encryption code paths. A job file is a persisted configuration that is loaded, validated, converted to the existing CLI configuration record, and then executed through the same workflow used by ordinary CLI archive creation.

## CLI entry points

Create a template job file:

```sh
backup --create-job backup.conf
```

Run a job file:

```sh
backup --run-job backup.conf
```

`--job FILE` is an alias for `--run-job FILE`.

Override the job file's retention policy for a single run:

```sh
backup --run-job backup.conf --retention-policy count:14
```

Job-management commands do not accept positional output/input paths and cannot be combined with one-shot archive options such as `--manifest`, `--compression`, `--symlinks`, `--encrypt`, `--verify`, `--extract`, size limits, password options, or incremental options. Those values belong in the job file when a job is being used.

## Job file format

The job file is a deterministic line-oriented `key=value` format. Blank lines and lines whose first non-space character is `#` are ignored. Keys and values are trimmed around the `=` separator. Unknown keys, malformed lines, unsupported values, duplicate scalar keys, and missing required fields are rejected with explicit diagnostics.

Repeated keys are only allowed for:

- `source=PATH`
- `input=PATH` as an alias for `source=PATH`
- `ignore=PATH`
- `exclude=PATTERN`

All other keys are scalar and may appear at most once.

A job file must start with, or at least contain, the format marker:

```text
format=backup-job-v1
```

## Complete key reference

| Key | Required | Values | Meaning |
| --- | --- | --- | --- |
| `format` | yes | `backup-job-v1` | Job format marker. |
| `name` | no | text | Name shown in execution reports. |
| `source` / `input` | yes, repeated | filesystem path | Source input path. Duplicate normalized sources are rejected. |
| `ignore` | no, repeated | existing ordinary file | Ignore-rule file. Repeated entries preserve order. |
| `exclude` | no, repeated | ignore pattern, without quotes | One ignore rule, as with [`--exclude`](README.md#ignore-rules). Wins over ignore files. |
| `output` | yes | archive path | Base destination archive path. Must not also be an input path. |
| `output_naming` | no | `exact`, `sequence` | Destination naming policy. Default is `exact`. |
| `archive_naming` | no | `exact`, `sequence` | Compatibility alias for `output_naming`. |
| `prefix` | no | valid archive prefix | Prefix applied to archived paths. |
| `compression` | no | `auto`, `store`, `deflate`, `bzip2`, `lzma`, `zstd` | Compression policy. Default is `auto`. BZip2, bounded ZIP-LZMA, and Zstandard ZIP creation are in-process through zlib; unencrypted BZip2, bounded ZIP-LZMA, and Zstandard ZIP verification/extraction, including ZIP64 metadata, are also in-process. ZIP method ids are stable: bzip2=12, lzma=14, zstd=93 for created archives, with legacy zstd method 20 accepted on read. ZIP PPMd (method 98) is not supported: it is PPMd var.I, which zlib does not implement. |
| `symlinks` | no | `skip`, `store-link`, `follow` | Symlink policy. Default is `skip`. |
| `deterministic` | no | `true`, `false` | Enables deterministic-mode validation. Encrypted deterministic jobs are rejected. |
| `manifest` | no | `true`, `false` | Include the backup manifest. |
| `list_json` | no | `true`, `false` | Request machine-readable workflow output where supported. |
| `dry_run` | no | `true`, `false` | Plan without creating or deleting archives. |
| `max_file_size` | no | decimal byte count, or empty | Per-file size limit. Empty means unset. |
| `max_total_size` | no | decimal byte count, or empty | Total uncompressed-size limit. Empty means unset. |
| `incremental_from` | no | existing ordinary archive file | Plan against a previous archive. Mutually exclusive with `incremental_from_manifest`. |
| `incremental_from_manifest` | no | existing ordinary manifest file | Plan against a previous manifest. Mutually exclusive with `incremental_from`. |
| `incremental_delta` | no | `true`, `false` | Store only changes. See [delta backups](#delta-backups). Default is `false`. |
| `full_every` | no | positive count | Archives per delta chain before a new full one. Default is 7. Requires `incremental_delta=true`. |
| `dedup` | no | `true`, `false` | Store equal files, and equal blocks of large files, once. See [duplicate files](README.md#duplicate-files). With `incremental_from` it requires `incremental_delta=true`. Default is `false`. |
| `encrypt` | no | `true`, `false` | Create an encrypted archive envelope. Requires a password source. |
| `password_file` | conditional | existing ordinary file | Password source for encrypted archive creation or encrypted prior archives. |
| `password_env` | conditional | non-empty environment variable name | Environment password source. |
| `password_prompt` | conditional | `true`, `false` | Prompt interactively for the password when the job runs. |
| `cipher` | no | `aes256-gcm` | Cipher identifier. |
| `verify_after` | no | `true`, `false` | Run archive verification after a successful backup. Dry-run reports this phase as skipped. |
| `retention_after` | no | `true`, `false` | Run retention cleanup after backup and optional verification. |
| `retention` | no | see below | Retention policy. Default is `none`. |
| `schedule` | no | see below | When to run the job. Takes effect with [`--job-schedule install`](#scheduling). |

For [native Proton Drive jobs](docs/PROTON_DRIVE.md#unattended-jobs-without-the-cli), set `remote=protondrive://my-files/backups/`, `remote_proton_drive_native_session_file=/absolute/path/to/session` and `upload_after=true` or `sync_after=true`. The scheduler needs both credential file variables or access to the configured keyring.

Retention previews, inventory reads and deletions use the job’s configured session. An unavailable native session stops retention even if the external Proton Drive CLI is signed in.

## Example job file

```text
format=backup-job-v1
name=nightly-home
source=/home/example/Documents
source=/home/example/Pictures
ignore=/home/example/.backupignore
output=/backups/home.zip
output_naming=sequence
compression=auto
symlinks=skip
deterministic=false
manifest=true
list_json=true
dry_run=false
max_file_size=
max_total_size=
incremental_from=
encrypt=true
password_file=/run/secrets/backup-password
password_prompt=false
cipher=aes256-gcm
verify_after=true
retention_after=true
retention=tiered:daily=7,weekly=4,monthly=12
schedule=external
```

## Destination naming

`output_naming=exact` writes exactly the configured `output` path after filesystem path normalization.

`output_naming=sequence` treats the configured `output` path as a base name. For `output=/backups/home.zip`, the first run selects `/backups/home-000001.zip`; the next run selects the first missing six-digit sequence path. The selection is deterministic and only scans for existence of candidate sequence names.

## Delta backups

Set `incremental_delta=true` with `output_naming=sequence` to store only changes
since the newest archive of the job:

```text
output=/backups/home.zip
output_naming=sequence
incremental_delta=true
full_every=7
retention_after=true
retention=count:14
```

A chain starts with a full archive and holds at most `full_every` archives,
7 by default. The next run then starts a new chain. The job also writes a full
archive, and names the reason in the `backup` phase of its report, when:

- there is no earlier archive;
- the newest archive or one of its parents is missing, changed or unreadable;
- `upload_after` or `sync_after` is set and the remote lacks an archive of the
  chain, or its inventory cannot be read.

Set `incremental_from` as well to build every delta on one fixed archive. In that
case `full_every` is not allowed and the job fails if the archive is unusable.

Retention keeps every archive that a kept delta depends on, even beyond the
policy's limit. A chain is removed once the policy keeps none of its deltas. If a
kept delta cannot be read, for example after a password change, retention fails
and deletes nothing.

For remote retention, the job reads dependencies from the local copies. Keep them
while the remote copies exist. Do not turn off `incremental_delta` while remote
deltas remain without local copies, because retention then treats them as full
archives. See [incremental backups](README.md#incremental-backups) for restore
and storage rules.

## Retention policies

`retention=none` keeps all managed archives.

`retention=count:N` keeps the newest `N` managed archives and selects the rest for deletion. `count:0` is valid and means delete all managed candidates.

`retention=age-days:N` deletes managed archives whose age is strictly greater than `N` whole days at evaluation time.

`retention=tiered:daily=N,weekly=N,monthly=N` keeps the newest daily representatives first, then distinct age-week representatives, then distinct calendar-month representatives. At least one bucket count must be non-zero. Deletion order is deterministic after newest-first ordering and path tie-breaking.

Retention selection is based on `Ada.Calendar.Time` values and deterministic path ordering for equal timestamps.

## Retention safety model

Retention never receives arbitrary filesystem paths from user-provided globs. The execution path builds a managed candidate set from ordinary files in the configured output directory only.

For `output_naming=exact`, only the exact configured archive name, for example `home.zip`, is managed.

For `output_naming=sequence`, the managed set includes the configured base archive name and six-digit sequence siblings derived from that base, for example `home.zip`, `home-000001.zip`, and `home-000002.zip`.

`Select_Retention_Deletions` also refuses any candidate not explicitly marked as managed, which protects the lower-level retention selector from accidental misuse.

## Scheduling

The `schedule` key says when a job should run. Accepted values are:

- `external`, `manual`, `disabled` or empty: `backup` does not schedule the job
- `interval-hours:N`, where `N > 0`
- `daily-at:HH:MM`, where `HH:MM` is in the `00:00` through `23:59` range

Setting the key alone starts nothing. Register the job with the scheduler of the
system, as the user who should run it:

```sh
backup --job-schedule preview backup.conf
backup --job-schedule install backup.conf
backup --job-schedule status backup.conf
backup --job-schedule remove backup.conf
```

`preview` prints what `install` would register. Run `install` again after changing
`schedule`, moving the program or moving the job file; remove the schedule before
moving the job file. Other changes to the job file need no new installation.
`install` accepts intervals of up to 744 hours.
Add `--json-errors` to get errors as JSON.

| System | What is installed | Missed runs |
| --- | --- | --- |
| Linux | `backup-job-NAME.service` and `.timer` in `~/.config/systemd/user` | Made up at the next start, for daily jobs and intervals of 1, 2, 3, 4, 6, 8, 12 or 24 hours. These run at fixed times of the day. Other intervals run 10 minutes after login and then every N hours. |
| macOS | `backup-job-NAME.plist` in `~/Library/LaunchAgents` | Daily jobs and intervals of 1, 2, 3, 4, 6, 8, 12 or 24 hours run at fixed times of the day. A run missed during sleep starts on wake. One missed while switched off is skipped. Other intervals run at each login, also right after `install`, and then every N hours. |
| Windows | Task `backup-job-NAME` | Made up as soon as possible. |

- Jobs run only while you are logged in. On Linux, `loginctl enable-linger` lifts
  this limit.
- Relative paths in the job file start from the folder where you ran `install`.
  Absolute paths are safer.
- The scheduler does not see variables set in your terminal. Use `password_file`
  rather than `password_env`. `password_prompt=true` is rejected.
- On Linux, read the job reports with `journalctl --user -u 'backup-job-*'`.
- A run that starts while the previous one is active stops with
  `job is already running`.

To use cron or another scheduler instead, set `schedule=external` and let it run:

```sh
backup --run-job backup.conf
```

## Overlapping and interrupted runs

Only one run of a job file is active at a time. Each run locks `JOB_FILE.lock`,
and a second run stops with `job is already running`. The operating system
releases the lock when the process ends, even after a crash or power failure.
The lock file stays in place between runs. Do not delete it while a job runs.

A run also creates `JOB_FILE.running` and removes it when it ends, whether it
succeeded or failed. If the marker exists and the lock is free, the earlier run
was interrupted. The next run then:

- removes temporary files that the interrupted run left beside the output,
  some of which can hold unencrypted content;
- makes the backup as usual;
- adds a `recovery` phase to its report.

Archives get their final name only when complete, so an interrupted run leaves no
partial archive under a managed name. Replacing an existing archive needs room for
both until the new one is complete. An archive finished before the interruption
stays, but it may not have been uploaded or verified.

A dry run takes the lock but leaves recovery to the next real run.

Some network file systems have no locks. There, a leftover marker still stops the
job, because a crash cannot be told from an active run. Check that no run is
active, then delete `JOB_FILE.running`.

Locks cover one job file. Give each job its own `output` name.

## Job execution report

`Backup.Jobs.Execute` returns structured status through `Job_Status` and places a deterministic JSON report in the diagnostic string for runs that reach workflow execution. The report has stable key ordering:

```json
{
  "job": "nightly-home",
  "output": "/backups/home-000001.zip",
  "phases": [
    {"phase": "backup", "status": "ok", "message": "created /backups/home-000001.zip"},
    {"phase": "verify", "status": "ok", "message": "verified"},
    {"phase": "retention", "status": "ok", "message": "deleted 1"}
  ]
}
```

Dry-run jobs use `planned` backup wording, skip post-backup verification, and report retention deletions as planned without deleting files.

## Failure semantics

A malformed or unsupported job file fails before archive creation. Backup failure stops verification and retention. Verification failure stops retention. Retention failure is reported explicitly and is never silently ignored. Encrypted jobs require exactly one password source through `password_file`, `password_env`, or `password_prompt=true`; `password_file` values must identify existing ordinary files.
