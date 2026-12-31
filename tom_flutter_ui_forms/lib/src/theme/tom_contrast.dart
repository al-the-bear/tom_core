/// Colour contrast after WCAG 2.2: the contrast ratio of two colours, a
/// report of a colour scheme's text/background pairs against level AA, and
/// the derivation of a dark and a high-contrast scheme that keep it.
///
/// A ratio is `(L1 + 0.05) / (L2 + 0.05)` of the two relative luminances
/// (WCAG 2.2, *contrast ratio*), from 1:1 to 21:1. Level AA asks 4.5:1 for
/// text (success criterion 1.4.3) and 3:1 for large text and for the parts of
/// a control a user must see to use it (1.4.11); level AAA asks 7:1 for text
/// (1.4.6). A foreground that is not opaque is composited over its
/// background first, as the screen shows it.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// A WCAG conformance level for contrast.
enum TomContrastLevel {
  /// 4.5:1 for text, 3:1 for large text and control boundaries.
  aa,

  /// 7:1 for text, 4.5:1 for large text and control boundaries.
  aaa;

  /// The ratio text needs at this level.
  double get text => this == aa ? 4.5 : 7.0;

  /// The ratio large text and the visible parts of a control need.
  double get nonText => this == aa ? 3.0 : 4.5;
}

/// What a colour pair is used for, which decides the ratio it needs.
enum TomContrastUse {
  /// Body text on its background.
  text,

  /// A control's boundary, an icon a user must see, or large text.
  nonText,
}

/// One checked colour pair.
class TomContrastCheck {
  /// [name]'s [foreground] on [background], used for [use], judged at
  /// [level].
  TomContrastCheck({
    required this.name,
    required this.foreground,
    required this.background,
    required this.use,
    required this.level,
  }) : ratio = TomContrast.ratio(foreground, background);

  /// The pair's name, e.g. `onPrimary/primary`.
  final String name;

  /// The foreground colour.
  final Color foreground;

  /// The background colour.
  final Color background;

  /// What the pair is used for.
  final TomContrastUse use;

  /// The level it is judged at.
  final TomContrastLevel level;

  /// The contrast ratio, 1 to 21.
  final double ratio;

  /// The ratio the pair needs.
  double get required =>
      use == TomContrastUse.text ? level.text : level.nonText;

  /// Whether the pair meets [required].
  bool get passes => ratio >= required;

  @override
  String toString() =>
      '$name ${ratio.toStringAsFixed(2)}:1 '
      '(needs ${required.toStringAsFixed(1)}:1) ${passes ? 'passes' : 'FAILS'}';
}

/// The contrast of a colour scheme's pairs at one level.
class TomContrastReport {
  /// The report of [checks] at [level].
  const TomContrastReport(this.level, this.checks);

  /// The level the pairs were judged at.
  final TomContrastLevel level;

  /// Every checked pair.
  final List<TomContrastCheck> checks;

  /// The pairs that fail.
  List<TomContrastCheck> get failures => [
    for (final c in checks)
      if (!c.passes) c,
  ];

  /// Whether every pair passes.
  bool get passes => failures.isEmpty;

  @override
  String toString() => [
    'Contrast at WCAG ${level.name.toUpperCase()}: '
        '${passes ? 'passes' : '${failures.length} of ${checks.length} pairs fail'}',
    for (final c in checks) '  $c',
  ].join('\n');
}

