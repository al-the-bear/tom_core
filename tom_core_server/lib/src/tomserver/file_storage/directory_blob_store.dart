/// The filesystem backend: a key is a path beneath a root directory.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'blob_store.dart';

/// A blob store over a directory tree on the local filesystem.
///
/// The backend that needs no infrastructure: a mounted volume, a container's
/// writable layer, a developer's `ztmp`. Keys become paths beneath [root], so
/// `2026/07/invoice.pdf` is a file two directories down — which makes the
/// stored blobs browsable with `ls`, and date partitioning a matter of how the
/// caller spells the key.
///
/// ## Where the metadata goes
///
/// A filesystem stores bytes and nothing else, so the media type and original
/// file name are written to a sidecar `<key>~meta` holding one JSON object.
/// The alternative — extended attributes — is not portable across the
/// filesystems this runs on (and is silently dropped by most copy tools), and
/// encoding the media type into the key would make the key un-chooseable by the
/// caller. A blob whose sidecar is missing still reads back: [describe] falls
/// back to the file's size and mtime with a generic media type, so a directory
/// populated by `scp` is usable.
///
/// ## The bookkeeping is out of the caller's reach
///
/// Both auxiliary files — the [metadataSuffix] sidecar and the [partialSuffix]
/// a write is staged in — hang off [TomBlobStore.auxiliaryMarker], a character
/// the shared key grammar cannot produce. That is the whole of the guarantee,
/// and it is why the marker is not a matter of taste: with a spellable suffix
/// such as `.meta`, one caller's perfectly valid key named another caller's
/// bookkeeping, and the two of them destroyed each other's data without either
/// doing anything wrong. `put('a')` followed by `put('a.meta')` cost the first
/// blob its media type; `delete('a')` then deleted the second blob outright and
/// reported success.
///
/// Note that the *keys* are not restricted: `a.meta` remains a perfectly good
/// key and stores a perfectly ordinary blob. Refusing it here would have made
/// the accepted key space depend on which backend is configured — the same key
/// working on S3 and failing on disk — and the stores would stop being drop-in
/// replacements for one another.
///
/// ## What a failed write leaves behind
///
/// [put] stages into a sibling [partialSuffix] file and renames it into place,
/// so the rename is the commit — and therefore the line that decides what a
/// later failure has to clean up. Before it, the leftover is the partial and
/// the key still holds whatever it held; after it, the partial is gone and the
/// leftover is the new blob. The rollback deletes whichever of the two exists,
/// which gives the honest guarantee:
///
/// - a failure **before** the rename leaves the previous content intact;
/// - a failure **after** it leaves the key empty.
///
/// The second half is the best a rename-based commit can offer, because the
/// rename is itself the destructive step — the previous blob is gone the
/// instant the new one is in place, and there is nothing left to restore. Only
/// the sidecar write happens after it, and it is not tolerated silently: see
/// [put].
///
/// Every failure here is a [TomStorageException] carrying the original
/// `FileSystemException` as its `rootException`, per
/// [TomBlobStoreOperation].
class TomDirectoryBlobStore extends TomBlobStore {
  /// Creates a store rooted at [root]; the directory is created on first write.
  ///
  /// A key's lock file older than [staleLockAfter] is taken for a holder that
  /// died; a commit that cannot take the lock within [lockTimeout] fails.
  TomDirectoryBlobStore(
    this.root, {
    this.staleLockAfter = const Duration(seconds: 30),
    this.lockTimeout = const Duration(seconds: 60),
  });

  /// Creates a store rooted at [path].
  TomDirectoryBlobStore.at(
    String path, {
    this.staleLockAfter = const Duration(seconds: 30),
    this.lockTimeout = const Duration(seconds: 60),
  }) : root = Directory(path);

  /// The directory every key resolves beneath.
  final Directory root;

  /// The sidecar suffix, holding one JSON object per blob.
  ///
  /// Hung off [TomBlobStore.auxiliaryMarker], which no valid key can contain,
  /// so the sidecar is unreachable from the key space rather than merely
  /// unlikely to be hit. Adjacent to its blob rather than in a parallel
  /// `root/.meta/` tree: that keeps the directory browsable with `ls`, and it
  /// would not have helped anyway — `.meta` is a valid key *segment*, so the
  /// key `.meta/a` would collide in turn.
  static const String metadataSuffix = '${TomBlobStore.auxiliaryMarker}meta';

