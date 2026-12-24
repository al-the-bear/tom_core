// Smoke tests: every responsive group screen builds at phone, tablet and
// desktop widths, and every cell's live demo is visible at each of them.
//
// These guard the most common showcase breakages — a bound form whose field
// throws at build time, a group referencing an API that no longer exists, a
// responsive primitive that crashes at a particular width tier, and a demo the
// engine lays out with no area (see `visible_demos.dart` for why "nothing
// threw" does not cover that). Each group is pumped at three viewport widths so
// both the side-by-side and stacked cell regimes (and the per-tier style/layout
// resolutions) are exercised, and tall enough that the lazy list builds every
// cell, so none escapes the measurement. Reflection is initialized once in
// setUpAll because the forms bind reflected entities.

import 'package:core_flutter_acl_responsive/common/showcase_section.dart';
import 'package:core_flutter_acl_responsive/reflection_seed.dart';
import 'package:core_flutter_acl_responsive/showcase_app.dart';
import 'package:core_flutter_acl_responsive/common/chrome_texts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'overflow_tolerance.dart';
import 'visible_demos.dart';

void main() {
  setUpAll(initializeReflection);

  setUp(() {
    // Mirror main(): install the chrome bundle so TomCtr.text resolves rather
    // than echoing the key back as a development indicator.
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(showcaseTexts),
    );
  });

  /// Tall enough for the longest group at phone width, so the list builds
  /// every cell.
  const viewportHeight = 30000.0;

  /// Pumps a group screen at [width].
  ///
  /// Several cells pin a preview to a fixed width (e.g. a 600px adaptive-sizing
  /// row, a 900px form-factor row) to show a width regime; rendered inside the
  /// narrow preview column of the showcase harness those can overflow by a few
  /// pixels. That is a harness artifact, not a defect in the mechanism under
  /// test, so it is tolerated — by the same shared filter the rest of the suite
  /// uses, which forwards every other error and so fails this pump with the
  /// real message.
  Future<void> pumpGroupAt(
    WidgetTester tester,
    ShowcaseGroup group,
    double width,
  ) async {
    tester.view.physicalSize = Size(width, viewportHeight);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    tolerateOverflowErrors();

    await tester.pumpWidget(MaterialApp(home: GroupScreen(group: group)));
    await tester.pump();
  }

  // One phone, one tablet, one desktop width — the three form-factor tiers.
  const widths = <(String, double)>[
    ('phone', 400),
    ('tablet', 800),
    ('desktop', 1200),
  ];

  group('every responsive group builds at each width tier', () {
    for (final group in responsiveGroups) {
      for (final (tier, width) in widths) {
        testWidgets('group "${group.id}" renders visibly at $tier ($width)', (
          tester,
        ) async {
          // Any non-overflow error during the pump reaches flutter_test's own
          // handler and fails this test with its real message — the pump itself
          // is the assertion that every cell built.
          await pumpGroupAt(tester, group, width);

          // The group's title appears in the AppBar.
          expect(find.text(group.title), findsWidgets);
          // Every cell was built, so every cell is measured below.
          final cellCount = group
              .cells(tester.element(find.byType(GroupScreen)))
              .length;
          expect(
            builtCellCount(),
            cellCount,
            reason: 'raise viewportHeight: the list did not build every cell',
          );
          // Every demo, and every label in it, occupies area.
          final audit = auditDemos();
          expect(audit.faults, isEmpty);
          expect(audit.demosMeasured, cellCount);
        });
      }
    }
  });

  testWidgets('home screen lists every group', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ResponsiveApp());
    await tester.pump();

    for (final group in responsiveGroups) {
      expect(find.text(group.title), findsOneWidget);
    }
  });
}
