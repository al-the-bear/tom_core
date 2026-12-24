/// `TomItemShareDialog` and its types: levels capped at the user's own, who
/// has access changed and revoked, refusals and failures shown, the narrow
/// layout, the label a screen reader announces, texts read from the resources,
/// `TomItemRef` named as `TomItemType.keyFor` names an item — and the example
/// application, Alice sharing a document with a user and with a group, run as
/// its client walk (`example.run()`) and through the dialog.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_flutter/tom_core_flutter.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../example/security/item_sharing_example.dart' as example;
import '../example/security/item_sharing_example.dart';

const _plan = TomItemRef('document', 'plan');
const _bob = TomPrincipalCandidate(id: 'u-bob', displayName: 'Bob Baker');
const _carl = TomPrincipalCandidate(id: 'u-carl', displayName: 'Carl Cooper');

/// Fails reading who has access until [healed].
class _Flaky extends InMemoryItemSharing {
  _Flaky() : super(ownLevels: {'document:plan': 'manage'});
  bool healed = false;

  @override
  Future<List<TomItemAccessEntry>> accessTo(TomItemRef item) async {
    if (!healed) throw StateError('unreachable');
    return super.accessTo(item);
  }
}

Widget _host(TomItemSharingClient client) => MaterialApp(
  home: Scaffold(
    body: TomItemShareDialog(
      client: client,
      item: _plan,
      itemName: 'Quarterly plan',
      levels: documentLevels,
      levelLabels: documentLevelLabels,
    ),
  ),
);

Future<void> pick(WidgetTester tester, String query, String name) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(TomPrincipalPicker),
      matching: find.byType(TextField),
    ),
    query,
  );
  await tester.pump(TomPrincipalPicker.defaultDebounce);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ListTile, name));
  await tester.pumpAndSettle();
}

