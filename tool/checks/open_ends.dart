// The D4rt rule `tom-core.open-ends` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): every module document of the
// completion corpus closes with a `### What is still open` section that says
// something.
//
// The corpus's contract (completion/README.md) reads the section as a claim
// either way: present means the unit was assessed and this is the result,
// absent means it was not assessed -- which is not the same as nothing being
// open. Two findings, one per document:
//
// - `missing`: no `### What is still open` heading (at exactly that level);
// - `empty`: the heading is there with nothing under it before the next
//   heading. "Assessed, nothing open" is a legitimate claim, but it is written
//   as one, because a bare heading and a forgotten one look identical.
//
// The corpus index (README.md) and the overview are not module documents and
// are skipped by name. The documents lie outside the scope (the `completion`
// parameter, `../../_ai/quests/tom_core/completion` from tom_ai/core), so the
// folder is listed with dart:io and the rule is declared `deterministic:
// false`. A finding names its document as `<completion>/<name>.md`, the path
// an exception of the scope names it by.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.open-ends';

const notAModuleDocument = {'README.md', 'tom_core_completion_overview.md'};

final heading = RegExp(r'^### What is still open\s*$', multiLine: true);
final nextHeading = RegExp(r'^#{1,6}\s', multiLine: true);

void check(CheckContext c) {
  final completion = c.parameters['completion'];
  if (completion is! String || completion.isEmpty) {
    c.finding(
      '$code.not-measured',
      'no `completion` parameter names the completion corpus: nothing measured',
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
    final at = heading.firstMatch(text);
    if (at == null) {
      c.finding(
        '$code.missing',
        '$name has no `### What is still open` section: the unit reads as '
            'not assessed',
        file: path,
        evidence: name,
      );
      continue;
    }
    final rest = text.substring(at.end);
    final following = nextHeading.firstMatch(rest);
    final body = following == null ? rest : rest.substring(0, following.start);
    if (body.trim().isEmpty) {
      c.finding(
        '$code.empty',
        '$name: `### What is still open` has nothing under it; write the '
            'assessment, with its date, even when nothing is open',
        file: path,
        line: text.substring(0, at.start).split('\n').length,
        evidence: name,
      );
    }
  }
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
