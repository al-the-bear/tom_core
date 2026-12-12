/// UI authorization from an application's assembled authorization file.
///
/// An application's build assembles one `{app}_auth.json` from the
/// authorization declarations of every package it composes, each under the
/// scope the application mounts it with, together with the application's
/// policy. This library reads that file and answers, for a principal, the
/// [TomAuthState] of every UI path:
///
/// - [TomCatalogueAuthorization] — the parsed file: the **catalogue** (the
///   packages' declarations: which elements exist, their default grade and
///   their tags) and the **policy** (which grade each role gets, by path
///   pattern and by tag). [TomCatalogueAuthorization.resolve] applies the
///   resolution rules.
/// - [TomCatalogueAuthorizationAdapter] — the [TomAuthorizationAdapter] that
///   asks it for the current principal's roles on every resolve.
/// - [TomNarrowedAuthorizationAdapter] — two adapters combined so the
///   narrower answer wins ([TomCatalogueAuthorizationAdapter.narrowedBy]).
///
/// The file format and the rules are the workspace guideline
/// `ui_authorization.md` (sections 1, 5 and 7). In short:
///
/// ```json
/// {
///   "catalogue": {
///     "files": {
///       "actions": {
///         "renameAction": { "tags": ["edit"] },
///         "deleteAction": { "tags": ["destructive", "edit"] }
///       }
///     }
///   },
///   "policy": {
///     "global": { "paths": { "files.terminal.*": "none" } },
///     "roles": {
///       "viewer": { "fallback": "default", "tags": { "edit": "read" } },
///       "*": { "fallback": "closed" }
///     }
///   }
/// }
/// ```
///
/// This is presentation, not protection: a server enforces every operation
/// that matters on its own. A server may load the same file to keep the two
/// in agreement.
library;

import 'dart:convert';

import '../json/map_merge_and_process.dart';
import '../resources/tom_resource_context.dart';
import '../resources/tom_resource_hierarchy.dart';
import '../resources/tom_resource_source.dart';
import 'access_controls.dart';
import 'resource_role_authorization.dart';
import 'tom_authorization.dart';
import 'user_principal_aci.dart';

// =============================================================================
// Vocabulary
// =============================================================================

/// The tags a catalogue node and a role's tag rules may name.
///
/// The vocabulary is fixed so that one rule of an application (`edit: read`)
/// covers the same kind of element in every package it composes.
abstract final class TomAuthTags {
  /// Changes a document, a file or a setting.
  static const edit = 'edit';

  /// Deletes or overwrites data in a way that cannot simply be undone.
  static const destructive = 'destructive';

  /// Lets data leave the application: export, save as, copy out, share,
  /// print.
  static const export = 'export';

  /// Starts an external process or reaches the network.
  static const external = 'external';

  /// Shows or uses a secret: credentials, tokens, the secrets store.
  static const secret = 'secret';

  /// Configures the application itself or affects other users.
  static const admin = 'admin';

  /// Every tag of the vocabulary.
  static const Set<String> all = {
    edit,
    destructive,
    export,
    external,
    secret,
    admin,
  };
}

/// The type suffixes that make a path segment a screen **element** rather
/// than a section that only groups elements.
///
/// A segment is an element when it is a lowerCamelCase word followed by one
/// of [suffixes] (`saveButton`, `explorerView`): the names of the
/// internationalisation guideline's section 3, plus `Editor` for an editor
/// the application kit offers. An element **owns** the elements below it: a
/// view's buttons are never wider than the view.
abstract final class TomUiElementNames {
  /// The type suffixes, the longest of an overlapping pair first.
  static const List<String> suffixes = [
    'PickerDialog',
    'SearchField',
    'IconButton',
    'EmptyState',
    'MenuItem',
    'Checkbox',
    'Progress',
    'Tooltip',
    'Message',
    'Section',
    'Button',
    'Option',
    'Switch',
    'Slider',
    'Dialog',
    'Banner',
    'Action',
    'Editor',
    'Select',
    'Drawer',
    'Field',
    'Radio',
    'Badge',
    'Image',
    'Panel',
    'About',
    'Text',
    'Tile',
    'Chip',
    'Icon',
    'View',
    'Page',
    'Fab',
    'Tab',
    'Bar',
  ];

