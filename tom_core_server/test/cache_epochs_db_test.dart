/// Cache epochs in a database table, and an epoch raised across two nodes.
///
/// A node is a process with caches of its own. A spawned isolate has separate
/// static state — its own caches, its own installed epoch store — so it is a
/// second node in every respect that matters here; the only thing the two
/// share is the database, which is exactly what the store relies on.
@Tags(['db'])
library;

import 'dart:async';
import 'dart:isolate';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

const _pollInterval = Duration(milliseconds: 200);
const _cacheName = 'epoch_db_rights';
const _changeTable = 'cache_epoch_change';

/// Node B: caches alice's rights in tenant acme, tagged with acme's epoch,
/// reports ready, then answers node A's two signals:
///
///  * `rolledBack` — after two poll intervals, whether the entry is still held
///    and the epoch it knows;
///  * `committed` — how long after the signal its cache dropped the entry
///    (without a read: the sweep), or `-1` if it did not within ten seconds.
Future<void> _nodeB(List<Object> args) async {
  final config = (args[0] as Map).cast<String, dynamic>();
  final ready = args[1] as SendPort;
  final result = args[2] as SendPort;
  final signals = ReceivePort();
  ready.send(signals.sendPort);

  initializeReflection();
  await TomDataSourceInfo.initializeDatasourceInfo(config);
  await TomCacheEpochs.install(
    TomSqlCacheEpochs.named(
      TestDatabase.datasourceName,
      pollInterval: _pollInterval,
    ),
  );
  final cache = TomCache(_cacheName);
  TomCacheManager.addCache(cache);
  final tag = TomCacheEpochs.installed.tag('rights', 'acme');
  await TomCache.toNameCacheAtEpoch(_cacheName, 'acme:alice', 'admin', tag);
  ready.send(tag.epoch);

  await for (final signal in signals) {
    if (signal == 'rolledBack') {
      await Future<void>.delayed(_pollInterval * 2);
      result.send([
        cache.getEntry('acme:alice') != null,
        TomCacheEpochs.installed.epochOf('rights', 'acme'),
      ]);
    } else if (signal == 'committed') {
      final clock = Stopwatch()..start();
      var droppedAfter = -1;
      while (clock.elapsed < const Duration(seconds: 10)) {
        if (cache.getEntry('acme:alice') == null) {
          droppedAfter = clock.elapsedMilliseconds;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      result.send([
        droppedAfter,
        TomCacheEpochs.installed.epochOf('rights', 'acme'),
      ]);
      break;
    }
  }
  signals.close();
  cache.stopTimers();
  await TomCacheEpochs.reset();
}

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'tool/run_db_tests.sh or tool/run_db_tests_postgres.sh';

  group('TomSqlCacheEpochs (DB-backed)', () {
    late TomDataSource ds;

    setUpAll(() async {
      initializeReflection();
      ds = (await TestDatabase.register()).datasource;
      await TestDatabase.execute(
        ds,
        'CREATE TABLE IF NOT EXISTS $_changeTable ('
        'id VARCHAR(64) NOT NULL PRIMARY KEY, grade VARCHAR(16) NOT NULL)',
      );
    });

    setUp(() async {
      await TestDatabase.execute(
        ds,
        cacheEpochTableDdl(defaultCacheEpochTable),
      );
      await ds.executeCommand('DELETE FROM $defaultCacheEpochTable');
      await ds.executeCommand('DELETE FROM $_changeTable');
    });

    tearDown(() async {
      await TomCacheEpochs.reset();
    });

    /// A grade changed in tenant acme, its epoch raised in the same
    /// transaction; [fail] refuses the transaction after both writes.
    Future<int> changeGrade(TomCacheEpochs epochs, {bool fail = false}) =>
        TomTransactionManager.runInTransaction((_) async {
          await ds.executeCommand(
            'INSERT INTO $_changeTable (id, grade) VALUES (:id, :grade)',
            {
              'id': 'acme:alice:${DateTime.now().microsecondsSinceEpoch}',
              'grade': 'read',
            },
          );
          final epoch = await epochs.raise('rights', 'acme');
          if (fail) throw StateError('the change is refused after the raise');
          return epoch;
        });

    Future<int?> storedEpoch() async {
      final result = await (ds as TomSqlDatasource).executeResult(
        'SELECT epoch FROM $defaultCacheEpochTable '
        "WHERE namespace = 'rights' AND epoch_key = 'acme'",
      );
      return result.rows.isEmpty
          ? null
          : int.parse(result.rows.single.text('epoch')!);
    }

    test('every raise adds one to the row, starting from 1', () async {
      final epochs = TomSqlCacheEpochs(ds);
      expect(await epochs.raise('rights', 'acme'), 1);
      expect(await epochs.raise('rights', 'acme'), 2);
      expect(await epochs.raise('rights', 'other'), 1);
      expect(await storedEpoch(), 2);
      expect(
        epochs.epochOf('rights', 'acme'),
        2,
        reason: 'a raise outside a transaction is known here at once',
      );
    });

    test('a raise in a committed transaction is stored with the change, and '
        'known after the next read', () async {
      final epochs = TomSqlCacheEpochs(ds);
      epochs.use('rights');
      expect(await changeGrade(epochs), 1);
      expect(await storedEpoch(), 1);
      expect(
        epochs.epochOf('rights', 'acme'),
        0,
        reason: 'inside a transaction the raise waits for the next read',
      );
      await epochs.refresh();
      expect(epochs.epochOf('rights', 'acme'), 1);
    });

    test('a rolled-back raise changes nothing', () async {
      final epochs = TomSqlCacheEpochs(ds);
      await epochs.raise('rights', 'acme');
      await expectLater(changeGrade(epochs, fail: true), throwsStateError);
      expect(await storedEpoch(), 1, reason: 'the raise rolled back');
      final count = await (ds as TomSqlDatasource).executeResult(
        'SELECT id FROM $_changeTable',
      );
      expect(count.rows, isEmpty, reason: 'and so did the change');
      await epochs.refresh();
      expect(epochs.epochOf('rights', 'acme'), 1);
    });

    test('one query reads every namespace in use, and a namespace not in use '
        'is not read', () async {
      final writer = TomSqlCacheEpochs(ds);
      await writer.raise('rights', 'acme');
      await writer.raise('policies', 'acme');
      await writer.raise('unused', 'acme');

      final reader = TomSqlCacheEpochs(ds);
      reader
        ..use('rights')
        ..use('policies');
      await reader.refresh();
      expect(reader.epochOf('rights', 'acme'), 1);
      expect(reader.epochOf('policies', 'acme'), 1);
      expect(reader.epochOf('unused', 'acme'), 0);
      expect(reader.age, isNotNull);
    });

    test(
      'the store names its staleness bound and polls once started',
      () async {
        final epochs = TomSqlCacheEpochs(ds, pollInterval: _pollInterval);
        expect(epochs.stalenessBound, _pollInterval);
        await epochs.start();
        addTearDown(epochs.stop);
        expect(epochs.isRunning, isTrue);
        final first = epochs.age!;
        await Future<void>.delayed(_pollInterval * 3);
        expect(
          epochs.age!,
          lessThan(first + _pollInterval * 2),
          reason: 'read again since',
        );
      },
    );

    test('on one node, the node drops its own retired entries', () async {
      final epochs = TomSqlCacheEpochs(ds, pollInterval: _pollInterval);
      await TomCacheEpochs.install(epochs);
      final cache = TomCache(_cacheName);
      TomCacheManager.addCache(cache);
      addTearDown(() => TomCacheManager.removeCache(_cacheName)?.stopTimers());
      final tag = epochs.tag('rights', 'acme');
      await TomCache.toNameCacheAtEpoch(_cacheName, 'acme:alice', 'admin', tag);

      await changeGrade(epochs);
      await Future<void>.delayed(
        _pollInterval * 2 + const Duration(milliseconds: 200),
      );
      expect(cache.getEntry('acme:alice'), isNull);
    });

    test('an epoch raised in a committed transaction on one node drops the '
        'other node\'s entries within the bound; a rolled-back one changes '
        'nothing', () async {
      final readyPort = ReceivePort();
      final resultPort = ReceivePort();
      await Isolate.spawn(_nodeB, <Object>[
        TestDatabase.datasourceConfig,
        readyPort.sendPort,
        resultPort.sendPort,
      ]);
      final ready = StreamIterator(readyPort);
      await ready.moveNext();
      final signals = ready.current as SendPort;
      await ready.moveNext();
      expect(ready.current, 0, reason: 'node B cached at epoch 0');
      final results = StreamIterator(resultPort);

      // Node A: this isolate.
      final nodeA = TomSqlCacheEpochs(ds, pollInterval: _pollInterval);

      await expectLater(changeGrade(nodeA, fail: true), throwsStateError);
      signals.send('rolledBack');
      await results.moveNext();
      expect(results.current, [
        true,
        0,
      ], reason: 'node B keeps its entry and knows no raise');

      await changeGrade(nodeA);
      signals.send('committed');
      await results.moveNext().timeout(const Duration(seconds: 20));
      final [droppedAfterMs as int, epoch as int] = results.current as List;
      readyPort.close();
      resultPort.close();
      expect(droppedAfterMs, isNot(-1), reason: 'node B never dropped it');
      expect(
        droppedAfterMs,
        lessThan(_pollInterval.inMilliseconds + 1000),
        reason: 'dropped within the poll interval plus one query',
      );
      expect(epoch, 1);
    });
  }, skip: skipReason);
}
