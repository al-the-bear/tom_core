/// Texts with parameters, and texts read under a scope by code that is no
/// widget.
///
/// A text resource is written in the text language of [TomTextTemplate]:
/// `Renamed ${from} to ${to}.` holds two parameters. [fillTextParams] renders
/// a text that is already at hand, and [TomTexts] reads a text by its id
/// under the scope a component was constructed in, the way a widget reads
/// its texts under its scope path and its `tomId`.
library;

import '../scope_ids/scope_ids.dart';
import 'tom_resource_context.dart';
import 'tom_resource_provider.dart';
import 'tom_text_functions.dart';
import 'tom_text_template.dart';

/// [text] rendered with [params]: each `${name}` replaced by the value
/// [params] holds for `name`, and every other marker of the text language
/// ([TomTextTemplate]) carried out.
///
/// - A value is shown as [valueToText] answers, by default its `toString()`.
///   A package family whose parameters can be text references of its own
///   passes a [valueToText] that resolves them.
/// - A parameter [params] holds no value for (none, or null) stays as
///   written, so a missing parameter is visible on screen while developing.
/// - A value that itself holds a marker is inserted as it is and never
///   rendered.
/// - Braces without a prefix are text.
///
/// The text has no resource key here, so a relative import (`@{.sibling}`)
/// is an error; a text read from the resources is rendered with its key by
/// [TomTexts] or [TomTextTemplate.renderText].
String fillTextParams(
  String text,
  Map<String, Object?>? params, {
  String Function(Object? value)? valueToText,
}) =>
    TomTextTemplate.renderText(text, params: params, valueToText: valueToText);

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

  /// The text of [id], rendered with [params] ([TomTextTemplate]). A missing
  /// text is its full path, as `TomTextResourceProvider.getText` answers, so
  /// it is visible on screen.
  String text(
    String id, {
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  }) => _render(path(id), provider.getText(path(id)), params, valueToText);

  String _render(
    String key,
    String source,
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  ) => TomTextTemplate.renderText(
    source,
    key: key,
    params: params,
    lookup: provider.getTextOrNull,
    hierarchyLookup: provider.getHierarchyTextOrNull,
    valueToText: valueToText,
  );

  /// The text of [id], rendered with [params], or `null` when there is
  /// none (also when it is a reference none of whose alternatives exists).
  String? textOrNull(
    String id, {
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  }) {
    final key = path(id);
    final found = provider.getTextOrNull(key);
    if (found == null) return null;
    // A deferred reference that finds nothing is a text that does not exist.
    return TomTextTemplate.renderTextOrNull(
      found,
      key: key,
      params: params,
      lookup: provider.getTextOrNull,
      hierarchyLookup: provider.getHierarchyTextOrNull,
      valueToText: valueToText,
    );
  }

  /// The text of [id] for [count] things: the entry of [id] named after the
  /// plural form of [count] in the current language.
  ///
  /// A count text is one entry per form, named as CLDR names them
  /// ([TomPluralRules]):
  ///
  /// ```json
  /// "resultsMessage": {
  ///   "zero": "No results",
  ///   "one": "1 result",
  ///   "other": "${count} results"
  /// }
  /// ```
  ///
  /// The entry is looked for in this order: `zero` when [count] is 0 (a
  /// language may word "none" although its rules have no such form), the
  /// form of [count], then `other`. The text is rendered with [params] and
  /// `count`. With none of the entries the full path of [id] is answered.
  String count(
    String id,
    num count, {
    Map<String, Object?>? params,
    String Function(Object? value)? valueToText,
  }) {
    final base = path(id);
    final language = TomResourceContext.current.language;
    final forms = <String>{
      if (count == 0) 'zero',
      TomPluralRules.categoryOf(count, language),
      'other',
    };
    for (final form in forms) {
      final key = '$base.$form';
      final found = provider.getTextOrNull(key);
      if (found == null) continue;
      final rendered = TomTextTemplate.renderTextOrNull(
        found,
        key: key,
        params: {...?params, 'count': count},
        lookup: provider.getTextOrNull,
        hierarchyLookup: provider.getHierarchyTextOrNull,
        valueToText: valueToText,
      );
      if (rendered != null) return rendered;
    }
    return base;
  }

  /// Whether a text exists for [id].
  bool exists(String id) => provider.exists(path(id));

  /// Runs [body] in the scope, so what it constructs (a nested component, a
  /// [TomTexts]) is under the same scope.
  T run<T>(T Function() body) => scope.runInScope(body);

  @override
  String toString() => 'TomTexts(${scopePath.isEmpty ? '<root>' : scopePath})';
}
