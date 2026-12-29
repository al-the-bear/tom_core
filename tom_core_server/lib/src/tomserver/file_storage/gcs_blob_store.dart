/// Google Cloud Storage over its own JSON API, authorised with OAuth access
/// tokens: the backend for a workload that runs in Google Cloud with a
/// service account (a Compute Engine instance, a GKE workload identity, a
/// Cloud Run service) and keeps no key anywhere.
///
/// [TomS3BlobStore] reaches Cloud Storage too, through its interoperability
/// endpoint, but only with an HMAC key of a service account: a key that is
/// kept somewhere and rotated by hand. This store takes its credentials from
/// a token source instead — `TomGoogleMetadataCredential` (the metadata
/// server, no key) or `TomGoogleServiceAccountCredential` (a key file) of
/// `tom_core_cloud_credentials` — asked before every request; the sources
/// cache a token until shortly before it expires.
///
/// ## Conditional writes
///
/// A version is the object's **generation**, which Cloud Storage changes on
/// every write. A conditional write is one upload with
/// `ifGenerationMatch=<generation>`, a create-only write
/// `ifGenerationMatch=0`, a conditional delete `DELETE` with the same
/// condition; the loser of a race gets `412`, which is
/// [TomBlobStore.preconditionFailed] here as on every backend.
///
/// ## How the upload streams
///
/// A body that ends within [TomGcsBlobStore.partSize] goes out as one
/// multipart upload, its metadata (the file name and the digest) and its
/// bytes in one request. A longer one is a **resumable upload**: the session
/// is opened with the metadata, each full buffer is sent as one chunk, and
/// the digest — known only at the end — is set by a metadata patch, as the
/// S3 store sets it with a copy onto itself. Memory is bounded by the part
/// size; a failure cancels the session, so a half-sent object never becomes
/// readable.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'blob_store.dart';
import 'bucket_blob_store.dart';

/// A blob store over a Google Cloud Storage bucket, authorised with OAuth
/// access tokens.
class TomGcsBlobStore extends TomBucketBlobStore {
  /// Creates a store for [bucket], each request authorised with the token
  /// [accessToken] answers at that moment (`TomGoogleMetadataCredential`'s
  /// `source`, for a workload identity).
  ///
  /// [endpoint] is the service root, [defaultEndpoint] by default (an
  /// emulator's address in a test). [partSize] is the upload buffer bound
  /// and the resumable upload's chunk size: a multiple of 256 KiB, as Cloud
  /// Storage requires of every chunk but the last. [keyPrefix] is joined in
  /// front of every key, so several stores can share one bucket.
  TomGcsBlobStore({
    required this.bucket,
    required Future<String> Function() accessToken,
    Uri? endpoint,
    this.partSize = defaultPartSize,
    this.keyPrefix,
    http.Client? client,
  }) : endpoint = endpoint ?? Uri.parse(defaultEndpoint),
       _token = accessToken,
       _client = client ?? TomResilientClient(http.Client()),
       _ownsClient = client == null {
    if (partSize < chunkGranularity || partSize % chunkGranularity != 0) {
      throw TomStorageException(
        'storage.gcs.part_size_invalid',
        'The configured part size is not a multiple of 256 KiB.',
        parameters: {'partSize': partSize, 'granularity': chunkGranularity},
      );
    }
    TomBlobStore.validateKeyPrefix(keyPrefix);
  }

  /// Cloud Storage's API root.
  static const String defaultEndpoint = 'https://storage.googleapis.com';

  /// The size every resumable chunk but the last must be a multiple of:
  /// 256 KiB, Cloud Storage's rule (a protocol constant, not a default).
  static const int chunkGranularity = 262144;

  /// The default upload buffer bound and chunk size.
  static const int defaultPartSize = TomBucketBlobStore.defaultPartSize;

  /// The custom metadata the original file name is kept under.
  static const String fileNameMetadata = 'filename';

  /// The custom metadata the digest is kept under.
  static const String digestMetadata = 'digest';

  /// The service root.
  final Uri endpoint;

  @override
  final String bucket;

  /// Bytes per resumable chunk, and the upload buffer bound.
  final int partSize;

  /// A prefix joined in front of every key, or null.
  final String? keyPrefix;

  final Future<String> Function() _token;
  final http.Client _client;
  final bool _ownsClient;

  // ── URLs ────────────────────────────────────────────────────────────────

  String get _root => endpoint.toString().replaceFirst(RegExp(r'/+$'), '');

