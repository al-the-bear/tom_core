// The D4rt rule `tom-core.suite-figures` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): the sample suite's figures in
// `tom_core_samples/assets/architecture/`, the documents that embed them and
// the convention `tom_core_samples/assets/README.md` states, held to one
// another:
//
// - `.orphan`: an SVG no document under `tom_core_samples/` embeds;
// - `.inventory`: a row of the figure table in `assets/README.md` whose
//   "Embedded by" links are not exactly the documents that embed its figure;
// - `.site`: an embed without the `<!-- Figure: ... -->` comment directly
//   above it or the `Text / mermaid equivalent` disclosure directly below;
// - `.alt`: alt text that is a label rather than a sentence (under six words,
//   or not ending in a full stop);
// - `.svg`: a figure without a `viewBox` on its `<svg>` element, or whose
//   first content is not the HTML comment describing it.
//
// Two built-in rules hold the rest: an embed naming a missing file is
// `links.dead`, and the table having one row per figure and none extra is the
// table's own `<!-- index: files architecture/*.svg as stem -->` marker
// (`docs.index`). Fenced blocks and inline code are skipped, so the README's
// recipe is not read as an embed.
import 'package:path/path.dart' as p;
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.suite-figures';
const suite = 'tom_core_samples';
const figureDir = '$suite/assets/architecture';
const inventory = '$suite/assets/README.md';
const disclosure = '<details><summary>Text / mermaid equivalent</summary>';

// Alt text may hold balanced brackets (`projectRoleFieldGrades[role]`), which
// CommonMark allows in link text; one level of nesting is enough.
final embed = RegExp(
  r'!\[((?:[^\[\]]|\[[^\[\]]*\])*)\]\(([^)\s]*assets/architecture/[^)\s]+)\)',
);
final fence = RegExp(r'^```.*?^```', multiLine: true, dotAll: true);
final inlineCode = RegExp(r'`[^`\n]*`');
final row = RegExp(r'^\|\s*`([a-z0-9_]+)`\s*\|(.*)\|\s*$', multiLine: true);
final linkTarget = RegExp(r'\]\(([^)#\s]+)');

/// [text] with fenced blocks and inline code replaced by spaces, every
/// offset and line break kept.
String blankCode(String text) {
  String blank(Match m) => m.group(0)!.replaceAll(RegExp(r'[^\n]'), ' ');
  return text
      .replaceAllMapped(fence, blank)
      .replaceAllMapped(inlineCode, blank);
}

int lineAt(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

String resolve(String fromDir, String target) =>
    p.posix.normalize(p.posix.join(fromDir, target));

String trimRight(String s) => s.replaceFirst(RegExp(r'\s+$'), '');

String trimLeft(String s) => s.replaceFirst(RegExp(r'^\s+'), '');

void check(CheckContext c) {
  final figures = c.files('$figureDir/*.svg');
  if (figures.isEmpty) {
    c.finding(
      '$code.no-figures',
      'no figures in $figureDir: wrong scope, or the store moved; refusing '
          'to report a clean suite',
    );
    return;
  }

  // Figure path -> the documents that embed it.
  final embeddedBy = <String, Set<String>>{};
  for (final doc in c.files('$suite/**.md')) {
    final raw = c.text(doc) ?? '';
    final text = blankCode(raw);
    final dir = p.posix.dirname(doc);
    for (final m in embed.allMatches(text)) {
      final alt = m.group(1)!;
      final target = resolve(dir, m.group(2)!);
      // A missing target is links.dead's finding.
      if (!c.exists(target)) continue;
      embeddedBy.putIfAbsent(target, () => <String>{}).add(doc);
      final line = lineAt(text, m.start);
      final name = p.posix.basename(target);
      final before = trimRight(raw.substring(0, m.start));
      final after = trimLeft(raw.substring(m.end));
      final lastComment = before.lastIndexOf('<!--');
      if (!before.endsWith('-->') ||
          lastComment < 0 ||
          !before.substring(lastComment).startsWith('<!-- Figure')) {
        c.finding(
          '$code.site',
          '$name has no <!-- Figure: ... --> comment directly above it',
          file: doc,
          line: line,
          evidence: name,
        );
      }
      if (!after.startsWith(disclosure)) {
        c.finding(
          '$code.site',
          '$name is not followed by the Text / mermaid equivalent disclosure',
          file: doc,
          line: line,
          evidence: name,
        );
      }
      final words = alt.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
      if (words.length < 6 || !trimRight(alt).endsWith('.')) {
        c.finding(
          '$code.alt',
          '$name alt text is a label, not a sentence: "$alt"',
          file: doc,
          line: line,
          evidence: name,
        );
      }
    }
  }

  for (final svg in figures) {
    if (!embeddedBy.containsKey(svg)) {
      c.finding(
        '$code.orphan',
        '${p.posix.basename(svg)} is embedded by no document',
        file: svg,
      );
    }
    final source = c.text(svg) ?? '';
    final close = source.indexOf('>');
    final head = close < 0 ? source : source.substring(0, close);
    if (!head.contains('viewBox=')) {
      c.finding(
        '$code.svg',
        '${p.posix.basename(svg)} has no viewBox on its <svg> element',
        file: svg,
        line: 1,
      );
    }
    final body = close < 0 ? '' : trimLeft(source.substring(close + 1));
    if (!body.startsWith('<!--')) {
      c.finding(
        '$code.svg',
        '${p.posix.basename(svg)} does not open with its describing comment',
        file: svg,
        line: 1,
      );
    }
  }

  inventoryFaults(c, figures, embeddedBy);
}

/// The rows of the figure table whose "Embedded by" links are not exactly
/// the documents embedding their figure. Whether the table has one row per
/// figure is the docs.index marker's.
void inventoryFaults(
  CheckContext c,
  List<String> figures,
  Map<String, Set<String>> embeddedBy,
) {
  final text = c.text(inventory);
  if (text == null) {
    c.finding('$code.inventory', '$inventory is missing', file: inventory);
    return;
  }
  final stems = {
    for (final svg in figures) p.posix.basenameWithoutExtension(svg): svg,
  };
  final dir = p.posix.dirname(inventory);
  final lines = text.split('\n');
  for (final m in row.allMatches(text)) {
    final stem = m.group(1)!;
    if (!stem.startsWith('advanced_') || !stems.containsKey(stem)) continue;
    final listed = {
      for (final t in linkTarget.allMatches(m.group(2)!))
        resolve(dir, t.group(1)!),
    };
    final actual = embeddedBy[stems[stem]] ?? <String>{};
    if (listed.length == actual.length && listed.containsAll(actual)) continue;
    List<String> names(Set<String> paths) {
      final out = [for (final x in paths) p.posix.basename(x)]..sort();
      return out.isEmpty ? ['nothing'] : out;
    }

    c.finding(
      '$code.inventory',
      '$stem says it is embedded by ${names(listed).join(', ')}; it is '
          'embedded by ${names(actual).join(', ')}',
      file: inventory,
      line: lines.indexWhere((l) => l.startsWith('| `$stem`')) + 1,
      evidence: stem,
    );
  }
}
