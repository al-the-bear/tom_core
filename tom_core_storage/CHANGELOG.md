# Changelog

## 0.1.9

- **Linux: the Secret Service through libsecret, called with FFI.**
  `TomDesktopSecretStore` no longer runs `secret-tool`, a package most
  desktops do not install, so the store answered "not available" on them;
  `TomLinuxSecretService` calls `libsecret-1.so.0` directly, each call on an
  isolate of its own under the store's timeout. Items are found by the
  attributes `service` and `handle`, as `secret-tool` writes them, so items
  kept through the tool are read and replaced alike.
- **Removed:** `TomDesktopSecretStore`'s `secretToolExecutable` parameter.
- The README shows how a headless Linux machine provides a Secret Service
  (`dbus-run-session` and an unlocked gnome-keyring).

## 0.1.8

- **macOS: a program keeps its secrets in one keychain item it makes
  itself.** `TomMacKeychainItem` writes a program's secrets into one
  generic-password item made with `SecItemAdd` (through FFI), whose access
  list trusts that program alone: another program of the user, `security`
  included, gets the system's prompt instead of a silent read.
  `TomMacKeychainItemStore` is the `TomSecretStore` over it;
  `TomMacLegacyKeychain` reads and deletes the items the `security` command
  line made.
- `TomDesktopSecretStore` uses it on macOS by default (`macAccount`,
  default `<service>.program.<executable>`, `macLabel`, `macKeychainPath`).
  An item it kept with `security` before is moved into the program's item
  when it is asked for, and deleted there (`macOwns` picks the handles that
  are this program's); `macSecurityCommand: true` keeps the old behaviour.

## 0.1.7

- `TomAesGcmCacheCipher` seals with tom_crypto's `TomAead.aes256Gcm`
  (tom_crypto 1.12.0) instead of pointycastle's GCM. A sealed file is the same
  bytes, `nonce (12) ‖ ciphertext ‖ tag (16)`, so cache files sealed before
  still open; a refused file is still a `FormatException`.

## 0.1.6

- `TomAssetTypes.otherKind` and `otherExtension`: a registry may file every
  MIME type it does not name as one kind (an attachment's file), stored as
  `<id>.<otherExtension>`; `TomAssetBundleLayout.historical` brings such an
  asset back as `tomAssetUnknownMime`, since its file name names no type.

## 0.1.5

- A single-file save to GitHub no longer reads the tree after the write when
  the branch's listing is held: the new tree is computed from it
  (`GitHubTree.withBlob`) and taken when its id is the one GitHub answered,
  else read as before. A save is then the one write request (about 1.4 s
  live). Needs `tom_github_api` 1.6.1.

## 0.1.4

### Changed

- **A single-file save to GitHub is one request.** `TomGitHubStorage.commit`
  writes a changeset that replaces a whole single-file container of at most
  `singleFileCommitLimit` (4 MiB) with one `PUT /contents/{path}` naming the
  blob it replaces, without reading the branch first: GitHub's per-path
  compare-and-swap refuses it when the document moved, which is reported as
  `TomCasConflictException` as before; a change of another document on the
  branch does not stop it. A save of a small vault takes about 1.8 s in
  place of about 8 (blob, tree, commit and ref writes a second apart, with
  three reads before them). Larger containers, multi-file changesets, a
  branch that does not exist yet take the git data
  path as before. The commit names `committer` as on that path. Needs
  `tom_github_api` 1.6.0.

### Added

- **`TomStorageFileSystem`** (`file_system.dart`): the files of one storage
  container as a `TomFileSystem` (`tom_file_system`), for editors that take
  their storage as a file system. Read, write, create, rename and delete by
  URI over every tier; a revision is the content hash, a write against a moved
  revision is refused with `TomFileConflict`, and a commit that lost the
  container's compare-and-swap only to a change of another file is retried.
  Watch and trash are not supported. New dependency `tom_file_system`; the
  SDK floor rises to 3.10.8, `tom_file_system`'s.

## 0.1.3

### Added

- **`TomGatedSecretStore`** (`settings.dart`): device secrets released only
  after the OS's own check (Touch ID, Face ID, a fingerprint, Windows Hello,
  the passcode) — `availability()` (`TomGatedAvailability`: none,
  biometric, passcode, gate-only), `write(handle, secret, {lifetime,
  reason})`, `read(handle, reason:)` with the prompt, `delete`; failures as
  `TomGatedSecretStoreException` of kind cancelled, lockedOut, invalidated,
  unavailable or failed, never a miss and never the secret. The port of
  `tom_biometric_storage`; `TomInMemoryGatedSecretStore` for tests.

## 0.1.2

### Added

- **`TomDesktopSecretStore`** (`io.dart`): a `TomSecretStore` over the OS
  keychain for programs without Flutter — the macOS login keychain through
  `/usr/bin/security` (the secret goes on its standard input), libsecret
  through `secret-tool`, the Windows Credential Manager through FFI — with a
  timeout on every call.
- **`TomSecretStoreAvailability`**: `isAvailable()` for a store that may be
  locked or absent in the current session.

## 0.1.1

### Added

- **`TomGitHubStorage.committer`**: the author and committer its commits name
  (a `GitHubGitIdentity`, e.g. a device), instead of the token's owner. Needs
  `tom_github_api` 1.4.0.
- **`TomMediumFileStorage`**: single-file containers on a `TomBundleMedium`,
  one per locator under a prefix, with a compare-and-swap on the SHA-256 of
  the stored bytes — the storage a browser root has for a KDBX container in
  IndexedDB.

## 0.1.0

### Added

- **Settings and secrets, in `settings.dart`.** Formerly the package
  `tom_core_settings`, folded in before the first release:

  - **The device settings file.** `TomDeviceSettings`: plain YAML at a locator,
    read and committed through a `TomStorage`; an open registry of keys that is
    written back whole, so a key this build does not know survives; typed
    accessors for the settings-key handle, the log's path and level and the
    cache's quota and sealing; one serialized write queue, so concurrent writers
    never refuse each other; a malformed file reads as empty.
  - **The settings-key bootstrap.** `TomSettingsKeyBootstrap.ensure` mints one
    random secret per device into the platform secret store and records its
    handle in device settings, idempotently; a wiped keychain re-mints the
    secret under the same handle. A store that cannot be asked raises
    `TomSecretStoreException` with its `TomSecretStoreStep` and cause.
  - **The secret-store port.** `TomSecretStore` (a `TomCacheKeyStore`) and
    `TomInMemorySecretStore`.
  - **The key port.** `TomKeyMaterial`, `TomKeyRegistry` with
    `TomMemoryKeyRegistry`, `TomKeyStore` with `TomInMemoryKeyStore`.
  - **Identity and locations.** `TomIdentity`, `TomStorageLocation`,
    `TomLocationRegistry` with `TomInMemoryLocationRegistry`, and
    `TomLocationForgetting` with `TomLocationTraces` and `TomForgottenLocation`.

  These came from the Webwork app, where they carried the `Webwork` prefix; the
  bootstrap there also opened the KDBX settings container, which stays with the
  container binding.
- **A git backend.** `package:tom_core_storage/git.dart`: `TomGitStorage`
  over any git server that speaks smart HTTP, through `tom_git` and with no
  git binary — a local clone as the medium (`tomGitMemoryClones`, or
  `tomGitDirectoryClones` from `io.dart`), a head that is the document's
  object id in the branch tip, a commit that is a compare-and-swap on it and
  then a push, a lost race to another document's change rebuilt and pushed
  again, a lost race to this document's a `TomCasConflictException`, and
  `TomTokenRequiredException` / `TomTokenRejectedException` when the server
  asks for a credential. Locators are `TomGitLocator`:
  `git:<repository-url>[#<branch>]::<path>`, the repository `http(s):` or
  `file:`; an empty path is the repository root, which lists.
  With `openLocal` (`tomGitLocalRepositories` from `io.dart`) a `file:`
  locator is a repository in a folder on this device — a working repository,
  a linked worktree or a bare one — read and written in place, compare-and-
  swap on the branch under git's ref lock; a branch some working tree has
  checked out is read and never written.
- **A storage contract.** `test/support/storage_contract.dart`: what a
  caller may rely on from every backend, run against the local filesystem
  and the git backend.

- **Test support.** `package:tom_core_storage/testing.dart`: `TomMemoryRemote`,
  an in-memory compare-and-swap remote, and `TomMemoryStorage`, a per-device
  view onto it whose reads, writes, quota (`rateLimitedUntil`), key
  (`keyRequiredReason`) and replica lag (`TomStaleHead`) each fail on their
  own switch.
- **The asset store.** `TomAssetStore`: assets filed under the SHA-256 of
  their bytes (`TomAsset`), deduplicated, read on demand and verified then
  (`TomAssetCorruptException`), resolved as `TomAssetLive`,
  `TomAssetHistorical` or `TomAssetMissing`, ingested under a
  `TomObjectCeiling`, revived from history after an undo, copied between
  stores. The accepted types are the application's (`TomAssetTypes`: MIME type
  to extension and kind). `TomAssetBundleLayout` keeps a store in a
  `TomBundleMedium`: `assets/<id>.<ext>`, an append-only history folder, and
  the metadata map a manifest carries.
