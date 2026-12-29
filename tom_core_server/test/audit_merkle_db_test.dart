/// The shared Merkle log store against the database the DB suites run
/// against: two nodes appending to one log interleaved and racing for the same
/// positions, each leaf landing once at one index, proofs from either node
/// verifying against the other's root, and a leaf found by its key.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  late TomDataSource datasource;

  setUpAll(() async {
    if (!reachable) return;
    initializeReflection();
    datasource = (await TestDatabase.register()).datasource;
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultMerkleLeafTable',
    );
  });

  tearDownAll(() async {
    if (!reachable) return;
    TomBean.resetBeanContext();
    await TestDatabase.reset();
  });

  group('TomSqlMerkleLogStore', () {
    setUp(() async {
      await TomSqlMerkleLogStore(datasource, logId: 'audit').deleteAll();
      await TomSqlMerkleLogStore(datasource, logId: 'other').deleteAll();
    });

    test('MLD-1: two nodes append to one log; every leaf lands once, and '
        'proofs agree', () async {
      final a = TomMerkleLog(
        logId: 'audit',
        store: TomSqlMerkleLogStore(datasource, logId: 'audit'),
      );
      final b = TomMerkleLog(
        logId: 'audit',
        store: TomSqlMerkleLogStore(datasource, logId: 'audit'),
      );
      final leaves = await Future.wait([
        for (var i = 0; i < 30; i++)
          (i.isEven ? a : b).append(utf8.encode('leaf $i'), key: 'k$i'),
      ]);
      expect(leaves.map((l) => l.index).toSet(), hasLength(30));
      expect(await a.size(), 30);
      expect(await b.size(), 30);
      final head = await b.head();
      expect((await a.head()).rootHash, head.rootHash);
      for (final leaf in [leaves.first, leaves[17], leaves.last]) {
        final stored = (await a.leafByKey(leaf.key!))!;
        expect(stored.index, leaf.index);
        expect(utf8.decode(stored.data), utf8.decode(leaf.data));
        expect(
          TomMerkleTree.verifyInclusion(
            leafHash: stored.hash,
            index: stored.index,
            treeSize: 30,
            proof: await a.inclusionProof(stored.index),
            rootHash: head.rootHash,
          ),
          isTrue,
        );
      }
      final at12 = await b.head(treeSize: 12);
      expect(
        TomMerkleTree.verifyConsistency(
          first: 12,
          second: 30,
          firstRoot: at12.rootHash,
          secondRoot: head.rootHash,
          proof: await a.consistencyProof(12),
        ),
        isTrue,
      );
    }, skip: skipReason);

    test('MLD-2: a position taken is refused; logs are kept apart', () async {
      final store = TomSqlMerkleLogStore(datasource, logId: 'audit');
      expect(await store.append(TomMerkleLeaf(index: 0, data: [1])), isTrue);
      expect(await store.append(TomMerkleLeaf(index: 0, data: [2])), isFalse);
      expect(
        await store.append(TomMerkleLeaf(index: 2, data: [3])),
        isFalse,
        reason: 'no leaf 1 yet',
      );
      final other = TomSqlMerkleLogStore(datasource, logId: 'other');
      expect(await other.leafHashes(), isEmpty);
      expect(await other.append(TomMerkleLeaf(index: 0, data: [9])), isTrue);
      expect((await store.leaf(0))!.data, [1]);
      expect(await store.indexOfKey('none'), isNull);

      expect(await store.append(TomMerkleLeaf(index: 1, data: [4])), isTrue);
      expect(await store.append(TomMerkleLeaf(index: 2, data: [5])), isTrue);
      await datasource.executeCommand(
        "DELETE FROM $defaultMerkleLeafTable WHERE log_id = 'audit' "
        'AND leaf_index = 1',
      );
      await expectLater(
        store.leafHashes(),
        throwsA(
          isA<TomAuditException>().having(
            (e) => e.key,
            'key',
            'audit.merkle.gap',
          ),
        ),
        reason: 'a removed leaf is reported, never closed over',
      );
    }, skip: skipReason);

    test('MLD-3: the audit trail backed by the shared log', () async {
      final log = TomMerkleLog(
        logId: 'audit',
        store: TomSqlMerkleLogStore(datasource, logId: 'audit'),
      );
      final sink = TomMerkleAuditSink(TomMemoryAuditSink(), log);
      for (var i = 0; i < 5; i++) {
        await sink.write(
          TomAuditRecord(
            id: 'r$i',
            timestamp: DateTime.utc(2030),
            actor: TomAuditActor(username: 'ada'),
            action: TomAuditAction.update,
            target: 'Order',
            outcome: TomAuditOutcome.succeeded,
          ),
        );
      }
      final leaf = (await log.leafByKey('r3'))!;
      final entry = jsonDecode(utf8.decode(leaf.data)) as Map;
      expect(entry['index'], 3);
      expect((entry['record'] as Map)['id'], 'r3');
    }, skip: skipReason);
  });
}
