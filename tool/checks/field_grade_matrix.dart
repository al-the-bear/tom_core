// The D4rt rule `tom-core.field-grade-matrix` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): every documented
// copy of the advanced sample's field-grade matrix agrees with the map in
// code, `projectRoleFieldGrades` in advanced_todo_domain.
//
// Over every Markdown and Dart file that mentions `commenter` (a role only
// the advanced matrix has, so core_client_sample's three-role matrix is
// never judged against it):
// - table: a Markdown or dartdoc table whose header names all four roles is
//   a copy of the matrix; every cell of a row naming a graded field must
//   equal the map's grade.
// - residual: a clause naming exactly one role that says "the rest are
//   read-only" is wrong when that role has more than one non-`read` cell;
//   "the remaining <n> are read-only" is wrong when <n> (a number word) is
//   not that role's count of `read` cells. Text in double quotes is a
//   mention, not a claim, and is blanked first.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.field-grade-matrix';

/// The map this rule treats as the single source of truth.
const matrixSource =
    'tom_core_samples/advanced_todo_domain/lib/src/authz/'
    'field_grade_vocabulary.dart';

const roles = ['owner', 'editor', 'commenter', 'viewer'];

/// The role only the advanced matrix declares.
const discriminator = 'commenter';

const skipDirs = {'.dart_tool', 'build', '.git', 'node_modules', '__pycache__'};

final mapBody = RegExp(r'projectRoleFieldGrades = \{(.*?)\n\};', dotAll: true);
final mapRole = RegExp(r'ProjectRole\.(\w+):\s*\{(.*?)\n  \}', dotAll: true);
final mapCell = RegExp(r"'todo\.item\.(\w+)':\s*TomAuthState\.(\w+)");

/// A table row, in Markdown or in dartdoc (`/// | a | b |`).
final row = RegExp(r'^\s*(?:///\s*)?\|(.+)\|\s*$');

/// "the rest are read-only" / "the remaining five are read-only".
final residual = RegExp(
  r'\bthe\s+(?:(rest)|remaining\s+(\w+))\s+are\s+read-only',
  caseSensitive: false,
);

/// A double-quoted span, straight or typographic: quoted, not asserted.
final quotation = RegExp('"[^"\\n]*"|\u201c[^\u201d\\n]*\u201d');

final itemPrefix = RegExp(r'^todo\.item\.');
final spaces = RegExp(r'\s+');

const numberWords = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
};

bool skipped(String path) {
  for (final segment in path.split('/')) {
    if (skipDirs.contains(segment)) return true;
  }
  return false;
}

/// The grade map, role -> field -> grade, parsed from its Dart declaration;
/// empty when the source or the map is not there.
Map<String, Map<String, String>> loadMatrix(CheckContext c) {
  final body = mapBody.firstMatch(c.text(matrixSource) ?? '');
  if (body == null) return {};
  final truth = <String, Map<String, String>>{};
  for (final role in mapRole.allMatches(body.group(1)!)) {
    truth[role.group(1)!] = {
      for (final cell in mapCell.allMatches(role.group(2)!))
        cell.group(1)!: cell.group(2)!,
    };
  }
  return truth;
}

