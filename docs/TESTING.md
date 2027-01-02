# Testing

The active release test command is:

```sh
cd tests
alr build
./bin/tests
```

The active runner covers 16 general application suites, including catalog, compression, encryption, incremental planning, manifest generation, remote synchronization, restore, scanner, verify, workflow, ZIP, path, CLI, ignore-rule, and job-retention coverage.

From the root, `tests/bin/backup_desktop_tests bin/backup` tests the desktop programs
without a display. `bin/backup_desktop --program bin/backup --smoke PRIVATE_STATE_DIR`
draws the window once.

The aggregate release command is:

```sh
tools/bin/check_all
```


`tests/tests.gpr` builds the AUnit runner in `tests.adb`; `All_Suites` aggregates `Backup_Suite`, which registers each general test procedure as an AUnit routine. `docs/LEGACY_TESTS.md` should remain empty unless a future test is deliberately moved out of the active release runner.

## HTTP Remote Live Test

`backup_http_remote_live_tests` starts an Ada loopback HTTP fixture with `GNAT.Sockets` and exercises HTTP remote upload, GET verification, download, delete, inventory reads, and index publishing. `tools/bin/check_all` runs it after the active unit-style test runner.

CI runs `tests`, `backup_http_remote_live_tests` and `backup_proton_native_tests` on `windows-latest`, `macos-15-intel` and ARM Linux (`ubuntu-24.04-arm`) after building the test project, so Windows and macOS coverage are execution coverage rather than build-only coverage.

## Always-On Provider Simulation

`tools/bin/check_all` always runs the loopback HTTP remote live test and all compatibility gate binaries. Offline development runs therefore exercise maintained provider simulators for S3, Google Drive, pCloud, and Proton Drive fail-closed behavior without requiring cloud credentials. Strict CI runs can still require real-provider credentials, but fixture fallback must remain an explicit, tested path for local release checks.

## Proton Drive compatibility

Run `tools/bin/check_cli_surface` and `tools/bin/check_manpage` from the repository root after building the tools. The CLI check reads the Proton modes in `tools/cli_surface.conf`. For each flag it looks for a matching command prefix and a whole argument on one line starting with `backup ` in the [backend guide](PROTON_DRIVE.md) or [operations guide](PROTON_OPERATIONS.md). It also checks native account and tree environment names and the man page heading. These checks do not execute the examples or validate every argument combination.

The general AUnit command does not execute the standalone Proton fixtures. After building the application, tests and tools, run the offline gate from the repository root with the live remote unset. This command includes the Linux file size limit and libsodium checks used by CI.

```sh
env -u BACKUP_PROTON_DRIVE_COMPAT_REMOTE BACKUP_PROTON_DRIVE_COMPAT_ALLOW_FIXTURE=1 \
  BACKUP_TEST_SODIUM=1 BACKUP_TEST_PROTON_FILE_LIMIT=1 tools/bin/check_proton_drive_compatibility
```

The gate runs argument rejection checks against the actual backup executable, the HTTP fixture, multipart process recovery, native account and transfer tests, and a stand-in for the optional Proton CLI. The argument checks expect exit status 1 and a specific diagnostic without the supplied secret marker. The native tests also reject malformed verification methods and CAPTCHA URLs, replay a successful verification and check that its token is never attached to the next request. The fixture verifies truncated and invalid-length OpenPGP packets cannot send data to the write callback. It checks rejection of malformed Merkle paths and a mismatched public link creator on readback.

### Compatibility gate settings

Offline regression cases cover native job retention with a CLI stand-in present, account and folder replacement, interrupted downloads, repeated recovery copies, inventory filename collisions, signer fingerprints with contributors and malformed login arguments. The loopback server checks encrypted descriptor uploads and restores under a nested path and forces destination write failures. AUnit checks chunk sizing above 2 GiB without allocating a large file. The CLI surface and Bash completion checks cover Proton switches and service actions.

