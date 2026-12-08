/// Utilities for merging and processing nested JSON map structures.
///
/// This module provides functions for:
/// - **Deep merging** of nested `Map<String, dynamic>` structures
/// - **Tree traversal** with custom processing callbacks
/// - **Path-based access** to nested map values
///
/// These utilities are particularly useful for configuration management,
/// where base configurations need to be merged with environment-specific
/// overrides while preserving nested structure.
///
/// ## What counts as a subtree
/// Every function here that walks a tree treats **any map whose keys are all
/// `String`** as a subtree, whatever its reified type: `Map<dynamic, dynamic>`,
/// `Map<String, String>` and `Map<String, dynamic>` are descended into alike.
/// The reified type is not under the caller's control as often as it looks —
/// `jsonDecode` always yields `Map<String, dynamic>`, but `TomYaml`, a
/// hand-written literal and anything round-tripped through an untyped container
/// do not. Testing for a reified `Map<String, dynamic>` would skip all of
/// those silently, so the test here is on the keys.
///
/// A map with a non-`String` key is *not* a subtree: it cannot be a JSON object
/// and every callback here takes a `String key`, so it is skipped whole rather
/// than walked halfway. The in-place traversals still edit in place — the
/// string-keyed view they walk writes through to the caller's map.
///
/// ## Cycles
/// A JSON document is a tree, but the Dart maps and lists these functions are
/// handed are a general object graph: nothing stops a value from referring back
/// to one of its own ancestors. Every function here that walks a tree therefore
/// keeps the containers on its current path and recognises such a reference
/// instead of following it, because following it recurses until the stack is
/// exhausted — and a `StackOverflowError` is an `Error` rather than an
/// `Exception`, so no documented handling catches it.
///
/// The walkers raise [TomJsonCycleException]. [makeCleanJsonMap] does not: it
/// exists to make a value safe to encode or log, so a back-reference is
/// *dropped* there like any other value with no JSON form.
///
/// A container that appears twice at *different* places is not a cycle. That is
/// a directed acyclic graph, it encodes and copies perfectly well, and only a
/// container that encloses itself is refused.
///
/// ## Example: Merging configurations
/// ```dart
/// final base = {'database': {'host': 'localhost', 'port': 5432}};
/// final override = {'database': {'host': 'production.db.com'}};
/// mergeMapsOneSided(base, override);
/// // base is now {'database': {'host': 'production.db.com', 'port': 5432}}
/// ```
library;

// =============================================================================
// Imports
// =============================================================================

import 'package:tom_basics/tom_basics.dart';

import '../little_things/exception_base.dart';
import 'json_serializable.dart';

// =============================================================================
// Exceptions
// =============================================================================

/// Raised when a dot-separated path cannot be resolved against a tree.
///
/// Both [getObjectFromTree] and [getPathFromTree] raise it, and only for a path
/// that does not lead anywhere. A terminal key that is *present and holds null*
/// is a value, not a failure, and is returned — that distinction is the reason
/// this is an exception rather than a `null` return.
///
/// Error keys, each naming a condition a running system can meet:
///
/// - `json.path.missing_key` — no key of that name at that position. The
///   `parameters` carry `path`, `key` and `position`.
/// - `json.path.not_a_subtree` — a segment before the last holds a scalar or
///   `null`, so there is nothing to descend into. The `parameters` carry
///   `path`, `key`, `position` and `holds`.
class TomJsonPathException extends TomException {
  /// Creates a path-resolution failure.
  TomJsonPathException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
    super.requestUuid,
    super.uuid,
  });
}

/// Raised when a tree walk meets a value that refers back to one of its own
/// ancestors.
///
/// Raised by [deepCopyJsonTree], [mergeMapsOneSided], [traverseAndProcess],
/// [traverseAndCreate] and [substituteEnvVars] — every function
/// here that descends into a tree, except [makeCleanJsonMap], which drops the
/// back-reference rather than raising because it exists to produce something
/// encodable.
///
/// Distinct from [TomJsonPathException] because it says something about the
/// *input document* rather than about a path in it: whatever the caller passed is a graph, not a tree, and no
/// walk of it can terminate. A caller that wants to tolerate that will want to
/// catch exactly this and nothing else.
///
/// Error key:
///
/// - `json.tree.cycle` — a container on the current path was reached again.
///   The `parameters` carry `path` (the dotted path to the offending value,
///   with list indices as `[i]`) and `segment` (its last step).
class TomJsonCycleException extends TomException {
  /// Creates a cycle failure.
  TomJsonCycleException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.stack,
    super.rootException,
    super.autoLog,
    super.requestUuid,
    super.uuid,
  });
}

// =============================================================================
// Private Helpers
// =============================================================================

/// A `Map<String, dynamic>` view of [value], or `null` if it is not a map this
/// module can walk.
///
/// Testing a child with `is Map<String, dynamic>` directly would be a
/// *reified* test: a `Map<dynamic, dynamic>` fails it, and would be walked
/// past without an error or a log line, leaving its contents silently
/// untransformed. `jsonDecode` never produces such a map, so the common path
/// would look correct, but `TomYaml.loadYamlFile`, hand-built maps and
/// anything round-tripped through an untyped container all do — which is why
/// the check is on the keys rather than the reified type.
///
/// The returned view **writes through** to [value], which is what lets the
/// in-place traversals keep their contract: a caller holding the original map
/// sees the edits. Callers that need to store the result in a tree should
/// prefer a real copy, because a `cast` view revalidates on every write.
///
/// A map with a non-String key returns `null` and is skipped. It cannot be a
/// JSON object, and every callback here takes a `String key`, so there is
/// nothing meaningful to hand them; walking it halfway would be worse than not
/// walking it. The scan that establishes this is O(keys), paid only for a map
/// that is not already `Map<String, dynamic>`.
Map<String, dynamic>? _asStringKeyedMap(Object? value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is! Map) {
    return null;
  }
  for (final Object? key in value.keys) {
    if (key is! String) {
      return null;
    }
  }
  return value.cast<String, dynamic>();
}

