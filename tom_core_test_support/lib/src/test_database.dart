/// A database of the suite's own: [TomTestDatabase].
library;

import 'dart:io';
import 'dart:math';

import 'package:postgres/postgres.dart' as pg;
import 'package:test/test.dart' show addTearDown;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_test_support/docker.dart';

/// A database for one test suite, on MariaDB, PostgreSQL or SQLite, created
/// by the suite and dropped when the group that created it ends.
///
/// `dart test` runs every test file in an isolate of its own, and a suite that
/// shares a database with another — two sessions, or a run and a developer's
/// single file — has its rows truncated by the other in the middle of its
/// assertions. So each instance names a database of its own,
/// [databaseName]: `<base>_<minutes since epoch>_<6 hex digits>`, unique to
/// the run and the isolate. [provision] creates it and drops it at the end of
/// the group; a database a killed run left behind is swept once it is older
/// than [staleAfter].
///
/// **Where the server is.** Every coordinate is read from the environment
/// under [envPrefix] — `<prefix>_ENGINE` (`mariadb` or `postgresql`),
/// `_HOST`, `_PORT`, `_USER`, `_PASSWORD`, `_NAME` — with defaults matching
/// the package's `docker-compose.test.yaml` (MariaDB on `127.0.0.1:3309`,
/// `root` / `password`) and `docker-compose.test.postgres.yaml` (PostgreSQL on
/// `5439`, `postgres` / `password`).
///
/// **SQLite** (`<prefix>_ENGINE=sqlite`) needs no server: the suite's
/// database is the file [sqliteFile], in the system's temporary directory,
/// removed when the group ends, and the suite registers the SQLite driver of
/// `tom_core_datasource_sqlite` by importing it. One file holds one schema, so
/// tenant schemas and databases are not available there.
///
/// **When there is none.** [skipReason] answers why the suite cannot run —
/// nothing listening there — or `null`; pass it to the group's `skip:` so a
/// run on a machine without a database stays green and says why.
///
/// **Tenants.** [createTenantSchema] adds a schema per tenant for a
/// schema-per-tenant layout — a database beside the suite's on MariaDB, where
/// the two are one thing, and a schema inside the suite's database on
/// PostgreSQL — dropped with the suite's.
///
/// ```dart
/// final db = TomTestDatabase(datasourceName: 'my_app');
///
/// Future<void> main() async {
///   initializeReflection();
///   group('repository', () {
///     late TomDataSourceInfo info;
///     setUpAll(() async => info = await db.register());
///     test('saves a row', () async { /* ... */ });
///   }, skip: await db.skipReason());
/// }
/// ```
class TomTestDatabase {
  /// A suite database registered as [datasourceName], its coordinates read
  /// under [envPrefix], named from [baseName] (default: [datasourceName]).
  ///
  /// [defaultHost], [defaultMariaDbPort] and [defaultPostgresPort] are what
  /// an unset variable falls back to — the package's compose files' by
  /// default; a suite with compose files of its own passes theirs.
  TomTestDatabase({
    required this.datasourceName,
    this.envPrefix = 'TOM_TEST_DB',
    String? baseName,
    this.defaultHost = '127.0.0.1',
    this.defaultMariaDbPort = 3309,
    this.defaultPostgresPort = 5439,
    this.staleAfter = const Duration(hours: 12),
    this.defaultEngine = 'mariadb',
  }) : _baseName = baseName;

  /// The engine an unset `<prefix>_ENGINE` falls back to: `mariadb`, or
  /// `sqlite` for a suite that runs on SQLite without being told.
  final String defaultEngine;

  /// The host an unset `<prefix>_HOST` falls back to.
  final String defaultHost;

  /// The MariaDB port an unset `<prefix>_PORT` falls back to.
  final int defaultMariaDbPort;

  /// The PostgreSQL port an unset `<prefix>_PORT` falls back to.
  final int defaultPostgresPort;

  /// The data source name [register] registers — the name an entity's
  /// `@TomDbTable(datasource: ...)` binds to.
  final String datasourceName;

