/// The SQLite dialect without a database: how the framework's canonical DDL,
/// its tables and its statements read on SQLite. The driver that runs them is
/// tom_core_datasource_sqlite's, whose suite runs them against SQLite.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

void main() {
  final dialect = SqliteSqlDialect();

  group('column types', () {
    test('SQ-01: the canonical vocabulary is kept, but for ENUM', () {
      for (final (canonical, stored) in const [
        ('DATETIME(6)', 'DATETIME(6)'),
        ('TINYINT(1)', 'TINYINT(1)'),
        ('BIGINT', 'BIGINT'),
        ('VARCHAR(191)', 'VARCHAR(191)'),
        ('LONGTEXT', 'LONGTEXT'),
        ("ENUM('a','b')", 'VARCHAR(255)'),
      ]) {
        expect(dialect.columnType(canonical), stored, reason: canonical);
      }
      expect(dialect.typeFamily('TINYINT(1)'), TomSqlTypeFamily.boolean);
      expect(dialect.typeFamily('TINYINT'), TomSqlTypeFamily.integer);
      expect(dialect.typeFamily('INTEGER'), TomSqlTypeFamily.integer);
    });
  });

  group('a framework table', () {
    test('SQ-02: an auto-increment primary key is the row id, without a '
        'second PRIMARY KEY clause', () {
      final statements = TomFrameworkTable(
        name: 'tom_thing',
        origin: 'test',
        kind: TomTableKind.system,
        columns: const [
          TomFrameworkColumn('id', 'BIGINT', autoIncrement: true),
          TomFrameworkColumn('name', 'VARCHAR(64)'),
        ],
        primaryKey: const ['id'],
        keys: const [
          TomFrameworkKey('name', ['name'], unique: true),
          TomFrameworkKey('both', ['id', 'name']),
        ],
      ).createStatements(dialect);
      expect(
        statements.first,
        contains('id   INTEGER PRIMARY KEY AUTOINCREMENT'),
      );
      expect(statements.first, isNot(contains('PRIMARY KEY (id)')));
      expect(
        statements.first,
        contains('CONSTRAINT uq_tom_thing_name UNIQUE (name)'),
      );
      expect(statements.skip(1), [
        'CREATE INDEX IF NOT EXISTS ix_tom_thing_both ON tom_thing (id, name)',
      ]);
    });

    test('SQ-03: an auto-increment column that is not the key defaults to 0 '
        'and is numbered by a trigger', () {
      final statements = TomFrameworkTable(
        name: 'tom_run',
        origin: 'test',
        kind: TomTableKind.system,
        columns: const [
          TomFrameworkColumn('seq', 'BIGINT', autoIncrement: true),
          TomFrameworkColumn('id', 'VARCHAR(191)'),
        ],
        primaryKey: const ['id'],
        keys: const [
          TomFrameworkKey('seq', ['seq'], unique: true),
        ],
      ).createStatements(dialect);
      expect(statements.first, contains('seq BIGINT       NOT NULL DEFAULT 0'));
      expect(statements.first, contains('PRIMARY KEY (id)'));
      expect(statements.last, contains('AFTER INSERT ON tom_run'));
      expect(statements.last, contains('SET seq = NEW.rowid'));
    });
  });

  group('translateCanonical', () {
    test('SQ-04: rewrites a CREATE TABLE: the key, a numbered column, an '
        'ENUM, the attributes MariaDB alone reads, the indexes', () {
      final statements = dialect.translateCanonical('''
-- a header
CREATE TABLE IF NOT EXISTS `tom_job` (
  seq        BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  id         VARCHAR(191) NOT NULL COLLATE utf8mb4_bin COMMENT 'the id',
  done       TINYINT(1)   NOT NULL DEFAULT FALSE,
  level      ENUM('a', 'b') NOT NULL DEFAULT 'a',
  at         DATETIME(6)  NOT NULL ON UPDATE CURRENT_TIMESTAMP(6),
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_job_seq (seq),
  KEY due (at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;''');
      expect(statements, hasLength(3));
      expect(
        statements[0],
        startsWith(
          '-- a header\nCREATE TABLE IF NOT '
          'EXISTS tom_job (',
        ),
      );
      expect(statements[0], contains('seq BIGINT NOT NULL DEFAULT 0'));
      expect(statements[0], contains('id VARCHAR(191) NOT NULL,'));
      expect(statements[0], contains('done TINYINT(1) NOT NULL DEFAULT 0'));
      expect(
        statements[0],
        contains(
          "level VARCHAR(255) NOT NULL DEFAULT 'a' CHECK (level IN ('a', "
          "'b'))",
        ),
      );
      expect(statements[0], contains('at DATETIME(6) NOT NULL,'));
      expect(statements[0], contains('PRIMARY KEY (id)'));
      expect(statements[0], contains('CONSTRAINT uq_tom_job_seq UNIQUE (seq)'));
      expect(statements[0], isNot(contains('ENGINE')));
      expect(statements[1], contains('tom_job_seq_number AFTER INSERT'));
      expect(
        statements[2],
        'CREATE INDEX IF NOT EXISTS tom_job_due ON tom_job (at)',
      );
    });

    test('SQ-05: an AUTO_INCREMENT primary key becomes the row id', () {
      final statements = dialect.translateCanonical('''
CREATE TABLE t (
  id BIGINT NOT NULL AUTO_INCREMENT,
  name VARCHAR(10) NOT NULL,
  PRIMARY KEY (id)
)''');
      expect(
        statements.single,
        contains('id INTEGER PRIMARY KEY AUTOINCREMENT'),
      );
      expect(statements.single, isNot(contains('PRIMARY KEY (id)')));
    });

    test('SQ-06: an added column, a truncate, a refusing trigger; a MODIFY '
        'is refused', () {
      expect(
        dialect.translateCanonical(
          'ALTER TABLE tom_tenant ADD COLUMN attributes TEXT NULL;',
        ),
        ['ALTER TABLE tom_tenant ADD COLUMN attributes TEXT NULL'],
      );
      expect(dialect.translateCanonical('TRUNCATE TABLE tom_job'), [
        'DELETE FROM tom_job',
      ]);
      expect(
        dialect.translateCanonical('''
CREATE TRIGGER IF NOT EXISTS g
BEFORE UPDATE ON tom_audit_trail
FOR EACH ROW
  SIGNAL SQLSTATE '45000'
  SET MESSAGE_TEXT = 'it''s append-only' '''),
        [
          'CREATE TRIGGER IF NOT EXISTS g BEFORE UPDATE ON tom_audit_trail '
              "FOR EACH ROW BEGIN SELECT RAISE(ABORT, 'it''s append-only'); "
              'END',
        ],
      );
      expect(
        () => dialect.translateCanonical(
          'ALTER TABLE t MODIFY COLUMN name VARCHAR(20) NOT NULL',
        ),
        _throwsKey('error.datasource.sqlite.no_modify'),
      );
      expect(dialect.translateCanonical('SELECT `a` FROM `t`'), [
        'SELECT a FROM t',
      ]);
    });

    test('SQ-07: a translated script splits into the statements it holds, a '
        'trigger body whole', () {
      final script = dialect.translateCanonicalScript('''
CREATE TABLE r (seq BIGINT NOT NULL AUTO_INCREMENT, id INT NOT NULL,
  PRIMARY KEY (id));
TRUNCATE TABLE r;''');
      expect(
        TomSqlLexer.splitStatements(
          script,
          backslashEscapes: dialect.backslashEscapes,
          triggerBlocks: dialect.triggerBlocks,
        ),
        hasLength(3),
      );
    });
  });

  group('statements', () {
    test('SQ-08: the conflicting writes in SQLite\'s words', () {
      final values = {'k': ':k', 'v': ':v'};
      expect(
        dialect.insertInto('t', values, ignoreConflict: true),
        'INSERT OR IGNORE INTO t (k, v) VALUES (:k, :v)',
      );
      expect(dialect.replaceInto('t', values, primaryKey: ['k']), [
        'INSERT OR REPLACE INTO t (k, v) VALUES (:k, :v)',
      ]);
      expect(
        dialect.upsert(
          't',
          values,
          conflictKey: ['k'],
          updateColumns: ['v'],
          keyColumn: 'id',
        ),
        'INSERT INTO t (k, v) VALUES (:k, :v) ON CONFLICT (k) '
        'DO UPDATE SET v = excluded.v RETURNING id',
      );
      expect(
        dialect.upsert('t', values, conflictKey: ['k'], updateColumns: []),
        'INSERT INTO t (k, v) VALUES (:k, :v) ON CONFLICT (k) DO NOTHING',
      );
      expect(
        dialect.incrementCounter('c', {'k': ':k'}, 'n', conflictKey: ['k']),
        'INSERT INTO c (k, n) VALUES (:k, 1) ON CONFLICT (k) '
        'DO UPDATE SET n = c.n + 1 RETURNING n',
      );
      expect(
        dialect.returningKey('INSERT INTO t (v) VALUES (1)', 'id'),
        'INSERT INTO t (v) VALUES (1) RETURNING id',
      );
    });

    test('SQ-09: literals, truth values and identifiers', () {
      expect(dialect.text(r"it's C:\"), r"'it''s C:\'");
      expect(dialect.boolOp(true), '1');
      expect(dialect.boolOp(false), '0');
      expect(dialect.quoteIdentifier('a"b'), '"a""b"');
      expect(dialect.backslashEscapes, isFalse);
      expect(dialect.triggerBlocks, isTrue);
    });

    test('SQ-10: the catalogue is asked through sqlite_master and '
        'pragma_table_info', () {
      expect(dialect.currentSchema, "'main'");
      expect(dialect.tableExistsQuery, contains('sqlite_master'));
      expect(dialect.tableColumnsQuery, contains('pragma_table_info(:table)'));
      expect(dialect.columnTypesQuery, contains('pragma_table_info(:table)'));
      expect(dialect.guardTriggersQuery, contains("type = 'trigger'"));
    });

    test('SQ-11: a second schema or database is refused — SQLite serves '
        'shared tenants only', () {
      expect(dialect.supportsSchemas, isFalse);
      expect(PostgresSqlDialect().supportsSchemas, isTrue);
      expect(MariadbSqlDialect().supportsSchemas, isTrue);
      final noSchemas = _throwsKey('error.datasource.sqlite.no_schemas');
      expect(() => dialect.createSchema('t_acme'), noSchemas);
      expect(() => dialect.dropSchema('t_acme'), noSchemas);
      expect(() => dialect.dropDatabase('acme'), noSchemas);
      expect(() => dialect.schemaSetting, noSchemas);
    });
  });
}