  /// The suffix a write or a copy stages under before renaming into place,
  /// followed by a name of the write's own (`<key>~part.<random>`), so two
  /// writers of one key never share a staging file.
  static const String partialSuffix = '${TomBlobStore.auxiliaryMarker}part';

  /// The suffix of a key's lock file. A commit of the key — the version check
  /// of a conditional write, the rename into place, the sidecar; a copy's
  /// commit onto it, and a move's onto it or off it — creates it
  /// exclusively and removes it after: one holder at a time across processes
  /// and isolates alike, which an operating-system file lock (owned by the
  /// process) is not.
  static const String lockSuffix = '${TomBlobStore.auxiliaryMarker}lock';

  /// How old a lock file may be before it is taken for a holder that died: a
  /// commit renames one file and writes one small sidecar.
  final Duration staleLockAfter;

  /// How long a commit waits for a key's lock before failing with
  /// `storage.directory.lock_timeout`.
  final Duration lockTimeout;

  static final Random _random = Random.secure();

  /// A fresh version: 128 random bits, hex.
  static String _newVersion() => [
    for (var i = 0; i < 16; i++)
      _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();

  /// [body] holding [key]'s lock file.
  Future<T> _locked<T>(String key, Future<T> Function() body) async {
    final file = _fileFor(key);
    await file.parent.create(recursive: true);
    final lock = File('${file.path}$lockSuffix');
    final deadline = tomSystemNow().add(lockTimeout);
    var pause = 1;
    while (true) {
      try {
        await lock.create(exclusive: true);
        break;
      } on PathExistsException {
        // Why the exception's type and not a look at the lock file: only a
        // lock held at the instant of the create is waited for, and the holder
        // may release it before any later look. Any other failure — a
        // read-only directory, a full disk — is the write's, and propagates.
        final modified = await lock.lastModified().then<DateTime?>(
          (m) => m,
          onError: (Object _) => null,
        );
        if (modified != null &&
            tomSystemNow().difference(modified) > staleLockAfter) {
          await lock.delete().catchError((Object _) => lock);
          continue;
        }
        if (tomSystemNow().isAfter(deadline)) {
          throw TomStorageException(
            'storage.directory.lock_timeout',
            'The stored file is locked by another writer.',
            parameters: {'key': key},
          );
        }
        await Future<void>.delayed(Duration(milliseconds: pause));
        if (pause < 20) pause *= 2;
      }
    }
    try {
      return await body();
    } finally {
      await lock.delete().catchError((Object _) => lock);
    }
  }

  /// Conditional writes: the version is recorded in the sidecar, fresh on
  /// every write. The new bytes are staged first; the version check, the
  /// rename into place and the sidecar happen under the key's lock.
  @override
  bool get supportsConditionalWrites => true;

  @override
  bool get supportsConditionalDelete => true;

  @override
  Future<TomVersionedBlob?> doDescribeVersioned(String key) =>
      _locked(key, () async {
        final described = await doDescribe(key);
        if (described == null) return null;
        return TomVersionedBlob(
          blob: described,
          version: await _versionOf(_fileFor(key)),
        );
      });

  @override
  Future<({Uint8List bytes, String version})?> doGetVersioned(String key) =>
      _locked(key, () async {
        final file = _fileFor(key);
        if (!file.existsSync()) return null;
        return (
          bytes: await file.readAsBytes(),
          version: await _versionOf(file),
        );
      });

  @override
  Future<String> doPutConditional(
    String key,
    List<int> bytes, {
    String? ifMatch,
    required String mediaType,
  }) async {
    final stored = await _write(
      key,
      Stream.value(bytes),
      mediaType: mediaType,
      fileName: null,
      precondition: (file) async {
        final present = file.existsSync();
        return ifMatch == null
            ? !present
            : present && await _versionOf(file) == ifMatch;
      },
    );
    return stored.version;
  }

  @override
  Future<void> doDeleteIfMatch(String key, String version) =>
      _locked(key, () async {
        final file = _fileFor(key);
        if (!file.existsSync() || await _versionOf(file) != version) {
          throw TomBlobStore.preconditionFailed(key);
        }
        await _remove(file);
      });

  /// The version of [file]: the sidecar's, else — a blob written before
  /// versions were recorded, or by something else — one derived from its
  /// size and modification time, which a later write changes.
  Future<String> _versionOf(File file) async {
    final recorded = (await _readMetadata(file))?['version'];
    if (recorded is String && recorded.isNotEmpty) return recorded;
    final stat = await file.stat();
    return 'stat-${stat.size}-${stat.modified.microsecondsSinceEpoch}';
  }

  @override
  Future<TomStoredBlob> doPut({
    required String key,
    required Stream<List<int>> bytes,
    String mediaType = TomStoredBlob.defaultMediaType,
    String? fileName,
  }) async =>
      (await _write(key, bytes, mediaType: mediaType, fileName: fileName)).blob;

  /// Stages [bytes] beside [key]'s file under a name of its own, then —
  /// holding the key's lock, and only if [precondition] holds — renames them
  /// into place and writes the sidecar with a fresh version.
  Future<TomVersionedBlob> _write(
    String key,
    Stream<List<int>> bytes, {
    required String mediaType,
    required String? fileName,
    Future<bool> Function(File file)? precondition,
  }) async {
    final file = _fileFor(key);

    // Written under a sibling name and renamed on success. A rename within one
    // filesystem is atomic, so a reader either sees the previous blob or the
    // complete new one — never the half of it that had been flushed when the
    // upload connection dropped. The name is the write's own, so two writers
    // of one key stage side by side and only the commit is serialized.
    final partial = File('${file.path}$partialSuffix.${_newVersion()}');
    var written = 0;
    // Hashed on the same pass that writes: the chunks are already flowing
    // through this `map`, so the digest costs no second read of the file.
    final digest = TomBlobDigest();
    // Whether the rename has happened, which is what decides *what the residue
    // is* if a later step fails. Before it, the leftover is the partial and the
    // previous blob is untouched; after it, there is no partial and the
    // leftover is the new blob itself.
    var committed = false;
    IOSink? sink;
    try {
      await file.parent.create(recursive: true);
      sink = partial.openWrite();
      await sink.addStream(
        bytes.map((chunk) {
          written += chunk.length;
          digest.add(chunk);
          return chunk;
        }),
      );
      await sink.flush();
      // Inside the guard, all three of them. `close` is where the buffer is
      // actually flushed, so it is where a full disk surfaces; `rename` fails
      // on a cross-device root, a read-only mount or a target occupied by a
      // directory; the sidecar write fails for the same reasons the blob write
      // does. Outside, each of them escaped as a raw `FileSystemException` and
      // left behind exactly the residue this rollback exists to prevent.
      await sink.close();
      sink = null;
      final descriptor = TomStoredBlob(
        key: key,
        mediaType: mediaType,
        byteCount: written,
        storedAt: tomNow(),
        digest: digest.close(),
        fileName: fileName,
        location: file.absolute.uri,
      );
      return await _locked(key, () async {
        if (precondition != null && !await precondition(file)) {
          throw TomBlobStore.preconditionFailed(key);
        }
        await partial.rename(file.path);
        committed = true;
        // After the rename: the blob is the thing that must be complete, and
        // a sidecar written first would describe a file that does not exist
        // yet.
        //
        // A failure here is *not* tolerated even though a blob without a
        // sidecar reads back fine (see the class comment). `put` is about to
        // return a descriptor naming a media type and a file name that a later
        // `describe` would contradict — and it will not return at all, so the
        // caller is entitled to assume nothing was stored.
        final version = _newVersion();
        await _writeMetadata(file, descriptor, version: version);
        return TomVersionedBlob(blob: descriptor, version: version);
      });
    } on Object catch (error, stack) {
      await sink?.close().catchError((Object _) {});
      final residue = committed ? file : partial;
      await residue.delete().catchError((Object _) => residue);
      // Rethrown rather than wrapped: [TomBlobStore.put] names the operation.
      // This block exists for the rollback, and having done it must not swallow
      // what caused it.
      Error.throwWithStackTrace(error, stack);
    }
  }

  @override
  Stream<List<int>> doGet(String key) async* {
    final file = _fileFor(key);
    if (!file.existsSync()) throw TomBlobStore.notFound(key);
    // `yield*` is safe for the same reason it is in the S3 backend: the errors
    // `openRead` raises after the first bytes — a disk that goes away, a file
    // truncated under the reader — are translated by [TomBlobStore.get], which
    // consumes this with `await for` inside its `try` rather than forwarding it.
    yield* file.openRead();
  }

  @override
  Stream<List<int>> doGetRange(String key, TomBlobRange range) async* {
    final file = _fileFor(key);
    if (!file.existsSync()) throw TomBlobStore.notFound(key);
    // A real seek: `openRead` takes the offsets straight to the file
    // descriptor, so a request for the last megabyte of a gigabyte reads a
    // megabyte. The inherited default would read the gigabyte and throw away
    // all but the tail.
    yield* file.openRead(range.start, range.endExclusive);
  }

  @override
  Future<TomStoredBlob?> doDescribe(String key) async {
    final file = _fileFor(key);
    if (!file.existsSync()) return null;
    final stat = await file.stat();
    final meta = await _readMetadata(file);
    return TomStoredBlob(
      key: key,
      mediaType:
          meta?['mediaType'] as String? ?? TomStoredBlob.defaultMediaType,
      byteCount: stat.size,
      storedAt: stat.modified,
      // Read back rather than recomputed. `describe` is the cheap question —
      // one `stat` and one small file — and hashing here would turn it into a
      // full read of a blob the caller may not want. A file this store did not
      // write has no sidecar and so no digest, which is what
      // `TomStoredBlob.unknownDigest` is for.
      digest: meta?['digest'] as String? ?? TomStoredBlob.unknownDigest,
      fileName: meta?['fileName'] as String?,
      location: file.absolute.uri,
    );
  }

  /// Whether [key] is *visible* — see the note below on what that excludes.
  ///
  /// [TomBlobStore.exists] translates whatever this throws, but on this backend
  /// it has nothing to translate: `File.exists` cannot fail. `dart:io` answers
  /// it from a `stat` and maps every failure of that `stat` — permission denied
  /// on a parent directory, a symlink loop, an over-long name, a dead NFS mount
  /// — to plain `false`.
  ///
  /// The consequence is the caller's to know: on this backend a blob the
  /// process is not *allowed* to see is reported absent rather than as a probe
  /// failure, and `exists` therefore means "visible to this process", not "not
  /// present in storage". It cannot be fixed from here — `File.stat` swallows
  /// the same errors the same way, and `dart:io` exposes no errno to tell
  /// `ENOENT` from `EACCES`. [doDescribe] does reach real I/O (it reads the
  /// sidecar) and so a probe through [TomBlobStore.describe] does report
  /// [TomBlobStoreOperation.probe] failures; a caller that must tell the two
  /// apart should ask it instead.
  @override
  Future<bool> doExists(String key) => _fileFor(key).exists();

  @override
  bool get supportsPrefixDelete => true;

  @override
  Future<int> doDeletePrefix(String prefix) async {
    // A key is a path here, so a prefix is a directory — and removing a
    // directory tree is one syscall per entry rather than one round trip per
    // blob. The prefix may also name a single blob, which is the segment rule
    // read the other way: `2026/07/a.pdf` is under itself.
    final asFile = _fileFor(prefix);
    if (asFile.existsSync()) {
      await doDelete(prefix);
      return 1;
    }
    final directory = Directory(p.join(root.path, prefix));
    if (!directory.existsSync()) return 0;
    // Counted before the tree goes, and counting *blobs*: the sidecars and any
    // staging file left by an interrupted write are bookkeeping this store
    // invented, and reporting them would tell a retention pass it reclaimed
    // three times what it did.
    final blobs = directory
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => !file.path.contains(TomBlobStore.auxiliaryMarker))
        .length;
    await directory.delete(recursive: true);
    return blobs;
  }

