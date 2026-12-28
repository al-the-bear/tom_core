// The D4rt rule `tom-core.resource-key-namespace` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): the advanced sample
// has two key spaces -- the resource key `item:<id>` and the graded-field key
// `todo.item.<field>` -- and writing a dotted scope glued to the front of a
// resource type (`todo.` then `item:` and an id) merges them. No file of the
// tree (`*.dart`, `*.md`, `*.svg`, `*.yaml`, `*.sql`) may hold that form, not
// even where it is being explained. The resource types are read from the
// shared domain's resource_keys.dart, so a new type is guarded by
// construction. The scope segment must start lowercase and the colon must be
// followed by something on the same line, which keeps a Dart
// `case AppResourceTypes.item:` label out.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.resource-key-namespace';

const vocabulary =
    'tom_core_samples/advanced_todo_domain/lib/src/authz/resource_keys.dart';

const suffixes = ['dart', 'md', 'svg', 'yaml', 'sql'];

final typeDecl = RegExp(r"static\s+const\s+String\s+\w+Type\s*=\s*'([^']+)'");

void check(CheckContext c) {
  final source = c.text(vocabulary);
  final types = source == null
      ? <String>[]
      : [for (final m in typeDecl.allMatches(source)) m.group(1)!];
  if (types.isEmpty) {
    c.finding(
      '$code.no-types',
      source == null
          ? '$vocabulary is missing: wrong scope, or the resource vocabulary '
                'moved'
          : 'no resource types found in $vocabulary: its declarations '
                'changed shape',
      file: source == null ? null : vocabulary,
    );
    return;
  }
  final merged = RegExp(
    r'(?<![\w.])[a-z]\w*\.(' + types.map(RegExp.escape).join('|') + r'):(?=\S)',
  );
  final files = <String>[for (final s in suffixes) ...c.files('**.$s')]..sort();
  for (final file in files) {
    // One native scan of the whole text first: almost every file is clean.
    final text = c.text(file);
    if (text == null || !merged.hasMatch(text)) continue;
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      for (final m in merged.allMatches(lines[i])) {
        final hit = m.group(0)!;
        c.finding(
          '$code.merged',
          '`$hit` merges the field-grade namespace into the resource-key '
              'namespace; the resource key is `${hit.split('.').last}<id>`',
          file: file,
          line: i + 1,
          evidence: hit,
        );
      }
    }
  }
}
