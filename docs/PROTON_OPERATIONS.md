# Proton Drive operations

Native access is **experimental**. Live compatibility remains unverified. These examples use the `backup` executable directly. No Proton Drive CLI is required. Running `backup --proton-drive-login` alone selects the [external browser login](PROTON_DRIVE.md#back-up-to-your-own-proton-drive). The [descriptor provider](PROTON_DRIVE.md#existing-descriptor-based-providers) has separate settings.

Use [all command signatures](CLI_SURFACE.md#command-modes) or `backup --help-advanced` for argument order. The [backend guide](PROTON_DRIVE.md) covers individual commands, trust checks and transfer formats.

## First backup and restore

Run each line separately in a POSIX shell and stop on failure. Replace the username and choose an existing disposable ZIP, an unused remote name and a new local restore path. Keep the original. Use a fresh private directory outside the backup source.

```sh
umask 077
mkdir -p "$HOME/.config/backup"
session="$HOME/.config/backup/trial.session"
url=protondrive://my-files/trial/sample.zip
backup --proton-drive-login --native me@example.com "$session"
backup --proton-drive-login --check-native "$session"
backup --proton-drive-login --unlock-native "$session"
backup --verify sample.zip
backup --proton-drive-login --quota-native "$session" sample.zip
backup --sync --native "$session" --parents --remote "$url" sample.zip --dry-run
```

Enter credentials at the prompts. Keep the local session passphrase for subsequent commands. If the preview proposes creation, guard against a concurrent writer with `--if-missing`. Check the committed revision and compare the restored bytes.

```sh
backup --sync --native "$session" --if-missing --parents --remote "$url" sample.zip --remote-resume
backup --proton-drive-login --revisions-native "$session" trial/sample.zip
backup --verify --native "$session" --remote "$url" sample.zip
backup --restore-remote --native "$session" --remote "$url" restored.zip --remote-resume
backup --verify restored.zip
cmp sample.zip restored.zip
```

A successful `cmp` is silent. For recurring inventory and retention use a separate [configured folder](PROTON_DRIVE.md#native-remote-configuration) with a trailing slash. Direct commands here bypass the inventory.

## Optional runtime dependencies

Install only the features you need. Hardware-key login uses libfido2. Checking a trusted key transparency snapshot uses libsodium. Linux desktop credential retrieval uses secret-tool and an unlocked Secret Service.

* Debian 12 provides [libfido2-1](https://packages.debian.org/bookworm/libfido2-1), [libsodium23](https://packages.debian.org/bookworm/libsodium23) and [libsecret-tools](https://packages.debian.org/bookworm/libsecret-tools). Run `sudo apt install libfido2-1 libsodium23 libsecret-tools`. The loader checks for `libfido2.so.1` and `libsodium.so.26` or `.23` in `/usr/lib`, its x86_64-linux-gnu and aarch64-linux-gnu subdirectories and `/usr/lib64`.
* On macOS run `brew install libfido2 libsodium` using the [libfido2](https://formulae.brew.sh/formula/libfido2) and [libsodium](https://formulae.brew.sh/formula/libsodium) formulae. Check for `libfido2.1.dylib` and `libsodium.dylib` in `/opt/homebrew/lib` or `/usr/local/lib`.
* On Windows arrange trusted system deployment of the matching architecture's `fido2.dll` and `libsodium.dll` through your administrator. The loader restricts lookup to System32. Placing DLLs beside the executable has no effect.

For a real account test see [interactive sign-in and interoperability](TESTING.md#interactive-proton-sign-in-and-interoperability). A successful password login alone does not test the security key or snapshot check.

## Settings and defaults

Set these variables in the process running the command. Check the actual service environment separately. The setup wizard does not copy every shell setting.

| Environment variable | Default | Accepted values and dependencies |
| --- | --- | --- |
| `BACKUP_PROTON_SESSION_KEY_FILE` | Unset | Local session passphrase file. For unattended transfers also supply the mailbox file. |
| `BACKUP_PROTON_MAILBOX_PASSWORD_FILE` | Unset | Mailbox password file. Use separate owner-only files with one line of 1–1023 bytes each, optionally ending in LF or CRLF. |
| `BACKUP_PROTON_KEYRING_ACCOUNT` | Unset | Nonempty [keyring account](PROTON_DRIVE.md#desktop-keyrings). Unset both file variables first. |
| `BACKUP_PROTON_PARALLEL_READS` | 1 | 1–8 read workers. More workers use more memory. |
| `BACKUP_PROTON_PARALLEL_WRITES` | 1 | 1–8 write workers, independent of reads. |
| `BACKUP_PROTON_KIB_PER_SECOND` | 0 | 0 disables pacing. 1–2097151 limits aggregate storage traffic per process. |
| `BACKUP_PROTON_WATCH_LIMIT` | 512 | 0–65536 local directory watches. Zero uses timed scans. |
| `BACKUP_PROTON_KT_EPOCH` | Unset | Positive decimal epoch, 1–9 digits without a leading zero. Supply both snapshot variables together. |
| `BACKUP_PROTON_KT_TREE_HASH` | Unset | 64 hexadecimal digits from the same [independently trusted snapshot](PROTON_DRIVE.md#detecting-older-key-lists). |

## Choosing compatible options

| Operation | How to combine options |
| --- | --- |
| New ZIP upload | Use `--parents` for missing ancestors. For an existing target use `--new-revision` with an optional `--if-revision ID`. |
| Single ZIP sync | Use an existing ZIP for `--dry-run`. Choose at most one guard, `--if-missing` or `--if-revision ID`. Use `--parents` only for creation or unguarded sync. |
| Restore or verify | Omit `--revision ID` for the active version. A pinned restore takes the revision from its checkpoint. |
| Interrupted upload or restore | Start with `--remote-resume` at the end. On recovery use `--resume-pinned` after the session and the same paths. Append `--dry-run` to inspect first. |
| Tree direction | Upload only by default. `--propagate-deletes`, `--prefer-remote`, `--keep-both` and `--ask-conflicts` require `--two-way`. |
| Tree conflicts | Default reports conflicts. Choose one resolution policy including `--prefer-local`. Interactive decisions require a single terminal pass. Preview never prompts for decisions. |
| Tree scanning | `--skip-special` forces a full local scan and excludes `--detect-renames` and `--propagate-deletes`. Keep `--sync-ignore FILE` outside the tree, at most 1 MiB. |
| Tree scheduling | Default runs once. Finish with either `--dry-run` or `--watch SECONDS` (10–86400). `--queue-offline` enables resume. `--notify` uses desktop notifications. |
| Shared sync | Choose one of `--dry-run`, `--if-missing` or `--if-revision ID`. Put transfer options before signer and contributor pins. |
| Public link | Use `viewer` or `editor` and `never` or a future Unix timestamp. Choose one of `--password` and `--clear-password`. Clearing requires `--update LINK_ID`. |

## Folder policies and monitoring

Use the session from the first example. Choose a populated local directory and an existing remote folder. Keep the private state directory outside the local tree on the same filesystem. Review each alternative independently. Deletion propagation can remove files on either side. Check mounts and preserve independent copies first.

```sh
local_dir="$HOME/Documents"
state="$HOME/.local/state/backup-sync"
folder=protondrive://my-files/Documents
mkdir -p -m 700 "$state"
backup --sync-tree --native "$session" --remote "$folder" "$local_dir" "$state" --skip-special --prefer-local --dry-run
backup --sync-tree --native "$session" --remote "$folder" "$local_dir" "$state" --two-way --detect-renames --propagate-deletes --keep-both --dry-run
backup --sync-tree --native "$session" --remote "$folder" "$local_dir" "$state" --two-way --prefer-remote --remote-resume --dry-run
backup --sync-tree --native "$session" --remote "$folder" "$local_dir" "$state" --two-way --ask-conflicts --dry-run
```

Remove the final preview flag to apply the selected policy. For a foreground upload loop, create the [ignore file](PROTON_DRIVE.md#sync-a-directory) first. The following command **writes to Drive**. Use a second terminal with the same state path for controls.

```sh
backup --sync-tree --native "$session" --remote "$folder" "$local_dir" "$state" --sync-ignore "$HOME/.config/backup/ignore" --queue-offline --notify --watch 300
```

```sh
state="$HOME/.local/state/backup-sync"
backup --sync-status "$state"
backup --sync-pause "$state"
backup --sync-dashboard "$state"
backup --sync-resume "$state"
```

Quit the dashboard with Q. Check the worker after resuming and restart it if it exited. Keep the same state directory for queued work and conflict detection.

## Shared folders and direct files

Replace uppercase IDs and HEX with verified values. Use [key lookup and verification](PROTON_DRIVE.md#find-and-verify-a-sharing-key) to check the full fingerprint independently. These are separate actions. Inviting grants access, acceptance joins a share and declining rejects a pending invitation.

```sh
backup --proton-drive-login --invite-native "$session" SHARE_ID viewer --recipient reader@example.com --fingerprint HEX
backup --proton-drive-login --accept-native "$session" SHARE_ID INVITATION_ID --signer owner@example.com --fingerprint HEX
backup --proton-drive-login --decline-native "$session" SHARE_ID INVITATION_ID
```

For multiple signers use the creator's certificate followed by up to 16 distinct contributor certificates. Supply the same pins on each retry. Use a folder share for the first four commands. The last command requires a directly shared file. Choose either upload or guarded sync to create a given file. Preview shared sync separately without `--remote-resume`.

```sh
backup --proton-drive-login --list-share-native "$session" SHARE_ID --signer owner@example.com owner.asc --contributor writer@example.com writer.asc
backup --proton-drive-login --list-share-native "$session" SHARE_ID --signer owner@example.com --fingerprint HEX --contributor writer@example.com writer.asc
backup --proton-drive-login --restore-share-native "$session" SHARE_ID docs/a.zip copy.zip --remote-resume --signer owner@example.com owner.asc --contributor writer@example.com writer.asc
backup --proton-drive-login --upload-share-native "$session" SHARE_ID docs/b.zip sample.zip --remote-resume --signer owner@example.com owner.asc --contributor writer@example.com writer.asc
backup --proton-drive-login --sync-share-native "$session" SHARE_ID docs/b.zip sample.zip --if-missing --remote-resume --signer owner@example.com owner.asc --contributor writer@example.com writer.asc
backup --proton-drive-login --restore-shared-file-native "$session" FILE_SHARE_ID direct.zip --remote-resume --signer owner@example.com owner.asc --contributor writer@example.com writer.asc
```

List [existing access](PROTON_DRIVE.md#manage-existing-access) before making changes. Each line below takes effect immediately. Clearing a link password and setting expiry to `never` allows anyone with the full URL to read indefinitely until revocation. Keep link output private.

```sh
backup --proton-drive-login --share-access-native "$session" SHARE_ID members MEMBER_ID viewer
backup --proton-drive-login --share-access-native "$session" SHARE_ID invitations INVITATION_ID resend
backup --proton-drive-login --share-access-native "$session" SHARE_ID external-invitations INVITATION_ID revoke
backup --proton-drive-login --public-link-native "$session" SHARE_ID viewer never --update LINK_ID --clear-password
backup --proton-drive-login --share-access-native "$session" SHARE_ID links LINK_ID revoke
```

**Permanent deletion is irreversible.** A Trash ID comes from My Files Trash. Check the ID and name against the intended item and verify another copy first. To recover the item use the [untrash command](PROTON_DRIVE.md#rename-move-and-recover) instead.

```sh
backup --proton-drive-login --list-trash-names-native "$session"
backup --proton-drive-login --delete-trash-native "$session" TRASH_LINK_ID --permanent
```

## Service lifecycle

Configure [unattended credentials](PROTON_DRIVE.md#unattended-jobs-without-the-cli) first. Stop any foreground worker for this tree. Choose the preview for your target and repeat those choices in setup. Only previews and setup accept `--advanced`. The basic wizard selects upload only with offline queueing. The generated interval is 300 seconds.

```sh
backup --sync-service preview --advanced
backup --sync-service preview-macos --advanced
backup --sync-service preview-windows --advanced
backup --sync-service setup --advanced
backup --sync-service status
```

macOS starts on installation. On Linux and Windows use `backup --sync-service start` for an immediate run. Use `backup --sync-service restart` after a change and `backup --sync-service enable` to re-enable automatic startup. See [desktop controls](PROTON_DRIVE.md#desktop-controls) for the graphical workflow.

### Removal and credential cleanup

Check status and confirm the installed job belongs to this tree. Stop the worker and disable automatic starts. Check for any other workers using the same credentials.

```sh
backup --sync-service stop
backup --sync-service disable
```

There is no uninstall verb. Remove only the reviewed service definition for your platform. If a command fails, check registration and running processes before continuing.

**Linux with systemd**

```sh
rm -i "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/backup-proton-sync.service"
systemctl --user daemon-reload
```

**macOS**

```sh
launchctl bootout "gui/$(id -u)/local.backup.proton-sync"
rm -i "$HOME/Library/LaunchAgents/local.backup.proton-sync.plist"
```

**Windows PowerShell**

```powershell
Unregister-ScheduledTask -TaskName 'Backup Proton Sync' -Confirm
Remove-Item -LiteralPath "$env:LOCALAPPDATA\backup\proton-sync.xml" -Confirm
```

If retiring the account session, run `backup --proton-drive-login --logout-native "$session"` while credentials remain available. Confirm revocation and session removal. If it fails, [retry with the same session](PROTON_DRIVE.md#sign-out-of-one-native-session). Preserve the state directory, checkpoints and previous files until recovery is complete.

Remove only credentials dedicated to this session. With files, inspect the paths before running `rm -i "$BACKUP_PROTON_SESSION_KEY_FILE" "$BACKUP_PROTON_MAILBOX_PASSWORD_FILE"`. For the example account `me`, remove each of the services `backup-proton-session` and `backup-proton-mailbox` as follows.

* Linux uses `secret-tool clear account me service backup-proton-session` and `secret-tool clear account me service backup-proton-mailbox`.
* macOS uses `security delete-generic-password -a me -s backup-proton-session` and `security delete-generic-password -a me -s backup-proton-mailbox`.
* Windows uses Credential Manager. Remove the generic credentials `backup-proton-session/me` and `backup-proton-mailbox/me`.

Unset the corresponding environment variables in the shell and scheduler.

## Exit status and recovery

The CLI returns **0** for success and **1** for failure, including invalid arguments. Check `$?` immediately in a POSIX shell or `$LASTEXITCODE` in PowerShell. A successful preview describes a plan. A failed operation may already have changed local or remote data. Inspect the destination before retrying.

| Symptom or SDK message | Next action |
| --- | --- |
| Invalid configuration or missing provider | Check the selected flow. Use `--native` for direct access. Keep provider URL overrides out of native remote configuration. |
| Crypto or encrypted operations unavailable | Check the optional runtime required by the requested feature, then run `--check-native` and `--unlock-native`. For descriptor providers check [capabilities](PROTON_DRIVE.md#provider-capabilities). |
| Authentication, MFA or unlock failure | Confirm the session path, local passphrase and mailbox password. Check system time for authenticator codes. Follow [session expiry recovery](PROTON_DRIVE.md#session-expiry-during-a-transfer). |
| Cannot reach Proton Drive | Check connectivity. A queued one-shot run still fails. Retry with the same state. A queued watch retries deferred work at the next interval. |
| HTTP request failed or request was rate limited | Follow the [retry guidance](PROTON_DRIVE.md#rate-limits-and-temporary-server-errors). Re-list the target before repeating a write after a lost response. |
| Node was not found | List the parent folder or share and verify the account, path, share ID and Trash status. |
| Local file differs from the verified Proton Drive content | Preserve both copies. List revisions, restore the intended revision to a fresh path and compare again. |
| Interrupted or stale checkpoint | Inspect the [saved upload](PROTON_DRIVE.md#inspect-and-finish-a-saved-upload) or [pinned download](PROTON_DRIVE.md#resume-a-specific-download) with `--dry-run`. Check paths, source bytes and revision before resuming. |
| Tree conflict or paused worker | Inspect `--sync-status`, save both versions and preview the resolution. Resume the same state directory. |
| Unbound history or changed sync identity | Stop watchers and confirm the account, volume and folder. Preserve the old state. For a new baseline, use a fresh private state directory and [preview without deletions](PROTON_DRIVE.md#sync-a-directory). |
| Signature, fingerprint or transparency failure | Stop. Independently confirm the creator, contributor certificates and trusted snapshot before retrying. |
