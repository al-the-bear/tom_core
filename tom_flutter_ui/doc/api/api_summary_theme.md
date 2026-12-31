# tom_flutter_ui API Reference: Theme Module

The public surface of `lib/src/theme/`, as its barrel exports it.

## Overview

Sources: `lib/src/theme/theme.dart`, `lib/src/theme/tom_accessibility.dart`, `lib/src/theme/tom_contrast.dart`, `lib/src/theme/tom_state_style.dart`, `lib/src/theme/tom_style_variants.dart`, `lib/src/theme/tom_theme.dart`, `lib/src/theme/tom_theme_resources.dart`.

## Classes

### TomAccessibility

**Kind:** `abstract final class`

The platform accessibility settings Tom widgets honour.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `highContrast` | `static bool highContrast(BuildContext context)` | Whether the platform asks for high contrast (`MediaQuery.highContrast`). |
| `minTargetSize` | `static const double minTargetSize = 44` | The smallest side of a tap target, in logical pixels. |
| `motion` | `static Duration motion(BuildContext context, Duration duration)` | [duration], or [Duration.zero] when the platform asks for less motion. |
| `reduceMotion` | `static bool reduceMotion(BuildContext context)` | Whether the platform asks for less motion (`MediaQuery.disableAnimations`). |

### TomButtonVariants

**Kind:** `class`

Convenience factories that produce standard [ButtonStyle] objects for semantic action variants (primary, secondary, destructive, auxiliary).

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `auxiliary` | `late final ButtonStyle auxiliary = TextButton.styleFrom( foregroundColor: _colors.onSurfaceVariant)` | Utility action — text-only, subtle. |
| `destructive` | `late final ButtonStyle destructive = ElevatedButton.styleFrom( backgroundColor: _colors.error, foregroundColor: _colors.onError)` | Dangerous / irreversible action — error color. |
| `fromColorScheme` | `factory TomButtonVariants.fromColorScheme(ColorScheme colorScheme)` | Resolves variants from the given [colorScheme]. |
| `of` | `factory TomButtonVariants.of(BuildContext context)` | Resolves variants from the nearest [Theme]. |
| `primary` | `late final ButtonStyle primary = ElevatedButton.styleFrom( backgroundColor: _colors.primary, foregroundColor: _colors.onPrimary)` | Main action — filled, prominent color. |
| `secondary` | `late final ButtonStyle secondary = OutlinedButton.styleFrom( foregroundColor: _colors.primary)` | Supporting action — outlined. |

### TomContrast

**Kind:** `abstract final class`

Contrast ratios after WCAG 2.2 and the derivations that keep them.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `darkVariant` | `static ColorScheme darkVariant(ColorScheme scheme, {TomContrastLevel level = TomContrastLevel.aa})` | A dark scheme derived from the light [scheme], every pair at [level]. |
| `enforce` | `static ColorScheme enforce(ColorScheme scheme, {TomContrastLevel level = TomContrastLevel.aa})` | [scheme] with every pair brought to [level]; a background moves only when no foreground reaches the ratio on it. |
| `ensure` | `static Color ensure(Color foreground, Color background, double minimum)` | [foreground] made lighter or darker until it reaches [minimum] on [background]; black or white when no shade does. |
| `highContrast` | `static ColorScheme highContrast(ColorScheme scheme)` | [scheme] for the high-contrast setting: every pair at AAA. |
| `pairsOf` | `static List<(String, Color, Color, TomContrastUse)> pairsOf(ColorScheme scheme)` | The text/background and control pairs a screen draws with. |
| `ratio` | `static double ratio(Color foreground, Color background)` | The contrast ratio, 1 to 21; a translucent foreground is composited first. |
| `report` | `static TomContrastReport report(ColorScheme scheme, {TomContrastLevel level = TomContrastLevel.aa})` | The report of [scheme]'s pairs at [level]. |

### TomContrastCheck

**Kind:** `class`