  static final RegExp _word = RegExp(r'^[a-z][a-zA-Z0-9]*$');

  /// Whether [segment] names an element.
  static bool isElement(String segment) {
    for (final suffix in suffixes) {
      if (segment.length <= suffix.length || !segment.endsWith(suffix)) {
        continue;
      }
      return _word.hasMatch(
        segment.substring(0, segment.length - suffix.length),
      );
    }
    return false;
  }
}

/// Parses a grade as the authorization file writes it: `full`, `read`,
/// `disabled` or `none`; null for anything else.
TomAuthState? tomAuthStateFromName(Object? name) {
  for (final state in TomAuthState.values) {
    if (state.name == name) return state;
  }
  return null;
}

/// A grade as the file writes it: a grade name, or a deferred reference
/// (`"@ref:grades.#{tenant}, grades.default"`) read at each resolve with
/// the current context; null when the reference finds nothing.
typedef _GradeOf = TomAuthState? Function();

/// Reads the grades of one authorization file; [tree] is the file, whose
/// deferred references are resolved in it.
class _GradeReader {
  _GradeReader(this.tree, this.hierarchies);
  final Map<String, dynamic> tree;

  /// The named hierarchies loaded with the file, by stem, when it was read
  /// as a hierarchy; null for a file read alone.
  final Object? Function(String key, String stem)? hierarchies;

  /// The grade [json] at [at] gives: fixed, or a deferred reference read at
  /// each call. Throws for a value that is neither.
  _GradeOf read(Object? json, String at) {
    if (TomDeferredReference.isDeferred(json)) {
      final reference = json as String;
      return () {
        final value = TomDeferredReference.resolve(
          reference,
          key: at,
          lookup: (key, stem) => stem == null
              ? lookupObjectInTree(tree, key).value
              : hierarchies?.call(key, stem),
        );
        if (value == null) return null;
        final grade = tomAuthStateFromName(value);
        if (grade == null) {
          throw TomCatalogueAuthorizationException(
            at,
            'the reference ${jsonEncode(reference)} reads '
            '${jsonEncode(value)}, which is no grade (full, read, disabled '
            'or none)',
          );
        }
        return grade;
      };
    }
    final grade = tomAuthStateFromName(json);
    if (grade == null) {
      throw TomCatalogueAuthorizationException(
        at,
        'unknown grade ${jsonEncode(json)} (full, read, disabled or none)',
      );
    }
    return () => grade;
  }
}

// =============================================================================
// Errors
// =============================================================================

/// A malformed authorization file: [path] names the place in the file
/// (`catalogue.files.actions.renameAction.tags[1]`), [message] what is wrong
/// there.
class TomCatalogueAuthorizationException implements Exception {
  /// Creates the error for [path].
  const TomCatalogueAuthorizationException(this.path, this.message);

  /// Where in the file: the keys from the top, dot-separated, list positions
  /// in brackets.
  final String path;

  /// What is wrong there.
  final String message;

  @override
  String toString() => 'TomCatalogueAuthorizationException at $path: $message';
}

// =============================================================================
// Catalogue
// =============================================================================

/// One node of the catalogue: a section or an element, with the grade its
/// package suggests and its tags, as declared (nothing inherited).
class TomAuthCatalogueNode {
  /// Creates a node.
  TomAuthCatalogueNode({
    required this.name,
    TomAuthState? defaultGrade,
    Set<String> tags = const {},
    Map<String, TomAuthCatalogueNode> children = const {},
  }) : _defaultGrade = (defaultGrade == null ? null : () => defaultGrade),
       tags = Set.unmodifiable(tags),
       children = Map.unmodifiable(children);