- **The storage port.** `TomStorage`: list, read a container's bytes or its
  files (`readBundle`, a lazy read-only view), `commit` a `TomChangeset`
  against an expected head (compare-and-swap), delete, and read heads one at a
  time or in a batch. Its failures are typed: `TomUnreachableException`,
  `TomContainerNotFoundException`, `TomCasConflictException`,
  `TomKeyRequiredException`, `TomRateLimitException` (with its
  `TomRateLimitKind`). `TomBackoffPolicy` states the waits a backend chooses
  when the remote names none; `TomCommitProgress` reports a long commit.
- **Keyed file media.** `TomBundleMedium` with `TomMemoryBundleMedium` (and its
  ZIP form), `TomReadOnlyBundleMedium` and `TomRecordingBundleMedium`, which
  turns writes into one changeset; `TomSeededStorage`, a read-only view with
  one container replaced.
- **Policies.** `TomObjectCeiling` (the tighter of a configured and a backend
  limit), Git-LFS pointer refusal (`TomLfsPointer`, `tomRefuseLfsPointer`),
  access tokens (`TomTokenSource`, `TomInMemoryTokenSource`), location
  prefixes (`tomLocationCovers`, `tomLongestLocationPrefix`).
- **A device-local cache** (`TomStorageCache` with `TomCachePolicy`,
  `TomCacheSettings`, `TomCacheScrub`) and **a durable offline commit journal**
  (`TomCommitJournal`, `TomMemoryCommitJournal`, `TomMediumCommitJournal`).
- **A GitHub repository as a backend** (`github.dart`): `TomGitHubStorage` —
  one save is one commit, compare-and-swap on the branch head, conditional
  reads, rate-limit waits (`tomGitHubWaitOf`), Git-LFS refusal, progress per
  object, an optional `commitMessagePrefix` — and its locator
  `TomGitHubLocator` in the default entry point.
- **Entry points of their own**: `io.dart` (`TomLocalFileSystemStorage`,
  `TomDirectoryBundleMedium`), `web.dart` (`tomOpenBrowserMedium` over
  IndexedDB) and `cipher.dart` (`TomAesGcmCacheCipher` over a
  `TomCacheKeyStore`).
- **A local commit always moves the head.** A file's head token is its size
  and its modification time to the millisecond, so a commit writes only once
  the clock is past the previous time of every file it replaces. Two
  same-size commits inside one millisecond otherwise left the head unchanged,
  and a device holding the older head could commit over the newer write.
