/// One object read with its version and written only if it is still that
/// version: [TomConditionalObjectStore].
library;

import 'dart:typed_data';

import 'blob_store.dart';

/// An object store that reads an object with its version (`ETag`) and writes
/// it only if it is still that version — the compare-and-swap that lets
/// several nodes keep one small shared document (an index, a clock setting)
/// without a lock.
///
/// [TomS3BlobStore] and [TomMemoryBlobStore] implement it.
abstract interface class TomConditionalObjectStore {
  /// The bytes of [key] with its version, or `null` when there is no object.
  Future<({Uint8List bytes, String etag})?> getVersioned(String key);

  /// Writes [bytes] at [key] only if the object is still the version
  /// [ifMatch] names, or with [ifAbsent] only if there is none; answers the
  /// new version. The writer that lost a race throws a [TomStorageException]
  /// whose key ends in `.precondition_failed` ([isLostRace]).
  Future<String> putConditional(
    String key,
    List<int> bytes, {
    String? ifMatch,
    bool ifAbsent = false,
    String mediaType = TomStoredBlob.defaultMediaType,
  });

  /// Whether [error] is a conditional write that lost to another writer.
  static bool isLostRace(Object error) =>
      error is TomStorageException &&
      error.key.endsWith('.precondition_failed');
}
