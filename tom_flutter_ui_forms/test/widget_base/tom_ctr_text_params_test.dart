/// `TomCtr`'s text accessors fill `${name}` parameters, and `tom_flutter_ui`
/// fills them in one place only: the kernel's `fillTextParams`.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

void main() {
  setUp(() {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from({
        'files': {
          'rename': {
            'doneMessage': r'Renamed ${from} to ${to}.',
            'again': r'@{.doneMessage} Again?',
          },
          'plain': 'No parameters',
        },
        'error': {'tooShort': r'At least ${min} characters.'},
        'mail': {
          'salutation': {
            'female': r'Dear Mrs ${name}',
            'other': r'Dear ${name}',
          },
          'greeting': r'@ref:.salutation.${gender}, .salutation.other',
          'onlyFemale': r'@ref:.salutation.${gender}',
        },
      }),
    );
  });

  // The test config installs an empty bundle for every test; put it back.
  tearDown(
    () => TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(const {}),
    ),
  );

  group('TCP TomCtr with params', () {
    test('TCP-1: text fills its parameters', () {
      expect(
        TomCtr.text('files.rename', 'doneMessage', {'from': 'a', 'to': 'b'}),
        'Renamed a to b.',
      );
    });

    test(
      'TCP-2: textOrNull fills its parameters, and is null when missing',
      () {
        expect(
          TomCtr.textOrNull('files.rename', 'doneMessage', {'from': 'a'}),
          r'Renamed a to ${to}.',
        );
        expect(TomCtr.textOrNull('files.rename', 'missing', {'x': 1}), isNull);
      },
    );

    test('TCP-3: textOrFail fills its parameters; a missing resource is its '
        'key as it is', () {
      expect(
        TomCtr.textOrFail(
          'files.rename',
          'doneMessage',
          params: {'from': 'a', 'to': 'b'},
        ),
        'Renamed a to b.',
      );
      expect(
        TomCtr.textOrFail('files.rename', 'missing', params: {'x': 1}),
        'files.rename.missing',
      );
    });

    test('TCP-4: without params a text is answered as stored', () {
      expect(
        TomCtr.text('files.rename', 'doneMessage'),
        r'Renamed ${from} to ${to}.',
      );
      expect(TomCtr.text('files', 'plain'), 'No parameters');
    });

    test('TCP-5: the labels and validation messages fill in one pass, so an '
        'inserted value is never filled again', () {
      expect(
        const TomValidationError(
          'error.tooShort',
          params: {'min': r'${max}', 'max': 9},
        ).interpolate(r'Between ${min} and ${max}.'),
        r'Between ${max} and 9.',
      );
      expect(TomFormLabels.rowErrors(null, 3), 'Row has 3 validation errors:');
    });

    test('TCP-8: a text is rendered in the text language, with imports '
        'relative to its own key', () {
      expect(
        TomCtr.text('files.rename', 'again', {'from': 'a', 'to': 'b'}),
        'Renamed a to b. Again?',
      );
      expect(
        TomCtr.textOrNull('files.rename', 'again', {'from': 'a', 'to': 'b'}),
        'Renamed a to b. Again?',
      );
    });

    test('TCP-6: TomScopePath.join is the kernel rule', () {
      for (final (parent, id) in [('', 'save'), ('files', 'save')]) {
        expect(TomScopePath.join(parent, id), TomScope.joinPath(parent, id));
      }
    });
  });

  test('TCP-7: no library file fills placeholders by hand; the one '
      'fill is fillTextParams', () {
    final byHand = RegExp(r"""replaceAll\(\s*r?['"]\\?\$?\{""");
    final offenders = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            byHand.hasMatch(file.readAsStringSync()))
          file.path,
    ];
    expect(offenders, isEmpty);
  });

  group('TCP TomCtr and deferred references', () {
    test('TCP-DR-1: a deferred reference reads its first existing '
        'alternative, rendered with the same params', () {
      expect(
        TomCtr.text('mail', 'greeting', {'gender': 'female', 'name': 'Ada'}),
        'Dear Mrs Ada',
      );
      expect(TomCtr.textOrNull('mail', 'greeting', {'name': 'Bo'}), 'Dear Bo');
    });

    test('TCP-DR-2: one that finds nothing reads as a missing text: the key, '
        'or null', () {
      expect(
        TomCtr.text('mail', 'onlyFemale', {'gender': 'male'}),
        'mail.onlyFemale',
      );
      expect(
        TomCtr.textOrNull('mail', 'onlyFemale', {'gender': 'male'}),
        isNull,
      );
    });
  });
}
