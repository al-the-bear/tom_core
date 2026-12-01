/// Resource files read from a directory: the `dart:io` source of the
/// resource hierarchies, for servers, tools and native applications.
///
/// Exported from `package:tom_core_kernel/tom_core_kernel_io.dart`, never
/// from the platform-neutral barrel, so the user-interface surface does not
/// reach `dart:io`.
library;

import 'dart:io';

import 'tom_resource_source.dart';

/// Resource files under the directory [root]: a stem `config/app` is read
/// as `<root>/config/app.json` (or `.yaml`, `.yml`), a file `mails/a.tpl` as
/// `<root>/mails/a.tpl`.
class TomFileResourceSource extends TomResourceSource {
  /// The files under [root] (default: the working directory).
  TomFileResourceSource([this.root = '.', String? name])
    : name = name ?? 'files:$root';

  /// The directory paths are read relative to.
  final String root;

  @override
  final String name;

  @override
  Future<TomResourceFile?> loadFile(String path) async {
    final file = File(path.startsWith('/') ? path : '$root/$path');
    try {
      return TomResourceFile(
        content: await file.readAsString(),
        path: path,
        source: name,
      );
    } on PathNotFoundException {
      // Why: an absent file is an answer here (a locale or context stem
      // that has no file), not a fault; every other failure is raised.
      return null;
    }
  }
}
