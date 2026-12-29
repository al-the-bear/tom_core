/// The conditional-write conformance suite on every backend that runs
/// without a database: memory, a directory (one store, and two stores sharing
/// a root), S3 against a fake object store that keeps ETags and honours
/// `If-Match` / `If-None-Match`, and Google Cloud Storage against a fake of
/// its JSON API that keeps generations and honours `ifGenerationMatch`. The database backend runs it in
/// `blob_store_conformance_db_test.dart`. A backend without conditional
/// writes refuses every conditional call with
/// `storage.conditional_unsupported`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/blob_store_conformance.dart';
import 'fixtures/fake_gcs.dart';

/// A fake S3 bucket: objects with their ETag, media type and metadata.
class _FakeBucket {
  final Map<
    String,
    ({Uint8List bytes, String etag, Map<String, String> headers})
  >
  objects = {};
  var _version = 0;

  Future<http.Response> handle(http.Request request) async {
    final key = request.url.pathSegments.skip(1).join('/');
    final held = objects[key];
    final copySource = request.headers['x-amz-copy-source'];
    if (request.method == 'PUT' && copySource != null) {
      // `CopyObject`: `/<bucket>/<key>`, each segment URI-encoded. A new
      // object at the destination with the source's bytes and metadata.
      final from =
          objects[Uri.parse(
            copySource,
          ).pathSegments.skip(1).map(Uri.decodeComponent).join('/')];
      if (from == null) return http.Response('', 404);
      final etag = '"${++_version}"';
      objects[key] = (bytes: from.bytes, etag: etag, headers: from.headers);
      return http.Response('<CopyObjectResult/>', 200);
    }
    switch (request.method) {
      case 'PUT':
        final ifMatch = request.headers['if-match'];
        if (request.headers['if-none-match'] == '*' && held != null) {
          return http.Response('', 412);
        }
        if (ifMatch != null && (held == null || held.etag != ifMatch)) {
          return http.Response('', 412);
        }
        final etag = '"${++_version}"';
        objects[key] = (
          bytes: Uint8List.fromList(request.bodyBytes),
          etag: etag,
          headers: {
            'content-type':
                request.headers['content-type'] ?? 'application/octet-stream',
            for (final e in request.headers.entries)
              if (e.key.startsWith('x-amz-meta-')) e.key: e.value,
          },
        );
        return http.Response('', 200, headers: {'etag': etag});
      case 'GET':
      case 'HEAD':
        if (held == null) return http.Response('', 404);
        final headers = {
          ...held.headers,
          'etag': held.etag,
          'content-length': '${held.bytes.length}',
          'last-modified': HttpDate.format(DateTime.now()),
        };
        return request.method == 'HEAD'
            ? http.Response('', 200, headers: headers)
            : http.Response.bytes(held.bytes, 200, headers: headers);
      case 'DELETE':
        objects.remove(key);
        return http.Response('', 204);
    }
    return http.Response('', 501);
  }
}

