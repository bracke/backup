# Proton Drive Remote Backend

## Check an account without the Proton Drive CLI

These experimental commands run entirely in Ada. They can check account and key access, list folders under My Files, create folders, upload, sync, verify and download individual files and move files to Trash. **Live compatibility has not been verified.** Start with a disposable archive and keep a separately verified copy of your backups.

Choose a new file in a private directory outside the backup source. Run one command at a time in a terminal that supports hidden input.

```sh
backup --proton-drive-login --native USERNAME SESSION_FILE
backup --proton-drive-login --check-native SESSION_FILE
backup --proton-drive-login --unlock-native SESSION_FILE
backup --proton-drive-login --list-native SESSION_FILE
```

The first command asks for a new local passphrase twice, then the Proton password and a six-digit authenticator code if required. It supports Proton SRP versions 3 and 4. Hardware-key-only sign-in and interactive verification challenges are unsupported. The username is visible in the command line.

The session file contains account identifiers and access and refresh tokens encrypted with ChaCha20-Poly1305 using a key derived by Argon2id. Keep the local passphrase separate from the Proton password. The file can be saved even if the subsequent My Files check fails. Refresh and logout use an adjacent `.lock` file and check that the encrypted session file has not changed before replacing or removing it. Keep the session in a private, writable directory with advisory lock support. The lock file can remain after the command exits.

The unlock command also prompts for the mailbox password. For single-password accounts use the account password. It checks the primary user and address keys, My Files share, root folder and signed folder lookup key using a restricted OpenPGP v4 profile with legacy Ed25519 and Curve25519 keys. It requires signed passphrases from the same address. Other key types, historical signers and unsupported packet formats can fail even with a correct password. Passwords and decrypted private keys are never written to the session file.

### Unattended jobs without the CLI

Sign in interactively once with `--proton-drive-login --native`. Store the session passphrase and the mailbox password in separate owner-only regular files outside every source tree. Use one line per file, 1 to 1023 bytes, with an optional LF or CRLF. On Unix use a private directory with mode 0700 and file mode 0600. A process with access to all three files can access Drive. Protect them like account credentials.

```sh
export BACKUP_PROTON_SESSION_KEY_FILE="$HOME/.config/backup/session-key"
export BACKUP_PROTON_MAILBOX_PASSWORD_FILE="$HOME/.config/backup/mailbox"
backup --proton-drive-login --unlock-native "$HOME/.config/backup/session"
```

For standard backup commands, put the following in `remote.conf`, adjusting the absolute session path.

```ini
remote=protondrive://my-files/backups/
proton_drive_native_session_file=/home/me/.config/backup/session
resume=true
```

```sh
backup --remote-config remote.conf --upload nightly.zip Documents
backup --remote-config remote.conf --restore-remote restore/nightly.zip
backup --verify restore/nightly.zip
```

Create the restore directory first. For a job use `remote_proton_drive_native_session_file`, `remote_resume=true` and either `upload_after=true` or `sync_after=true`. Pass both credential file variables to the scheduler. Do not mix the native session with provider descriptors or API overrides. Missing credentials stop the operation. Set `BACKUP_PROTON_PARALLEL_READS=2` to fetch pairs of blocks concurrently for verification and non-resuming downloads. Resumable downloads and uploads remain sequential.

The standard workflow maintains `backup-remote-index-v1` for inventory and retention. Use one writer per dedicated folder. Retention moves managed files to Trash. Direct single-file commands and folder sync bypass inventory, so keep them in separate folders.

### Sync a directory

Use a separate existing private state directory on the same filesystem as the local directory. Run the preview first. The remote URL names a folder without a trailing slash.

```sh
mkdir -p -m 700 "$HOME/.local/state/backup-sync"
backup --sync-tree --native "$HOME/.config/backup/session" --remote protondrive://my-files/Documents "$HOME/Documents" "$HOME/.local/state/backup-sync" --two-way --dry-run
```

Remove `--dry-run` to apply changes. Omit `--two-way` for upload only. Add `--watch 300` instead of the preview flag to repeat in the foreground every five minutes. Intervals range from 10 to 86400 seconds. The loop exits on error or conflict. For a background process, adapt the [systemd user service](../share/examples/backup/proton-sync.service), copy it to `~/.config/systemd/user/`, then run `systemctl --user daemon-reload` and `systemctl --user enable --now proton-sync.service`.

Each scan hashes local files and checks Drive revision IDs. On first contact a file present on both sides must match. Two-way sync downloads remote changes only when the local copy is unchanged. Earlier local copies stay in the state directory as plaintext `.previous-*` files. Budget space for them. Sync never propagates deletions. Missing previously paired files and divergent edits produce conflicts. Save both versions, make the two copies identical and rerun. Keep the state directory between runs.

Use nonempty regular files and ordinary folders. Links, special files and unsupported names stop sync. Names containing `.proton-` and the backup inventory are reserved. Preview can read remote file contents and refresh the session.

### Rename, move and recover

```sh
backup --proton-drive-login --move-native SESSION_FILE docs/old.zip docs/new.zip
backup --proton-drive-login --move-native SESSION_FILE docs/new.zip archive/new.zip
backup --proton-drive-login --trash-native SESSION_FILE archive/new.zip
backup --proton-drive-login --untrash-native SESSION_FILE LINK_ID
```

Give paths relative to My Files. The destination parent must exist and the destination name must be free. Save the link ID printed by the Trash command for recovery. Moving files manually can invalidate a backup inventory or sync history.

