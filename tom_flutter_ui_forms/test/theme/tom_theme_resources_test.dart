import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

const _seed = Color(0xFF2E6B5A);

const _resource = '''
{
  "shared": {
    "visualDensity": "compact",
    "spacing": {"m": 12},
    "palette": ["#FF1E88E5", "#8E24AA", 4278225275]
  },
  "light": {
    "colorScheme": {"seed": "#FF2E6B5A", "error": "#FFB3261E"},
    "textTheme": {"bodyMedium": {"fontSize": 13, "color": "#FF112233"}},
    "tomTheme": {"readonly": {"opacity": 0.5}, "disabled": {"absorbPointers": false}},
    "spacing": {"m": 14}
  },
  "dark": {
    "colorScheme": {"seed": "#FF2E6B5A"}
  }
}
''';

void main() {
  tearDown(TomUIColors.reset);

  final theme = TomThemeResources.fromJson(_resource);

  group('TomThemeResources lookups', () {
    test('the brightness section wins over shared', () {
      expect(theme.number(Brightness.light, 'spacing.m'), 14);
      expect(theme.number(Brightness.dark, 'spacing.m'), 12);
    });

    test('a missing value answers null', () {
      expect(theme.value(Brightness.light, 'spacing.xl'), isNull);
      expect(theme.color(Brightness.dark, 'colorScheme.error'), isNull);
      expect(TomThemeResources.empty.number(Brightness.light, 'a'), isNull);
    });

    test('colours read without an installed adapter', () {
      expect(TomUIColors.adapter, isNull);
      expect(theme.colors(Brightness.light, 'palette'), const [
        Color(0xFF1E88E5),
        Color(0xFF8E24AA),
        Color(0xFF00897B),
      ]);
      expect(TomThemeResources.parseColor('mRed'), Colors.red);
    });

    test('a list holding no colour answers null', () {
      final bad = const TomThemeResources({
        'light': {
          'p': ['#FF000000', true],
        },
      });
      expect(bad.colors(Brightness.light, 'p'), isNull);
    });

    test('a text style reads its font family', () {
      final style = TomThemeResources.parseTextStyle({
        'fontFamily': 'monospace',
        'fontFamilyFallback': ['Menlo'],
      });
      expect(style?.fontFamily, 'monospace');
      expect(style?.fontFamilyFallback, ['Menlo']);
      expect(TomThemeResources.parseTextStyle({'nothing': 1}), isNull);
    });

    test('a text style resolves its colours', () {
      final style = theme.textStyle(Brightness.light, 'textTheme.bodyMedium');
      expect(style?.fontSize, 13);
      expect(style?.color, const Color(0xFF112233));
    });
  });

  group('TomThemeResources builders', () {
    test('the scheme is fromSeed with the named roles replaced', () {
      final scheme = theme.colorScheme(Brightness.light);
      final seeded = ColorScheme.fromSeed(seedColor: _seed);
      expect(scheme.primary, seeded.primary);
      expect(scheme.error, const Color(0xFFB3261E));
    });

    test('the fallback seed is used without colorScheme.seed', () {
      final scheme = TomThemeResources.empty.colorScheme(
        Brightness.dark,
        fallbackSeed: _seed,
      );
      expect(
        scheme,
        ColorScheme.fromSeed(seedColor: _seed, brightness: Brightness.dark),
      );
    });

    test(
      'themeData equals ThemeData(colorSchemeSeed:) plus the text roles',
      () {
        final built = theme.themeData(Brightness.dark);
        final plain = ThemeData(
          colorSchemeSeed: _seed,
          brightness: Brightness.dark,
          visualDensity: VisualDensity.compact,
        );
        expect(built.colorScheme, plain.colorScheme);
        expect(built.visualDensity, VisualDensity.compact);
        expect(built.textTheme, plain.textTheme);

        final light = theme.themeData(Brightness.light);
        expect(light.textTheme.bodyMedium?.fontSize, 13);
        expect(light.textTheme.bodyMedium?.color, const Color(0xFF112233));
      },
    );

    test('tomTheme reads both states and falls back per field', () {
      final tom = theme.tomTheme(Brightness.light);
      expect(tom.readonlyStyle.opacity, 0.5);
      expect(tom.readonlyStyle.absorbPointers, isTrue);
      expect(tom.disabledStyle.opacity, TomStateStyle.disabled.opacity);
      expect(tom.disabledStyle.absorbPointers, isFalse);
      expect(
        theme.tomTheme(Brightness.dark).readonlyStyle,
        TomStateStyle.readonly,
      );
    });
  });

  group('TomThemeResources.overlaidWith', () {
    test('merges maps key by key and replaces other values', () {
      final over = theme.overlaidWith({
        'light': {
          'colorScheme': {'seed': '#FF000080'},
        },
        'shared': {
          'palette': ['#FFFF0000'],
        },
      });
      expect(
        over.color(Brightness.light, 'colorScheme.seed'),
        const Color(0xFF000080),
      );
      expect(
        over.color(Brightness.light, 'colorScheme.error'),
        const Color(0xFFB3261E),
      );
      expect(over.colors(Brightness.dark, 'palette'), const [
        Color(0xFFFF0000),
      ]);
      expect(theme.color(Brightness.light, 'colorScheme.seed'), _seed);
    });

    test('a null overlay answers the same theme', () {
      expect(identical(theme.overlaidWith(null), theme), isTrue);
    });
  });
}