  @override
  Future<bool> doDelete(String key) => _locked(key, () async {
    final file = _fileFor(key);
    if (!file.existsSync()) return false;
    await _remove(file);
    return true;
  });

  Future<void> _remove(File file) async {
    await file.delete();
    final meta = _metadataFileFor(file);
    if (meta.existsSync()) await meta.delete();
  }

  @override
  Future<TomStoredBlob> doCopy(String fromKey, String toKey) async {
    final source = _fileFor(fromKey);
    if (!source.existsSync()) throw TomBlobStore.notFound(fromKey);
    final target = _fileFor(toKey);
    await target.parent.create(recursive: true);

    // Staged and renamed, the protocol `doPut` uses and for the same reasons:
    // a copy interrupted half way must not leave a truncated blob under a key
    // that already held a complete one, the staging name is the copy's own so
    // two copies to one key stage side by side, and only the commit — the
    // sidecar and the rename — holds the destination's lock, so a conditional
    // write cannot slip between its version check and its rename.
    final partial = File('${target.path}$partialSuffix.${_newVersion()}');
    try {
      await source.copy(partial.path);
      return await _locked(toKey, () async {
        // The sidecar before the rename, so the blob is never visible without
        // the media type that says how to serve it. It is the source's, with a
        // version of its own: a copy is a write of the destination, and a
        // conditional write holding the destination's version from before
        // must lose. The destination's own sidecar is replaced either way, so
        // it cannot survive its bytes and describe the wrong blob.
        await _writeSidecarOf(source, target);
        await partial.rename(target.path);
        final described = await doDescribe(toKey);
        if (described == null) throw TomBlobStore.notFound(toKey);
        return described;
      });
    } on Object {
      if (partial.existsSync()) await partial.delete();
      rethrow;
    }
  }

