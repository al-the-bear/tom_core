/// Resource files read from a Flutter [AssetBundle]: the asset source of the
/// resource hierarchies.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Resource files from the assets of a Flutter application: a stem
/// `forge_app` is read as `<root>/forge_app.json` (or `.yaml`, `.yml`), a
/// file `mails/a.tpl` as `<root>/mails/a.tpl`.
///
/// ```dart
/// final texts = await TomTextResourceProvider.fromHierarchy(
///   TomResourceHierarchy(
///     ['tom_default', 'forge_app'],
///     source: TomAssetResourceSource(rootBundle, root: 'assets/resources'),
///   ),
/// );
/// TomTextResourceProvider.setAppResourceProvider(texts);
/// ```
class TomAssetResourceSource extends TomResourceSource {
  /// The assets of [bundle] under [root] (default `assets`).
  TomAssetResourceSource(this.bundle, {this.root = 'assets'});

  /// The bundle the assets are read from (`rootBundle` in an application).
  final AssetBundle bundle;

  /// The asset folder paths are read relative to; empty for the bundle's
  /// root.
  final String root;

  @override
  String get name => 'assets:$root';

  @override
  Future<TomResourceFile?> loadFile(String path) async {
    final key = root.isEmpty || path.startsWith('/')
        ? path.replaceFirst(RegExp('^/'), '')
        : '$root/$path';
    try {
      return TomResourceFile(
        content: await bundle.loadString(key),
        path: path,
        source: name,
      );
    } on FlutterError {
      // Why: an asset bundle reports an asset it does not hold as a
      // FlutterError ("Unable to load asset"). For a stem's locale or
      // context file that is the ordinary answer "there is none".
      return null;
    }
  }
}
