import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// A text field whose element is a search box (`tomId` ending in
// `SearchField`) shows only its hint: the label is neither read nor shown.
// Every other text field keeps its required label.

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

InputDecoration _rendered(WidgetTester tester) =>
    tester.widget<InputDecorator>(find.byType(InputDecorator)).decoration;

void main() {
  setUp(() {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({
        'find': {
          'querySearchField': {'hint': 'Find'},
        },
        'nameField': {'label': 'Name', 'hint': 'e.g. Ada'},
        'labelledSearchField': {'label': 'Ignored', 'hint': 'Search'},
      }),
    );
  });
  tearDown(TomTextResourceProvider.clearAppResourceProvider);

  test('srch-01: isSearchFieldId reads the last segment', () {
    expect(isSearchFieldId('querySearchField'), isTrue);
    expect(isSearchFieldId('find.querySearchField'), isTrue);
    expect(isSearchFieldId('SearchField'), isTrue);
    expect(isSearchFieldId('querySearchField.inner'), isFalse);
    expect(isSearchFieldId('nameField'), isFalse);
    expect(isSearchFieldId('searchFieldLabel'), isFalse);
    expect(isSearchFieldId(null), isFalse);
  });

  for (final (name, build) in <(String, Widget Function(String))>[
    ('TomTextField', (id) => TomTextField(tomId: id)),
    ('TomTextFormField', (id) => TomTextFormField(tomId: id)),
  ]) {
    group(name, () {
      testWidgets('srch-02: a search box shows its hint and no label', (
        tester,
      ) async {
        await tester.pumpWidget(_host(build('find.querySearchField')));
        expect(_rendered(tester).labelText, isNull);
        expect(_rendered(tester).hintText, 'Find');
      });

      testWidgets('srch-03: a search box never shows a label, even one the '
          'resource file holds', (tester) async {
        await tester.pumpWidget(_host(build('labelledSearchField')));
        expect(_rendered(tester).labelText, isNull);
        expect(_rendered(tester).hintText, 'Search');
      });

      testWidgets('srch-04: any other field shows its label and hint', (
        tester,
      ) async {
        await tester.pumpWidget(_host(build('nameField')));
        expect(_rendered(tester).labelText, 'Name');
        expect(_rendered(tester).hintText, 'e.g. Ada');
      });

      testWidgets('srch-05: a missing hint shows its key on a search box, '
          'and a missing label its key on any other field', (tester) async {
        TomTextResourceProvider.setAppResourceProvider(
          TomTextResourceProvider.from({
            'emptySearchField': {'label': 'x'},
            'emptyField': {'hint': 'x'},
          }),
        );
        await tester.pumpWidget(_host(build('emptySearchField')));
        expect(_rendered(tester).labelText, isNull);
        expect(_rendered(tester).hintText, 'emptySearchField.hint');
        await tester.pumpWidget(_host(build('emptyField')));
        expect(_rendered(tester).labelText, 'emptyField.label');
      });
    });
  }
}
