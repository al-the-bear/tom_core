/// The clock's setting in object storage: two nodes over one object store
/// see each other's sets and advances within the refresh interval, advances
/// made at once both apply, and a production installation finding a setting
/// object ignores and reports it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// An actual time a test moves by hand.
class _Actual extends TomClock {
  _Actual(this.time);
  DateTime time;
  @override
  DateTime now() => time;
}

/// A [TomMemoryBlobStore] counting the conditional writes that lost a race.
class _CountingStore extends TomMemoryBlobStore {
  int lostRaces = 0;

  @override
  Future<String> putConditional(
    String key,
    List<int> bytes, {
    String? ifMatch,
    bool ifAbsent = false,
    String mediaType = TomStoredBlob.defaultMediaType,
  }) async {
    try {
      return await super.putConditional(
        key,
        bytes,
        ifMatch: ifMatch,
        ifAbsent: ifAbsent,
        mediaType: mediaType,
      );
    } on TomStorageException {
      lostRaces++;
      rethrow;
    }
  }
}

class _Config extends TomBaseServerConfiguration {
  _Config() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

final _t0 = DateTime.utc(2030, 4, 1, 9);

void main() {
  late _Actual actual;
  late _CountingStore objects;

  TomControllableClock node() => TomControllableClock(
    store: TomObjectClockSettingStore(
      objects: () => objects,
      key: 'clock/setting.json',
      actual: actual,
    ),
    enabled: true,
    actual: actual,
    refreshEvery: Duration.zero,
  );

  setUp(() {
    actual = _Actual(_t0);
    objects = _CountingStore();
  });
  tearDown(TomClock.reset);

  group("TomMemoryBlobStore's conditional writes", () {
    test('MCW-01: create once, then replace only the version read', () async {
      final store = TomMemoryBlobStore();
      final first = await store.putConditional(
        'a.json',
        utf8.encode('v1'),
        ifAbsent: true,
      );
      await expectLater(
        store.putConditional('a.json', utf8.encode('again'), ifAbsent: true),
        throwsA(
          isA<TomStorageException>().having(
            (e) => e.key,
            'key',
            'storage.memory.precondition_failed',
          ),
        ),
      );
      final read = await store.getVersioned('a.json');
      expect(utf8.decode(read!.bytes), 'v1');
      expect(read.etag, first);
      final second = await store.putConditional(
        'a.json',
        utf8.encode('v2'),
        ifMatch: first,
      );
      expect(second, isNot(first));
      await expectLater(
        store.putConditional('a.json', utf8.encode('v3'), ifMatch: first),
        throwsA(predicate(TomConditionalObjectStore.isLostRace, 'a lost race')),
      );
      expect(store.textOf('a.json'), 'v2');
    });

    test(
      'MCW-02: a plain put changes the version; a missing object has none',
      () async {
        final store = TomMemoryBlobStore();
        final first = await store.putConditional('a.json', const [
          1,
        ], ifAbsent: true);
        await store.putBytes(key: 'a.json', bytes: const [2]);
        expect((await store.getVersioned('a.json'))!.etag, isNot(first));
        expect(await store.getVersioned('missing.json'), isNull);
        expect(
          () => store.putConditional('a.json', const []),
          throwsArgumentError,
        );
      },
    );
  });

  group('TomObjectClockSettingStore', () {
    test('OCS-01: a set on one node is seen on another within the refresh '
        'interval', () async {
      final a = node();
      final b = node();
      expect(b.now(), _t0, reason: 'unset; starts reading the object');
      await pumpEventQueue();

      await a.setAsync(DateTime.utc(2035), frozen: true);
      expect(a.now(), DateTime.utc(2035));

      actual.time = _t0.add(const Duration(milliseconds: 500));
      expect(b.now(), actual.time, reason: 'read less than a second ago');

      actual.time = _t0.add(const Duration(seconds: 1));
      b.now(); // starts the refresh
      await pumpEventQueue();
      expect(b.now(), DateTime.utc(2035));
    });

    test('OCS-02: advances made at once on two nodes both apply', () async {
      final a = node();
      final b = node();
      await a.setAsync(DateTime.utc(2035), frozen: true);
      await Future.wait([
        a.advanceAsync(const Duration(hours: 1)),
        b.advanceAsync(const Duration(hours: 1)),
      ]);
      expect(objects.lostRaces, greaterThan(0), reason: 'the writes raced');
      final store = a.store as TomObjectClockSettingStore;
      await store.refresh();
      expect(a.now(), DateTime.utc(2035, 1, 1, 2));
    });

    test('OCS-03: freeze, resume and reset reach the other node', () async {
      final a = node();
      final b = node();
      await a.setAsync(DateTime.utc(2035));
      await a.freezeAsync();
      final frozenAt = a.now();
      await (b.store as TomObjectClockSettingStore).refresh();
      actual.time = actual.time.add(const Duration(minutes: 5));
      expect(b.now(), frozenAt);

      await b.resetAsync();
      await (a.store as TomObjectClockSettingStore).refresh();
      expect(a.now(), actual.time, reason: 'reset: the actual time again');
      expect(a.isSet, isFalse);
      expect(objects.textOf('clock/setting.json'), contains('cleared'));
    });

    test('OCS-04: the synchronous changes say the store writes '
        'asynchronously', () {
      expect(
        () => node().set(DateTime.utc(2035)),
        throwsA(
          isA<TomClockException>().having(
            (e) => e.key,
            'key',
            'clock.error.asynchronous_store',
          ),
        ),
      );
    });

    test(
      'OCS-05: a store that cannot write conditionally is refused',
      () async {
        TomBlobStoreInfo.register(
          'plain',
          TomDirectoryBlobStore(Directory('build/x')),
        );
        addTearDown(() => TomBlobStoreInfo.stores.remove('plain'));
        final store = TomServerClock.objectStore('plain:clock.json');
        expect(
          () => store.objects,
          throwsA(
            isA<TomStorageException>().having(
              (e) => e.key,
              'key',
              'storage.clock_object.not_conditional',
            ),
          ),
        );
      },
    );
  });

  group('TomServerClock over object storage', () {
    late TomMemoryAuditSink audit;

    setUp(() {
      TomBlobStoreInfo.register('shared', objects);
      audit = TomMemoryAuditSink();
      TomAuditTrail.install(audit);
    });
    tearDown(() {
      TomBlobStoreInfo.stores.remove('shared');
      TomAuditTrail.uninstall();
    });

    test('OCS-06: with test support the clock follows the object', () async {
      final clock = TomServerClock.install(
        _Config()
          ..testSupport = true
          ..testClockObject = 'shared:test/clock.json',
      );
      expect(TomClock.current, same(clock));
      await clock.setAsync(DateTime.utc(2036), frozen: true);
      expect(tomNow(), DateTime.utc(2036));
      await clock.advanceAsync(const Duration(days: 1));
      expect(tomNow(), DateTime.utc(2036, 1, 2));
      expect(objects.textOf('test/clock.json'), contains('2036-01-02'));
    });

    test(
      'OCS-07: a production installation ignores a setting object, '
      'answers the actual time, and raises an alert and an audit entry',
      () async {
        final writer = node();
        await writer.setAsync(DateTime.utc(2040), frozen: true);
        final clock = TomServerClock.install(
          _Config()..testClockObject = 'shared:clock/setting.json',
        );
        expect(clock.enabled, isFalse);
        tomNow(); // the first look starts reading the object
        await (clock.store as TomObjectClockSettingStore).refresh();
        final now = tomNow();
        expect(now.year, isNot(2040));
        tomNow();
        await pumpEventQueue();
        final entries = audit.records
            .where((r) => r.target == TomServerClock.auditTarget)
            .toList();
        expect(entries, hasLength(1), reason: 'once per setting');
        expect(entries.single.targetKey, contains('shared:clock/setting.json'));
        expect(entries.single.outcome, TomAuditOutcome.failed);
        expect(
          () => clock.advanceAsync(const Duration(hours: 1)),
          throwsA(isA<TomClockException>()),
        );
      },
    );
  });
}
