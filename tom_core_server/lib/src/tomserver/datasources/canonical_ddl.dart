/// Reading the framework's canonical DDL — MariaDB's spelling — so a dialect
/// can write it in its own database's words: [TomCanonicalDdl].
library;

/// The pieces of a canonical DDL statement a dialect's `translateCanonical`
/// takes apart: the leading comment lines, the statement shapes it rewrites,
/// a `CREATE TABLE` body split into its items, an index's columns and name.
///
/// The translation itself — which type a column becomes, how a key or an
/// identity is declared — is each dialect's; what is here is the reading both
/// translations share, so the two cannot read one statement differently.
abstract final class TomCanonicalDdl {
  /// [statement]'s leading comment lines — a migration's header — and the
  /// statement after them.
  static ({String comments, String body}) splitLeadingComments(
    String statement,
  ) {
    final lines = statement.trim().split('\n');
    var body = 0;
    while (body < lines.length &&
        (lines[body].trim().isEmpty ||
            lines[body].trimLeft().startsWith('--'))) {
      body++;
    }
    return (
      comments: lines.sublist(0, body).join('\n').trimRight(),
      body: lines.sublist(body).join('\n'),
    );
  }

  /// [translated] with [comments] put back on its first statement.
  static List<String> withComments(String comments, List<String> translated) {
    if (comments.isEmpty || translated.isEmpty) return translated;
    return ['$comments\n${translated.first}', ...translated.skip(1)];
  }

  /// [statement] trimmed, its closing `;` and every backtick removed.
  static String normalized(String statement) =>
      unbacktick(statement.trim().replaceFirst(RegExp(r';\s*$'), ''));

  /// MariaDB's always-refusing trigger: `CREATE TRIGGER … BEFORE <event> ON
  /// <table> FOR EACH ROW SIGNAL SQLSTATE '…' SET MESSAGE_TEXT = '<message>'`;
  /// groups: name, event, table, message (quotes doubled).
  static final RegExp signalTrigger = RegExp(
    r"^CREATE\s+TRIGGER\s+(?:IF\s+NOT\s+EXISTS\s+)?(\w+)\s+BEFORE\s+(\w+)\s+ON\s+([\w.]+)\s+FOR\s+EACH\s+ROW\s+SIGNAL\s+SQLSTATE\s+'\w+'\s+SET\s+MESSAGE_TEXT\s*=\s*'((?:[^']|'')*)'\s*$",
    caseSensitive: false,
  );

  /// `CREATE TABLE [IF NOT EXISTS] <table> (`; groups: the `IF NOT EXISTS`,
  /// the table.
  static final RegExp createTable = RegExp(
    r'^CREATE\s+TABLE\s+(IF\s+NOT\s+EXISTS\s+)?([\w.]+)\s*\(',
    caseSensitive: false,
  );

  /// `ALTER TABLE <table> ADD [COLUMN] `; group 1 the whole prefix.
  static final RegExp alterAdd = RegExp(
    r'^(ALTER\s+TABLE\s+[\w.]+\s+ADD\s+(?:COLUMN\s+)?)',
    caseSensitive: false,
  );

  /// `ALTER TABLE <table> MODIFY [COLUMN] `; group 1 `ALTER TABLE <table>`.
  static final RegExp alterModify = RegExp(
    r'^(ALTER\s+TABLE\s+[\w.]+)\s+MODIFY\s+(?:COLUMN\s+)?',
    caseSensitive: false,
  );

  /// `TRUNCATE [TABLE] <table>`; group 1 the table.
  static final RegExp truncate = RegExp(
    r'^TRUNCATE\s+(?:TABLE\s+)?([\w.]+)$',
    caseSensitive: false,
  );

  /// A table-level constraint rather than a column — matched as a keyword, so
  /// a column called `checkin_at` is not taken for a `CHECK`.
  static final RegExp tableConstraint = RegExp(
    r'^(PRIMARY\s+KEY|FOREIGN\s+KEY|CHECK|CONSTRAINT)\b(?!_)',
    caseSensitive: false,
  );

