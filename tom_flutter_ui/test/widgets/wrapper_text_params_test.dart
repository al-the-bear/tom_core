import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

// Every widget of the package renders the texts it reads from resources with
// the `params` it was given (`${name}`, the kernel's text language): one
// widget per family here, shown on screen or in the Flutter widget it builds.
// That *every* wrapper hands them on is held by `wrapper_text_keys_test.dart`
// (txtkeys-10 by construction, txtkeys-11 by the source).

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

const _ada = {'name': 'Ada'};

T _built<T extends Widget>(WidgetTester tester) =>
    tester.widget<T>(find.byType(T));

class _Context extends TomActionContext {}

class _CloseAction extends TomSimpleAction<_Context> {
  _CloseAction({required super.controller, super.params})
    : super(actionId: 'closeAction');

  @override
  void executeSimple(_Context context, TomActionTransaction tx) {}
}

class _Controller extends TomActionController {
  _Controller() : super(controllerId: 'editor');
}

void main() {
  setUp(() {
    TomUIIcons.adapter = TomAllIconsAdapter();
    TomUIColors.adapter = TomAllColorsAdapter();
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({
        'greetText': {'label': r'Hello ${name}'},
        'closeButton': {'label': r'Close ${name}'},
        'nameField': {
          'label': r'Name of ${name}',
          'hint': r'e.g. ${name}',
          'helper': r'Shown to ${name}',
        },
        'pickDropdown': {'hint': r'Pick for ${name}'},
        'optionSwitch': {
          'label': r'Notify ${name}',
          'subtitle': r'When ${name} writes',
        },
        'volumeSlider': {'label': r'Volume of ${name}'},
        'editorBar': {'label': r'Editing ${name}'},
        'closeDialog': {'title': r'Close ${name}?'},
        'saveIcon': {'semanticLabel': r'Save ${name}'},
        'loadingProgress': {'label': r'Loading ${name}'},
        'tagChip': {'label': r'Tag ${name}'},
        'personTile': {'label': r'Person ${name}', 'subtitle': r'Of ${name}'},
        'mainDrawer': {'label': r'Menu of ${name}'},
        'savedCell': {
          'child': {'label': r'Saved ${name}'},
        },
        'emptyState': {'title': r'No files of ${name}'},
        'editor': {
          'closeAction': {
            'label': r'Close ${name}',
            'tooltip': r'Closes ${name}',
          },
        },
        'nameInput': {'label': r'Name of ${name}'},
        'countText': {'label': r'${count} files'},
      }),
    );
  });
  tearDown(TomTextResourceProvider.clearAppResourceProvider);

  testWidgets('prm-label: TomText renders its label with params', (
    tester,
  ) async {
    await tester.pumpWidget(_host(TomText(tomId: 'greetText', params: _ada)));
    expect(find.text('Hello Ada'), findsOneWidget);
  });

  testWidgets('prm-button: TomElevatedButton', (tester) async {
    await tester.pumpWidget(
      _host(
        TomElevatedButton(tomId: 'closeButton', params: _ada, onPressed: () {}),
      ),
    );
    expect(find.text('Close Ada'), findsOneWidget);
  });

  testWidgets('prm-input: TomTextField label, hint and helper', (tester) async {
    await tester.pumpWidget(
      _host(TomTextField(tomId: 'nameField', params: _ada)),
    );
    final decoration = _built<InputDecorator>(tester).decoration;
    expect(decoration.labelText, 'Name of Ada');
    expect(decoration.hintText, 'e.g. Ada');
    expect(decoration.helperText, 'Shown to Ada');
  });

  testWidgets('prm-select: TomDropdownButton hint', (tester) async {
    await tester.pumpWidget(
      _host(
        TomDropdownButton<String>(
          tomId: 'pickDropdown',
          params: _ada,
          items: const [],
          onChanged: (_) {},
        ),
      ),
    );
    expect(find.text('Pick for Ada'), findsOneWidget);
  });

  testWidgets('prm-toggle: TomSwitchListTile label and subtitle', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        TomSwitchListTile(
          tomId: 'optionSwitch',
          params: _ada,
          value: false,
          onChanged: (_) {},
        ),
      ),
    );
    expect(find.text('Notify Ada'), findsOneWidget);
    expect(find.text('When Ada writes'), findsOneWidget);
  });

  testWidgets('prm-slider: TomSlider label', (tester) async {
    await tester.pumpWidget(
      _host(
        TomSlider(
          tomId: 'volumeSlider',
          params: _ada,
          value: 0.5,
          onChanged: (_) {},
        ),
      ),
    );
    expect(_built<Slider>(tester).label, 'Volume of Ada');
  });

  testWidgets('prm-container: TomAppBar title', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: TomAppBar(tomId: 'editorBar', params: _ada),
        ),
      ),
    );
    expect(find.text('Editing Ada'), findsOneWidget);
  });

  testWidgets('prm-dialog: TomAlertDialog title', (tester) async {
    await tester.pumpWidget(
      _host(TomAlertDialog(tomId: 'closeDialog', params: _ada)),
    );
    expect(find.text('Close Ada?'), findsOneWidget);
  });

  testWidgets('prm-image: TomIcon semantic label', (tester) async {
    await tester.pumpWidget(
      _host(TomIcon(tomId: 'saveIcon', params: _ada, icon: Icons.save)),
    );
    expect(_built<Icon>(tester).semanticLabel, 'Save Ada');
  });

  testWidgets('prm-progress: TomCircularProgressIndicator label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        TomCircularProgressIndicator(tomId: 'loadingProgress', params: _ada),
      ),
    );
    expect(
      _built<CircularProgressIndicator>(tester).semanticsLabel,
      'Loading Ada',
    );
  });

  testWidgets('prm-chip: TomFilterChip label', (tester) async {
    await tester.pumpWidget(
      _host(
        TomFilterChip(
          tomId: 'tagChip',
          params: _ada,
          selected: false,
          onSelected: (_) {},
        ),
      ),
    );
    expect(find.text('Tag Ada'), findsOneWidget);
  });

  testWidgets('prm-list: TomCupertinoListTile label and subtitle', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(TomCupertinoListTile(tomId: 'personTile', params: _ada)),
    );
    expect(find.text('Person Ada'), findsOneWidget);
    expect(find.text('Of Ada'), findsOneWidget);
  });

  testWidgets('prm-navigation: TomDrawer label', (tester) async {
    await tester.pumpWidget(
      _host(TomDrawer(tomId: 'mainDrawer', params: _ada)),
    );
    expect(_built<Drawer>(tester).semanticLabel, 'Menu of Ada');
  });

  testWidgets('prm-slot: a slot text is rendered with the parent\'s params', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Row(
          children: [TomExpanded(tomId: 'savedCell', params: _ada)],
        ),
      ),
    );
    expect(find.text('Saved Ada'), findsOneWidget);
  });

  testWidgets('prm-custom: TomEmptyState title', (tester) async {
    await tester.pumpWidget(
      _host(TomEmptyState(tomId: 'emptyState', params: _ada)),
    );
    expect(find.text('No files of Ada'), findsOneWidget);
  });

  test('prm-action: TomAction label and tooltip', () {
    final action = _CloseAction(controller: _Controller(), params: _ada);
    expect(action.label, 'Close Ada');
    expect(action.tooltip, 'Closes Ada');
  });

  test('prm-form: a form field\'s label', () {
    final field = TomFormStringInput('nameInput', '', params: _ada);
    expect(field.resolvedLabel, 'Name of Ada');
  });

  testWidgets('prm-explicit: an explicit text wins and is never rendered', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(TomText(tomId: 'greetText', params: _ada, text: r'As is ${name}')),
    );
    expect(find.text(r'As is ${name}'), findsOneWidget);
  });

  testWidgets('prm-function: a function value is called when the text '
      'reads it', (tester) async {
    var files = 3;
    Widget build() =>
        _host(TomText(tomId: 'countText', params: {'count': () => files}));
    await tester.pumpWidget(build());
    expect(find.text('3 files'), findsOneWidget);
    files = 5;
    await tester.pumpWidget(build());
    expect(
      find.text('5 files'),
      findsOneWidget,
      reason: 'a rebuild constructs the wrapper again, which reads it again',
    );
  });
}