/// The chain of containers the current walk has descended through, so a value
/// that refers back to one of its own ancestors can be recognised rather than
/// followed forever.
///
/// Membership is by **identity**, and covers only the current path rather than
/// every container already visited. A document may legitimately hold the same
/// subtree at two places — that is a directed acyclic graph, it copies and
/// encodes perfectly well, and an all-visited set would refuse it. Only a
/// container that is its own ancestor closes a cycle.
///
/// Guard on the value a container was *reached through*, never on a view of it:
/// [_asStringKeyedMap] returns a fresh `cast` wrapper on every call for a map
/// that is not already `Map<String, dynamic>`, so a view is a different object
/// each time and could never be recognised as its own ancestor.
class _AncestorPath {
  final Set<Object> _onPath = Set<Object>.identity();
  final List<String> _segments = <String>[];

  /// Whether [container] already encloses the position being walked.
  ///
  /// For callers that answer a cycle with something other than an exception;
  /// [enter] makes the same test and raises.
  bool holds(Object container) => _onPath.contains(container);

  /// Descends into [container], reached through [segment].
  ///
  /// Raises [TomJsonCycleException] when [container] is already on the path.
  void enter(Object container, String segment) {
    if (_onPath.contains(container)) {
      final String where = _pathTo(segment);
      throw TomJsonCycleException(
        "json.tree.cycle",
        "The value at $where refers back to a container that already encloses "
            "it, so this tree cannot be walked to an end.",
        parameters: <String, Object?>{"path": where, "segment": segment},
      );
    }
    _onPath.add(container);
    _segments.add(segment);
  }

  /// Leaves [container], undoing the matching [enter].
  void leave(Object container) {
    _onPath.remove(container);
    _segments.removeLast();
  }

  /// Runs [body] with [container] on the path.
  ///
  /// No `finally`: the only way out other than returning is the cycle
  /// exception, which abandons the whole walk, so there is no half-unwound
  /// path left for anyone to observe.
  void descend(Object container, String segment, void Function() body) {
    enter(container, segment);
    body();
    leave(container);
  }

  /// The dotted path from the root down to [segment].
  ///
  /// List indices are written `[i]` and joined without a separating dot, so
  /// `servers[0].host` reads the way a caller would write it.
  String _pathTo(String segment) {
    final StringBuffer buffer = StringBuffer();
    for (final String part in <String>[..._segments, segment]) {
      if (buffer.isNotEmpty && !part.startsWith('[')) {
        buffer.write('.');
      }
      buffer.write(part);
    }
    return buffer.toString();
  }
}

/// Merges [override] into [base] positionally and returns the merged list.
///
/// Each overlapping element pair is combined by the same rules
/// [mergeMapsOneSided] applies to a key/value pair, so "merged element-by-
/// element" means the same thing at every depth:
///
/// - two maps merge recursively;
/// - two lists merge positionally, through this function;
/// - a map or list override landing on a base element of another shape is a
///   structural mismatch: it is refused with an error and the base element
///   stays, exactly as a subtree override onto a scalar key does;
/// - anything else — every scalar — is replaced by the override element.
///
/// Base elements past the override's length are kept; override elements past
/// the base's length are appended. [name] only labels error messages.
///
/// The result is always a fresh `List<dynamic>` rather than [base] mutated in
/// place. [base] may be reified narrowly — a literal like
/// `[<String, Object>{'a': 1}]` is a `List<Map<String, Object>>` at runtime,
/// and writing a scalar override element into it would throw — so a list that
/// accepts every element type has to be allocated for the result.
List<dynamic> _mergeListsOneSided(
  List<dynamic> base,
  List<dynamic> override,
  String name,
) {
  final List<dynamic> result = List<dynamic>.of(base);

  // Only the overlapping prefix has two elements to combine. Iterating to
  // base.length unconditionally would be a RangeError whenever the override
  // array is shorter.
  final int overlap = base.length < override.length
      ? base.length
      : override.length;
  for (int i = 0; i < overlap; i++) {
    final Object? baseElement = base[i];
    final Object? overrideElement = override[i];
    final Map<String, dynamic>? baseElementMap = _asStringKeyedMap(baseElement);
    if (baseElementMap != null && overrideElement is Map<String, dynamic>) {
      // Merge into a widened copy and write it back rather than mutating the
      // base element in place, exactly as the map branch of _mergeMapsOneSided
      // does: a narrowly reified element (`Map<String, String>`) passes the
      // test by covariance and then throws on the first entry of another type
      // the merge adds. Nothing observes the element identity — the result
      // list replaces the base list wholesale anyway.
      final Map<String, dynamic> merged = Map<String, dynamic>.of(
        baseElementMap,
      );
      _mergeMapsOneSided(merged, overrideElement);
      result[i] = merged;
    } else if (baseElement is List && overrideElement is List) {
      result[i] = _mergeListsOneSided(
        baseElement,
        overrideElement,
        '$name[$i]',
      );
    } else if (overrideElement is Map || overrideElement is List) {
      tomLog.error(
        "Attempt to merge a structured value into $name[$i] = $baseElement, "
        "which has another shape. Keeping the base element.",
      );
    } else {
      result[i] = overrideElement;
    }
  }

  if (override.length > base.length) {
    result.addAll(override.sublist(base.length));
  }
  return result;
}

// =============================================================================
// Map Merging
// =============================================================================

/// Returns a deep copy of [source] that shares no map or list with it.
///
/// Every nested map and list is rebuilt, so writing anywhere in the copy —
/// including deep inside it — cannot reach [source]. This is what
/// `Map<String, dynamic>.from` does *not* give you: that copies only the top
/// level, leaving every nested subtree shared, so an in-place merge into the
/// "copy" writes straight through into the original.
///
/// Use it to keep a document intact across a [mergeMapsOneSided], which
/// mutates its first argument:
///
/// ```dart
/// final merged = deepCopyJsonTree(baseConfig);
/// mergeMapsOneSided(merged, overrides);
/// // baseConfig is untouched
/// ```
///
/// Maps are normalised to `Map<String, dynamic>` and lists to `List<dynamic>`,
/// because a copy exists to be written into and a narrowly reified container
/// would throw on the first value of another type. Non-String keys are
/// converted with `toString()`; a JSON object's keys are strings by
/// definition.
///
/// Scalar leaves are shared rather than copied. That is correct for the JSON
/// scalars — `String`, `num`, `bool`, `null` are immutable — and is the only
/// option for any other object a tree happens to carry, which cannot be
/// cloned generically.
///
/// Throws [TomJsonCycleException] when a container refers back to one of its
/// own ancestors. A copy of such a graph is not expressible here anyway: every
/// container is rebuilt, so a shared subtree becomes two independent copies,
/// and a self-reference has no copy to point at. See the library doc's
/// *Cycles*.
Map<String, dynamic> deepCopyJsonTree(Map<String, dynamic> source) {
  final _AncestorPath path = _AncestorPath();
  path.enter(source, '');
  final Map<String, dynamic> copy = <String, dynamic>{};
  source.forEach((String key, dynamic value) {
    copy[key] = _deepCopyJsonValue(value, path, key);
  });
  return copy;
}