  /// The prefix of the environment variables the coordinates are read from.
  final String envPrefix;

  final String? _baseName;

  /// How old a suite database has to be before [provision] drops it as the
  /// leftover of a killed run. Far longer than any run.
  final Duration staleAfter;

  String _env(String key, String fallback) {
    final value = Platform.environment['${envPrefix}_$key']?.trim();
    return value == null || value.isEmpty ? fallback : value;
  }

  /// `mariadb`, `postgresql` or `sqlite` (`<prefix>_ENGINE`, default
  /// [defaultEngine]).
  String get engine => _env('ENGINE', defaultEngine);

  /// Whether the database is PostgreSQL.
  bool get isPostgres => engine == 'postgresql';

  /// Whether the database is a SQLite file.
  bool get isSqlite => engine == 'sqlite';

  /// The suite's database file on SQLite: [databaseName]`.sqlite` in the
  /// system's temporary directory.
  late final String sqliteFile =
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      '$databaseName.sqlite';

  /// The host (`<prefix>_HOST`, default [defaultHost]).
  String get host => _env('HOST', defaultHost);

  /// The port (`<prefix>_PORT`, default [defaultMariaDbPort], or
  /// [defaultPostgresPort] for PostgreSQL).
  int get port => int.parse(
    _env('PORT', '${isPostgres ? defaultPostgresPort : defaultMariaDbPort}'),
  );

  /// The user (`<prefix>_USER`, default `root`, or `postgres`).
  String get username => _env('USER', isPostgres ? 'postgres' : 'root');

  /// The password (`<prefix>_PASSWORD`, default `password`).
  String get password => _env('PASSWORD', 'password');

  /// The prefix every suite database is named from (`<prefix>_NAME`, default
  /// the constructor's `baseName`, else [datasourceName]). No suite writes to
  /// a database of this name.
  String get baseDatabaseName => _env('NAME', _baseName ?? datasourceName);

  /// This suite's own database: `<base>_<minutes since epoch>_<6 hex>`,
  /// stable for the instance's life.
  late final String databaseName =
      '${baseDatabaseName}_${tomSystemNow().millisecondsSinceEpoch ~/ 60000}_'
      '${_random.nextInt(1 << 24).toRadixString(16).padLeft(6, '0')}';

  static final Random _random = Random();

  /// The configuration map for [datasourceName], as
  /// `TomDataSourceInfo.initializeDatasourceInfo` takes it.
  Map<String, dynamic> get datasourceConfig => <String, dynamic>{
    datasourceName: isSqlite
        ? <String, dynamic>{'type': 'sqlite', 'databaseName': sqliteFile}
        : <String, dynamic>{
            'type': isPostgres ? 'postgresql' : 'mariadb',
            'username': username,
            'password': password,
            'host': host,
            'port': port,
            'databaseName': databaseName,
            if (isPostgres) 'sslMode': 'disable',
          },
  };