### Session expiry during a transfer

If the Proton account API rejects a request with HTTP 401, the native client refreshes the session and retries that request once. This includes requests made during listing, downloads, uploads and commit. The client checks the returned account identifiers before using new tokens. When using an existing session for a Drive or quota request, the client tries to save the refreshed credentials before retrying the request. If the save fails, it tries once more at command exit, even if the request failed. It refuses to overwrite a session file changed by another process.

If both saves fail, the client warns that you may need to sign in again. A confirmed transfer still reports its revision and succeeds. A confirmed folder creation or move to Trash also retains its success status. Do not repeat a completed operation just to refresh credentials. Use `--proton-drive-login --check-native SESSION_FILE` to check the session separately. If the transfer failed, its diagnostic is shown alongside the session warning.

Block storage requests use separate tokens. A storage rejection never triggers an account refresh directly. If storage rejects a block read with HTTP 401 or 403, the client requests a fresh token from Drive once. This applies to downloads, remote verification, upload readback and checkpoint recovery or inspection. Before retrying, the client checks the storage host, revision ID, block index and hash. Upload readback also requires the same draft or active state. For an interrupted upload, use the checkpoint recovery instructions below. A timeout or lost commit reply does not trigger an automatic replay of the write.

### Rate limits and temporary server errors

Native read requests retry up to twice after HTTP 429, 502, 503 or 504. This covers account and folder metadata, revision information, upload verification requests and block downloads. The client waits one second before the first retry and two before the second. A single decimal `Retry-After` value up to ten seconds can extend each wait. If the header specifies a longer delay, an HTTP date, an invalid value or multiple values, the command stops so you can retry later.

This policy never replays a write, sign-in, session refresh or logout. A connection error or timeout also stops the request. For interrupted uploads, keep the same ZIP and use the recovery instructions below if you enabled `--remote-resume` on the first attempt.

### Check available storage

```sh
backup --proton-drive-login --quota-native SESSION_FILE
backup --proton-drive-login --quota-native SESSION_FILE nightly.zip
```