/// Deep-copies one value of a JSON tree. See [deepCopyJsonTree].
///
/// [path] carries the containers this value is nested inside, and [segment] is
/// the key or index it was reached through — together they recognise a
/// back-reference and name where it sits.
dynamic _deepCopyJsonValue(dynamic value, _AncestorPath path, String segment) {
  if (value is Map) {
    path.enter(value, segment);
    final Map<String, dynamic> copy = <String, dynamic>{};
    value.forEach(
      (dynamic k, dynamic v) => copy['$k'] = _deepCopyJsonValue(v, path, '$k'),
    );
    path.leave(value);
    return copy;
  }
  if (value is List) {
    path.enter(value, segment);
    // Indexed rather than `map`, so each element knows the `[i]` it was
    // reached through and a cycle inside an array can be named.
    final List<dynamic> copy = <dynamic>[
      for (int i = 0; i < value.length; i++)
        _deepCopyJsonValue(value[i], path, '[$i]'),
    ];
    path.leave(value);
    return copy;
  }
  return value;
}

/// Recursively merges [override] map into [base] map (one-sided deep merge).
///
/// This function performs a deep merge where:
/// - Nested maps are merged recursively
/// - Arrays are merged element-by-element over the overlapping prefix, then
///   take [override]'s tail; base elements past [override]'s length are kept.
///   Each element pair follows the same rules as a key/value pair: maps merge
///   recursively, lists merge positionally, and any other override element
///   replaces the base element.
/// - Primitive values from [override] replace values in [base]
/// - Keys in [override] that don't exist in [base] are added
///
/// A structural mismatch — an [override] map or list landing on a base value
/// of another shape, at a key or at a list index — is refused with a logged
/// error, and the base value is kept.
///
/// **Important**: This modifies [base] in-place. To keep the original intact,
/// copy it with [deepCopyJsonTree] first — `Map<String, dynamic>.from` is
/// shallow and leaves every nested subtree shared, so the merge would write
/// through into the map you meant to protect.
///
/// [override] is deep-copied before the merge, so it is never modified and the
/// merged tree shares no map or list with it. The two documents therefore stay
/// independent: a later edit to either cannot reach the other. This matters in
/// the layered-config flow the function exists for — without it,
/// `mergeMapsOneSided(base, env); mergeMapsOneSided(base, local);` would leave
/// `base` holding live references into both documents, and the second merge
/// would write back into the first. Scalar leaves are shared rather than
/// copied, which is safe because JSON scalars are immutable.
///
/// A base subtree counts whatever its reified type, as long as its keys are all
/// `String`; see the library doc's *What counts as a subtree*.
///
/// Throws [TomJsonCycleException] when [override] contains a cycle — raised by
/// the deep copy, before any of [base] is touched. [base] needs no guard of its
/// own: the merge descends only where [override] descends, and [override] has
/// by then been rebuilt as a tree, so the recursion is bounded by its depth
/// however the base tree is shaped.
///
/// ## Parameters
/// - [base]: The target map that will be modified with merged values
/// - [override]: The source map whose values will be merged into [base]
///
/// ## Example
/// ```dart
/// final base = {
///   'server': {'host': 'localhost', 'port': 8080},
///   'features': ['auth', 'logging']
/// };
/// final override = {
///   'server': {'host': 'api.example.com'},
///   'features': ['oauth', 'logging', 'metrics']
/// };
/// mergeMapsOneSided(base, override);
/// // Result: base['server']['host'] == 'api.example.com'
/// // Result: base['server']['port'] == 8080 (preserved)
/// // Result: base['features'] == ['oauth', 'logging', 'metrics']
/// //   index 0 replaced, index 1 unchanged, index 2 appended
/// ```
void mergeMapsOneSided(
  Map<String, dynamic> base,
  Map<String, dynamic> override,
) {
  // Copy once, here, rather than at each point where a value is stored into
  // [base]. After this line nothing else holds a reference into the tree being
  // merged, so every reference the merge stores is owned by [base] — the
  // invariant holds by construction, and cannot be broken by a later edit that
  // adds another assignment site.
  _mergeMapsOneSided(base, deepCopyJsonTree(override));
}

/// The recursive body of [mergeMapsOneSided].
///
/// Separate so the deep copy happens exactly once, at the outermost call:
/// recursing through [mergeMapsOneSided] would re-copy every subtree at every
/// level.
void _mergeMapsOneSided(
  Map<String, dynamic> base,
  Map<String, dynamic> override,
) {
  override.forEach((String oKey, dynamic oValue) {
    Object? baseObject = base[oKey];
    if (oValue is Map<String, dynamic>) {
      if (base.containsKey(oKey)) {
        final Map<String, dynamic>? baseMap = _asStringKeyedMap(baseObject);
        if (baseMap != null) {
          // Merge into a widened copy and write it back, exactly as the list
          // branch below does. A narrowly reified map reaches here too — Dart
          // generics are covariant, so the literal `{'host': 'h'}` is a
          // `Map<String, String>` that would throw on the first entry of
          // another type the merge adds to it.
          final Map<String, dynamic> merged = Map<String, dynamic>.of(baseMap);
          _mergeMapsOneSided(merged, oValue);
          base[oKey] = merged;
        } else {
          tomLog.error(
            "Attempt to merge subtree named $oKey into non-subtree = $baseObject",
          );
        }
      } else {
        base[oKey] = oValue;
      }
    } else if (oValue is List) {
      if (baseObject is List) {
        base[oKey] = _mergeListsOneSided(baseObject, oValue, oKey);
      } else {
        if (baseObject == null) {
          base[oKey] = oValue;
        } else {
          tomLog.error(
            "Attempt to merge array named $oKey into non-array = $baseObject",
          );
        }
      }
    } else {
      base[oKey] = oValue;
    }
  });
}

