// The D4rt rule `tom-core.open-lists` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): every item of a completion
// document's `### What is still open` section names the todo it is about, and
// that todo's state agrees with the item.
//
// The convention (completion/README.md): an item is a list item at the left
// margin of the section (`-`, `*` or `1.`) with its indented continuation
// lines; an item marked `**Closed**` reports something that ended and names
// the todo that closed it; every other item is open and names the todo that
// tracks it. A todo is cited by its stem (`tcopen346`, the id up to and
// including its number) or in full; a word counts as a citation only when it
// is the stem of a todo the quest's files hold. A todo is finished when it is
// `completed` or `cancelled`, or when it sits only in the archived or deleted
// file; a live todo decides by its status, so a stem a live unfinished todo
// reuses is unfinished.
//
// Four findings, one per item:
//
// - `untracked`: an open item names no todo the corpus holds;
// - `stale`: an open item names todos and every one of them is finished;
// - `closed-untracked`: a **Closed** item names no todo the corpus holds;
// - `closed-unfinished`: a **Closed** item names todos and none is finished.
//   A closed item may also name an unfinished todo (a finding that moved),
//   as long as it names the finished one that closed it here.
//
// An id the corpus does not hold at all is the ledger rule's PHANTOM
// (`tom-core.open-ends-ledger`) and is not reported twice. The documents and
// the todo files lie outside the scope (the `completion` parameter and its
// parent quest folder), so the rule is declared `deterministic: false`. A
// finding names its document as `<completion>/<name>.md` with the item's line.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.open-lists';

const notAModuleDocument = {'README.md', 'tom_core_completion_overview.md'};

/// The live todo file, whose todos carry their own status, and the two
/// terminal files, every entry of which is finished by being there.
const live = 'todos.tom_core.todo.yaml';
const terminal = [
  'todos-archived.tom_core.todo.yaml',
  'todos-deleted.tom_core.todo.yaml',
];

const finishedStatuses = {'completed', 'cancelled'};

final heading = RegExp(r'^### What is still open\s*$', multiLine: true);
final nextHeading = RegExp(r'^#{1,6}\s', multiLine: true);
final itemStart = RegExp(r'^(?:[-*]|\d+\.)\s');
final stemPattern = RegExp(r'\b([a-z][a-z_]*\d+)');
final closedMarker = RegExp(r'\*\*Closed\b');
final leadingSpace = RegExp(r'^\s');

void check(CheckContext c) {
  final completion = c.parameters['completion'];
  if (completion is! String || completion.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no `completion` parameter names the completion corpus: nothing measured',
    );
    return;
  }
  final quest = parentOf(completion);
  final finished = corpus(c, quest);
  if (finished == null) {
    c.finding(
      '$code.not-measured',
      'no todos in $quest/$live: nothing measured',
    );
    return;
  }
  final names = documents(c, completion);
  if (names.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no module documents under $completion: nothing measured',
    );
    return;
  }
  for (final name in names) {
    final path = '$completion/$name';
    final text = c.text(path) ?? '';
    for (final item in itemsOf(text)) {
      judge(c, path, item, finished);
    }
  }
}

/// Reports [item]'s finding, if it has one.
void judge(
  CheckContext c,
  String path,
  Map<String, Object> item,
  Map<String, bool> finished,
) {
  final text = item['text'] as String;
  final line = item['line'] as int;
  final known = <String>[];
  for (final m in stemPattern.allMatches(text)) {
    final stem = m.group(1)!;
    if (finished.containsKey(stem)) known.add(stem);
  }
  final head = headOf(text);
  if (closedMarker.hasMatch(text)) {
    if (known.isEmpty) {
      c.finding(
        '$code.closed-untracked',
        'a **Closed** item names no todo the quest holds: $head',
        file: path,
        line: line,
        evidence: head,
      );
    } else if (!known.any((s) => finished[s]!)) {
      c.finding(
        '$code.closed-unfinished',
        'a **Closed** item names ${known.join(', ')}, none finished: $head',
        file: path,
        line: line,
        evidence: head,
      );
    }
    return;
  }
  if (known.isEmpty) {
    c.finding(
      '$code.untracked',
      'an open item names no todo the quest holds: $head',
      file: path,
      line: line,
      evidence: head,
    );
  } else if (known.every((s) => finished[s]!)) {
    c.finding(
      '$code.stale',
      'an open item names only finished todos (${known.join(', ')}): $head',
      file: path,
      line: line,
      evidence: head,
    );
  }
}