One checked colour pair.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `background` | `final Color background` | The background colour. |
| `foreground` | `final Color foreground` | The foreground colour. |
| `level` | `final TomContrastLevel level` | The level it is judged at. |
| `name` | `final String name` | The pair's name, e.g. `onPrimary/primary`. |
| `passes` | `bool get passes` | Whether the pair meets [required]. |
| `ratio` | `final double ratio` | The contrast ratio, 1 to 21. |
| `required` | `double get required` | The ratio the pair needs. |
| `use` | `final TomContrastUse use` | What the pair is used for. |

### TomContrastLevel

**Kind:** `enum`

A WCAG conformance level for contrast: `aa` (4.5:1 text, 3:1 large text and controls) and `aaa` (7:1, 4.5:1).

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `nonText` | `double get nonText` | The ratio large text and the visible parts of a control need. |
| `text` | `double get text` | The ratio text needs at this level. |

### TomContrastReport

**Kind:** `class`

The contrast of a colour scheme's pairs at one level.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `checks` | `final List<TomContrastCheck> checks` | Every checked pair. |
| `failures` | `List<TomContrastCheck> get failures` | The pairs that fail. |
| `level` | `final TomContrastLevel level` | The level the pairs were judged at. |
| `passes` | `bool get passes` | Whether every pair passes. |

### TomContrastUse

**Kind:** `enum`