// =============================================================================
// Tree Traversal and Processing
// =============================================================================

/// Traverses a nested map tree and processes all String values matching a condition.
///
/// Recursively walks through the [tree] structure, applying [processor] to any
/// String value where [test] returns `true`. This modifies the tree in-place.
///
/// Every string in the tree is reached, whatever holds it: nested maps recurse,
/// and lists are walked per element, so a map inside a list, a list inside a
/// list, and any deeper combination are all descended into. Dispatch is on each
/// value's runtime shape rather than on a container's declared type, which is
/// what makes a document straight out of `jsonDecode` — `Map<String, dynamic>`
/// and `List<dynamic>` throughout — behave the same as one built in Dart code.
/// A map child counts whatever its reified type, as long as its keys are all
/// `String`; see the library doc's *What counts as a subtree*.
///
/// Throws [TomJsonCycleException] when a container refers back to one of its
/// own ancestors; see the library doc's *Cycles*.
///
/// ## Parameters
/// - [tree]: The nested map structure to traverse
/// - [test]: Predicate function that determines which strings to process
/// - [processor]: Transform function applied to matching strings
///
/// ## Example
/// ```dart
/// final config = {'url': '${BASE_URL}/api', 'name': 'MyApp'};
/// traverseAndProcess(
///   config,
///   (s) => s.contains(r'${'),
///   (s) => s.replaceAll(r'${BASE_URL}', 'https://api.example.com'),
/// );
/// // config['url'] is now 'https://api.example.com/api'
/// ```
void traverseAndProcess(
  Map<String, dynamic> tree,
  bool Function(String) test,
  String Function(String) processor,
) {
  final _AncestorPath path = _AncestorPath();
  path.enter(tree, '');
  _traverseAndProcess(tree, test, processor, path);
}

/// The recursive body of [traverseAndProcess].
///
/// Separate so the ancestor path is allocated exactly once, at the outermost
/// call, and so the public entry point cannot be re-entered with a path that
/// already holds the tree it is about to walk.
void _traverseAndProcess(
  Map<String, dynamic> tree,
  bool Function(String) test,
  String Function(String) processor,
  _AncestorPath path,
) {
  tree.forEach((String oKey, dynamic oValue) {
    final Map<String, dynamic>? childMap = _asStringKeyedMap(oValue);
    if (childMap != null) {
      // Guard on oValue, not on childMap: for a map that is not already
      // `Map<String, dynamic>` the helper hands back a fresh cast view every
      // call, and a new object each time can never be its own ancestor.
      path.descend(
        oValue as Object,
        oKey,
        () => _traverseAndProcess(childMap, test, processor, path),
      );
    } else if (oValue is List) {
      path.descend(
        oValue,
        oKey,
        () => _processList(oValue, test, processor, path),
      );
    } else if (oValue is String) {
      if (test(oValue)) {
        tree[oKey] = processor(oValue);
      }
    }
  });
}

/// Applies [traverseAndProcess]'s rules to the elements of [list], in place.
///
/// Dispatch is per element rather than on the list's own type, so mixed lists
/// from `jsonDecode` — `List<dynamic>` holding maps, strings and further lists
/// side by side — are handled. A typed check on the list itself
/// (`List<Map<String, Object>>` / `List<String>`) would never match a decoded
/// JSON list at all, and would skip its contents silently.
///
/// A list element recurses through this same function, so a list nested inside
/// a list is reached at any depth. Handling only the outermost array would
/// leave every ordinary nested shape — a matrix, a list of coordinate pairs, a
/// list of tag groups — untransformed and unreported.
void _processList(
  List<dynamic> list,
  bool Function(String) test,
  String Function(String) processor,
  _AncestorPath path,
) {
  for (int i = 0; i < list.length; i++) {
    final element = list[i];
    final Map<String, dynamic>? elementMap = _asStringKeyedMap(element);
    if (elementMap != null) {
      path.descend(
        element as Object,
        '[$i]',
        () => _traverseAndProcess(elementMap, test, processor, path),
      );
    } else if (element is List) {
      path.descend(
        element,
        '[$i]',
        () => _processList(element, test, processor, path),
      );
    } else if (element is String && test(element)) {
      list[i] = processor(element);
    }
  }
}

/// Traverses a nested map tree and creates new entries based on key names.
///
/// Similar to [traverseAndProcess], but selects on key names rather than value
/// contents. When a key name matches [nameTest] *and its value is a `String`*,
/// the [creator] callback is invoked with the key, that string, and the parent
/// map location, allowing insertion of new nodes.
///
/// ## Which keys reach the creator
/// The value's shape is part of the match, not just the name. A matching key
/// whose value is a map is recursed into instead of being reported, and one
/// whose value is a list is taken by the list branch and likewise never
/// reported — the branches are mutually exclusive. A matching key whose value
/// is an `int`, `bool` or `null` is skipped outright. This is not incidental:
/// [creator] takes a `String value`, so no other shape could be handed to it.
///
/// This is particularly useful for expanding shorthand notations or creating
/// links/references in configuration trees.
///
/// ## Parameters
/// - [tree]: The nested map structure to traverse
/// - [nameTest]: Predicate function that tests key names
/// - [creator]: Callback invoked for each matching key, receiving the key, its
///   string value, and the map that contains it. It may insert into, remove
///   from, or overwrite that map directly — the walk iterates a snapshot of
///   each map's keys, so mutating during the callback is safe at every depth,
///   including a map an outer recursion level is still walking.
///
/// ## What a creator's edits are visited by
/// Keys the creator adds are **not** traversed: the snapshot for a map is taken
/// before its entries are visited. That is deliberate — a creator that inserts
/// a key its own [nameTest] matches would otherwise call itself forever. Run
/// the traversal again if newly created nodes must themselves be expanded.
///
/// An entry the creator removes is simply skipped when the walk reaches it.
///
/// A map child counts whatever its reified type, as long as its keys are all
/// `String`; see the library doc's *What counts as a subtree*.
///
/// Lists are walked per element, so a map inside a list, a list inside a list,
/// and any deeper combination are all descended into. Dispatch is on each
/// value's runtime shape rather than on a container's declared type, which is
/// what makes a document straight out of `jsonDecode` — `Map<String, dynamic>`
/// and `List<dynamic>` throughout — behave the same as one built in Dart code.
///
/// Throws [TomJsonCycleException] when a container refers back to one of its
/// own ancestors; see the library doc's *Cycles*. A creator that *inserts* a
/// cycle is not caught by this — the keys it adds are never traversed — but
/// the next walk of the tree will refuse it.
///
/// ## Example
/// ```dart
/// final config = {'ref@profiles@dev': 'value'};
/// traverseAndCreate(
///   config,
///   (name) => name.contains('@'),
///   (key, value, location) {
///     location['resolved'] = value.toUpperCase(); // inserting is supported
///   },
/// );
/// // config = {'ref@profiles@dev': 'value', 'resolved': 'VALUE'}
/// ```
void traverseAndCreate(
  Map<String, dynamic> tree,
  bool Function(String) nameTest,
  void Function(String key, String value, Map<String, dynamic> location)
  creator,
) {
  final _AncestorPath path = _AncestorPath();
  path.enter(tree, '');
  _traverseAndCreate(tree, nameTest, creator, path);
}

