// The D4rt rule `tom-core.kernel-bridge` (declared in the agent container's
// buildkit_master.yaml, scope tom_ai/core): tom_flutter_ui and
// tom_flutter_ui_forms reach the kernel only through the `show` list of
// tom_flutter_ui_forms/lib/src/kernel_types.dart. Every kernel type (a public
// top-level type of tom_core_kernel_base, tom_core_kernel, tom_basics or
// tom_crypto, less the names the two UI packages declare themselves) used in
// a public declaration position of either package -- a supertype clause or
// bound, or the type of a public field, parameter or return value, at top
// level or in a class body -- must be on that list, or a consumer reads the
// type in a signature and cannot name it.
import 'dart:io';

import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.kernel-bridge';

const bridge = 'tom_flutter_ui_forms/lib/src/kernel_types.dart';
const uiPackages = ['tom_flutter_ui', 'tom_flutter_ui_forms'];
const kernelPackages = ['tom_core_kernel_base', 'tom_core_kernel'];

/// The kernel packages outside the scope (relative to it): the kernel
/// barrel re-exports them, so their types reach a UI signature too. Read
/// from the file system, not the scope's snapshot.
const outsideKernelLibs = [
  '../basics/tom_basics/lib',
  '../basics/tom_crypto/lib',
];

final decl = RegExp(
  r'^\s*(?:abstract\s+|base\s+|final\s+|interface\s+|sealed\s+|mixin\s+)*'
  r'(?:class|mixin|enum|extension\s+type|typedef)\s+([A-Za-z_$][\w$]*)',
);
final identifier = RegExp(r'[A-Za-z_$][\w$]*');
final supertypes = RegExp(r'\b(?:extends|implements|with|on)\s+([^{;=]+)');
final annotation = RegExp(
  r'\b([A-Z][\w$]*)\s*(?:<[^<>;{}=]*>)?\s*\??\s+([A-Za-z_$][\w$]*)',
);
final genericArgs = RegExp(
  r'\b[A-Z][\w$]*\s*<([^<>;{}=]*)>\s*\??\s+([A-Za-z_$][\w$]*)',
);
final braces = RegExp(r'[{}]');

/// Dart keywords that can follow a type name without making it a
/// declaration.
const notAName = {
  'extends',
  'implements',
  'with',
  'on',
  'get',
  'set',
  'return',
  'is',
  'as',
  'in',
  'if',
  'else',
  'new',
  'const',
  'final',
  'var',
  'late',
  'required',
  'covariant',
  'static',
  'this',
  'super',
  'await',
  'yield',
  'throw',
};

/// [src] without comments and string literals.
String stripNoise(String src) => src
    .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ')
    .replaceAll(RegExp(r'^\s*///.*$', multiLine: true), '')
    .replaceAll(RegExp(r'//.*$', multiLine: true), '')
    .replaceAll(RegExp(r"r?'''[\s\S]*?'''"), "''")
    .replaceAll(RegExp(r'r?"""[\s\S]*?"""'), "''")
    .replaceAll(RegExp(r"r?'(?:\\.|[^'\\\n])*'"), "''")
    .replaceAll(RegExp(r'r?"(?:\\.|[^"\\\n])*"'), "''");

/// The names [text] declares as top-level-shaped types (one per line).
Set<String> declaredNames(String text) {
  final out = <String>{};
  for (final line in stripNoise(text).split('\n')) {
    final m = decl.firstMatch(line);
    if (m != null) out.add(m.group(1)!);
  }
  return out;
}

/// The texts of the Dart files under the absolute folder [dir], or none.
List<String> outsideDartTexts(String dir) {
  final folder = Directory(dir);
  if (!folder.existsSync()) return const [];
  return [
    for (final e in folder.listSync(recursive: true, followLinks: false))
      if (e is File && e.path.endsWith('.dart')) e.readAsStringSync(),
  ];
}

