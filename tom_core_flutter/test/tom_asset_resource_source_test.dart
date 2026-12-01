// The Flutter asset source of the resource hierarchies.
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_flutter/tom_core_flutter.dart';

/// An asset bundle over a map, failing for an absent asset the way the
/// platform bundle does.
class _MapBundle extends CachingAssetBundle {
  _MapBundle(this.assets);
  final Map<String, String> assets;

  @override
  Future<ByteData> load(String key) async {
    final text = assets[key];
    if (text == null) throw FlutterError('Unable to load asset: "$key".');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(text)));
  }
}

void main() {
  final bundle = _MapBundle({
    'assets/resources/app.json': '{"title": "Forge", "mail": "@file:mail.tpl"}',
    'assets/resources/app_de.yaml': 'title: Schmiede\n',
    'assets/resources/mail.tpl': r'Hello ${name}',
  });

  tearDown(() {
    TomResourceContext.reset();
    TomTextResourceProvider.clearAppResourceProvider();
  });

  test(
    'AS-01: a hierarchy reads its stems and files from the assets',
    () async {
      final tree = await TomResourceHierarchy(
        ['app'],
        source: TomAssetResourceSource(bundle, root: 'assets/resources'),
      ).loadFor(language: 'de');
      expect(tree.values, {'title': 'Schmiede', 'mail': r'Hello ${name}'});
      expect(tree.files, [
        'assets:assets/resources:app.json',
        'assets:assets/resources:app_de.yaml',
      ]);
    },
  );

  test('AS-02: an absent asset is no answer', () async {
    final source = TomAssetResourceSource(bundle, root: 'assets/resources');
    expect(await source.loadFile('none.json'), isNull);
    expect(await source.loadTree('app', 'fr'), isNull);
    expect(source.name, 'assets:assets/resources');
  });

  test('AS-03: the text provider over the assets', () async {
    TomResourceContext.setLocale('de');
    final provider = await TomTextResourceProvider.fromHierarchy(
      TomResourceHierarchy([
        'app',
      ], source: TomAssetResourceSource(bundle, root: 'assets/resources')),
    );
    TomTextResourceProvider.setAppResourceProvider(provider);
    expect(TomTexts().text('title'), 'Schmiede');
    expect(TomTexts().text('mail', params: {'name': 'Ada'}), 'Hello Ada');
  });
}
