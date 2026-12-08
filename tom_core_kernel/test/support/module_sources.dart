/// Where a module's source file is read from.
///
/// Part of the kernel's modules lives in tom_core_kernel_base: the kernel keeps
/// a file at each old path that only forwards to the base's, so its library
/// keeps its URI. A test that reads a module's declarations reads them through
/// [moduleSource], which answers the base's file where the kernel's forwards.
library;

import 'dart:io';

/// The package the moved code lives in, as a sibling folder of this one.
const String kernelBasePackage = '../tom_core_kernel_base';

/// The file holding the declarations of [path], a kernel path such as
/// `lib/src/tombase/json/json_serializable.dart`: the base's file of the same
/// path when there is one, else the kernel's.
File moduleSource(String path) {
  final base = File('$kernelBasePackage/$path');
  return base.existsSync() ? base : File(path);
}