  @override
  Future<TomStoredBlob> doMove(String fromKey, String toKey) =>
      // Both keys' locks: the move writes the destination and removes the
      // source, each of which a write or delete of that key does under its
      // lock. Taken in key order, so two moves in opposite directions cannot
      // each hold one and wait for the other.
      _lockedBoth(fromKey, toKey, () => _move(fromKey, toKey));

  /// [body] holding the locks of [a] and [b], the smaller key's first.
  Future<T> _lockedBoth<T>(String a, String b, Future<T> Function() body) {
    final (first, second) = a.compareTo(b) <= 0 ? (a, b) : (b, a);
    return _locked(first, () => _locked(second, body));
  }

  Future<TomStoredBlob> _move(String fromKey, String toKey) async {
    final source = _fileFor(fromKey);
    if (!source.existsSync()) throw TomBlobStore.notFound(fromKey);
    final target = _fileFor(toKey);
    await target.parent.create(recursive: true);

    // A rename, not a copy and a delete: within one filesystem it moves no
    // bytes and is atomic, which makes a re-partitioning of a terabyte of blobs
    // a metadata operation. The sidecar goes first, so the window in which the
    // two disagree holds a blob whose metadata has already arrived rather than
    // one whose metadata is still elsewhere. It carries a fresh version — the
    // move is a write of the destination — and the source's sidecar goes with
    // the source.
    await _writeSidecarOf(source, target);
    final meta = _metadataFileFor(source);
    await source.rename(target.path);
    if (meta.existsSync()) await meta.delete();

    final described = await doDescribe(toKey);
    if (described == null) throw TomBlobStore.notFound(toKey);
    return described;
  }