/// The item's first line, cut to 72 characters.
String headOf(String text) {
  final first = text.trim().split('\n').first;
  return first.length <= 72 ? first : '${first.substring(0, 69)}...';
}

/// The items of [text]'s open-ends section, each `{line, text}` with its
/// continuation lines; none when the section is not there.
List<Map<String, Object>> itemsOf(String text) {
  final at = heading.firstMatch(text);
  if (at == null) return [];
  final startLine = text.substring(0, at.end).split('\n').length;
  final rest = text.substring(at.end);
  final following = nextHeading.firstMatch(rest);
  final body = following == null ? rest : rest.substring(0, following.start);

  final items = <Map<String, Object>>[];
  List<String>? current;
  var currentLine = 0;
  final lines = body.split('\n');
  for (var offset = 0; offset < lines.length; offset++) {
    final line = lines[offset];
    if (itemStart.hasMatch(line)) {
      if (current != null) {
        items.add({'line': currentLine, 'text': current.join('\n')});
      }
      current = [line];
      currentLine = startLine + offset;
    } else if (current == null) {
      continue;
    } else if (line.trim().isEmpty) {
      continue;
    } else if (leadingSpace.hasMatch(line)) {
      current.add(line);
    } else {
      // A paragraph at the margin ends the list: prose about the list, not a
      // continuation of its last item.
      items.add({'line': currentLine, 'text': current.join('\n')});
      current = null;
    }
  }
  if (current != null) {
    items.add({'line': currentLine, 'text': current.join('\n')});
  }
  return items;
}

/// Every todo stem of the quest, mapped to whether it is finished; null when
/// the live file holds no todos (nothing to measure against).
Map<String, bool>? corpus(CheckContext c, String quest) {
  final finished = <String, bool>{};
  for (final name in terminal) {
    for (final id in idsOf(todosOf(c, '$quest/$name'))) {
      final m = stemPattern.matchAsPrefix(id);
      if (m != null) finished[m.group(1)!] = true;
    }
  }
  final todos = todosOf(c, '$quest/$live');
  if (todos.isEmpty) return null;
  for (final todo in todos) {
    if (todo is! Map) continue;
    final m = stemPattern.matchAsPrefix('${todo['id']}');
    if (m == null) continue;
    final stem = m.group(1)!;
    final done = finishedStatuses.contains('${todo['status']}');
    finished[stem] = (finished[stem] ?? true) && done;
  }
  return finished;
}

List<String> idsOf(List<Object?> todos) => [
  for (final t in todos)
    if (t is Map && t['id'] != null) '${t['id']}',
];

/// The `todos:` list of the todo file [path] (relative to the scope); empty
/// when there is none.
List<Object?> todosOf(CheckContext c, String path) {
  final yaml = c.yaml(path);
  if (yaml is! Map) return const [];
  final todos = yaml['todos'];
  return todos is List ? todos : const [];
}

String parentOf(String path) {
  final cut = path.lastIndexOf('/');
  return cut < 0 ? '.' : path.substring(0, cut);
}

/// The module documents (`*.md` but the two set documents) directly in the
/// corpus folder, sorted by name.
List<String> documents(CheckContext c, String completion) {
  final dir = Directory('${c.folder}/$completion');
  if (!dir.existsSync()) return [];
  final names = <String>[];
  for (final e in dir.listSync()) {
    if (e is! File) continue;
    final name = e.path.substring(e.path.lastIndexOf('/') + 1);
    if (name.endsWith('.md') && !notAModuleDocument.contains(name)) {
      names.add(name);
    }
  }
  names.sort();
  return names;
}
