/// Cache epochs on one node: tags, the read check, the sweep and the age.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

const _cacheName = 'epoch_test_rights';

void main() {
  late TomCache cache;

  setUp(() async {
    await TomCacheEpochs.reset();
    cache = TomCache(_cacheName, maximumEntries: 100);
    TomCacheManager.addCache(cache);
  });

  tearDown(() async {
    TomCacheManager.removeCache(_cacheName)?.stopTimers();
    await TomCacheEpochs.reset();
  });

  group('TomCacheEpochTag', () {
    test('is a value', () {
      expect(
        const TomCacheEpochTag('rights', 'acme', 3),
        const TomCacheEpochTag('rights', 'acme', 3),
      );
      expect(
        const TomCacheEpochTag('rights', 'acme', 3),
        isNot(const TomCacheEpochTag('rights', 'acme', 4)),
      );
      expect(
        const TomCacheEpochTag('rights', 'acme', 3).toString(),
        'TomCacheEpochTag(rights/acme@3)',
      );
    });
  });

  group('TomMemoryCacheEpochs', () {
    test('an epoch never raised is 0, and every raise adds one', () async {
      final epochs = TomCacheEpochs.installed;
      expect(epochs, isA<TomMemoryCacheEpochs>());
      expect(epochs.epochOf('rights', 'acme'), 0);
      expect(await epochs.raise('rights', 'acme'), 1);
      expect(await epochs.raise('rights', 'acme'), 2);
      expect(epochs.epochOf('rights', 'acme'), 2);
      expect(epochs.epochOf('rights', 'other'), 0);
      expect(epochs.stalenessBound, Duration.zero);
    });

    test('a tag puts its namespace among those read', () {
      final epochs = TomCacheEpochs.installed;
      expect(epochs.namespaces, isEmpty);
      expect(
        epochs.tag('rights', 'acme'),
        const TomCacheEpochTag('rights', 'acme', 0),
      );
      expect(epochs.namespaces, {'rights'});
    });

    test('a tag is current until its epoch is raised', () async {
      final epochs = TomCacheEpochs.installed;
      final tag = epochs.tag('rights', 'acme');
      expect(epochs.isCurrent(tag), isTrue);
      await epochs.raise('rights', 'other');
      expect(epochs.isCurrent(tag), isTrue, reason: 'another key was raised');
      await epochs.raise('rights', 'acme');
      expect(epochs.isCurrent(tag), isFalse);
      expect(epochs.isCurrent(epochs.tag('rights', 'acme')), isTrue);
    });

    test('names wider than their columns are refused', () async {
      final epochs = TomCacheEpochs.installed;
      await expectLater(
        epochs.raise('n' * (tomCacheEpochNamespaceLength + 1), 'k'),
        throwsA(
          isA<TomCacheException>().having(
            (e) => e.key,
            'key',
            'cache.epoch.name_too_long',
          ),
        ),
      );
      await expectLater(
        epochs.raise('rights', 'k' * (tomCacheEpochKeyLength + 1)),
        throwsA(isA<TomCacheException>()),
      );
      expect(
        () => epochs.tag('n' * (tomCacheEpochNamespaceLength + 1), 'k'),
        throwsA(isA<TomCacheException>()),
      );
    });

    test('the age is measured from the last read', () async {
      final epochs = TomMemoryCacheEpochs();
      expect(epochs.age, isNull, reason: 'never read');
      await epochs.start();
      expect(epochs.age, isNotNull);
      expect(epochs.age!, lessThan(const Duration(seconds: 1)));
    });
  });

  group('tagged cache entries', () {
    test('a raise drops the entries tagged with an older epoch, in every '
        'cache, and leaves the rest', () async {
      final epochs = TomCacheEpochs.installed;
      final acme = epochs.tag('rights', 'acme');
      final other = epochs.tag('rights', 'other');
      await TomCache.toNameCacheAtEpoch(_cacheName, 'acme:alice', 'read', acme);
      await TomCache.toNameCacheAtEpoch(
        _cacheName,
        'other:bob',
        'write',
        other,
      );
      await TomCache.toNameCache(_cacheName, 'untagged', 'kept');

      await epochs.raise('rights', 'acme');

      // Dropped by the sweep, not merely hidden from a read.
      expect(cache.getEntry('acme:alice'), isNull);
      expect(cache.getEntry('other:bob'), isNotNull);
      expect(cache.getEntry('untagged'), isNotNull);
      expect(
        await TomCache.fromNameCache<String>(_cacheName, 'other:bob'),
        'write',
      );
    });

    test('a value computed before the raise and stored after it reads as a '
        'miss', () async {
      final epochs = TomCacheEpochs.installed;
      final tag = epochs.tag('rights', 'acme'); // before the data is read
      await epochs.raise('rights', 'acme'); // the change commits meanwhile
      await TomCache.toNameCacheAtEpoch(_cacheName, 'acme:alice', 'stale', tag);

      expect(cache.getEntry('acme:alice'), isNotNull, reason: 'stored');
      expect(
        await TomCache.fromNameCache<String>(_cacheName, 'acme:alice'),
        isNull,
      );
      expect(cache.getEntry('acme:alice'), isNull, reason: 'dropped on read');
    });

    test('a read of a retired entry is counted as retired', () async {
      final epochs = TomCacheEpochs.installed;
      final before = _lookups('retired');
      final tag = epochs.tag('rights', 'acme');
      await epochs.raise('rights', 'acme');
      await TomCache.toNameCacheAtEpoch(_cacheName, 'k', 'v', tag);
      await TomCache.fromNameCache<String>(_cacheName, 'k');
      expect(_lookups('retired'), before + 1);
    });

    test('a tagged entry keeps the cache\'s default lifetime', () async {
      TomCacheManager.removeCache(_cacheName)?.stopTimers();
      cache = TomCache(_cacheName, deleteEntriesAfterSeconds: 60);
      TomCacheManager.addCache(cache);
      final tag = TomCacheEpochs.installed.tag('rights', 'acme');
      await TomCache.toNameCacheAtEpoch(_cacheName, 'k', 'v', tag);
      final entry = cache.getEntry('k')!;
      expect(entry.epoch, tag);
      expect(entry.deletionTime, isNotNull);
      cache.stopTimers();
    });

    test('a hand-built entry carries its epoch too', () async {
      final epochs = TomCacheEpochs.installed;
      final tag = epochs.tag('rights', 'acme');
      cache.putEntry('k', TomCacheEntry.atEpoch('v', tag));
      expect(TomCacheManager.dropRetired(epochs), 0);
      await epochs.raise('rights', 'acme');
      expect(cache.getEntry('k'), isNull);
    });
  });

  group('TomSqlCacheEpochs refusals', () {
    test('a data source that is not registered is refused by name', () {
      expect(
        () => TomSqlCacheEpochs.named('no_such_datasource'),
        throwsA(
          isA<TomCacheException>()
              .having((e) => e.key, 'key', 'cache.epoch.unknown_datasource')
              .having(
                (e) => e.parameters?['datasource'],
                'datasource',
                'no_such_datasource',
              ),
        ),
      );
    });

    test('a raise whose row cannot be read back is refused', () async {
      final epochs = TomSqlCacheEpochs(
        _SilentDataSource(),
        createSchema: false,
      );
      await expectLater(
        epochs.raise('rights', 'acme'),
        throwsA(
          isA<TomCacheException>().having(
            (e) => e.key,
            'key',
            'cache.epoch.raise_unreported',
          ),
        ),
      );
      expect(epochs.epochOf('rights', 'acme'), 0);
    });
  });

  group('installing', () {
    test('install starts the new store and stops the old one', () async {
      final store = _RecordingEpochs();
      await TomCacheEpochs.install(store);
      expect(TomCacheEpochs.installed, same(store));
      expect(store.started, isTrue);
      await TomCacheEpochs.reset();
      expect(store.stopped, isTrue);
    });

    test('the installed store reports its age as a gauge', () async {
      final store = _RecordingEpochs();
      await TomCacheEpochs.install(store);
      final snapshot = await TomMetrics.registry.collect();
      final age = snapshot.where((m) => m.name == tomCacheEpochAgeMetric);
      expect(age, hasLength(1));
      expect(age.single.points.single.value, lessThan(1));
    });
  });
}

int _lookups(String result) {
  final counter = TomMetrics.registry.counter(
    tomCacheLookupsMetric,
    help: 'Cache reads, by cache and result: hit, miss, expired or retired.',
  );
  return counter.valueOf({'cache': _cacheName, 'result': result}).toInt();
}

class _RecordingEpochs extends TomMemoryCacheEpochs {
  bool started = false;
  bool stopped = false;

  @override
  Future<void> start() async {
    started = true;
    await super.start();
  }

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

/// A data source that accepts every command and answers no row.
class _SilentDataSource implements TomDataSource {
  @override
  TomStandardSqlDialect get sqlDialect => MariadbSqlDialect();

  @override
  Future<BigInt> executeCommand(
    String command, [
    Map<String, dynamic>? params,
  ]) async => BigInt.one;

  @override
  Future<List<T>> executeQuery<T extends Object>(
    String command, [
    Map<String, dynamic>? params,
    Type? resultType,
  ]) async => <T>[];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
