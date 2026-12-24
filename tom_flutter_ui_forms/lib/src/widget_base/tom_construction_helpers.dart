import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

import '../resource_auth/tom_colors.dart';
import '../resource_auth/tom_icons.dart';
import 'tom_node_base.dart';
import 'tom_scope_path.dart';
import 'tom_style_resolvers.dart';

/// Single entry point for all resource resolution in Tom UI.
///
/// All methods accept an optional [suffix] that is appended to [basePath]
/// with a dot separator. When [suffix] is empty, [basePath] is used as-is.
///
/// Two usage patterns:
/// ```dart
/// // Full pre-resolved path (construction helpers):
/// TomCtr.text('$_path.label')
///
/// // Base path + suffix (widget build methods):
/// TomCtr.textOrNull(basePath, 'label')
/// ```
///
/// Most accessors come in one form and answer `null` to a missing resource.
/// Some come in two, the second named `…OrFail` and throwing instead. Which
/// accessors those are is a rule rather than a history: **an accessor gets an
/// `…OrFail` when the resource it reads can be a widget's only source for a
/// required parameter that has no default.**
///
/// That admits [textOrFail], [colorOrFail], [iconOrFail], [doubleOrFail] and
/// [intOrFail], and excludes the rest for two distinct reasons. [boolVal] and
/// [edgeInsets] read parameters Flutter always defaults, so a resource
/// *overrides* a value rather than supplying one and its absence is never a
/// failure. [value], [list] and [map] are raw escape hatches: this class is
/// not told what a caller means to do with a `List`, so it cannot decide what
/// "unusable" would be.
///
/// `doc/widget_base.md` states the rule for readers and
/// `test/widget_base/tom_ctr_helpers_test.dart` holds the class to it.
class TomCtr {
  TomCtr._();

  static TomTextResourceProvider get _provider =>
      TomTextResourceProvider.getAppResources();

  /// Builds a resource key from [basePath] and optional [suffix].
  static String _key(String basePath, String suffix) {
    if (suffix.isEmpty) return basePath;
    return '$basePath.$suffix';
  }

  // ===========================================================================
  // Path Resolution (called once in constructor)
  // ===========================================================================

  /// Builds the full canonical path from scope and tomId.
  ///
  /// Call this once in the constructor and store the result.
  /// Returns `<scopePath>.<tomId>` or just `tomId` if scope path is empty.
  /// Returns `null` if tomId is null.
  ///
  /// This forwards to [TomScopePath.resolve], which is where the rule lives —
  /// [TomNodeBase] needs the path in an initialiser list and cannot reach
  /// `TomCtr` without inverting the module hierarchy. The forwarder stays
  /// because this is where the widgets already look for path helpers, and
  /// because a one-line delegation cannot drift from what it delegates to.
  static String? resolvePath(String? tomId, [TomScope? scope]) =>
      TomScopePath.resolve(tomId, scope);

  // ===========================================================================
  // Text Resolution
  // ===========================================================================

  /// Resolves text from resources.
  ///
  /// Returns resolved text, or empty string if [basePath] is null.
  /// If no resource is found, returns the key as a development indicator.
  ///
  /// The text is rendered in the kernel's text language ([TomTextTemplate]):
  /// [params] fill its `${name}` parameters, and imports (`@{.sibling}`)
  /// start from the text's own key.
  static String text(
    String? basePath, [
    String suffix = '',
    Map<String, Object?>? params,
  ]) {
    if (basePath == null) return '';
    final key = _key(basePath, suffix);
    return _render(key, _provider.getText(key), params);
  }

  /// Resolves text from resources, returning null if no resource (also for a
  /// deferred reference none of whose alternatives exists). The text is
  /// rendered with [params] as [text] renders it.
  static String? textOrNull(
    String? basePath, [
    String suffix = '',
    Map<String, Object?>? params,
  ]) {
    if (basePath == null) return null;
    final key = _key(basePath, suffix);
    final found = _provider.getTextOrNull(key);
    if (found == null) return null;
    // A deferred reference (`@ref:…${x}`) that finds nothing is a text that
    // does not exist.
    return TomTextTemplate.renderTextOrNull(
      found,
      key: key,
      params: params,
      lookup: _provider.getTextOrNull,
      hierarchyLookup: _provider.getHierarchyTextOrNull,
    );
  }

