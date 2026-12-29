/// The conditional-write conformance suite every `TomBlobStore` backend that
/// [TomBlobStore.supportsConditionalWrites] runs: a create refused when the
/// key is taken, a swap refused on a stale version, a version changed by every
/// write (a copy and a move onto the key included), two concurrent writers of which exactly one wins, conditional
/// deletes where the backend offers them, and the one error key
/// `storage.precondition_failed`.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _refused(String key) =>
    throwsA(isA<TomStorageException>().having((e) => e.key, 'key', key));

final Matcher _lost = _refused(TomBlobStore.preconditionFailedKey);

/// Registers the suite for the backend [name], each test on a store [create]
/// answers (empty, or holding keys of other tests only). [skipDelete] skips
/// the conditional delete alone (an emulator that ignores its condition).
/// [versionFollowsContent] marks a backend whose version is derived from the
/// bytes (S3's ETag is their MD5), where copying the same bytes onto a key
/// again keeps its version by the service's own semantics.
void blobStoreConformance(
  String name,
  Future<TomBlobStore> Function() create, {
  bool conditionalDelete = true,
  bool versionFollowsContent = false,
  Object? skip,
  Object? skipDelete,
}) {
  group('$name conditional writes', () {
    late TomBlobStore store;
    setUp(() async => store = await create());

    test('BSC-01: putIfAbsent creates once; the version reads back', () async {
      expect(store.supportsConditionalWrites, isTrue);
      final version = await store.putIfAbsent(
        'bsc/one.json',
        utf8.encode('{"a":1}'),
        mediaType: 'application/json',
      );
      expect(version, isNotEmpty);
      await expectLater(
        store.putIfAbsent('bsc/one.json', utf8.encode('again')),
        _lost,
      );
      final read = (await store.getVersioned('bsc/one.json'))!;
      expect(utf8.decode(read.bytes), '{"a":1}');
      expect(read.version, version);
      final described = (await store.describeVersioned('bsc/one.json'))!;
      expect(described.version, version);
      expect(described.blob.byteCount, 7);
      expect(described.blob.mediaType, startsWith('application/json'));
      expect(await store.getBytes('bsc/one.json'), utf8.encode('{"a":1}'));
    });

    test('BSC-02: putIfMatch swaps on the current version only', () async {
      final first = await store.putIfAbsent('bsc/two', utf8.encode('v1'));
      final second = await store.putIfMatch(
        'bsc/two',
        first,
        utf8.encode('v2'),
      );
      expect(second, isNot(first));
      await expectLater(
        store.putIfMatch('bsc/two', first, utf8.encode('v3')),
        _lost,
      );
      expect(utf8.decode((await store.getVersioned('bsc/two'))!.bytes), 'v2');
      await expectLater(
        store.putIfMatch('bsc/absent', second, utf8.encode('x')),
        _lost,
      );
      expect(await store.getVersioned('bsc/absent'), isNull);
      expect(await store.describeVersioned('bsc/absent'), isNull);
    });

    test('BSC-03: an unconditional write changes the version', () async {
      final first = await store.putIfAbsent('bsc/three', utf8.encode('v1'));
      await store.putBytes(key: 'bsc/three', bytes: utf8.encode('v2'));
      final now = (await store.getVersioned('bsc/three'))!;
      expect(now.version, isNot(first));
      expect(utf8.decode(now.bytes), 'v2');
      await expectLater(
        store.putIfMatch('bsc/three', first, utf8.encode('v3')),
        _lost,
      );
      await store.putIfMatch('bsc/three', now.version, utf8.encode('v3'));
    });

    test('BSC-04: two writers on one version: exactly one wins', () async {
      final base = await store.putIfAbsent('bsc/race', utf8.encode('base'));
      final outcomes = await Future.wait([
        for (final text in ['left', 'right'])
          store
              .putIfMatch('bsc/race', base, utf8.encode(text))
              .then<Object>((v) => text, onError: (Object e) => e),
      ]);
      final winners = outcomes.whereType<String>().toList();
      expect(winners, hasLength(1));
      expect(
        outcomes.whereType<TomStorageException>().single.key,
        TomBlobStore.preconditionFailedKey,
      );
      expect(
        utf8.decode((await store.getVersioned('bsc/race'))!.bytes),
        winners.single,
      );
    });

    test('BSC-05: two creators of one key: exactly one wins', () async {
      final outcomes = await Future.wait([
        for (final text in ['left', 'right'])
          store
              .putIfAbsent('bsc/create', utf8.encode(text))
              .then<Object>((v) => text, onError: (Object e) => e),
      ]);
      final winners = outcomes.whereType<String>().toList();
      expect(winners, hasLength(1));
      expect(
        TomBlobStore.isPreconditionFailed(
          outcomes.whereType<TomStorageException>().single,
        ),
        isTrue,
      );
      expect(
        utf8.decode((await store.getVersioned('bsc/create'))!.bytes),
        winners.single,
      );
    });

    test('BSC-06: deleteIfMatch, or its refusal', () async {
      final version = await store.putIfAbsent('bsc/del', utf8.encode('x'));
      expect(store.supportsConditionalDelete, conditionalDelete);
      if (!conditionalDelete) {
        await expectLater(
          store.deleteIfMatch('bsc/del', version),
          _refused(TomBlobStore.conditionalUnsupportedKey),
        );
        expect(await store.exists('bsc/del'), isTrue);
        return;
      }
      final next = await store.putIfMatch('bsc/del', version, [1]);
      await expectLater(store.deleteIfMatch('bsc/del', version), _lost);
      expect(await store.exists('bsc/del'), isTrue);
      await store.deleteIfMatch('bsc/del', next);
      expect(await store.exists('bsc/del'), isFalse);
      await expectLater(store.deleteIfMatch('bsc/del', next), _lost);
      expect(
        await store.putIfAbsent('bsc/del', utf8.encode('again')),
        isNotEmpty,
        reason: 'a deleted key can be created again',
      );
    }, skip: skipDelete);

    test(
      'BSC-08: a copy or a move onto a held key changes its version',
      () async {
        await store.putBytes(key: 'bsc/src', bytes: utf8.encode('source'));
        final held = await store.putIfAbsent('bsc/dst', utf8.encode('held'));
        await store.copy('bsc/src', 'bsc/dst');
        final copied = (await store.getVersioned('bsc/dst'))!;
        expect(utf8.decode(copied.bytes), 'source');
        expect(copied.version, isNot(held));
        await expectLater(
          store.putIfMatch('bsc/dst', held, utf8.encode('stale')),
          _lost,
        );
        var current = copied.version;
        if (!versionFollowsContent) {
          // The same bytes copied again are still a write of the key.
          await store.copy('bsc/src', 'bsc/dst');
          final again = (await store.describeVersioned('bsc/dst'))!.version;
          expect(again, isNot(current));
          await expectLater(
            store.putIfMatch('bsc/dst', current, utf8.encode('stale')),
            _lost,
          );
          current = again;
        }

        await store.putBytes(key: 'bsc/mover', bytes: utf8.encode('moved'));
        await store.move('bsc/mover', 'bsc/dst');
        final moved = (await store.getVersioned('bsc/dst'))!;
        expect(utf8.decode(moved.bytes), 'moved');
        expect(moved.version, isNot(current));
        await expectLater(
          store.putIfMatch('bsc/dst', current, utf8.encode('stale')),
          _lost,
        );
        await store.putIfMatch('bsc/dst', moved.version, utf8.encode('next'));
        expect(
          utf8.decode((await store.getVersioned('bsc/dst'))!.bytes),
          'next',
        );
      },
    );

    test('BSC-07: keys are validated as by every other call', () async {
      await expectLater(
        store.putIfAbsent('../escape', [1]),
        _refused('storage.blob.invalid_key'),
      );
      await expectLater(
        store.getVersioned('../escape'),
        _refused('storage.blob.invalid_key'),
      );
    });
  }, skip: skip);
}
