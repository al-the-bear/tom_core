// The D4rt rule `tom-core.consumer-claims` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): a dartdoc consumer claim --
// "Used by [TomFoo]" -- names a consumer that consumes.
//
// Every contiguous `///` block (fenced code left out) is read for
// "used ... by" and the `[TomFoo]` / `` `TomFoo` `` names within 90
// characters after it. A claimed `Tom`-prefixed type declared
// nowhere in the scope is gone; a claimed type declared exactly once is
// backed only when its library's code (doc comments left out, parts
// included) references at least one public name the claiming library
// declares. A type declared twice, or by the claiming file itself, is not
// judged; a non-`Tom` name declared nowhere is outside the workspace and not
// judged either.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.consumer-claims';

const skipDirs = {
  '.dart_tool',
  'build',
  '.git',
  'node_modules',
  '__pycache__',
  'ztmp',
};
const skipSuffixes = [
  '.reflection.dart',
  '_generated.dart',
  '_bridges.dart',
  '.g.dart',
];

final docLine = RegExp(r'^\s*///([^\n]*)$');
final fence = RegExp(r'^\s*///\s*```');

/// "used by", "used only by", "is used by", in any casing.
final claim = RegExp(r'\bused\s+(?:\w+\s+){0,2}?by\b', caseSensitive: false);

/// A name the claim points at: a dartdoc reference or an inline-code span.
final named = RegExp(r'\[([A-Z]\w+)\]|`([A-Z]\w+)`');

/// How far past "used by" a named consumer is still part of the claim.
const claimWindow = 90;

final typeDeclaration = RegExp(
  r'^\s*(?:abstract\s+|base\s+|final\s+|sealed\s+|interface\s+)*'
  r'(?:mixin\s+class|class|mixin|enum|extension\s+type|extension|typedef)'
  r'\s+([A-Z]\w+)',
  multiLine: true,
);
final topLevelFunction = RegExp(
  r'^[\w<>,?\[\] ]+?\s+([a-z]\w+)\s*(?:<[^>]*>)?\s*\(',
  multiLine: true,
);
const notFunctions = {'if', 'for', 'while', 'switch', 'catch', 'return'};
final publicType = RegExp(r'^[A-Z]\w+$');

final partOf = RegExp(
  r'''^\s*part\s+of\s+['"]([^'"]+)['"]\s*;''',
  multiLine: true,
);
final part = RegExp(r'''^\s*part\s+['"]([^'"]+)['"]\s*;''', multiLine: true);

bool skipped(String path) {
  for (final segment in path.split('/')) {
    if (skipDirs.contains(segment)) return true;
  }
  return false;
}

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// [relative] resolved against the folder [dir], `.` and `..` folded.
String joinPath(String dir, String relative) {
  final out = <String>[];
  for (final segment in [...dir.split('/'), ...relative.split('/')]) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (out.isNotEmpty) out.removeLast();
      continue;
    }
    out.add(segment);
  }
  return out.join('/');
}

/// A doc comment line with its line end, for [codeOf].
final docLineWithEnd = RegExp(r'^[ \t]*///[^\n]*(?:\n|$)', multiLine: true);

/// The file without its doc comment lines: a mention is not a use. One
/// native replace rather than a loop over the lines: the interpreter pays
/// for every statement, and this runs over every Dart file of the scope.
String codeOf(String text) => text.replaceAll(docLineWithEnd, '');

/// A claim's "used" as a word; a file without one holds no claim, and is not
/// split into doc blocks.
final usedWord = RegExp(r'\bused\b', caseSensitive: false);

Set<String> declaredNames(String text) {
  final code = codeOf(text);
  final names = {for (final m in typeDeclaration.allMatches(code)) m.group(1)!};
  for (final m in topLevelFunction.allMatches(code)) {
    final name = m.group(1)!;
    if (!notFunctions.contains(name)) names.add(name);
  }
  return names;
}

/// The file owning [path]'s library: itself, unless it is a part.
String libraryRoot(CheckContext c, String path, String text) {
  final m = partOf.firstMatch(text);
  if (m != null && m.group(1)!.endsWith('.dart')) {
    final resolved = joinPath(dirOf(path), m.group(1)!);
    if (c.exists(resolved)) return resolved;
  }
  return path;
}

/// A run of consecutive `///` lines.
final docRun = RegExp(r'(?:^[ \t]*///[^\n]*(?:\n|$))+', multiLine: true);

