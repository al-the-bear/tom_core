/// Migration kinds and the invasive run, with the in-memory migrator and a
/// snapshotter that records what it is asked to do: every migration declares
/// its kind; an expand-only run migrates while its tenants are served and a
/// failure leaves them served; an invasive run snapshots each schema before
/// its migration, holds its tenants in maintenance until every target is
/// migrated, and on any failure restores every schema it migrated.
///
/// The snapshot and restore of real schemas are
/// `schema_snapshot_db_test.dart`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// Snapshots a data source's memory-migrator history and puts it back.
class _RecordingSnapshotter implements TomSchemaSnapshotter {
  _RecordingSnapshotter(this.history, {this.onSnapshot});

  final Map<String, List<int>> history;
  final void Function(TomDataSourceInfo target)? onSnapshot;
  final List<String> events = [];
  final Map<String, Map<String, List<int>>> _saved = {};
  bool failRestore = false;

  @override
  Future<TomSchemaSnapshot> snapshot(TomDataSourceInfo target) async {
    onSnapshot?.call(target);
    events.add('snapshot ${target.name}');
    _saved[target.name] = {
      for (final MapEntry(:key, :value) in history.entries)
        if (key.startsWith('${target.name}/')) key: List.of(value),
    };
    return TomSchemaSnapshot(
      target: target,
      schema: target.name,
      location: 'snap:${target.name}',
      takenAt: DateTime.utc(2026),
    );
  }

  @override
  Future<void> restore(TomSchemaSnapshot snapshot) async {
    events.add('restore ${snapshot.target.name}');
    if (failRestore) throw StateError('restore refused');
    history.removeWhere((key, _) => key.startsWith('${snapshot.schema}/'));
    history.addAll({
      for (final MapEntry(:key, :value) in _saved[snapshot.schema]!.entries)
        key: List.of(value),
    });
  }

  @override
  Future<void> discard(TomSchemaSnapshot snapshot) async {
    events.add('discard ${snapshot.target.name}');
  }
}

