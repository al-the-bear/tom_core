# tom_flutter_ui API Reference: Theme Module

The public surface of `lib/src/theme/`, as its barrel exports it.

## Overview

Sources: `lib/src/theme/theme.dart`, `lib/src/theme/tom_state_style.dart`, `lib/src/theme/tom_style_variants.dart`, `lib/src/theme/tom_theme.dart`, `lib/src/theme/tom_theme_resources.dart`.

## Classes

### TomButtonVariants

**Kind:** `class`

Convenience factories that produce standard [ButtonStyle] objects for semantic action variants (primary, secondary, destructive, auxiliary).

#### Properties and Methods

| Member | Declaration | Description |
| ------ | ----------- | ----------- |
| `auxiliary` | `late final ButtonStyle auxiliary = TextButton.styleFrom( foregroundColor: _colors.onSurfaceVariant)` | Utility action — text-only, subtle. |
| `destructive` | `late final ButtonStyle destructive = ElevatedButton.styleFrom( backgroundColor: _colors.error, foregroundColor: _colors.onError)` | Dangerous / irreversible action — error color. |
| `fromColorScheme` | `factory TomButtonVariants.fromColorScheme(ColorScheme colorScheme)` | Resolves variants from the given [colorScheme]. |
| `of` | `factory TomButtonVariants.of(BuildContext context)` | Resolves variants from the nearest [Theme]. |
| `primary` | `late final ButtonStyle primary = ElevatedButton.styleFrom( backgroundColor: _colors.primary, foregroundColor: _colors.onPrimary)` | Main action — filled, prominent color. |
| `secondary` | `late final ButtonStyle secondary = OutlinedButton.styleFrom( foregroundColor: _colors.primary)` | Supporting action — outlined. |

### TomStateStyle

**Kind:** `class`

Controls the visual treatment of a non-interactive authorization state.

#### Properties and Methods

| Member | Declaration | Description |
| ------ | ----------- | ----------- |
| `absorbPointers` | `final bool absorbPointers` | Whether pointer events are absorbed (blocked). |
| `apply` | `Widget apply(Widget content)` | Applies this style to the given content widget. |
| `builder` | `final Widget Function(Widget content)? builder` | Optional custom builder that replaces the default treatment entirely. |
| `colorOverlay` | `final Color? colorOverlay` | Optional color overlay applied via [ColorFiltered]. |
| `disabled` | `static const disabled = TomStateStyle(opacity: 0.38)` | The framework default for `disabled` — AbsorbPointer + 0.38 opacity. |
| `equalsIgnoringBuilder` | `bool equalsIgnoringBuilder(TomStateStyle other)` | Whether this style equals [other] in every field but [builder]. |
| `opacity` | `final double opacity` | Opacity applied to the content, from 0.0 (invisible) to 1.0 (opaque). |
| `readonly` | `static const readonly = TomStateStyle()` | The framework default for `read` — AbsorbPointer + 0.6 opacity. |

### TomTheme

**Kind:** `class`

Tom-specific theme extensions that layer on top of Flutter's [ThemeData].

#### Properties and Methods

| Member | Declaration | Description |
| ------ | ----------- | ----------- |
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
| ------ | ----------- | ----------- |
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
| ------ | ----------- | ----------- |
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
