import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// The dropdown wrappers' item height defaults to Flutter's own,
// `kMinInteractiveDimension` (tom_secrets_manager tsm_i18n13): without it
// each item lays out at its intrinsic height in an unconstrained column, and
// a dropdown in a tight slot (a dense ListTile's trailing, 40 px) overflows.
// An explicit value and the resource `<id>.itemHeight` still win.

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

/// A slot 40 px high (a dense ListTile's trailing), holding [dropdown].
Widget _tight(Widget dropdown) => _host(
  Align(
    alignment: Alignment.topLeft,
    child: SizedBox(height: 40, child: dropdown),
  ),
);

const _items = [
  DropdownMenuItem(value: 1, child: Text('1 minute')),
  DropdownMenuItem(value: 5, child: Text('5 minutes')),
];

void main() {
  setUp(() {
    TomUIIcons.adapter = TomAllIconsAdapter();
    TomUIColors.adapter = TomAllColorsAdapter();
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({
        'refreshDropdown': {'hint': 'Refresh'},
        'tallDropdown': {'hint': 'Tall', 'itemHeight': 64},
        'refreshField': {'hint': 'Refresh'},
      }),
    );
  });
  tearDown(TomTextResourceProvider.clearAppResourceProvider);

  testWidgets('TomDropdownButton passes Flutter\'s default item height', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        TomDropdownButton<int>(
          tomId: 'refreshDropdown',
          value: 1,
          items: _items,
          onChanged: (_) {},
        ),
      ),
    );
    expect(
      tester
          .widget<DropdownButton<int>>(find.byType(DropdownButton<int>))
          .itemHeight,
      kMinInteractiveDimension,
    );
  });

  testWidgets('an explicit item height and the resource still win', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            TomDropdownButton<int>(
              tomId: 'refreshDropdown',
              key: const Key('explicit'),
              value: 1,
              itemHeight: 56,
              items: _items,
              onChanged: (_) {},
            ),
            TomDropdownButton<int>(
              tomId: 'tallDropdown',
              key: const Key('resource'),
              value: 1,
              items: _items,
              onChanged: (_) {},
            ),
          ],
        ),
      ),
    );
    double height(String key) => tester
        .widget<DropdownButton<int>>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(DropdownButton<int>),
          ),
        )
        .itemHeight!;
    expect(height('explicit'), 56);
    expect(height('resource'), 64);
  });

  testWidgets('in a 40-px slot it lays out like DropdownButton with the same '
      'arguments, without overflow', (tester) async {
    await tester.pumpWidget(
      _tight(
        DropdownButton<int>(
          value: 1,
          hint: const Text('Refresh'),
          items: _items,
          onChanged: (_) {},
        ),
      ),
    );
    expect(tester.takeException(), isNull, reason: 'DropdownButton fits');
    final flutter = tester.getSize(find.byType(DropdownButton<int>));

    await tester.pumpWidget(
      _tight(
        TomDropdownButton<int>(
          tomId: 'refreshDropdown',
          value: 1,
          items: _items,
          onChanged: (_) {},
        ),
      ),
    );
    expect(tester.takeException(), isNull, reason: 'no overflow');
    expect(tester.getSize(find.byType(DropdownButton<int>)), flutter);
  });

  testWidgets('TomDropdownButtonFormField passes Flutter\'s default item '
      'height', (tester) async {
    await tester.pumpWidget(
      _host(
        TomDropdownButtonFormField<int>(
          tomId: 'refreshField',
          value: 1,
          items: _items,
          onChanged: (_) {},
        ),
      ),
    );
    expect(
      tester
          .widget<DropdownButton<int>>(find.byType(DropdownButton<int>))
          .itemHeight,
      kMinInteractiveDimension,
    );
  });
}