What a colour pair is used for: `text` (body text) or `nonText` (a control's boundary, an icon a user must see, large text).

### TomStateStyle

**Kind:** `class`

Controls the visual treatment of a non-interactive authorization state.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `absorbPointers` | `final bool absorbPointers` | Whether pointer events are absorbed (blocked). |
| `announce` | `static Widget announce(Widget child, TomAuthState state, {String? identifier})` | [child] announced to a screen reader in [state] (read-only, not enabled), its node named [identifier]. |
| `apply` | `Widget apply(Widget content, {TomAuthState? state})` | Applies this style to [content]; with [state], also announces it. |
| `builder` | `final Widget Function(Widget content)? builder` | Optional custom builder that replaces the default treatment entirely. |
| `colorOverlay` | `final Color? colorOverlay` | Optional color overlay applied via [ColorFiltered]. |
| `disabled` | `static const disabled = TomStateStyle(opacity: 0.38)` | The framework default for `disabled` — AbsorbPointer + 0.38 opacity. |
| `equalsIgnoringBuilder` | `bool equalsIgnoringBuilder(TomStateStyle other)` | Whether this style equals [other] in every field but [builder]. |
| `opacity` | `final double opacity` | Opacity applied to the content, from 0.0 (invisible) to 1.0 (opaque). |
| `readonly` | `static const readonly = TomStateStyle()` | The framework default for `read` — AbsorbPointer + 0.6 opacity. |

### TomTapTarget

**Kind:** `class`

A tappable area of at least 44 logical pixels in both directions, announced as a button (disabled without a callback).

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `behavior` | `final HitTestBehavior behavior` | How the target is hit-tested. |
| `button` | `final bool button` | Whether the target is announced as a button. |
| `child` | `final Widget child` | What the target shows. |
| `onLongPress` | `final VoidCallback? onLongPress` | What a long press does; `null` for none. |
| `onTap` | `final VoidCallback? onTap` | What a tap does; `null` for none. |
| `semanticLabel` | `final String? semanticLabel` | The label read out, or `null` to read the content. |

### TomTheme

**Kind:** `class`

Tom-specific theme extensions that layer on top of Flutter's [ThemeData].

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `applyAuthState` | `Widget applyAuthState(TomAuthState state, ValueGetter<Widget> content)` | Renders [content] under the treatment [state] calls for. |
| `copyWith` | `TomTheme copyWith({ TomStateStyle? readonlyStyle, TomStateStyle? disabledStyle})` | Creates a copy of this theme with the given overrides. |
| `defaultTheme` | `static const defaultTheme = TomTheme()` | A sensible default theme. |
| `disabledStyle` | `final TomStateStyle disabledStyle` | Treatment for `TomAuthState.disabled` — visible, but not available. |
| `readonlyStyle` | `final TomStateStyle readonlyStyle` | Treatment for `TomAuthState.read` — visible, but not editable. |

### TomThemeResources

**Kind:** `class`

An application's theme as a resource: the values a `ThemeData`, its `ColorScheme`, its `TextTheme` and a [TomTheme] are built from, kept in a JSON file instead of code, so they can be changed (and overlaid per user or tenant) without a new build.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `color` | `Color? color(Brightness brightness, String path)` | The colour at [path], or `null` when it is missing or no colour. |
| `colorScheme` | `ColorScheme colorScheme( Brightness brightness, {Color fallbackSeed = Colors.blue})` | The colour scheme for [brightness]: from `colorScheme.seed` (else [fallbackSeed]) as `ColorScheme.fromSeed` makes it, with every role the resource names replaced. |
| `colors` | `List<Color>? colors(Brightness brightness, String path)` | The list of colours at [path], or `null` when it is missing, empty or holds anything but colours. |
| `deepMerge` | `static Map<String, dynamic> deepMerge( Map<String, dynamic> base, Map<String, dynamic> overlay)` | [base] with [overlay] laid over it (see [overlaidWith]); neither is changed. |
| `empty` | `static const empty = TomThemeResources({})` | An empty theme: every lookup answers `null`, every builder its default. |
| `fromJson` | `factory TomThemeResources.fromJson(String source)` | A theme over the JSON text [source]. |
| `number` | `double? number(Brightness brightness, String path)` | The number at [path] as a `double`, or `null`. |
| `overlaidWith` | `TomThemeResources overlaidWith(Map<String, dynamic>? overlay)` | This theme with [overlay] laid over it: maps are merged key by key, any other value of [overlay] replaces the one here. |
| `parseColor` | `static Color? parseColor(Object? raw)` | The colour [raw] names (see the class documentation), or `null`. |
| `parseTextStyle` | `static TextStyle? parseTextStyle(Map<String, dynamic>? map)` | The text style [map] describes, its colours resolved as [parseColor] does, or `null` when it describes none. |
| `resources` | `final Map<String, dynamic> resources` | The resource's sections, as decoded. |
| `textStyle` | `TextStyle? textStyle(Brightness brightness, String path)` | The text style at [path], or `null`. |
| `textTheme` | `TextTheme textTheme(Brightness brightness, TextTheme base)` | [base] with each `textTheme.<role>` the resource names merged into its role. |
| `themeData` | `ThemeData themeData( Brightness brightness, {Color fallbackSeed = Colors.blue})` | The `ThemeData` for [brightness]: [colorScheme], its `visualDensity` and [textTheme] over Material's typography. |
| `tomTheme` | `TomTheme tomTheme(Brightness brightness)` | The [TomTheme] for [brightness]: `tomTheme.readonly` and `tomTheme.disabled`, each falling back to the framework's default. |
| `value` | `Object? value(Brightness brightness, String path)` | The value at the dotted [path] for [brightness]: its section first, then `shared`; `null` when neither holds it. |

### TomThemeScope

**Kind:** `class`

Provides a [TomTheme] to descendant widgets.

#### Properties and Methods

| Member | Declaration | Description |
| --- | --- | --- |
| `applyAuthState` | `static Widget applyAuthState( BuildContext context, TomAuthState state, ValueGetter<Widget> content)` | Renders [content] under the treatment [state] calls for, using the nearest theme. |
| `debugResetInlineBuilderDetection` | `static void debugResetInlineBuilderDetection()` | Clears the inline-builder detector's state. For tests only. |
| `disabledStyleOf` | `static TomStateStyle disabledStyleOf(BuildContext context)` | Returns the nearest `disabled` treatment, or [TomStateStyle.disabled]. |
| `inlineBuilderThreshold` | `static const int inlineBuilderThreshold = 3` | Consecutive builder-only changes after which a builder is taken to be written inline. |
| `of` | `static TomTheme of(BuildContext context)` | Returns the nearest [TomTheme], or [TomTheme.defaultTheme] if none. |
| `readonlyStyleOf` | `static TomStateStyle readonlyStyleOf(BuildContext context)` | Returns the nearest `read` treatment, or [TomStateStyle.readonly]. |
| `theme` | `final TomTheme theme` | The theme for this scope. |
| `updateShouldNotify` | `bool updateShouldNotify(TomThemeScope oldWidget)` | Whether dependents rebuild: the theme changed by value. |

## Global Functions and Constants

None — this module exports types only.
