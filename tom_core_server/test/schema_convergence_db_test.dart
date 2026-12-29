/// The live half of the application-entity convergence check:
/// `TomSchemaConvergenceCheck.verifyLive` compares an entity model with the
/// tables a connected database actually has, so a table edited by hand after
/// its migration ran — which no reading of the migration chain can see — is
/// reported.
///
/// `@Tags(['db'])`, self-skipping without a server; bring one up with
/// `testkit :test --profile db` (MariaDB) or `--profile db-postgres`.
@Tags(['db'])
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart' show FixtureTaskRecord;
import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

/// The schema label the fixture entity is checked under; it declares none, so
/// any label selects it.
const String _schema = 'fixture_schema';

void main() async {
  final reachable = await TestDatabase.isReachable();
  final skip = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable at '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres.';

  late TomDataSourceInfo dsi;
  final check = TomSchemaConvergenceCheck();

  setUpAll(() async {
    if (!reachable) return;
    initializeReflection();
    dsi = await TestDatabase.register();
    addTearDown(TestDatabase.reset);
  });

  setUp(() async {
    if (!reachable) return;
    await dsi.datasource.executeCommand('DROP TABLE IF EXISTS fixture_task');
    await TestDatabase.ensureFixtureTaskTable(dsi);
  });

  Future<TomSchemaConvergenceReport> verifyLive() => check.verifyLive(
    dsi,
    schema: _schema,
    entityTypes: const [FixtureTaskRecord],
  );

  test('a table as its entity maps it converges', () async {
    final report = await verifyLive();
    expect(report.converged, isTrue, reason: report.describe());
    expect(report.chain, [TomLiveSchemaReader.origin]);
  }, skip: skip);

  test('a column dropped by hand is reported as missing', () async {
    await dsi.datasource.executeCommand(
      'ALTER TABLE fixture_task DROP COLUMN priority',
    );
    final report = await verifyLive();
    expect(report.converged, isFalse);
    final missing = report.errors.singleWhere(
      (d) => d.kind == TomSchemaDivergenceKind.missingColumn,
      orElse: () => fail(report.describe()),
    );
    expect(missing.table, 'fixture_task');
    expect(missing.column, 'priority');
    expect(missing.message, contains(TomLiveSchemaReader.built));
  }, skip: skip);

  test('a table dropped by hand is reported as missing', () async {
    await dsi.datasource.executeCommand('DROP TABLE fixture_task');
    final report = await verifyLive();
    expect(report.errors.map((d) => (d.kind, d.table)), [
      (TomSchemaDivergenceKind.missingTable, 'fixture_task'),
    ], reason: report.describe());
  }, skip: skip);
}
