import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../resource_auth/tom_colors.dart';
import '../widget_base/tom_style_resolvers.dart';
import 'tom_state_style.dart';
import 'tom_theme.dart';

/// Replaces one role of a scheme.
typedef _SchemeRole = ColorScheme Function(ColorScheme scheme, Color color);

/// Merges a style into one role of a text theme.
typedef _TextRole = TextTheme Function(TextTheme theme, TextStyle style);

/// An application's theme as a resource: the values a `ThemeData`, its
/// `ColorScheme`, its `TextTheme` and a [TomTheme] are built from, kept in a
/// JSON file instead of code, so they can be changed (and overlaid per user
/// or tenant) without a new build.
///
/// The resource has one section per brightness and an optional section both
/// share:
///
/// ```json
/// {
///   "shared": { "visualDensity": "compact", "spacing": { "m": 12 } },
///   "light": {
///     "colorScheme": { "seed": "#FF2E6B5A", "error": "#FFB3261E" },
///     "textTheme": { "bodyMedium": { "fontSize": 13 } },
///     "tomTheme": { "readonly": { "opacity": 0.6 } }
///   },
///   "dark": { "colorScheme": { "seed": "#FF2E6B5A" } }
/// }
/// ```
///
/// A value is looked up by a dotted path in the brightness's section first,
/// then in `shared`; a missing value answers `null`, so the caller keeps its
/// own default. The keys the builders read:
///
/// - `colorScheme.seed` and any `ColorScheme` role (`primary`, `surface`,
///   `outlineVariant`, ...) — [colorScheme];
/// - `textTheme.<role>` (`bodyMedium`, `titleSmall`, ...), each a text style
///   map as [TomStyleResolvers.parseTextStyle] reads it — [textTheme];
/// - `visualDensity` — [themeData];
/// - `tomTheme.readonly` / `tomTheme.disabled` with `opacity`,
///   `absorbPointers` and `colorOverlay` — [tomTheme].
///
/// Everything else is the application's own: it reads its palettes, radii
/// and spacing with [color], [colors], [number] and [textStyle].
///
/// Colours are written as `#RRGGBB` / `#AARRGGBB` (alpha leads, as in
/// `Color(0x…)`), `rgb(...)`, an `int`, or a colour name (`mRed`, `cSystemBlue`,
/// a registered name), resolved through the installed [TomUIColors.adapter],
/// else through a [TomAllColorsAdapter] — so a theme reads without an adapter
/// installed.
///
/// [overlaidWith] lays an override file over the shipped resource, key by
/// key, which is how a user's or tenant's theme file changes single values.
class TomThemeResources {
  /// A theme over [resources] (the decoded JSON).
  const TomThemeResources(this.resources);

  /// A theme over the JSON text [source].
  factory TomThemeResources.fromJson(String source) =>
      TomThemeResources(_asMap(jsonDecode(source)) ?? const {});

  /// An empty theme: every lookup answers `null`, every builder its default.
  static const empty = TomThemeResources({});

  /// The resource's sections, as decoded.
  final Map<String, dynamic> resources;

  /// This theme with [overlay] laid over it: maps are merged key by key, any
  /// other value of [overlay] replaces the one here. A `null` overlay answers
  /// this theme.
  TomThemeResources overlaidWith(Map<String, dynamic>? overlay) =>
      overlay == null ? this : TomThemeResources(deepMerge(resources, overlay));

  /// [base] with [overlay] laid over it (see [overlaidWith]); neither is
  /// changed.
  static Map<String, dynamic> deepMerge(
    Map<String, dynamic> base,
    Map<String, dynamic> overlay,
  ) {
    final merged = Map<String, dynamic>.of(base);
    overlay.forEach((key, value) {
      final under = _asMap(merged[key]);
      final over = _asMap(value);
      merged[key] = under != null && over != null
          ? deepMerge(under, over)
          : value;
    });
    return merged;
  }

  /// The value at the dotted [path] for [brightness]: its section first,
  /// then `shared`; `null` when neither holds it.
  Object? value(Brightness brightness, String path) =>
      _lookup(resources[brightness.name], path) ??
      _lookup(resources['shared'], path);

  /// The colour at [path], or `null` when it is missing or no colour.
  Color? color(Brightness brightness, String path) =>
      parseColor(value(brightness, path));

  /// The list of colours at [path], or `null` when it is missing, empty or
  /// holds anything but colours.
  List<Color>? colors(Brightness brightness, String path) {
    final list = value(brightness, path);
    if (list is! List || list.isEmpty) return null;
    final parsed = list.map(parseColor).toList();
    return parsed.contains(null) ? null : parsed.cast<Color>();
  }

  /// The number at [path] as a `double`, or `null`.
  double? number(Brightness brightness, String path) {
    final found = value(brightness, path);
    return found is num ? found.toDouble() : null;
  }

