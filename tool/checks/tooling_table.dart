// The D4rt rule `tom-core.tooling-table` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): the README's section
// "Repository tooling" is the inventory of tool/, whose tools are the D4rt
// rule scripts of tool/checks/. Every script has a row in the section's rule
// table, by the rule id its `const code` declares, and every `tom-core.*`
// row names a rule a script declares.
import 'package:tom_aibuild_base/scripting.dart';

const heading = '## Repository tooling';
const code = 'tom-core.tooling-table';

void check(CheckContext c) {
  final section = c.section('README.md', heading);
  if (section == null) {
    c.finding(
      '$code.no-section',
      'README.md has no `$heading` heading; refusing to report a clean '
          'table by reading nothing',
      file: 'README.md',
    );
    return;
  }
  final declared = <String, String>{};
  for (final file in c.files('tool/checks/*.dart')) {
    final m = RegExp(
      r"^const code = '([A-Za-z0-9.\-]+)';",
      multiLine: true,
    ).firstMatch(c.text(file) ?? '');
    if (m == null) {
      c.finding(
        '$code.no-code',
        '$file: a rule script without `const code = \'<rule id>\';`',
        file: file,
      );
      continue;
    }
    declared[m.group(1)!] = file;
  }
  final listed = {
    for (final m in RegExp(
      r'^\|\s*`(tom-core\.[A-Za-z0-9.\-]+)`\s*\|',
      multiLine: true,
    ).allMatches(section))
      m.group(1)!,
  };
  if (declared.isEmpty || listed.isEmpty) {
    c.finding(
      '$code.empty',
      declared.isEmpty
          ? 'no rule script in tool/checks/: wrong scope?'
          : 'the tooling section lists no tom-core rule: the table\'s shape '
                'changed',
      file: 'README.md',
    );
    return;
  }
  for (final rule in declared.keys.toSet().difference(listed).toList()
    ..sort()) {
    c.finding(
      '$code.unlisted',
      '${declared[rule]}: declares `$rule`, but the README tooling section '
          'has no row for it',
      file: declared[rule],
      evidence: rule,
    );
  }
  for (final rule in listed.difference(declared.keys.toSet()).toList()
    ..sort()) {
    c.finding(
      '$code.stale',
      '`$rule`: named by a README row, but no tool/checks/ script declares it',
      file: 'README.md',
      line: c.lineOf('README.md', '`$rule`'),
      evidence: rule,
    );
  }
}