  File _metadataFileFor(File file) => File('${file.path}$metadataSuffix');

  /// Writes [target]'s sidecar as [source]'s with a fresh version: media
  /// type, digest and file name as the source records them (none when it has
  /// no readable sidecar).
  Future<void> _writeSidecarOf(File source, File target) async {
    final meta = {...?await _readMetadata(source), 'version': _newVersion()};
    await _metadataFileFor(target).writeAsString(jsonEncode(meta), flush: true);
  }

  Future<void> _writeMetadata(
    File file,
    TomStoredBlob descriptor, {
    required String version,
  }) async {
    await _metadataFileFor(file).writeAsString(
      jsonEncode({
        'version': version,
        'mediaType': descriptor.mediaType,
        if (descriptor.hasDigest) 'digest': descriptor.digest,
        if (descriptor.fileName != null) 'fileName': descriptor.fileName,
      }),
      flush: true,
    );
  }

  Future<Map<String, Object?>?> _readMetadata(File file) async {
    final meta = _metadataFileFor(file);
    if (!meta.existsSync()) return null;
    try {
      final decoded = jsonDecode(await meta.readAsString());
      return decoded is Map<String, Object?> ? decoded : null;
    } on FormatException {
      // A corrupt sidecar is not a reason to refuse the blob: the bytes are the
      // payload and the metadata is a convenience. `describe` falls back.
      return null;
    }
  }

  /// The file [key] names, having checked that it stays under [root].
  File _fileFor(String key) =>
      File(p.join(root.path, TomBlobStore.validateKey(key)));

  @override
  String toString() => 'TomDirectoryBlobStore(${root.path})';
}