  TomAuthCatalogueNode._read({
    required this.name,
    required _GradeOf? defaultGrade,
    required Set<String> tags,
    required Map<String, TomAuthCatalogueNode> children,
  }) : _defaultGrade = defaultGrade,
       tags = Set.unmodifiable(tags),
       children = Map.unmodifiable(children);

  /// The node's segment (the root's is empty).
  final String name;

  final _GradeOf? _defaultGrade;

  /// The node's own `default`, or null when it takes its ancestor's. A
  /// `default` written as a deferred reference is read now, with the
  /// current context; one that finds nothing is no `default`.
  TomAuthState? get defaultGrade => _defaultGrade?.call();

  /// Whether the node writes a `default` (fixed or a reference).
  bool get hasDefault => _defaultGrade != null;

  /// The node's own `tags` (its ancestors' are added when resolving).
  final Set<String> tags;

  /// The child nodes, by segment.
  final Map<String, TomAuthCatalogueNode> children;

  /// Whether this node is an element ([TomUiElementNames.isElement]).
  bool get isElement => TomUiElementNames.isElement(name);

  static TomAuthCatalogueNode _parse(
    String name,
    Object? json,
    String at,
    _GradeReader grades,
  ) {
    if (json is! Map) {
      throw TomCatalogueAuthorizationException(at, 'a node must be an object');
    }
    _GradeOf? defaultGrade;
    var tags = <String>{};
    final children = <String, TomAuthCatalogueNode>{};
    for (final entry in json.entries) {
      final key = entry.key;
      if (key is! String) {
        throw TomCatalogueAuthorizationException(at, 'a key must be a string');
      }
      final here = '$at.$key';
      switch (key) {
        case 'default':
          defaultGrade = grades.read(entry.value, here);
        case 'tags':
          tags = _parseTags(entry.value, here);
        default:
          _checkSegment(key, here);
          children[key] = _parse(key, entry.value, here, grades);
      }
    }
    return TomAuthCatalogueNode._read(
      name: name,
      defaultGrade: defaultGrade,
      tags: tags,
      children: children,
    );
  }

  static Set<String> _parseTags(Object? json, String at) {
    if (json is! List) {
      throw TomCatalogueAuthorizationException(at, 'tags must be a list');
    }
    final tags = <String>{};
    for (var i = 0; i < json.length; i++) {
      final tag = json[i];
      if (tag is! String || !TomAuthTags.all.contains(tag)) {
        throw TomCatalogueAuthorizationException(
          '$at[$i]',
          'unknown tag ${jsonEncode(tag)} (${TomAuthTags.all.join(', ')})',
        );
      }
      tags.add(tag);
    }
    return tags;
  }

  static void _checkSegment(String segment, String at) {
    if (segment.isEmpty || segment.contains('.') || segment.contains('*')) {
      throw TomCatalogueAuthorizationException(
        at,
        'a node name must be non-empty and hold no "." or "*"',
      );
    }
  }
}

// =============================================================================
// Policy
// =============================================================================

/// What a role grants an element no path or tag rule of the role names.
enum TomAuthFallback {
  /// The package default: the nearest `default` declared on the element or
  /// an ancestor, `full` when there is none or the path is not declared.
  packageDefault('default'),

  /// [TomAuthState.none].
  closed('closed');

  const TomAuthFallback(this.jsonName);

  /// How the authorization file writes it.
  final String jsonName;
}

/// A path rule's pattern: an exact path, `prefix.*` (that node and every
/// node below it) or `*` (every path), as in [TomResourceKeyProtection].
class TomAuthPathPattern {
  TomAuthPathPattern._(this.pattern, this.prefix, {required this.isExact});

  /// Parses [pattern]; [at] names it in an error.
  factory TomAuthPathPattern.parse(String pattern, String at) {
    if (pattern == '*')
      return TomAuthPathPattern._(pattern, '', isExact: false);
    final wildcard = pattern.endsWith('.*');
    final prefix = wildcard
        ? pattern.substring(0, pattern.length - 2)
        : pattern;
    final segments = prefix.split('.');
    if (prefix.isEmpty ||
        segments.any((segment) => segment.isEmpty || segment.contains('*'))) {
      throw TomCatalogueAuthorizationException(
        at,
        'invalid pattern ${jsonEncode(pattern)} '
        '(an exact path, "prefix.*" or "*")',
      );
    }
    return TomAuthPathPattern._(pattern, prefix, isExact: !wildcard);
  }

