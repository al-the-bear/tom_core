// The D4rt rule `tom-core.open-ends-ledger` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): a completion
// document's `### What is still open` section names every unfinished quest
// todo filed against its unit, and names no todo the quest does not hold.
//
// `tom-core.open-ends` asks whether the section is there; this asks whether
// it is still true. A section is written once, when the unit is assessed, and
// every todo filed against the unit afterwards is a fact it does not know.
// The join is exact: a document is `<project>_<module>_{new,changes}.md` and a
// todo carries `scope.projects` and `scope.module`, so they meet where one of
// the todo's projects with its module is the document's unit. A todo id is
// cited by its stem, `tcopen346` or `csexb5` (the `tc...` and `csex...`
// families, up to and including the number). Two findings:
//
// - `unnamed`: a todo on the unit that is not `completed` is never named by
//   the section;
// - `phantom`: the section names a stem no todo of the quest holds.
//
// A todo whose `scope.files` names the document is about the document itself
// (it asks for the section to be written) and is out of scope for it. The
// todos are the live and the archived file of the quest (the `completion`
// parameter's parent folder). The documents and the todo files lie outside
// the scope, so the rule is declared `deterministic: false`. A finding names
// its document as `<completion>/<name>.md`.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.open-ends-ledger';

const notAModuleDocument = {'README.md', 'tom_core_completion_overview.md'};

const corpusFiles = [
  'todos.tom_core.todo.yaml',
  'todos-archived.tom_core.todo.yaml',
];

final heading = RegExp(r'^### What is still open\s*$', multiLine: true);
final nextHeading = RegExp(r'^#{1,6}\s', multiLine: true);
final stemPattern = RegExp(r'\b((?:tc|csex)[a-z]*\d+)');

void check(CheckContext c) {
  final completion = c.parameters['completion'];
  if (completion is! String || completion.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no `completion` parameter names the completion corpus: nothing measured',
    );
    return;
  }
  final cut = completion.lastIndexOf('/');
  final quest = cut < 0 ? '.' : completion.substring(0, cut);
  final every = <Map>[];
  for (final name in corpusFiles) {
    final yaml = c.yaml('$quest/$name');
    final todos = yaml is Map ? yaml['todos'] : null;
    if (todos is! List) continue;
    for (final t in todos) {
      if (t is Map) every.add(t);
    }
  }
  if (every.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no todos in $quest/${corpusFiles.join(' or ')}: nothing measured',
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

  final known = <String>{};
  // The todos on each unit (`<project>_<module>`), in corpus order, each once.
  final onUnit = <String, List<Map>>{};
  for (final t in every) {
    final m = stemPattern.matchAsPrefix('${t['id']}');
    if (m != null) known.add(m.group(1)!);
    final scope = t['scope'];
    if (scope is! Map) continue;
    final module = scope['module'];
    if (module == null || '$module'.isEmpty) continue;
    final projects = scope['projects'];
    if (projects is! List) continue;
    final units = <String>{for (final p in projects) '${p}_$module'};
    for (final unit in units) {
      onUnit.putIfAbsent(unit, () => <Map>[]).add(t);
    }
  }

  for (final name in names) {
    final path = '$completion/$name';
    final text = c.text(path) ?? '';
    final at = heading.firstMatch(text);
    if (at == null) continue;
    final headingLine = text.substring(0, at.start).split('\n').length;
    final rest = text.substring(at.end);
    final following = nextHeading.firstMatch(rest);
    final section = following == null
        ? rest
        : rest.substring(0, following.start);
    final named = <String>{
      for (final m in stemPattern.allMatches(section)) m.group(1)!,
    };
    final unit = unitOf(name.substring(0, name.length - 3));

    final phantoms = named.difference(known).toList()..sort();
    for (final stem in phantoms) {
      c.finding(
        '$code.phantom',
        '$name: the open-ends section names $stem, which is in no todo file',
        file: path,
        line: lineOf(text, stem, headingLine),
        evidence: stem,
      );
    }

    for (final todo in onUnit[unit] ?? const <Map>[]) {
      if (todo['status'] == 'completed') continue;
      final files = (todo['scope'] as Map)['files'];
      if (files is List && files.any((f) => '$f'.contains(name))) continue;
      final m = stemPattern.matchAsPrefix('${todo['id']}');
      if (m != null && !named.contains(m.group(1)!)) {
        c.finding(
          '$code.unnamed',
          '$name: ${todo['id']} is ${todo['status']} on this unit and the '
              'open-ends section never names it',
          file: path,
          line: headingLine,
          evidence: '${todo['id']}',
        );
      }
    }
  }
}

/// The unit of a document stem: the stem without `_new` / `_changes`.
String unitOf(String stem) {
  for (final suffix in ['_new', '_changes']) {
    if (stem.endsWith(suffix)) {
      return stem.substring(0, stem.length - suffix.length);
    }
  }
  return stem;
}

/// The 1-based line of the first occurrence of [needle] at or after line
/// [from].
int lineOf(String text, String needle, int from) {
  final lines = text.split('\n');
  for (var i = from - 1; i < lines.length; i++) {
    if (i >= 0 && lines[i].contains(needle)) return i + 1;
  }
  return from;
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
