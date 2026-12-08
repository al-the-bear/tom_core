// The text-key catalogues as data: lib/resources/tom_flutter_ui_text_keys.json
// holds tomWrapperTextKeys, tomWrapperTextKeysBySuffix (under
// `wrappersBySuffix`: wrapper -> element suffix -> keys),
// tomFormFieldTextKeys, tomComponentTextKeys (under `components`) and
// tomFormFieldFamilyClasses (under `formFieldFamily`) for tools that cannot
// import a Flutter package (`buildkit :tom-resources` checks an
// application's resource files against them). This test keeps the file
// equal to the constants; `TOM_WRITE_TEXT_KEYS=1 flutter test
// test/widget_base/text_keys_file_test.dart` writes it.
//
// tom_resource_testing's coverage check reads the file of the tom_flutter_ui
// a package resolves, and a copy of it for a package that resolves none
// (`lib/src/tom_flutter_ui_text_keys_copy.dart` of its sibling package in
// this repository). TKF-2 keeps the copy equal to the file; the same run
// with TOM_WRITE_TEXT_KEYS=1 writes it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

const _file = 'lib/resources/tom_flutter_ui_text_keys.json';
const _copy =
    '../tom_resource_testing/lib/src/tom_flutter_ui_text_keys_copy.dart';

/// The copy's source: the file's text as one raw string constant.
String _copySource(String json) =>
    '// A copy of tom_flutter_ui\'s lib/resources/tom_flutter_ui_text_keys.json,\n'
    '// written and held equal by tom_flutter_ui\'s\n'
    '// test/widget_base/text_keys_file_test.dart (TKF-2). Do not edit.\n'
    '\n'
    '/// tom_flutter_ui\'s text-key catalogue as data, for a package that\n'
    '/// resolves no tom_flutter_ui (see `TextKeyCatalogue.bundled`).\n'
    "const String tomFlutterUiTextKeysJson = r'''\n$json''';\n";

Map<String, Object?> _catalogue(Map<String, List<TomTextKey>> keys) => {
  for (final entry
      in (keys.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
    entry.key: [
      for (final key in entry.value)
        {
          'suffix': key.suffix,
          'kind': key.kind.name,
          'presence': key.presence.name,
        },
    ],
};

String _expected() =>
    '${const JsonEncoder.withIndent('  ').convert({
      'wrappers': _catalogue(tomWrapperTextKeys),
      'wrappersBySuffix': {for (final entry in (tomWrapperTextKeysBySuffix.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) entry.key: _catalogue(entry.value)},
      'formFields': _catalogue(tomFormFieldTextKeys),
      'components': _catalogue(tomComponentTextKeys),
      'formFieldFamily': {for (final entry in (tomFormFieldFamilyClasses.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) entry.key: entry.value},
    })}\n';

void main() {
  test('TKF-1: the data file holds the text-key catalogues', () {
    final expected = _expected();
    final file = File(_file);
    if (Platform.environment['TOM_WRITE_TEXT_KEYS'] == '1') {
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(expected);
    }
    expect(
      file.existsSync() ? file.readAsStringSync() : null,
      expected,
      reason:
          '$_file differs from the text-key catalogues: '
          'run TOM_WRITE_TEXT_KEYS=1 flutter test '
          'test/widget_base/text_keys_file_test.dart',
    );
  });

  test('TKF-2: tom_resource_testing\'s copy is the data file', () {
    final json = _expected();
    final copy = File(_copy);
    if (Platform.environment['TOM_WRITE_TEXT_KEYS'] == '1') {
      copy.writeAsStringSync(_copySource(json));
    }
    expect(
      copy.existsSync() ? copy.readAsStringSync() : null,
      _copySource(json),
      reason:
          '$_copy differs from the text-key catalogues: '
          'run TOM_WRITE_TEXT_KEYS=1 flutter test '
          'test/widget_base/text_keys_file_test.dart',
    );
  });
}