The following settings apply to `tools/bin/check_proton_drive_compatibility`. All names in the table start with `BACKUP_PROTON_DRIVE_COMPAT_`. For example, set `BACKUP_PROTON_DRIVE_COMPAT_STRICT=1` to require explicit selection of live or fixture mode. A [live remote test](PROTON_DRIVE.md#verification) writes to Drive. Use a disposable folder.

| Suffix | Default | Use |
| --- | --- | --- |
| `REMOTE` | Unset | Empty selects offline fixtures. A folder URL selects live upload, restore and verification. |
| `STRICT` | Off unless `CI=true` | Set to `1` to require a remote or explicit fixture permission. |
| `ALLOW_FIXTURE` | Off | Set to `1` to allow offline checks in strict mode. Unset the remote to force offline testing. |
| `BACKUP_BIN` | `./bin/backup` | Path to the application under test. |
| `FIXTURE` | `./tests/bin/backup_http_remote_live_tests` | Override the HTTP fixture executable. |
| `NATIVE_SESSION_FILE` | Unset | Encrypted native My Files session. Supply the keyring account or both credential files. Leave all four descriptor settings below unset. |
| `SESSION_FILE` | Unset | Provider descriptor path. With both session settings absent, live My Files uses the signed-in external CLI. |
| `API_BASE` | Provider default | Descriptor API endpoint override. |
| `USER_ADDRESS` | Unset | Descriptor address override. |
| `APP_VERSION` | `external-drive-backup@0.1.0-alpha` | Descriptor application version. |

### Interrupted and large restores

`tests/bin/backup_proton_recovery_tests` terminates child processes without cleanup after fetching the marker, before copying the first part and after writing it. A partial archive must never appear under the requested name. The test checks the remaining temporary files and verifies a fresh restore in a new directory. On Linux, `BACKUP_TEST_PROTON_FILE_LIMIT=1` uses GNU env and prlimit to force a write failure after 64 KiB. This checks short writes without filling the volume. A separate fixture checks that a concurrent writer's destination survives publication.

Weekly and manually dispatched Linux runs include the following stress checks. Allow at least 3 GiB of free temporary disk space. The multipart fixture assembles 64 full parts and one byte and compares the SHA-256 digest with an independently computed value. The tree fixture uses 2,000 files across 40 levels, ten offline passes and two recovery previews. The previews check exact counts and zero transfers.

```sh
(ulimit -v 786432
 BACKUP_TEST_SODIUM=1 BACKUP_TEST_PROTON_LARGE=1 BACKUP_TEST_PROTON_STRESS=1 \
   ./tests/bin/backup_proton_native_tests)
```

### Coverage and live validation

For Linux line and branch counts, run the CI coverage commands in a clean checkout. Use a fresh profile for each measurement because gcov accumulates counters. Its branch counts include compiler-generated checks. Include both the fixture object and application objects because Ada instantiates the mock protocol in the test executable. The report counts compiler-generated instantiations and includes runtime library sources. Inspect per-file figures when interpreting it. It excludes the separate CLI, recovery and live test processes.

```sh
(cd tests && alr exec -- gprbuild -P tests.gpr -j4 -p --subdirs=proton-cov \
  backup_proton_native_tests.adb -cargs:Ada -O1 -g0 --coverage -largs --coverage)
BACKUP_TEST_SODIUM=1 ./tests/bin/proton-cov/backup_proton_native_tests
alr exec -- gcov -b -n obj/linux/development/proton-cov/{backup-proton_trees,proton_drive*}.gcno \
  tests/obj/linux/development/proton-cov/backup_proton_native_tests.gcno
```

The scheduled live round trip is off by default. To enable it, use a dedicated disposable account and set the repository variable `PROTON_LIVE_TESTS` to `enabled`. Store the base64-encoded encrypted native session in `PROTON_CI_SESSION_BASE64`, its local passphrase in `PROTON_CI_SESSION_KEY` and its mailbox password in `PROTON_CI_MAILBOX_PASSWORD` as Actions secrets. Together the secrets grant access to that account. The job restores and verifies an uploaded archive and leaves the remote files in a unique folder under `backup-ci/`. Refresh the stored session after expiration or token rotation. The runner discards its temporary copy. This check uses an existing session. Real browser CAPTCHA, physical security keys and delivery to another account require separate interactive validation.

### Interactive Proton sign-in and interoperability

Build the tests with Alire and run the live executable in a terminal on Linux, macOS or Windows. On Windows, append `.exe`. Use a disposable account. These commands connect to Proton and can send real verification messages. No Proton Drive CLI or pre-existing session is required.

```sh
./tests/bin/backup_proton_live_tests --live
./tests/bin/backup_proton_live_tests --live --require-security-key
./tests/bin/backup_proton_live_tests --live --require-captcha
./tests/bin/backup_proton_live_tests --live --compare Test/sample.zip ./sample.zip
```

The program prompts with echo disabled for the username, password and required verification inputs. It reports accepted methods only after successful login. It then asks for the mailbox password, unlocks My Files and attempts to revoke the new session on success or failure. No session file is written. If sign-out fails or the process is interrupted, review active sessions in the disposable account. A failed check exits nonzero.

* With `--require-security-key`, attach an enrolled key and install libfido2. The test selects the security key even when Proton offers an authenticator code. A login that used only a code fails the check.
* With `--require-captcha`, the test prefers CAPTCHA whenever offered with a supported verification URL. Complete it yourself and enter the returned token at the hidden prompt. Proton decides when to challenge. If no challenge appears, the check reports that CAPTCHA was not exercised. A browser that only delivers its result to a parent window cannot complete the manual handoff.
* Combine both requirements to test the same login. Put `--compare` last. Upload a known file with another Proton client first and retain an independent local copy. Give the remote path relative to My Files, then the local path. The test checks a verified revision against the local bytes without publishing or modifying remote files. To check mismatch handling, use an intentionally different local copy and expect a failed comparison.

CI tests the noninteractive rejection path on all three platforms. The Linux native fixture exercises method selection and reset of the login report after failure. The interactive checks require a human and never run with repository secrets.

### Native protocol fixtures

The native multipart restore tests assemble a 32 MiB part and a one-byte tail. They check the digest, missing completion records, excessive part counts, short and missing parts, corruption, cleanup and existing output protection.

The simulated FIDO2 device checks the challenge and origin. The tests verify serialization of the selected credential and reject an untrusted relying party, wrong relying-party hash, unknown credential, missing touch and missing user verification. The live client uses libfido2. The test device supplies fixture data and no physical signature is verified by a server.

The native Proton fixture tests share creation, external invitations, public link creation and updates, verification-token retries, rejection of foreign hardware-key relying parties, protected AES-128 and AES-192 key packets and skipped symbolic links. It checks Merkle inclusion and absence against a fixed root. Run `BACKUP_TEST_SODIUM=1 tests/bin/backup_proton_native_tests` with libsodium installed to include the draft-10 VRF verification vector. No hardware touch, public link publication or real invitation occurs in these tests. Live testing requires a disposable account, a real key for FIDO2 and an independently trusted epoch and tree hash for key transparency.

The native fixture exercises private credential files, parallel reads and writes, sparse upload recovery, failed storage requests, offline queue recovery during listing and transfers, rejection of tampered and cross-tree listings, restart with unchanged and changed event cursors, directory and digest reuse, replacement of a file with identical bytes and ignore-rule invalidation, symmetric ignore rules, directly shared file downloads, read-only shared restores with separate recipient and signer keys, rejection of wrong keys and signer emails, guarded shared-folder uploads and revisions, member and invitation changes with readback checks, paginated incoming invitation rejection, invitation creation and acceptance with pinned keys, a known OpenPGP.js certificate fingerprint, address lookup with encoded query characters, signed key list verification with the [Proton mixed v4/v6 test vector](https://github.com/ProtonMail/WebClients/blob/main/packages/key-transparency/tests/verifyKeys.test.ts), v4 and v6 AES-GCM private keys with Argon2id and iterated SHA-256 or SHA-512, rejection of altered authentication tags and excessive Argon2 memory requests, v6 CFB private key unlock with SHA-256 and SHA-512 protection, wrong passwords and damaged bindings, salted v6 signatures, X25519 session key decryption, ZIP, ZLIB and BZip2 OpenPGP block read and write tests, signed compression preferences on v4 and v6 keys, inheritance after reopening child keys, uncompressed fallback after a modified v4 identity, small-block fallback, encrypted block signatures with a pinned share creator, rejection of a swapped cached-block signature, empty signatures, mismatched signer emails and modified file bytes, compressed tokens, partial lengths on encrypted, compressed and literal packets, zero-length final fragments, padded messages and v6 certificates, rejection of missing terminators, undersized first fragments, excess padding and truncated, trailing, nested and oversized compressed payloads, anonymous v3 and v6 recipients, multiple recipient selection, the 32-packet limit, rejection of duplicate matches and mixed session versions, v6 invitation and content key round trips, v6 folder and child file generation with reopened keys, rejection of a parent passphrase for a child key, v4 generation under parents without a signed GCM preference, OCB and EAX key protection and partial final chunks checked against OpenSSL and libgcrypt fixtures, AES-GCM encrypted metadata and multi-chunk file blocks, byte comparisons with independently generated GCM, EAX and OCB packets, fresh salts on repeat writes, GCM invitation acceptance, invitation creation for each mode, inherited EAX and OCB key protection, rejection of recipients without compatible preferences, rejection of changed fingerprints, ciphertext and final tags before writing plaintext, v6 detached signatures, encrypted metadata signed by a v6 owner, mismatched one-pass salts, v6-signed invitations to a v4 recipient, outgoing X25519 invitation packets checked against an independent byte sequence, v6-only discovery, pinned certificate export, replay rejection with identical list data and an older signature, rejection of modified v6 direct signatures, mailbox certifications, subkeys, bindings and list co-signatures, rejection of older and conflicting lists after session reload, stale-session export protection, mismatched key flags, primary status, SHA-256 fingerprints, missing lists and unrelated signatures, fingerprint matching, export without replacement, rejection of disabled, unverified, duplicate and mismatched keys, bare keys, modified identities, revocation packets, expired certificates, rejection of wrong recipients, invalid signatures and repeated acceptance, public link revocation, active and inactive secondary user and address keys, restore after same-address key rotation, resuming an interrupted shared restore after recipient key rotation, rejection of checkpoints signed by inactive keys or an external creator, rejection of invalid secondary key tokens and enforcement of pinned signers, empty files, recursive sync, conflict preferences, keep-both collision handling, pause controls, guarded file and bottom-up folder deletes, local and remote file and folder renames, event cursor cache reuse, multi-page volume events, repeated cursors, batched subtree updates, cross-directory move events and fallback after a partial listing failure, and Trash listing with signed name verification, recovery and deletion. It signs and verifies a 16 MiB manifest and tests both SHA-256 and SHA-512 protection of secret keys. The size boundary test does not send a 2 TiB archive. For a live native test, see the [Proton compatibility instructions](PROTON_DRIVE.md#verification).

Run `tests/bin/backup_proton_native_tests` without any account credentials or installed Proton CLI. It checks the [Proton Go SRP test vector](https://github.com/ProtonMail/go-srp/blob/master/srp_test.go), simulated email and SMS verification, a rejected retry, unsupported CAPTCHA-only challenges, two-factor authentication and token rotation, session file protection and a synthetic OpenPGP key chain with paginated root and nested listings, relative paths in recursive output, a failed nested page, a folder cycle, a corrupt name hash, verified two-block downloads, storage URL rejection, token renewal, tampered manifests, corrupt blocks, encrypted cache reuse and destination protection. This suite does not contact Proton or validate live transfers.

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

The same fixture tests create-only folder and file requests, a two-block upload, rejection of a substituted verification key, signed manifest commit, corrupt readback detection and per-file Trash responses. Revision tests cover a missing file, a conflicting draft, a changed active revision, checkpoint isolation, and lost upload and commit replies. The tests check the 4 GiB layout change and 2 TiB limit. On Unix they also send the first encrypted block of a sparse file just over 4 GiB to the simulated transport. The native tests do not require Node.js or a Proton Drive CLI installation.

The watcher fixture verifies that a nested upload refreshes only its parent on the next unchanged event cursor, without a duplicate upload. It checks shallow root refreshes after a file upload and folder creation, recursive reads of new folders, reuse of unchanged folders and a full scan after a folder ID changes.

The shared restore fixture accepts a revision signed by an explicitly trusted contributor. It rejects missing and duplicate pins, a certificate for another address, a contributor signature on the share passphrase and a manifest attributed to the wrong signer before block access.

The shared upload fixture checks rejection of an incorrect creator, then creates and reopens locally signed folders under a pinned external root and performs a guarded upload. A separate rotation case verifies the new manifest against the primary key when only an older key decrypts the share.

The upload recovery fixture loses the acknowledgment for the first block and then the commit response. It rotates the primary address key after the first block, checks that an inactive original signer cannot resume, then inspects and completes the draft with the original signer active. Across retries it expects exactly one draft, two block uploads and one commit. It also checks lock contention, a same-size source change, a changed remote path, checkpoint tampering, an invalid remote block and cleanup after verification.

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
