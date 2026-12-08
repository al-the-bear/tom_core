/// The structural resolver: a hierarchy of stems, each with its locale chain
/// and its context stems, merged into one tree whose `@` directives are
/// resolved.
///
/// | Value | Meaning |
/// | ----- | ------- |
/// | `"@ref:a.b"` | the value at `a.b` of the merged tree (`.x` a sibling, `..x` one level up, `a.b@stem` from the named hierarchy `stem`) |
/// | `"@file:mails/welcome.tpl"` | the file's text, relative to the file that names it |
/// | `"@tree:shared/address.yaml"` | the file's tree (JSON or YAML), which may hold `@` values itself |
/// | `"@ref:.a.${x}, .a.other"` | a **deferred** reference: its path holds `${…}` or `#{…}`, so it stays in the tree and is resolved at each read ([TomDeferredReference], [TomTextTemplate.renderText]) |
/// | `"...": "@ref:a"` or a list of `@ref:` / `@tree:` | spread: the entries are added, keys already in the map win |
/// | key `"<name>@<path>@<stem>"` | a **key directive**: the subtree at `path` of the hierarchy `stem` (`.` this tree) is taken in by the mode its value names (`...`, `...!`, `@`, `=`, `<<`, `<<!`, `..<<`, or a map with `mode`, `wins`, `only`, `except`, `rename`, `lists`, `optional`, `remove`); the key itself is removed |
/// | `"@remove"` | the key is deleted from the stems below |
/// | `"@raw:…"` | a raw text, kept as it is: a reader delivers it without the prefix, unrendered |
/// | `"@@…"` | a text that begins with `@`; one `@` is removed (`"@@raw:…"` stays a text that begins `@raw:`) |
///
/// The reference is `doc/resources/text_language.md`.
library;

import 'dart:async';

import '../json/map_merge_and_process.dart';
import 'tom_resource_context.dart';
import 'tom_resource_provider.dart';
import 'tom_resource_source.dart';
import 'tom_text_template.dart';

/// A structural directive of a resource tree that cannot be resolved: a
/// missing target or file, a cycle, a malformed directive.
///
/// The message names the chain of references or files that led there, the
/// source, the file and the key that hold the directive.
class TomResourceStructureException extends TomResourceException {
  /// A failure of the kind [kind]: `missing_target`, `missing_file`,
  /// `cycle`, `not_a_map`, `unreadable_file` or `malformed_directive`.
  TomResourceStructureException(
    this.kind,
    this.detail, {
    this.resourceKey,
    this.file,
    this.source,
    this.chain = const [],
    super.rootException,
  }) : super(
         'resources.structure.$kind',
         _message(detail, resourceKey, file, source, chain),
         parameters: {
           'key': resourceKey,
           'file': file,
           'source': source,
           'chain': chain.join(' -> '),
         },
       );

  /// What went wrong.
  final String kind;

  /// The problem in words, without the place.
  final String detail;

  /// The resource key that holds the directive.
  final String? resourceKey;

  /// The file that holds it.
  final String? file;

  /// The source that holds the file.
  final String? source;

  /// The references or files followed to get there, the first one first.
  final List<String> chain;

  static String _message(
    String detail,
    String? key,
    String? file,
    String? source,
    List<String> chain,
  ) {
    final where = [
      if (key != null) 'key "$key"',
      if (file != null) 'in "$file"',
      if (source != null) 'of the source "$source"',
    ].join(' ');
    return [
      detail,
      if (where.isNotEmpty) '($where)',
      if (chain.isNotEmpty) '; followed: ${chain.join(' -> ')}',
    ].join(' ');
  }
}

/// A resource tree resolved for one locale and context path: what a
/// provider reads values and texts from.
class TomResourceTree {
  TomResourceTree._({
    required this.values,
    required this.language,
    required this.country,
    required this.contextPath,
    required this.files,
    required Map<String, Map<String, dynamic>> hierarchies,
  }) : _hierarchies = hierarchies;

  /// The merged and resolved tree.
  final Map<String, dynamic> values;

  /// The language it was resolved for.
  final String language;

  /// The country it was resolved for, or null.
  final String? country;

  /// The context path its context stems were chosen by (`['EU', 'Hamburg']`).
  final List<String> contextPath;

  /// The files merged, in order, the last winning: `<source>:<file>`.
  final List<String> files;

  final Map<String, Map<String, dynamic>> _hierarchies;

  /// The named hierarchies loaded with it (`@ref:key@stem`,
  /// `@{key@stem}`), by stem.
  Set<String> get hierarchyNames => _hierarchies.keys.toSet();

  /// The value at the dotted [key], of the named hierarchy [stem] when
  /// given; null when there is none.
  Object? valueAt(String key, {String? stem}) {
    final tree = stem == null ? values : _hierarchies[stem];
    if (tree == null) return null;
    return lookupObjectInTree(tree, key).value;
  }

  /// The text at [key] (a value that is a text), or null.
  String? textAt(String key, {String? stem}) {
    final value = valueAt(key, stem: stem);
    return value is String ? value : null;
  }
}

/// Reads a **deferred reference** for an object read: a subtree, a
/// configuration value, an authorization grade.
///
/// A `@ref:` value whose path holds `${…}` or `#{…}` stays in a built tree
/// ([TomResourceHierarchy]) and is resolved when it is read. A text is
/// rendered by [TomTextTemplate.renderText], with the read's parameters;
/// an object read has no parameters, so only context values (`#{…}`)
/// choose its target there. The first alternative that exists answers; one
/// that is itself a deferred reference is followed. None existing answers
/// null, as a missing key does.
abstract final class TomDeferredReference {
  /// Whether [value] is a deferred reference (a `@ref:` text left in a
  /// built tree).
  static bool isDeferred(Object? value) =>
      value is String && TomTextTemplate.isReference(value);