void main() {
  blobStoreConformance('memory', () async => TomMemoryBlobStore());

  late Directory root;
  setUpAll(() => root = Directory.systemTemp.createTempSync('tom_bsc_'));
  tearDownAll(() => root.deleteSync(recursive: true));
  var round = 0;
  blobStoreConformance(
    'directory',
    () async => TomDirectoryBlobStore(Directory('${root.path}/one-${++round}')),
  );

  blobStoreConformance(
    's3',
    () async {
      final bucket = _FakeBucket();
      return TomS3BlobStore(
        endpoint: Uri.parse('http://127.0.0.1:9000'),
        bucket: 'tsm',
        region: 'us-east-1',
        credentials: const TomAwsCredentials(
          accessKeyId: 'AKIDEMO',
          secretAccessKey: 'demo-secret',
        ),
        client: MockClient(bucket.handle),
      );
    },
    conditionalDelete: false,
    versionFollowsContent: true,
  );

  blobStoreConformance('gcs', () async {
    final bucket = FakeGcsBucket();
    return TomGcsBlobStore(
      bucket: bucket.bucket,
      endpoint: FakeGcsBucket.endpoint,
      accessToken: () async => 'demo-token',
      client: MockClient(bucket.handle),
    );
  });

  group('directory, two stores sharing a root', () {
    test('BSC-D1: writers through two stores: exactly one wins', () async {
      final shared = Directory('${root.path}/shared');
      final a = TomDirectoryBlobStore(shared);
      final b = TomDirectoryBlobStore(shared);
      final base = await a.putIfAbsent('k', utf8.encode('base'));
      for (var i = 0; i < 20; i++) {
        final current = (await a.getVersioned('k'))!.version;
        final outcomes = await Future.wait([
          for (final (store, text) in [(a, 'a$i'), (b, 'b$i')])
            store
                .putIfMatch('k', current, utf8.encode(text))
                .then<Object>((v) => text, onError: (Object e) => e),
        ]);
        expect(outcomes.whereType<String>(), hasLength(1), reason: 'round $i');
        expect(
          utf8.decode((await b.getVersioned('k'))!.bytes),
          outcomes.whereType<String>().single,
        );
      }
      expect((await a.getVersioned('k'))!.version, isNot(base));
      expect(
        shared
            .listSync(recursive: true)
            .whereType<File>()
            .where(
              (f) => f.path.contains('${TomBlobStore.auxiliaryMarker}part'),
            ),
        isEmpty,
        reason: 'no staged file is left behind',
      );
      expect(
        File(
          '${shared.path}/k${TomDirectoryBlobStore.lockSuffix}',
        ).existsSync(),
        isFalse,
        reason: 'no lock is left behind',
      );
    });

    test('BSC-D3: writers in two isolates: exactly one wins', () async {
      final path = '${root.path}/isolates';
      final base = await TomDirectoryBlobStore(
        Directory(path),
      ).putIfAbsent('k', utf8.encode('base'));
      Future<String> write(String text) => Isolate.run(() async {
        try {
          await TomDirectoryBlobStore(
            Directory(path),
          ).putIfMatch('k', base, utf8.encode(text));
          return text;
        } on TomStorageException catch (e) {
          return e.key;
        }
      });
      final outcomes = await Future.wait([write('left'), write('right')]);
      expect(
        outcomes.where((o) => o == TomBlobStore.preconditionFailedKey),
        hasLength(1),
        reason: '$outcomes',
      );
      final winner = outcomes.firstWhere(
        (o) => o != TomBlobStore.preconditionFailedKey,
      );
      expect(
        utf8.decode(
          (await TomDirectoryBlobStore(
            Directory(path),
          ).getVersioned('k'))!.bytes,
        ),
        winner,
      );
    });

    test('BSC-D4: a lock held past the timeout fails the commit', () async {
      final dir = Directory('${root.path}/held');
      final store = TomDirectoryBlobStore(
        dir,
        lockTimeout: const Duration(milliseconds: 200),
      );
      await store.putBytes(key: 'k', bytes: [1]);
      File('${dir.path}/k${TomDirectoryBlobStore.lockSuffix}').createSync();
      await expectLater(
        store.putBytes(key: 'k', bytes: [2]),
        throwsA(
          isA<TomStorageException>()
              .having((e) => e.key, 'key', 'storage.blob.write_failed')
              .having(
                (e) => (e.rootException! as TomStorageException).key,
                'root key',
                'storage.directory.lock_timeout',
              ),
        ),
      );
      expect(await store.getBytes('k'), [1]);
    });

    test('BSC-D2: a stale lock is taken over; a blob without a recorded '
        'version still has one', () async {
      final dir = Directory('${root.path}/stale');
      final store = TomDirectoryBlobStore(dir);
      await store.putBytes(key: 'k', bytes: [1]);
      final lock = File('${dir.path}/k${TomDirectoryBlobStore.lockSuffix}');
      lock.createSync();
      lock.setLastModifiedSync(
        DateTime.now().subtract(
          store.staleLockAfter + const Duration(seconds: 5),
        ),
      );
      final version = (await store.getVersioned('k'))!.version;
      File('${dir.path}/k${TomDirectoryBlobStore.metadataSuffix}').deleteSync();
      final legacy = (await store.getVersioned('k'))!.version;
      expect(legacy, isNot(version));
      expect(await store.putIfMatch('k', legacy, [2]), isNotEmpty);
    });
  });

  group('directory copies and moves', () {
    /// The staged files and lock files left under [dir].
    List<String> leftovers(Directory dir) => [
      for (final f in dir.listSync(recursive: true).whereType<File>())
        if (f.path.contains(TomDirectoryBlobStore.partialSuffix) ||
            f.path.endsWith(TomDirectoryBlobStore.lockSuffix))
          f.path,
    ];

    Uint8List bytes(int seed) => Uint8List.fromList([
      for (var i = 0; i < 1 << 20; i++) (i * 7 + seed) & 0xff,
    ]);

    test('BSC-D5: two copies to one key through two stores: the key holds one '
        'source whole, described as it is', () async {
      final shared = Directory('${root.path}/copies');
      final a = TomDirectoryBlobStore(shared);
      final b = TomDirectoryBlobStore(shared);
      final left = bytes(1);
      final right = bytes(2);
      await a.putBytes(key: 'left', bytes: left, mediaType: 'text/left');
      await a.putBytes(key: 'right', bytes: right, mediaType: 'text/right');
      for (var i = 0; i < 10; i++) {
        await Future.wait([a.copy('left', 'dst'), b.copy('right', 'dst')]);
        final held = await a.getBytes('dst');
        final isLeft = _sameBytes(held, left);
        expect(isLeft || _sameBytes(held, right), isTrue, reason: 'round $i');
        final described = (await a.describe('dst'))!;
        expect(described.mediaType, isLeft ? 'text/left' : 'text/right');
        expect(described.digest, (TomBlobDigest()..add(held)).close());
      }
      expect(leftovers(shared), isEmpty);
    });

    test('BSC-D6: a copy cannot slip between a conditional write\'s check and '
        'its commit', () async {
      final shared = Directory('${root.path}/copy-vs-swap');
      final a = TomDirectoryBlobStore(shared);
      final b = TomDirectoryBlobStore(shared);
      final source = bytes(3);
      await a.putBytes(key: 'src', bytes: source);
      for (var i = 0; i < 10; i++) {
        final version = await a.putIfAbsent('dst$i', utf8.encode('before'));
        final outcomes = await Future.wait([
          a
              .putIfMatch('dst$i', version, utf8.encode('swapped'))
              .then<Object>((v) => 'swapped', onError: (Object e) => e),
          b.copy('src', 'dst$i').then<Object>((_) => 'copied'),
        ]);
        // Either the swap committed first and the copy replaced it, or the
        // copy committed first and the swap lost: the copy is the last write
        // in both orders.
        expect(
          _sameBytes(await a.getBytes('dst$i'), source),
          isTrue,
          reason: 'round $i: $outcomes',
        );
        if (outcomes.first is! String) {
          expect(
            TomBlobStore.isPreconditionFailed(
              outcomes.first as TomStorageException,
            ),
            isTrue,
          );
        }
      }
      expect(leftovers(shared), isEmpty);
    });

    test('BSC-D7: moves in opposite directions do not hold each other\'s '
        'lock', () async {
      final shared = Directory('${root.path}/moves');
      final store = TomDirectoryBlobStore(
        shared,
        lockTimeout: const Duration(seconds: 5),
      );
      for (var i = 0; i < 10; i++) {
        await store.putBytes(key: 'x$i', bytes: [1]);
        await store.putBytes(key: 'y$i', bytes: [2]);
        final outcomes = await Future.wait([
          store
              .move('x$i', 'y$i')
              .then<Object?>((_) => null, onError: (Object e) => e),
          store
              .move('y$i', 'x$i')
              .then<Object?>((_) => null, onError: (Object e) => e),
        ]);
        for (final error in outcomes.whereType<TomStorageException>()) {
          // The later move may find its source gone; never a lock timeout.
          expect(error.key, 'storage.blob.not_found', reason: 'round $i');
        }
        expect([
          await store.exists('x$i'),
          await store.exists('y$i'),
        ], contains(true));
      }
      expect(leftovers(shared), isEmpty);
    });
  });

  group('a backend without conditional writes', () {
    test('BSC-U1: every conditional call is refused with one key', () async {
      final store = TomDeduplicatingBlobStore(
        content: TomMemoryBlobStore(),
        ledger: TomMemoryBlobLedger(),
      );
      expect(store.supportsConditionalWrites, isFalse);
      expect(store.supportsConditionalDelete, isFalse);
      Matcher unsupported() => throwsA(
        isA<TomStorageException>().having(
          (e) => e.key,
          'key',
          TomBlobStore.conditionalUnsupportedKey,
        ),
      );
      await expectLater(store.putIfAbsent('a', [1]), unsupported());
      await expectLater(store.putIfMatch('a', 'v', [1]), unsupported());
      await expectLater(store.getVersioned('a'), unsupported());
      await expectLater(store.describeVersioned('a'), unsupported());
      await expectLater(store.deleteIfMatch('a', 'v'), unsupported());
    });
  });
}

/// Whether [a] and [b] hold the same bytes.
bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
