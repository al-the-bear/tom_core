/// The pins of server identity keys kept in a file of the user's alone
/// (`dart:io`; exported by `tom_core_kernel_io.dart`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_basics/tom_basics.dart' show TomClock;

import 'server_identity.dart';

/// Pins kept in [file]: JSON `{version: 1, services: [pin, ...]}`, each pin
/// as [TomServerIdentityPin.toJson] writes it — the Tom Secrets Manager's
/// pin file format, so the two read each other's files. Written atomically,
/// readable and writable by its owner alone (POSIX; on Windows the folder's
/// own permissions apply).
final class TomServerIdentityPinFile implements TomServerIdentityPins {
  /// The pins in [file].
  TomServerIdentityPinFile(this.file);

  /// The file.
  final File file;

  @override
  Future<List<TomServerIdentityPin>> all() async {
    if (!file.existsSync()) return [];
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FormatException {
      throw FileSystemException('the pin file cannot be read', file.path);
    }
    final services = json is Map ? json['services'] : null;
    return [
      if (services is List)
        for (final s in services) ?TomServerIdentityPin.fromJson(s),
    ];
  }

  Future<void> _write(List<TomServerIdentityPin> pins) async {
    final dir = file.parent;
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
      if (!Platform.isWindows) Process.runSync('chmod', ['700', dir.path]);
    }
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({
        'version': 1,
        'services': [for (final p in pins) p.toJson()],
      })}\n',
      flush: true,
    );
    if (!Platform.isWindows) Process.runSync('chmod', ['600', temp.path]);
    temp.renameSync(file.path);
  }

  @override
  Future<void> pin(
    String host,
    String? runtime,
    List<int> key,
    TomServerPinSource source,
  ) async {
    final pins = await all()
      ..removeWhere((p) => p.host == host && p.runtime == runtime)
      ..add(
        TomServerIdentityPin(
          host: host,
          runtime: runtime,
          key: Uint8List.fromList(key),
          source: source,
          at: TomClock.current.now().toUtc(),
        ),
      );
    await _write(pins);
  }

  @override
  Future<int> remove(String host, String? runtime) async {
    final pins = await all();
    final before = pins.length;
    pins.removeWhere(
      (p) => p.host == host && (runtime == null || p.runtime == runtime),
    );
    if (pins.length != before) await _write(pins);
    return before - pins.length;
  }
}