  /// The value the reference [reference], held at [key], reads through
  /// [lookup] (a key and the named hierarchy it is in, null for the tree
  /// itself), or null when none of its alternatives exists. [params] and
  /// [context] (by default [TomResourceContext.current]) build its keys.
  ///
  /// Throws a [TomResourceStructureException] (`cycle`) naming the chain
  /// for a reference that leads back to itself.
  static Object? resolve(
    String reference, {
    required String key,
    required Object? Function(String key, String? stem) lookup,
    Map<String, Object?> params = const {},
    TomResourceContext? context,
  }) => _resolve(reference, key, null, lookup, params, context, [key]);

  static Object? _resolve(
    String reference,
    String key,
    String? stem,
    Object? Function(String key, String? stem) lookup,
    Map<String, Object?> params,
    TomResourceContext? context,
    List<String> chain,
  ) {
    final targets = TomTextTemplate.referenceTargets(
      reference,
      key: key,
      params: params,
      context: context,
    );
    for (final target in targets) {
      final targetStem = target.stem ?? stem;
      final link = targetStem == null
          ? target.key
          : '${target.key}@$targetStem';
      if (chain.contains(link)) {
        throw TomResourceStructureException(
          'cycle',
          'the reference "$reference" leads back to itself',
          resourceKey: key,
          chain: [...chain, link],
        );
      }
      final value = lookup(target.key, targetStem);
      if (value == null) continue;
      if (isDeferred(value)) {
        final found = _resolve(
          value as String,
          target.key,
          targetStem,
          lookup,
          params,
          context,
          [...chain, link],
        );
        if (found != null) return found;
        continue;
      }
      return value;
    }
    return null;
  }
}

/// An ordered list of stems, read from a [TomResourceSource] and merged
/// into one [TomResourceTree] per locale and context path.
///
/// For each stem the locale chain is read: `<stem>` (the reference), then
/// `<stem>_<language>`, then `<stem>_<language>_<COUNTRY>`. A later file
/// wins over an earlier one, and a later stem over an earlier one. With a
/// context hierarchy ([TomResourceContext.setHierarchy]) and its values, the
/// context stems follow, level by level: `forge_app@EU` for every stem, then
/// `forge_app@EU@Hamburg` for every stem, each with its locale chain.
///
/// Merging: maps merge, a value or a list replaces, `"@remove"` deletes the
/// key. Then the directives are resolved (see the library documentation).
/// A tree is built whole or not at all: a failure throws a
/// [TomResourceStructureException] and nothing is kept.
class TomResourceHierarchy {
  /// The hierarchy of [stems], the last winning, read from [source].
  ///
  /// [localized] false reads each stem without its locale chain: one file
  /// per stem (`app_auth.json`, `config.yaml`), and one tree per context
  /// path whatever the locale. Configuration and authorization files are
  /// read so.
  TomResourceHierarchy(
    List<String> stems, {
    required this.source,
    this.localized = true,
  }) : stems = List.unmodifiable(stems);

  /// Whether [key] is a key directive (`<name>@<path>@<stem>`, three
  /// non-empty parts): a key the built tree does not hold, which a tool
  /// reading a resource file as written (a coverage check, an export)
  /// leaves out.
  static bool isKeyDirective(String key) => _isDirectiveKey(key);

  /// Whether each stem is read with its locale chain.
  final bool localized;

  /// The stems, the last winning.
  final List<String> stems;

  /// Where the trees and files come from.
  final TomResourceSource source;

  final Map<String, Future<TomResourceTree>> _trees = {};
  final Map<String, TomResourceTree> _ready = {};
  final Map<String, Future<_Prepared>> _named = {};

  /// The tree for the [context] (by default [TomResourceContext.current]):
  /// its language, country and context path. Built on first use and kept,
  /// so a server keeps one tree per locale and context path.
  Future<TomResourceTree> load({TomResourceContext? context}) {
    final current = context ?? TomResourceContext.current;
    return loadFor(
      language: current.language,
      country: current.country,
      contextPath: current.contextPath,
    );
  }

  /// The tree for [language], [country] and [contextPath]; built on first
  /// use and kept.
  Future<TomResourceTree> loadFor({
    required String language,
    String? country,
    List<String> contextPath = const [],
  }) {
    final cacheKey = _cacheKey(language, country, contextPath);
    final cached = _trees[cacheKey];
    if (cached != null) return cached;
    final built = _build(language, country, List.unmodifiable(contextPath));
    _keep(_trees, cacheKey, built);
    unawaited(
      built.then<void>((tree) {
        // A cache cleared while the tree was built does not take it.
        if (identical(_trees[cacheKey], built)) _ready[cacheKey] = tree;
      }, onError: (Object _) {}),
    );
    return built;
  }

  /// The tree for the [context] (by default [TomResourceContext.current])
  /// when it has been built, or null: what a synchronous lookup reads.
  TomResourceTree? treeFor({TomResourceContext? context}) {
    final current = context ?? TomResourceContext.current;
    return _ready[_cacheKey(
      current.language,
      current.country,
      current.contextPath,
    )];
  }