/// The recursive body of [traverseAndCreate].
///
/// Separate so the ancestor path is allocated exactly once, at the outermost
/// call, and so the public entry point cannot be re-entered with a path that
/// already holds the tree it is about to walk.
void _traverseAndCreate(
  Map<String, dynamic> tree,
  bool Function(String) nameTest,
  void Function(String key, String value, Map<String, dynamic> location)
  creator,
  _AncestorPath path,
) {
  // Iterate a snapshot of the keys rather than the map itself, so the creator
  // can insert into [tree] — which is the whole point of handing it the
  // location. `forEach` would throw `ConcurrentModificationError` on the first
  // insert, making the callback's one useful parameter unusable.
  //
  // Every recursion level snapshots, not just the outermost, because a creator
  // reached deep in the tree may hold a reference to an ancestor map that an
  // outer level is still walking.
  for (final String oKey in tree.keys.toList(growable: false)) {
    // Read through the map rather than from the snapshot: an earlier creator
    // may have removed this entry, which reads back as null and matches no
    // branch below. That makes removal as safe as insertion, at no cost.
    final Object? oValue = tree[oKey];
    final Map<String, dynamic>? childMap = _asStringKeyedMap(oValue);
    if (childMap != null) {
      // Guard on oValue, not on childMap: for a map that is not already
      // `Map<String, dynamic>` the helper hands back a fresh cast view every
      // call, and a new object each time can never be its own ancestor.
      path.descend(
        oValue as Object,
        oKey,
        () => _traverseAndCreate(childMap, nameTest, creator, path),
      );
    } else if (oValue is List) {
      path.descend(
        oValue,
        oKey,
        () => _createInList(oValue, nameTest, creator, path),
      );
    } else if (nameTest(oKey) && oValue is String) {
      creator(oKey, oValue, tree);
    }
  }
}

/// Applies [traverseAndCreate]'s rules to the elements of [list], in place.
///
/// Dispatch is per element rather than on the list's own type, so mixed lists
/// from `jsonDecode` — `List<dynamic>` holding maps, strings and further lists
/// side by side — are handled. A typed check on the list itself
/// (`List<Map<String, dynamic>>`) never matches a decoded JSON list at all and
/// skips its contents in silence, which is a worse answer than not descending:
/// a directive inside an array read from disk stays in the tree looking exactly
/// like one that was resolved.
///
/// A list element recurses through this same function, so a list nested inside
/// a list is reached at any depth.
///
/// Unlike [traverseAndProcess]'s list walk there is no string branch, and the
/// asymmetry is the point rather than an omission: this traversal selects on
/// *key names*, and an element of a list has no key to test. A string only
/// reaches [creator] as the value of a matching key.
void _createInList(
  List<dynamic> list,
  bool Function(String) nameTest,
  void Function(String key, String value, Map<String, dynamic> location)
  creator,
  _AncestorPath path,
) {
  for (int i = 0; i < list.length; i++) {
    final element = list[i];
    final Map<String, dynamic>? elementMap = _asStringKeyedMap(element);
    if (elementMap != null) {
      path.descend(
        element as Object,
        '[$i]',
        () => _traverseAndCreate(elementMap, nameTest, creator, path),
      );
    } else if (element is List) {
      path.descend(
        element,
        '[$i]',
        () => _createInList(element, nameTest, creator, path),
      );
    }
  }
}

// =============================================================================
// Path-Based Tree Access
// =============================================================================

/// Retrieves a subtree from a nested map using a dot-separated path.
///
/// Navigates through [baseTree] following the [path] (e.g., "database.connection.pool")
/// and returns the map at that location. If the path leads to a non-map value,
/// wraps it in a map with [name] as the key.
///
/// ## Parameters
/// - [baseTree]: The root map to navigate from
/// - [path]: Dot-separated path string (e.g., "level1.level2.level3")
/// - [name]: Key name to use when wrapping non-map terminal values
///
/// A terminal `null` is a non-map value and is wrapped like any other, giving
/// `{name: null}`. That keeps it distinguishable from an absent path, which
/// throws — see [getObjectFromTree] for why the two are not collapsed.
///
/// A map at the path is a subtree, and so returned rather than wrapped,
/// whatever its reified type, as long as its keys are all `String`; see the
/// library doc's *What counts as a subtree*.
///
/// Wrapping is silent: it is what this function exists to do, and the returned
/// map says which branch was taken. A caller that wants the raw value, or wants
/// to decide for itself, calls [getObjectFromTree].
///
/// ## Throws
/// - [Exception] if the path cannot be resolved or contains invalid segments
///
/// ## Example
/// ```dart
/// final config = {'db': {'host': 'localhost', 'settings': {'pool': 10}}};
/// final settings = getPathFromTree(config, 'db.settings', 'result');
/// // Returns {'pool': 10}
/// ```
Map<String, dynamic> getPathFromTree(
  Map<String, dynamic> baseTree,
  String path,
  String name,
) {
  // Share the path walk (and its identical resolution/throw behaviour) with
  // [getObjectFromTree]; the only difference is what happens at a terminal
  // *non-map* value, which the two functions handle after the walk.
  final Object? value = getObjectFromTree(baseTree, path);
  final Map<String, dynamic>? subtree = _asStringKeyedMap(value);
  if (subtree != null) {
    return subtree;
  }
  // Wrapped silently, and deliberately. Handing back a map whatever is at the
  // path is what this function is *for* — a caller that did not want that
  // reaches for [getObjectFromTree] instead — so the wrap is the success path,
  // not an anomaly to report. Logging here fired on every ordinary read of a
  // scalar through this accessor, which is the way to teach a reader that this
  // module's log lines are worth ignoring.
  //
  // `null` is one such value and is wrapped like any other: the caller can then
  // tell it apart from an absent path, which threw above.
  return <String, dynamic>{name: value};
}

