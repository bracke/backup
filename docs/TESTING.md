# Testing

The active release test command is:

```sh
cd tests
alr build
./bin/tests
```

The active runner covers all 16 test procedures under `tests/src`, including catalog, compression, encryption, incremental planning, manifest generation, remote synchronization, restore, scanner, verify, workflow, ZIP, path, CLI, ignore-rule, and job-retention coverage.

The aggregate release command is:

```sh
tools/bin/check_all
```


`tests/tests.gpr` builds the AUnit runner in `tests.adb`; `All_Suites` aggregates `Backup_Suite`, which registers every maintained backup test procedure as an AUnit routine. `docs/LEGACY_TESTS.md` should remain empty unless a future test is deliberately moved out of the active release runner.

## HTTP Remote Live Test

`backup_http_remote_live_tests` starts an Ada loopback HTTP fixture with `GNAT.Sockets` and exercises HTTP remote upload, GET verification, download, delete, inventory reads, and index publishing. `tools/bin/check_all` runs it after the active unit-style test runner.

CI runs both `tests` and `backup_http_remote_live_tests` on `windows-latest` and `macos-latest` after building the test project, so Windows and macOS coverage are execution coverage rather than build-only coverage.

## Always-On Provider Simulation

`tools/bin/check_all` always runs the loopback HTTP remote live test and all compatibility gate binaries. Offline development runs therefore exercise maintained provider simulators for S3, Google Drive, pCloud, and Proton Drive fail-closed behavior without requiring cloud credentials. Strict CI runs can still require real-provider credentials, but fixture fallback must remain an explicit, tested path for local release checks.

## Proton Drive compatibility