  String _cacheKey(String language, String? country, List<String> path) =>
      localized
      ? '$language|${country ?? ''}|${path.join('@')}'
      : '|${path.join('@')}';

  /// Keeps [future] in [cache] under [key] until it fails: a failed build
  /// is not kept, so the next load tries again.
  static void _keep<T>(
    Map<String, Future<T>> cache,
    String key,
    Future<T> future,
  ) {
    cache[key] = future;
    unawaited(
      future.then<void>(
        (_) {},
        onError: (Object _) {
          // The removed future is [future] itself, whose error the caller
          // receives; nothing here waits for it.
          if (identical(cache[key], future)) cache.remove(key)?.ignore();
        },
      ),
    );
  }

  /// Forgets every tree built, so the next load reads the sources again.
  void clearCache() {
    _trees.clear();
    _ready.clear();
    _named.clear();
  }

  /// The locales of the chain for [language] and [country], the reference
  /// (null) first.
  static List<String?> localeChain(String language, String? country) => [
    null,
    language,
    if (country != null && country.isNotEmpty) '${language}_$country',
  ];

  /// The stems read for [contextPath], in order: the plain stems, then per
  /// level the context stem of every stem.
  List<String> stemsFor(List<String> contextPath) => [
    ...stems,
    for (var level = 1; level <= contextPath.length; level++)
      for (final stem in stems) '$stem@${contextPath.take(level).join('@')}',
  ];

  Future<TomResourceTree> _build(
    String language,
    String? country,
    List<String> contextPath,
  ) async {
    final chain = localized ? localeChain(language, country) : <String?>[null];
    final main = await _load(stemsFor(contextPath), chain);
    // Every named hierarchy a reference or a text names, and those they
    // name in turn, is loaded before anything is resolved.
    final named = <String, _Prepared>{};
    final pending = [...main.namedStems];
    while (pending.isNotEmpty) {
      final stem = pending.removeLast();
      if (named.containsKey(stem)) continue;
      final cacheKey = '$stem|${chain.join('|')}';
      var loading = _named[cacheKey];
      if (loading == null) {
        loading = _load([stem], chain);
        _keep(_named, cacheKey, loading);
      }
      final prepared = await loading;
      named[stem] = prepared;
      pending.addAll(prepared.namedStems);
    }
    final resolver = _Resolver(main, named);
    final values = resolver.resolveTree(null);
    final hierarchies = {
      for (final stem in named.keys) stem: resolver.resolveTree(stem),
    };
    return TomResourceTree._(
      values: values,
      language: language,
      country: country,
      contextPath: contextPath,
      files: main.files,
      hierarchies: hierarchies,
    );
  }

  /// Reads [stemList] with [chain], prepares each document and merges them.
  Future<_Prepared> _load(List<String> stemList, List<String?> chain) async {
    final merged = <String, dynamic>{};
    final origins = <String, _Origin>{};
    final files = <String>[];
    for (final stem in stemList) {
      for (final locale in chain) {
        final document = await source.loadTree(stem, locale);
        if (document == null) continue;
        files.add('${document.source}:${document.file}');
        final origin = _Origin(document.file, document.source);
        final layer = await _Preparer(
          source,
          origins,
        ).prepareDocument(document.tree, origin);
        _overlay(merged, layer);
      }
    }
    return _Prepared(merged, origins, files);
  }
}

/// Where a value was written: the file and its source.
class _Origin {
  const _Origin(this.file, this.source);
  final String file;
  final String source;
}

/// A merged tree whose `@ref` and spread directives are still to be
/// resolved, with where each directive was written.
class _Prepared {
  _Prepared(this.tree, this.origins, this.files);
  final Map<String, dynamic> tree;
  final Map<String, _Origin> origins;
  final List<String> files;

  /// The named hierarchies its references and texts name.
  late final Set<String> namedStems = () {
    final stems = <String>{};
    void visit(Object? value) {
      switch (value) {
        case final String s when s.startsWith(_ref):
          for (final alternative in _alternatives(s.substring(_ref.length))) {
            final stem = _splitStem(alternative).stem;
            if (stem != null && !TomTextTemplate.hasMarkers(stem)) {
              stems.add(stem);
            }
          }
        case final String s when TomTextTemplate.hasMarkers(s):
          try {
            stems.addAll(TomTextTemplate.parse(s).hierarchyNames);
          } on TomTextTemplateException {
            // Why: a text that does not parse is reported, with its key,
            // when it is rendered; the structure of the tree is not wrong.
          }
        case final Map<String, dynamic> map:
          for (final key in map.keys) {
            final directive = _directiveKey.firstMatch(key);
            if (directive != null && directive[3] != _thisTree) {
              stems.add(directive[3]!);
            }
          }
          map.values.forEach(visit);
        case final List<dynamic> list:
          list.forEach(visit);
      }
    }

    visit(tree);
    return stems;
  }();
}

const String _ref = '@ref:';
const String _file = '@file:';
const String _tree = '@tree:';
const String _raw = TomTextTemplate.rawPrefix;
const String _remove = '@remove';
const String _spread = '...';

/// The segment a `...` key takes in a path: the key itself would read as
/// three levels, and a relative `@ref:.x` in it names a sibling `x`.
const String _spreadSegment = '<spread>';
final RegExp _directiveLike = RegExp(r'^@[a-zA-Z]+:');

/// A key directive: `<name>@<path>@<stem>`, three non-empty parts.
final RegExp _directiveKey = RegExp(r'^([^@]+)@([^@]+)@([^@]+)$');