  /// The pattern as written.
  final String pattern;

  /// The path it names, without `.*`; empty for `*`.
  final String prefix;

  /// Whether it names one path only.
  final bool isExact;

  /// How specific a matching pattern is: the segments of its prefix (`*`
  /// has none). Only compared between wildcard patterns.
  int get specificity => prefix.isEmpty ? 0 : prefix.split('.').length;

  /// Whether it matches [path].
  bool matches(String path) {
    if (isExact) return path == prefix;
    if (prefix.isEmpty) return true;
    return path == prefix || path.startsWith('$prefix.');
  }

  @override
  String toString() => pattern;
}

/// One path rule: a pattern and the grade it gives.
class TomAuthPathRule {
  /// Creates the rule.
  TomAuthPathRule(this.pattern, TomAuthState grade) : _grade = (() => grade);

  TomAuthPathRule._read(this.pattern, this._grade);

  /// The paths it applies to.
  final TomAuthPathPattern pattern;

  final _GradeOf _grade;

  /// The grade it gives them. A grade written as a deferred reference is
  /// read now, with the current context; null when it finds nothing, and the
  /// rule then does not apply.
  TomAuthState? get grade => _grade();
}

/// What one role grants.
class TomAuthRolePolicy {
  /// Creates the role's policy.
  TomAuthRolePolicy({
    required this.fallback,
    List<TomAuthPathRule> paths = const [],
    Map<String, TomAuthState> tags = const {},
  }) : paths = List.unmodifiable(paths),
       _tags = {for (final e in tags.entries) e.key: () => e.value};

  TomAuthRolePolicy._read({
    required this.fallback,
    required List<TomAuthPathRule> paths,
    required Map<String, _GradeOf> tags,
  }) : paths = List.unmodifiable(paths),
       _tags = Map.unmodifiable(tags);

  /// What an element no rule names gets.
  final TomAuthFallback fallback;

  /// The path rules, in file order.
  final List<TomAuthPathRule> paths;

  final Map<String, _GradeOf> _tags;

  /// The tag rules: tag → grade, a grade written as a deferred reference
  /// read now (left out when it finds nothing).
  Map<String, TomAuthState> get tags => {
    for (final entry in _tags.entries)
      if (entry.value() case final TomAuthState grade) entry.key: grade,
  };

  /// The grade of [tag], or null.
  TomAuthState? tagGrade(String tag) => _tags[tag]?.call();
}

/// The application's policy: the `global` caps and the roles.
class TomAuthPolicy {
  /// Creates the policy.
  TomAuthPolicy({
    List<TomAuthPathRule> globalPaths = const [],
    Map<String, TomAuthRolePolicy> roles = const {},
  }) : globalPaths = List.unmodifiable(globalPaths),
       roles = Map.unmodifiable(roles);

  /// The role of a principal holding none of the roles the policy lists.
  static const anyRole = '*';

  /// The `global` path rules: each is the most a matching path can have,
  /// whatever the roles.
  final List<TomAuthPathRule> globalPaths;

  /// The roles, by name; [anyRole] among them when the policy has it.
  final Map<String, TomAuthRolePolicy> roles;