/// Contrast ratios and the derivations that keep them — see the library
/// documentation.
abstract final class TomContrast {
  /// The contrast ratio of [foreground] on [background], 1 to 21; a
  /// foreground that is not opaque is composited over the background.
  static double ratio(Color foreground, Color background) {
    final shown = foreground.a < 1.0
        ? Color.alphaBlend(foreground, background)
        : foreground;
    final a = shown.computeLuminance();
    final b = background.computeLuminance();
    final lighter = math.max(a, b);
    final darker = math.min(a, b);
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// The pairs of [scheme] a screen draws text or controls with:
  /// `(name, foreground, background, use)`.
  static List<(String, Color, Color, TomContrastUse)> pairsOf(
    ColorScheme scheme,
  ) => [
    (
      'onPrimary/primary',
      scheme.onPrimary,
      scheme.primary,
      TomContrastUse.text,
    ),
    (
      'onPrimaryContainer/primaryContainer',
      scheme.onPrimaryContainer,
      scheme.primaryContainer,
      TomContrastUse.text,
    ),
    (
      'onSecondary/secondary',
      scheme.onSecondary,
      scheme.secondary,
      TomContrastUse.text,
    ),
    (
      'onSecondaryContainer/secondaryContainer',
      scheme.onSecondaryContainer,
      scheme.secondaryContainer,
      TomContrastUse.text,
    ),
    (
      'onTertiary/tertiary',
      scheme.onTertiary,
      scheme.tertiary,
      TomContrastUse.text,
    ),
    (
      'onTertiaryContainer/tertiaryContainer',
      scheme.onTertiaryContainer,
      scheme.tertiaryContainer,
      TomContrastUse.text,
    ),
    ('onError/error', scheme.onError, scheme.error, TomContrastUse.text),
    (
      'onErrorContainer/errorContainer',
      scheme.onErrorContainer,
      scheme.errorContainer,
      TomContrastUse.text,
    ),
    (
      'onSurface/surface',
      scheme.onSurface,
      scheme.surface,
      TomContrastUse.text,
    ),
    (
      'onSurfaceVariant/surface',
      scheme.onSurfaceVariant,
      scheme.surface,
      TomContrastUse.text,
    ),
    (
      'onSurface/surfaceContainerHighest',
      scheme.onSurface,
      scheme.surfaceContainerHighest,
      TomContrastUse.text,
    ),
    (
      'onInverseSurface/inverseSurface',
      scheme.onInverseSurface,
      scheme.inverseSurface,
      TomContrastUse.text,
    ),
    // A text button and a link draw their label in the primary colour; an
    // error message in the error colour.
    ('primary/surface', scheme.primary, scheme.surface, TomContrastUse.text),
    ('error/surface', scheme.error, scheme.surface, TomContrastUse.text),
    // A field's border and a checkbox's box.
    ('outline/surface', scheme.outline, scheme.surface, TomContrastUse.nonText),
  ];

  /// The report of [scheme]'s pairs at [level] (AA unless given).
  static TomContrastReport report(
    ColorScheme scheme, {
    TomContrastLevel level = TomContrastLevel.aa,
  }) => TomContrastReport(level, [
    for (final (name, fg, bg, use) in pairsOf(scheme))
      TomContrastCheck(
        name: name,
        foreground: fg,
        background: bg,
        use: use,
        level: level,
      ),
  ]);

  /// [foreground], made lighter or darker — keeping its hue — until it
  /// reaches [minimum] on [background]; black or white when no shade of it
  /// does. A foreground that already reaches it is answered as it is.
  static Color ensure(Color foreground, Color background, double minimum) {
    if (ratio(foreground, background) >= minimum) return foreground;
    final hsl = HSLColor.fromColor(foreground.withValues(alpha: 1.0));
    // Lighter on a dark background, darker on a light one: the direction
    // with the larger reachable contrast.
    final towardsLight =
        ratio(Colors.white, background) >= ratio(Colors.black, background);
    for (var step = 1; step <= 100; step++) {
      final lightness = towardsLight
          ? hsl.lightness + (1 - hsl.lightness) * step / 100
          : hsl.lightness * (1 - step / 100);
      final candidate = hsl.withLightness(lightness.clamp(0.0, 1.0)).toColor();
      if (ratio(candidate, background) >= minimum) return candidate;
    }
    return towardsLight ? Colors.white : Colors.black;
  }

  /// [scheme] with every pair of [pairsOf] brought to [level]: each
  /// foreground made lighter or darker ([ensure]); a background is kept
  /// unless no shade of the foreground reaches the ratio on it (white text on
  /// a mid-tone at AAA), and is then moved away from the foreground too.
  /// Pairs that share a colour are satisfied together.
  static ColorScheme enforce(
    ColorScheme scheme, {
    TomContrastLevel level = TomContrastLevel.aa,
  }) {
    var s = scheme;
    double need(TomContrastUse use) =>
        use == TomContrastUse.text ? level.text : level.nonText;
    Color fix(Color fg, Color bg, TomContrastUse use) =>
        ensure(fg, bg, need(use));
    // A foreground and its background, the background moved only when the
    // foreground alone cannot reach the ratio.
    (Color, Color) pair(Color fg, Color bg) {
      final minimum = level.text;
      final shown = ensure(fg, bg, minimum);
      if (ratio(shown, bg) >= minimum) return (shown, bg);
      final moved = ensure(bg, shown, minimum);
      return (ensure(shown, moved, minimum), moved);
    }

    // Three passes: a colour fixed for one pair may be checked against a
    // second one (onSurface on surface and on the highest container; primary
    // as a background and as text on the surface).
    for (var pass = 0; pass < 3; pass++) {
      final (onPrimary, primary) = pair(s.onPrimary, s.primary);
      final (onSecondary, secondary) = pair(s.onSecondary, s.secondary);
      final (onTertiary, tertiary) = pair(s.onTertiary, s.tertiary);
      final (onError, error) = pair(s.onError, s.error);
      final (onPrimaryContainer, primaryContainer) = pair(
        s.onPrimaryContainer,
        s.primaryContainer,
      );
      final (onSecondaryContainer, secondaryContainer) = pair(
        s.onSecondaryContainer,
        s.secondaryContainer,
      );
      final (onTertiaryContainer, tertiaryContainer) = pair(
        s.onTertiaryContainer,
        s.tertiaryContainer,
      );
      final (onErrorContainer, errorContainer) = pair(
        s.onErrorContainer,
        s.errorContainer,
      );
      final (onInverseSurface, inverseSurface) = pair(
        s.onInverseSurface,
        s.inverseSurface,
      );
      s = s.copyWith(
        onPrimary: onPrimary,
        primary: primary,
        onSecondary: onSecondary,
        secondary: secondary,
        onTertiary: onTertiary,
        tertiary: tertiary,
        onError: onError,
        error: error,
        onPrimaryContainer: onPrimaryContainer,
        primaryContainer: primaryContainer,
        onSecondaryContainer: onSecondaryContainer,
        secondaryContainer: secondaryContainer,
        onTertiaryContainer: onTertiaryContainer,
        tertiaryContainer: tertiaryContainer,
        onErrorContainer: onErrorContainer,
        errorContainer: errorContainer,
        onInverseSurface: onInverseSurface,
        inverseSurface: inverseSurface,
      );
      s = s.copyWith(
        onSurface: fix(
          fix(s.onSurface, s.surface, TomContrastUse.text),
          s.surfaceContainerHighest,
          TomContrastUse.text,
        ),
        onSurfaceVariant: fix(
          s.onSurfaceVariant,
          s.surface,
          TomContrastUse.text,
        ),
        primary: fix(s.primary, s.surface, TomContrastUse.text),
        error: fix(s.error, s.surface, TomContrastUse.text),
        outline: fix(s.outline, s.surface, TomContrastUse.nonText),
      );
    }
    return s;
  }

  /// A dark scheme derived from the light [scheme]: the Material 3 dark
  /// palette of its primary colour, every pair then brought to [level]
  /// ([enforce]).
  static ColorScheme darkVariant(
    ColorScheme scheme, {
    TomContrastLevel level = TomContrastLevel.aa,
  }) {
    final dark = ColorScheme.fromSeed(
      seedColor: scheme.primary,
      brightness: Brightness.dark,
    );
    return enforce(dark, level: level);
  }

  /// [scheme] for the platform's high-contrast setting: every pair brought
  /// to AAA ([TomContrastLevel.aaa], 7:1 for text).
  static ColorScheme highContrast(ColorScheme scheme) =>
      enforce(scheme, level: TomContrastLevel.aaa);
}
