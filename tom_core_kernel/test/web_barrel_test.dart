import 'dart:io';
import 'dart:isolate';

import 'package:test/test.dart';

/// The barrel `package:tom_core_kernel/tom_core_kernel.dart` is platform-neutral:
/// a web client imports it, and nothing it reaches may import `dart:io`.
///
/// The compilers do not hold this. `dart compile js` and `dart compile wasm`
/// accept a program that imports `dart:io` and fail only at run time, in the
/// browser, when a file class is used — so a file-backed class exported from
/// the barrel compiles cleanly into a web client and throws `UnsupportedError`
/// there. What needs a filesystem or operating-system signals is exported by
/// `tom_core_kernel_io.dart` instead; these tests read the import graph and
/// keep it that way.
///
/// The walk follows every `import`, `export` and `part` of the libraries the
/// barrel reaches, in this package and in its dependencies, by the URI a
/// directive names first — the one a platform without `dart:io` compiles. The
/// alternatives of a conditional import (`if (dart.library.io) '…'`) are left
/// out: they are what such a platform does not compile.
void main() {
  test('WEB-01: nothing the barrel reaches imports dart:io', () async {
    final graph = await _ImportGraph.walk(
      Uri.parse('package:tom_core_kernel/tom_core_kernel.dart'),
    );
    final offences = graph.chainsTo('dart:io');
    expect(
      offences,
      isEmpty,
      reason:
          'the platform-neutral barrel reaches dart:io; export the class '
          'from tom_core_kernel_io.dart instead:\n${offences.join('\n')}',
    );
  });

  test('WEB-02: the walk sees dart:io where it is: tom_core_kernel_io.dart '
      'reaches it through each file-backed library', () async {
    // What stops WEB-01 passing because the walk read nothing.
    final graph = await _ImportGraph.walk(
      Uri.parse('package:tom_core_kernel/tom_core_kernel_io.dart'),
    );
    final chains = graph.chainsTo('dart:io').join('\n');
    for (final library in const [
      'scheduling/file_job_store.dart',
      'scheduling/file_lease_lock.dart',
      'logging/file_log_replay_store.dart',
      'shutdown_cleanup/tom_shutdown_cleanup_io.dart',
      'little_things/file_mutex.dart',
      'resources/tom_file_resource_source.dart',
    ]) {
      expect(chains, contains(library));
    }
    expect(graph.libraryCount, greaterThan(100));
  });

  test('WEB-03: on dart:io platforms the barrel still exports the io library, '
      'and its web branch exports nothing', () {
    // Released tom_core_server versions take tomShutdownCleanup from the
    // barrel alone; pub combines them with every 1.x kernel. Until the next
    // major, the barrel keeps the native-only names on native platforms.
    final barrel = File('lib/tom_core_kernel.dart').readAsStringSync();
    expect(
      barrel,
      matches(
        RegExp(
          r"export 'src/tombase/native_only_stub\.dart'\s+"
          r"if \(dart\.library\.io\) 'tom_core_kernel_io\.dart';",
        ),
      ),
    );
    final stub = File(
      'lib/src/tombase/native_only_stub.dart',
    ).readAsStringSync();
    expect(_ImportGraph._directive.hasMatch(stub), isFalse);
  });
}

/// The libraries reachable from one entry library, with the library each was
/// first reached from.
class _ImportGraph {
  _ImportGraph._();

  static final _directive = RegExp(
    r'''^[ \t]*(?:import|export|part)\s+['"]([^'"]+)['"]''',
    multiLine: true,
  );

  /// Each reached library (a resolved `package:` or relative URI) and the
  /// library that reached it first; the entry's parent is `null`.
  final Map<Uri, Uri?> _parent = {};

  /// Each `dart:` library named, with the libraries naming it.
  final Map<String, List<Uri>> _sdkImports = {};

  int get libraryCount => _parent.length;

  static Future<_ImportGraph> walk(Uri entry) async {
    final graph = _ImportGraph._();
    final pending = <(Uri, Uri?)>[(entry, null)];
    while (pending.isNotEmpty) {
      final (uri, parent) = pending.removeLast();
      if (graph._parent.containsKey(uri)) continue;
      graph._parent[uri] = parent;
      final file = await _fileOf(uri);
      for (final target
          in _directive
              .allMatches(file.readAsStringSync())
              .map((m) => m.group(1)!)) {
        if (target.startsWith('dart:')) {
          (graph._sdkImports[target] ??= []).add(uri);
        } else {
          pending.add((uri.resolve(target), uri));
        }
      }
    }
    return graph;
  }

  /// One line per library naming [sdkLibrary]: the chain from it back to the
  /// entry library.
  List<String> chainsTo(String sdkLibrary) => [
    for (final library in _sdkImports[sdkLibrary] ?? const <Uri>[])
      [
        for (Uri? at = library; at != null; at = _parent[at]) '$at',
      ].join(' <- '),
  ];

  static Future<File> _fileOf(Uri uri) async {
    final resolved = uri.isScheme('package')
        ? await Isolate.resolvePackageUri(uri)
        : uri;
    if (resolved == null) {
      throw StateError('cannot resolve $uri');
    }
    return File.fromUri(resolved);
  }
}
