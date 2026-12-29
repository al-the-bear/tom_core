/// The Google Cloud Storage store against a fake of the JSON API: every
/// request carries the token the source hands out at that moment; a short
/// body is one multipart upload with its file name and digest, a long one a
/// resumable upload in chunks of the part size whose digest is set after;
/// reads by range; a copy keeps the metadata; listings page and keep to
/// whole segments, under a key prefix too; the bucket's checks name a
/// missing bucket and refused credentials; versioning is read. The
/// conditional writes run the conformance suite in
/// `blob_store_conformance_test.dart`.
library;

import 'dart:typed_data';

import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/fake_gcs.dart';

void main() {
  late FakeGcsBucket bucket;
  late TomGcsBlobStore store;
  var issued = 0;

  TomGcsBlobStore storeOf({String? keyPrefix, int? partSize}) =>
      TomGcsBlobStore(
        bucket: bucket.bucket,
        endpoint: FakeGcsBucket.endpoint,
        // A new token each time, as a source renewing them would.
        accessToken: () async => 'token-${++issued}',
        keyPrefix: keyPrefix,
        partSize: partSize ?? TomGcsBlobStore.defaultPartSize,
        client: MockClient(bucket.handle),
      );

  setUp(() {
    bucket = FakeGcsBucket();
    issued = 0;
    store = storeOf();
  });

  test('every request carries the token the source hands out then', () async {
    await store.putBytes(key: 'a/one', bytes: const [1, 2, 3]);
    await store.getBytes('a/one');
    expect(bucket.tokens, ['token-1', 'token-2']);
  });

  test('a short body is one upload with its file name and digest', () async {
    final put = await store.putBytes(
      key: 'docs/report.pdf',
      bytes: const [1, 2, 3, 4],
      mediaType: 'application/pdf',
      fileName: 'Report.pdf',
    );
    final held = bucket.objects['docs/report.pdf']!;
    expect(held.contentType, 'application/pdf');
    expect(held.metadata, {
      'filename': 'Report.pdf',
      'digest': TomBlobDigest.of(const [1, 2, 3, 4]),
    });
    final described = (await store.describe('docs/report.pdf'))!;
    expect(described.byteCount, 4);
    expect(described.fileName, 'Report.pdf');
    expect(described.digest, put.digest);
    expect(bucket.chunks, 0);
  });

  test('a long body is a resumable upload in chunks; its digest set after; '
      'a range read', () async {
    store = storeOf(partSize: TomGcsBlobStore.chunkGranularity);
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 600 * 1024; i++) i % 251,
    ]);
    final put = await store.put(
      key: 'big/vault.bin',
      bytes: Stream.fromIterable([
        bytes.sublist(0, 100000),
        bytes.sublist(100000),
      ]),
      fileName: 'vault.bin',
    );
    expect(bucket.chunks, 3);
    expect(bucket.sessions, isEmpty);
    expect(await store.getBytes('big/vault.bin'), bytes);
    final described = (await store.describe('big/vault.bin'))!;
    expect(described.digest, put.digest);
    expect(described.digest, TomBlobDigest.of(bytes));
    expect(described.fileName, 'vault.bin');
    expect(
      await store.getBytes('big/vault.bin', range: TomBlobRange(10, 20)),
      bytes.sublist(10, 20),
    );
  });

  test('the digest is patched only onto the object the upload produced: a put '
      'that replaced it keeps its own metadata', () async {
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 600 * 1024; i++) i % 251,
    ]);
    final other = Uint8List.fromList([9, 9, 9]);
    String? condition;
    store = TomGcsBlobStore(
      bucket: bucket.bucket,
      endpoint: FakeGcsBucket.endpoint,
      accessToken: () async => 'token',
      partSize: TomGcsBlobStore.chunkGranularity,
      client: MockClient((request) async {
        if (request.method == 'PATCH') {
          condition = request.url.queryParameters['ifGenerationMatch'];
          // Another writer's put lands between the last chunk and the patch.
          final held = bucket.objects['race/big.bin']!;
          bucket.objects['race/big.bin'] = (
            bytes: other,
            generation: held.generation + 1,
            contentType: 'application/octet-stream',
            metadata: const {},
            updated: DateTime.now(),
          );
        }
        return bucket.handle(request);
      }),
    );
    final put = await store.put(
      key: 'race/big.bin',
      bytes: Stream.value(bytes),
    );
    expect(put.digest, TomBlobDigest.of(bytes));
    expect(condition, isNotNull, reason: 'the patch names a generation');
    expect(await store.getBytes('race/big.bin'), other);
    expect(
      bucket.objects['race/big.bin']!.metadata,
      isNot(contains('digest')),
      reason: 'the other writer\'s object is not labelled with this digest',
    );
  });

  test('a failed upload cancels its session', () async {
    store = storeOf(partSize: TomGcsBlobStore.chunkGranularity);
    final failing = Stream<List<int>>.multi((c) {
      c.add(Uint8List(TomGcsBlobStore.chunkGranularity + 10));
      c.addError(StateError('the source broke'));
    });
    await expectLater(
      store.put(key: 'half/sent', bytes: failing),
      throwsA(anything),
    );
    expect(bucket.sessions, isEmpty);
    expect(bucket.objects.containsKey('half/sent'), isFalse);
  });

  test('a copy keeps the bytes and the metadata', () async {
    await store.putBytes(key: 'from/x', bytes: const [9, 9], fileName: 'x.txt');
    final copied = await store.copy('from/x', 'to/x');
    expect(copied.fileName, 'x.txt');
    expect(await store.getBytes('to/x'), [9, 9]);
    await expectLater(
      store.copy('from/missing', 'to/y'),
      throwsA(isA<TomStorageException>()),
    );
  });

  test('listings page and keep to whole segments; a key prefix is '
      'invisible to the caller', () async {
    for (final k in ['2026/07/a', '2026/07/b', '2026/07/c', '2026/070/d']) {
      await store.putBytes(key: k, bytes: const [1]);
    }
    expect(await store.listKeys('2026/07'), [
      '2026/07/a',
      '2026/07/b',
      '2026/07/c',
    ]);
    expect(await store.deletePrefix('2026/07'), 3);
    expect(bucket.objects.keys, ['2026/070/d']);

    final prefixed = storeOf(keyPrefix: 'tenant');
    await prefixed.putBytes(key: 'realm/index', bytes: const [2]);
    expect(bucket.objects.containsKey('tenant/realm/index'), isTrue);
    expect(await prefixed.listKeys('realm'), ['realm/index']);
  });

  test('the bucket checks name a missing bucket and refused credentials; '
      'versioning is read', () async {
    await store.checkBucket();
    expect(await store.bucketVersioning(), isNull);
    bucket.versioning = true;
    expect(await store.bucketVersioning(), 'Enabled');
    bucket.bucketStatus = 404;
    await expectLater(
      store.checkBucket(),
      throwsA(
        allOf(
          predicate<Object>(
            TomBucketBlobStore.isNoSuchBucket,
            'no such bucket',
          ),
          _keyed('storage.gcs.no_such_bucket'),
        ),
      ),
    );
    bucket.bucketStatus = 403;
    await expectLater(
      store.checkBucket(),
      throwsA(
        allOf(
          predicate<Object>(TomBucketBlobStore.isAccessDenied, 'access denied'),
          _keyed('storage.gcs.access_denied'),
        ),
      ),
    );
    bucket.bucketStatus = 500;
    await expectLater(
      store.checkBucket(),
      throwsA(_keyed('storage.gcs.request_failed')),
    );
  });

  test('a request the service fails reaches the caller under the '
      'operation\'s key, the service\'s answer as its root', () async {
    await store.putBytes(key: 'a/one', bytes: const [1]);
    bucket.objectStatus = 500;
    await expectLater(
      store.describe('a/one'),
      throwsA(
        isA<TomStorageException>()
            .having((e) => e.key, 'key', 'storage.blob.probe_failed')
            .having(
              (e) => (e.rootException as TomStorageException?)?.key,
              'root',
              'storage.gcs.request_failed',
            ),
      ),
    );
  });

  test('an upload session opened without its address is refused', () async {
    store = storeOf(partSize: TomGcsBlobStore.chunkGranularity);
    bucket.omitSessionLocation = true;
    await expectLater(
      store.putBytes(
        key: 'big/one',
        bytes: Uint8List(TomGcsBlobStore.chunkGranularity + 1),
      ),
      throwsA(
        isA<TomStorageException>().having(
          (e) => (e.rootException as TomStorageException?)?.key ?? e.key,
          'key',
          'storage.gcs.no_upload_session',
        ),
      ),
    );
  });

  test('a versioned read that never finds the same generation twice gives '
      'up', () async {
    await store.putBytes(key: 'doc/index', bytes: const [1]);
    bucket.rewriteOnEveryRead = true;
    await expectLater(
      store.getVersioned('doc/index'),
      throwsA(
        isA<TomStorageException>().having(
          (e) => (e.rootException as TomStorageException?)?.key ?? e.key,
          'key',
          'storage.gcs.unstable_read',
        ),
      ),
    );
  });

  test('a part size that is no multiple of 256 KiB is refused', () {
    expect(
      () => storeOf(partSize: 300 * 1024),
      throwsA(_keyed('storage.gcs.part_size_invalid')),
    );
  });
}

Matcher _keyed(String key) =>
    isA<TomStorageException>().having((e) => e.key, 'key', key);