  static TomAuthPolicy _parse(Object? json, String at, _GradeReader grades) {
    final map = _object(json, at);
    var globalPaths = <TomAuthPathRule>[];
    final roles = <String, TomAuthRolePolicy>{};
    for (final entry in map.entries) {
      final here = '$at.${entry.key}';
      switch (entry.key) {
        case 'global':
          final global = _object(entry.value, here);
          for (final key in global.keys) {
            if (key != 'paths') {
              throw TomCatalogueAuthorizationException(
                '$here.$key',
                'global holds only "paths"',
              );
            }
          }
          globalPaths = _parsePaths(global['paths'], '$here.paths', grades);
        case 'roles':
          final roleMap = _object(entry.value, here);
          for (final role in roleMap.entries) {
            if (role.key.isEmpty) {
              throw TomCatalogueAuthorizationException(
                here,
                'a role name must not be empty',
              );
            }
            roles[role.key] = _parseRole(
              role.value,
              '$here.${role.key}',
              grades,
            );
          }
        default:
          throw TomCatalogueAuthorizationException(
            here,
            'unknown key (global, roles)',
          );
      }
    }
    return TomAuthPolicy(globalPaths: globalPaths, roles: roles);
  }

  static TomAuthRolePolicy _parseRole(
    Object? json,
    String at,
    _GradeReader grades,
  ) {
    final map = _object(json, at);
    TomAuthFallback? fallback;
    var paths = <TomAuthPathRule>[];
    final tags = <String, _GradeOf>{};
    for (final entry in map.entries) {
      final here = '$at.${entry.key}';
      switch (entry.key) {
        case 'fallback':
          for (final value in TomAuthFallback.values) {
            if (value.jsonName == entry.value) fallback = value;
          }
          if (fallback == null) {
            throw TomCatalogueAuthorizationException(
              here,
              'unknown fallback ${jsonEncode(entry.value)} (default, closed)',
            );
          }
        case 'paths':
          paths = _parsePaths(entry.value, here, grades);
        case 'tags':
          for (final tag in _object(entry.value, here).entries) {
            final tagAt = '$here.${tag.key}';
            if (!TomAuthTags.all.contains(tag.key)) {
              throw TomCatalogueAuthorizationException(
                tagAt,
                'unknown tag (${TomAuthTags.all.join(', ')})',
              );
            }
            tags[tag.key] = grades.read(tag.value, tagAt);
          }
        default:
          throw TomCatalogueAuthorizationException(
            here,
            'unknown key (fallback, paths, tags)',
          );
      }
    }
    if (fallback == null) {
      throw TomCatalogueAuthorizationException(
        at,
        'a role must state its fallback (default or closed)',
      );
    }
    return TomAuthRolePolicy._read(
      fallback: fallback,
      paths: paths,
      tags: tags,
    );
  }

  static List<TomAuthPathRule> _parsePaths(
    Object? json,
    String at,
    _GradeReader grades,
  ) {
    if (json == null) return const [];
    return [
      for (final entry in _object(json, at).entries)
        TomAuthPathRule._read(
          TomAuthPathPattern.parse(entry.key, '$at.${entry.key}'),
          grades.read(entry.value, '$at.${entry.key}'),
        ),
    ];
  }

  static Map<String, Object?> _object(Object? json, String at) {
    if (json is! Map) {
      throw TomCatalogueAuthorizationException(at, 'must be an object');
    }
    final map = <String, Object?>{};
    for (final entry in json.entries) {
      final key = entry.key;
      if (key is! String) {
        throw TomCatalogueAuthorizationException(at, 'a key must be a string');
      }
      map[key] = entry.value;
    }
    return map;
  }
}

// =============================================================================
// TomCatalogueAuthorization — the file and its resolution rules
// =============================================================================

/// An application's assembled authorization file: the [catalogue] of every
/// protectable element and the application's [policy].
///
/// [resolve] answers a path's grade for a set of roles, by the rules of the
/// workspace guideline `ui_authorization.md` section 5:
///
/// 1. **Within one role** the most specific rule wins: an exact path rule,
///    then the longest matching `prefix.*` (with `*` the shortest), then the
///    tag rules of the element's tags (its own and its ancestors'; the
///    narrowest of those that match), then the role's fallback.
/// 2. **The owner narrows**: an element below another element (a view's
///    button) is never wider than its owner, resolved the same way.
/// 3. **Across roles** the widest grade wins.
/// 4. **`global`** then narrows: every global rule matching the path or one
///    of its owners is a ceiling.
///
/// A principal holding none of the roles the policy lists resolves as the
/// role `*`; when the policy has no `*`, as [TomAuthState.none]. Without a
/// policy every path gets its package default, narrowed by its owner.
class TomCatalogueAuthorization {
  /// Creates the authorization from its parts.
  TomCatalogueAuthorization({required this.catalogue, this.policy});

