/// The Google Cloud Storage store against a GCS emulator
/// (fake-gcs-server) at the address `TOM_GCS_EMULATOR` names, e.g.
/// `http://127.0.0.1:4443` for `docker run -p 127.0.0.1:4443:4443
/// fsouza/fake-gcs-server -scheme http -public-host 127.0.0.1:4443`: the
/// conditional-write conformance suite, a resumable upload and the bucket
/// checks, each test in a bucket of its own. Skipped without the variable;
/// never against real cloud storage.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/blob_store_conformance.dart';

final String? _emulator = Platform.environment['TOM_GCS_EMULATOR'];

/// A new bucket at the emulator (its own API: no credentials).
Future<String> _newBucket() async {
  final name =
      'tom-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
  final response = await http.post(
    Uri.parse('$_emulator/storage/v1/b?project=demo'),
    headers: {'content-type': 'application/json'},
    body: jsonEncode({'name': name}),
  );
  if (response.statusCode != 200) {
    throw StateError('the emulator made no bucket: ${response.body}');
  }
  return name;
}

TomGcsBlobStore _store(String bucket, {int? partSize}) => TomGcsBlobStore(
  bucket: bucket,
  endpoint: Uri.parse(_emulator!),
  accessToken: () async => 'emulator-token',
  partSize: partSize ?? TomGcsBlobStore.defaultPartSize,
);

void main() {
  final skip = _emulator == null
      ? 'TOM_GCS_EMULATOR names no GCS emulator'
      : null;

  blobStoreConformance(
    'gcs emulator',
    () async => _store(await _newBucket()),
    skip: skip,
    // fake-gcs-server deletes whatever ifGenerationMatch names; Cloud
    // Storage honours it, and the fake in blob_store_conformance_test.dart
    // checks the store sends it.
    skipDelete: 'the emulator ignores a delete\'s ifGenerationMatch',
  );

  test('a resumable upload, its digest, a copy and a listing', () async {
    final store = _store(
      await _newBucket(),
      partSize: TomGcsBlobStore.chunkGranularity,
    );
    addTearDown(store.close);
    final bytes = Uint8List.fromList([
      for (var i = 0; i < 600 * 1024; i++) i % 253,
    ]);
    final put = await store.putBytes(
      key: 'realm/blobs/one',
      bytes: bytes,
      fileName: 'one.kdbx',
    );
    expect(await store.getBytes('realm/blobs/one'), bytes);
    final described = (await store.describe('realm/blobs/one'))!;
    expect(described.digest, put.digest);
    expect(described.fileName, 'one.kdbx');
    await store.copy('realm/blobs/one', 'realm/blobs/two');
    expect(await store.listKeys('realm/blobs'), [
      'realm/blobs/one',
      'realm/blobs/two',
    ]);
    expect(await store.deletePrefix('realm'), 2);
  }, skip: skip);

  test('the bucket checks', () async {
    final store = _store(await _newBucket());
    addTearDown(store.close);
    await store.checkBucket();
    final missing = _store('tom-no-such-bucket');
    addTearDown(missing.close);
    await expectLater(
      missing.checkBucket(),
      throwsA(predicate<Object>(TomBucketBlobStore.isNoSuchBucket)),
    );
  }, skip: skip);
}
