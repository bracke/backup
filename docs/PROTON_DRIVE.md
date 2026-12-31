# Proton Drive Remote Backend

Start with the [Proton operations guide](PROTON_OPERATIONS.md) for a first backup and restore, installation, settings, compatible options, troubleshooting and service removal. The [command reference](CLI_SURFACE.md#command-modes) lists the argument order for each mode.

## Check an account without the Proton Drive CLI

These experimental commands run entirely in Ada. They can check account and key access, list folders under My Files, create folders, upload, sync, verify and download individual files and move files to Trash. **Live compatibility has not been verified.** Start with a disposable archive and keep a separately verified copy of your backups.

Choose a new file in a private directory outside the backup source. Run one command at a time in a terminal that supports hidden input.

```sh
backup --proton-drive-login --native USERNAME SESSION_FILE
backup --proton-drive-login --check-native SESSION_FILE
backup --proton-drive-login --unlock-native SESSION_FILE
backup --proton-drive-login --list-native SESSION_FILE
```

The first command asks for a new local passphrase twice, then the Proton password and a six-digit authenticator code if required. It supports Proton SRP versions 3 and 4. If Proton requests human verification, the client offers email or SMS when available. Enter an email address or a phone number beginning with `+` and the country code. This requests a real message. Enter its numeric code to retry that login step once. The session file does not store the verification destination or code. If CAPTCHA is the only method and Proton supplies a verification URL on `https://verify.proton.me/`, open it and complete the challenge. The terminal accepts a verification token once with echo disabled. A browser flow that only returns the token to an embedded parent window cannot complete this manual handoff.

Hardware-key-only accounts can use an attached FIDO2 key through the optional system libfido2 library. Touch the key when prompted. A device requesting a PIN gets one PIN attempt. The client accepts only the Proton relying parties `proton.me` and `account.proton.me`. If both factors are enabled, it uses the authenticator code. The username is visible in the command line.

The session file contains account identifiers, access and refresh tokens and any saved key list history. It is encrypted with ChaCha20-Poly1305 using a key derived by Argon2id. Keep the local passphrase separate from the Proton password. The file can be saved even if the subsequent My Files check fails. Refresh, pinned key lookups and logout use an adjacent `.lock` file and check that the encrypted session file has not changed before replacing or removing it. Keep the session in a private, writable directory with advisory lock support. The lock file can remain after the command exits.

The unlock command also prompts for the mailbox password. For single-password accounts use the account password. It checks the primary user and address keys, My Files share, root folder and signed folder lookup key using a restricted OpenPGP profile. It supports v4 legacy Ed25519 and Curve25519 keys and v6 Ed25519 and X25519 keys. Both support AES-256 private key protection in CFB, GCM, OCB and EAX modes with iterated salted SHA-256 or SHA-512 string-to-key derivation. GCM, OCB and EAX also support Argon2id. For v6 keys the client verifies the direct key signature, any user ID certifications and the encryption subkey binding.

To limit resource use when opening a private key, the client accepts up to 256 MiB of Argon2id memory, 8 passes and 16 lanes per packet. Memory multiplied by passes must not exceed 1 GiB. If a key exceeds these limits the client rejects it without reducing its parameters. These limits apply to OpenPGP keys only.

It requires signed passphrases from the same address. For reads, the client can try active secondary user and address keys. This fallback applies to lists of at most eight user keys and 32 address keys respectively. Each user key needs its matching salt and must unlock with the mailbox password. The client only combines address keys whose tokens a single unlocked user key can decrypt and verify. Within the selected address, different active keys can decrypt the share and verify passphrases, names, folder lookup keys and revision manifests. Each supplied block signature must verify with the key that verified its revision manifest. The share decryption key signs local restore checkpoints. After rotation, a restore can resume if the previous signing key remains active on the same local address and its token verifies under the same user key. Pinning a share creator does not authorize that creator to sign local checkpoints. A pinned creator must sign the share passphrase and root node. Writes require the primary user key and an active primary address key. An older active key on that address can decrypt the share while the primary address key signs new content. When resuming an upload after address key rotation, the client verifies the checkpoint with active keys on that address. It uses the original signing key for the remaining blocks and manifest so the signatures stay consistent. If that key is inactive or its token fails verification, recovery stops and keeps the checkpoint. For iterated and salted SHA-256 or SHA-512 S2K, the private key reader accepts AES-128, AES-192 and AES-256 CFB protection. New keys continue to use AES-256. Inactive keys, signatures from other addresses and unsupported packet formats can fail even with a correct password. Passwords and decrypted private keys are never written to the session file.

### Unattended jobs without the CLI

Sign in interactively once with `--proton-drive-login --native`. Store the session passphrase and the mailbox password in separate owner-only regular files outside every source tree. Use one line per file, 1 to 1023 bytes, with an optional LF or CRLF. On Unix use a private directory with mode 0700 and file mode 0600. A process with access to all three files can access Drive. Protect them like account credentials.

```sh
export BACKUP_PROTON_SESSION_KEY_FILE="$HOME/.config/backup/session-key"
export BACKUP_PROTON_MAILBOX_PASSWORD_FILE="$HOME/.config/backup/mailbox"
backup --proton-drive-login --unlock-native "$HOME/.config/backup/session"
```

### Desktop keyrings

As an alternative to credential files, unset both file variables and set `BACKUP_PROTON_KEYRING_ACCOUNT` to a nonempty account label. Store the local passphrase under service `backup-proton-session` and the mailbox password under `backup-proton-mailbox`, both with that account label. Existing sessions can read these entries without a Proton CLI installation.

On Linux use Secret Service with `/usr/bin/secret-tool`. The following commands prompt for the two secrets.

```sh
export BACKUP_PROTON_KEYRING_ACCOUNT=me
secret-tool store --label="Backup session" account me service backup-proton-session
secret-tool store --label="Backup mailbox" account me service backup-proton-mailbox
```

On macOS create two generic password entries in the login keychain with the same account and service names. Lookup uses `/usr/bin/security`. On Windows, add two generic credentials in Credential Manager. For account `me`, use targets `backup-proton-session/me` and `backup-proton-mailbox/me`. Store the passphrases as the corresponding passwords. The scheduler needs access to the unlocked keyring. Missing helpers, unresolved entries and mixing keyring and file settings cause an error.

### Native remote configuration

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

Create the restore directory first. For a job use `remote_proton_drive_native_session_file`, `remote_resume=true` and either `upload_after=true` or `sync_after=true`. Pass both credential file variables or the keyring account to the scheduler. Do not mix the native session with provider descriptors or API overrides. Missing credentials stop the operation.

Set `BACKUP_PROTON_PARALLEL_READS` and `BACKUP_PROTON_PARALLEL_WRITES` independently from 1 to 8. Both default to 1. Resumable uploads verify already accepted blocks at their original offsets and resend gaps. Reservations, verification and manifest assembly stay ordered. Each additional worker needs memory for a stack and block buffers. Set `BACKUP_PROTON_KIB_PER_SECOND` to a whole number from 1 to 2097151 to pace aggregate storage traffic per process. Zero disables pacing.

The standard workflow maintains `backup-remote-index-v1` for inventory and retention. Use one writer per dedicated folder. Retention moves managed files to Trash. Direct single-file commands and folder sync bypass inventory, so keep them in separate folders.

### Sync a directory

The first applied scan binds history to the signed-in user, volume, My Files root and selected folder ID. Keep the `.pending.identity` file with the rest of the state. Reusing the session filename for a different account or recreating a bound folder under the same name stops sync. If the original folder is missing, check the account and restore the original folder before retrying.

For older unbound history or an intentional account or folder change, stop watchers, preserve the old state and create a fresh private state directory. Preview both sides without deletion propagation, reconcile differences, then apply once to establish a new baseline. A preview alone does not write the binding.

The state directory can contain plaintext recovery files. Interrupted downloads are set aside as `.incoming.retained` before retrying. Repeated recovery copies with the same name receive numbered suffixes such as `.1`. Verify the restored files before removing any copies.

Use a separate existing private state directory on the same filesystem as the local directory. Run the preview first. The remote URL names a folder without a trailing slash.

```sh
mkdir -p -m 700 "$HOME/.local/state/backup-sync"
backup --sync-tree --native "$HOME/.config/backup/session" --remote protondrive://my-files/Documents "$HOME/Documents" "$HOME/.local/state/backup-sync" --two-way --dry-run
```

Remove `--dry-run` to apply changes. Omit `--two-way` for upload only. Add `--watch 300` instead of the preview flag to repeat in the foreground every five minutes. Intervals range from 10 to 86400 seconds. The loop exits on error or conflict unless `--queue-offline` defers a connection failure. For a background process on Linux, use the service setup below.

Use `--remote-resume` for signed upload and download checkpoints during tree sync. Leave upload sidecars beside source files and keep the state directory for partial downloads. A changed source, path or revision can invalidate a checkpoint. Review the conflict before retrying.

`--queue-offline` enables resume and records a pending scan when a connection failure interrupts listing or a transfer. A single run exits with a failure status. With `--watch`, the next interval retries. The private state directory stores a per-tree scan marker plus a queue of upload, download and verification fingerprints after both sides have been listed. On reconnect, matching entries run first. If a transfer failed after a complete listing, the client can save up to 2 MiB of listing data encrypted using the session passphrase, Argon2id and ChaCha20-Poly1305. The encrypted data is bound to the local tree, session path and remote folder. After a restart, the client checks the volume and event cursor before reusing this listing. Changed events, an incomplete listing, an unreadable cache or missing session credentials force a new listing. When space permits, the encrypted listing also stores local directory entries and digests. The client checks local file metadata after restart and rehashes files that could be transferred. It checks revision guards on each transfer. The queue contains no plaintext paths or credentials and never replays deletions. Other failures and conflicts still stop the pass. Run `backup --sync-status STATE_DIR` to see the last recorded result. Use `--notify` for desktop notifications via notify-send or macOS osascript.

Use `--sync-ignore FILE` with an ordinary file outside the local tree, up to 1 MiB. The same backup ignore patterns apply to relative paths on both sides. For example, the following skips a directory and excludes temporary files except one.

```text
cache/
*.tmp
!keep.tmp
```

Excluded directories prune their descendants. Invalid rules stop the pass. With active filters, sync skips whole-folder moves and empty-folder removal. Preview filter changes before propagating deletions.

The watcher checks native notifications once per second. By default it watches up to 512 local directories. Set `BACKUP_PROTON_WATCH_LIMIT` to an integer from 0 to 65536 to adjust the cap. Zero selects timer-based local scans. Choose a value below the available operating system handle limit. Directories without a native watch are checked on the next scan. During waits longer than 30 seconds it also checks the Drive volume event cursor every 30 seconds. An unchanged cursor on the same volume allows the watcher to reuse the previous listing in memory for up to nine passes. The watcher follows up to 64 event pages and collects up to 16,384 changes. It combines overlapping paths before refreshing up to 256 known subtrees, including both sides of moves. All subtree requests must succeed. After uploading a file or creating a folder the watcher refreshes its parent on the next pass, even if the event cursor has not advanced. For a change directly under the sync root it lists the immediate children and scans new folders. It reuses existing descendants only if their top-level folder names and IDs still match. A missing or replaced folder, creation of the sync root itself, larger batches, unknown or root event parents, refresh requests, repeated page cursors and polling failures force a new listing. Rename detection, deletion propagation and conflict preferences always use fresh listings.

Incremental passes reuse directory entries when the filesystem identity and change metadata match. Each known child is checked again. A previously paired file can skip hashing only if its identity, metadata, saved digest and remote revision still match. Changes to ignore rules invalidate the local index. Periodic full scans enumerate and hash the tree again. A filesystem that reports coarse or delayed change times may delay detection until that full scan.

### Background service and dashboard

Sign in once, set the credential environment variables and create a private state directory. Use an installed executable at a stable path. Run the interactive preview first.

```sh
backup --sync-service preview
backup --sync-service setup
backup --sync-service start
backup --sync-service status
backup --sync-dashboard "$HOME/.local/state/backup-sync"
```

The wizard asks for the session, local folder, state folder, remote folder and sync direction. The default is upload only with offline queueing enabled. Add `--advanced` after `preview`, `preview-macos`, `preview-windows` or `setup` to choose offline queueing, rename detection, deletion propagation, resumable transfers, notifications, an ignore file and conflict handling. Use the same options for preview and setup. Deletion propagation, `keep-both` and `prefer-remote` require two-way sync. On Linux, setup installs and enables `backup-proton-sync.service` in the systemd user directory. It refuses to overwrite an existing unit. It records file paths or the keyring account in the unit and never asks for a password. Use `stop`, `restart`, `disable` or `enable` with `--sync-service` to control it. The [manual unit example](../share/examples/backup/proton-sync.service) is an alternative. The dashboard refreshes every two seconds in a terminal. During a transfer it shows processed blocks, bytes and average KiB/s, including reused bytes. Press P to pause or continue, R to refresh or Q to quit. Redirected output prints one snapshot.

You can also use `backup --sync-pause STATE_DIR` and `backup --sync-resume STATE_DIR`. The pause request persists in the state directory. A watcher waits at the next file or block boundary while holding the sync lock. A single pass stops at a file boundary and can be rerun after resuming. Pausing does not cancel requests already in flight.

On macOS, setup installs and loads `~/Library/LaunchAgents/local.backup.proton-sync.plist`. Loading the agent starts sync. On Windows, set the credential variables for the user account before setup. Setup registers the interactive logon task `Backup Proton Sync`. Run `--sync-service start` to launch it immediately. Use `preview-macos` or `preview-windows` to inspect the generated configuration. Windows preview reads USERDOMAIN and USERNAME. No platform setup overwrites an existing configuration file.

For manual macOS installation, adapt the paths and keyring account in the [launch agent](../share/examples/backup/proton-sync.plist) and place it in `~/Library/LaunchAgents` before your next login. For Windows, set the keyring account or both credential paths as user environment variables, create the private state directory and review the [scheduled task example](../share/examples/backup/proton-sync.ps1) before running it once as the session owner. Both examples start two-way sync at login. Test the command manually first.

### Desktop controls

These optional controllers display the last recorded result and let you pause or resume an existing watcher. Use the same state directory as the watcher. Exiting a controller leaves sync running. The last result alone cannot confirm that a watcher is still running.

On Linux, the [GTK dashboard](../share/examples/backup/proton-desktop.py) requires Python 3, PyGObject and GTK 3. The tray menu also needs the Ayatana AppIndicator 3 bindings and a compatible desktop panel. Without them the window still works. Run this from the source directory.

```sh
/usr/bin/python3 share/examples/backup/proton-desktop.py --program "$PWD/bin/backup" "$HOME/.local/state/backup-sync"
```

On macOS and Windows the same script opens a settings window using Python 3 with Tk. Run it separately from the menu-bar or tray controller. Linux users can select this window with `--tk`. On Windows use a private state folder with access restricted to your account. The settings file inherits the folder's permissions.

```sh
python3 share/examples/backup/proton-desktop.py --program "$PWD/bin/backup" "$HOME/.local/state/backup-sync"
```

```powershell
py -3 .\share\examples\backup\proton-desktop.py --program "C:\Tools\backup.exe" "$env:LOCALAPPDATA\backup\sync-state"
```

Both windows configure single sync runs. Select an existing encrypted session, a local directory, a folder relative to My Files and optionally an ignore file. Choose a direction and conflict policy. Configure the keyring or both credential files in the launch environment. **Save settings** stores paths and options in `sync-desktop.json` in the private state directory. It leaves the background service configuration unchanged.

For persistent setup, choose **Preview service** and review the generated systemd unit, launch agent or scheduled task. **Install service** checks the preview again and asks for confirmation. The service checks every five minutes and uses the paths, direction, ignore file, options and conflict policy shown in the window. Select **Queue offline** to enable queueing. Before allowing deletion propagation, check that the source folder will be mounted when the service starts. Service setup refuses unsupported options and existing configurations. macOS starts syncing on installation. On Linux and Windows run `backup --sync-service start` to start immediately.

Choose **Preview** to check both sides. A successful preview enables **Sync once** until an option changes. The confirmation runs the comparison again. Check the local mount before enabling deletion propagation. Leave the dashboard open until the run finishes. Avoid running a second watcher against the same state directory.

On macOS, compile the [menu-bar controller](../share/examples/backup/proton-menu.swift) with the Swift compiler and run it in the interactive desktop session.

```sh
swiftc share/examples/backup/proton-menu.swift -o proton-menu
./proton-menu "$PWD/bin/backup" "$HOME/.local/state/backup-sync"
```

For a Windows notification area icon, run the optional [tray controller](../share/examples/backup/proton-tray.ps1) in the interactive desktop session. Pass the same private state directory as the watcher.

```powershell
powershell.exe -STA -NoProfile -File .\proton-tray.ps1 -Program "C:\Tools\backup.exe" -State "$env:LOCALAPPDATA\backup\sync-state"
```

Double-click the icon for the last recorded result. Right-click to pause, resume or exit the controller. Closing the controller leaves the watcher running. The controller checks status every 15 seconds and issues its own notifications. Use `-Quiet` to suppress them. The last result does not indicate whether the scheduled task is still running.

### Container deployment on Linux

Build the Linux executable with `alr build`. The [Compose example](../share/examples/backup/proton-sync.compose.yaml) runs the matching host architecture in an Ubuntu 24.04 image. Create separate directories for the session and credentials. Put the encrypted session in `session/session` and the two private credential files in `credentials/session-key` and `credentials/mailbox`. Keep the session directory writable for token rotation. Under the sync root create sibling directories `data` and `state` on one filesystem so local moves remain atomic. Give the state directory mode 0700. Use a disposable folder for the first run. The default command runs two-way sync with My Files/Documents and leaves deletion propagation off.

```sh
export SYNC_UID="$(id -u)" SYNC_GID="$(id -g)"
export SYNC_ROOT="$HOME/proton-sync"
export SYNC_SESSION="$HOME/.config/backup/session"
export SYNC_CREDENTIALS="$HOME/.config/backup/credentials"
docker compose -f share/examples/backup/proton-sync.compose.yaml up --build
```

### Conflict and deletion options

By default, divergent edits and missing previously paired files cause conflicts. Save both copies, make the contents identical and rerun. Keep the state directory between runs. To change the behavior add these options before `--dry-run` or `--watch`.

| Option | Effect |
| --- | --- |
| `--detect-renames` | Matches an unchanged local file by SHA-256 or a remote file by revision ID. Only unique matches with a free destination qualify. After a paired scan, an unchanged folder can move as a unit between existing paired parents using the local filesystem identity and the Drive link ID. Other changes fall back to file reconciliation. |
| `--keep-both` | With `--two-way`, install the remote revision at the original path and preserve the local bytes beside it with a `.proton-conflict-` suffix and a digest prefix. This reserved copy stays local. A collision stops resolution. |
| `--ask-conflicts` | With `--two-way`, choose local, remote, both or skip for each content conflict during one interactive pass. Preview reports the conflicts without prompting. |
| `--prefer-local` | On a content conflict, publish the local copy as a guarded revision. |
| `--prefer-remote` | With `--two-way`, use the remote revision on a content conflict. The old local copy remains in the state directory. |
| `--propagate-deletes` | With `--two-way`, move unchanged remote counterparts to Trash and preserve unchanged local counterparts in the state directory. Changed counterparts cause conflicts. Previously paired folders are removed from the bottom up after reconciling unchanged children. New or changed descendants stop automatic folder removal. Remote removal checks the folder ID and rechecks that it has no children. Local directory removal is nonrecursive. |

**Preview deletion rules first.** A disconnected local mount can look like missing files. The remote root must exist for deletion propagation. Proton accepts a link ID for Trash, so another writer can still change a file or add a child between the final check and the Trash request. Avoid concurrent writers. Previous and removed local files are stored as plaintext under hashed names with `.previous-*` or `.deleted-*` suffixes. Budget space for them.

Folder sync supports empty files using a signed zero-block manifest. Use regular files and ordinary folders. Links, special files and unsupported names stop sync by default. With `--skip-special`, sync skips local symbolic links and special files and ignores remote entries at and below those paths. It never follows or recreates the links. This option requires a full local scan and cannot be combined with `--propagate-deletes` or `--detect-renames`. Unsupported ordinary names still stop sync. Names containing `.proton-` and the backup inventory are reserved. Preview can read remote file contents and refresh the session.

### Discover and use file and folder shares

```sh
backup --proton-drive-login --shares-native SESSION_FILE
backup --proton-drive-login --restore-shared-file-native SESSION_FILE SHARE_ID restored.txt
backup --proton-drive-login --list-share-native SESSION_FILE SHARE_ID
backup --proton-drive-login --list-share-native SESSION_FILE SHARE_ID subfolder
backup --proton-drive-login --restore-share-native SESSION_FILE SHARE_ID subfolder/file.txt restored.txt
backup --proton-drive-login --upload-share-native SESSION_FILE SHARE_ID subfolder/new.zip local.zip
backup --proton-drive-login --sync-share-native SESSION_FILE SHARE_ID subfolder/new.zip local.zip --dry-run
backup --proton-drive-login --sync-share-native SESSION_FILE SHARE_ID subfolder/new.zip local.zip --if-revision ID
```

Discovery prints the share ID and volume ID on each line. Use the first ID for browsing and transfers. A listed share may be inaccessible. For a file shared directly, use `--restore-shared-file-native` with the share ID and output path. For a folder share, use `--restore-share-native` with a relative path inside the share. Both check the share and root link IDs. By default the membership address must verify the signatures. Shared uploads create new files and missing parents. To update an existing shared file, preview and pass its revision ID to `--sync-share-native`. Use `--if-missing` to require a new file under an existing parent. Shared uploads, downloads and guarded updates accept a final `--remote-resume`. Shared downloads use an explicit output file and require a new destination.

### Work with a share signed by another address

For a share with an external creator, append `--signer EMAIL PUBLIC_KEY.asc` to the listing, restore, upload or guarded sync command. Put it after `--remote-resume` if used.

```sh
backup --proton-drive-login --list-share-native SESSION_FILE SHARE_ID --signer owner@example.com owner.asc
backup --proton-drive-login --restore-share-native SESSION_FILE SHARE_ID docs/a.txt restored.txt --remote-resume --signer owner@example.com owner.asc
backup --proton-drive-login --restore-shared-file-native SESSION_FILE SHARE_ID restored.txt --signer owner@example.com owner.asc
backup --proton-drive-login --upload-share-native SESSION_FILE SHARE_ID docs/new.zip local.zip --signer owner@example.com owner.asc
backup --proton-drive-login --sync-share-native SESSION_FILE SHARE_ID docs/new.zip local.zip --dry-run --signer owner@example.com owner.asc
```

### Trust additional contributors

Append `--contributor EMAIL KEY.asc` once for each additional signer on a shared file or folder. Place these options after the creator’s `--signer` option, if used. Verify each certificate fingerprint separately with its owner before use.

```sh
backup --proton-drive-login --restore-share-native SESSION_FILE SHARE_ID docs/a.txt restored.txt \
  --signer owner@example.com owner.asc --contributor editor@example.com editor.asc
```

You can specify up to 16 distinct contributor addresses per command. Leave out the creator and your local membership address. The pins apply to this invocation only. Supply them again when resuming. They allow verification of existing signatures and grant no remote permissions. A contributor cannot sign the share root or a local checkpoint.

### Find and verify a sharing key

Use an existing native session to look up a Proton address. This sends the address to Proton. It requires the session passphrase and can refresh the session. It does not need your mailbox password.

```sh
backup --proton-drive-login --lookup-key-native SESSION_FILE EMAIL
```

Each row gives a full primary fingerprint and one of `signing`, `signing+encryption` or `verification-only`. Only `signing+encryption` supports sending invitations. You can use a `verification-only` v6 certificate to verify a share owner's signatures or an incoming invitation. The local account needs a supported private key pair to decrypt messages and sign invitations. The client considers active, trusted address keys from Proton's internal directory and verifies their OpenPGP certificates locally. It ignores unverified and catch-all results.

Online lookup requires a signed address key list. The client verifies its detached signature with an active address key and compares every entry with the returned certificates. It checks primary and subkey SHA-256 fingerprints, the primary fingerprint, key flags and primary status. When you specify a fingerprint, that key must also verify the list signature. A local certificate checked independently with the owner remains usable if lookup fails.

For v6 certificates, the client verifies the Ed25519 direct key signature, the signed mailbox identity and the binding of any X25519 subkey. A v6-only list requires an Ed25519/SHA-512 signature by an active v6 address key.

Mixed lists require a valid v4 signature. If a v6 co-signature is present, the client verifies it too. The two signatures can appear in either order. To export a v6 key from a mixed list, that key must co-sign the list. The v4 signature supplies the timestamp for mixed lists.

A first lookup alone cannot establish that the directory returned the latest list. To require a key transparency check during native certificate lookup, set both `BACKUP_PROTON_KT_EPOCH` (positive decimal epoch ID) and `BACKUP_PROTON_KT_TREE_HASH` (64 hexadecimal digits) from a trusted independent source. The client uses libsodium to verify Proton's address proof and checks the signed list's inclusion and the next revision's absence at that epoch before updating local history or exporting a certificate. An incomplete pin, missing library or failed proof stops the lookup.

This verifies a snapshot. You must authenticate the root and keep the pin current. The client does not automatically validate epoch certificates, certificate transparency logs or consistency between epochs.

**Compare the full fingerprint with the owner over an independent channel.** Use the confirmed fingerprint without spaces for `HEX`. Certificate export accepts 40 hexadecimal digits for v4 or 64 for v6. For `--signer EMAIL`, supply either a v4 or v6 fingerprint or certificate file. For `--recipient EMAIL`, either version works if the certificate has a supported encryption subkey.

```sh
backup --proton-drive-login --lookup-key-native SESSION_FILE EMAIL --fingerprint HEX owner.asc
backup --proton-drive-login --list-share-native SESSION_FILE SHARE_ID --signer EMAIL --fingerprint HEX
```

For a v6 signer, the reader supports Ed25519/SHA-512 detached signatures and a single v6 one-pass signature on encrypted metadata. It checks that the one-pass fingerprint and salt match the signer and the final signature. The writer creates salted v6 signatures for unlocked v6 address keys. For new messages, the writer selects the first supported AES-256 mode when a v6 recipient’s verified direct key signature lists one and its feature flags allow version 2 packets. For other keys it uses version 3 session packets with version 1 integrity-protected messages.

The client reads and writes [version 2 integrity-protected messages](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.13.2) with AES-256 in GCM, OCB or EAX mode and a version 6 X25519 session packet addressed to the full encryption subkey fingerprint. This covers tokens, signed metadata and file blocks. Each block passes all chunk checks and the final length check before the client writes any of its plaintext. The existing message and block size limits still apply. File revisions keep the existing content key’s packet version. The writer uses a fresh salt for each version 2 packet and authenticates chunks of up to 64 KiB. OCB and EAX use local implementations over CryptoLib AES. These modes have offline interoperability tests and have not undergone independent security review.

The reader accepts [anonymous recipients](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.1.8) with an all-zero version 3 key ID or an omitted version 6 fingerprint. For armored messages, including share passphrases, it accepts up to 32 supported session packets of the same version. A matching named recipient takes precedence. Duplicate matches or a failed unwrap of that named packet stop processing. If there is no named match, the reader tries anonymous packets using the supplied private key. The encrypted message and any required signatures must still verify.

Standalone content keys and signed invitation packets each contain a single session packet. The writer continues to identify the recipient explicitly.

The reader accepts [partial body lengths](https://www.rfc-editor.org/rfc/rfc9580.html#section-4.2.1.4) on encrypted, compressed and literal data packets. The first fragment must contain at least 512 bytes. A final definite length is required and can be zero. The reader checks the original block hash before joining fragments in memory. The usual block and metadata limits apply. Version 2 encrypted messages and v6 public certificates can end with one optional padding packet. The writer uses definite lengths and omits padding.

New files and folders inherit the parent folder’s encryption profile. If the parent has a v6 key that advertises AES-256 with GCM, OCB or EAX in its verified direct key signature and allows version 2 packets, the client generates a v6 Ed25519 signing key and an X25519 encryption subkey. It protects each secret with the selected mode using a separate salt and nonce. The parent encrypts the new node’s random passphrase and the uploader signs it. Other parents retain v4 generation. An account upgrade alone does not migrate existing folders or revisions.

The uploader reads [compression preferences](https://www.rfc-editor.org/rfc/rfc9580.html#section-12.3.1) from the verified v6 direct key signature or the signed user IDs of a v4 private key. It uses the first supported choice among uncompressed, ZIP (raw DEFLATE), ZLIB and BZip2. For v4, every user ID between the primary key and encryption subkey must have a valid self-certification with the same supported choice. Missing, invalid or conflicting preferences leave uploads uncompressed and do not prevent legacy restores. New v4 and v6 nodes inherit the selected preference and sign it with their own key. The uploader also keeps a block uncompressed if the compressed packet including its header would be as large or larger. File signatures and block sizes refer to the original bytes. Before uploading, the client decrypts each block and compares it with those bytes. Tokens, metadata and block signatures remain uncompressed.

The direct form looks up the key again each time. If the confirmed fingerprint disappears, the operation stops. Verify a replacement with the owner before changing the fingerprint. The export command never overwrites a file. No lookup automatically updates a saved certificate.

#### Detecting older key lists

After a successful fingerprint check, the client records the signed time and SHA-256 digest of the list under a hash of the address in the encrypted session. Later lookups with that session reject older lists and different contents signed in the same second. Listing candidates without a fingerprint checks existing history and leaves it unchanged.

The client saves history before exporting or using the key. If another process changed the session, retry with the current file. If the list conflicts with saved history, confirm the current key with the owner before proceeding. History covers up to 128 addresses per session. At capacity, use an independently verified local certificate for any additional address. The client keeps all existing records.

Older session files begin with empty history. A new login starts a separate history, and restoring an older session file also restores its older records. Local certificate files bypass directory lookup and these history checks.

To check a local certificate offline without a session or the Proton CLI, run the following command.

```sh
backup --proton-drive-login --check-key-native EMAIL PUBLIC_KEY.asc
```

The command checks the signed email binding and reports whether the certificate has an encryption subkey suitable for invitations. A self-signature alone cannot establish who owns the mailbox. Local files do not reflect newer revocations. Ask the owner for a current export or look up the confirmed fingerprint again.

Use an ASCII-armored OpenPGP certificate up to 64 KiB with one legacy Ed25519 primary for v4 or one Ed25519 primary for v6. The supplied email must exactly match a signed user ID or the address in a final `<email>` field. Bare primary keys are no longer accepted. The client verifies one self-signature per user ID and checks the signed binding of one optional encryption subkey (Curve25519 for v4 or X25519 for v6). It checks signed key and signature lifetimes, honors key usage flags when present and rejects revocation packets, extra signatures, unsupported packet layouts and private keys. A certificate with expired or unsupported components can fail even if another user ID is current.

The expected creator and root signer must match the supplied email. The pinned key verifies the share passphrase and root node. For each child name, node and active revision, the client checks the declared signer against the creator, your membership address or an explicitly trusted contributor. It verifies the signature using only the keys for that address. Uploads require editor access. New folders, files and revisions use your local signing address. Use the same pin when resuming an upload.

### Manage existing access

```sh
backup --proton-drive-login --share-access-native SESSION_FILE SHARE_ID members
backup --proton-drive-login --share-access-native SESSION_FILE SHARE_ID invitations
backup --proton-drive-login --share-access-native SESSION_FILE SHARE_ID external-invitations
```

Each row shows the ID, role and email. Append the ID from that group and one action to change access immediately. Use `viewer` or `editor` to change a role, `revoke` to remove access or cancel a pending invitation, and `resend` to request another invitation email. Resending works only for pending invitations. These operations use the authenticated session without unlocking file contents.

Only existing viewers and editors can be changed. The command checks the ID first and reads the list again after a role change or revocation. If confirmation fails, list the group again before retrying. Proton determines which changes your account may make.

To invite a Proton account to an existing share you own, use the recipient's independently verified public key. The certificate must have one encryption subkey with a valid binding signature. The client supports Curve25519 for v4 and X25519 for v6. Verify the email address, fingerprint and key validity with the recipient first. The command prompts for your mailbox password and sends the invitation immediately. Replace `viewer` with `editor` to grant write access.

```sh
backup --proton-drive-login --invite-native SESSION_FILE SHARE_ID viewer --recipient EMAIL PUBLIC_KEY.asc
```

To look up a confirmed fingerprint instead, replace `PUBLIC_KEY.asc` with `--fingerprint HEX`. Choose just one form to avoid sending duplicate invitations. For a v6 recipient the client encrypts the share session key using [OpenPGP X25519](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.1.6). This does not change the existing share ciphertext. For a version 2 share, the recipient must advertise support for the exact AES-256 mode used by the existing message or the invitation fails.

If the reply is lost, check `--share-access-native SESSION_FILE SHARE_ID invitations` before retrying. Use the separate commands below to create a share or invite an external address.

### Create a share and manage access

```sh
backup --proton-drive-login --create-share-native SESSION_FILE PATH
backup --proton-drive-login --invite-external-native SESSION_FILE SHARE_ID viewer EMAIL
backup --proton-drive-login --public-link-native SESSION_FILE SHARE_ID viewer never --password
backup --proton-drive-login --public-link-native SESSION_FILE SHARE_ID editor UNIX_TIME --update LINK_ID
```

The first command creates a share for an existing file or folder in My Files and returns the verified share ID. The second sends an actual external invitation. Both invitation and public link commands accept `viewer` or `editor`.

For public links, specify a future expiration in Unix seconds or `never`. The client checks the stored link after the write and prints the URL including its secret fragment. Keep terminal output private. With `--password`, enter and confirm a separate password of up to 60 bytes at the hidden prompt. Send it separately to recipients. An update preserves the existing password unless you add `--password` to replace it or `--clear-password` to remove it. Only the original creator can update the link. Inspect the share before retrying any operation after a lost response.

### Incoming invitations and public links

```sh
backup --proton-drive-login --inbox-native SESSION_FILE
backup --proton-drive-login --share-access-native SESSION_FILE SHARE_ID links
```

The inbox lists the share ID, invitation ID and target type for pending files and folders. To decline one immediately, use `backup --proton-drive-login --decline-native SESSION_FILE SHARE_ID INVITATION_ID`. The client checks both IDs across all pages before sending the rejection.

To accept, use the inviter's independently verified public key and email. The client checks the pending invitation against your account, verifies the inviter's signature and signs the membership request with your unlocked address key. Acceptance changes membership immediately.

```sh
backup --proton-drive-login --accept-native SESSION_FILE SHARE_ID INVITATION_ID --signer EMAIL PUBLIC_KEY.asc
```

Check the inbox and share list before retrying if confirmation fails.

The links command shows the link ID, role and creator email. It omits passwords, tokens and URLs. To revoke an existing viewer or editor link, append `LINK_ID revoke` to the links command. This disables access for everyone using that link. Both operations reread the list to check removal. If verification fails, inspect the list before retrying.

### Rename, move and recover

```sh
backup --proton-drive-login --move-folder-native SESSION_FILE old-docs docs
backup --proton-drive-login --move-native SESSION_FILE docs/old.zip docs/new.zip
backup --proton-drive-login --move-native SESSION_FILE docs/new.zip archive/new.zip
backup --proton-drive-login --trash-native SESSION_FILE archive/new.zip
backup --proton-drive-login --list-trash-native SESSION_FILE
backup --proton-drive-login --list-trash-names-native SESSION_FILE
backup --proton-drive-login --untrash-native SESSION_FILE LINK_ID
```

Give paths relative to My Files. The destination parent must exist and the destination name must be free. Save the link ID printed by the Trash command for recovery. Trash listing shows link IDs for My Files. The optional names command fetches each link and its ancestors. Entries whose signed names cannot be verified retain only the ID. To permanently delete a specific item, use `backup --proton-drive-login --delete-trash-native SESSION_FILE LINK_ID --permanent`. This is irreversible. The client checks membership in My Files Trash before submitting the ID. Moving files manually can invalidate a backup inventory or sync history.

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

With input paths such as `Documents`, the command creates and verifies a new local ZIP before signing in and uploading. It refuses to overwrite a local archive. Omit the inputs to upload an existing archive. Keep the local ZIP and session file outside the source tree. By default, uploads require a new remote filename. Native uploads do not maintain the CLI adapter's remote inventory. Uploads require a nonempty regular file of at most 2 TiB.

For a new file, the writer creates fresh OpenPGP keys, encrypts the name and passphrase, and creates a draft. For every upload it checks the returned content key packet, decrypts each block locally and verifies its encrypted detached signature against the original bytes before sending it. Files up to and including 4 GiB keep the original 256 KiB blocks so existing checkpoints remain usable. Larger files use 4 MiB blocks. The larger layout allows up to 524,288 blocks. After signing and committing the manifest, it reads the encrypted blocks back and checks their SHA-256 digests and any returned block signatures. Draft recovery checks supplied signatures before reusing blocks. Allow for the extra download traffic.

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

The download prompts for the session passphrase and mailbox password. It resolves signed names, checks the node's signature on the file key and verifies the selected revision's signed manifest, including thumbnail hashes. Only a per-block token goes to storage. Native downloads accept HTTPS hosts named `storage.proton.me` or ending in `-storage.proton.me`. If storage rejects a token, the downloader fetches a replacement once and checks that the revision, index and signed digest still match. Each encrypted block must match its SHA-256 digest and pass the OpenPGP integrity check. When a block includes `EncSignature`, the file key decrypts it and the trusted manifest signer must verify the signature over the original file bytes. A supplied `SignatureEmail` must match the expected signer. An empty, malformed or invalid signature stops the transfer. Responses that omit `EncSignature` still require the signed manifest and block integrity checks. The same rules apply to cached blocks and file comparisons. The program writes to an owner-only `.proton-part` file beside the destination and publishes it without replacing an existing file. Before publishing, the client checks that the temporary path still identifies the file it opened and has the expected size. If that path was replaced, the restore stops and leaves the replacement alone. An interrupted process can leave the temporary file containing plaintext. Keep the directory private because path checks and renames are separate operations. Without `--remote-resume`, an existing part file blocks the download.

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

This mode supports a single file in the user's own My Files tree, up to 64 path components. The reader accepts binary OpenPGP literal packets in AES-256 SEIPD v1 and v2 blocks. Each block can contain up to 4 MiB of file data, with up to 524,288 total manifest entries. The reader checks block integrity before expanding a single [OpenPGP compressed packet](https://www.rfc-editor.org/rfc/rfc9580.html#section-5.6) using ZIP (raw DEFLATE), ZLIB or BZip2. Tokens and signed metadata also support one compression layer, with a 4,096-byte limit on the expanded packet sequence. Nested compression is rejected. It rejects unsupported formats, missing signatures and other signers. A valid Drive signature does not establish that the ZIP itself is usable. Check the downloaded archive with `--verify`.

### Restore a split archive without installing the Proton CLI

For a multipart **folder** created by this project's CLI adapter, give its path relative to My Files and a new local filename.

```sh
backup --proton-drive-login --restore-parts-native SESSION_FILE backups/nightly.zip restored.zip
backup --verify restored.zip
```

The native client reads the signed `backup-parts-v1` completion record, authenticates the numbered parts and verifies the assembled SHA-256 digest before publishing the archive. Nonfinal parts must be exactly 32 MiB. The limit is 65,536 parts or 2 TiB. The client refuses an existing output, a missing completion record or a mismatched checksum.

Use a private directory with room for the archive and one part. Interrupted runs can leave plaintext files with `.proton-chunk`, `.proton-chunk.proton-part` or `.proton-assembly` suffixes. Check for these after a crash. Retry with a fresh output name to restart from the beginning. The command accepts no revision or resume options.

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

For a fresh login, use the [interactive Proton tests](TESTING.md#interactive-proton-sign-in-and-interoperability). They can require a physical key or a CAPTCHA and compare an existing My Files revision against an independent local copy. They keep the session in memory and attempt sign-out at the end.

The offline gate runs a loopback provider, native authentication and listing fixtures, and a local stand-in for the official CLI. The live gate defaults to the signed-in CLI account for My Files. To test the native client, set the credential variables or keyring account above and export `BACKUP_PROTON_DRIVE_COMPAT_NATIVE_SESSION_FILE` with the encrypted session path. Use a disposable folder. It creates a test ZIP, uploads it and the folder inventory, restores the ZIP, compares all bytes and verifies the restored archive. The remote test files remain in the specified folder.

```sh
BACKUP_PROTON_DRIVE_COMPAT_REMOTE=protondrive://my-files/backup-test/ tools/bin/check_proton_drive_compatibility
```

## Existing descriptor-based providers

For a provider that already supplies a descriptor and login proof, use the positional login form below. Replace the sample address and username. The proof and optional MFA code are visible in process arguments. Use this form only in a private environment and never substitute your account password for the proof.

```sh
backup --proton-drive-login provider.json me@example.com myuser PASSWORD_PROOF
```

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