  /// Parses an assembled authorization file's JSON. Throws a
  /// [TomCatalogueAuthorizationException] naming the place of the first
  /// fault.
  ///
  /// A grade written as a deferred reference (`"@ref:grades.#{tenant},
  /// grades.default@shared"`) is read at each resolve with the current
  /// context: in [json], or through [hierarchies] in a named hierarchy
  /// loaded with the file ([loadHierarchy] passes them).
  factory TomCatalogueAuthorization.fromJson(
    Map<String, dynamic> json, {
    Object? Function(String key, String stem)? hierarchies,
  }) {
    for (final key in json.keys) {
      if (key != 'catalogue' && key != 'policy') {
        throw TomCatalogueAuthorizationException(
          key,
          'unknown key (catalogue, policy)',
        );
      }
    }
    final grades = _GradeReader(json, hierarchies);
    final catalogue = TomAuthCatalogueNode._parse(
      '',
      json['catalogue'] ?? const <String, Object?>{},
      'catalogue',
      grades,
    );
    if (catalogue.hasDefault || catalogue.tags.isNotEmpty) {
      throw const TomCatalogueAuthorizationException(
        'catalogue',
        'the root holds scopes only, no default or tags',
      );
    }
    final policyJson = json['policy'];
    return TomCatalogueAuthorization(
      catalogue: catalogue,
      policy: policyJson == null
          ? null
          : TomAuthPolicy._parse(policyJson, 'policy', grades),
    );
  }

  /// Reads and parses the file at [path] with [read], the target's own
  /// asynchronous read: `rootBundle.loadString` for a Flutter asset,
  /// `(path) => File(path).readAsString()` on a server. This package has no
  /// Flutter dependency, so the application supplies it.
  static Future<TomCatalogueAuthorization> load(
    String path,
    Future<String> Function(String path) read,
  ) async {
    final text = await read(path);
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException catch (e) {
      throw TomCatalogueAuthorizationException(path, 'not JSON: ${e.message}');
    }
    if (json is! Map<String, dynamic>) {
      throw TomCatalogueAuthorizationException(path, 'must be a JSON object');
    }
    try {
      return TomCatalogueAuthorization.fromJson(json);
    } on TomCatalogueAuthorizationException catch (e) {
      throw TomCatalogueAuthorizationException('$path: ${e.path}', e.message);
    }
  }

  /// Reads the authorization file from the [stems] of [source], merged as
  /// a resource hierarchy without a locale chain: a later stem wins, and
  /// `@ref:`, `@tree:`, the `...` spread, `@remove` and the context stems of
  /// [context] (default: the current one) apply, as they do for texts. A
  /// package's `<package>_auth.json` can thus be followed by the
  /// application's `{app}_auth.json`, and a dealer's `{app}_auth@4711.json`
  /// after both.
  ///
  /// Throws a `TomResourceStructureException` for a directive that cannot
  /// be resolved, and a [TomCatalogueAuthorizationException] naming the
  /// stems for a file that is no authorization file.
  static Future<TomCatalogueAuthorization> loadHierarchy(
    List<String> stems, {
    required TomResourceSource source,
    TomResourceContext? context,
  }) async {
    final tree = await TomResourceHierarchy(
      stems,
      source: source,
      localized: false,
    ).load(context: context);
    try {
      return TomCatalogueAuthorization.fromJson(
        tree.values,
        hierarchies: (key, stem) => tree.valueAt(key, stem: stem),
      );
    } on TomCatalogueAuthorizationException catch (e) {
      throw TomCatalogueAuthorizationException(
        '${stems.join(' + ')}: ${e.path}',
        e.message,
      );
    }
  }

