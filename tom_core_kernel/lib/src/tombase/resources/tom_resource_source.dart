/// Where resource trees and files come from: [TomResourceSource], the
/// in-memory source and a chain of sources.
///
/// A source is asked for two things: the tree of a stem in one locale
/// (`forge_app_de.json`), and the content of a file a tree names
/// (`@file:`, `@tree:`). Files on disk and Flutter assets are sources of
/// their own outside this library; a database or a remote server is a source
/// an application writes.
library;

import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'tom_resource_provider.dart';

/// A tree a source loaded: its content, the file it came from and the
/// source that holds it.
///
/// [file] is what relative `@file:` and `@tree:` paths in the tree start
/// from, and what an error names.
class TomResourceDocument {
  /// A loaded tree.
  const TomResourceDocument({
    required this.tree,
    required this.file,
    required this.source,
  });

  /// The content.
  final Map<String, dynamic> tree;

  /// The path of the file it came from (`forge_app_de.json`), or a name the
  /// source gives it when it is no file (`db:forge_app/de`).
  final String file;

  /// The name of the source that holds it.
  final String source;
}

/// A file a source loaded: its text and where it came from.
class TomResourceFile {
  /// A loaded file.
  const TomResourceFile({
    required this.content,
    required this.path,
    required this.source,
  });

  /// The text of the file.
  final String content;

  /// Its path, as asked for.
  final String path;

  /// The name of the source that holds it.
  final String source;
}

/// Answers resource trees and files, asynchronously.
///
/// The default [loadTree] reads the files of a stem through [loadFile]:
/// `<stem>.json`, `.yaml` or `.yml` for the reference locale, and
/// `<stem>_<locale>.<ext>` for a locale (`forge_app_de.json`,
/// `forge_app_de_CH.yaml`). A source that holds trees rather than files (a
/// database) overrides it.
abstract class TomResourceSource {
  /// A source.
  const TomResourceSource();

  /// The name errors use for this source.
  String get name;

  /// The tree of [stem] in [locale] (`de`, `de_CH`; null for the reference
  /// file without a locale), or null when the source has none.
  Future<TomResourceDocument?> loadTree(String stem, String? locale) async {
    final base = locale == null ? stem : '${stem}_$locale';
    for (final extension in treeExtensions) {
      final file = await loadFile('$base$extension');
      if (file != null) {
        return TomResourceDocument(
          tree: parseTree(file.content, file.path),
          file: file.path,
          source: file.source,
        );
      }
    }
    return null;
  }

  /// The file at [path], or null when the source has none.
  Future<TomResourceFile?> loadFile(String path);

  /// The extensions a tree file may have, in the order they are tried.
  static const List<String> treeExtensions = ['.json', '.yaml', '.yml'];

  /// [content] parsed as the tree [path] holds: YAML for `.yaml` / `.yml`,
  /// JSON otherwise. A file that is no map is an error naming [path].
  static Map<String, dynamic> parseTree(String content, String path) {
    final yaml = path.endsWith('.yaml') || path.endsWith('.yml');
    final Object? parsed;
    try {
      parsed = yaml ? _plain(loadYaml(content)) : jsonDecode(content);
    } on Object catch (e) {
      throw TomResourceException(
        'resources.source.unreadable',
        'The resource file "$path" cannot be read as '
            '${yaml ? 'YAML' : 'JSON'}: $e',
        parameters: {'file': path},
        rootException: e,
      );
    }
    if (parsed == null) return <String, dynamic>{};
    if (parsed is! Map) {
      throw TomResourceException(
        'resources.source.not_a_map',
        'The resource file "$path" holds a ${parsed.runtimeType}, not a map',
        parameters: {'file': path},
      );
    }
    return Map<String, dynamic>.from(parsed);
  }

  /// A YAML document as plain Dart maps and lists, so the trees of YAML and
  /// JSON files merge and compare alike.
  static Object? _plain(Object? node) => switch (node) {
    final YamlMap map => <String, dynamic>{
      for (final entry in map.entries) '${entry.key}': _plain(entry.value),
    },
    final YamlList list => [for (final item in list) _plain(item)],
    _ => node,
  };

  /// [path] read relative to the directory of [from] (a file that names
  /// it), with `.` and `..` segments resolved; an absolute [path] (`/x`)
  /// is kept as it is.
  static String resolvePath(String from, String path) {
    if (path.startsWith('/')) return _normalize(path);
    final slash = from.lastIndexOf('/');
    final directory = slash < 0 ? '' : from.substring(0, slash + 1);
    return _normalize('$directory$path');
  }

  static String _normalize(String path) {
    final out = <String>[];
    for (final segment in path.split('/')) {
      if (segment == '.' || (segment.isEmpty && out.isNotEmpty)) continue;
      if (segment == '..' && out.isNotEmpty && out.last != '..') {
        out.removeLast();
        continue;
      }
      out.add(segment);
    }
    return out.join('/');
  }

  /// A source that asks [sources] in order and takes the first answer: a
  /// database first, files below it.
  static TomResourceSource chain(List<TomResourceSource> sources) =>
      TomChainedResourceSource(sources);
}

/// Resource files held in memory, by path: a tree (`Map`) or a text
/// (`String`, parsed by its extension when a tree is asked for).
///
/// For tests, and for an application that builds its resources in code.
class TomMemoryResourceSource extends TomResourceSource {
  /// The files [files], by path (`forge_app_de.json`, `mails/welcome.tpl`).
  TomMemoryResourceSource(Map<String, Object> files, {this.name = 'memory'})
    : _files = Map.of(files);

  final Map<String, Object> _files;

  @override
  final String name;

  /// Adds or replaces the file at [path].
  void put(String path, Object content) => _files[path] = content;

  /// Removes the file at [path].
  void remove(String path) => _files.remove(path);

  @override
  Future<TomResourceDocument?> loadTree(String stem, String? locale) async {
    final base = locale == null ? stem : '${stem}_$locale';
    for (final extension in TomResourceSource.treeExtensions) {
      final path = '$base$extension';
      final content = _files[path];
      if (content == null) continue;
      return TomResourceDocument(
        tree: content is Map
            ? Map<String, dynamic>.from(content)
            : TomResourceSource.parseTree('$content', path),
        file: path,
        source: name,
      );
    }
    return null;
  }

  @override
  Future<TomResourceFile?> loadFile(String path) async {
    final content = _files[path];
    if (content == null) return null;
    return TomResourceFile(
      content: content is String ? content : jsonEncode(content),
      path: path,
      source: name,
    );
  }
}

/// Several sources asked in order; the first that has a tree or file
/// answers it.
class TomChainedResourceSource extends TomResourceSource {
  /// The chain of [sources], the first asked first.
  TomChainedResourceSource(List<TomResourceSource> sources)
    : sources = List.unmodifiable(sources);

  /// The sources, the first asked first.
  final List<TomResourceSource> sources;

  @override
  String get name => sources.map((s) => s.name).join(' > ');

  @override
  Future<TomResourceDocument?> loadTree(String stem, String? locale) async {
    for (final source in sources) {
      final document = await source.loadTree(stem, locale);
      if (document != null) return document;
    }
    return null;
  }

  @override
  Future<TomResourceFile?> loadFile(String path) async {
    for (final source in sources) {
      final file = await source.loadFile(path);
      if (file != null) return file;
    }
    return null;
  }
}