  String _prefixed(String key) {
    if (keyPrefix == null) return key;
    final joined = '$keyPrefix/$key';
    if (joined.length > TomBlobStore.maxKeyLength) {
      throw TomStorageException(
        'storage.blob.invalid_key_prefix',
        'The configured key prefix is not a valid storage key prefix.',
        parameters: {'keyPrefix': keyPrefix, 'key': key},
      );
    }
    return joined;
  }

  // An object's name is one path segment of the URL: its slashes encoded.
  Uri _objectUri(String key, [Map<String, String> query = const {}]) =>
      Uri.parse(
        '$_root/storage/v1/b/${Uri.encodeComponent(bucket)}/o/'
        '${Uri.encodeComponent(_prefixed(key))}',
      ).replace(queryParameters: query.isEmpty ? null : query);

  Uri _uploadUri(Map<String, String> query) => Uri.parse(
    '$_root/upload/storage/v1/b/${Uri.encodeComponent(bucket)}/o',
  ).replace(queryParameters: query);

  Uri _bucketUri([Map<String, String> query = const {}]) => Uri.parse(
    '$_root/storage/v1/b/${Uri.encodeComponent(bucket)}',
  ).replace(queryParameters: query.isEmpty ? null : query);

  Uri _listUri(Map<String, String> query) => Uri.parse(
    '$_root/storage/v1/b/${Uri.encodeComponent(bucket)}/o',
  ).replace(queryParameters: query);

  // ── Requests ────────────────────────────────────────────────────────────

  Future<http.StreamedResponse> _stream(
    String method,
    Uri uri, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    final request = http.Request(method, uri)
      ..headers.addAll({
        'authorization': 'Bearer ${await _token()}',
        ...headers,
      });
    if (body != null) request.bodyBytes = body;
    return _client.send(request);
  }

  Future<http.Response> _send(
    String method,
    Uri uri, {
    required String operation,
    required String key,
    Map<String, String> headers = const {},
    List<int>? body,
    Set<int> allowed = const {},
  }) async {
    final response = await http.Response.fromStream(
      await _stream(method, uri, headers: headers, body: body),
    );
    if (response.statusCode >= 300 && !allowed.contains(response.statusCode)) {
      throw _failure(operation, key, response);
    }
    return response;
  }

  TomStorageException _failure(
    String operation,
    String key,
    http.Response response,
  ) => TomStorageException(
    'storage.gcs.request_failed',
    'The object store rejected the request.',
    parameters: {
      'operation': operation,
      'key': key,
      'status': response.statusCode,
      'message': _errorMessage(response.body),
    },
    autoLog: true,
  );

  static String _errorMessage(String body) {
    try {
      final json = jsonDecode(body);
      final error = json is Map ? json['error'] : null;
      if (error is Map) return '${error['message'] ?? ''}';
    } on FormatException {
      // Not JSON: the body as it came, cut.
    }
    return body.length > 200 ? body.substring(0, 200) : body;
  }

  static Map<String, Object?> _json(http.Response response) =>
      (jsonDecode(response.body) as Map).cast<String, Object?>();

  // ── Descriptors ─────────────────────────────────────────────────────────

  TomStoredBlob _describedBy(String key, Map<String, Object?> object) {
    final metadata = (object['metadata'] as Map?)?.cast<String, Object?>();
    final updated = DateTime.tryParse('${object['updated']}');
    return TomStoredBlob(
      key: key,
      mediaType:
          object['contentType'] as String? ?? TomStoredBlob.defaultMediaType,
      byteCount: int.tryParse('${object['size']}') ?? 0,
      storedAt: updated ?? tomNow(),
      digest:
          metadata?[digestMetadata] as String? ?? TomStoredBlob.unknownDigest,
      fileName: metadata?[fileNameMetadata] as String?,
      location: _objectUri(key),
    );
  }

  Future<Map<String, Object?>?> _object(String key, String operation) async {
    final response = await _send(
      'GET',
      _objectUri(key),
      operation: operation,
      key: key,
      allowed: const {404},
    );
    return response.statusCode == 404 ? null : _json(response);
  }

  // ── Writes ──────────────────────────────────────────────────────────────

