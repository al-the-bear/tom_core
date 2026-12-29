/// A fake Google Cloud Storage bucket behind the JSON API's requests the
/// GCS store makes: objects with their generation, media type and custom
/// metadata; multipart and resumable uploads; `ifGenerationMatch` on
/// uploads, media reads and deletes; listings in pages; `copyTo`; the
/// bucket's resource. Every request's bearer token is recorded.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// One object of the fake bucket.
typedef FakeGcsObject = ({
  Uint8List bytes,
  int generation,
  String contentType,
  Map<String, String> metadata,
  DateTime updated,
});

/// The fake bucket [bucket], answering [handle].
class FakeGcsBucket {
  /// A bucket named [bucket], listing [pageSize] objects per page.
  FakeGcsBucket({this.bucket = 'tsm', this.pageSize = 2});

  /// The bucket's name.
  final String bucket;

  /// Objects per listing page, small so paging is exercised.
  final int pageSize;

  /// The objects by name.
  final Map<String, FakeGcsObject> objects = {};

  /// The bearer tokens the requests carried, in order.
  final List<String?> tokens = [];

  /// Whether versioning is on.
  bool versioning = false;

  /// The status the bucket's own requests answer (404: no such bucket, 403:
  /// refused); null: served.
  int? bucketStatus;

  /// The resumable sessions open, by id.
  final Map<
    String,
    ({
      String name,
      String contentType,
      BytesBuilder bytes,
      Map<String, String> metadata,
    })
  >
  sessions = {};

  /// How many resumable chunks were received.
  int chunks = 0;

  /// Whether a resumable upload's opening answers without its session's
  /// address (a broken answer).
  bool omitSessionLocation = false;

  /// Whether every media read finds the object rewritten first (another
  /// writer that never stops).
  bool rewriteOnEveryRead = false;

  /// The status every object request answers (a 500: the service failing);
  /// null: served.
  int? objectStatus;

  var _generation = 1000;
  var _session = 0;

  static const String _root = 'http://gcs.test';

  /// The fake's service root, to give the store as its endpoint.
  static Uri get endpoint => Uri.parse(_root);

  Map<String, Object?> _resource(String name, FakeGcsObject o) => {
    'kind': 'storage#object',
    'name': name,
    'bucket': bucket,
    'generation': '${o.generation}',
    'size': '${o.bytes.length}',
    'contentType': o.contentType,
    'updated': o.updated.toUtc().toIso8601String(),
    if (o.metadata.isNotEmpty) 'metadata': o.metadata,
  };

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response _error(int status) => _json({
    'error': {'code': status, 'message': 'fake $status'},
  }, status);

  String _store(
    String name,
    List<int> bytes,
    String contentType,
    Map<String, String> metadata,
  ) {
    objects[name] = (
      bytes: Uint8List.fromList(bytes),
      generation: ++_generation,
      contentType: contentType,
      metadata: metadata,
      updated: DateTime.now(),
    );
    return name;
  }

  bool _conditionFails(Uri url, String name) {
    final want = url.queryParameters['ifGenerationMatch'];
    if (want == null) return false;
    final held = objects[name];
    return want == '0' ? held != null : held?.generation.toString() != want;
  }

