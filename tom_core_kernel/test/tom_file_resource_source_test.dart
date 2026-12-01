// The dart:io source of the resource hierarchies.
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tom_file_resource_source_');
    File('${dir.path}/res/app.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        '{"title": "Forge", "mail": "@file:mails/welcome.tpl",'
        ' "address": "@tree:shared/address.yaml"}',
      );
    File('${dir.path}/res/app_de.yaml').writeAsStringSync('title: Schmiede\n');
    File('${dir.path}/res/mails/welcome.tpl')
      ..createSync(recursive: true)
      ..writeAsStringSync(r'Welcome, ${name}!');
    File('${dir.path}/res/shared/address.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('city: Hamburg\n');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('FS-01: stems, @file and @tree are read from the directory', () async {
    final source = TomFileResourceSource(dir.path);
    final tree = await TomResourceHierarchy([
      'res/app',
    ], source: source).loadFor(language: 'de');
    expect(tree.values, {
      'title': 'Schmiede',
      'mail': r'Welcome, ${name}!',
      'address': {'city': 'Hamburg'},
    });
    expect(tree.files, [
      'files:${dir.path}:res/app.json',
      'files:${dir.path}:res/app_de.yaml',
    ]);
  });

  test('FS-02: an absent file is no answer; the name names the root', () async {
    final source = TomFileResourceSource(dir.path, 'assets');
    expect(source.name, 'assets');
    expect(await source.loadFile('res/none.json'), isNull);
    expect(await source.loadTree('res/app', 'fr'), isNull);
    expect(TomFileResourceSource().root, '.');
  });

  test('FS-03: a missing @file names the file and the key', () async {
    File(
      '${dir.path}/res/app.json',
    ).writeAsStringSync('{"mail": "@file:mails/gone.tpl"}');
    await expectLater(
      TomResourceHierarchy([
        'res/app',
      ], source: TomFileResourceSource(dir.path)).loadFor(language: 'en'),
      throwsA(
        isA<TomResourceStructureException>()
            .having((e) => e.kind, 'kind', 'missing_file')
            .having((e) => e.resourceKey, 'key', 'mail')
            .having((e) => e.file, 'file', 'res/app.json'),
      ),
    );
  });
}