The native fixture exercises private credential files, paired block reads, recursive sync, conflicts, moves, renames and Trash recovery. For a live native test, see the [Proton compatibility instructions](PROTON_DRIVE.md#verification).

Run `tests/bin/backup_proton_native_tests` without any account credentials or installed Proton CLI. It checks the [Proton Go SRP test vector](https://github.com/ProtonMail/go-srp/blob/master/srp_test.go), simulated two-factor authentication and token rotation, session file protection and a synthetic OpenPGP key chain with paginated root and nested listings, relative paths in recursive output, a failed nested page, a folder cycle, a corrupt name hash, verified two-block downloads, storage URL rejection, token renewal, tampered manifests, corrupt blocks, encrypted cache reuse and destination protection. This suite does not contact Proton or validate live transfers.

Native retry tests use a delay hook to check the number and timing of attempts without sleeping. They cover every endpoint, successful retries, exhausted retries, and long, invalid or duplicate `Retry-After` headers. They also check that authentication failures and transport errors bypass this policy.

Native session tests inject HTTP 401 equivalents during link lookup, revision reads and commit. They check the retry limit, account identity, retention of rotated credentials on failure, identical request paths and payloads, and isolation of storage tokens. A rejected storage upload must leave the account session untouched.

Native upload inspection tests cover a partially accepted draft, a revision draft, a lost commit reply and a checkpoint replaced during readback. They check block counts, unchanged checkpoint contents and the absence of new drafts, block uploads and commits during inspection. A missing checkpoint must prevent both inspection and pinned recovery.

Native restore tests distinguish recovery from a saved checkpoint from a fresh restore with cached blocks. They modify a reused cache file during the next storage request and check that cleanup preserves it. On Unix they replace the open plaintext part with a file of the same size as the expected output and check that it is neither published nor deleted.

Native restore tests pin a signed manifest across retries. They simulate a changed active revision, a damaged checkpoint and a replacement checkpoint before publication. The pinned restore preview checks an empty, partial or complete usable cache without storage requests or output writes. It rejects missing and invalid checkpoints, revision overrides and inconsistent revision state. Resuming the saved version must reuse both verified blocks without another storage request. They also simulate an occupied cache lock and leftover plaintext part files. They check that retries preserve existing files, remove their own partial output after corruption, reuse authenticated ciphertext and report block counts independently of storage token retries.

Native transfer tests check the verified revision IDs for active and historical reads, comparisons, file creation and revision uploads. They distinguish finishing a draft from confirming a previous commit and check that failures and previews clear earlier results.

Native single-archive sync tests cover an unchanged file at full quota, a changed ZIP, a corrupt second block after an early mismatch, missing parents, and recovery after lost block and commit replies. The mock counts drafts and commits to detect unintended writes. Preview tests check all four sync decisions, missing parents, quota and corruption errors, and the absence of local checkpoint and lock files. Guarded sync tests check that a stale or missing revision prevents both block downloads and draft creation. They also exercise signed checkpoint recovery after a lost commit reply with correct and incorrect revision IDs. The `--if-missing` cases cover existing files, missing parents, a name conflict between listing and opening the draft, recovery of a new upload and rejection of a revision checkpoint.

Native storage tests cover shared and split plans, 64-bit byte counts, exact fits, over-quota accounts, incomplete or negative values, and an unexpected user ID. The upload fixture checks that insufficient space prevents folder and draft creation while an existing checkpoint can still be verified.

Native Trash tests count outgoing moves. A preview, a stale or malformed revision ID and a folder must issue zero moves. A matching revision permits one move, and a response for another file fails.

Session rotation tests check that the client offers validated credentials for saving before retrying a rejected request. The fixture reloads the encrypted session after a rejected retry, rejects a foreign account and checks that a failed save during commit preserves both a replacement session file and the verified upload report. Storage-token rejection must never trigger the save callback.

Native sign-out tests cover a wrong local passphrase, rejected revocation, a single refresh and retry, saving rotated credentials after a failed retry, refusing a stale save, confirmed removal and preservation of a file changed during logout.

Revision history tests cover a size above 4 GiB, missing timestamps, omitted drafts and duplicate IDs. Historical restore and comparison use a two-block fixture with token renewal. The tests reject draft content, an unexpected signer, a different revision ID and an existing restore destination.

On Unix the native fixture replaces an archive with a different file of the same size and modification time. It checks that a stale local selection makes no account request, a replacement during sync comparison invalidates the plan, and changes during block reservation or session refresh prevent the next storage write or commit retry.

Fresh native transfers must respect recovery locks and pending checkpoints. The fixture checks that a blocked upload cannot create parent folders or drafts, and that a restore with a checkpoint but no plaintext part stops before fetching a manifest. Retrying with resume enabled still completes the original transfer.

Guarded revision uploads reject missing targets, malformed IDs and stale active versions before opening a draft. Recovery checks the original base revision in the signed checkpoint, including when a lost commit reply leaves the new revision active. A guarded upload without resume must leave an existing checkpoint alone.

The upload fixture replaces a checkpoint during post-commit readback. Verification must still report the committed revision, flag the cleanup warning and preserve the replacement. Block counts distinguish a fresh upload, a partially recovered draft and a previously committed upload with no new sends.

Upload tests renew a rejected storage token on the first of two committed blocks and during draft inspection. They reject changes to the revision ID, state, block index or hash, an untrusted replacement URL and a second token rejection. Draft inspection must preserve the checkpoint and leave the upload and commit counts unchanged.

Native remote verification tests compare a matching file and reject a changed byte, truncation, trailing bytes, a missing local file, corrupt ciphertext and a bad manifest. They check that verification preserves the local file, cached ciphertext and an existing partial download.

The folder fixture replays the encrypted metadata from create requests. It covers invalid paths, a file in the way, an incorrect parent in the response, recovery from partial creation and repeating a successful `--parents` command. Upload tests cover automatic parent creation, invalid sources, a busy checkpoint, a missing folder during recovery and a lost commit response.

The same fixture tests create-only folder and file requests, a two-block upload, rejection of a substituted verification key, signed manifest commit, corrupt readback detection and per-file Trash responses. Revision tests cover a missing file, a conflicting draft, a changed active revision, checkpoint isolation, and lost upload and commit replies. The tests check the 4 GiB layout change and 256 GiB limit. On Unix they also send the first encrypted block of a sparse file just over 4 GiB to the simulated transport. The native tests do not require Node.js or a Proton Drive CLI installation.

The upload recovery fixture loses the acknowledgment for the first block and then the commit response. Across retries it expects exactly one draft, two block uploads and one commit. It also checks lock contention, a same-size source change, a changed remote path, checkpoint tampering, an invalid remote block and cleanup after verification.

Run `tests/bin/backup_proton_cli_tests` for offline login dispatch, nested folders, retry, inventory, trash, interruption, multipart resume, and corrupt restore checks. The test puts a private Ada fixture on its own PATH. The [Proton Drive guide](PROTON_DRIVE.md) describes the optional live upload and restore check.

## S3 Compatibility Gate

`tools/bin/check_all` runs `tools/bin/check_s3_compatibility` as part of every release check. Local offline runs without `BACKUP_S3_COMPAT_REMOTE` execute the maintained loopback S3 fixture in `backup_http_remote_live_tests`, which covers SigV4 request signing, SSE headers, multipart upload, index publication, inventory reads, download, and delete without requiring cloud credentials.

CI and strict release runs require real-provider settings unless `BACKUP_S3_COMPAT_ALLOW_FIXTURE=1` is set as an explicit offline exception. Set `BACKUP_S3_COMPAT_STRICT=1` to enforce the same policy outside CI. For a real S3-compatible provider, set `BACKUP_S3_COMPAT_REMOTE=s3://BUCKET/PREFIX/`, `BACKUP_S3_COMPAT_ENDPOINT=URL`, and credentials through `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` or `BACKUP_S3_COMPAT_ACCESS_KEY_ENV`/`BACKUP_S3_COMPAT_SECRET_KEY_ENV`. Optional settings include `BACKUP_S3_COMPAT_REGION`, `BACKUP_S3_COMPAT_SESSION_TOKEN_ENV`, `BACKUP_S3_COMPAT_ADDRESSING`, `BACKUP_S3_COMPAT_SSE`, and `BACKUP_S3_COMPAT_KMS_KEY_ID`. Real-provider mode uploads a multipart archive, verifies the remote object, and restores it to prove end-to-end compatibility.


## Google Drive Compatibility Gate

`tools/bin/check_all` runs `tools/bin/check_google_drive_compatibility` as part of every release check. Local offline runs without `BACKUP_GOOGLE_DRIVE_COMPAT_REMOTE` execute the maintained loopback Google Drive fixture in `backup_http_remote_live_tests`, which covers OAuth bearer auth, file lookup, upload/update, index publication, inventory reads, download, delete, shared-drive query flags, and retry handling without requiring cloud credentials.

CI and strict release runs require real-provider settings unless `BACKUP_GOOGLE_DRIVE_COMPAT_ALLOW_FIXTURE=1` is set as an explicit offline exception. Set `BACKUP_GOOGLE_DRIVE_COMPAT_STRICT=1` to enforce the same policy outside CI. For real Google Drive, set `BACKUP_GOOGLE_DRIVE_COMPAT_REMOTE=gdrive://FOLDER_ID/PREFIX/` and provide OAuth credentials through `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN`, an alternate variable named by `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN_ENV`, `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN_FILE`, or refresh-token credentials (`BACKUP_GOOGLE_DRIVE_COMPAT_REFRESH_TOKEN`, `BACKUP_GOOGLE_DRIVE_COMPAT_CLIENT_ID`, `BACKUP_GOOGLE_DRIVE_COMPAT_CLIENT_SECRET`, and optional `BACKUP_GOOGLE_DRIVE_COMPAT_TOKEN_URI`). Optional settings include `BACKUP_GOOGLE_DRIVE_COMPAT_API_BASE`, `BACKUP_GOOGLE_DRIVE_COMPAT_UPLOAD_BASE`, `BACKUP_GOOGLE_DRIVE_COMPAT_SUPPORTS_ALL_DRIVES`, and `BACKUP_GOOGLE_DRIVE_COMPAT_DRIVE_ID`. Project remote configs support the same token-file and refresh-token credential modes. Real-provider mode uploads an archive, verifies the remote object, and restores it to prove end-to-end compatibility. Release CI should run with `BACKUP_GOOGLE_DRIVE_COMPAT_STRICT=1`; fixture fallback is only for explicit offline development runs.


## pCloud Compatibility Gate

`tools/bin/check_all` runs `tools/bin/check_pcloud_compatibility` as part of every release check. Local offline runs without `BACKUP_PCLOUD_COMPAT_REMOTE` execute the maintained loopback pCloud fixture in `backup_http_remote_live_tests`, which covers OAuth bearer auth, folder-path creation with `createfolderifnotexists`, file lookup, temporary upload plus `renamefile` publication, index publication, inventory reads, download, delete, token-file auth, JSON response parsing, `progresshash` upload tracking, `uploadprogress` polling, quota preflight, parent-folder fallback creation, token-cache writes, recursive temporary cleanup, pCloud preflight checks, and provider result-code diagnostics without requiring cloud credentials.

CI and strict release runs require real-provider settings unless `BACKUP_PCLOUD_COMPAT_ALLOW_FIXTURE=1` is set as an explicit offline exception. Set `BACKUP_PCLOUD_COMPAT_STRICT=1` to enforce the same policy outside CI. For real pCloud, set `BACKUP_PCLOUD_COMPAT_REMOTE=pcloud://FOLDER_ID/PREFIX/` or a folder-path URL such as `pcloud://Backups/backup-ci/` and provide OAuth credentials through `BACKUP_PCLOUD_COMPAT_TOKEN`, an alternate variable named by `BACKUP_PCLOUD_COMPAT_TOKEN_ENV`, or `BACKUP_PCLOUD_COMPAT_TOKEN_FILE`. Optional settings include `BACKUP_PCLOUD_COMPAT_PATH_REMOTE` for an additional real-provider folder-path namespace, `BACKUP_PCLOUD_COMPAT_REGION=auto/us/eu`, and `BACKUP_PCLOUD_COMPAT_API_BASE`, normally `https://api.pcloud.com` for US accounts or `https://eapi.pcloud.com` for EU accounts. Real-provider mode uploads an archive, verifies the remote object, and restores it to prove end-to-end compatibility. Release CI should run with `BACKUP_PCLOUD_COMPAT_STRICT=1`; fixture fallback is only for explicit offline development runs.