  /// The catalogue's root: its children are the application's top scopes.
  final TomAuthCatalogueNode catalogue;

  /// The application's policy, or null when it has none.
  final TomAuthPolicy? policy;

  /// Whether the catalogue declares [path] (as an element or a section).
  bool declares(String path) => _walk(path).length == _segments(path).length;

  /// The path of every element the catalogue declares, depth first.
  List<String> get elementPaths {
    final paths = <String>[];
    void visit(TomAuthCatalogueNode node, String prefix) {
      for (final child in node.children.values) {
        final path = prefix.isEmpty ? child.name : '$prefix.${child.name}';
        if (child.isElement) paths.add(path);
        visit(child, path);
      }
    }

    visit(catalogue, '');
    return paths;
  }

  /// The grade the packages suggest for [path]: the nearest `default` on it
  /// or an ancestor; [TomAuthState.full] when there is none, or when [path]
  /// is not declared.
  TomAuthState packageDefault(String path) {
    final nodes = _walk(path);
    if (nodes.length != _segments(path).length) return TomAuthState.full;
    for (final node in nodes.reversed) {
      if (node.defaultGrade case final TomAuthState grade) return grade;
    }
    return TomAuthState.full;
  }

  /// The tags of [path]: its own and those of every declared ancestor.
  Set<String> tagsOf(String path) => {
    for (final node in _walk(path)) ...node.tags,
  };

  /// The nearest element above [path] (its owner), or null.
  static String? ownerOf(String path) {
    final segments = _segments(path);
    for (var i = segments.length - 2; i >= 0; i--) {
      if (TomUiElementNames.isElement(segments[i])) {
        return segments.sublist(0, i + 1).join('.');
      }
    }
    return null;
  }

  /// The grade of [path] for a principal holding [roles] (section 5 of the
  /// guideline; see the class comment).
  TomAuthState resolve(String path, Iterable<String> roles) {
    final policy = this.policy;
    if (policy == null) return _withoutPolicy(path);
    final listed = [
      for (final role in roles)
        if (role != TomAuthPolicy.anyRole && policy.roles.containsKey(role))
          policy.roles[role]!,
    ];
    if (listed.isEmpty) {
      final any = policy.roles[TomAuthPolicy.anyRole];
      if (any == null) return TomAuthState.none;
      listed.add(any);
    }
    var grade = TomAuthState.none;
    for (final role in listed) {
      grade = grade.widen(_roleGrade(role, path));
    }
    return grade.narrow(_globalCeiling(policy, path));
  }

  TomAuthState _withoutPolicy(String path) {
    final grade = packageDefault(path);
    final owner = ownerOf(path);
    return owner == null ? grade : grade.narrow(_withoutPolicy(owner));
  }

  TomAuthState _roleGrade(TomAuthRolePolicy role, String path) {
    final grade = _ruleGrade(role, path);
    final owner = ownerOf(path);
    return owner == null ? grade : grade.narrow(_roleGrade(role, owner));
  }

  TomAuthState _ruleGrade(TomAuthRolePolicy role, String path) {
    TomAuthPathRule? best;
    TomAuthState? bestGrade;
    for (final rule in role.paths) {
      if (!rule.pattern.matches(path)) continue;
      final grade = rule.grade;
      if (grade == null) continue;
      if (rule.pattern.isExact) return grade;
      if (best == null || rule.pattern.specificity > best.pattern.specificity) {
        best = rule;
        bestGrade = grade;
      }
    }
    if (bestGrade != null) return bestGrade;
    TomAuthState? byTag;
    for (final tag in tagsOf(path)) {
      final grade = role.tagGrade(tag);
      if (grade != null) byTag = byTag == null ? grade : byTag.narrow(grade);
    }
    if (byTag != null) return byTag;
    return switch (role.fallback) {
      TomAuthFallback.packageDefault => packageDefault(path),
      TomAuthFallback.closed => TomAuthState.none,
    };
  }

