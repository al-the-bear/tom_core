/// Texts with parameters, and texts read under a scope by code that is no
/// widget.
///
/// A text resource may hold `{name}` placeholders (`Renamed {from} to {to}.`).
/// [fillTextParams] fills them, and [TomTexts] reads a text by its id under
/// the scope a component was constructed in, the way a widget reads its
/// texts under its scope path and its `tomId`.
library;

import '../scope_ids/scope_ids.dart';
import 'tom_resource_provider.dart';

/// A `{name}` placeholder: braces around a name without spaces or braces.
final RegExp _placeholder = RegExp(r'\{([^{}\s]+)\}');

/// [text] with each `{name}` placeholder replaced by the value [params] holds
/// for `name`.
///
/// - A value is shown as [valueToText] answers, by default its `toString()`
///   (`null` shows as `null`). A package family whose parameters can be text
///   references of its own passes a [valueToText] that resolves them.
/// - A placeholder [params] holds no value for stays as written, so a missing
///   parameter is visible on screen while developing.
/// - The text is read once from left to right: a value that itself contains a
///   placeholder is inserted as it is and never filled.
/// - Braces around nothing, or around a name with spaces, are text.
String fillTextParams(
  String text,
  Map<String, Object?>? params, {
  String Function(Object? value)? valueToText,
}) {
  if (params == null || params.isEmpty || !text.contains('{')) return text;
  return text.replaceAllMapped(_placeholder, (match) {
    final name = match.group(1)!;
    if (!params.containsKey(name)) return match.group(0)!;
    final value = params[name];
    return valueToText == null ? '$value' : valueToText(value);
  });
}

/// The texts of a component that is no widget (a service, a controller, a
/// module, code of a pure-Dart package), read under the scope it was
/// constructed in.
///
/// A widget finds its texts by its scope path and its id. Code that is no
/// widget holds a [TomTexts] instead: constructed inside the scope an
/// application mounts the component under, it remembers that scope, and
/// [text] reads an id relative to it, `<scope path>.<id>`, from the
/// application's [TomTextResourceProvider]:
///
/// ```dart
/// class RenameService {
///   final TomTexts _texts = TomTexts(); // the scope current right now
///
///   String done(String from, String to) => _texts.text(
///     'rename.doneMessage',
///     params: {'from': from, 'to': to},
///   );
/// }
///
/// // The application mounts the package under the scope `files`:
/// final service = TomScope.withScope('files', () => RenameService());
/// service.done('a', 'b'); // reads files.rename.doneMessage
/// ```
///
/// The scope is captured once, at construction: a [TomTexts] answers the
/// same paths wherever it is read, so a callback that runs outside the scope
/// still reads the component's own texts. The provider, on the other hand, is
/// read at every lookup, so a text is resolved when it is handed to the user
/// and follows a language switch.
class TomTexts {
  /// Texts under [scope] (by default the scope current now), read from
  /// [provider] (by default the application's provider, at each lookup).
  TomTexts([TomScope? scope, TomTextResourceProvider? provider])
    : scope = scope ?? TomScope.current,
      _provider = provider;

  /// The scope the texts are read under.
  final TomScope scope;

  final TomTextResourceProvider? _provider;

  /// The provider a lookup reads: the one given at construction, else the
  /// application's, which throws a `TomResourceException` while none is
  /// installed.
  TomTextResourceProvider get provider =>
      _provider ?? TomTextResourceProvider.getAppResources();

  /// The scope's path (`workbench.explorer`; empty at the root scope).
  String get scopePath => scope.getScopePath();

  /// The full resource path of [id] under the scope (`<scope path>.<id>`, or
  /// [id] alone at the root), by [TomScope.joinPath].
  String path(String id) => TomScope.joinPath(scopePath, id);

  /// The text of [id] with [params] filled ([fillTextParams]). A missing text
  /// is its full path, as `TomTextResourceProvider.getText` answers, so it is
  /// visible on screen.
  String text(
    String id, {
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  }) => fillTextParams(
    provider.getText(path(id)),
    params,
    valueToText: valueToText,
  );

  /// The text of [id] with [params] filled, or `null` when there is none.
  String? textOrNull(
    String id, {
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  }) {
    final found = provider.getTextOrNull(path(id));
    return found == null
        ? null
        : fillTextParams(found, params, valueToText: valueToText);
  }

  /// Whether a text exists for [id].
  bool exists(String id) => provider.exists(path(id));

  /// Runs [body] in the scope, so what it constructs (a nested component, a
  /// [TomTexts]) is under the same scope.
  T run<T>(T Function() body) => scope.runInScope(body);

  @override
  String toString() => 'TomTexts(${scopePath.isEmpty ? '<root>' : scopePath})';
}