/// The (line, text) runs of [path] that can hold a public declaration:
/// brace depth 0 (top level) and 1 (a class body), the text before each
/// opening brace; a run that a closing brace ends is dropped.
List<List<Object>> publicSignatureText(String src) {
  final kept = <List<Object>>[];
  var depth = 0;
  var line = 1;
  var from = 0;
  void segment(String s) {
    if (depth <= 1 && s.isNotEmpty) {
      kept.add([line + (s.startsWith('\n') ? 1 : 0), s]);
    }
  }

  for (final m in braces.allMatches(src)) {
    final s = src.substring(from, m.start);
    if (m.group(0) == '{') segment(s);
    line += '\n'.allMatches(s).length;
    depth += m.group(0) == '{' ? 1 : -1;
    from = m.end;
  }
  segment(src.substring(from));
  return kept;
}

/// Kernel [names] used as a type in [text], not merely mentioned.
Set<String> declarationHits(String text, Set<String> names) {
  final found = <String>{};
  for (final m in supertypes.allMatches(text)) {
    for (final t in identifier.allMatches(m.group(1)!)) {
      if (names.contains(t.group(0))) found.add(t.group(0)!);
    }
  }
  for (final m in annotation.allMatches(text)) {
    final name = m.group(1)!;
    final following = m.group(2)!;
    if (names.contains(name) &&
        !notAName.contains(following) &&
        !following.startsWith('_')) {
      found.add(name);
    }
  }
  for (final m in genericArgs.allMatches(text)) {
    final following = m.group(2)!;
    if (following.startsWith('_') || notAName.contains(following)) continue;
    for (final t in identifier.allMatches(m.group(1)!)) {
      if (names.contains(t.group(0))) found.add(t.group(0)!);
    }
  }
  return found;
}

/// The names of the bridge's first `show` list, or null without one.
Set<String>? bridgedNames(String raw) {
  final text = raw
      .replaceAll(RegExp(r'^\s*///.*$', multiLine: true), '')
      .replaceAll(RegExp(r'//.*$', multiLine: true), '');
  final m = RegExp(r'show\s+([^;]+);').firstMatch(text);
  if (m == null) return null;
  return {
    for (final n in m.group(1)!.split(','))
      if (n.trim().isNotEmpty) n.trim(),
  };
}

void check(CheckContext c) {
  final raw = c.text(bridge);
  final bridged = raw == null ? null : bridgedNames(raw);
  if (bridged == null || bridged.isEmpty) {
    c.finding(
      '$code.no-bridge',
      raw == null
          ? '$bridge is missing: wrong scope, or the bridge moved'
          : '$bridge has no `show` list: the bridge changed shape',
      file: raw == null ? null : bridge,
    );
    return;
  }

  final names = <String>{};
  for (final package in kernelPackages) {
    for (final f in c.files('$package/lib/**.dart')) {
      names.addAll(
        declaredNames(c.text(f) ?? '').where((n) => !n.startsWith('_')),
      );
    }
  }
  for (final lib in outsideKernelLibs) {
    for (final text in outsideDartTexts('${c.folder}/$lib')) {
      names.addAll(declaredNames(text).where((n) => !n.startsWith('_')));
    }
  }
  if (names.isEmpty) {
    c.finding(
      '$code.no-kernel-types',
      'no kernel type declarations read: wrong scope, or the kernel moved',
    );
    return;
  }

  // Names the UI packages declare themselves shadow the kernel's and never
  // travel through the bridge.
  final uiFiles = [
    for (final package in uiPackages) ...c.files('$package/lib/**.dart'),
  ];
  for (final f in uiFiles) {
    names.removeAll(declaredNames(c.text(f) ?? ''));
  }

  final used = <String, List<List<Object>>>{};
  for (final f in uiFiles) {
    if (uiPackages.any((p) => f == '$p/lib/src/kernel_types.dart')) {
      continue;
    }
    for (final run in publicSignatureText(stripNoise(c.text(f) ?? ''))) {
      for (final name in declarationHits(run[1] as String, names)) {
        used.putIfAbsent(name, () => []).add([f, run[0]]);
      }
    }
  }

  final missing = used.keys.where((n) => !bridged.contains(n)).toList()..sort();
  for (final name in missing) {
    final sites = used[name]!;
    c.finding(
      '$code.missing',
      '`$name` is a kernel type in a public signature (${sites.length} '
          'site(s), e.g. ${sites.first[0]}:${sites.first[1]}) but not on the '
          'show list of $bridge; add it there and exercise it from '
          "tom_flutter_ui's test/kernel_types_test.dart",
      file: sites.first[0] as String,
      line: sites.first[1] as int,
      evidence: name,
    );
  }
}
