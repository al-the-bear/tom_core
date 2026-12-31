import 'dart:ui' show Tristate;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

// Accessibility of the Tom widgets and themes: a withheld state is announced
// to a screen reader (not only dimmed), the contrast engine judges a colour
// scheme after WCAG 2.2 and derives dark and high-contrast schemes that keep
// it, tap targets reach 44 logical pixels, and animations honour the
// platform's reduced-motion setting.

/// A Tom widget whose content is a findable label.
class _Node extends TomPolicyNodeBase {
  _Node(TomAuthState state)
    : super(
        tomId: 'probe',
        uiStateController: TomUIStateController(resolve: (_, _) => state),
      );

  @override
  Widget buildContent(BuildContext context) => const Text('content');
}

/// A Tom sliver: its semantics node must be a sliver too.
class _SliverNode extends TomSliverBase {
  _SliverNode(TomAuthState state)
    : super(
        tomId: 'sliverProbe',
        uiStateController: TomUIStateController(resolve: (_, _) => state),
      );

  @override
  Widget buildContent(BuildContext context) =>
      const SliverToBoxAdapter(child: Text('sliver content'));
}

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// The semantics data of the node that carries 'content'.
SemanticsData _dataOf(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder).getSemanticsData();

bool _readOnly(SemanticsData d) => d.flagsCollection.isReadOnly;

bool _hasEnabledState(SemanticsData d) =>
    d.flagsCollection.isEnabled != Tristate.none;

bool _enabled(SemanticsData d) =>
    d.flagsCollection.isEnabled == Tristate.isTrue;

bool _button(SemanticsData d) => d.flagsCollection.isButton;