/// Retrieves any object from a nested map using a dot-separated path.
///
/// Similar to [getPathFromTree], but returns the raw value at the path
/// rather than wrapping non-map values.
///
/// ## Parameters
/// - [baseTree]: The root map to navigate from
/// - [path]: Dot-separated path string (e.g., "database.port")
///
/// ## Returns
/// The value found at the specified path — a Map, List, String, int, or
/// `null`. A `null` return means the terminal key is **present and holds
/// null**, which is a value; a path that cannot be resolved throws instead.
/// Absence is decided by `containsKey`, matching [makeCleanJsonMap], which
/// keeps a present `null` for the same reason: an absent field and a field
/// that is present and null mean different things.
///
/// ## Throws
/// - [Exception] if a segment names a key that is not there.
/// - [Exception] if an interior segment resolves to something with no subtree
///   to descend into — including `null`, which is a fine terminal value but
///   cannot be walked through. The message distinguishes the two cases. An
///   interior map is walked through whatever its reified type, as long as its
///   keys are all `String`; see the library doc's *What counts as a subtree*.
///
/// ## Example
/// ```dart
/// final config = {'db': {'port': 5432, 'replica': null}};
/// getObjectFromTree(config, 'db.port');     // 5432
/// getObjectFromTree(config, 'db.replica');  // null — present, deliberately
/// getObjectFromTree(config, 'db.absent');   // throws
/// ```
Object? getObjectFromTree(Map<String, dynamic> baseTree, String path) {
  final Object? walked = _walkTree(baseTree, path);
  if (walked is! _TreeMiss) return walked;
  final miss = walked;
  if (miss.holds == null) {
    throw TomJsonPathException(
      "json.path.missing_key",
      "Path $path cannot be resolved. There is no key ${miss.key} at position "
          "${miss.position}.",
      parameters: {"path": path, "key": miss.key, "position": miss.position},
    );
  }
  throw TomJsonPathException(
    "json.path.not_a_subtree",
    "Path $path cannot be resolved. Key ${miss.key} at position "
        "${miss.position} holds ${miss.holds}, which has no subtree to descend "
        "into.",
    parameters: {
      "path": path,
      "key": miss.key,
      "position": miss.position,
      "holds": miss.holds,
    },
  );
}

/// Looks [path] up in [baseTree] the way [getObjectFromTree] does, but reports
/// a path that cannot be resolved as `found: false` instead of throwing.
///
/// Same walk, same rules: `found: true` with a `null` value is a key that is
/// present and holds null, and only a map whose keys are all `String` can be
/// descended into. What differs is the cost of a miss, and for a lenient
/// reader that cost is the whole point.
///
/// **Why a second entry point.** [getObjectFromTree] reports a miss by
/// throwing a [TomJsonPathException], and constructing a `TomException`
/// captures and renders a stack trace. For a caller that expects a miss — the
/// resource providers, which probe a key for every optional colour, style and
/// text a widget *might* have — a miss is the ordinary answer, and paying a
/// stack trace for it is paying for a diagnosis nobody reads. Under
/// `flutter test` that bill is far larger than it looks: the test zone chains
/// stack traces, so each render parses and folds the whole chain. Paid per
/// miss, that is about seventy seconds to build one widget-gallery screen of
/// two hundred Tom widgets, and twenty-five minutes for a suite that mounts
/// sixty of them. Use [getObjectFromTree] where a miss is a fault worth a
/// message, and this where it is an answer.
///
/// ```dart
/// final config = {'db': {'port': 5432, 'replica': null}};
/// lookupObjectInTree(config, 'db.port');    // (found: true, value: 5432)
/// lookupObjectInTree(config, 'db.replica'); // (found: true, value: null)
/// lookupObjectInTree(config, 'db.absent');  // (found: false, value: null)
/// ```
({bool found, Object? value}) lookupObjectInTree(
  Map<String, dynamic> baseTree,
  String path,
) {
  final Object? walked = _walkTree(baseTree, path);
  return walked is _TreeMiss
      ? (found: false, value: null)
      : (found: true, value: walked);
}

/// Where a walk stopped: the segment [key] at [position], and — when the key
/// was present but could not be descended into — what it [holds] (`"null"` or
/// `"a non-map value"`); `null` [holds] means the key was absent.
///
/// A private type, so no value stored in a tree can ever be one: that is what
/// lets [_walkTree] return it in the same slot as a found value.
class _TreeMiss {
  const _TreeMiss(this.key, this.position, this.holds);

  final String key;
  final int position;
  final String? holds;
}

/// The one walk behind [getObjectFromTree] and [lookupObjectInTree]: the value
/// at [path], or a [_TreeMiss] saying where it stopped. It never throws for a
/// lookup outcome, so each caller chooses what a miss costs.
///
/// Interior segments must each resolve to a map, because there is a further
/// segment to descend into. The terminal segment is returned whatever it
/// holds — which is where a present `null` differs from an absent key.
/// Absence is decided by `containsKey`, not by the value being `null`, matching
/// [makeCleanJsonMap], which keeps a present `null` so that an absent field
/// stays distinguishable from a field that is present and null.
Object? _walkTree(Map<String, dynamic> baseTree, String path) {
  final List<String> pathParts = path.split(".");
  Map<String, dynamic> tree = baseTree;
  // `split` never yields an empty list, so there is always a terminal segment.
  final int last = pathParts.length - 1;
  for (int i = 0; i < last; i++) {
    final key = pathParts[i];
    if (!tree.containsKey(key)) return _TreeMiss(key, i, null);
    final Object? value = tree[key];
    final Map<String, dynamic>? subtree = _asStringKeyedMap(value);
    if (subtree == null) {
      return _TreeMiss(key, i, value == null ? "null" : "a non-map value");
    }
    tree = subtree;
  }
  final key = pathParts[last];
  if (!tree.containsKey(key)) return _TreeMiss(key, last, null);
  return tree[key];
}