/// The stem part of a key directive that names the tree being built.
const String _thisTree = '.';

/// Whether [key] is meant as a key directive: two or more `@`. A key with
/// one `@` (an e-mail address) is an ordinary key, and so is one with two
/// that does not have three non-empty parts (`@D@2026-01-01`, an npm-style
/// `@scope/name@1.0`).
bool _isDirectiveKey(String key) => _directiveKey.hasMatch(key);

/// The alternatives of a reference's body, split at the commas outside
/// markers: `.a.${x}, .a.other` is two.
List<String> _alternatives(String body) {
  final out = <String>[];
  var depth = 0;
  var from = 0;
  for (var i = 0; i < body.length; i++) {
    final c = body[i];
    if (c == '{') depth++;
    if (c == '}') depth--;
    if (c == ',' && depth == 0) {
      out.add(body.substring(from, i).trim());
      from = i + 1;
    }
  }
  out.add(body.substring(from).trim());
  return out;
}

/// An alternative's path and the named hierarchy after its first `@`
/// outside markers, or null.
({String path, String? stem}) _splitStem(String alternative) {
  var depth = 0;
  for (var i = 0; i < alternative.length; i++) {
    final c = alternative[i];
    if (c == '{') depth++;
    if (c == '}') depth--;
    if (c == '@' &&
        depth == 0 &&
        !(i + 1 < alternative.length && alternative[i + 1] == '{')) {
      return (
        path: alternative.substring(0, i).trim(),
        stem: alternative.substring(i + 1).trim(),
      );
    }
  }
  return (path: alternative.trim(), stem: null);
}

String _join(String path, String key) => path.isEmpty ? key : '$path.$key';

/// Reads the `@file:` and `@tree:` values of one document, relative to it,
/// and notes where its `@ref:` and spread directives were written.
class _Preparer {
  _Preparer(this.source, this.origins);
  final TomResourceSource source;
  final Map<String, _Origin> origins;

  Future<Map<String, dynamic>> prepareDocument(
    Map<String, dynamic> tree,
    _Origin origin,
  ) async {
    final Map<String, dynamic> copy;
    try {
      copy = deepCopyJsonTree(tree);
    } on TomJsonCycleException catch (e) {
      throw TomResourceStructureException(
        'cycle',
        'the tree refers back to a map or list that encloses it',
        resourceKey: '${e.parameters?['path'] ?? ''}',
        file: origin.file,
        source: origin.source,
        rootException: e,
      );
    }
    return await _map(copy, '', origin, [origin.file]);
  }

  Future<Map<String, dynamic>> _map(
    Map<String, dynamic> map,
    String path,
    _Origin origin,
    List<String> files,
  ) async {
    final out = <String, dynamic>{};
    for (final entry in map.entries) {
      if (entry.key == _spread) {
        out[_spread] = await _spreadEntries(
          entry.value,
          _join(path, _spreadSegment),
          origin,
          files,
        );
      } else {
        final at = _join(path, entry.key);
        if (_isDirectiveKey(entry.key)) {
          origins[at] = origin;
          if (TomTextTemplate.hasMarkers(entry.key) ||
              entry.key.contains(r'${') ||
              entry.key.contains('#{')) {
            throw TomResourceStructureException(
              'malformed_directive',
              'the key directive "${entry.key}" holds a marker; a key '
                  'directive is literal, resolved when the tree is built',
              resourceKey: at,
              file: origin.file,
              source: origin.source,
            );
          }
        } else if ('@'.allMatches(entry.key).length > 2) {
          throw TomResourceStructureException(
            'malformed_directive',
            'the key "${entry.key}" has more than two "@" and is no key '
                'directive (<name>@<path>@<stem>)',
            resourceKey: at,
            file: origin.file,
            source: origin.source,
          );
        }
        out[entry.key] = await _value(entry.value, at, origin, files);
      }
    }
    return out;
  }

  Future<Object?> _value(
    Object? value,
    String path,
    _Origin origin,
    List<String> files,
  ) async {
    switch (value) {
      case final String s when s.startsWith(_ref):
        origins[path] = origin;
        return s;
      case final String s when s.startsWith(_file):
        return (await _read(
          s.substring(_file.length),
          path,
          origin,
          files,
        )).content;
      case final String s when s.startsWith(_tree):
        return await _subtree(s.substring(_tree.length), path, origin, files);
      case final String s when s.startsWith(_raw):
        return s;
      case final String s
          when !s.startsWith('@@') && _directiveLike.hasMatch(s):
        throw TomResourceStructureException(
          'malformed_directive',
          'the value "$s" is no directive (@ref:, @file:, @tree:, @raw:, '
              '@remove); '
              'a text that begins with @ is written @@',
          resourceKey: path,
          file: origin.file,
          source: origin.source,
        );
      case final Map<String, dynamic> map:
        return await _map(map, path, origin, files);
      case final List<dynamic> list:
        return [
          for (var i = 0; i < list.length; i++)
            await _value(list[i], '$path[$i]', origin, files),
        ];
      default:
        return value;
    }
  }