  TomAuthState _globalCeiling(TomAuthPolicy policy, String path) {
    var ceiling = TomAuthState.full;
    for (final rule in policy.globalPaths) {
      if (!rule.pattern.matches(path)) continue;
      if (rule.grade case final TomAuthState grade) {
        ceiling = ceiling.narrow(grade);
      }
    }
    final owner = ownerOf(path);
    return owner == null
        ? ceiling
        : ceiling.narrow(_globalCeiling(policy, owner));
  }

  /// The declared nodes along [path], from its first segment, stopping at
  /// the first segment the catalogue does not declare.
  List<TomAuthCatalogueNode> _walk(String path) {
    final nodes = <TomAuthCatalogueNode>[];
    var node = catalogue;
    for (final segment in _segments(path)) {
      final child = node.children[segment];
      if (child == null) break;
      nodes.add(child);
      node = child;
    }
    return nodes;
  }

  static List<String> _segments(String path) =>
      path.isEmpty ? const [] : path.split('.');
}

// =============================================================================
// Adapters
// =============================================================================

/// The [TomAuthorizationAdapter] over an application's
/// [TomCatalogueAuthorization]: it resolves every path for the roles
/// (`aci.roles`) of the principal [principal] answers, read on every resolve,
/// so a sign-in or sign-out needs no new adapter — only
/// [TomAuthorization.refresh] so that the UI asks again.
///
/// ```dart
/// final auth = await TomCatalogueAuthorization.load(
///   'assets/resources/forge_app_auth.json',
///   rootBundle.loadString,
/// );
/// TomAuthorization.adapter = TomCatalogueAuthorizationAdapter(
///   auth,
///   principal: () => session.principal,
/// );
/// ```
class TomCatalogueAuthorizationAdapter implements TomAuthorizationAdapter {
  /// Creates the adapter. [principal] answers the signed-in principal, or
  /// null when nobody is signed in (who then resolves as the role `*`).
  TomCatalogueAuthorizationAdapter(
    this.authorization, {
    required TomPrincipal? Function() principal,
  }) : _principal = principal;

  /// The application's authorization file.
  final TomCatalogueAuthorization authorization;

  final TomPrincipal? Function() _principal;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) => authorization.resolve(
    resourceKeyPath,
    _principal()?.aci.roles ?? const <String>[],
  );

  /// This adapter combined with [other]: the narrower of the two answers
  /// wins. [appliesTo] limits [other] to the paths it is asked about; give it
  /// for an adapter that is closed outside its own keys, such as
  /// [TomResourceRoleAdapter], which answers `none` for every UI path it was
  /// not granted.
  TomNarrowedAuthorizationAdapter narrowedBy(
    TomAuthorizationAdapter other, {
    bool Function(String path)? appliesTo,
  }) => TomNarrowedAuthorizationAdapter(this, other, appliesTo: appliesTo);
}

/// Two adapters combined: [primary]'s answer, narrowed by [narrowing]'s for
/// every path [appliesTo] accepts (every path when it is null).
class TomNarrowedAuthorizationAdapter implements TomAuthorizationAdapter {
  /// Combines [primary] and [narrowing].
  const TomNarrowedAuthorizationAdapter(
    this.primary,
    this.narrowing, {
    this.appliesTo,
  });

  /// The adapter whose answer is narrowed.
  final TomAuthorizationAdapter primary;

  /// The adapter that narrows it.
  final TomAuthorizationAdapter narrowing;

  /// The paths [narrowing] is asked about; null for every path.
  final bool Function(String path)? appliesTo;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) {
    final grade = primary.resolveAuth(resourceKeyPath);
    final applies = appliesTo?.call(resourceKeyPath) ?? true;
    if (!applies) return grade;
    return grade.narrow(narrowing.resolveAuth(resourceKeyPath));
  }

  /// This combination narrowed further by [other].
  TomNarrowedAuthorizationAdapter narrowedBy(
    TomAuthorizationAdapter other, {
    bool Function(String path)? appliesTo,
  }) => TomNarrowedAuthorizationAdapter(this, other, appliesTo: appliesTo);
}
