// The D4rt rule `tom-core.module-readme-shape` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): every module readme,
// `<package>/lib/src/**/readme.md`, carries the four elements they all share
// -- the attribution blockquote, a `## Key types` heading over the type
// table, a `## Quick start` section and the `Part of [`<package>`](...)`
// footer back to the package README. A walk that finds fewer readmes than
// the floor has stopped reading and says so.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.module-readme-shape';

/// The walk has to find at least this many readmes; an order of magnitude
/// below it is a reader that has broken, not a repository that shrank.
const minimumReadmes = 40;

/// Each element: the finding kind, what a reader is told is missing, and
/// the pattern that recognises it. `## Key types` is matched on its opening
/// words, so `## Key types & functions` counts.
final elements = [
  [
    'no-attribution',
    'attribution blockquote (`> **Attribution.**`)',
    RegExp(r'^> \*\*Attribution\.\*\*', multiLine: true),
  ],
  [
    'no-key-types',
    '`## Key types` heading',
    RegExp(r'^## Key types\b', multiLine: true),
  ],
  [
    'no-quick-start',
    '`## Quick start` section',
    RegExp(r'^## Quick start\s*$', multiLine: true),
  ],
  [
    'no-part-of',
    '`Part of [`<package>`](...)` footer',
    RegExp(r'^Part of \[`[\w.]+`\]\(', multiLine: true),
  ],
];

void check(CheckContext c) {
  final readmes = c.files('*/lib/src/**/readme.md');
  if (readmes.length < minimumReadmes) {
    c.finding(
      '$code.too-few',
      'the walk found ${readmes.length} module readmes (floor '
          '$minimumReadmes): it has gone wrong rather than the repository '
          'having shrunk',
    );
    return;
  }
  for (final readme in readmes) {
    final text = c.text(readme) ?? '';
    for (final e in elements) {
      final pattern = e[2] as RegExp;
      if (!pattern.hasMatch(text)) {
        c.finding(
          '$code.${e[0]}',
          '$readme has no ${e[1]}',
          file: readme,
          evidence: e[0] as String,
        );
      }
    }
  }
}