  /// The entries of a `...` key: `@ref:` values stay for later, `@tree:`
  /// values become their trees.
  Future<List<Object>> _spreadEntries(
    Object? value,
    String path,
    _Origin origin,
    List<String> files,
  ) async {
    final entries = value is List ? value : [value];
    final out = <Object>[];
    for (final entry in entries) {
      if (entry is String && entry.startsWith(_ref)) {
        origins[path] = origin;
        if (TomTextTemplate.hasMarkers(entry)) {
          throw TomResourceStructureException(
            'malformed_directive',
            'a spread is resolved when the tree is built, and "$entry" '
                'holds a marker: which keys a map has cannot wait for a read',
            resourceKey: path,
            file: origin.file,
            source: origin.source,
          );
        }
        out.add(entry);
      } else if (entry is String && entry.startsWith(_tree)) {
        out.add(
          await _subtree(entry.substring(_tree.length), path, origin, files),
        );
      } else {
        throw TomResourceStructureException(
          'malformed_directive',
          'a "..." entry is an @ref: or an @tree: value, not "$entry"',
          resourceKey: path,
          file: origin.file,
          source: origin.source,
        );
      }
    }
    return out;
  }

  Future<TomResourceFile> _read(
    String name,
    String path,
    _Origin origin,
    List<String> files,
  ) async {
    final resolved = TomResourceSource.resolvePath(origin.file, name.trim());
    if (files.contains(resolved)) {
      throw TomResourceStructureException(
        'cycle',
        'the file "$resolved" includes itself',
        resourceKey: path,
        file: origin.file,
        source: origin.source,
        chain: [...files, resolved],
      );
    }
    final file = await source.loadFile(resolved);
    if (file == null) {
      throw TomResourceStructureException(
        'missing_file',
        'the file "$resolved" does not exist',
        resourceKey: path,
        file: origin.file,
        source: origin.source,
        chain: [...files, resolved],
      );
    }
    return file;
  }

  Future<Map<String, dynamic>> _subtree(
    String name,
    String path,
    _Origin origin,
    List<String> files,
  ) async {
    final file = await _read(name, path, origin, files);
    final Map<String, dynamic> tree;
    try {
      tree = TomResourceSource.parseTree(file.content, file.path);
    } on TomResourceException catch (e) {
      throw TomResourceStructureException(
        'unreadable_file',
        e.defaultUserMessage,
        resourceKey: path,
        file: origin.file,
        source: origin.source,
        chain: [...files, file.path],
        rootException: e,
      );
    }
    return _map(tree, path, _Origin(file.path, file.source), [
      ...files,
      file.path,
    ]);
  }
}

/// Lays [layer] over [base]: maps merge, a value or a list replaces, and
/// `"@remove"` deletes the key.
///
/// The merge is `mergeMapsOneSided`. Where that function would keep the
/// base (a map laid on a text) or merge lists element by element, a later
/// stem is meant to replace what it names, so those keys are cleared first.
void _overlay(Map<String, dynamic> base, Map<String, dynamic> layer) {
  _clearReplaced(base, layer);
  mergeMapsOneSided(base, layer);
  _dropRemoved(base);
}

void _clearReplaced(Map<String, dynamic> base, Map<String, dynamic> layer) {
  layer.forEach((key, value) {
    if (!base.containsKey(key)) return;
    final below = base[key];
    if (value is Map<String, dynamic> && below is Map<String, dynamic>) {
      _clearReplaced(below, value);
    } else if (value is List || value is Map || below is List) {
      base.remove(key);
    }
  });
}

void _dropRemoved(Map<String, dynamic> map) {
  map.removeWhere((_, value) => value == _remove);
  for (final value in map.values) {
    if (value is Map<String, dynamic>) _dropRemoved(value);
  }
}

/// Resolves the `@ref:` and spread directives of the merged trees into new
/// trees.
class _Resolver {
  _Resolver(this.main, this.named);
  final _Prepared main;
  final Map<String, _Prepared> named;

  final Map<String, Object?> _done = {};

  _Prepared _treeOf(String? stem) => stem == null ? main : named[stem]!;

  Map<String, dynamic> resolveTree(String? stem) =>
      _map(_treeOf(stem).tree, '', stem, const []);

  Object? _value(Object? value, String path, String? stem, List<String> chain) {
    switch (value) {
      case final String s when s.startsWith(_ref):
        final body = s.substring(_ref.length);
        if (TomTextTemplate.hasMarkers(body)) {
          _checkDeferred(s, path, stem, chain);
          return s;
        }
        return _literalReference(body, path, stem, chain);
      case final String s when s.startsWith('@@'):
        // Why: `@@raw:x` is the text `@raw:x`, which a reader would take for
        // a raw text once the `@` is removed, and `@@ref:x` the text
        // `@ref:x`, which it would take for a reference; delivered raw, each
        // is the text.
        final text = s.substring(1);
        return text.startsWith(_raw) || text.startsWith(_ref)
            ? '$_raw$text'
            : text;
      case final Map<String, dynamic> map:
        return _map(map, path, stem, chain);
      case final List<dynamic> list:
        return [
          for (var i = 0; i < list.length; i++)
            _value(list[i], '$path[$i]', stem, chain),
        ];
      default:
        return value;
    }
  }

