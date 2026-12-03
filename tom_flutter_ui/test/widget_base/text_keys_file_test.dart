// The text-key catalogues as data: lib/resources/tom_flutter_ui_text_keys.json
// holds tomWrapperTextKeys, tomWrapperTextKeysBySuffix (under
// `wrappersBySuffix`: wrapper -> element suffix -> keys) and
// tomFormFieldTextKeys for tools that cannot
// import a Flutter package (`buildkit :tom-resources` checks an
// application's resource files against them). This test keeps the file
// equal to the constants; `TOM_WRITE_TEXT_KEYS=1 flutter test
// test/widget_base/text_keys_file_test.dart` writes it.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

const _file = 'lib/resources/tom_flutter_ui_text_keys.json';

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
}