// =============================================================================
// JSON Sanitization
// =============================================================================

/// Recursively cleans a map to ensure it contains only JSON-compatible types.
///
/// Creates a new map containing valid JSON values (String, int, double, bool,
/// `null`, Map, List). Entries with non-String keys, and values of any other
/// type, are filtered out.
///
/// `null` is a JSON value and is **kept**. An absent field and a field that is
/// present and null mean different things — to a PATCH-style partial update, to
/// a settings map where null means "explicitly cleared", to a DTO whose schema
/// declares the field nullable — and the sanitiser preserves that distinction
/// rather than collapsing it.
///
/// The one exception to the type filter is [TomJsonSerializable]: a value
/// implementing it is converted through its `toJson()` and the result cleaned
/// in turn, wherever it appears in the tree — at the top level, nested in a
/// sub-map, or inside a list. That is the interface's whole purpose, and
/// dropping such a value would discard state the object was explicitly written
/// to expose.
///
/// This is useful when working with maps that may contain non-serializable
/// types (e.g. `DateTime`, custom objects) and need to be converted to pure
/// JSON. Note that filtering is silent: a `DateTime` disappears without an
/// error, so give a type a `toJson()` via [TomJsonSerializable] when its value
/// must survive.
///
/// ## A cycle is dropped, not raised
/// A value that refers back to a container already enclosing it is filtered
/// out like any other value with no JSON form — a cyclic reference has none,
/// and `jsonEncode` refuses one. This function is the module's one walker that
/// does not raise [TomJsonCycleException], because it exists to hand back
/// something encodable and loggable: turning a log call into an exception
/// would be as poor a trade as turning it into a stack overflow.
///
/// The test is on the *enclosing* containers only, so the same subtree
/// appearing at two places is emitted twice rather than refused. A
/// [TomJsonSerializable] is tracked as well as the maps and lists, because its
/// `toJson()` builds a fresh map at every call and a parent re-serialised at
/// each level would otherwise never repeat.
///
/// ```dart
/// final m = <String, dynamic>{'name': 'x'};
/// m['self'] = m;
/// makeCleanJsonMap(m);   // {'name': 'x'} — the back-reference is dropped
/// ```
///
/// ## Parameters
/// - [map]: The source map to clean (not modified)
///
/// ## Returns
/// A new `Map<String, Object?>` containing only JSON-compatible entries.
///
/// ## Example
/// ```dart
/// final dirty = {'name': 'App', 'created': DateTime.now(), 'port': 8080};
/// final clean = makeCleanJsonMap(dirty);
/// // clean = {'name': 'App', 'port': 8080}  (DateTime filtered out)
///
/// // A deliberate null survives; only what cannot be encoded is dropped.
/// final patch = {'discount': null, 'when': DateTime.now()};
/// makeCleanJsonMap(patch);
/// // {'discount': null}
///
/// // A TomJsonSerializable is converted rather than dropped.
/// final withValue = {'name': 'App', 'price': Money(12, 'EUR')};
/// final cleaned = makeCleanJsonMap(withValue);
/// // cleaned = {'name': 'App', 'price': {'amount': 12, 'currency': 'EUR'}}
/// ```
Map<String, Object?> makeCleanJsonMap(Map map) {
  final _AncestorPath path = _AncestorPath();
  path.enter(map, '');
  return _cleanMap(map, path);
}

/// The recursive body of [makeCleanJsonMap].
///
/// Separate so the ancestor path is allocated exactly once, at the outermost
/// call, and so the public entry point cannot be re-entered with a path that
/// already holds the map it is about to clean.
Map<String, Object?> _cleanMap(Map map, _AncestorPath path) {
  var result = <String, Object?>{};
  for (var entry in map.entries) {
    if (entry.key is String) {
      final cleaned = _cleanJsonValue(entry.value, path, entry.key as String);
      if (!identical(cleaned, _notJsonEncodable)) {
        result[entry.key] = cleaned;
      }
    }
  }
  return result;
}

/// Recursively cleans a list to ensure it contains only JSON-compatible types.
///
/// Internal helper for [makeCleanJsonMap]. `null` elements are kept — a JSON
/// array may hold them, and dropping them would silently shift every later
/// element's index.
List<Object?> _cleanList(List list, _AncestorPath path) {
  var result = <Object?>[];
  for (int i = 0; i < list.length; i++) {
    final cleaned = _cleanJsonValue(list[i], path, '[$i]');
    if (!identical(cleaned, _notJsonEncodable)) {
      result.add(cleaned);
    }
  }
  return result;
}

/// Marker returned by [_cleanJsonValue] for a value that has no JSON form.
///
/// The helper cannot signal "drop this" with `null`, because `null` is itself a
/// value it must be able to return: conflating the two made a deliberate null
/// indistinguishable from a `DateTime`, and both were filtered out. A private
/// sentinel separates the two answers, so the callers test identity against
/// this object rather than nullness.
const Object _notJsonEncodable = _NotJsonEncodable();

/// The type of [_notJsonEncodable]. Private, and never instantiated elsewhere,
/// so no caller-supplied value can be mistaken for the sentinel.
class _NotJsonEncodable {
  const _NotJsonEncodable();
}

