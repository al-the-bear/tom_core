/// What each file under `lib/` offers a reader, computed from its directives.
///
/// Two suites need this and neither is about the other. `library_dartdoc_test`
/// asks whether a `[Type]` link in a library dartdoc resolves, which turns on
/// the difference between `import` (puts a name in library scope) and `export`
/// (does not). `package_barrel_test` asks what names the package barrel places
/// in a *consumer's* namespace, which is the transitive export surface of that
/// one file. Same walk, opposite ends of it — so the walk lives here and each
/// suite documents the rule it draws from the result.
///
/// This reads source text rather than the analyzer. That is a deliberate floor
/// on the precision: a directive assembled at runtime, or a name introduced by
/// something other than a top-level type declaration, is invisible. Neither
/// occurs in this package, and the alternative — standing up an
/// `AnalysisContextCollection` — costs a suite that runs in milliseconds today.
library;

import 'dart:io';

/// [path] with `/` between segments on every platform, as the documents and
/// the expectations name files; `dart:io` writes `\` on Windows.
extension on FileSystemEntity {
  String get posixPath => path.replaceAll(r'\', '/');
}

/// Every Dart source file under `lib/`, as repo-relative paths.
///
/// Walked rather than listed: a file added tomorrow is covered without anyone
/// remembering these tests exist.
List<String> allLibrarySources() => _dartFilesUnder('lib');

/// The `lib/` of tom_flutter_ui_forms, which this package depends on and
/// re-exports through its barrel, as a path from this package's root.
///
/// The walk follows the barrel there, so the names and files the barrel
/// offers include the forms package's. Its files are keyed by this path
/// (`../tom_flutter_ui_forms/lib/src/...`), never confused with this
/// package's forwarding file of the same name.
const formsLib = '../tom_flutter_ui_forms/lib';

/// [allLibrarySources] and the forms package's `lib/` files: every file the
/// package barrel can lead to.
List<String> surfaceSources() => [
  ...allLibrarySources(),
  ..._dartFilesUnder(formsLib),
];

List<String> _dartFilesUnder(String root) => Directory(root).existsSync()
    ? (Directory(root)
          .listSync(recursive: true)
          .whereType<File>()
          .map((f) => f.posixPath)
          .where((p) => p.endsWith('.dart'))
          .toList()
        ..sort())
    : <String>[];

/// The one directive of a forwarding library: a file this package keeps at
/// the path of a library that moved to tom_flutter_ui_forms, so the library
/// keeps its URI. It exports the moved file and declares nothing.
final _forwardingExport = RegExp(
  r"^export 'package:tom_flutter_ui_forms/src/[^']+';$",
);

/// Whether [path] is a forwarding library: comments and one
/// [_forwardingExport], nothing else.
bool isForwardingLibrary(String path) {
  final code = File(path)
      .readAsLinesSync()
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('//'))
      .toList();
  return code.length == 1 && _forwardingExport.hasMatch(code.single);
}

/// Type names declared in [source] — `class`, `enum`, `mixin`, `extension`
/// and `typedef`.
Set<String> declaredTypes(String source) => RegExp(
  r'^(?:abstract\s+|base\s+|final\s+|sealed\s+|interface\s+)*'
  r'(?:class|enum|mixin|extension|typedef)\s+(\w+)',
  multiLine: true,
).allMatches(source).map((m) => m.group(1)!).toSet();

/// Every `import` / `export` in a source file, as `(keyword, target)`.
final directive = RegExp(r"^\s*(import|export)\s+'([^']+)'", multiLine: true);

/// Every `part` in a source file, as the target it names.
///
/// A library's declarations are not all in the file that carries its name.
/// `acl_container.dart` is one library across twelve files, so a reader of the
/// barrel that exports it can reach every type those parts declare — and a
/// walk that stops at the named file reports otherwise, which reads as a
/// correct dartdoc link being wrong.
final partDirective = RegExp(r"^\s*part\s+'([^']+)'", multiLine: true);

/// The types [path] declares, counting the parts it is assembled from.
Set<String> declaredTypesWithParts(String path) {
  final source = File(path).readAsStringSync();
  final types = declaredTypes(source);
  for (final m in partDirective.allMatches(source)) {
    final target = directiveTarget(path, m.group(1)!);
    if (target == null) continue;
    final file = File(target);
    if (file.existsSync()) types.addAll(declaredTypes(file.readAsStringSync()));
  }
  return types;
}