void main() {
  setUp(
    () => TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(const {}),
    ),
  );

  group('TomItemRef', () {
    test('names an item as TomItemType.keyFor does', () {
      final type = TomItemType.standard('document');
      final ref = TomItemRef.of(type, 'plan');
      expect(ref.key, type.keyFor('plan'));
      expect(ref, const TomItemRef('document', 'plan'));
    });

    test('is read back from a key; an id may hold colons', () {
      expect(
        TomItemRef.fromKey('document:plan'),
        const TomItemRef('document', 'plan'),
      );
      expect(TomItemRef.fromKey('mail:a:b').id, 'a:b');
      for (final key in ['plan', ':plan', 'document:']) {
        expect(
          () => TomItemRef.fromKey(key),
          throwsFormatException,
          reason: key,
        );
      }
    });
  });

  group('TomItemShareTexts.fromResources', () {
    test('reads item_share.* and falls back to the English defaults', () {
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from(const {
          'item_share.title': '{item} teilen',
          'item_share.share': 'Teilen',
        }),
      );
      final texts = TomItemShareTexts.fromResources();
      expect(texts.title, '{item} teilen');
      expect(texts.share, 'Teilen');
      expect(texts.close, const TomItemShareTexts().close);
    });

    testWidgets('a dialog given them shows them', (tester) async {
      TomTextResourceProvider.setAppResourceProvider(
        TomTextResourceProvider.from(const {
          'item_share.title': '{item} teilen',
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TomItemShareDialog(
              client: InMemoryItemSharing(
                ownLevels: {'document:plan': 'manage'},
              ),
              item: _plan,
              itemName: 'Quarterly plan',
              levels: documentLevels,
              texts: TomItemShareTexts.fromResources(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Quarterly plan teilen'), findsOneWidget);
    });
  });

  group('the dialog', () {
    testWidgets('offers no level above the user\'s own', (tester) async {
      final sharing = InMemoryItemSharing(
        ownLevels: {'document:plan': 'comment'},
      );
      await tester.pumpWidget(_host(sharing));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      expect(find.text('Can view'), findsWidgets);
      expect(find.text('Can comment'), findsWidgets);
      expect(find.text('Can edit'), findsNothing);
      expect(find.text('Can manage'), findsNothing);
    });

    testWidgets('a holder above the user\'s level can be neither changed nor '
        'removed', (tester) async {
      final sharing = InMemoryItemSharing(
        ownLevels: {'document:plan': 'comment'},
      );
      sharing.access['document:plan'] = [
        const TomItemAccessEntry(id: 'a1', subject: _bob, level: 'edit'),
        const TomItemAccessEntry(id: 'a2', subject: _carl, level: 'view'),
      ];
      await tester.pumpWidget(_host(sharing));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove access for Bob Baker'), findsNothing);
      expect(find.byTooltip('Remove access for Carl Cooper'), findsOneWidget);
      expect(find.text('Can edit'), findsOneWidget, reason: 'shown, as text');
    });

    testWidgets('changes and revokes access', (tester) async {
      final sharing = InMemoryItemSharing(
        ownLevels: {'document:plan': 'manage'},
      );
      sharing.access['document:plan'] = [
        const TomItemAccessEntry(id: 'a1', subject: _bob, level: 'view'),
      ];
      await tester.pumpWidget(_host(sharing));
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Bob Baker'),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Can comment').last);
      await tester.pumpAndSettle();
      expect(sharing.access['document:plan']!.single.level, 'comment');

      await tester.tap(find.byTooltip('Remove access for Bob Baker'));
      await tester.pumpAndSettle();
      expect(sharing.access['document:plan'], isEmpty);
      expect(find.text('Not shared with anyone yet'), findsOneWidget);
    });

    testWidgets('a refusal is shown, not thrown', (tester) async {
      final sharing = InMemoryItemSharing(
        ownLevels: {'document:plan': 'manage'},
      );
      sharing.access['document:plan'] = [
        const TomItemAccessEntry(id: 'a1', subject: _bob, level: 'view'),
      ];
      await tester.pumpWidget(_host(sharing));
      await tester.pumpAndSettle();
      sharing.ownLevels['document:plan'] = 'view'; // lowered meanwhile
      await tester.tap(
        find.descendant(
          of: find.widgetWithText(ListTile, 'Bob Baker'),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Can edit').last);
      await tester.pumpAndSettle();
      expect(find.text('The change was refused'), findsOneWidget);
      expect(sharing.access['document:plan']!.single.level, 'view');
    });

    testWidgets('a user who holds no level is told so', (tester) async {
      await tester.pumpWidget(_host(InMemoryItemSharing(ownLevels: {})));
      await tester.pumpAndSettle();
      expect(find.text('You cannot share this item'), findsOneWidget);
      expect(find.byType(TomPrincipalPicker), findsNothing);
    });

    testWidgets('a list that cannot be read offers a retry', (tester) async {
      final sharing = _Flaky();
      await tester.pumpWidget(_host(sharing));
      await tester.pumpAndSettle();
      expect(find.text('Could not load who has access'), findsOneWidget);
      sharing.healed = true;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Not shared with anyone yet'), findsOneWidget);
    });

    testWidgets('takes the full screen on a narrow window', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        DocumentsApp(
          sharing: InMemoryItemSharing(ownLevels: {'document:plan': 'manage'}),
        ),
      );
      await tester.tap(find.byTooltip('Share Quarterly plan'));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('a screen reader hears "Share <item>"', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        _host(InMemoryItemSharing(ownLevels: {'document:plan': 'manage'})),
      );
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel(RegExp('^Share Quarterly plan')),
        findsWidgets,
      );
      handle.dispose();
    });
  });

  testWidgets('the dialog passes its notify to every share', (tester) async {
    final sharing = InMemoryItemSharing(ownLevels: {'document:plan': 'manage'});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TomItemShareDialog(
            client: sharing,
            item: _plan,
            itemName: 'Quarterly plan',
            levels: documentLevels,
            notify: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await pick(tester, 'bob', 'Bob Baker');
    await pick(tester, 'boa', 'Board');
    await tester.tap(find.widgetWithText(FilledButton, 'Share'));
    await tester.pumpAndSettle();
    expect(sharing.notified, [false, false]);
  });

  group('the example application', () {
    test('example.run() completes its assertions', () async {
      await example.run();
    });

    testWidgets('Alice shares the plan with Bob and with the board', (
      tester,
    ) async {
      final sharing = InMemoryItemSharing(
        ownLevels: {'document:plan': 'manage'},
      );
      await tester.pumpWidget(DocumentsApp(sharing: sharing));
      await tester.tap(find.byTooltip('Share Quarterly plan'));
      await tester.pumpAndSettle();
      expect(find.text('Share Quarterly plan'), findsOneWidget);
      expect(find.text('Not shared with anyone yet'), findsOneWidget);

      // Bob, to edit.
      await pick(tester, 'bob', 'Bob Baker');
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Can edit').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Share'));
      await tester.pumpAndSettle();

      // The board, at the level still chosen.
      await pick(tester, 'boa', 'Board');
      await tester.tap(find.widgetWithText(FilledButton, 'Share'));
      await tester.pumpAndSettle();

      final access = sharing.access['document:plan']!;
      expect(
        [for (final e in access) '${e.subject.displayName}=${e.level}'],
        ['Bob Baker=edit', 'Board=edit'],
      );
      expect(access.last.subject.kind, TomPrincipalKind.group);
      expect(sharing.notified, [
        null,
        null,
      ], reason: "the dialog leaves notifying to the tenant's setting");
      expect(find.widgetWithText(ListTile, 'Bob Baker'), findsOneWidget);
      expect(find.widgetWithText(ListTile, 'Board'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Share Quarterly plan'), findsNothing);
    });
  });
}
