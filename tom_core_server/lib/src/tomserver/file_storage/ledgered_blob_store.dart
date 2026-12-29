/// A blob store whose every key is recorded, in front of any backend.
///
/// A blob store cannot list itself — deliberately, see [TomBlobStore] — so a
/// key written and never referred to by a row is found by nothing, unless
/// something recorded it. [TomDeduplicatingBlobStore] records its keys in its
/// [TomBlobLedger] as part of deduplicating; [TomLedgeredBlobStore] records
/// them and does nothing else: the bytes stay in the backend under their own
/// key, and the ledger only says which keys exist and when each was written.
/// That record is what `TomBlobOrphanSweep` walks.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'blob_ledger.dart';
import 'blob_store.dart';

/// A [TomBlobStore] in front of [backend] that records every key it writes in
/// [ledger], so the keys can be walked ([TomKeyLedgeredBlobStore]).
///
/// Every write, copy and move records the key it writes; every delete, move
/// and prefix delete removes what it removes. A write records its key before
/// the bytes are written, so a process that stops in between leaves a recorded
/// key with nothing behind it — which a sweep deletes, and a delete of a key
/// with no blob removes from the ledger — rather than bytes nothing recorded.
///
/// Only what is written through this store is recorded: give it a ledger of
/// its own, and write to the backend through it alone. A blob already in the
/// backend before the store was put in front of it is not recorded. Conditional
/// writes are not offered: the ledger could not be kept in step with them.
class TomLedgeredBlobStore extends TomBlobStore
    implements TomKeyLedgeredBlobStore {
  /// A store keeping its bytes in [backend] and its keys in [ledger]; [clock]
  /// is the time a key is stamped with.
  TomLedgeredBlobStore({
    required this.backend,
    required this.ledger,
    DateTime Function()? clock,
  }) : _clock = clock ?? tomNow;

  /// Where the bytes are stored, each under its own key.
  final TomBlobStore backend;

  /// The record of the keys.
  @override
  final TomBlobLedger ledger;

  final DateTime Function() _clock;

  @override
  bool get supportsPrefixDelete => backend.supportsPrefixDelete;

  @override
  Future<TomStoredBlob> doPut({
    required String key,
    required Stream<List<int>> bytes,
    String mediaType = TomStoredBlob.defaultMediaType,
    String? fileName,
  }) async {
    final previous = await ledger.find(key);
    // Recorded first, so a write that never finishes leaves a key a sweep
    // finds rather than bytes nothing knows of.
    await ledger.record(
      _entryOf(
        TomStoredBlob(
          key: key,
          mediaType: mediaType,
          byteCount: 0,
          storedAt: _clock(),
          fileName: fileName,
        ),
      ),
    );
    final TomStoredBlob stored;
    try {
      stored = await backend.put(
        key: key,
        bytes: bytes,
        mediaType: mediaType,
        fileName: fileName,
      );
    } on Object {
      // The backend left what was there before; so does the ledger.
      if (previous == null) {
        await ledger.remove(key);
      } else {
        await ledger.record(previous);
      }
      rethrow;
    }
    await ledger.record(_entryOf(stored));
    return stored;
  }

  @override
  Stream<List<int>> doGet(String key) => backend.get(key);

  @override
  Stream<List<int>> doGetRange(String key, TomBlobRange range) =>
      backend.get(key, range: range);

  @override
  Future<TomStoredBlob?> doDescribe(String key) => backend.describe(key);

  @override
  Future<bool> doExists(String key) => backend.exists(key);

  /// Deletes the bytes and the key's record — the record also when the backend
  /// held nothing under it, which is how a write that never finished is
  /// cleared.
  @override
  Future<bool> doDelete(String key) async {
    final deleted = await backend.delete(key);
    await ledger.remove(key);
    return deleted;
  }

  @override
  Future<int> doDeletePrefix(String prefix) async {
    final deleted = await backend.deletePrefix(prefix);
    await ledger.removePrefix(prefix);
    return deleted;
  }

  @override
  Future<TomStoredBlob> doCopy(String fromKey, String toKey) async {
    final copied = await backend.copy(fromKey, toKey);
    await ledger.record(_entryOf(copied));
    return copied;
  }

  @override
  Future<TomStoredBlob> doMove(String fromKey, String toKey) async {
    final moved = await backend.move(fromKey, toKey);
    await ledger.record(_entryOf(moved));
    await ledger.remove(fromKey);
    return moved;
  }

  /// Nothing to reclaim: a delete removes the bytes with the key. Answers 0.
  @override
  Future<int> reclaim({DateTime? now, int batchSize = 500}) async => 0;

  @override
  Future<void> close() => backend.close();

  /// The ledger entry of [blob]: owned by no one, its bytes under its own key,
  /// stamped with the store's clock.
  TomBlobLedgerEntry _entryOf(TomStoredBlob blob) => TomBlobLedgerEntry(
    key: blob.key,
    owner: '',
    digest: blob.digest,
    contentKey: blob.key,
    byteCount: blob.byteCount,
    mediaType: blob.mediaType,
    fileName: blob.fileName,
    storedAt: _clock(),
  );
}