  /// The text style at [path] (a map [TomStyleResolvers.parseTextStyle]
  /// reads; its colours resolved as [color] does), or `null`.
  TextStyle? textStyle(Brightness brightness, String path) =>
      parseTextStyle(_asMap(value(brightness, path)));

  /// The colour [raw] names (see the class documentation), or `null`.
  static Color? parseColor(Object? raw) {
    if (raw is int) return Color(raw);
    if (raw is! String) return null;
    return (TomUIColors.adapter ?? _namedColors).resolveColor(raw);
  }

  /// The text style [map] describes, its colours resolved as [parseColor]
  /// does, with `fontFamily` and `fontFamilyFallback` (a list) besides what
  /// [TomStyleResolvers.parseTextStyle] reads, or `null` when it describes
  /// none.
  static TextStyle? parseTextStyle(Map<String, dynamic>? map) {
    if (map == null) return null;
    final colours = {
      for (final key in _textStyleColourKeys)
        if (map.containsKey(key)) key: parseColor(map[key]),
    };
    final rest = Map<String, dynamic>.of(map)
      ..removeWhere((key, _) => colours.containsKey(key));
    final family = map['fontFamily'];
    final fallback = map['fontFamilyFallback'];
    final families = fallback is List ? fallback.whereType<String>() : null;
    final style = TomStyleResolvers.parseTextStyle(rest);
    if (style == null &&
        family is! String &&
        families == null &&
        colours.values.every((c) => c == null)) {
      return null;
    }
    return (style ?? const TextStyle()).copyWith(
      color: colours['color'],
      backgroundColor: colours['backgroundColor'],
      decorationColor: colours['decorationColor'],
      fontFamily: family is String ? family : null,
      fontFamilyFallback: families?.toList(),
    );
  }

  /// The colour scheme for [brightness]: from `colorScheme.seed` (else
  /// [fallbackSeed]) as `ColorScheme.fromSeed` makes it, with every role the
  /// resource names replaced.
  ColorScheme colorScheme(
    Brightness brightness, {
    Color fallbackSeed = Colors.blue,
  }) {
    var scheme = ColorScheme.fromSeed(
      seedColor: color(brightness, 'colorScheme.seed') ?? fallbackSeed,
      brightness: brightness,
    );
    for (final role in _schemeRoles.entries) {
      final roleColour = color(brightness, 'colorScheme.${role.key}');
      if (roleColour != null) scheme = role.value(scheme, roleColour);
    }
    return scheme;
  }

  /// [base] with each `textTheme.<role>` the resource names merged into its
  /// role.
  TextTheme textTheme(Brightness brightness, TextTheme base) {
    var theme = base;
    for (final role in _textRoles.entries) {
      final style = textStyle(brightness, 'textTheme.${role.key}');
      if (style != null) theme = role.value(theme, style);
    }
    return theme;
  }

  /// The `ThemeData` for [brightness]: [colorScheme], its `visualDensity`
  /// and [textTheme] over Material's typography. The application adds its
  /// component themes to the result with `copyWith`.
  ThemeData themeData(
    Brightness brightness, {
    Color fallbackSeed = Colors.blue,
  }) {
    final base = ThemeData(
      colorScheme: colorScheme(brightness, fallbackSeed: fallbackSeed),
      brightness: brightness,
      visualDensity: TomStyleResolvers.parseVisualDensity(
        value(brightness, 'visualDensity'),
      ),
    );
    return base.copyWith(textTheme: textTheme(brightness, base.textTheme));
  }

  /// The [TomTheme] for [brightness]: `tomTheme.readonly` and
  /// `tomTheme.disabled`, each falling back to the framework's default.
  TomTheme tomTheme(Brightness brightness) => TomTheme(
    readonlyStyle: _stateStyle(
      brightness,
      'tomTheme.readonly',
      TomStateStyle.readonly,
    ),
    disabledStyle: _stateStyle(
      brightness,
      'tomTheme.disabled',
      TomStateStyle.disabled,
    ),
  );

  TomStateStyle _stateStyle(
    Brightness brightness,
    String path,
    TomStateStyle fallback,
  ) {
    final opacity = number(brightness, '$path.opacity');
    final absorb = value(brightness, '$path.absorbPointers');
    final overlay = color(brightness, '$path.colorOverlay');
    if (opacity == null && absorb is! bool && overlay == null) return fallback;
    return TomStateStyle(
      opacity: (opacity ?? fallback.opacity).clamp(0.0, 1.0),
      absorbPointers: absorb is bool ? absorb : fallback.absorbPointers,
      colorOverlay: overlay ?? fallback.colorOverlay,
    );
  }

  static Object? _lookup(Object? section, String path) {
    Object? node = section;
    for (final key in path.split('.')) {
      final map = _asMap(node);
      if (map == null) return null;
      node = map[key];
    }
    return node;
  }