void main() {
  setUp(() {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({}),
    );
  });

  group('a withheld state is announced', () {
    testWidgets('A11Y-01: a Tom widget in read is announced read-only', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_Node(TomAuthState.read)));
      final data = _dataOf(tester, find.text('content'));
      expect(_readOnly(data), isTrue);
      expect(_hasEnabledState(data), isFalse);
      expect(data.identifier, 'probe');
      handle.dispose();
    });

    testWidgets('A11Y-02: a Tom widget in disabled is announced not enabled', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_Node(TomAuthState.disabled)));
      final data = _dataOf(tester, find.text('content'));
      expect(_hasEnabledState(data), isTrue);
      expect(_enabled(data), isFalse);
      expect(_readOnly(data), isFalse);
      handle.dispose();
    });

    testWidgets('A11Y-03: a Tom widget in full announces neither, and keeps '
        'its identifier', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_host(_Node(TomAuthState.full)));
      final data = _dataOf(tester, find.text('content'));
      expect(_readOnly(data), isFalse);
      expect(_hasEnabledState(data), isFalse);
      expect(data.identifier, 'probe');
      handle.dispose();
    });

    for (final (state, readOnly, enabled) in [
      (TomAuthState.read, true, null),
      (TomAuthState.disabled, false, false),
    ]) {
      testWidgets('A11Y-04: a form field in ${state.name} announces it', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final field = TomFormStringInput(
          'email',
          'a@b.c',
          labelTextOverride: 'Email',
          authorizer: TomAuthorizer.fixed(state),
        );
        addTearDown(field.dispose);
        await tester.pumpWidget(_host(field.widget));
        final data = _dataOf(tester, find.byType(TextField));
        expect(_readOnly(data), readOnly);
        if (enabled != null) {
          expect(_hasEnabledState(data), isTrue);
          expect(_enabled(data), enabled);
        }
        handle.dispose();
      });
    }

    for (final state in [
      TomAuthState.full,
      TomAuthState.read,
      TomAuthState.disabled,
    ]) {
      testWidgets('A11Y-06: a Tom sliver in ${state.name} is announced with a '
          'sliver semantics node inside a scroll view', (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          _host(CustomScrollView(slivers: [_SliverNode(state)])),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(SliverSemantics), findsOneWidget);
        final data = _dataOf(tester, find.text('sliver content'));
        expect(data.identifier, 'sliverProbe');
        expect(_readOnly(data), state == TomAuthState.read);
        expect(_hasEnabledState(data), state == TomAuthState.disabled);
        if (state != TomAuthState.full) {
          expect(find.byType(SliverOpacity), findsOneWidget);
          expect(find.byType(SliverIgnorePointer), findsOneWidget);
        }
        handle.dispose();
      });
    }

    testWidgets('A11Y-07: a hidden Tom sliver leaves an empty sliver', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(CustomScrollView(slivers: [_SliverNode(TomAuthState.none)])),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('sliver content'), findsNothing);
    });

    test('A11Y-05: TomStateStyle.announce leaves a full, unnamed child '
        'as it is', () {
      const child = Text('x');
      expect(
        identical(TomStateStyle.announce(child, TomAuthState.full), child),
        isTrue,
      );
    });
  });

  group('the contrast engine', () {
    test('A11Y-10: the ratio follows WCAG — black on white is 21:1, a colour '
        'on itself 1:1', () {
      expect(
        TomContrast.ratio(const Color(0xFF000000), const Color(0xFFFFFFFF)),
        closeTo(21, 0.01),
      );
      expect(
        TomContrast.ratio(const Color(0xFF777777), const Color(0xFF777777)),
        closeTo(1, 0.0001),
      );
      // #767676 on white is the classic AA boundary (4.54:1).
      expect(
        TomContrast.ratio(const Color(0xFF767676), const Color(0xFFFFFFFF)),
        closeTo(4.54, 0.01),
      );
    });

    test('A11Y-11: a failing pair is flagged', () {
      final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo)
          .copyWith(onPrimary: const Color(0xFF8C8CFF));
      final report = TomContrast.report(scheme);
      expect(report.passes, isFalse);
      final failure = report.failures.singleWhere(
        (c) => c.name == 'onPrimary/primary',
      );
      expect(failure.ratio, lessThan(4.5));
      expect(failure.required, 4.5);
      expect(report.toString(), contains('onPrimary/primary'));
      expect(report.toString(), contains('FAILS'));
    });

    test('A11Y-12: a control boundary needs 3:1 at AA, text 4.5:1', () {
      final report = TomContrast.report(
        ColorScheme.fromSeed(seedColor: Colors.teal),
      );
      final outline = report.checks.singleWhere(
        (c) => c.name == 'outline/surface',
      );
      expect(outline.use, TomContrastUse.nonText);
      expect(outline.required, 3.0);
      expect(
        report.checks
            .singleWhere((c) => c.name == 'onSurface/surface')
            .required,
        4.5,
      );
    });

    test('A11Y-13: enforce brings a failing scheme to AA, keeping its '
        'backgrounds', () {
      final scheme = ColorScheme.fromSeed(seedColor: Colors.indigo)
          .copyWith(onPrimary: const Color(0xFF8C8CFF));
      final fixed = TomContrast.enforce(scheme);
      expect(TomContrast.report(fixed).passes, isTrue);
      expect(fixed.surface, scheme.surface);
      expect(fixed.primaryContainer, scheme.primaryContainer);
    });

    for (final seed in [
      Colors.indigo,
      Colors.amber,
      Colors.teal,
      Colors.pink,
      const Color(0xFF5E35B1),
    ]) {
      test(
        'A11Y-14: the dark variant of a light ${seed.toARGB32().toRadixString(16)} '
        'theme passes AA',
        () {
          final light = ColorScheme.fromSeed(seedColor: seed);
          final dark = TomContrast.darkVariant(light);
          expect(dark.brightness, Brightness.dark);
          final report = TomContrast.report(dark);
          expect(report.passes, isTrue, reason: report.toString());
        },
      );
    }

    test('A11Y-15: the high-contrast scheme passes AAA', () {
      final scheme = ColorScheme.fromSeed(seedColor: Colors.blue);
      final report = TomContrast.report(
        TomContrast.highContrast(scheme),
        level: TomContrastLevel.aaa,
      );
      expect(report.passes, isTrue, reason: report.toString());
    });

    test('A11Y-16: ensure keeps a passing colour and falls back to black or '
        'white', () {
      const fg = Color(0xFF000000);
      expect(TomContrast.ensure(fg, const Color(0xFFFFFFFF), 4.5), fg);
      // No shade reaches 21:1 on mid grey: the extreme is answered.
      final extreme = TomContrast.ensure(
        const Color(0xFF808080),
        const Color(0xFF777777),
        21,
      );
      expect(extreme == Colors.black || extreme == Colors.white, isTrue);
    });
  });

  group('TomThemeSpec', () {
    const spec = TomThemeSpec(seed: Color(0xFF5E35B1));

    test('A11Y-20: contrastReport judges the scheme it builds', () {
      expect(spec.contrastReport().checks, isNotEmpty);
      expect(spec.contrastReport().level, TomContrastLevel.aa);
    });

    test('A11Y-21: toDarkThemeData derives a dark theme that passes AA', () {
      final dark = spec.toDarkThemeData();
      expect(dark.brightness, Brightness.dark);
      expect(dark.colorScheme.brightness, Brightness.dark);
      final report = TomContrast.report(dark.colorScheme);
      expect(report.passes, isTrue, reason: report.toString());
    });

    test('A11Y-22: toHighContrastThemeData passes AAA, toAccessibleThemeData '
        'AA', () {
      expect(
        TomContrast.report(
          spec.toHighContrastThemeData().colorScheme,
          level: TomContrastLevel.aaa,
        ).passes,
        isTrue,
      );
      expect(
        TomContrast.report(spec.toAccessibleThemeData().colorScheme).passes,
        isTrue,
      );
    });

    test('A11Y-23: toThemeData keeps padded Material tap targets', () {
      expect(
        spec.toThemeData().materialTapTargetSize,
        MaterialTapTargetSize.padded,
      );
    });
  });

  group('targets and motion', () {
    testWidgets('A11Y-30: a TomTapTarget is at least 44 pixels and a button', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await tester.pumpWidget(
        _host(
          Center(
            child: TomTapTarget(
              onTap: () => taps++,
              semanticLabel: 'Close',
              child: const SizedBox(width: 12, height: 12),
            ),
          ),
        ),
      );
      final size = tester.getSize(find.byType(TomTapTarget));
      expect(size.width, greaterThanOrEqualTo(TomAccessibility.minTargetSize));
      expect(size.height, greaterThanOrEqualTo(TomAccessibility.minTargetSize));
      final data = _dataOf(tester, find.byType(TomTapTarget));
      expect(_button(data), isTrue);
      expect(_enabled(data), isTrue);
      expect(data.label, 'Close');
      // The whole 44-pixel area takes the tap, not only the 12-pixel child.
      await tester.tapAt(
        tester.getTopLeft(find.byType(TomTapTarget)) + const Offset(2, 2),
      );
      expect(taps, 1);
      handle.dispose();
    });

    testWidgets('A11Y-31: a TomTapTarget without a callback is announced '
        'disabled', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(const Center(child: TomTapTarget(child: Text('x')))),
      );
      final data = _dataOf(tester, find.byType(TomTapTarget));
      expect(_hasEnabledState(data), isTrue);
      expect(_enabled(data), isFalse);
      handle.dispose();
    });

    testWidgets('A11Y-32: motion is zero under reduced motion, high contrast '
        'is read', (tester) async {
      late Duration plain;
      late Duration reduced;
      late bool contrast;
      const d = Duration(milliseconds: 300);
      await tester.pumpWidget(
        Builder(
          builder: (context) {
            plain = TomAccessibility.motion(context, d);
            return MediaQuery(
              data: const MediaQueryData(
                disableAnimations: true,
                highContrast: true,
              ),
              child: Builder(
                builder: (inner) {
                  reduced = TomAccessibility.motion(inner, d);
                  contrast = TomAccessibility.highContrast(inner);
                  return const SizedBox();
                },
              ),
            );
          },
        ),
      );
      expect(plain, d);
      expect(reduced, Duration.zero);
      expect(contrast, isTrue);
    });
  });
}