  Map<String, dynamic> _map(
    Map<String, dynamic> map,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final out = <String, dynamic>{};
    for (final entry in map.entries) {
      if (entry.key == _spread || _isDirectiveKey(entry.key)) continue;
      out[entry.key] = _value(entry.value, _join(path, entry.key), stem, chain);
    }
    final spread = map[_spread];
    if (spread is List) {
      final at = _join(path, _spreadSegment);
      for (final entry in spread) {
        final Object? added = entry is String
            ? _reference(entry.substring(_ref.length), at, stem, chain)
            : _value(entry, path, stem, chain);
        if (added is! Map<String, dynamic>) {
          throw _failure(
            'not_a_map',
            'the "..." entry "$entry" is a ${added.runtimeType}, not a map '
                'whose entries could be added',
            at,
            stem,
            chain,
          );
        }
        for (final item in added.entries) {
          out.putIfAbsent(item.key, () => item.value);
        }
      }
    }
    for (final entry in map.entries) {
      if (_isDirectiveKey(entry.key)) {
        _directive(out, entry.key, entry.value, path, stem, chain);
      }
    }
    return out;
  }

  // --- references -----------------------------------------------------

  /// A reference without markers: its first alternative that exists,
  /// resolved now.
  Object? _literalReference(
    String body,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final alternatives = _alternatives(body);
    if (alternatives.length == 1) {
      return _reference(body, path, stem, chain);
    }
    for (final alternative in alternatives) {
      final (:key, stem: targetStem) = _target(alternative, path, stem, chain);
      if (lookupObjectInTree(_treeOf(targetStem).tree, key).found) {
        return _reference(alternative, path, stem, chain);
      }
    }
    throw _failure(
      'missing_target',
      'none of the alternatives of the reference "$_ref$body" exists',
      path,
      stem,
      [...chain, if (chain.isEmpty) path],
    );
  }

  /// The absolute key and the hierarchy one alternative names.
  ({String key, String? stem}) _target(
    String alternative,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final split = _splitStem(alternative);
    return (
      key: _absolute(split.path, path, stem, chain),
      stem: split.stem ?? stem,
    );
  }

  /// What is checked of a deferred reference when the tree is built: it
  /// parses, its hierarchies are literal and loaded, and its alternatives
  /// without markers exist.
  void _checkDeferred(
    String reference,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final body = reference.substring(_ref.length);
    try {
      TomTextTemplate.parse('@{$body}');
    } on TomTextTemplateException catch (e) {
      throw _failure(
        'malformed_directive',
        'the reference "$reference" does not parse: ${e.detail}',
        path,
        stem,
        chain,
      );
    }
    for (final alternative in _alternatives(body)) {
      final split = _splitStem(alternative);
      final targetStem = split.stem;
      if (targetStem != null && TomTextTemplate.hasMarkers(targetStem)) {
        throw _failure(
          'malformed_directive',
          'the reference "$reference" names its hierarchy with a marker; a '
              'hierarchy is loaded with the tree, so its name is literal',
          path,
          stem,
          chain,
        );
      }
      if (TomTextTemplate.hasMarkers(split.path)) continue;
      final key = _absolute(split.path, path, stem, chain);
      final tree = _treeOf(targetStem ?? stem).tree;
      if (!lookupObjectInTree(tree, key).found) {
        throw _failure(
          'missing_target',
          'the reference "$reference" names "$key"'
              '${targetStem == null ? '' : ' of the hierarchy "$targetStem"'}, '
              'which does not exist',
          path,
          stem,
          [...chain, if (chain.isEmpty) path, key],
        );
      }
    }
  }

  /// [value], found at [holder] of the hierarchy [stem], with its deferred
  /// references made independent of where it is copied to: a relative
  /// alternative (`.x`) becomes absolute, and one without a hierarchy names
  /// [stem].
  Object? _rebased(Object? value, String holder, String? stem) {
    switch (value) {
      case final String s
          when s.startsWith(_ref) && TomTextTemplate.hasMarkers(s):
        final alternatives = [
          for (final alternative in _alternatives(s.substring(_ref.length)))
            _rebasedAlternative(alternative, holder, stem),
        ];
        return '$_ref${alternatives.join(', ')}';
      case final Map<String, dynamic> map:
        return {
          for (final entry in map.entries)
            entry.key: _rebased(entry.value, _join(holder, entry.key), stem),
        };
      case final List<dynamic> list:
        return [
          for (var i = 0; i < list.length; i++)
            _rebased(list[i], '$holder[$i]', stem),
        ];
      default:
        return value;
    }
  }

  String _rebasedAlternative(String alternative, String holder, String? stem) {
    final split = _splitStem(alternative);
    var path = split.path;
    if (path.startsWith('.')) {
      final dots = path.length - path.replaceFirst(RegExp(r'^\.+'), '').length;
      final segments = holder.split('.');
      final base = segments
          .take(dots > segments.length ? 0 : segments.length - dots)
          .join('.');
      final rest = path.substring(dots);
      path = base.isEmpty ? rest : '$base.$rest';
    }
    final targetStem = split.stem ?? stem;
    return targetStem == null ? path : '$path@$targetStem';
  }

  // --- key directives -------------------------------------------------