/// [s] without the characters of [chars] at either end (Python's
/// `str.strip(chars)`).
String stripChars(String s, String chars) {
  var start = 0;
  var end = s.length;
  while (start < end && chars.contains(s[start])) {
    start++;
  }
  while (end > start && chars.contains(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}

/// The row's cells, stripped of Markdown emphasis and code ticks.
List<String> cells(String line) => [
  for (final cell in row.firstMatch(line)!.group(1)!.split('|'))
    stripChars(cell.trim(), '`*_ '),
];

/// Whether [line] is a table header naming all four roles.
bool isMatrixHeader(String line) {
  if (!row.hasMatch(line)) return false;
  final header = [for (final cell in cells(line)) cell.toLowerCase()];
  return roles.every((r) => header.contains(r));
}

void auditTables(
  CheckContext c,
  String path,
  List<String> lines,
  Map<String, Map<String, String>> truth,
) {
  final fields = truth['owner'] ?? const <String, String>{};
  for (var index = 0; index < lines.length; index++) {
    if (!isMatrixHeader(lines[index])) continue;
    final header = [for (final cell in cells(lines[index])) cell.toLowerCase()];
    final column = {for (final role in roles) role: header.indexOf(role)};
    // +2 skips the header's `| --- |` separator row.
    var cursor = index + 2;
    while (cursor < lines.length && row.hasMatch(lines[cursor])) {
      final cellsOfRow = cells(lines[cursor]);
      final field = cellsOfRow[0].replaceFirst(itemPrefix, '').trim();
      if (fields.containsKey(field)) {
        for (final role in roles) {
          if (column[role]! >= cellsOfRow.length) continue;
          final documented = cellsOfRow[column[role]!].toLowerCase();
          final actual = truth[role]?[field];
          if (actual == null || documented == actual) continue;
          c.finding(
            '$code.table',
            "$path:${cursor + 1}: TABLE -- $field/$role documented as "
                "'$documented', map says '$actual'",
            file: path,
            line: cursor + 1,
            evidence: '$field/$role',
          );
        }
      }
      cursor++;
    }
  }
}

/// [text] with its quoted spans blanked, offsets kept.
String maskQuotations(String text) =>
    text.replaceAllMapped(quotation, (m) => ' ' * m.group(0)!.length);

/// The clause ending at [end], back to the previous `. ` / `; ` boundary.
String sentenceBefore(String text, int end) {
  final from = end - 2;
  final semicolon = from < 0 ? -1 : text.lastIndexOf('; ', from);
  final stop = from < 0 ? -1 : text.lastIndexOf('. ', from);
  final start = (semicolon > stop ? semicolon : stop) + 1;
  return text
      .substring(start, end)
      .replaceAll('///', '')
      .trim()
      .split(spaces)
      .join(' ');
}

void auditResiduals(
  CheckContext c,
  String path,
  String original,
  Map<String, Map<String, String>> truth,
) {
  final text = maskQuotations(original);
  for (final match in residual.allMatches(text)) {
    final clause = sentenceBefore(text, match.end);
    final named = [
      for (final r in roles)
        if (RegExp('\\b$r\\b', caseSensitive: false).hasMatch(clause)) r,
    ];
    if (named.length != 1) continue;
    final role = named[0];
    final column = truth[role] ?? const <String, String>{};
    final line = '\n'.allMatches(text.substring(0, match.start)).length + 1;
    if (match.group(1) != null) {
      final exceptions = column.keys.where((f) => column[f] != 'read').toList()
        ..sort();
      if (exceptions.length > 1) {
        final listed = exceptions.map((f) => '$f=${column[f]}').join(', ');
        c.finding(
          '$code.residual',
          "$path:$line: RESIDUAL -- 'the rest are read-only' for $role, but "
              '$listed',
          file: path,
          line: line,
          evidence: role,
        );
      }
    } else {
      final word = match.group(2)!;
      final claimed = numberWords[word.toLowerCase()];
      if (claimed == null) continue;
      final readable = column.values.where((g) => g == 'read').length;
      if (claimed != readable) {
        c.finding(
          '$code.residual',
          "$path:$line: RESIDUAL -- 'remaining $word are read-only' for "
              '$role, but $readable read cells',
          file: path,
          line: line,
          evidence: role,
        );
      }
    }
  }
}

void check(CheckContext c) {
  final truth = loadMatrix(c);
  if (truth.isEmpty) {
    c.finding(
      '$code.no-matrix',
      'could not parse the grade map `projectRoleFieldGrades` from '
          '$matrixSource; refusing to report clean by comparing nothing',
      file: matrixSource,
    );
    return;
  }

  var scanned = 0;
  for (final path in [...c.files('**.md'), ...c.files('**.dart')]) {
    if (skipped(path)) continue;
    final text = c.text(path);
    if (text == null || !text.contains(discriminator)) continue;
    scanned++;
    auditTables(c, path, text.split('\n'), truth);
    auditResiduals(c, path, text, truth);
  }

  if (scanned == 0) {
    // "Clean" and "looked nowhere" must not read alike.
    c.finding(
      '$code.empty',
      'no document under the scope mentions the advanced matrix '
          '(`$discriminator`): wrong scope?',
    );
  }
}
