/// The S3 store's conditional writes, bucket checks and credential source,
/// against a fake object store that keeps ETags: a write over a stale ETag
/// and a second create are refused; the versioning state read; a missing
/// bucket and refused credentials named; every request signed with the
/// credentials the source hands out at that moment.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  final objects = <String, (Uint8List, String)>{};
  var version = 0;
  var versioning = '';
  var bucketStatus = 200;
  final keyIds = <String>[];

  Future<http.Response> handle(http.Request request) async {
    final auth = request.headers['authorization'] ?? '';
    final id = RegExp(r'Credential=([^/]+)/').firstMatch(auth)?.group(1);
    if (id != null) keyIds.add(id);
    final segments = request.url.pathSegments;
    final key = segments.skip(1).join('/');
    if (key.isEmpty && request.method == 'GET') {
      if (request.url.queryParameters.containsKey('versioning')) {
        return http.Response(
          '<VersioningConfiguration>$versioning</VersioningConfiguration>',
          200,
        );
      }
      return http.Response(
        bucketStatus == 403 ? '<Error><Code>AccessDenied</Code></Error>' : '',
        bucketStatus,
      );
    }
    switch (request.method) {
      case 'PUT':
        final held = objects[key];
        final ifMatch = request.headers['if-match'];
        final ifNone = request.headers['if-none-match'];
        if (ifNone == '*' && held != null) return http.Response('', 412);
        if (ifMatch != null && (held == null || held.$2 != ifMatch)) {
          return http.Response('', 412);
        }
        final etag = '"${++version}"';
        objects[key] = (Uint8List.fromList(request.bodyBytes), etag);
        return http.Response('', 200, headers: {'etag': etag});
      case 'GET':
        final held = objects[key];
        if (held == null) return http.Response('', 404);
        return http.Response.bytes(held.$1, 200, headers: {'etag': held.$2});
    }
    return http.Response('', 501);
  }

  TomS3BlobStore store({TomAwsCredentialsSource? source}) => TomS3BlobStore(
    endpoint: Uri.parse('http://127.0.0.1:9000'),
    bucket: 'tsm',
    region: 'us-east-1',
    credentials: source == null
        ? const TomAwsCredentials(
            accessKeyId: 'AKIDEMO',
            secretAccessKey: 'demo-secret',
          )
        : null,
    credentialsSource: source,
    client: MockClient(handle),
  );

  setUp(() {
    objects.clear();
    version = 0;
    versioning = '';
    bucketStatus = 200;
    keyIds.clear();
  });

  test('a conditional write wins once: over a stale ETag or a second '
      'create it is refused', () async {
    final s = store();
    final first = await s.putConditional(
      'index.json',
      utf8.encode('v1'),
      ifAbsent: true,
    );
    await expectLater(
      s.putConditional('index.json', utf8.encode('again'), ifAbsent: true),
      throwsA(
        isA<TomStorageException>().having(
          (e) => e.key,
          'key',
          'storage.s3.precondition_failed',
        ),
      ),
    );
    final read = await s.getVersioned('index.json');
    expect(utf8.decode(read!.bytes), 'v1');
    expect(read.etag, first);
    final second = await s.putConditional(
      'index.json',
      utf8.encode('v2'),
      ifMatch: first,
    );
    expect(second, isNot(first));
    await expectLater(
      s.putConditional('index.json', utf8.encode('v3'), ifMatch: first),
      throwsA(isA<TomStorageException>()),
    );
    expect(await s.getVersioned('missing.json'), isNull);
    expect(() => s.putConditional('x', const []), throwsArgumentError);
  });

  test('the bucket: versioning read, a missing bucket and refused '
      'credentials named', () async {
    final s = store();
    expect(await s.bucketVersioning(), isNull);
    versioning = '<Status>Enabled</Status>';
    expect(await s.bucketVersioning(), 'Enabled');
    await s.checkBucket();
    bucketStatus = 404;
    await expectLater(
      s.checkBucket(),
      throwsA(
        isA<TomStorageException>().having(
          (e) => e.key,
          'key',
          'storage.s3.no_such_bucket',
        ),
      ),
    );
    bucketStatus = 403;
    await expectLater(
      s.checkBucket(),
      throwsA(
        isA<TomStorageException>().having(
          (e) => e.key,
          'key',
          'storage.s3.access_denied',
        ),
      ),
    );
  });

  test('a credentials source signs every request with its current '
      'credentials', () async {
    var n = 0;
    final s = store(
      source: () async => TomAwsCredentials(
        accessKeyId: 'AKIDROLE${++n}',
        secretAccessKey: 'demo-secret',
        sessionToken: 'demo-token',
      ),
    );
    await s.putConditional('a', const [1], ifAbsent: true);
    await s.getVersioned('a');
    expect(keyIds, ['AKIDROLE1', 'AKIDROLE2']);
    expect(
      () => TomS3BlobStore(
        endpoint: Uri.parse('http://x'),
        bucket: 'b',
        region: 'r',
      ),
      throwsArgumentError,
    );
  });
}