  /// Applies the key directive [directiveKey] with [spec] to [out], the
  /// resolved map at [path] that holds it.
  void _directive(
    Map<String, dynamic> out,
    String directiveKey,
    Object? spec,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final match = _directiveKey.firstMatch(directiveKey)!;
    final name = match[1]!;
    final sourcePath = match[2]!;
    final sourceStem = match[3] == _thisTree ? stem : match[3];
    final at = _join(path, directiveKey);
    final options = _DirectiveOptions.parse(
      spec,
      (detail) => _failure(
        'malformed_directive',
        'the key directive "$directiveKey": $detail',
        at,
        stem,
        chain,
      ),
    );
    // Why: a directive key holds dots of its own (`b@common.buttons@.`), so
    // a relative path counts its levels from a placeholder segment in the
    // holding map, as a `...` key does.
    final key = _absolute(sourcePath, _join(path, _spreadSegment), stem, chain);
    if (!lookupObjectInTree(_treeOf(sourceStem).tree, key).found) {
      if (options.optional) {
        _removeKeys(out, options.remove);
        return;
      }
      throw _failure(
        'missing_target',
        'the key directive "$directiveKey" names "$key"'
            '${sourceStem == null ? '' : ' of the hierarchy "$sourceStem"'}, '
            'which does not exist',
        at,
        stem,
        [...chain, if (chain.isEmpty) at, key],
      );
    }
    var source = _reference(
      sourceStem == null ? key : '$key@$sourceStem',
      at,
      stem,
      chain,
    );
    final needsMap = options.mode != _DirectiveMode.takeAll || options.filters;
    if (needsMap && source is! Map<String, dynamic>) {
      throw _failure(
        'not_a_map',
        'the key directive "$directiveKey" (${options.mode.name}) needs a '
            'map at "$key", and finds a ${source.runtimeType}',
        at,
        stem,
        chain,
      );
    }
    if (source is Map<String, dynamic>) source = options.filter(source);
    switch (options.mode) {
      case _DirectiveMode.spread:
        for (final entry in (source as Map<String, dynamic>).entries) {
          out[entry.key] = out.containsKey(entry.key)
              ? options.combine(out[entry.key], entry.value, deep: false)
              : entry.value;
        }
      case _DirectiveMode.take:
        final map = source as Map<String, dynamic>;
        if (!map.containsKey(name)) {
          if (!options.optional) {
            throw _failure(
              'missing_target',
              'the key directive "$directiveKey" takes the entry "$name" of '
                  '"$key", which has none',
              at,
              stem,
              [...chain, if (chain.isEmpty) at, '$key.$name'],
            );
          }
        } else {
          out[name] = map[name];
        }
      case _DirectiveMode.takeAll:
        out[name] = source;
      case _DirectiveMode.merge:
        out[name] = out.containsKey(name)
            ? options.combine(out[name], source, deep: true)
            : source;
      case _DirectiveMode.deepSpread:
        for (final entry in (source as Map<String, dynamic>).entries) {
          out[entry.key] = out.containsKey(entry.key)
              ? options.combine(out[entry.key], entry.value, deep: true)
              : entry.value;
        }
    }
    _removeKeys(out, options.remove);
  }

  static void _removeKeys(Map<String, dynamic> out, List<String> keys) {
    for (final key in keys) {
      out.remove(key);
    }
  }

  /// The resolved value [spec] names, from the directive at [path].
  Object? _reference(
    String spec,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final at = spec.indexOf('@');
    final targetStem = at < 0 ? stem : spec.substring(at + 1).trim();
    final written = (at < 0 ? spec : spec.substring(0, at)).trim();
    final key = _absolute(written, path, stem, chain);
    final link = targetStem == null ? key : '$key@$targetStem';
    final from = stem == null ? path : '$path@$stem';
    final followed = [...chain, if (chain.isEmpty) from, link];
    if (chain.contains(link) || link == from) {
      throw _failure(
        'cycle',
        'the reference "$_ref$spec" leads back to itself',
        path,
        stem,
        followed,
      );
    }
    if (_done.containsKey(link)) return _copy(_done[link]);
    final target = _treeOf(targetStem);
    final found = lookupObjectInTree(target.tree, key);
    if (!found.found) {
      throw _failure(
        'missing_target',
        'the reference "$_ref$spec" names "$key"'
            '${targetStem == null ? '' : ' of the hierarchy "$targetStem"'}, '
            'which does not exist',
        path,
        stem,
        followed,
      );
    }
    final resolved = _rebased(
      _value(found.value, key, targetStem, followed),
      key,
      targetStem,
    );
    _done[link] = resolved;
    return _copy(resolved);
  }

  /// [written] as an absolute key: `.x` is a sibling of the key at [path],
  /// `..x` one level further up.
  String _absolute(
    String written,
    String path,
    String? stem,
    List<String> chain,
  ) {
    if (!written.startsWith('.')) return written;
    final dots =
        written.length - written.replaceFirst(RegExp(r'^\.+'), '').length;
    final segments = path.split('.');
    if (dots > segments.length) {
      throw _failure(
        'malformed_directive',
        'the reference "$_ref$written" leaves the tree: "$path" has only '
            '${segments.length} level(s)',
        path,
        stem,
        chain,
      );
    }
    final base = segments.take(segments.length - dots).join('.');
    final rest = written.substring(dots);
    return base.isEmpty ? rest : '$base.$rest';
  }

  TomResourceStructureException _failure(
    String kind,
    String detail,
    String path,
    String? stem,
    List<String> chain,
  ) {
    final origin = _treeOf(stem).origins[path];
    return TomResourceStructureException(
      kind,
      detail,
      resourceKey: stem == null ? path : '$path@$stem',
      file: origin?.file,
      source: origin?.source,
      chain: chain,
    );
  }

  static Object? _copy(Object? value) => switch (value) {
    final Map<String, dynamic> map => deepCopyJsonTree(map),
    final List<dynamic> list => [for (final item in list) _copy(item)],
    _ => value,
  };
}

/// The operations of a key directive.
enum _DirectiveMode { spread, take, takeAll, merge, deepSpread }

/// How a list meets a list in a spread or a merge.
enum _ListRule { replace, append, merge }

