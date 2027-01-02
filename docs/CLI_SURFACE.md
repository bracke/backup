# CLI Surface Contract

This file is generated from `tools/cli_surface.conf` by `tools/bin/generate_cli_surface`.
Do not edit it directly.

See [Proton Drive operations](PROTON_OPERATIONS.md) for worked examples, option combinations and recovery.

## Command Modes

| Mode | Selector | Positionals | Notes |
| --- | --- | --- | --- |
| `create` | `default` | `OUT.zip INPUT...` | creates a local archive; may combine with --catalog FILE for post-run indexing |
| `list` | `--list ARCHIVE.zip` | `none` | lists an existing archive; --list-json emits machine-readable output |
| `verify` | `--verify ARCHIVE.zip` | `none` | verifies an existing archive; may combine with --catalog FILE to update trust state |
| `extract` | `--extract ARCHIVE.zip` | `none` | requires --output-dir DIR and restore options only |
| `remote-upload` | `--upload --remote URL` | `OUT.zip INPUT...` | creates a local archive and uploads it after creation |
| `remote-sync` | `--sync --remote URL` | `OUT.zip INPUT...` | creates a local archive and reconciles managed remote objects |
| `remote-restore` | `--restore-remote --remote URL` | `LOCAL.zip` | downloads a remote archive to a local path |
| `catalog` | `--catalog FILE plus catalog command` | `none` | requires exactly one catalog command and no one-shot backup options |
| `job` | `--run-job FILE or --create-job FILE` | `none` | job management commands are mutually exclusive with one-shot backup options |
| `job-schedule` | `--job-schedule COMMAND JOB_FILE` | `none` | previews, installs, shows or removes a systemd user timer, macOS launch agent or Windows task for the schedule in a job file |
| `pcloud-oauth` | `--pcloud-oauth-url CLIENT_ID REDIRECT_URI` | `none` | prints a pCloud OAuth authorization URL and exits |
| `pcloud-token` | `--pcloud-oauth-token CLIENT_ID CLIENT_SECRET CODE REDIRECT_URI [API_BASE]` | `none` | exchanges a pCloud OAuth authorization code, prints token JSON and config hints, and exits |
| `proton-drive-login` | `--proton-drive-login [SESSION_FILE USER_ADDRESS USERNAME PASSWORD_PROOF [MFA_CODE] [SESSION_LABEL] [APP_VERSION] [API_BASE]]` | `none` | opens Proton browser login with no arguments or updates a configured provider session |
| `proton-drive-native` | `--proton-drive-login --native USERNAME SESSION_FILE` | `none` | signs in using native SRP and saves an encrypted session and checks My Files access |
| `proton-drive-check` | `--proton-drive-login --check-native SESSION_FILE` | `none` | checks My Files access and refreshes the saved native session when needed |
| `proton-drive-quota` | `--proton-drive-login --quota-native SESSION_FILE` | `[ARCHIVE.zip]` | reports available storage and optionally checks the local archive size |
| `proton-drive-logout` | `--proton-drive-login --logout-native SESSION_FILE` | `none` | revokes the saved native session and removes its file after confirmation |
| `proton-drive-unlock` | `--proton-drive-login --unlock-native SESSION_FILE` | `none` | checks account, address, share and root keys using a mailbox password |
| `proton-drive-list` | `--proton-drive-login --list-native SESSION_FILE` | `[--recursive] [FOLDER]` | lists verified names under My Files or a selected folder |
| `proton-drive-history` | `--proton-drive-login --revisions-native SESSION_FILE PATH` | `none` | lists committed revision IDs, state, time and size for a file under My Files |
| `proton-drive-download` | `--restore-remote --native SESSION_FILE [--revision ID] --remote protondrive://my-files/PATH` | `OUTPUT [--remote-resume]` | downloads a verified file to a new local path without the Proton Drive CLI |
| `proton-drive-resume-pinned` | `--restore-remote --native SESSION_FILE --resume-pinned --remote protondrive://my-files/PATH` | `OUTPUT [--dry-run]` | resumes the saved revision or checks its cached blocks without downloading file contents |
| `proton-drive-verify` | `--verify --native SESSION_FILE [--revision ID] --remote protondrive://my-files/PATH` | `ARCHIVE.zip` | verifies the local ZIP and compares its bytes with the selected Proton Drive revision |
| `proton-drive-recover-upload` | `--upload --native SESSION_FILE --resume-pinned --remote protondrive://my-files/PATH` | `ARCHIVE.zip [--dry-run]` | resumes an upload checkpoint or inspects accepted blocks without writing to Drive |
| `proton-drive-upload` | `--upload --native SESSION_FILE [--parents] --remote protondrive://my-files/PATH` | `ARCHIVE.zip [INPUT...] [--remote-resume]` | uploads an existing archive or creates and verifies a new ZIP from input paths |
| `proton-drive-sync` | `--sync --native SESSION_FILE [--parents] --remote protondrive://my-files/PATH` | `ARCHIVE.zip [INPUT...] [--remote-resume]` | creates one file or adds a revision only when the verified ZIP differs |
| `proton-drive-sync-preview` | `--sync --native SESSION_FILE [--parents] --remote protondrive://my-files/PATH` | `ARCHIVE.zip --dry-run` | checks a local ZIP and previews sync without changing Drive files |
| `proton-drive-sync-missing` | `--sync --native SESSION_FILE --if-missing [--parents] --remote protondrive://my-files/PATH` | `ARCHIVE.zip [INPUT...] [--remote-resume]` | syncs only to a new file and stops on a name conflict |
| `proton-drive-sync-guard` | `--sync --native SESSION_FILE --if-revision ID --remote protondrive://my-files/PATH` | `ARCHIVE.zip [INPUT...] [--remote-resume]` | syncs only if the expected revision is active |
| `proton-drive-service` | `--sync-service COMMAND` | `[--advanced]` | preview or manage a systemd user unit, macOS launch agent or Windows task |
| `proton-drive-pause` | `--sync-pause STATE_DIR` | `none` | pauses native tree sync |
| `proton-drive-resume` | `--sync-resume STATE_DIR` | `none` | continues paused native tree sync |
| `proton-drive-dashboard` | `--sync-dashboard STATE_DIR` | `none` | shows the latest sync result with terminal refresh |
| `proton-drive-status` | `--sync-status STATE_DIR` | `none` | prints the last recorded Proton tree sync result |
| `proton-drive-tree` | `--sync-tree --native SESSION_FILE --remote protondrive://my-files/FOLDER` | `LOCAL_DIR STATE_DIR [--two-way] [--detect-renames] [--propagate-deletes] [--skip-special] [--prefer-local / --prefer-remote / --keep-both / --ask-conflicts] [--remote-resume] [--sync-ignore FILE] [--queue-offline] [--notify] [--dry-run / --watch SECONDS]` | incremental folder sync with conflict detection |
| `proton-drive-revision` | `--upload --native SESSION_FILE --new-revision [--if-revision ID] --remote protondrive://my-files/PATH` | `ARCHIVE.zip [INPUT...] [--remote-resume]` | adds a revision to an existing file and stops on a conflict |
| `proton-drive-folder` | `--proton-drive-login --mkdir-native SESSION_FILE [--parents] PATH` | `none` | creates a folder or ensures a complete folder path under My Files |
| `proton-drive-move-folder` | `--proton-drive-login --move-folder-native SESSION_FILE SOURCE DEST` | `none` | renames or moves a folder under My Files |
| `proton-drive-move` | `--proton-drive-login --move-native SESSION_FILE SOURCE DEST` | `none` | renames or moves a file under My Files |
| `proton-drive-lookup-key` | `--proton-drive-login --lookup-key-native SESSION_FILE EMAIL` | `[--fingerprint HEX OUTPUT.asc]` | lists Proton address keys or saves a verified match to a new file |
| `proton-drive-check-key` | `--proton-drive-login --check-key-native EMAIL PUBLIC_KEY.asc` | `none` | checks a pinned certificate offline and prints the primary fingerprint |
| `proton-drive-create-share` | `--proton-drive-login --create-share-native SESSION_FILE PATH` | `none` | creates a share for a file or folder in My Files |
| `proton-drive-invite-external` | `--proton-drive-login --invite-external-native SESSION_FILE SHARE_ID ROLE EMAIL` | `none` | invites an external viewer or editor |
| `proton-drive-public-link` | `--proton-drive-login --public-link-native SESSION_FILE SHARE_ID ROLE EXPIRY` | `[--update LINK_ID] [--password / --clear-password]` | creates or updates a public link |
| `proton-drive-invite` | `--proton-drive-login --invite-native SESSION_FILE SHARE_ID ROLE --recipient EMAIL PUBLIC_KEY.asc` | `none` | invites a Proton viewer or editor to an existing share |
| `proton-drive-accept` | `--proton-drive-login --accept-native SESSION_FILE SHARE_ID INVITATION_ID --signer EMAIL PUBLIC_KEY.asc` | `none` | verifies an invitation and accepts membership |
| `proton-drive-inbox` | `--proton-drive-login --inbox-native SESSION_FILE` | `none` | lists pending file and folder invitations |
| `proton-drive-decline` | `--proton-drive-login --decline-native SESSION_FILE SHARE_ID INVITATION_ID` | `none` | declines a pending invitation |
| `proton-drive-share-access` | `--proton-drive-login --share-access-native SESSION_FILE SHARE_ID GROUP` | `[ID ACTION]` | manages members, invitations and existing public links |
| `proton-drive-parts` | `--proton-drive-login --restore-parts-native SESSION_FILE REMOTE_FOLDER OUTPUT` | `none` | reassembles and verifies a CLI multipart archive without the Proton CLI |
| `proton-drive-shared-file` | `--proton-drive-login --restore-shared-file-native SESSION_FILE SHARE_ID OUTPUT` | `[--remote-resume] [--signer EMAIL PUBLIC_KEY.asc] [--contributor EMAIL KEY.asc]...` | downloads a directly shared file |
| `proton-drive-shares` | `--proton-drive-login --shares-native SESSION_FILE` | `none` | lists share and volume IDs |
| `proton-drive-list-share` | `--proton-drive-login --list-share-native SESSION_FILE SHARE_ID` | `[FOLDER] [--signer EMAIL PUBLIC_KEY.asc] [--contributor EMAIL KEY.asc]...` | lists a verified folder share |
| `proton-drive-sync-share` | `--proton-drive-login --sync-share-native SESSION_FILE SHARE_ID PATH INPUT` | `--dry-run / --if-missing / --if-revision ID [--remote-resume] [--signer EMAIL PUBLIC_KEY.asc] [--contributor EMAIL KEY.asc]...` | previews or guards a shared file update |
| `proton-drive-upload-share` | `--proton-drive-login --upload-share-native SESSION_FILE SHARE_ID PATH INPUT` | `[--remote-resume] [--signer EMAIL PUBLIC_KEY.asc] [--contributor EMAIL KEY.asc]...` | creates a file in a verified folder share |
| `proton-drive-restore-share` | `--proton-drive-login --restore-share-native SESSION_FILE SHARE_ID PATH OUTPUT` | `[--remote-resume] [--signer EMAIL PUBLIC_KEY.asc] [--contributor EMAIL KEY.asc]...` | downloads a file from a verified folder share |
| `proton-drive-list-trash-names` | `--proton-drive-login --list-trash-names-native SESSION_FILE` | `none` | lists My Files Trash link IDs with verified names when available |
| `proton-drive-list-trash` | `--proton-drive-login --list-trash-native SESSION_FILE` | `none` | lists My Files Trash link IDs |
| `proton-drive-delete-trash` | `--proton-drive-login --delete-trash-native SESSION_FILE LINK_ID --permanent` | `none` | permanently deletes a confirmed Trash item |
| `proton-drive-untrash` | `--proton-drive-login --untrash-native SESSION_FILE LINK_ID` | `none` | recovers an item from Trash |
| `proton-drive-trash` | `--proton-drive-login --trash-native SESSION_FILE [--if-revision ID] PATH [--dry-run]` | `none` | previews or moves a file under My Files to Trash |
| `pcloud-clean-temp` | `--pcloud-clean-temp --remote URL` | `none` | deletes stale backup-managed pCloud temporary upload objects and exits |
| `pcloud-check` | `--pcloud-check --remote URL` | `none` | checks pCloud auth, account region, quota metadata, and configured namespace |