  /// Whether anything listens at [host]:[port] — a two-second TCP probe, the
  /// one question a suite asks before it decides to skip.
  Future<bool> isReachable() async {
    if (isSqlite) return true;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 2),
      );
      socket.destroy();
      return true;
    } on SocketException {
      return false;
    } on Exception {
      return false;
    }
  }

  /// Why the suite cannot run against this database, or `null` when a server
  /// answers — for a group's `skip:`.
  Future<String?> skipReason() async {
    if (await isReachable()) return null;
    final compose = isPostgres
        ? 'docker-compose.test.postgres.yaml'
        : 'docker-compose.test.yaml';
    final docker = await tomDockerStatus();
    return 'no ${isPostgres ? 'PostgreSQL' : 'MariaDB'} server answers at '
        '$host:$port; start one (tom_core_test_support\'s $compose) or point '
        '${envPrefix}_HOST / ${envPrefix}_PORT at one'
        '${docker.available ? '' : ' (and Docker cannot start one: ${docker.reason})'}';
  }

  /// Why two-phase (XA) suites cannot run here, or `null` when they can:
  /// PostgreSQL with `max_prepared_transactions = 0` allows no prepared
  /// transaction.
  Future<String?> twoPhaseSkipReason() async {
    if (isSqlite) return 'SQLite has no two-phase commit';
    if (!isPostgres) return null;
    String? reason;
    await _withPostgresServer((connection) async {
      final result = await connection.execute('SHOW max_prepared_transactions');
      if ('${result.first.first}' == '0') {
        reason =
            'the PostgreSQL server allows no prepared transactions '
            '(max_prepared_transactions = 0); start it with '
            'docker-compose.test.postgres.yaml';
      }
    });
    return reason;
  }

  /// Provisions the suite's database ([provision]), registers
  /// [datasourceName] over it and opens its connection. Call from a
  /// `setUpAll` after `initializeReflection()`; the database is dropped when
  /// that group ends.
  Future<TomDataSourceInfo> register() async {
    await provision();
    await TomDataSourceInfo.initializeDatasourceInfo(datasourceConfig);
    return TomDataSourceInfo.getDataSourceInfo(datasourceName)!;
  }

  /// Creates the suite's database, and drops it — with every tenant schema
  /// [createTenantSchema] made — when the enclosing group ends. Sweeps suite
  /// databases older than [staleAfter], once per instance.
  Future<void> provision() async {
    if (isSqlite) {
      addTearDown(() async {
        // The database file and the journal files WAL mode keeps beside it.
        for (final suffix in const ['', '-wal', '-shm']) {
          final file = File('$sqliteFile$suffix');
          if (file.existsSync()) await file.delete();
        }
      });
      return;
    }
    if (isPostgres) {
      await _withPostgresServer((connection) async {
        _swept ??= _sweepStalePostgres(connection);
        await _swept;
        await connection.execute('CREATE DATABASE "$databaseName"');
      });
      addTearDown(
        () => _withPostgresServer(
          (connection) => connection.execute(
            'DROP DATABASE IF EXISTS "$databaseName" WITH (FORCE)',
          ),
        ),
      );
      return;
    }
    await _withMariaDbServer((connection) async {
      _swept ??= _sweepStaleMariaDb(connection);
      await _swept;
      await connection.execute('CREATE DATABASE IF NOT EXISTS `$databaseName`');
    });
    addTearDown(
      () => _withMariaDbServer((connection) async {
        for (final schema in _tenantSchemas) {
          await connection.execute('DROP DATABASE IF EXISTS `$schema`');
        }
        _tenantSchemas.clear();
        await connection.execute('DROP DATABASE IF EXISTS `$databaseName`');
      }),
    );
  }

  Future<void>? _swept;

  final List<String> _tenantSchemas = [];

  /// The schema of [tenant] in a schema-per-tenant layout:
  /// `<databaseName>_t_<tenant>` on MariaDB, `t_<tenant>` inside the suite's
  /// database on PostgreSQL. [tenant] is letters, digits and `_`.
  String tenantSchemaName(String tenant) {
    _refuseOnSqlite('a tenant schema');
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(tenant)) {
      throw ArgumentError.value(
        tenant,
        'tenant',
        'must be letters, digits and _',
      );
    }
    return isPostgres ? 't_$tenant' : '${databaseName}_t_$tenant';
  }

  /// Creates [tenant]'s schema through [datasource] (the suite's, registered
  /// by [register]) and returns its name; it is dropped with the suite's
  /// database. Several tenants per suite are as many calls.
  Future<String> createTenantSchema(
    TomDataSource datasource,
    String tenant,
  ) async {
    final name = tenantSchemaName(tenant);
    await datasource.executeCommand(
      isPostgres
          ? 'CREATE SCHEMA IF NOT EXISTS "$name"'
          : 'CREATE DATABASE IF NOT EXISTS `$name`',
    );
    if (!isPostgres) _tenantSchemas.add(name);
    return name;
  }

  /// Drops the schema [name] — a database on MariaDB, a schema inside the
  /// suite's database on PostgreSQL.
  Future<void> dropSchema(TomDataSource datasource, String name) async {
    _refuseOnSqlite('a schema');
    await datasource.executeCommand(
      isPostgres
          ? 'DROP SCHEMA IF EXISTS "$name" CASCADE'
          : 'DROP DATABASE IF EXISTS `$name`',
    );
    _tenantSchemas.remove(name);
  }

  /// Creates the database [name] beside the suite's — for tenants isolated
  /// by database. Not dropped by the suite: [dropDatabase] does that.
  Future<void> createDatabase(TomDataSource datasource, String name) {
    _refuseOnSqlite('another database');
    return datasource.executeCommand(
      isPostgres
          ? 'CREATE DATABASE "$name"'
          : 'CREATE DATABASE IF NOT EXISTS `$name`',
    );
  }

  /// Drops the database [name] [createDatabase] made.
  Future<void> dropDatabase(TomDataSource datasource, String name) {
    _refuseOnSqlite('another database');
    return datasource.executeCommand(
      isPostgres
          ? 'DROP DATABASE IF EXISTS "$name" WITH (FORCE)'
          : 'DROP DATABASE IF EXISTS `$name`',
    );
  }

  /// Refuses [what] on SQLite, whose file holds one schema.
  void _refuseOnSqlite(String what) {
    if (!isSqlite) return;
    throw UnsupportedError(
      'A SQLite suite database is one file with one schema; $what is not '
      'available on it.',
    );
  }

  /// Runs [sql] — written in the framework's canonical DDL, MariaDB's
  /// spelling — on [datasource], as the statements its database runs to the
  /// same effect, so one fixture declaration serves both databases.
  static Future<void> execute(TomDataSource datasource, String sql) async {
    for (final statement in datasource.sqlDialect.translateCanonical(sql)) {
      await datasource.executeCommand(statement);
    }
  }

  (RegExp, int) _staleShape() => (
    RegExp('^${RegExp.escape(baseDatabaseName)}_(\\d+)_[0-9a-f]{6}(_t_.+)?\$'),
    tomSystemNow().subtract(staleAfter).millisecondsSinceEpoch ~/ 60000,
  );

  Future<void> _sweepStaleMariaDb(MySQLConnection connection) async {
    final (shape, cutoff) = _staleShape();
    final result = await connection.execute('SHOW DATABASES');
    for (final row in result.rows) {
      final name = row.colAt(0);
      final match = name == null ? null : shape.firstMatch(name);
      if (match == null || int.parse(match.group(1)!) >= cutoff) continue;
      await connection.execute('DROP DATABASE IF EXISTS `$name`');
    }
  }

  Future<void> _sweepStalePostgres(pg.Connection connection) async {
    final (shape, cutoff) = _staleShape();
    final result = await connection.execute('SELECT datname FROM pg_database');
    for (final row in result) {
      final name = row.first as String;
      final match = shape.firstMatch(name);
      if (match == null || int.parse(match.group(1)!) >= cutoff) continue;
      await connection.execute('DROP DATABASE IF EXISTS "$name" WITH (FORCE)');
    }
  }

  /// Runs [action] on a short-lived connection bound to no database.
  Future<void> _withMariaDbServer(
    Future<void> Function(MySQLConnection connection) action,
  ) async {
    final connection = await MySQLConnection.createConnection(
      host: host,
      port: port,
      userName: username,
      password: password,
    );
    await connection.connect();
    try {
      await action(connection);
    } finally {
      await connection.close();
    }
  }

  /// Runs [action] on a short-lived connection to the server's maintenance
  /// database.
  Future<void> _withPostgresServer(
    Future<void> Function(pg.Connection connection) action,
  ) async {
    final connection = await pg.Connection.open(
      pg.Endpoint(
        host: host,
        port: port,
        database: 'postgres',
        username: username,
        password: password,
      ),
      settings: const pg.ConnectionSettings(sslMode: pg.SslMode.disable),
    );
    try {
      await action(connection);
    } finally {
      await connection.close();
    }
  }
}
