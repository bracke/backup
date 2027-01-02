# Changelog

Notable changes to backup. The format follows
[Keep a Changelog](https://keepachangelog.com/1.1.0/) and versions follow
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Nothing has been released yet; every commit so far is `0.1.0-dev`. This file
lists what the program offers and the changes since December 2026. Earlier
changes are in `git log`.

## [Unreleased]

### Added

- ZIP archives with stored, Deflate, bzip2, LZMA and Zstandard content, ZIP64,
  ignore rules and manifests. Archives can be listed, verified and extracted with
  filters and a choice of how to treat existing files.
- Encrypted archives with `--encrypt` (AES-256-GCM).
- Archive transfer to local folders, HTTP, SSH/SFTP, S3-compatible storage, Google
  Drive, pCloud and Proton Drive. The cloud providers have been tested only
  against local stand-ins.
- Experimental native Proton Drive support, including folder sync and sharing.
- A catalog of archives and their files that can be searched.
- Job files with retention policies, upload, sync and verification.
- `--job-schedule` runs a job on its `schedule=` setting through systemd, launchd
  or Windows Task Scheduler.
- `--incremental-delta` stores only what changed since an earlier archive. Jobs
  choose the parent and start new chains themselves.
- `--exclude PATTERN`, and `exclude=` in jobs, leaves files out of a new archive.
  Until now `--exclude` was accepted there but had no effect.
- `--dedup` stores files with equal content once. Deltas also reuse content that a
  parent archive holds under another name.
- With `--dedup`, large files are also compared block by block. A small change to a
  large file, or an insertion in the middle, no longer stores the whole file again.
- Help and common error messages in German and Danish.
- Hard links are restored as hard links, and blocks of zeros as holes.
- `backup_desktop`, a window for Proton Drive sync, and `backup_tray`, a Windows
  notification area icon. They replace the Python and PowerShell examples.
- Completion for Bash, Fish, Zsh and PowerShell, and a man page.
- Installed copies and release packages include the licence and this changelog in
  `share/doc/backup`.

### Changed

- Archives are written, verified and restored in small pieces, so memory no longer
  limits their size.
- A job that crashed no longer blocks later runs. The next run removes its
  temporary files.
- An archive gets its final name only once it is complete.

### Fixed

- `--list` without `--list-json` prints its report again.
- `--dedup` works for backups with tens of thousands of files, where writing the
  archive failed.
- Scanning folders with many files, and planning incrementals for them, is much
  faster.
- Files over 4 GiB can be stored and read back in every compression format.
- Restored files get their original modification time in every time zone.
- File permissions are stored as they are, not only as 0644 or 0755.
- Errors are shown in full from every folder, not only from the source tree.
- AES-encrypted ZIP archives made by 7-Zip can be verified and extracted.
- LZMA entries no longer claim an end marker that they do not have.
- Temporary files with unencrypted content can be read only by their owner, while
  encrypted archives are made, verified, restored, cataloged or used as a parent.
- A private file is not readable by others while it is being restored.
- Compressing a member never overwrites a file that is beside the archive.
- `interval-hours:24` can be scheduled on Linux, and long intervals also run on a
  Mac that is often switched off. `--job-schedule` accepts `--json-errors`.
- Proton Drive sync on Windows also runs on battery power.
- A crash while saving a Proton session or sync state no longer blocks later saves.
- Extra data after a Deflate stream is always rejected.
- Bash completes values after `--option=`.
