/// A blob store over one bucket of an object store: what a server asks of
/// the bucket itself at its start, and the listing of its keys.
///
/// Amazon S3 and everything that speaks its API ([TomS3BlobStore]) and
/// Google Cloud Storage's own API ([TomGcsBlobStore]) both answer it, so a
/// server that keeps its data in "a bucket" is written once against this
/// and configured with either.
library;

import 'blob_store.dart';

/// A [TomBlobStore] over one bucket, with conditional writes.
abstract class TomBucketBlobStore extends TomBlobStore {
  /// The default upload buffer bound of a bucket store: S3's multipart part
  /// size, Cloud Storage's resumable chunk size.
  static const int defaultPartSize = 8 * 1024 * 1024;

  /// The bucket every key resolves inside.
  String get bucket;

  /// Every key under [prefix] (a key or a key prefix of the caller's; a
  /// whole path segment: `2026/07` never lists `2026/070`), in the order the
  /// object store lists them.
  Future<List<String>> listKeys(String prefix);

  /// The bucket's versioning: `Enabled`, `Suspended`, or `null` when it is
  /// off (or was never turned on).
  Future<String?> bucketVersioning();

  /// Checks the bucket is there and the credentials may use it: throws a
  /// [TomStorageException] that [isNoSuchBucket] recognises when it is
  /// missing, one [isAccessDenied] recognises when the credentials are
  /// refused, else a request failure.
  Future<void> checkBucket();

  /// Whether [error] says the bucket does not exist, on any bucket store.
  static bool isNoSuchBucket(Object error) =>
      error is TomStorageException &&
      const {
        'storage.s3.no_such_bucket',
        'storage.gcs.no_such_bucket',
      }.contains(error.key);

  /// Whether [error] says the credentials are refused for the bucket, on any
  /// bucket store.
  static bool isAccessDenied(Object error) =>
      error is TomStorageException &&
      const {
        'storage.s3.access_denied',
        'storage.gcs.access_denied',
      }.contains(error.key);
}