/// Returns a JSON-clean copy of [value], or [_notJsonEncodable] when it is not
/// a JSON-compatible type (in which case the caller filters it out).
///
/// A `null` [value] returns `null` — it is a JSON value, not a failure — which
/// is why the "no JSON form" answer needs its own sentinel.
///
/// Shared by [makeCleanJsonMap] and [_cleanList] so the type dispatch —
/// scalars and `null` pass through, [TomJsonSerializable] converts, maps and
/// lists recurse, everything else is dropped — is defined in exactly one place.
///
/// This is the only function in the module that knows [TomJsonSerializable]
/// exists, and deliberately so. The tree functions ([traverseAndProcess],
/// [traverseAndCreate], [substituteEnvVars]) rewrite strings *in place* inside
/// mutable maps and lists; a value object is immutable and opaque, so there is
/// nothing for them to step into. They also operate on decoded JSON, which
/// never contains a Dart object in the first place. Sanitisation is the one
/// point where a live object tree meets JSON, so it is the one place the
/// interface belongs.
Object? _cleanJsonValue(Object? value, _AncestorPath path, String segment) {
  if (value == null) {
    return null;
  }
  if (value is String || value is int || value is double || value is bool) {
    return value;
  }
  // Ahead of the Map check so a type that implements both is still given the
  // chance to describe itself, rather than being read as a raw map.
  if (value is TomJsonSerializable) {
    // The object goes on the path, not just the map its `toJson` returns:
    // every call builds a fresh map, so tracking the maps alone would never
    // recognise a parent the object re-serialises at each level.
    if (path.holds(value)) {
      return _notJsonEncodable;
    }
    path.enter(value, segment);
    // Recurse through the cleaner rather than returning `toJson()` as it
    // stands: a `toJson` that nests a non-JSON value of its own would
    // otherwise smuggle it past the sanitiser and fail at `jsonEncode`.
    final Map<String, Object?> cleaned = _cleanMap(value.toJson(), path);
    path.leave(value);
    return cleaned;
  }
  if (value is Map) {
    if (path.holds(value)) {
      return _notJsonEncodable;
    }
    path.enter(value, segment);
    final Map<String, Object?> cleaned = _cleanMap(value, path);
    path.leave(value);
    return cleaned;
  }
  if (value is List) {
    if (path.holds(value)) {
      return _notJsonEncodable;
    }
    path.enter(value, segment);
    final List<Object?> cleaned = _cleanList(value, path);
    path.leave(value);
    return cleaned;
  }
  return _notJsonEncodable;
}

// =============================================================================
// Environment Variable Substitution
// =============================================================================

/// Regular expression matching environment variable placeholders.
///
/// Matches patterns like `${VAR_NAME}` or `${VAR_NAME:default_value}`.
/// - Group 1: The variable name
/// - Group 2: The default value (if provided after `:`)
final RegExp _envVarPattern = RegExp(r'\$\{([^:}]+)(?::([^}]*))?\}');

/// Substitutes environment variable placeholders in all string values of a map tree.
///
/// Processes the entire [tree] in-place, replacing placeholders like `${VAR_NAME}`
/// with values from the provided [environment] map. Supports default values
/// using the syntax `${VAR_NAME:default}`.
///
/// Throws [TomJsonCycleException] when a container refers back to one of its
/// own ancestors, through the [traverseAndProcess] this is built on.
///
/// ## Parameters
/// - [tree]: The nested map structure to process (modified in-place)
/// - [environment]: Map of environment variable names to values
///
/// ## Placeholder Syntax
/// - `${VAR_NAME}` — replaced with the environment value, or left unchanged if
///   there is none
/// - `${VAR_NAME:default}` — replaced with the environment value, or `default`
///   if there is none
///
/// ## An empty value counts as unset
/// A variable present in [environment] with an empty value is treated exactly
/// as an absent one: `{'VAR': ''}` and `{}` produce the same result. This
/// follows the shell's `${VAR:-default}` convention, which the `:` in
/// `${VAR:default}` mirrors — the colon form is precisely the one that folds
/// empty into unset.
///
/// The consequence is worth stating plainly, because it looks asymmetric until
/// the convention is named:
///
/// ```dart
/// substituteEnvVars({'a': r'${V:fallback}'}, {'V': ''});  // 'fallback'
/// substituteEnvVars({'a': r'${V}'},          {'V': ''});  // '${V}' survives
/// substituteEnvVars({'a': r'${V:}'},         {});         // '' — empty default
/// ```
///
/// An empty *default* is a default that happens to be empty, and resolves; an
/// empty *value* does not. So a caller passing `Platform.environment` cannot
/// express "this variable is deliberately empty" — a `VAR=` in the environment
/// leaves a literal `${VAR}` in the tree unless a default is supplied. Give the
/// placeholder an explicit empty default, `${VAR:}`, when empty is the intended
/// resolution.
///
/// That limit is the shell's too, and is left standing deliberately. A shell
/// script written with `${VAR:-default}` cannot be handed an empty value
/// either; the shell's escape is a *second* form, `${VAR-default}`, which this
/// module has no counterpart to. Adding one would not help the operator the
/// limit is about, because either form lives in the config file rather than in
/// the environment they set — so the choice would still be the config author's,
/// exactly as it is today.
///
/// And the author already has it. The gap bites in one combination only:
/// the placeholder is `${VAR}` with no default *and* the operator wants empty.
/// Writing no default is how an author says the value is mandatory, so the
/// surviving placeholder there is the loud failure it is meant to be. Where
/// empty is a legitimate value the author writes `${VAR:}`, and then `VAR=`
/// and an unset `VAR` both resolve to empty — which is what the operator
/// wanted.
///
/// ## Example
/// ```dart
/// final config = {'host': '${DB_HOST:localhost}', 'port': '${DB_PORT}'};
/// final env = {'DB_HOST': 'production.db.com', 'DB_PORT': '5432'};
/// substituteEnvVars(config, env);
/// // config is now {'host': 'production.db.com', 'port': '5432'}
/// ```
void substituteEnvVars(
  Map<String, dynamic> tree,
  Map<String, String> environment,
) {
  traverseAndProcess(
    tree,
    (s) => _envVarPattern.hasMatch(s),
    (s) => _substituteEnvVarsInString(s, environment),
  );
}

/// Substitutes environment variable placeholders in a single string.
///
/// Internal helper for [substituteEnvVars].
String _substituteEnvVarsInString(
  String input,
  Map<String, String> environment,
) {
  return input.replaceAllMapped(_envVarPattern, (match) {
    final varName = match.group(1)!;
    final defaultValue = match.group(2);
    final envValue = environment[varName];

    // `isNotEmpty`, not just a null check: an empty value counts as unset,
    // following the shell's `${VAR:-default}` convention that the `:` in
    // `${VAR:default}` mirrors. `defaultValue` is tested for null rather than
    // emptiness, so `${VAR:}` still resolves to the empty string — an empty
    // default is a default, an empty value is not a value.
    if (envValue != null && envValue.isNotEmpty) {
      return envValue;
    }
    if (defaultValue != null) {
      return defaultValue;
    }
    // Leave unchanged if no value and no default
    return match.group(0)!;
  });
}
