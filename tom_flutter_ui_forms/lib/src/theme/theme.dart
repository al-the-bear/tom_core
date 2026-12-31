/// Theming — the two things Flutter's own theming has no concept of.
///
/// Tom does not replace `ThemeData`; colours, typography and component
/// themes stay Flutter's. This unit adds only what a Tom application needs
/// on top: a treatment for the withheld authorization states (`read` and
/// `disabled`) — painted and announced to a screen reader —, which Flutter
/// models per-widget at best, semantic button variants, so a screen can ask
/// for a *destructive* button rather than naming a colour, and the
/// accessibility a Tom application promises: colour contrast after WCAG 2.2,
/// the platform's reduced-motion and high-contrast settings, and 44-pixel
/// tap targets.
///
/// Read in this order:
/// - [TomTheme] — the theme object, reached through [TomThemeScope].
/// - [TomStateStyle] — how a withheld state is painted.
/// - [TomButtonVariants] — the semantic button roles.
/// - [TomThemeResources] — a whole theme (`ThemeData`, `ColorScheme`,
///   `TextTheme`, [TomTheme]) built from a JSON resource and its overlays.
/// - [TomContrast] — contrast ratios, the WCAG report of a colour scheme
///   ([TomContrastReport] of [TomContrastCheck]s at a [TomContrastLevel], each
///   pair a [TomContrastUse]), and the dark and high-contrast schemes derived
///   from it.
/// - [TomAccessibility] and [TomTapTarget] — reduced motion, high contrast,
///   and tap targets of at least 44 logical pixels.
///
/// Prose: `doc/theme.md`.
library;

export 'tom_accessibility.dart';
export 'tom_contrast.dart';
export 'tom_state_style.dart';
export 'tom_style_variants.dart';
export 'tom_theme.dart';
export 'tom_theme_resources.dart';