The command asks for the local session passphrase and reports used, total and available bytes. On accounts with separate storage allowances it uses the Drive allowance. On shared plans it includes space used by other Proton products. This follows [Proton's storage selection logic](https://github.com/ProtonMail/WebClients/blob/4c954331952a5eb924439cc74922a0f1420bdec1/packages/shared/lib/user/storage.ts).

Add a local archive path to compare its size with available space. This reads the size only and does not upload the archive. A file exactly as large as the reported free space passes. A larger file, an invalid local path, a file outside the native upload size range or unavailable quota data returns a nonzero exit status. This check does not reserve space or verify ZIP contents.

Fresh native uploads and new revisions also check available space when the account response includes valid quota data. An oversized upload stops before creating folders or a draft. If quota data is unavailable, the upload proceeds subject to Proton's own checks. Recovery from an existing checkpoint skips the comparison because uploaded blocks may already count toward usage.

### List a folder or tree

With no folder argument, `--list-native` lists the immediate children of My Files. Supply a folder relative to My Files without a trailing slash. Put `--recursive` before the folder to include its descendants, or omit the folder to walk all of My Files.

```sh
backup --proton-drive-login --list-native SESSION_FILE backups
backup --proton-drive-login --list-native SESSION_FILE --recursive "backups/monthly archives"
backup --proton-drive-login --list-native SESSION_FILE --recursive
```

The client unlocks each folder and checks each name against the address signature and folder lookup hash. It prints one path per line relative to the selected folder, with a trailing slash for folders. It does not download file contents. A recursive listing can make many requests.

Check the exit status before using the output. A later page can fail after earlier entries have been printed. The client stops on repeated folder IDs, unsupported keys or signatures, and paths deeper than 64 folder levels including the My Files root.

Keep this session file separate from the provider descriptor used by `proton_drive_session_file`. The provider's `proton_drive_native_api` setting does not select this account flow.

### Sign out of one native session

```sh
backup --proton-drive-login --logout-native SESSION_FILE
```

This command prompts for the local session passphrase and immediately requests revocation of that session. It does not need your mailbox password or access to My Files. It removes the encrypted session file only after Proton confirms success. Other sessions, archives and upload checkpoints are unaffected.

If the access token has expired, the command tries one refresh and retries revocation once. If logout remains unconfirmed, it keeps the file and attempts to save any rotated credentials. Retry with the same file. If you cannot confirm revocation, check your sessions in Proton account settings. If the command reports that revocation succeeded but local removal failed, inspect the path before removing anything. A different session may now occupy it.

### Local transfer locks and checkpoints

Keep the archive or restore output in a private, writable directory on a filesystem that supports advisory locks. Native uploads and syncs lock `.proton-upload.lock` beside the archive. Restores lock `.proton-part.lock` beside the output. These locks also apply without `--remote-resume` so a fresh transfer cannot run alongside recovery at the same local path. An idle lock file may remain after the command exits. Remote verification and sync previews do not acquire these locks.

Keep the local archive unchanged until the command finishes. Native uploads, syncs and remote comparisons require a regular file on a filesystem that exposes file identity and change metadata. The CLI records these before local ZIP verification or sign-in. It checks them again after sync comparison and before sending blocks, opening drafts, creating parent folders or committing, including retries after session refresh. A replacement can be detected even when its size and modification time match.

The lock coordinates backup commands. Other programs can still change the source between a check and a request. If the archive changes during upload, an incomplete draft may remain. Keep the original ZIP and checkpoint together for recovery.

If a `.proton-upload` or `.proton-restore` checkpoint already exists for the operation, a fresh transfer stops even if there is no partial file. Retry with `--remote-resume` and the original arguments, omitting any backup inputs. To inspect the saved transfer, use `--resume-pinned` with `--dry-run` as shown below. To start independently, choose a different local path.

## Upload without the Proton Drive CLI

Sign in as above. By default the destination folder must already exist. To create missing folders during upload, put `--parents` immediately after the session filename.

```sh
backup --upload --native SESSION_FILE --parents --remote protondrive://my-files/backups/2026/nightly.zip nightly.zip Documents --remote-resume
```

The client validates the full remote path and checks that the archive is readable before creating folders. It verifies each new folder before proceeding. The final path component is always a new file. You cannot combine `--parents` with `--new-revision`. Folders created before a failure remain available for retry.

You can also create the destination folder separately. The folder argument is relative to My Files. By default the final folder must be new. Use the exact option order shown.

```sh
backup --proton-drive-login --mkdir-native SESSION_FILE backups
backup --upload --native SESSION_FILE --remote protondrive://my-files/backups/nightly.zip nightly.zip Documents --remote-resume
```

To create missing folders along a path, put `--parents` after the session file. Quote paths containing spaces.

```sh
backup --proton-drive-login --mkdir-native SESSION_FILE --parents "backups/monthly archives/2026"
```

This checks the entire path before creating folders. Use up to 64 names separated by `/`, without a leading or trailing slash, empty components, `.` or `..`. The client verifies existing folders and reads back each new folder before proceeding. Repeating the command succeeds when the path already exists. A file in the way or a failed verification stops the operation. Earlier folders remain in place, so you can retry the same command after resolving the problem.

With input paths such as `Documents`, the command creates and verifies a new local ZIP before signing in and uploading. It refuses to overwrite a local archive. Omit the inputs to upload an existing archive. Keep the local ZIP and session file outside the source tree. By default, uploads require a new remote filename. Native uploads do not maintain the CLI adapter's remote inventory. Uploads require a nonempty regular file of at most 256 GiB.

For a new file, the writer creates fresh OpenPGP keys, encrypts the name and passphrase, and creates a draft. For every upload it checks the returned content key packet and decrypts each block locally before sending it. Files up to and including 4 GiB keep the original 256 KiB blocks so existing checkpoints remain usable. Larger files use 4 MiB blocks. The larger layout allows up to 65,536 blocks. After signing and committing the manifest, it reads the encrypted blocks back and checks their SHA-256 digests. Allow for the extra download traffic.

### Read the transfer result

Successful native uploads, syncs, restores and comparisons print `Verified revision` followed by the revision ID. Save that ID with the backup record. It identifies the version checked during the command, even if a different client updates the file later. For a historical restore or comparison, the ID is the requested version.

Sync reports whether the archive already matched, a new file was created or a new revision was added. A retry that finishes an interrupted upload reports that it resumed. If the previous commit succeeded and only its reply was lost, the retry confirms the existing revision without adding another. A dry run reports the plan separately.

After a resumable upload, the command prints how many verified blocks it reused and how many it uploaded during this attempt. For example, confirming a previously committed two-block file reports two reused blocks and zero uploaded blocks.

### Sync one local ZIP to My Files

```sh
backup --sync --native SESSION_FILE --parents --remote protondrive://my-files/backups/nightly.zip nightly.zip --remote-resume
```

This one-way command treats the verified local ZIP as authoritative. It creates a missing file and downloads an existing active revision for authenticated byte comparison. Identical bytes leave the revision unchanged, even if the account is full. Different bytes cause a new revision only after the entire remote file passes verification. A concurrent change can cause a conflict. Sync never deletes other files or mirrors a directory.

Use `--parents` to create missing folders. Append input paths after a new local ZIP name to build it first. To retry, repeat the sync command with the same archive and omit the inputs. Keep the ZIP in a writable directory for the adjacent lock file. Include `--remote-resume` from the start to enable the checkpoint recovery described below.

#### Preview a sync

Use an existing ZIP and put `--dry-run` last.

```sh
backup --sync --native SESSION_FILE --parents --remote protondrive://my-files/backups/nightly.zip nightly.zip --dry-run
```

The preview reports whether the archive already matches, a new revision is needed, a new file is needed, or both folders and a file are needed. It verifies the local ZIP and downloads the active remote revision when present. It checks reported quota before proposing a write. Omit `--parents` to treat missing folders as an error.

A preview leaves Drive files and the local ZIP unchanged. It creates no upload lock or checkpoint. Authentication may still refresh the encrypted session file. A pending upload checkpoint blocks preview until recovery. Input paths and `--remote-resume` are unavailable during preview. To apply the plan, repeat the command without `--dry-run`. The client checks Drive again because contents and available space can change.

#### Create only if the destination is missing

A preview that finds no file suggests `--if-missing`. Keep `--parents` if you want to create missing folders.

```sh
backup --sync --native SESSION_FILE --if-missing --parents --remote protondrive://my-files/backups/nightly.zip nightly.zip --remote-resume
```

If another client creates the file after your preview, sync stops even if the contents match. A name conflict while opening the draft also stops the upload. The command never adds a revision to a file it finds at the destination. You can check the same condition with `--dry-run` in place of `--remote-resume`.

For an interrupted transfer, retry with the same ZIP, destination and options. A valid new-file checkpoint allows the client to finish or verify its own upload after a lost reply. A checkpoint for a revision is rejected. Choose either `--if-missing` or `--if-revision ID` for each sync.

#### Protect a reviewed revision

For an existing file, a successful preview prints `Active revision` followed by its ID. To stop if another client changes the file between preview and sync, replace `REVISION_ID` below with that ID.

```sh
backup --sync --native SESSION_FILE --if-revision REVISION_ID --remote protondrive://my-files/backups/nightly.zip nightly.zip --remote-resume
```

A missing file or a different active revision stops the sync before it downloads blocks or opens a draft. The writer also supplies the reviewed revision ID when requesting a new revision. You can combine `--if-revision` with `--dry-run` to recheck a preview. It requires an existing file and cannot be combined with `--parents`.

On retry, keep the same ID and ZIP. The signed checkpoint identifies the original revision. If the server already committed this upload, recovery verifies that revision without creating another one. If another client committed a different revision, review the file again before proceeding.

### Add a revision to an existing file

Use `--new-revision` immediately after the session filename to make a local ZIP the latest version of an existing file. This changes the contents other clients see at that path.

```sh
backup --upload --native SESSION_FILE --new-revision --remote protondrive://my-files/backups/nightly.zip next.zip --remote-resume
```

The client verifies the path and file keys, reuses the file's content key and submits the current revision ID when opening a draft. A missing file, a folder, a competing draft or a conflicting change stops the upload. The command does not create a replacement file or delete a competing draft. Older revisions are subject to Proton's retention policy.

To require a specific active revision, use the ID from an earlier verification or from `--revisions-native`. This still adds a revision if the archive has identical contents. Use `--sync` to skip identical files.

```sh
backup --upload --native SESSION_FILE --new-revision --if-revision REVISION_ID --remote protondrive://my-files/backups/nightly.zip next.zip --remote-resume
```

A different active ID stops a fresh upload before a draft is opened. Keep the ZIP in a writable directory for the adjacent lock file. If an upload checkpoint exists, include `--remote-resume` and repeat the **original** revision ID. The client checks that ID against the signed checkpoint, even if the new revision is already active because the commit reply was lost.

### Resume an interrupted upload

Include `--remote-resume` on the first attempt. On retry, keep the same ZIP, filename, account and destination. Repeat `--parents` or `--new-revision` if you used it originally. Once a checkpoint exists, a missing parent stops recovery because a recreated folder would have a different identity. A revision checkpoint also identifies the file and its original active revision. If another revision has since become active, recovery stops. **Omit the input paths** so the archive is not rebuilt.

```sh
backup --upload --native SESSION_FILE --remote protondrive://my-files/backups/nightly.zip nightly.zip --remote-resume
```

The first attempt hashes the archive and saves a signed, encrypted `nightly.zip.proton-upload` checkpoint after the draft is created. The adjacent `.lock` file prevents concurrent retries and can remain after the process exits. Keep both in a private, writable directory. Recovery requires a filesystem supporting advisory locks and access to the same Drive keys.

The client checks the archive's SHA-256 digest and the destination, then requests the saved revision. It downloads, decrypts and compares the existing blocks with the ZIP before sending the remaining bytes. If the revision is already active, the client verifies it without committing again. After successful verification, the client tries to remove the original checkpoint. Recovery fails if Proton does not expose the draft blocks, the checkpoint is damaged, or the archive or destination changed. An interruption before checkpoint creation can leave a draft without local recovery information. Check My Files before starting a fresh upload.

### Inspect and finish a saved upload

Use `--upload --native` for checkpoints from either an upload or a sync. Supply the original archive and remote URL. The checkpoint identifies whether this is a new file or a revision.

```sh
backup --upload --native SESSION_FILE --resume-pinned --remote protondrive://my-files/backups/nightly.zip nightly.zip --dry-run
```

The preview shows the saved revision ID, whether it is a draft or already committed, and the counts of verified and remaining blocks. It reads the local archive and downloads the remote blocks already accepted by Proton to check their contents. Budget for a full download if the commit succeeded. The preview may refresh the session and acquire the upload lock. It leaves the checkpoint in place and never uploads blocks or commits a draft.

To finish the saved upload, omit `--dry-run`.

```sh
backup --upload --native SESSION_FILE --resume-pinned --remote protondrive://my-files/backups/nightly.zip nightly.zip
```

Both commands require the existing `.proton-upload` checkpoint and stop if it is missing or invalid. They never start a fresh upload or create missing folders. Omit input paths, `--parents`, `--new-revision` and `--remote-resume` when using `--resume-pinned`. If Proton already committed the revision, the command verifies it and attempts to remove the checkpoint without committing again.

**If cleanup fails after verification**, the command still exits successfully, prints the verified revision ID and warns about `.proton-upload`. Save that ID. A changed checkpoint may belong to another transfer. Leave it in place and use the pinned dry run to inspect it before deciding whether to resume. A warning alone is no reason to upload the file again.

### Move a file to Trash

Preview the target using a path relative to My Files. The preview checks the path and file key and prints the active revision ID. It does not download the file or move it.

```sh
backup --proton-drive-login --trash-native SESSION_FILE backups/nightly.zip --dry-run
```

Replace `REVISION_ID` with the ID from the preview or an earlier verified backup. The command stops if the active revision has changed when it checks the file.

```sh
backup --proton-drive-login --trash-native SESSION_FILE --if-revision REVISION_ID backups/nightly.zip
```

**The move affects the whole file, including its revision history.** Drive accepts a file ID for this request, so another writer can still change the file between the check and the move. Pause other writers if that matters. Omitting `--if-revision` moves the file without checking its revision. Both forms reject folders and check the response for that specific file. Neither empties Trash.

## Find and restore an earlier backup

List committed revisions of a file using its path relative to My Files.

```sh
backup --proton-drive-login --revisions-native SESSION_FILE backups/nightly.zip
```

Each tab-separated line gives the revision ID, `active` or `previous`, the creation time in UTC (or `unknown`) and the server-reported size in bytes. Drafts are omitted. The list describes server metadata. The client verifies the signed manifest and file contents during restore or comparison.

Replace `REVISION_ID` below with the ID from the first column. Use a new local filename for restore. These commands leave the active version on Proton Drive unchanged.

```sh
backup --restore-remote --native SESSION_FILE --revision REVISION_ID --remote protondrive://my-files/backups/nightly.zip earlier.zip
backup --verify --native SESSION_FILE --revision REVISION_ID --remote protondrive://my-files/backups/nightly.zip earlier.zip
```

Repeat the same ID when retrying a restore with `--remote-resume`. If the selected revision is unavailable, has an unsupported signer or fails validation, the command stops without switching to another version. Omit `--revision` to use the active revision.

## Verify a remote backup against a local ZIP

```sh
backup --verify --native SESSION_FILE --remote protondrive://my-files/backups/nightly.zip nightly.zip
```

The command checks the local ZIP before prompting for credentials. It then verifies the remote file key and signed manifest, decrypts each authenticated block and compares it with the local file. Success requires an exact match through the end of both files. A mismatch, a corrupt block or a failed request returns a nonzero exit status.

Keep the local archive unchanged during the check. By default, verification reads the active revision selected at the start of the remote check. Allow for a full download even when the first block differs. No restored copy is written. Verification always fetches fresh blocks, leaves restore caches untouched and rejects `--remote-resume`. The native command takes no ZIP password options.

## Download without the Proton Drive CLI

Use the session created above and the exact path under My Files. Quote names containing spaces. Choose a new output file in a private local directory.

```sh
backup --restore-remote --native SESSION_FILE --remote protondrive://my-files/backups/nightly.zip restored.zip
backup --verify restored.zip
```

The download prompts for the session passphrase and mailbox password. It resolves signed names, checks the node's signature on the file key and verifies the selected revision's signed manifest, including thumbnail hashes. Only a per-block token goes to storage. Native downloads accept HTTPS hosts named `storage.proton.me` or ending in `-storage.proton.me`. If storage rejects a token, the downloader fetches a replacement once and checks that the revision, index and signed digest still match. Each encrypted block must match its SHA-256 digest and pass the OpenPGP integrity check. The program writes to an owner-only `.proton-part` file beside the destination and publishes it without replacing an existing file. Before publishing, the client checks that the temporary path still identifies the file it opened and has the expected size. If that path was replaced, the restore stops and leaves the replacement alone. An interrupted process can leave the temporary file containing plaintext. Keep the directory private because path checks and renames are separate operations. Without `--remote-resume`, an existing part file blocks the download.

### Resume a specific download

Append `--remote-resume` after the output path to cache verified ciphertext beside it. Repeat the same command after a failed transfer.

```sh
backup --restore-remote --native SESSION_FILE --remote protondrive://my-files/backups/nightly.zip restored.zip --remote-resume
```

After verifying the signed manifest, the downloader saves a signed, encrypted `restored.zip.proton-restore` checkpoint before reading any blocks. It binds the restore to the account, volume, file, revision and manifest. If another client updates the file, the retry stops and reports the original revision ID. To finish that version, replace `REVISION_ID` below with the reported ID.

```sh
backup --restore-remote --native SESSION_FILE --revision REVISION_ID --remote protondrive://my-files/backups/nightly.zip restored.zip --remote-resume
```

If you no longer have the revision ID, use `--resume-pinned` with the original output path. The first command checks the signed checkpoint, requests the saved revision's manifest and verifies each available cached block. It reports the revision ID, how many blocks can be reused and how many still need downloading. The second command completes the restore, even if a newer revision has become active.

```sh
backup --restore-remote --native SESSION_FILE --resume-pinned --remote protondrive://my-files/backups/nightly.zip restored.zip --dry-run
backup --restore-remote --native SESSION_FILE --resume-pinned --remote protondrive://my-files/backups/nightly.zip restored.zip
```

The preview requires account access. It can refresh the session and acquire the restore lock. It makes no storage requests, creates no plaintext output and leaves the checkpoint and cache intact. A damaged cached block counts as missing. Both commands require a valid checkpoint and an available, matching remote revision. They stop if either check fails. Use `--resume-pinned` on its own without `--revision` or `--remote-resume`.

To download the latest version instead, choose a new output path. Use a new path also if the checkpoint is unreadable or damaged. A successful restore removes its checkpoint. The command warns if cleanup fails. Older downloads with only cached blocks have no saved revision ID. Use `--revision` on their first retry to select a known version.

Each cached block must pass the current signed hash and OpenPGP checks before reuse. This saves network traffic but requires space for both the encrypted blocks and the output. The downloader reports whether it resumed from a saved checkpoint and how many blocks it reused and downloaded. A first restore with `--remote-resume` can reuse cached blocks even without a checkpoint. After success it checks the identity and metadata of each verified cache file before removing it. If a file changed or cleanup failed, the command reports how many cache files it left in place. It skips unrelated or damaged files without overwriting them. Stale `.proton-block-*` files from changed revisions may be removed manually when the download is no longer running.

Every native restore takes an exclusive lock on the adjacent `.proton-part.lock` file. Keep the output in a private, writable directory on a filesystem that supports advisory locks. The lock file can remain after the command exits. If a previous attempt left a `.proton-part` file, the retry tries numbered names from `.proton-part.1` through `.proton-part.32`. It never uses the contents of a previous plaintext file. After a successful restore, check for leftover part files that may contain plaintext. Remove only files you recognize after all transfers have stopped.

This mode supports a single file in the user's own My Files tree, up to 64 path components. The reader accepts uncompressed binary OpenPGP literal packets inside AES-256 SEIPD v1 blocks of up to 4 MiB of file data each, with up to 65,536 total manifest entries. It rejects unsupported formats, missing signatures and other signers. Archives split by the CLI adapter require that adapter for reassembly. A valid Drive signature does not establish that the ZIP itself is usable. Check the downloaded archive with `--verify`.

## Back up to your own Proton Drive

Install the [official Proton Drive CLI](https://proton.me/download/drive/cli/index.html) and put the `proton-drive` executable on PATH. The adapter targets CLI 0.9.0. Run the following as the same OS user who will run the backups.

```sh
backup --proton-drive-login
backup --upload --remote protondrive://my-files/backups/ nightly.zip Documents
backup --restore-remote --remote protondrive://my-files/backups/nightly.zip restored.zip
backup --verify restored.zip
```

Sign in through the browser and complete Proton's two-factor and key-unlock prompts. The [official CLI and SDK](https://github.com/ProtonDriveApps/sdk/tree/main/cli) handle authentication, session refresh, account keys, encrypted names, file encryption and signature processing. The Ada program never receives the account password, MFA code, or private keys. The CLI defaults to the OS secret store (Linux libsecret, macOS Keychain, Windows Credential Manager). Scheduled tasks need access to that store. Use `proton-drive auth logout` to end the session.

The reserved `my-files` root selects the CLI account when neither session setting is supplied. Both `protondrive://` and `proton-drive://` are accepted. Omit all provider settings in this mode. A trailing slash keeps the local basename. An explicit remote filename lets you restore to a differently named local file. Use a dedicated backup folder and one writer per folder. Backup maintains `backup-remote-index-v1` there and does not merge concurrent inventory updates.

A remote config for large archives can contain

```conf
remote=protondrive://my-files/backups/
resume=true
retry_count=3
```

Pass the file with `--remote-config FILE`. Backup creates missing parent folders, uploads ordinary files as new revisions on conflict, and compares SHA-256 after downloading the result. Retention moves managed archives to trash. The adapter retries recognized rate limits, timeouts, resets and temporary service errors with exponential delays up to 32 seconds. Proton's CLI manages its own network timeouts.

With `resume=true`, archives larger than 32 MiB use a **folder** named after the archive. Backup writes `backup-upload-v1`, uploads 32 MiB parts named by the source SHA-256 and part number, then publishes `backup-parts-v1` with the digest and count. Rerun the same upload with the same bytes to reuse completed parts. Restore detects this layout automatically and checks part sizes and the assembled SHA-256 before replacing the local file. Use a fresh name when changing between ordinary files and multipart folders. Reusing a folder for changed content can leave old parts there. Restore downloads the folder into private temporary storage, so allow space for its contents and the assembled archive. A multipart folder requires backup for reassembly.

## Verification

The offline gate runs a loopback provider, native authentication and listing fixtures, and a local stand-in for the official CLI. The live gate defaults to the signed-in CLI account for My Files. To test the native client, set the two credential variables above and export `BACKUP_PROTON_DRIVE_COMPAT_NATIVE_SESSION_FILE` with the encrypted session path. Use a disposable folder. It creates a test ZIP, uploads it and the folder inventory, restores the ZIP, compares all bytes and verifies the restored archive. The remote test files remain in the specified folder.

```sh
BACKUP_PROTON_DRIVE_COMPAT_REMOTE=protondrive://my-files/backup-test/ tools/bin/check_proton_drive_compatibility
```

## Existing descriptor-based providers

The following settings and limitations apply to the Ada provider contract. A configured session file continues to select that contract, even for a share named `my-files`.

`backup` recognizes `protondrive://` remotes through an Ada SDK layer for the Proton Drive integration contract. This backend is provider-gated by default: it parses configuration, validates the required SDK wiring, derives metadata authentication material with the local CryptoLib library, and performs upload/download/list/delete/event calls only when the session descriptor declares explicit Proton Drive operation endpoint templates. A descriptor may opt into the Ada native endpoint surface with `proton_drive_native_api=true`; that mode derives endpoint templates from the official API base and requires stronger node/content key material before it is accepted. Descriptors may declare `proton_drive_descriptor_version=1` and native mode may declare `proton_drive_sdk_generation=ada-compat-v1` and must declare `proton_drive_wire_contract=proton-drive-sdk-compat-v1`; unsupported descriptor, SDK, or wire-contract generations fail closed. Without either explicit endpoints or native opt-in it remains fail-closed.

ProtonDriveApps/sdk PR #23 documents the upstream Proton Drive SDK as MIT licensed and currently providing TypeScript, C#, Kotlin, and Swift implementations. Proton documents the SDK as focused on first-party clients, allowed for personal non-commercial projects, not ready for commercial or production third-party use, and subject to interface and cryptographic-model changes. The SDK README also states that it does not include authentication/login flows, session management, or a user address provider. Backup therefore must not make raw Proton Drive API calls that bypass the SDK encryption and metadata model.

### Provider URL form

```sh
protondrive://SHARE_ID/backups/
protondrive://SHARE_ID/backups/nightly.zip
```

The first component is the Proton Drive share id. The remaining path is the backup-managed namespace or object name.

### Provider configuration

```conf
remote=protondrive://SHARE_ID/backups/
proton_drive_app_version=external-drive-backup@0.1.0-alpha
proton_drive_session_file=/secure/path/proton-session.json
proton_drive_user_address=user@example.com
# Optional, defaults to the official Proton Drive host used by the Ada SDK layer:
proton_drive_api_base=https://drive.proton.me
```

`proton_drive_app_version` must follow ProtonDriveApps/sdk PR #23's published `x-pm-appversion` shape: `external-drive-{name}@{semver}-{channel}+{suffix}`, where `+{suffix}` is optional and channel is `stable`, `beta`, or `alpha`; for example `external-drive-backup@0.1.0-alpha` or `external-drive-photo_backup@1.2.3-stable+abc123f`. The session file is a local provider descriptor. The current Ada SDK layer reads `uid`, `access_token`, optional `refresh_token`, `user_address`, `address_id`, `address_key_id`, `address_key_material`, optional `address_key_fingerprint`, `metadata_key_id`, `metadata_hmac_key`, optional `node_key_material`, optional `content_key_material`, and optional `content_hmac_key` from this JSON file. Key fields may instead be stored as `encrypted_address_key_material`, `encrypted_metadata_hmac_key`, `encrypted_node_key_material`, `encrypted_content_key_material`, and `encrypted_content_hmac_key`; backup unlocks those with `proton_drive_key_unlock_passphrase`, `proton_drive_key_unlock_salt`, and `proton_drive_key_unlock_rounds` using CryptoLib BCrypt-PBKDF plus ChaCha20-Poly1305 and fails closed when the unlock tag does not verify. Native API mode requires the node/content fields; provider-template mode keeps them optional for compatibility with external Proton-compatible providers. `proton_drive_user_address` must match the descriptor when `user_address` is present, and the descriptor must include address/key ids so crypto work binds metadata to the correct Proton address key. Backup can call explicit provider-declared refresh/login/session endpoints through `Refresh_Session`, `Start_Login`, `Complete_MFA`, and `Bootstrap_Session`, and `Login_And_Save_Session` runs that configured login/MFA/bootstrap flow and rewrites the local descriptor with the returned tokens while preserving endpoint and key fields. The `backup --proton-drive-login SESSION_FILE USER_ADDRESS USERNAME PASSWORD_PROOF [MFA_CODE] [SESSION_LABEL] [APP_VERSION] [API_BASE]` helper exposes this flow for users. This remains provider-gated because the upstream SDK does not provide a standalone login/session manager or user address provider. Native API mode does not derive first-party auth endpoints; `--proton-drive-login` requires explicit auth-provider endpoint templates or a provider operation base. Direct first-party auth is unsupported and fails closed. The descriptor may also include `proton_drive_operation_base_url` or per-operation templates such as `proton_drive_session_bootstrap_url`: `proton_drive_upload_url`, `proton_drive_download_url`, `proton_drive_delete_url`, `proton_drive_list_url`, `proton_drive_events_url`, `proton_drive_refresh_url`, `proton_drive_create_folder_url`, `proton_drive_conflict_url`, `proton_drive_list_continue_url`, `proton_drive_events_continue_url`, `proton_drive_trash_url`, `proton_drive_revision_url`, `proton_drive_upload_start_url`, `proton_drive_upload_chunk_url`, `proton_drive_upload_finish_url`, and `proton_drive_resume_upload_url`. Templates may use `{share_id}`, `{parent_path}`, `{remote_name}`, `{remote_path}`, `{upload_id}`, `{part_number}`, and `{after}`. A descriptor can advertise opt-in compatibility checks with `proton_drive_live_check=true` or `proton_drive_live_check_url=...`; release tests do not contact Proton unless such external credentials/endpoints are supplied.

The Ada SDK layer uses `CryptoLib.Hashes.SHA256` to derive an address-key fingerprint from `uid`, `address_id`, `address_key_id`, and `address_key_material`. When `address_key_fingerprint` is present, it must match the derived value. It also derives node/content key fingerprints when the descriptor supplies `node_key_material`, `content_key_material`, and `content_hmac_key`; native mode fails closed without them. Metadata is wrapped as a deterministic `Metadata_Envelope` for provider compatibility. `Encrypted_Metadata_Envelope` now emits `backup-proton-metadata-v2` envelopes sealed with CryptoLib ChaCha20-Poly1305 over the canonical metadata and metadata authentication tag, and `Open_Encrypted_Metadata_Envelope` verifies and opens those envelopes. This still uses descriptor-provided or descriptor-unlocked key material. `Supports_First_Party_Key_Unlock` intentionally returns false and `First_Party_Key_Unlock_Status` reports the upstream limitation until Proton publishes a standalone account key provider surface for third-party clients. Upload payloads with content key material are wrapped through `Streaming_Content_Block` as `PROTON-STREAM-BLOCK-V1` envelopes: each block gets a derived nonce, deterministic keystream encryption, hex ciphertext, and an HMAC over the encrypted block metadata and ciphertext. `Open_Streaming_Content_Block` verifies and decrypts those envelopes on download. Older provider envelopes still use deterministic content-block HMAC metadata (`Content_Block_Tag`) and `Tagged_Content_Block` so provider/native endpoints can reject mismatched block ordering or payload corruption before accepting data. Downloads that include either a `PROTON-STREAM-BLOCK-V1` envelope or a `PROTON-BLOCK-TAG:` prefix are verified before the archive is written. Files above `proton_drive_large_upload_threshold` require chunk endpoints; `Plan_Upload` and `Requires_Chunked_Upload` expose that bounded-memory decision and backup fails closed instead of reading a large archive into memory as one payload. It uses `CryptoLib.Macs.HMAC_SHA256` to derive deterministic authentication tags for canonical metadata packets from the provider-supplied `metadata_hmac_key`. These fields are provider input until full Proton-compatible key unlocking is implemented.

### Expired provider sessions

Drive operations follow the [proton-drive-sync refresh flow](https://github.com/DamianB-BitFlipper/proton-drive-sync/blob/main/src/auth.ts). On HTTP 401, backup can refresh the session and retry the original request once. HTTP 403, a second 401, and authentication calls never trigger a refresh. This uses backup's provider protocol. The sync daemon, its keychain, and its login flow remain separate.

To enable recovery, supply a `refresh_token` and either `proton_drive_refresh_url` or `proton_drive_operation_base_url` in the session descriptor. Backup posts a form-encoded `refresh_token` to the explicit URL or to `/auth/refresh` under the operation base. Return the same `uid`, a new `access_token`, and the rotated `refresh_token` if issued. Omitting the refresh token keeps the previous one. An example response is

```json
{"uid":"account-1","access_token":"new-access","refresh_token":"new-refresh"}
```

Keep the descriptor in a private, writable directory as a regular file. Backup reserves a sibling file ending in `.refresh`, saves the token pair with owner-only permissions, then atomically replaces the descriptor before retrying. Other operations reuse the saved credentials. A concurrent refresh, changed identity, or failed save stops recovery. If a crash leaves a `.refresh` file, treat it as sensitive and check for an active writer before recovering the session.

### Provider capabilities

The Ada package `Proton_Drive` now provides client configuration, session loading, optional token refresh through a provider endpoint, user-address/key provider resolution, descriptor schema validation, encrypted descriptor key-material unlocking, auth/session capability validation including provider-only `Supports_Native_Auth_Flow`, descriptor login updates through `Login_And_Save_Session`, CryptoLib-backed crypto context loading, canonical metadata authentication, ChaCha20-Poly1305 encrypted metadata envelopes, content-block authentication tags and envelopes, validation, node metadata, event cursor, provider-backed or explicit native upload/download/list/delete/event operation contracts with required response-field validation through `Wire_Response_Valid`, folder/conflict/resume/trash/revision/event-replay capability detection plus callable `Create_Folder`, `Resolve_Conflict`, `Trash_Node`, `Latest_Revision`, and `Resume_Upload` operations, pagination/continuation hooks, live compatibility gate integration, and chunked large-upload contracts through `proton_drive_upload_start_url`, `proton_drive_upload_chunk_url`, and `proton_drive_upload_finish_url` or native API mode. `backup` routes `protondrive://` upload, verification download, restore download, and delete through this SDK layer. Missing key material returns typed `SDK_Crypto_Unavailable` failures. Missing operation endpoints return typed `SDK_Operations_Unavailable` failures.

### Provider release checks

`tools/bin/check_all` verifies that the Proton Drive transport, Ada SDK layer, configuration keys, documentation, native API opt-in, descriptor schema validation, encrypted key-material unlock checks, explicit wire contract, live-check hooks, folder/conflict/resume hooks, encrypted metadata envelopes, content-block tags, bounded-memory large-upload behavior, large-upload surface, and fail-closed tests remain present. `tools/bin/check_proton_drive_compatibility` provides the opt-in live gate; set `BACKUP_PROTON_DRIVE_COMPAT_REMOTE`, `BACKUP_PROTON_DRIVE_COMPAT_SESSION_FILE`, and `BACKUP_PROTON_DRIVE_COMPAT_USER_ADDRESS` for a real provider/account, or `BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE=1` for the offline fixture in strict CI. Release checks verify the provider-gated operation surface. Live descriptor tests require a provider session and its configured endpoints.

### Provider protocol

The Ada provider contract is intentionally explicit. PR #23's C# SDK surface names `FilesApiClient`, `FoldersApiClient`, `LinksApiClient`, `TrashApiClient`, block upload preparation/verification DTOs including `BlockUploadPreparationRequest`, revision DTOs, upload/download controllers, and interop error conversion; the Ada native/provider endpoint layer should keep request and response contracts aligned with those surfaces as they stabilize.

The Ada provider contract is intentionally explicit. Auth providers implement login/MFA/bootstrap/refresh endpoints used by `Start_Login`, `Complete_MFA`, `Bootstrap_Session`, `Login_And_Save_Session`, and `Refresh_Session`; Drive providers implement upload/download/delete/list/events plus optional `Create_Folder`, `Resolve_Conflict`, `Trash_Node`, `Latest_Revision`, and `Resume_Upload`. Uploads use `Plan_Upload` for bounded-memory chunking, `Streaming_Content_Block` for encrypted per-block envelopes where content keys are present, and `Tagged_Content_Block` for compatibility fallback authentication. Metadata uses `Encrypted_Metadata_Envelope` so a future Proton-compatible encryption implementation can replace the current deterministic provider envelope without changing backup call sites.