/// `[first line, joined text]` per contiguous `///` run, fenced code left
/// out. Joined because a claim wraps across comment lines. Only the runs
/// holding the word "used" are split into lines: the runs are found by one
/// native match, so the interpreter loops only over the few that matter.
List<List<Object>> docBlocks(String text) {
  final blocks = <List<Object>>[];
  for (final run in docRun.allMatches(text)) {
    final body = run.group(0)!;
    if (!usedWord.hasMatch(body)) continue;
    final first = '\n'.allMatches(text.substring(0, run.start)).length + 1;
    var start = 0;
    final parts = <String>[];
    var inFence = false;
    final lines = body.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final doc = docLine.firstMatch(line);
      if (doc == null) continue; // the empty rest after the last line end
      if (fence.hasMatch(line)) {
        inFence = !inFence;
        continue;
      }
      if (inFence) continue;
      if (parts.isEmpty) start = first + i;
      parts.add(doc.group(1)!.trim());
    }
    if (parts.isNotEmpty) blocks.add([start, parts.join(' ')]);
  }
  return blocks;
}

/// `[line, claimed consumer]` for every named-consumer claim of [text].
List<List<Object>> claimsOf(String text) {
  final found = <List<Object>>[];
  for (final block in docBlocks(text)) {
    final body = block[1] as String;
    for (final opener in claim.allMatches(body)) {
      final end = opener.end + claimWindow;
      final window = body.substring(
        opener.end,
        end < body.length ? end : body.length,
      );
      for (final m in named.allMatches(window)) {
        found.add([block[0], m.group(1) ?? m.group(2)!]);
      }
    }
  }
  return found;
}

void check(CheckContext c) {
  final textOf = <String, String>{};
  for (final path in c.files('**.dart')) {
    if (skipped(path)) continue;
    if (skipSuffixes.any((s) => path.endsWith(s))) continue;
    final text = c.text(path);
    if (text != null) textOf[path] = text;
  }
  if (textOf.isEmpty) {
    c.finding(
      '$code.empty',
      'no Dart file under the scope: wrong scope? Refusing to report clean '
          'by reading nothing',
    );
    return;
  }

  // Where each public type is declared; a name declared twice is ambiguous
  // ('' here) and no single file's code answers for it. Only type
  // declarations can be public names; the functions a library declares are
  // read only for the libraries that make a claim.
  final declaring = <String, String>{};
  final partsOf = <String, List<String>>{};
  for (final path in textOf.keys) {
    final text = textOf[path]!;
    for (final m in typeDeclaration.allMatches(codeOf(text))) {
      final name = m.group(1)!;
      final before = declaring[name];
      if (before == null) {
        declaring[name] = path;
      } else if (before != path) {
        declaring[name] = '';
      }
    }
    final root = libraryRoot(c, path, text);
    if (root != path) partsOf.putIfAbsent(root, () => []).add(path);
  }

  // The names a library (its file and its parts) declares.
  Set<String> offeredBy(String root) {
    final names = declaredNames(textOf[root] ?? '');
    for (final p in partsOf[root] ?? const <String>[]) {
      names.addAll(declaredNames(textOf[p]!));
    }
    return names;
  }

  // Parts contribute their code to the library that owns them.
  final codeCache = <String, String>{};
  String libraryCode(String path) {
    final cached = codeCache[path];
    if (cached != null) return cached;
    codeCache[path] = '';
    final text = textOf[path] ?? '';
    final chunks = [codeOf(text)];
    for (final m in part.allMatches(text)) {
      final resolved = joinPath(dirOf(path), m.group(1)!);
      if (resolved != path && textOf.containsKey(resolved)) {
        chunks.add(libraryCode(resolved));
      }
    }
    return codeCache[path] = chunks.join('\n');
  }

  for (final path in textOf.keys) {
    final text = textOf[path]!;
    final found = claimsOf(text);
    if (found.isEmpty) continue;
    final offered = offeredBy(libraryRoot(c, path, text));
    final seen = <String>{};
    for (final entry in found) {
      final number = entry[0] as int;
      final name = entry[1] as String;
      if (!seen.add('$number:$name')) continue;
      if (!declaring.containsKey(name)) {
        // Only workspace types are judged.
        if (name.startsWith('Tom')) {
          c.finding(
            '$code.gone',
            '$path:$number: claims [$name] uses this, but no such type is '
                'declared anywhere in the repo',
            file: path,
            line: number,
            evidence: name,
          );
        }
        continue;
      }
      final consumer = declaring[name]!;
      if (consumer.isEmpty || consumer == path) continue;
      final consumerCode = libraryCode(
        libraryRoot(c, consumer, textOf[consumer]!),
      );
      final backed = offered.any(
        (n) => RegExp('\\b${RegExp.escape(n)}\\b').hasMatch(consumerCode),
      );
      if (!backed) {
        c.finding(
          '$code.unbacked',
          '$path:$number: claims [$name] uses this, but $consumer references '
              'nothing this library declares',
          file: path,
          line: number,
          evidence: name,
        );
      }
    }
  }
}
