// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A program's macOS keychain item, in a scratch keychain, never the login
/// keychain: one item per program, made by the process itself, whose access
/// list trusts that process alone and not `/usr/bin/security`, so `security`
/// (any other program of the user) gets no silent read; written in place;
/// the items the `security` command line made moved into it and deleted.
/// Demo values only.
@TestOn('mac-os')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';

const _service = 'tom-core-storage-demo';

void main() {
  late Directory dir;
  late String keychain;

  ProcessResult security(List<String> args) =>
      Process.runSync('/usr/bin/security', args);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tomkc');
    keychain = '${dir.path}/scratch.keychain-db';
    for (final args in [
      ['create-keychain', '-p', 'demo-keychain-pw', keychain],
      ['unlock-keychain', '-p', 'demo-keychain-pw', keychain],
      ['set-keychain-settings', keychain],
    ]) {
      final r = security(args);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }
  });
  tearDown(() {
    security(['delete-keychain', keychain]);
    dir.deleteSync(recursive: true);
  });

  /// The programs the item [account]'s access list trusts for decrypt.
  List<String> trusted(String account) {
    final dump = '${security(['dump-keychain', '-a', keychain]).stdout}';
    final item = dump.substring(dump.indexOf('"$account"'));
    final decrypt = item.substring(item.indexOf('decrypt'));
    final apps = RegExp(
      r'applications \((\d+)\):\n((?:\s+\d+: .*\n)+)',
    ).firstMatch(decrypt)!;
    return [
      for (final line in apps[2]!.trim().split('\n'))
        line.trim().replaceFirst(RegExp(r'^\d+: '), '').split(' (').first,
    ];
  }

  void addLegacy(String handle, String value) {
    final r = security([
      'add-generic-password',
      '-a',
      handle,
      '-s',
      _service,
      '-w',
      base64.encode(utf8.encode(value)),
      keychain,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
  }

  test('one item, written and read in place; its access list trusts this '
      'process alone, not /usr/bin/security', () {
    final item = TomMacKeychainItem(
      service: _service,
      account: '$_service.program.demo',
      label: 'Demo program',
      keychainPath: keychain,
    );
    expect(item.isAvailable(), isTrue);
    expect(item.read('demo.1'), isNull);
    item.write('demo.1', 'demo-key');
    item.write('demo.link-key', 'demo-link-key');
    expect(item.read('demo.1'), 'demo-key');
    item.delete('demo.1');
    expect(item.readAll(), {'demo.link-key': 'demo-link-key'});

    final apps = trusted('$_service.program.demo');
    expect(apps, hasLength(1), reason: 'one trusted program: $apps');
    expect(apps.single, isNot(contains('/usr/bin/security')));
    // This process's program: the Dart VM beside the `dart` command.
    expect(
      File(apps.single).resolveSymbolicLinksSync(),
      startsWith(File(Platform.resolvedExecutable).resolveSymbolicLinksSync()),
    );
    // So another program of the user (`security` included) gets the
    // keychain's prompt, never a silent read. (Not tried here: the prompt
    // would wait for the desktop's user.)
    expect(item.deleteItem(), isTrue);
    expect(item.deleteItem(), isFalse);
    expect(item.readAll(), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('the legacy items move into the program\'s item and are deleted; '
      'another program\'s are left', () async {
    addLegacy('demo.key-file.0123', 'demo-key-file');
    addLegacy('demo.token.vault', 'demo-token');
    addLegacy('demo.admin.42', 'demo-admin-key');
    final legacy = TomMacLegacyKeychain(
      service: _service,
      keychainPath: keychain,
    );
    expect(
      await legacy.handles(),
      containsAll(['demo.key-file.0123', 'demo.admin.42']),
    );
    expect(await legacy.read('demo.token.vault'), 'demo-token');

    final service = TomMacKeychainItem(
      service: _service,
      account: '$_service.program.service',
      label: 'Demo service',
      keychainPath: keychain,
    );
    // A newer value the item holds already wins.
    service.write('demo.token.vault', 'demo-newer-token');
    bool isAdmin(String h) => h.startsWith('demo.admin.');
    final moved = await service.migrate(legacy, (h) => !isAdmin(h));
    expect(moved, unorderedEquals(['demo.key-file.0123', 'demo.token.vault']));
    expect(service.readAll(), {
      'demo.token.vault': 'demo-newer-token',
      'demo.key-file.0123': 'demo-key-file',
    });
    final left = await legacy.handles();
    expect(left, isNot(contains('demo.key-file.0123')));
    expect(left, isNot(contains('demo.token.vault')));
    expect(left, contains('demo.admin.42'));
    expect(
      trusted('$_service.program.service'),
      isNot(contains('/usr/bin/security')),
    );

    final app = TomMacKeychainItem(
      service: _service,
      account: '$_service.program.app',
      label: 'Demo app',
      keychainPath: keychain,
    );
    expect(await app.migrate(legacy, isAdmin), ['demo.admin.42']);
    expect(app.read('demo.admin.42'), 'demo-admin-key');
    // Nothing left to move; the program items themselves are never moved.
    expect(await app.migrate(legacy, isAdmin), isEmpty);
    expect(await service.migrate(legacy, (_) => true), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 1)));

  test('an item another program made refuses this program\'s delete', () {
    final r = security([
      'add-generic-password',
      '-a',
      '$_service.program.other',
      '-s',
      _service,
      '-w',
      'demo',
      keychain,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(
      TomMacKeychain.instance.delete(
        _service,
        '$_service.program.other',
        keychain,
      ),
      tomMacErrSecInvalidOwnerEdit,
    );
    expect(
      TomMacKeychain.instance.add(
        _service,
        '$_service.program.mine',
        Uint8List.fromList(utf8.encode('demo')),
        'demo',
        keychain,
      ),
      0,
    );
    expect(
      TomMacKeychain.instance.delete(
        _service,
        '$_service.program.mine',
        keychain,
      ),
      0,
    );
  });

  test('status texts', () {
    expect(
      tomMacKeychainStatusText(tomMacErrSecItemNotFound),
      'the item is not there',
    );
    expect(tomMacKeychainStatusText(-25308), contains('locked'));
    expect(tomMacKeychainStatusText(-128), contains('refused'));
  });
}
