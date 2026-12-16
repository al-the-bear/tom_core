/// The clock file: [TomFileClockSettingStore].
///
/// `dart:io` only, so it is exported by `tom_core_kernel_io.dart`; the clock
/// and the store contract are in `controllable_clock.dart`.
library;

import 'dart:convert';
import 'dart:io';

import '../little_things/atomic_file.dart';
import '../little_things/file_mutex.dart';
import 'controllable_clock.dart';

/// A [TomClockSettingStore] in a file — the clock file.
///
/// Every node of a test installation whose clock reads the same file answers
/// the same time: put it on a volume they all mount. A write holds the file's
/// guard ([tomWithFileLock]) across its read and its write, so two nodes
/// advancing at once both advance; it replaces the file whole
/// ([tomWriteFileAtomically]), so a reader never sees half a setting. No file
/// means no setting.
class TomFileClockSettingStore extends TomClockSettingStore {
  /// The store in the file at [path].
  TomFileClockSettingStore(String path) : file = File(path);

  /// The clock file.
  final File file;

  @override
  TomClockSetting? read() {
    if (!file.existsSync()) return null;
    final String text;
    try {
      text = file.readAsStringSync();
    } on PathNotFoundException {
      return null;
    }
    return TomClockSetting.fromJson(jsonDecode(text));
  }

  @override
  TomClockSetting? update(
    TomClockSetting? Function(TomClockSetting? current) change,
  ) => tomWithFileLock(File(tomFileLockPath(file.path)), () {
    final next = change(read());
    if (next == null) {
      if (file.existsSync()) file.deleteSync();
    } else {
      tomWriteFileAtomically(file, jsonEncode(next.toJson()));
    }
    return next;
  });
}