## Conflict Groups

| Group | Rule | Members | Diagnostic |
| --- | --- | --- | --- |
| `catalog-command` | `exactly-one` | `--index --query --list-archives --list-contents --verify-catalog` | choose exactly one catalog command |
| `job-command` | `at-most-one` | `--run-job --create-job` | choose only one job management command |
| `remote-direction` | `restore-exclusive` | `--upload --sync --restore-remote` | remote restore cannot be combined with upload or sync |
| `restore-conflict-policy` | `at-most-one` | `--skip-existing --overwrite --rename-existing` | choose only one restore conflict policy |

## Options

| Option | Value kind | Values | Description |
| --- | --- | --- | --- |
| `--help` | `none` |  | Show help |
| `--help-advanced` | `none` |  | Show advanced help |
| `--version` | `none` |  | Show version |
| `--manifest` | `none` |  | Write manifest |
| `--deterministic` | `none` |  | Use deterministic metadata |
| `--dry-run` | `none` |  | Plan without writing archive |
| `--list` | `file` |  | List archive contents |
| `--list-json` | `none` |  | Emit JSON listing |
| `--verify` | `file` |  | Verify archive |
| `--extract` | `file` |  | Extract archive |
| `--output-dir` | `file` |  | Restore output directory |
| `--only` | `text` |  | Restore only path |
| `--exclude` | `text` |  | Exclude a path, or ignore pattern when creating |
| `--skip-existing` | `none` |  | Leave existing files |
| `--overwrite` | `none` |  | Overwrite existing regular files |
| `--rename-existing` | `none` |  | Rename existing files |
| `--compression` | `enum` | `auto store deflate bzip2 lzma zstd` | Compression mode |
| `--symlinks` | `enum` | `skip store-link follow` | Symlink handling |
| `--ignore` | `file` |  | Ignore file |
| `--prefix` | `text` |  | Archive prefix |
| `--max-file-size` | `text` |  | Maximum file size |
| `--max-total-size` | `text` |  | Maximum total size |
| `--encrypt` | `none` |  | Encrypt output |
| `--password-file` | `file` |  | Password file |
| `--password-env` | `env` |  | Password environment variable |
| `--password-prompt` | `none` |  | Prompt for password |
| `--cipher` | `enum` | `aes256-gcm` | Encryption cipher |
| `--catalog` | `file` |  | Catalog file |
| `--index` | `file` |  | Catalog index file |
| `--query` | `text` |  | Catalog query |
| `--list-archives` | `none` |  | List catalog archives |
| `--list-contents` | `none` |  | List catalog contents |
| `--verify-catalog` | `none` |  | Verify catalog index |
| `--remote` | `text` |  | Remote URL |
| `--remote-config` | `file` |  | Remote config file |
| `--upload` | `none` |  | Upload archive |
| `--sync` | `none` |  | Sync remote namespace |
| `--restore-remote` | `none` |  | Download remote archive |
| `--remote-require-encrypted` | `none` |  | Require encrypted remote archives |
| `--remote-resume` | `none` |  | Resume remote transfer |
| `--create-job` | `file` |  | Write job file |
| `--run-job` | `file` |  | Run job file |
| `--job-schedule` | `enum` | `preview install status remove` | Manage the schedule of a job file |
| `--job` | `file` |  | Run job file |
| `--retention-policy` | `enum` | `count: daily: weekly: monthly: tiered:` | Retention policy |
| `--incremental-from` | `file` |  | Incremental base archive |
| `--incremental-from-manifest` | `file` |  | Incremental base manifest |
| `--incremental-delta` | `none` |  | Store only changes since the base archive |
| `--dedup` | `none` |  | Store files with equal content once |
| `--json-errors` | `none` |  | Emit JSON errors |
| `--pcloud-oauth-url` | `text` |  | Print pCloud OAuth authorization URL |
| `--pcloud-oauth-token` | `text` |  | Exchange pCloud OAuth code for token JSON and config hints |
| `--proton-drive-login` | `text` |  | Sign in with the official Proton Drive CLI or update a provider session |
| `--pcloud-clean-temp` | `none` |  | Delete stale pCloud temporary upload objects |
| `--pcloud-check` | `none` |  | Check pCloud token, region, quota, and namespace |