  static Map<String, dynamic>? _asMap(Object? value) =>
      value is Map ? value.cast<String, dynamic>() : null;

  static final TomUIColorAdapter _namedColors = TomAllColorsAdapter();

  static const _textStyleColourKeys = [
    'color',
    'backgroundColor',
    'decorationColor',
  ];

  static final Map<String, _SchemeRole> _schemeRoles = {
    'primary': (s, c) => s.copyWith(primary: c),
    'onPrimary': (s, c) => s.copyWith(onPrimary: c),
    'primaryContainer': (s, c) => s.copyWith(primaryContainer: c),
    'onPrimaryContainer': (s, c) => s.copyWith(onPrimaryContainer: c),
    'secondary': (s, c) => s.copyWith(secondary: c),
    'onSecondary': (s, c) => s.copyWith(onSecondary: c),
    'secondaryContainer': (s, c) => s.copyWith(secondaryContainer: c),
    'onSecondaryContainer': (s, c) => s.copyWith(onSecondaryContainer: c),
    'tertiary': (s, c) => s.copyWith(tertiary: c),
    'onTertiary': (s, c) => s.copyWith(onTertiary: c),
    'tertiaryContainer': (s, c) => s.copyWith(tertiaryContainer: c),
    'onTertiaryContainer': (s, c) => s.copyWith(onTertiaryContainer: c),
    'error': (s, c) => s.copyWith(error: c),
    'onError': (s, c) => s.copyWith(onError: c),
    'errorContainer': (s, c) => s.copyWith(errorContainer: c),
    'onErrorContainer': (s, c) => s.copyWith(onErrorContainer: c),
    'surface': (s, c) => s.copyWith(surface: c),
    'onSurface': (s, c) => s.copyWith(onSurface: c),
    'onSurfaceVariant': (s, c) => s.copyWith(onSurfaceVariant: c),
    'surfaceContainerLowest': (s, c) => s.copyWith(surfaceContainerLowest: c),
    'surfaceContainerLow': (s, c) => s.copyWith(surfaceContainerLow: c),
    'surfaceContainer': (s, c) => s.copyWith(surfaceContainer: c),
    'surfaceContainerHigh': (s, c) => s.copyWith(surfaceContainerHigh: c),
    'surfaceContainerHighest': (s, c) => s.copyWith(surfaceContainerHighest: c),
    'surfaceTint': (s, c) => s.copyWith(surfaceTint: c),
    'outline': (s, c) => s.copyWith(outline: c),
    'outlineVariant': (s, c) => s.copyWith(outlineVariant: c),
    'shadow': (s, c) => s.copyWith(shadow: c),
    'scrim': (s, c) => s.copyWith(scrim: c),
    'inverseSurface': (s, c) => s.copyWith(inverseSurface: c),
    'onInverseSurface': (s, c) => s.copyWith(onInverseSurface: c),
    'inversePrimary': (s, c) => s.copyWith(inversePrimary: c),
  };

  static TextStyle? _merged(TextStyle? base, TextStyle style) =>
      base?.merge(style) ?? style;

  static final Map<String, _TextRole> _textRoles = {
    'displayLarge': (t, s) =>
        t.copyWith(displayLarge: _merged(t.displayLarge, s)),
    'displayMedium': (t, s) =>
        t.copyWith(displayMedium: _merged(t.displayMedium, s)),
    'displaySmall': (t, s) =>
        t.copyWith(displaySmall: _merged(t.displaySmall, s)),
    'headlineLarge': (t, s) =>
        t.copyWith(headlineLarge: _merged(t.headlineLarge, s)),
    'headlineMedium': (t, s) =>
        t.copyWith(headlineMedium: _merged(t.headlineMedium, s)),
    'headlineSmall': (t, s) =>
        t.copyWith(headlineSmall: _merged(t.headlineSmall, s)),
    'titleLarge': (t, s) => t.copyWith(titleLarge: _merged(t.titleLarge, s)),
    'titleMedium': (t, s) => t.copyWith(titleMedium: _merged(t.titleMedium, s)),
    'titleSmall': (t, s) => t.copyWith(titleSmall: _merged(t.titleSmall, s)),
    'bodyLarge': (t, s) => t.copyWith(bodyLarge: _merged(t.bodyLarge, s)),
    'bodyMedium': (t, s) => t.copyWith(bodyMedium: _merged(t.bodyMedium, s)),
    'bodySmall': (t, s) => t.copyWith(bodySmall: _merged(t.bodySmall, s)),
    'labelLarge': (t, s) => t.copyWith(labelLarge: _merged(t.labelLarge, s)),
    'labelMedium': (t, s) => t.copyWith(labelMedium: _merged(t.labelMedium, s)),
    'labelSmall': (t, s) => t.copyWith(labelSmall: _merged(t.labelSmall, s)),
  };
}