  /// Answers one request.
  Future<http.Response> handle(http.Request request) async {
    final auth = request.headers['authorization'];
    tokens.add(
      auth != null && auth.startsWith('Bearer ') ? auth.substring(7) : null,
    );
    final url = request.url;
    final path = url.path;
    // A resumable session's chunks.
    if (path.startsWith('/session/')) {
      final id = path.substring('/session/'.length);
      final s = sessions[id];
      if (s == null) return _error(404);
      if (request.method == 'DELETE') {
        sessions.remove(id);
        return http.Response('', 499);
      }
      chunks++;
      s.bytes.add(request.bodyBytes);
      final range = request.headers['content-range'] ?? '';
      if (range.endsWith('/*')) return http.Response('', 308);
      sessions.remove(id);
      final name = _store(
        s.name,
        s.bytes.takeBytes(),
        s.contentType,
        s.metadata,
      );
      return _json(_resource(name, objects[name]!));
    }
    final upload = '/upload/storage/v1/b/$bucket/o';
    if (path == upload && request.method == 'POST') {
      final type = url.queryParameters['uploadType'];
      if (type == 'resumable') {
        final meta = (jsonDecode(request.body) as Map).cast<String, Object?>();
        final id = '${++_session}';
        sessions[id] = (
          name: meta['name']! as String,
          contentType:
              meta['contentType'] as String? ?? 'application/octet-stream',
          bytes: BytesBuilder(),
          metadata: ((meta['metadata'] as Map?) ?? const {})
              .cast<String, String>(),
        );
        return http.Response(
          '',
          200,
          headers: {if (!omitSessionLocation) 'location': '$_root/session/$id'},
        );
      }
      // multipart/related: a JSON part, then the media part.
      final boundary = RegExp(
        r'boundary=(\S+)',
      ).firstMatch(request.headers['content-type'] ?? '')!.group(1)!;
      final body = latin1.decode(request.bodyBytes);
      final parts = body.split('--$boundary');
      final metaPart = parts[1];
      final mediaPart = parts[2];
      final meta =
          (jsonDecode(
                    metaPart.substring(metaPart.indexOf('\r\n\r\n') + 4).trim(),
                  )
                  as Map)
              .cast<String, Object?>();
      final media = mediaPart.substring(
        mediaPart.indexOf('\r\n\r\n') + 4,
        mediaPart.length - 2,
      );
      final name = meta['name']! as String;
      if (_conditionFails(url, name)) return _error(412);
      _store(
        name,
        latin1.encode(media),
        meta['contentType'] as String? ?? 'application/octet-stream',
        ((meta['metadata'] as Map?) ?? const {}).cast<String, String>(),
      );
      return _json(_resource(name, objects[name]!));
    }
    final bucketPath = '/storage/v1/b/$bucket';
    if (!path.startsWith(bucketPath)) return _error(404);
    if (path == bucketPath) {
      if (bucketStatus != null) return _error(bucketStatus!);
      return _json({
        'kind': 'storage#bucket',
        'name': bucket,
        'versioning': {'enabled': versioning},
      });
    }
    if (path == '$bucketPath/o') {
      if (bucketStatus != null) return _error(bucketStatus!);
      final prefix = url.queryParameters['prefix'] ?? '';
      final names = objects.keys.where((n) => n.startsWith(prefix)).toList()
        ..sort();
      final max =
          int.tryParse(url.queryParameters['maxResults'] ?? '') ?? pageSize;
      final from = int.tryParse(url.queryParameters['pageToken'] ?? '') ?? 0;
      final page = names.skip(from).take(max).toList();
      return _json({
        'kind': 'storage#objects',
        'items': [for (final n in page) _resource(n, objects[n]!)],
        if (from + max < names.length) 'nextPageToken': '${from + max}',
      });
    }
    // An object, or a copy: `o/<name>[/copyTo/b/<bucket>/o/<name>]`.
    final rest = path.substring('$bucketPath/o/'.length);
    final copy = rest.indexOf('/copyTo/b/');
    if (copy >= 0) {
      final from = Uri.decodeComponent(rest.substring(0, copy));
      final to = Uri.decodeComponent(
        rest.substring(rest.indexOf('/o/', copy) + 3),
      );
      final held = objects[from];
      if (held == null) return _error(404);
      _store(to, held.bytes, held.contentType, Map.of(held.metadata));
      return _json(_resource(to, objects[to]!));
    }
    final name = Uri.decodeComponent(rest);
    if (objectStatus != null) return _error(objectStatus!);
    if (rewriteOnEveryRead &&
        request.method == 'GET' &&
        url.queryParameters['alt'] == 'media' &&
        objects[name] != null) {
      final o = objects[name]!;
      _store(name, o.bytes, o.contentType, o.metadata);
    }
    final held = objects[name];
    switch (request.method) {
      case 'GET':
        if (held == null) return _error(404);
        if (url.queryParameters['alt'] != 'media') {
          return _json(_resource(name, held));
        }
        if (_conditionFails(url, name)) return _error(412);
        final range = RegExp(
          r'bytes=(\d+)-(\d*)',
        ).firstMatch(request.headers['range'] ?? '');
        if (range != null) {
          final start = int.parse(range.group(1)!);
          final end = range.group(2)!.isEmpty
              ? held.bytes.length
              : int.parse(range.group(2)!) + 1;
          return http.Response.bytes(
            held.bytes.sublist(start, end.clamp(start, held.bytes.length)),
            206,
          );
        }
        return http.Response.bytes(held.bytes, 200);
      case 'PATCH':
        if (held == null) return _error(404);
        if (_conditionFails(url, name)) return _error(412);
        final meta = (jsonDecode(request.body) as Map).cast<String, Object?>();
        objects[name] = (
          bytes: held.bytes,
          generation: held.generation,
          contentType: held.contentType,
          metadata: {
            ...held.metadata,
            ...((meta['metadata'] as Map?) ?? const {}).cast<String, String>(),
          },
          updated: held.updated,
        );
        return _json(_resource(name, objects[name]!));
      case 'DELETE':
        if (held == null) return _error(404);
        if (_conditionFails(url, name)) return _error(412);
        objects.remove(name);
        return http.Response('', 204);
    }
    return _error(501);
  }
}