/// A key directive's value: its short form (`...`, `...!`, `@`, `=`, `<<`,
/// `<<!`, `..<<`) or its long form, a map.
class _DirectiveOptions {
  _DirectiveOptions({
    required this.mode,
    this.localWins = true,
    this.only,
    this.except = const [],
    this.rename = const {},
    this.lists = _ListRule.replace,
    this.optional = false,
    this.remove = const [],
  });

  final _DirectiveMode mode;
  final bool localWins;
  final List<String>? only;
  final List<String> except;
  final Map<String, String> rename;
  final _ListRule lists;
  final bool optional;
  final List<String> remove;

  /// Whether the source's keys are picked or renamed.
  bool get filters => only != null || except.isNotEmpty || rename.isNotEmpty;

  static const Map<String, (_DirectiveMode, bool)> _short = {
    '...': (_DirectiveMode.spread, true),
    '...!': (_DirectiveMode.spread, false),
    '@': (_DirectiveMode.take, true),
    '=': (_DirectiveMode.takeAll, true),
    '<<': (_DirectiveMode.merge, true),
    '<<!': (_DirectiveMode.merge, false),
    '..<<': (_DirectiveMode.deepSpread, true),
  };

  static const Set<String> _fields = {
    'mode',
    'wins',
    'only',
    'except',
    'rename',
    'lists',
    'optional',
    'remove',
  };

  /// Reads [spec]; [fail] builds the error for a value it cannot read.
  static _DirectiveOptions parse(
    Object? spec,
    TomResourceStructureException Function(String detail) fail,
  ) {
    if (spec is String) {
      final short = _short[spec.trim()];
      if (short == null) {
        throw fail(
          'unknown mode "$spec" (${_short.keys.join(', ')}, or a map with '
          '"mode")',
        );
      }
      return _DirectiveOptions(mode: short.$1, localWins: short.$2);
    }
    if (spec is! Map) {
      throw fail(
        'the value is a mode (${_short.keys.join(', ')}) or a map with '
        '"mode", not ${spec.runtimeType}',
      );
    }
    for (final field in spec.keys) {
      if (!_fields.contains(field)) {
        throw fail('unknown field "$field" (${_fields.join(', ')})');
      }
    }
    final modeName = spec['mode'];
    final mode = _DirectiveMode.values
        .where((m) => m.name == modeName)
        .firstOrNull;
    if (mode == null) {
      throw fail(
        modeName == null
            ? 'the map names no "mode" '
                  '(${_DirectiveMode.values.map((m) => m.name).join(', ')})'
            : 'unknown mode "$modeName" '
                  '(${_DirectiveMode.values.map((m) => m.name).join(', ')})',
      );
    }
    final wins = spec['wins'];
    if (wins != null) {
      if (mode == _DirectiveMode.take || mode == _DirectiveMode.takeAll) {
        throw fail(
          '"wins" applies to spread, merge and deepSpread, not to '
          '${mode.name}',
        );
      }
      if (wins != 'local' && wins != 'source') {
        throw fail('"wins" is local or source, not "$wins"');
      }
    }
    List<String> names(String field) {
      final value = spec[field];
      if (value == null) return const [];
      if (value is! List || value.any((e) => e is! String)) {
        throw fail('"$field" is a list of keys');
      }
      return List<String>.from(value);
    }

    final rename = spec['rename'];
    if (rename != null &&
        (rename is! Map || rename.values.any((v) => v is! String))) {
      throw fail('"rename" maps a key of the source to a key of this tree');
    }
    final lists = spec['lists'];
    final listRule = _ListRule.values
        .where((r) => r.name == (lists ?? 'replace'))
        .firstOrNull;
    if (listRule == null) {
      throw fail('"lists" is replace, append or merge, not "$lists"');
    }
    final optional = spec['optional'];
    if (optional != null && optional is! bool) {
      throw fail('"optional" is true or false');
    }
    return _DirectiveOptions(
      mode: mode,
      localWins: wins != 'source',
      only: spec.containsKey('only') ? names('only') : null,
      except: names('except'),
      rename: rename == null
          ? const {}
          : {
              for (final e in (rename as Map).entries)
                '${e.key}': e.value as String,
            },
      lists: listRule,
      optional: optional == true,
      remove: names('remove'),
    );
  }

  /// [source] with only the kept keys, renamed.
  Map<String, dynamic> filter(Map<String, dynamic> source) => {
    for (final entry in source.entries)
      if ((only == null || only!.contains(entry.key)) &&
          !except.contains(entry.key))
        rename[entry.key] ?? entry.key: entry.value,
  };

  /// What a key holds when [local] (this tree's value) meets [source]: the
  /// winner, maps merged when [deep], lists by [lists].
  Object? combine(Object? local, Object? source, {required bool deep}) {
    if (local is List && source is List) {
      return switch (lists) {
        _ListRule.replace => localWins ? local : source,
        _ListRule.append => [...local, ...source],
        _ListRule.merge => [
          ...local,
          for (final item in source)
            if (!local.contains(item)) item,
        ],
      };
    }
    if (deep &&
        local is Map<String, dynamic> &&
        source is Map<String, dynamic>) {
      final merged = <String, dynamic>{...local};
      for (final entry in source.entries) {
        merged[entry.key] = merged.containsKey(entry.key)
            ? combine(merged[entry.key], entry.value, deep: true)
            : entry.value;
      }
      return merged;
    }
    return localWins ? local : source;
  }
}