  /// [source], the text stored under [key], rendered with [params]. A text
  /// without a marker is answered as it is.
  static String _render(
    String key,
    String source,
    Map<String, Object?>? params,
  ) => TomTextTemplate.renderText(
    source,
    key: key,
    params: params,
    lookup: _provider.getTextOrNull,
    hierarchyLookup: _provider.getHierarchyTextOrNull,
  );

  /// Resolves a required text resource.
  ///
  /// Throws [StateError] if [basePath] is null.
  /// If tomId is set but no resource exists, returns the key for development
  /// visibility.
  ///
  /// Pass [supersededBy] when the caller offers a widget slot that renders
  /// *instead of* this text (e.g. `title` beside `titleText`). A non-null
  /// widget makes the text unread, so demanding a resource for it would reject
  /// a perfectly complete widget; the result is then the unused empty string.
  /// Omitting [supersededBy] keeps the text unconditionally required.
  ///
  /// The text is rendered with [params] as [text] renders it; the key
  /// answered for a missing resource is returned as it is.
  static String textOrFail(
    String? basePath,
    String suffix, {
    Widget? supersededBy,
    Map<String, Object?>? params,
  }) {
    if (supersededBy != null) return '';
    if (basePath == null) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a tomId for '
        'resource lookup.',
      );
    }
    final key = _key(basePath, suffix);
    if (!_provider.exists(key) && !_provider.existsObject(key)) {
      return key;
    }
    return _render(key, _provider.getText(key), params);
  }

  // ===========================================================================
  // Existence Check
  // ===========================================================================

  /// Whether a resource exists for [basePath] + [suffix].
  static bool exists(String? basePath, [String suffix = '']) {
    if (basePath == null) return false;
    final key = _key(basePath, suffix);
    return _provider.exists(key) || _provider.existsObject(key);
  }

  // ===========================================================================
  // Color Resolution
  // ===========================================================================

  /// Resolves a color from resources.
  ///
  /// The resource value should be a color name (e.g., "mRed", "cSystemBlue")
  /// or hex string (e.g., "#FF5733") that [TomUIColors] can resolve.
  static Color? color(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    if (value == null) return null;
    if (value is String) return TomUIColors.resolveColor(value);
    if (value is int) return Color(value);
    return null;
  }

  /// Resolves a required color from resources.
  ///
  /// Throws [StateError] if [basePath] is null, no resource exists,
  /// or the value cannot be parsed as a color.
  static Color colorOrFail(String? basePath, String suffix) {
    if (basePath == null) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a tomId for '
        'resource lookup.',
      );
    }
    final key = _key(basePath, suffix);
    if (!_provider.exists(key) && !_provider.existsObject(key)) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a color '
        'resource value at $key.',
      );
    }
    final value = _provider.getObjectOrNull(key);
    if (value == null) {
      throw StateError('Resource $key must be a valid color.');
    }
    Color? result;
    if (value is String) result = TomUIColors.resolveColor(value);
    if (value is int) result = Color(value);
    if (result == null) {
      throw StateError('Resource $key must be a valid color.');
    }
    return result;
  }

  // ===========================================================================
  // Icon Resolution
  // ===========================================================================

  /// Resolves an icon from resources.
  ///
  /// The resource value should be an icon name (e.g., "mAdd", "mSettings")
  /// that [TomUIIcons] can resolve.
  static IconData? icon(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    if (value == null) return null;
    if (value is String) return TomUIIcons.resolveIcon(value);
    return null;
  }

  /// Resolves a required icon from resources.
  ///
  /// Throws [StateError] if [basePath] is null, no resource exists, or the
  /// value is not a name [TomUIIcons] can resolve.
  ///
  /// Use this wherever the icon *is* the widget — an icon-only button has
  /// nothing else to render, so a missing one leaves a control that is
  /// present, tappable and blank. [icon] is the right accessor for the other
  /// case, where an icon sits beside a label and its absence just means no
  /// icon.
  ///
  /// The three exits matter more here than elsewhere: a bundle naming an icon
  /// that does not exist and a bundle naming none at all are indistinguishable
  /// through [icon], which answers `null` to both.
  static IconData iconOrFail(String? basePath, String suffix) {
    if (basePath == null) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a tomId for '
        'resource lookup.',
      );
    }
    final key = _key(basePath, suffix);
    if (!_provider.exists(key) && !_provider.existsObject(key)) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or an icon '
        'resource value at $key.',
      );
    }
    final result = icon(basePath, suffix);
    if (result == null) {
      throw StateError(
        'Resource $key must name an icon the installed TomUIIcons adapter '
        'can resolve.',
      );
    }
    return result;
  }

  // ===========================================================================
  // Numeric Resolution
  // ===========================================================================

  /// Resolves a double from resources.
  ///
  /// Accepts double, int, or parseable string values.
  static double? doubleVal(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    if (value == null) return null;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  /// Resolves a required double from resources.
  ///
  /// Throws [StateError] if [basePath] is null, no resource exists,
  /// or the value is not numeric.
  static double doubleOrFail(String? basePath, String suffix) {
    if (basePath == null) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a tomId for '
        'resource lookup.',
      );
    }
    final key = _key(basePath, suffix);
    if (!_provider.exists(key) && !_provider.existsObject(key)) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a numeric '
        'resource value at $key.',
      );
    }
    final result = doubleVal(basePath, suffix);
    if (result == null) {
      throw StateError('Resource $key must be numeric.');
    }
    return result;
  }

  /// Resolves an int from resources.
  ///
  /// Accepts int, double (truncated), or any numeric string. A fractional
  /// string truncates exactly as the equivalent number does — `'3.7'` and
  /// `3.7` both read as `3` — so a bundle that quotes its numbers, as YAML
  /// and env-derived bundles routinely do, resolves the same as one that does
  /// not. Anything that is not a number at all resolves to `null`.
  static int? intVal(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    if (value == null) return null;
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) {
      return int.tryParse(value) ?? double.tryParse(value)?.toInt();
    }
    return null;
  }

  /// Resolves a required int from resources.
  ///
  /// Throws [StateError] if [basePath] is null, no resource exists,
  /// or the value is not numeric.
  static int intOrFail(String? basePath, String suffix) {
    if (basePath == null) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a tomId for '
        'resource lookup.',
      );
    }
    final key = _key(basePath, suffix);
    if (!_provider.exists(key) && !_provider.existsObject(key)) {
      throw StateError(
        'Tom widget requires either an explicit $suffix or a numeric '
        'resource value at $key.',
      );
    }
    final result = intVal(basePath, suffix);
    if (result == null) {
      throw StateError('Resource $key must be an int.');
    }
    return result;
  }

  // ===========================================================================
  // Bool Resolution
  // ===========================================================================

  /// Resolves a bool from resources.
  ///
  /// Accepts bool values or string "true"/"false".
  static bool? boolVal(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    if (value == null) return null;
    if (value is bool) return value;
    if (value is String) {
      if (value.toLowerCase() == 'true') return true;
      if (value.toLowerCase() == 'false') return false;
    }
    return null;
  }

  // ===========================================================================
  // EdgeInsets Resolution
  // ===========================================================================

  /// Resolves EdgeInsets from resources.
  ///
  /// Accepts:
  /// - A single number for uniform insets
  /// - An array \[all\], \[horizontal, vertical\], or \[left, top, right, bottom\]
  /// - A map with keys: "all", "horizontal", "vertical", "left", "top", "right", "bottom"
  ///
  /// Returns `null` when the resource is absent, is of a shape the parser does
  /// not read, or holds nothing usable — `{'all': 'x'}` is a typo, not a
  /// padding of zero, so `edgeInsets(path, 'pad') ?? fallback` reaches its
  /// fallback rather than rendering flush to the edge.
  ///
  /// The value-to-object step is [TomStyleResolvers.parseEdgeInsets], which is
  /// also what the `contentPadding` key of a decoration map goes through — one
  /// implementation, so the two cannot read a resource differently.
  static EdgeInsets? edgeInsets(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final value = _provider.getObjectOrNull(_key(basePath, suffix));
    return TomStyleResolvers.parseEdgeInsets(value);
  }

  // ===========================================================================
  // Generic Value Resolution
  // ===========================================================================

  /// Resolves any value from resources.
  static dynamic value(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    return _provider.getObjectOrNull(_key(basePath, suffix));
  }

  /// Resolves a list from resources.
  ///
  /// Returns `null` if no resource found or the resource is not a list.
  static List<dynamic>? list(String? basePath, [String suffix = '']) {
    final v = value(basePath, suffix);
    if (v is List) return v;
    return null;
  }

  /// Resolves a map from resources.
  ///
  /// Returns `null` if no resource is found, or if the resource is a value
  /// this cannot hand back as a `Map<String, dynamic>` — including a `Map`
  /// with non-String keys, which reads as absent rather than throwing. A
  /// bundle decoded from JSON always satisfies the type; one built by hand
  /// has to keep its keys Strings.
  static Map<String, dynamic>? map(String? basePath, [String suffix = '']) {
    final v = value(basePath, suffix);
    if (v is Map<String, dynamic>) return v;
    return null;
  }

  // ===========================================================================
  // TextStyle Resolution
  // ===========================================================================

  /// Resolves a [TextStyle] from a sub-tree under [basePath] + [suffix].
  ///
  /// Reads the following keys (all optional):
  /// - `fontSize` (double)
  /// - `fontWeight` (string: "w100".."w900" / "normal" / "bold" in any case,
  ///   or int 100..900 — see [TomStyleResolvers.parseFontWeight])
  /// - `fontFamily` (string)
  /// - `color` (color resolvable via [color])
  /// - `letterSpacing` (double)
  /// - `fontStyle` (string: "normal" | "italic")
  ///
  /// Returns `null` if [basePath] is null or no child key contributes
  /// anything. Missing fields are left unset on the returned [TextStyle].
  static TextStyle? textStyle(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final key = _key(basePath, suffix);
    final fontSize = doubleVal(key, 'fontSize');
    final fontWeight = TomStyleResolvers.parseFontWeight(
      value(key, 'fontWeight'),
    );
    final fontFamily = textOrNull(key, 'fontFamily');
    final c = color(key, 'color');
    final letterSpacing = doubleVal(key, 'letterSpacing');
    final fontStyleStr = textOrNull(key, 'fontStyle');
    final fontStyle = fontStyleStr == null
        ? null
        : (fontStyleStr == 'italic' ? FontStyle.italic : FontStyle.normal);

    if (fontSize == null &&
        fontWeight == null &&
        fontFamily == null &&
        c == null &&
        letterSpacing == null &&
        fontStyle == null) {
      return null;
    }
    return TextStyle(
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontFamily: fontFamily,
      color: c,
      letterSpacing: letterSpacing,
      fontStyle: fontStyle,
    );
  }

  // ===========================================================================
  // InputBorder Resolution
  // ===========================================================================

  /// Resolves an [InputBorder] from a sub-tree under [basePath] + [suffix].
  ///
  /// Reads:
  /// - `kind` (string: "outline" | "underline" | "none") — default "outline"
  /// - `width` (double) — default 1.0
  /// - `radius` (double) — default 4.0 (outline only)
  /// - `color` (color resolvable via [color])
  ///
  /// Returns `null` if no `kind` key is present (i.e. nothing to build).
  static InputBorder? inputBorder(String? basePath, [String suffix = '']) {
    if (basePath == null) return null;
    final key = _key(basePath, suffix);
    final kind = textOrNull(key, 'kind');
    if (kind == null) return null;
    final width = doubleVal(key, 'width') ?? 1.0;
    final c = color(key, 'color');
    final side = BorderSide(color: c ?? const Color(0xFF000000), width: width);
    switch (kind) {
      case 'none':
        return InputBorder.none;
      case 'underline':
        return UnderlineInputBorder(borderSide: side);
      case 'outline':
      default:
        final radius = doubleVal(key, 'radius') ?? 4.0;
        return OutlineInputBorder(
          borderSide: side,
          borderRadius: BorderRadius.all(Radius.circular(radius)),
        );
    }
  }

  // ===========================================================================
  // WidgetStateProperty<Color> Resolution
  // ===========================================================================

  /// The recognised state names, **in precedence order, highest first**.
  ///
  /// A control is routinely in several widget states at once — a pointer
  /// resting on a disabled button reports `hovered` and `disabled` together —
  /// and [widgetStateColor] must answer with exactly one colour. This list is
  /// the tie-break, and its order is the whole of it: the first entry whose
  /// state is present wins.
  ///
  /// Conditions outrank interactions. Being unavailable or invalid is a fact
  /// about the control, and a passing pointer must not paint over it. Within
  /// the interactions the more committed act wins: a drag is a press that went
  /// somewhere, a press is a stronger statement of intent than focus, and
  /// focus — which the user chose and which persists — is stronger than hover,
  /// which is wherever the pointer happens to be. `scrolledUnder` is last
  /// because it describes a position rather than the control.
  ///
  /// Two of these differ from Material's own resolvers, deliberately.
  /// Flutter's button defaults rank `hovered` above `focused` and do not rank
  /// `error` at all; a Tom widget favours the state the user committed to and
  /// treats validity as a condition, on the reasoning above.
  ///
  /// `tom_ctr_helpers_test.dart` restates this order independently and asserts
  /// each rank against the one below it, so reordering the list here without
  /// meaning to fails the suite rather than changing the contract in silence.
  static const _statePrecedence = <String, WidgetState>{
    'disabled': WidgetState.disabled,
    'error': WidgetState.error,
    'dragged': WidgetState.dragged,
    'pressed': WidgetState.pressed,
    'selected': WidgetState.selected,
    'focused': WidgetState.focused,
    'hovered': WidgetState.hovered,
    'scrolledUnder': WidgetState.scrolledUnder,
  };

  /// Resolves a [WidgetStateProperty] of [Color] from resources.
  ///
  /// Reads the flat default color at [basePath] + [suffix], and per-state
  /// overrides at sibling keys `<path>.states.<stateName>`. Recognised state
  /// names: `hovered`, `focused`, `pressed`, `selected`, `disabled`,
  /// `error`, `dragged`, `scrolledUnder`. Missing states fall back to the
  /// default.
  ///
  /// When the control is in several states at once, the resolved colour is the
  /// one for the highest-ranked state the bundle actually defines, ranked by
  /// [_statePrecedence]: `disabled` > `error` > `dragged` > `pressed` >
  /// `selected` > `focused` > `hovered` > `scrolledUnder`. Ranking applies
  /// only among defined states — a bundle that colours `hovered` and not
  /// `disabled` paints a hovered-and-disabled control with the hover colour,
  /// because the higher rank is absent rather than losing.
  ///
  /// Returns `null` when neither the default nor any state override is
  /// present.
  static WidgetStateProperty<Color>? widgetStateColor(
    String? basePath, [
    String suffix = '',
  ]) {
    if (basePath == null) return null;
    final flatKey = _key(basePath, suffix);
    final defaultColor = color(flatKey);
    // A list rather than a map: the order carries the meaning here, and a map
    // that must be iterated in insertion order to be correct says nothing
    // about that requirement in its own type.
    final ranked = <MapEntry<WidgetState, Color>>[];
    for (final entry in _statePrecedence.entries) {
      final c = color('$flatKey.states', entry.key);
      if (c != null) ranked.add(MapEntry(entry.value, c));
    }
    if (defaultColor == null && ranked.isEmpty) return null;
    return WidgetStateProperty.resolveWith<Color>((states) {
      for (final entry in ranked) {
        if (states.contains(entry.key)) return entry.value;
      }
      return defaultColor ?? const Color(0xFF000000);
    });
  }

  // ===========================================================================
  // Breakpointed Resolution
  // ===========================================================================

  /// Resolves a breakpointed `(value, overrides)` pair from resources.
  ///
  /// Reads the flat default at [basePath] + [suffix], and an overrides list
  /// at sibling key `<path>.breakpoints`. The overrides are expected to be a
  /// JSON array of `[minWidth, value]` pairs.
  ///
  /// [read] parses a raw value (from the default key or from a breakpoint
  /// pair's second element) into `T`. It receives the raw resource value
  /// (which may be a String, num, bool, Map, or List depending on the
  /// underlying resource). Parsers that cannot interpret a given raw value
  /// should return `null`; such entries are dropped from the overrides list.
  ///
  /// Returns `null` if [basePath] is null or neither the default nor the
  /// breakpoints key is present.
  static (T? value, List<(double, T)> overrides)? breakpointed<T>(
    String? basePath,
    T? Function(dynamic raw) read, [
    String suffix = '',
  ]) {
    if (basePath == null) return null;
    final flatKey = _key(basePath, suffix);
    final rawDefault = _provider.getObjectOrNull(flatKey);
    final rawOverrides = _provider.getObjectOrNull('$flatKey.breakpoints');
    if (rawDefault == null && rawOverrides == null) return null;

    final defaultValue = rawDefault == null ? null : read(rawDefault);
    final overrides = <(double, T)>[];
    if (rawOverrides is List) {
      for (final entry in rawOverrides) {
        if (entry is! List || entry.length < 2) continue;
        final minW = entry[0];
        if (minW is! num) continue;
        final parsed = read(entry[1]);
        if (parsed == null) continue;
        overrides.add((minW.toDouble(), parsed));
      }
      overrides.sort((a, b) => a.$1.compareTo(b.$1));
    }
    return (defaultValue, overrides);
  }

  /// Helper for building a child tomId from parent tomId.
  ///
  /// Returns `'$tomId.$suffix'` if tomId is not null, otherwise null.
  static String? childTomId(String? tomId, String suffix) {
    return tomId != null ? '$tomId.$suffix' : null;
  }
}
