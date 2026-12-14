/// Where a module's source file is read from.
///
/// The modules `widget_base`, `forms`, `actions`, `groups`, `resource_auth`
/// and `theme` live in tom_flutter_ui_forms: this package keeps a file at each
/// old path that only forwards to the forms package's, so its library keeps
/// its URI. A test that reads a module's code reads it through [moduleSource],
/// which answers the forms package's file where this package's forwards.
library;

import 'dart:io';

/// [path] with `/` between segments on every platform, as the documents and
/// the expectations name files; `dart:io` writes `\` on Windows.
extension on FileSystemEntity {
  String get posixPath => path.replaceAll(r'\', '/');
}

/// The package the moved code lives in, as a sibling folder of this one.
const String formsPackage = '../tom_flutter_ui_forms';

/// The file holding the code of [path], a path of this package such as
/// `lib/src/forms/tom_form.dart`: the forms package's file of the same path
/// when there is one, else this package's.
File moduleSource(String path) {
  final moved = File('$formsPackage/$path');
  return moved.existsSync() ? moved : File(path);
}

/// Every `.dart` file under `lib/` of this package and of the forms package,
/// each once, as a path of this package (`lib/src/...`): the files a library
/// of this package reaches, read through [moduleSource].
List<String> libSources() {
  final paths = <String>{};
  for (final root in ['.', formsPackage]) {
    final lib = Directory('$root/lib');
    if (!lib.existsSync()) continue;
    for (final file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.posixPath.endsWith('.dart')) continue;
      paths.add(file.posixPath.substring(root.length + 1));
    }
  }
  return paths.toList()..sort();
}