  /// One multipart upload: [metadata] and [bytes] in one request; answers
  /// the object's resource. [ifGenerationMatch] makes it conditional.
  Future<Map<String, Object?>> _uploadOnce({
    required String key,
    required List<int> bytes,
    required String mediaType,
    required Map<String, String> metadata,
    required String operation,
    String? ifGenerationMatch,
  }) async {
    final boundary =
        'tom-${Random.secure().nextInt(1 << 32)}-'
        '${Random.secure().nextInt(1 << 32)}';
    final head = utf8.encode(
      '--$boundary\r\n'
      'content-type: application/json; charset=UTF-8\r\n\r\n'
      '${jsonEncode({'name': _prefixed(key), 'contentType': mediaType, if (metadata.isNotEmpty) 'metadata': metadata})}\r\n'
      '--$boundary\r\n'
      'content-type: $mediaType\r\n\r\n',
    );
    final tail = utf8.encode('\r\n--$boundary--\r\n');
    final response = await _send(
      'POST',
      _uploadUri({
        'uploadType': 'multipart',
        'ifGenerationMatch': ?ifGenerationMatch,
      }),
      operation: operation,
      key: key,
      headers: {'content-type': 'multipart/related; boundary=$boundary'},
      body: [...head, ...bytes, ...tail],
      allowed: const {412},
    );
    if (response.statusCode == 412) throw TomBlobStore.preconditionFailed(key);
    return _json(response);
  }