/// The repo-relative path a directive in [from] names, or `null` when the
/// target leaves the package and the forms package (`dart:…`, or another
/// package's `package:` URI).
///
/// `package:tom_flutter_ui/…` and a relative path are both resolved, because a
/// file inside the package may reach its neighbours either way and the two
/// spellings have to land on the same key for the fixpoint below to join them.
String? directiveTarget(String from, String target) {
  const own = 'package:tom_flutter_ui/';
  const forms = 'package:tom_flutter_ui_forms/';
  if (target.startsWith('package:')) {
    if (target.startsWith(own)) return 'lib/${target.substring(own.length)}';
    if (target.startsWith(forms)) {
      return '$formsLib/${target.substring(forms.length)}';
    }
    return null;
  }
  if (target.contains(':')) return null; // dart:…
  final segments = from.split('/')..removeLast();
  for (final segment in target.split('/')) {
    if (segment == '.') continue;
    if (segment == '..') {
      if (segments.isNotEmpty) segments.removeLast();
      continue;
    }
    segments.add(segment);
  }
  return segments.join('/');
}

/// For every file under `lib/`, the type names it *offers*: the types it
/// declares, plus everything its `export` directives surface, transitively.
///
/// Computed to a fixpoint rather than by recursion, so an export cycle
/// terminates instead of needing a visited set carried through the walk.
Map<String, Set<String>> exportSurfaces() {
  final sources = surfaceSources();
  final exports = <String, List<String>>{};
  final surfaces = <String, Set<String>>{};
  for (final path in sources) {
    final source = File(path).readAsStringSync();
    surfaces[path] = declaredTypesWithParts(path);
    exports[path] = [
      for (final m in directive.allMatches(source))
        if (m.group(1) == 'export') ?directiveTarget(path, m.group(2)!),
    ];
  }
  var changed = true;
  while (changed) {
    changed = false;
    for (final path in sources) {
      for (final target in exports[path]!) {
        final offered = surfaces[target];
        if (offered == null) continue; // Left the package.
        if (surfaces[path]!.containsAll(offered)) continue;
        surfaces[path]!.addAll(offered);
        changed = true;
      }
    }
  }
  return surfaces;
}

/// The type names in scope inside [path]: what the file declares, plus the
/// export surface of everything it imports.
///
/// `import` is the only directive that puts a name in library scope, which is
/// why [exportSurfaces] is consulted *through* the imports rather than folded
/// into one set.
Set<String> reachableTypes(String path, Map<String, Set<String>> surfaces) {
  final source = File(path).readAsStringSync();
  final reachable = <String>{...declaredTypesWithParts(path)};
  for (final m in directive.allMatches(source)) {
    if (m.group(1) != 'import') continue;
    final target = directiveTarget(path, m.group(2)!);
    if (target == null) continue;
    reachable.addAll(surfaces[target] ?? const <String>{});
  }
  return reachable;
}

/// The files under `lib/` a consumer can reach through the package barrel:
/// `lib/tom_flutter_ui.dart` and everything its `export` chain leads to.
///
/// [exportSurfaces] answers "which *names* does the barrel carry"; this
/// answers "which *files* stand behind it", which is the question a file
/// reaching into `src/` raises. If the library it names is in this set, the
/// barrel already offers it and the reach is a holdout; if it is not, the
/// library is internal and the reach may be the only way to say what the file
/// means.
Set<String> barrelReachableFiles() {
  const barrel = 'lib/tom_flutter_ui.dart';
  final reached = <String>{barrel};
  final pending = <String>[barrel];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    final file = File(path);
    if (!file.existsSync()) continue;
    for (final m in directive.allMatches(file.readAsStringSync())) {
      if (m.group(1) != 'export') continue;
      final target = directiveTarget(path, m.group(2)!);
      if (target == null || !reached.add(target)) continue;
      pending.add(target);
    }
  }
  return reached;
}

/// Where each type under `lib/` (this package's and the forms package's) is
/// declared, as `name -> path`.
///
/// First declaration wins. A duplicated type name would make the entry
/// arbitrary, but only for the path a failure message prints — membership,
/// which is what the checks branch on, is unaffected.
Map<String, String> typeHomes() {
  final homes = <String, String>{};
  for (final path in surfaceSources()) {
    for (final name in declaredTypes(File(path).readAsStringSync())) {
      homes.putIfAbsent(name, () => path);
    }
  }
  return homes;
}
