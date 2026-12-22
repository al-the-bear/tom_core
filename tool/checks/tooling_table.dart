// The D4rt rule `tom-core.tooling-table` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): the README's section
// "Repository tooling" is the inventory of tool/, so every tool/*.py has a
// table row, every row names a script on disk, and every gate (check_*.py)
// has a prose block that invokes it. The port of tool/check_tooling_table.py,
// the pilot of buildkit's D4rt rules.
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
  final onDisk = {for (final f in c.files('tool/*.py')) f.substring(5)};
  final listed = {
    for (final m in RegExp(
      r'^\|\s*\[`tool/([A-Za-z0-9_]+\.py)`\]',
      multiLine: true,
    ).allMatches(section))
      m.group(1)!,
  };
  if (onDisk.isEmpty || listed.isEmpty) {
    c.finding(
      '$code.empty',
      onDisk.isEmpty
          ? 'no tool/*.py on disk: wrong scope?'
          : 'the tooling section lists no tools: the table\'s shape changed',
      file: 'README.md',
    );
    return;
  }
  final invoked = {
    for (final m in RegExp(
      r'^python3 tool/([A-Za-z0-9_]+\.py)',
      multiLine: true,
    ).allMatches(section))
      m.group(1)!,
  };
  for (final name in onDisk.difference(listed).toList()..sort()) {
    c.finding(
      '$code.unlisted',
      'tool/$name: on disk, but no row in the README tooling table',
      file: 'tool/$name',
      evidence: name,
    );
  }
  for (final name in listed.difference(onDisk).toList()..sort()) {
    c.finding(
      '$code.stale',
      'tool/$name: named by a table row, but no such script',
      file: 'README.md',
      line: c.lineOf('README.md', 'tool/$name'),
      evidence: name,
    );
  }
  final gates = onDisk.where((n) => n.startsWith('check_')).toSet();
  for (final name in gates.difference(invoked).toList()..sort()) {
    c.finding(
      '$code.undocumented',
      'tool/$name: a gate, but no prose section in the README invokes it',
      file: 'tool/$name',
      evidence: name,
    );
  }
}
