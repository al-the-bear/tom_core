import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

/// A package root whose `.dart_tool/package_config.json` resolves a
/// tom_flutter_ui holding [catalogue] as its data file.
Directory _packageResolving(Map<String, Object?> catalogue) {
  final root = Directory.systemTemp.createTempSync('catalogue_test_');
  final ui = Directory('${root.path}/fake_tom_flutter_ui/lib/resources')
    ..createSync(recursive: true);
  File(
    '${ui.path}/tom_flutter_ui_text_keys.json',
  ).writeAsStringSync(jsonEncode(catalogue));
  Directory('${root.path}/app/.dart_tool').createSync(recursive: true);
  File('${root.path}/app/.dart_tool/package_config.json').writeAsStringSync(
    jsonEncode({
      'configVersion': 2,
      'packages': [
        {
          'name': 'tom_flutter_ui',
          'rootUri': '../../fake_tom_flutter_ui',
          'packageUri': 'lib/',
        },
      ],
    }),
  );
  return root;
}

void main() {
  test('the bundled copy is a whole catalogue', () {
    final bundled = TextKeyCatalogue.bundled;
    expect(bundled.wrapperKeys('TomText')!.map((k) => k.suffix), [
      'label',
      'semanticsLabel',
    ]);
    expect(
      bundled.wrapperKeys('TomText')!.first.presence,
      CatalogueKeyPresence.required,
    );
    expect(bundled.formFieldKeys('TomFormStringInput'), isNotNull);
    expect(bundled.wrapperKeys('NoSuchWidget'), isNull);
  });

  test('a wrapper reads other keys for an element of a suffix that changes '
      'them (a text field that is a search box reads no label)', () {
    final bundled = TextKeyCatalogue.bundled;
    final plain = bundled.wrapperKeys('TomTextField')!.map((k) => k.suffix);
    final search = bundled
        .wrapperKeys('TomTextField', elementName: 'querySearchField')!
        .map((k) => k.suffix);
    expect(plain, contains('label'));
    expect(search, isNot(contains('label')));
    expect(search, contains('hint'));
  });

  test('settings are read through the resources and never shown', () {
    final keys = TextKeyCatalogue.bundled.formFieldKeys('TomFormStringInput')!;
    final validators = keys.singleWhere((k) => k.suffix == 'validators');
    expect(validators.isSetting, isTrue);
    expect(keys.singleWhere((k) => k.suffix == 'label').isSetting, isFalse);
  });

  test('a package reads the catalogue of the tom_flutter_ui it resolves', () {
    final root = _packageResolving({
      'wrappers': {
        'TomText': [
          {'suffix': 'caption', 'kind': 'text', 'presence': 'required'},
        ],
      },
      'wrappersBySuffix': <String, Object?>{},
      'formFields': <String, Object?>{},
    });
    addTearDown(() => root.deleteSync(recursive: true));
    final catalogue = TextKeyCatalogue.forPackage('${root.path}/app');
    expect(catalogue.wrapperKeys('TomText')!.single.suffix, 'caption');
    expect(catalogue.source, contains('fake_tom_flutter_ui'));
  });

  test('a package that resolves no tom_flutter_ui reads the bundled copy', () {
    final root = Directory.systemTemp.createTempSync('catalogue_test_');
    addTearDown(() => root.deleteSync(recursive: true));
    final catalogue = TextKeyCatalogue.forPackage(root.path);
    expect(catalogue.source, TextKeyCatalogue.bundled.source);
    expect(catalogue.wrapperKeys('TomText'), isNotNull);
  });

  test('components that are no wrapper: the empty state and the action', () {
    final bundled = TextKeyCatalogue.bundled;
    expect(bundled.wrapperKeys('TomEmptyState'), isNull);
    expect(
      bundled.componentKeys('TomEmptyState')!.map((k) => k.suffix),
      unorderedEquals(['title', 'description', 'actionLabel']),
    );
    expect(
      bundled.keysOf('TomAction')!.map((k) => k.suffix),
      contains('label'),
    );
    expect(bundled.keysOf('TomText'), isNotNull, reason: 'a wrapper too');
  });

  test('the classes a TomFormFieldFamily method builds, Material and '
      'Cupertino', () {
    expect(TextKeyCatalogue.bundled.familyClasses('stringInput'), [
      'TomFormStringInput',
      'TomCupertinoFormStringInput',
    ]);
    expect(TextKeyCatalogue.bundled.familyClasses('noSuchMethod'), isNull);
  });

  test('a catalogue without the newer sections reads as one without them', () {
    final old = TextKeyCatalogue.fromJson({
      'wrappers': <String, Object?>{},
      'wrappersBySuffix': <String, Object?>{},
      'formFields': <String, Object?>{},
    }, source: 'an older file');
    expect(old.componentKeys('TomEmptyState'), isNull);
    expect(old.familyClasses('stringInput'), isNull);
  });
}