void main() {
  setUpAll(initializeReflection);

  late Directory root;
  late Map<String, List<int>> history;
  late Set<String> failing;
  late _RecordingSnapshotter snapshots;
  TomDbMigrator migrator(TomDataSourceInfo _) =>
      TomMemoryDbMigrator(history: history, failing: failing);

  void file(String path, {String kind = 'expand'}) =>
      File(p.join(root.path, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          kind.isEmpty ? '-- $path\n' : '-- tom:$kind\n-- $path\n',
        );

  setUp(() {
    root = Directory.systemTemp.createTempSync('tom_migration_kinds_');
    history = {};
    failing = {};
    snapshots = _RecordingSnapshotter(history);
    TomDbMigrations.snapshotter = snapshots;
    for (final name in ['main', 'acme_db', 'umbrella_db', 'initech_db']) {
      TomDataSourceInfo.datasources[name] = TomDataSourceInfo(name, const {});
    }
    file('system/main/tomcore/[1]-create_tom_job_run.sql');
  });

  tearDown(() async {
    TomDbMigrations.snapshotter = const TomSqlSchemaSnapshotter();
    await TomTenancy.reset();
    TomDbMigrations.resetRuns();
    TomDataSourceInfo.datasources.clear();
    root.deleteSync(recursive: true);
  });

  /// Three database tenants of one type: acme, umbrella, initech.
  Future<TomTenancy> install() async {
    final tenancy = TomTenancy(
      types: [
        TomTenantType(
          'standard',
          migrations: TomTenantType.treeUnder(root.path, 'standard'),
        ),
      ],
      tenants: [
        for (final id in ['acme', 'umbrella', 'initech'])
          TomTenant(
            id,
            type: 'standard',
            isolation: TomTenantIsolation.database,
            datasources: {'main': '${id}_db'},
          ),
      ],
    );
    await TomTenancy.install(tenancy);
    return tenancy;
  }

  group('a migration declares its kind', () {
    test('KD-1: the marker is read from the leading comments, and is no part '
        'of the checksum', () {
      const expand = '-- tom:expand\nCREATE TABLE a (id INT);';
      const invasive =
          '-- Drops the old column.\n--  TOM:Invasive\nALTER TABLE a '
          'DROP COLUMN b;';
      expect(TomSchemaVersionCheck.kindOf(expand), TomMigrationKind.expand);
      expect(TomSchemaVersionCheck.kindOf(invasive), TomMigrationKind.invasive);
      expect(TomSchemaVersionCheck.kindOf('CREATE TABLE a (id INT);'), isNull);
      expect(
        TomSchemaVersionCheck.kindOf('CREATE TABLE a (id INT);\n-- tom:expand'),
        isNull,
        reason: 'a marker after the first statement declares nothing',
      );
      expect(TomSchemaVersionCheck.isExpand(expand), isTrue);
      expect(
        TomSchemaVersionCheck.withoutKindMarker(expand),
        'CREATE TABLE a (id INT);',
      );

      // Declaring the kind of a migration already applied changes nothing
      // its record is checked against.
      const before = '-- Creates a.\nCREATE TABLE a (id INT);';
      const marked = '-- tom:expand\n-- Creates a.\nCREATE TABLE a (id INT);';
      final recorded = TomSqlMigrationAdaptor.checksumOf(before);
      expect(TomSqlMigrationAdaptor.checksumOf(marked), recorded);
      expect(TomSqlMigrationAdaptor.checksumMatches(recorded, marked), isTrue);
      // A script recorded with its marker by an earlier release — the
      // digest of the whole file — still matches.
      final wholeFile = sha256.convert(utf8.encode(marked)).toString();
      expect(TomSqlMigrationAdaptor.checksumMatches(wholeFile, marked), isTrue);
      expect(
        TomSqlMigrationAdaptor.checksumMatches(
          TomSqlMigrationAdaptor.checksumOf('CREATE TABLE b (id INT);'),
          marked,
        ),
        isFalse,
      );
    });

    test('KD-2: a migration that declares no kind is refused before anything '
        'is migrated', () async {
      file('tenant/standard/main/[1]-create_invoice.sql');
      file('tenant/standard/main/[2]-add_note.sql', kind: '');
      await install();

      await expectLater(
        TomDbMigrations.migrateAll(root.path, migrators: migrator),
        _throwsKey('db_migration.kind.undeclared'),
      );
      expect(history, isEmpty, reason: 'not even the system schema ran');
      expect(snapshots.events, isEmpty);
    });
  });

  group('the built-in snapshotter', () {
    test('KD-9: refuses what it cannot copy, and names a copy or restore that '
        'fails', () async {
      const snapshotter = TomSqlSchemaSnapshotter();
      await expectLater(
        snapshotter.snapshot(TomDataSourceInfo('bare', const {})),
        _throwsKey('db_migration.snapshot.unsupported'),
      );
      // A MariaDB data source opened lazily on a port nothing listens on: the
      // copy fails when it connects.
      final unreachable = TomDataSourceInfo('unreachable', const {
        'type': 'mariadb',
        'host': '127.0.0.1',
        'port': 1,
        'databaseName': 'nowhere',
        'username': 'u',
        'password': 'p',
        'connectLazily': true,
        'timeOut': 500,
        'poolAcquireTimeoutMs': 1000,
      });
      await unreachable.initialize();
      addTearDown(() => unreachable.datasource.close());
      await expectLater(
        snapshotter.snapshot(unreachable),
        _throwsKey('db_migration.snapshot.failed'),
      );
      await expectLater(
        snapshotter.restore(
          TomSchemaSnapshot(
            target: unreachable,
            schema: 'nowhere',
            location: 'nowhere__snap',
            takenAt: DateTime.utc(2026),
          ),
        ),
        _throwsKey('db_migration.snapshot.restore_failed'),
      );
      expect(
        TomSqlSchemaSnapshotter.snapshotName('a' * 70, 64).length,
        lessThanOrEqualTo(64),
      );
      expect(TomSqlSchemaSnapshotter.snapshotName('app', 64), 'app__snap');
    });
  });

  group('an expand-only run', () {
    test('KD-3: migrates while the tenants are served; a failure leaves its '
        'tenant served, with the failure as its detail', () async {
      file('tenant/standard/main/[1]-create_invoice.sql');
      final tenancy = await install();
      failing.add('initech_db/tenant_standard/1');

      final result = await TomDbMigrations.migrateAll(
        root.path,
        migrators: migrator,
      );

      expect(
        snapshots.events,
        isEmpty,
        reason:
            'no snapshot without '
            'an invasive migration',
      );
      expect(result.failed.single.target, 'tenant:initech');
      expect(result.rolledBack, isFalse);
      expect(history['acme_db/tenant_standard'], [1]);
      expect(history['umbrella_db/tenant_standard'], [1]);
      for (final id in ['acme', 'umbrella', 'initech']) {
        expect(tenancy.statusOf(id), TomTenantStatus.active, reason: id);
      }
      final initech = await tenancy.registry.find('initech');
      expect(initech!.statusDetail, contains('expand migration failed'));
      expect(initech.migrated, isEmpty);
      expect((await tenancy.registry.find('acme'))!.migrated['main'], 1);
    });
  });

  group('an invasive run', () {
    setUp(() {
      file('tenant/standard/main/[1]-create_invoice.sql');
    });

    test('KD-4: snapshots each schema before its migration, holds the '
        'tenants in maintenance until every one is migrated, then discards '
        'the snapshots and releases them', () async {
      final tenancy = await install();
      await TomDbMigrations.migrateAll(root.path, migrators: migrator);
      file('tenant/standard/main/[2]-drop_old_column.sql', kind: 'invasive');
      final seen = <String, TomTenantStatus?>{};
      snapshots = _RecordingSnapshotter(
        history,
        onSnapshot: (target) {
          if (target.name == 'initech_db') {
            seen['acme'] = tenancy.statusOf('acme');
          }
        },
      );
      TomDbMigrations.snapshotter = snapshots;

      final result = await TomDbMigrations.migrateAll(
        root.path,
        migrators: migrator,
      );

      expect(result.succeeded, isTrue);
      expect(snapshots.events, [
        'snapshot acme_db',
        'snapshot umbrella_db',
        'snapshot initech_db',
        'discard acme_db',
        'discard umbrella_db',
        'discard initech_db',
      ]);
      expect(
        seen['acme'],
        TomTenantStatus.migrating,
        reason: 'acme migrated first and stays in maintenance until the last',
      );
      for (final id in ['acme', 'umbrella', 'initech']) {
        expect(tenancy.statusOf(id), TomTenantStatus.active, reason: id);
        final record = await tenancy.registry.find(id);
        expect(record!.migrated['main'], 2, reason: id);
        expect(record.migrated['main/requires'], 2, reason: id);
      }
    });

    test('KD-5: a failure stops the run and restores every schema it '
        'migrated; the tenants return to where they were', () async {
      final tenancy = await install();
      await TomDbMigrations.migrateAll(root.path, migrators: migrator);
      await tenancy.suspendTenant('acme');
      file('tenant/standard/main/[2]-drop_old_column.sql', kind: 'invasive');
      failing.add('umbrella_db/tenant_standard/2');

      final result = await TomDbMigrations.migrateAll(
        root.path,
        migrators: migrator,
      );

      expect(result.rolledBack, isTrue);
      expect(
        result.runOf('tenant:acme')!.state,
        TomMigrationRunState.rolledBack,
      );
      final umbrella = result.runOf('tenant:umbrella')!;
      expect(umbrella.state, TomMigrationRunState.failed);
      expect(umbrella.error, contains('restored from its snapshot'));
      expect(
        result.runOf('tenant:initech'),
        isNull,
        reason: 'no target starts after the failure',
      );
      expect(snapshots.events, [
        'snapshot acme_db',
        'snapshot umbrella_db',
        'restore umbrella_db',
        'discard umbrella_db',
        'restore acme_db',
        'discard acme_db',
      ]);
      expect(history['acme_db/tenant_standard'], [1], reason: 'restored');
      expect(history['initech_db/tenant_standard'], [1], reason: 'untouched');
      expect(tenancy.statusOf('acme'), TomTenantStatus.suspended);
      expect(tenancy.statusOf('umbrella'), TomTenantStatus.active);
      expect(tenancy.statusOf('initech'), TomTenantStatus.active);
      final acme = await tenancy.registry.find('acme');
      expect(acme!.migrated['main'], 1, reason: 'the new version unrecorded');
      expect(acme.statusDetail, contains('rolled back'));
    });

    test('KD-6: an invasive system-schema migration makes the system schema '
        'part of the unit', () async {
      await install();
      await TomDbMigrations.migrateAll(root.path, migrators: migrator);
      file('system/main/tomcore/[2]-narrow_column.sql', kind: 'invasive');
      failing.add('acme_db/tenant_standard/1');
      history.remove('acme_db/tenant_standard');

      final result = await TomDbMigrations.migrateAll(
        root.path,
        migrators: migrator,
      );

      expect(result.runOf('system')!.state, TomMigrationRunState.rolledBack);
      expect(result.runOf('tenant:acme')!.state, TomMigrationRunState.failed);
      expect(snapshots.events.first, 'snapshot main');
      expect(snapshots.events, contains('restore main'));
      expect(history['main/tomcore'], [1], reason: 'system restored');
      expect(
        snapshots.events.where((e) => e.startsWith('snapshot ')).length,
        1,
        reason: 'acme had only expand migrations pending: no snapshot',
      );
    });

    test('KD-7: a restore that fails leaves its tenants migration-failed and '
        'says so', () async {
      final tenancy = await install();
      await TomDbMigrations.migrateAll(root.path, migrators: migrator);
      file('tenant/standard/main/[2]-drop_old_column.sql', kind: 'invasive');
      failing.add('acme_db/tenant_standard/2');
      snapshots.failRestore = true;

      final result = await TomDbMigrations.migrateAll(
        root.path,
        migrators: migrator,
      );

      expect(result.failed.single.error, contains('restore refused'));
      expect(tenancy.statusOf('acme'), TomTenantStatus.migrationFailed);
      final acme = await tenancy.registry.find('acme');
      expect(
        acme!.statusDetail,
        contains('restore after a failed invasive run'),
      );
    });

    test('KD-8: migrateTenant migrates an invasive change of one tenant as a '
        'unit of its own', () async {
      final tenancy = await install();
      await TomDbMigrations.migrateAll(root.path, migrators: migrator);
      file('tenant/standard/main/[2]-drop_old_column.sql', kind: 'invasive');
      failing.add('initech_db/tenant_standard/2');

      final run = await TomDbMigrations.migrateTenant(
        'initech',
        root: root.path,
        migrators: migrator,
      );

      expect(run!.state, TomMigrationRunState.failed);
      expect(snapshots.events, [
        'snapshot initech_db',
        'restore initech_db',
        'discard initech_db',
      ]);
      expect(tenancy.statusOf('initech'), TomTenantStatus.active);
      expect(history['acme_db/tenant_standard'], [1]);
    });
  });
}
