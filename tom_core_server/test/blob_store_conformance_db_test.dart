/// The conditional-write conformance suite on the database backend, against
/// the database the DB suites run against: the manifest's `upload_id` as the
/// version, swapped by `UPDATE … WHERE storage_key = ? AND upload_id = ?`; and
/// two stores — two nodes — racing on one key, of which exactly one wins and
/// the loser's staged chunks are removed.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/blob_store_conformance.dart';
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
  });

  tearDownAll(() async {
    if (!reachable) return;
    TomBean.resetBeanContext();
    await TestDatabase.reset();
  });

  Future<TomDatabaseBlobStore> fresh() async {
    final store = TomDatabaseBlobStore(datasource, chunkSize: 4);
    await store.ensureSchema();
    await datasource.executeCommand('DELETE FROM $defaultBlobManifestTable');
    await datasource.executeCommand('DELETE FROM $defaultBlobChunkTable');
    return store;
  }

  blobStoreConformance('database', fresh, skip: skipReason);

  test('BSC-R1: two nodes race on one key; one wins, the loser leaves no '
      'chunks', () async {
    final a = await fresh();
    final b = TomDatabaseBlobStore(datasource, chunkSize: 4);
    final base = await a.putIfAbsent('k', utf8.encode('base'));
    for (var i = 0; i < 10; i++) {
      final current = (await a.getVersioned('k'))!.version;
      final outcomes = await Future.wait([
        for (final (store, text) in [(a, 'left $i'), (b, 'right $i')])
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
    expect(await a.purgeOrphanedChunks(), 0, reason: 'nothing left behind');
  }, skip: skipReason);
}
