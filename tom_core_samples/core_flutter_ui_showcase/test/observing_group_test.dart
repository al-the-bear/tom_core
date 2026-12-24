// The Observing widgets screen: each demo changes an observable — or the
// time zone of the reader — and the text beside it follows, though no demo
// calls setState for the text.
//
// The demo States build once. What is asserted here is that the texts change
// anyway, which only the observing widgets can bring about; and that the
// demo States were not built again, which would have shown the change
// without them.

import 'package:core_flutter_ui_showcase/common/showcase_section.dart';
import 'package:core_flutter_ui_showcase/common/showcase_texts.dart';
import 'package:core_flutter_ui_showcase/groups/observing_group.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

void main() {
  setUp(() {
    TomResourceContext.reset();
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(showcaseTexts),
    );
  });
  tearDown(TomResourceContext.reset);

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(home: GroupScreen(group: observingGroup)),
    );
    await tester.pump();
  }

  /// The [Text] widgets the [TomObsText]s and [TomObserving]s show now: the
  /// widgets they build are new after each change, so they are found again.
  List<String> shownTexts(WidgetTester tester) => [
    for (final finder in [
      find.descendant(of: find.byType(TomObsText), matching: find.byType(Text)),
      find.descendant(
        of: find.byType(TomObserving),
        matching: find.byType(Text),
      ),
    ])
      for (final text in tester.widgetList<Text>(finder)) text.data ?? '',
  ];

  testWidgets('the counter follows its TomInt, one plural form at a time', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(find.text('Not clicked yet'), findsOneWidget);
    await tester.tap(find.text('Add one'));
    await tester.pump();
    expect(find.text('Clicked once'), findsOneWidget);
    await tester.tap(find.text('Add one'));
    await tester.pump();
    expect(find.text('Clicked 2 times'), findsOneWidget);
  });

  testWidgets('the basket follows its TomList', (tester) async {
    await pumpScreen(tester);
    expect(find.text('Basket: Bread'), findsOneWidget);
    await tester.tap(find.text('Add tea'));
    await tester.pump();
    expect(find.text('Basket: Bread Tea'), findsOneWidget);
  });

  testWidgets('TomObserving re-renders every text that shows the TomMap', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(find.text('Name: Ada Lovelace'), findsOneWidget);
    expect(find.text('City: London'), findsOneWidget);
    await tester.tap(find.text('Move to Paris'));
    await tester.pump();
    expect(find.text('City: Paris'), findsOneWidget);
    expect(find.text('Name: Ada Lovelace'), findsOneWidget);
  });

  testWidgets('the time-zone switch shows the stand-up in Tokyo at once, and '
      'leaving the screen sets the zone back', (tester) async {
    await pumpScreen(tester);
    expect(find.text('Stand-up at 09:30 UTC'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(find.text('Stand-up at 18:30 JST'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(find.text('Stand-up at 09:30 UTC'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(
      TomResourceContext.current.values[TomResourceContext.timeZoneName],
      isNull,
    );
  });

  testWidgets('no demo is built again to show a change', (tester) async {
    await pumpScreen(tester);
    final before = shownTexts(tester);
    // The widgets the screen constructed: the observing widgets themselves are
    // the same objects after every change; only what they build is new.
    final obsTexts = tester.widgetList(find.byType(TomObsText)).toList();
    final observing = tester.widgetList(find.byType(TomObserving)).toList();

    await tester.tap(find.text('Add one'));
    await tester.tap(find.text('Add tea'));
    await tester.tap(find.text('Move to Paris'));
    await tester.pump();

    expect(shownTexts(tester), isNot(before));
    expect(tester.widgetList(find.byType(TomObsText)).toList(), obsTexts);
    expect(tester.widgetList(find.byType(TomObserving)).toList(), observing);
  });
}