  @override
  Future<TomStoredBlob> doPut({
    required String key,
    required Stream<List<int>> bytes,
    String mediaType = TomStoredBlob.defaultMediaType,
    String? fileName,
  }) async {
    final buffer = BytesBuilder(copy: false);
    final digest = TomBlobDigest();
    var byteCount = 0;
    Uri? session;
    var sent = 0;

    Future<http.Response> sendChunk(Uint8List chunk, {int? total}) async {
      final end = sent + chunk.length - 1;
      final range = chunk.isEmpty
          ? 'bytes */${total!}'
          : 'bytes $sent-$end/${total ?? '*'}';
      final response = await _send(
        'PUT',
        session!,
        operation: 'uploadChunk',
        key: key,
        headers: {'content-range': range},
        body: chunk,
        allowed: const {308},
      );
      // Every chunk but the last answers 308 (more expected); the last
      // answers the object.
      if ((total == null) != (response.statusCode == 308)) {
        throw _failure('uploadChunk', key, response);
      }
      sent += chunk.length;
      return response;
    }

    try {
      await for (final incoming in bytes) {
        byteCount += incoming.length;
        digest.add(incoming);
        buffer.add(incoming);
        while (buffer.length >= partSize) {
          final all = buffer.takeBytes();
          session ??= await _openResumable(key, mediaType, fileName);
          await sendChunk(Uint8List.sublistView(all, 0, partSize));
          buffer.add(Uint8List.sublistView(all, partSize));
        }
      }
      final contentDigest = digest.close();
      if (session == null) {
        await _uploadOnce(
          key: key,
          bytes: buffer.takeBytes(),
          mediaType: mediaType,
          metadata: {
            fileNameMetadata: ?fileName,
            if (contentDigest.isNotEmpty) digestMetadata: contentDigest,
          },
          operation: 'put',
        );
      } else {
        final finished = await sendChunk(buffer.takeBytes(), total: byteCount);
        // Finished: nothing is left to cancel, whatever happens next.
        session = null;
        await _setResumableDigest(key, finished, contentDigest);
      }
    } on Object catch (error, stack) {
      final open = session;
      if (open != null) {
        await _stream('DELETE', open).catchError(
          (Object _) => http.StreamedResponse(const Stream.empty(), 499),
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
    return TomStoredBlob(
      key: key,
      mediaType: mediaType,
      byteCount: byteCount,
      storedAt: tomNow(),
      digest: digest.close(),
      fileName: fileName,
      location: _objectUri(key),
    );
  }

  /// Patches [contentDigest] into the metadata of the object the resumable
  /// upload produced — [finished] is the answer to its last chunk, the object
  /// resource — conditional on that object's generation (`ifGenerationMatch`).
  ///
  /// A `put` of the same key that lands between the upload's last chunk and
  /// this request replaced the object; an unconditional patch would label the
  /// other writer's object with this upload's digest. When the condition fails
  /// (`412`), this upload was written and then replaced — a write followed by
  /// a later one, not a failed write — so the digest is left off the other
  /// writer's object and the race is logged. Failing the `put` instead would
  /// invite a retry that overwrites the newer write. An answer naming no
  /// generation leaves the object without a digest.
  Future<void> _setResumableDigest(
    String key,
    http.Response finished,
    String contentDigest,
  ) async {
    final generation = _generationOf(finished);
    if (generation == null) {
      tomLog.warn(
        'GCS blob store: the finished upload of $key named no generation, so '
        'its digest is not recorded.',
      );
      return;
    }
    final response = await _send(
      'PATCH',
      _objectUri(key, {'ifGenerationMatch': generation}),
      operation: 'setMetadata',
      key: key,
      headers: const {'content-type': 'application/json'},
      body: utf8.encode(
        jsonEncode({
          'metadata': {digestMetadata: contentDigest},
        }),
      ),
      allowed: const {412},
    );
    if (response.statusCode == 412) {
      tomLog.warn(
        'GCS blob store: $key was replaced before its digest was recorded; the '
        'newer object keeps its own metadata.',
      );
    }
  }

  /// The `generation` of the object resource [response] carries, or `null`.
  static String? _generationOf(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['generation'] != null) {
        return '${decoded['generation']}';
      }
    } on FormatException {
      // No resource in the answer: the caller records no digest.
    }
    return null;
  }

  Future<Uri> _openResumable(
    String key,
    String mediaType,
    String? fileName,
  ) async {
    final response = await _send(
      'POST',
      _uploadUri({'uploadType': 'resumable'}),
      operation: 'openUpload',
      key: key,
      headers: {
        'content-type': 'application/json; charset=UTF-8',
        'x-upload-content-type': mediaType,
      },
      body: utf8.encode(
        jsonEncode({
          'name': _prefixed(key),
          'contentType': mediaType,
          if (fileName != null) 'metadata': {fileNameMetadata: fileName},
        }),
      ),
    );
    final location = response.headers['location'];
    if (location == null) {
      throw TomStorageException(
        'storage.gcs.no_upload_session',
        'The object store opened no upload session.',
        parameters: {'key': key},
        autoLog: true,
      );
    }
    return Uri.parse(location);
  }

  // ── Reads ───────────────────────────────────────────────────────────────

  @override
  Stream<List<int>> doGet(String key) => _openObject(key);

  @override
  Stream<List<int>> doGetRange(String key, TomBlobRange range) =>
      _openObject(key, range: range);

  Stream<List<int>> _openObject(String key, {TomBlobRange? range}) async* {
    final response = await _stream(
      'GET',
      _objectUri(key, const {'alt': 'media'}),
      headers: {
        if (range != null)
          'range':
              'bytes=${range.start}-'
              '${range.endExclusive == null ? '' : range.endExclusive! - 1}',
      },
    );
    if (response.statusCode == 404) {
      await response.stream.drain<void>();
      throw TomBlobStore.notFound(key);
    }
    if (response.statusCode >= 300) {
      throw _failure('get', key, await http.Response.fromStream(response));
    }
    yield* response.stream;
  }

  @override
  Future<TomStoredBlob?> doDescribe(String key) async {
    final object = await _object(key, 'describe');
    return object == null ? null : _describedBy(key, object);
  }

  @override
  Future<TomStoredBlob> doCopy(String fromKey, String toKey) async {
    // `copyTo`: the bytes never leave the object store, and the custom
    // metadata (file name, digest) travels with them.
    final from = Uri.encodeComponent(_prefixed(fromKey));
    final to = Uri.encodeComponent(_prefixed(toKey));
    final b = Uri.encodeComponent(bucket);
    final response = await _send(
      'POST',
      Uri.parse('$_root/storage/v1/b/$b/o/$from/copyTo/b/$b/o/$to'),
      operation: 'copy',
      key: fromKey,
      allowed: const {404},
    );
    if (response.statusCode == 404) throw TomBlobStore.notFound(fromKey);
    return _describedBy(toKey, _json(response));
  }

  @override
  Future<bool> doDelete(String key) async {
    final response = await _send(
      'DELETE',
      _objectUri(key),
      operation: 'delete',
      key: key,
      allowed: const {404},
    );
    return response.statusCode != 404;
  }

  @override
  bool get supportsPrefixDelete => true;

  @override
  Future<int> doDeletePrefix(String prefix) async {
    // Cloud Storage has no prefix delete: a listing and one delete per key.
    var removed = 0;
    for (final key in await _listPrefixed(prefix)) {
      final response = await _send(
        'DELETE',
        Uri.parse(
          '$_root/storage/v1/b/${Uri.encodeComponent(bucket)}/o/'
          '${Uri.encodeComponent(key)}',
        ),
        operation: 'deletePrefix',
        key: prefix,
        allowed: const {404},
      );
      if (response.statusCode != 404) removed++;
    }
    return removed;
  }

  // ── Conditional writes and the bucket ───────────────────────────────────

  @override
  bool get supportsConditionalWrites => true;

  @override
  bool get supportsConditionalDelete => true;

  @override
  Future<TomVersionedBlob?> doDescribeVersioned(String key) async {
    final object = await _object(key, 'describeVersioned');
    if (object == null) return null;
    return TomVersionedBlob(
      blob: _describedBy(key, object),
      version: '${object['generation']}',
    );
  }

  /// The bytes with their generation: the generation read first, then the
  /// bytes of exactly that generation (`ifGenerationMatch`), so a write in
  /// between is noticed and the pair read again.
  @override
  Future<({Uint8List bytes, String version})?> doGetVersioned(
    String key,
  ) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      final object = await _object(key, 'getVersioned');
      if (object == null) return null;
      final generation = '${object['generation']}';
      final response = await _send(
        'GET',
        _objectUri(key, {'alt': 'media', 'ifGenerationMatch': generation}),
        operation: 'getVersioned',
        key: key,
        allowed: const {404, 412},
      );
      if (response.statusCode == 200) {
        return (bytes: response.bodyBytes, version: generation);
      }
    }
    throw TomStorageException(
      'storage.gcs.unstable_read',
      'The stored file changed on every read.',
      parameters: {'key': key},
    );
  }

  @override
  Future<String> doPutConditional(
    String key,
    List<int> bytes, {
    String? ifMatch,
    required String mediaType,
  }) async {
    final payload = List<int>.of(bytes);
    final object = await _uploadOnce(
      key: key,
      bytes: payload,
      mediaType: mediaType,
      metadata: {digestMetadata: TomBlobDigest.of(payload)},
      operation: 'putConditional',
      ifGenerationMatch: ifMatch ?? '0',
    );
    return '${object['generation']}';
  }

  @override
  Future<void> doDeleteIfMatch(String key, String version) async {
    final response = await _send(
      'DELETE',
      _objectUri(key, {'ifGenerationMatch': version}),
      operation: 'deleteIfMatch',
      key: key,
      allowed: const {404, 412},
    );
    if (response.statusCode == 404 || response.statusCode == 412) {
      throw TomBlobStore.preconditionFailed(key);
    }
  }

  /// The prefixed names under [prefix] (whole path segments), every page.
  Future<List<String>> _listPrefixed(String prefix) async {
    final wanted = _prefixed(prefix);
    final names = <String>[];
    String? token;
    do {
      final response = await _send(
        'GET',
        _listUri({'prefix': wanted, 'pageToken': ?token}),
        operation: 'list',
        key: prefix,
      );
      final json = _json(response);
      for (final item in (json['items'] as List? ?? const [])) {
        final name = '${(item as Map)['name']}';
        if (name == wanted || name.startsWith('$wanted/')) names.add(name);
      }
      token = json['nextPageToken'] as String?;
    } while (token != null);
    return names;
  }

  @override
  Future<List<String>> listKeys(String prefix) async {
    final strip = keyPrefix == null ? 0 : keyPrefix!.length + 1;
    return [for (final k in await _listPrefixed(prefix)) k.substring(strip)];
  }

  /// Reads the bucket's resource, which needs `storage.buckets.get` (e.g.
  /// `roles/storage.legacyBucketReader`) beside the object roles.
  @override
  Future<String?> bucketVersioning() async {
    final response = await _send(
      'GET',
      _bucketUri(),
      operation: 'bucketVersioning',
      key: '',
    );
    final versioning = _json(response)['versioning'];
    return versioning is Map && versioning['enabled'] == true
        ? 'Enabled'
        : null;
  }

  /// Checks the bucket is there and the credentials may use it, by listing
  /// one object (`storage.objects.list`, which the object roles grant;
  /// reading the bucket's own resource needs more):
  /// `storage.gcs.no_such_bucket` (404), `storage.gcs.access_denied` (401
  /// or 403: a token refused, or a service account without a role on the
  /// bucket), else `storage.gcs.request_failed`.
  @override
  Future<void> checkBucket() async {
    final response = await _send(
      'GET',
      _listUri(const {'maxResults': '1'}),
      operation: 'checkBucket',
      key: '',
      allowed: const {401, 403, 404},
    );
    if (response.statusCode == 404) {
      throw TomStorageException(
        'storage.gcs.no_such_bucket',
        'The bucket does not exist at the object store.',
        parameters: {'bucket': bucket, 'endpoint': '$endpoint'},
      );
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw TomStorageException(
        'storage.gcs.access_denied',
        'The object store refused the credentials for this bucket.',
        parameters: {
          'bucket': bucket,
          'endpoint': '$endpoint',
          'message': _errorMessage(response.body),
        },
      );
    }
  }

  @override
  Future<void> close() async {
    if (_ownsClient) _client.close();
  }

  @override
  String toString() => 'TomGcsBlobStore($bucket at $endpoint)';
}