  /// An inline key of a `CREATE TABLE` body; groups: its kind (`UNIQUE KEY`,
  /// `KEY`, `INDEX`, `FULLTEXT KEY`, …), its name (optional), its column list.
  static final RegExp inlineKey = RegExp(
    r'^(UNIQUE\s+(?:KEY|INDEX)|UNIQUE|KEY|INDEX|FULLTEXT\s+(?:KEY|INDEX))\s+(\w+)?\s*\((.*)\)\s*$',
    caseSensitive: false,
  );

  /// `PRIMARY KEY (<columns>)`; group 1 the column list.
  static final RegExp primaryKey = RegExp(
    r'^PRIMARY\s+KEY\s*\((.*)\)\s*$',
    caseSensitive: false,
  );

  /// A column definition's leading type: the type word, its arguments and
  /// the attributes that belong to the type.
  static final RegExp columnType = RegExp(
    r'^(\w+)(\s*\([^)]*\))?(\s+(?:UNSIGNED|ZEROFILL|PRECISION))*',
    caseSensitive: false,
  );

  /// `AUTO_INCREMENT`, as a word.
  static final RegExp autoIncrement = RegExp(
    r'\bAUTO_INCREMENT\b',
    caseSensitive: false,
  );

  /// The attributes a column definition carries that only MariaDB reads: a
  /// comment, a character set, a collation, `ON UPDATE CURRENT_TIMESTAMP`.
  static final RegExp mariaDbOnlyAttributes = RegExp(
    r"\bCOMMENT\s+'(?:[^']|'')*'|\bCHARACTER\s+SET\s+\w+|\bCHARSET\s+\w+|\bCOLLATE\s+\w+|\bON\s+UPDATE\s+CURRENT_TIMESTAMP(\(\d*\))?",
    caseSensitive: false,
  );

  /// A binary collation (`COLLATE utf8mb4_bin`): how the canonical DDL asks
  /// for case-sensitive identity and code-unit order.
  static final RegExp binaryCollation = RegExp(
    r'\bCOLLATE\s+\w*_bin\b',
    caseSensitive: false,
  );

  /// The columns of an index's column list: a MariaDB prefix length —
  /// `name(64)` — and an ordering are dropped, so the whole column is indexed.
  static List<String> keyColumns(String list) => [
    for (final c in list.split(','))
      c
          .trim()
          .replaceFirst(RegExp(r'\(\d+\)$'), '')
          .split(RegExp(r'\s+'))
          .first,
  ];

  /// An index's [name] made unique across the schema: prefixed with its
  /// [table] unless it already names it — MariaDB scopes an index name to its
  /// table, PostgreSQL and SQLite to the schema.
  static String indexName(String table, String name) {
    final bare = table.split('.').last;
    return name.toLowerCase().contains(bare.toLowerCase())
        ? name
        : '${bare}_$name';
  }

  /// [sql] without backtick quoting; a name then reads as every unquoted
  /// reference to it does.
  static String unbacktick(String sql) => sql.replaceAll('`', '');

  /// The index of the parenthesis closing the one at [open], skipping quoted
  /// text.
  static int matching(String sql, int open) {
    var depth = 0;
    String? quote;
    for (var i = open; i < sql.length; i++) {
      final c = sql[i];
      if (quote != null) {
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
      } else if (c == '(') {
        depth++;
      } else if (c == ')') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return sql.length - 1;
  }

  /// [body] split at the commas outside parentheses and quotes.
  static List<String> splitTopLevel(String body) {
    final items = <String>[];
    var depth = 0;
    String? quote;
    var start = 0;
    for (var i = 0; i < body.length; i++) {
      final c = body[i];
      if (quote != null) {
        if (c == quote) quote = null;
        continue;
      }
      if (c == "'" || c == '"') {
        quote = c;
      } else if (c == '(') {
        depth++;
      } else if (c == ')') {
        depth--;
      } else if (c == ',' && depth == 0) {
        items.add(body.substring(start, i).trim());
        start = i + 1;
      }
    }
    final last = body.substring(start).trim();
    if (last.isNotEmpty) items.add(last);
    return [
      for (final item in items)
        if (item.isNotEmpty) item,
    ];
  }
}
