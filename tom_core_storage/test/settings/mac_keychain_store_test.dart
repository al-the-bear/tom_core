// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The program's one macOS keychain item as a `TomSecretStore`, in a
/// scratch keychain: read, written, deleted; the `security` items of its
/// service moved in as they are asked for (or all at once); and
/// `TomDesktopSecretStore` on macOS keeping its secrets there by default.
/// Demo values only.
@TestOn('mac-os')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_storage/io.dart';

const _service = 'tom-core-storage-demo';

void main() {
  late Directory dir;
  late String keychain;

  ProcessResult security(List<String> args) =>
      Process.runSync('/usr/bin/security', args);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('tomkcs');
    keychain = '${dir.path}/scratch.keychain-db';
    for (final args in [
      ['create-keychain', '-p', 'demo-keychain-pw', keychain],
      ['unlock-keychain', '-p', 'demo-keychain-pw', keychain],
      ['set-keychain-settings', keychain],
    ]) {
      expect(security(args).exitCode, 0);
    }
  });
  tearDown(() {
    security(['delete-keychain', keychain]);
    dir.deleteSync(recursive: true);
  });

  void addLegacy(String handle, String value) => expect(
    security([
      'add-generic-password',
      '-a',
      handle,
      '-s',
      _service,
      '-w',
      base64.encode(utf8.encode(value)),
      keychain,
    ]).exitCode,
    0,
  );

  Future<List<String>> legacyHandles() =>
      TomMacLegacyKeychain(service: _service, keychainPath: keychain).handles();

  TomMacKeychainItem item(String program) => TomMacKeychainItem(
    service: _service,
    account: '$_service.program.$program',
    label: 'demo',
    keychainPath: keychain,
  );

  test('the item as a secret store; the legacy items moved at once', () async {
    addLegacy('demo.repository-key.0123', 'demo-repository-key');
    addLegacy('demo.admin.1', 'demo-admin-key');
    final store = TomMacKeychainItemStore(
      item('service'),
      legacy: TomMacLegacyKeychain(service: _service, keychainPath: keychain),
      owns: (h) => !h.startsWith('demo.admin.'),
    );
    expect(await store.isAvailable(), isTrue);
    await store.write('demo.key-file.0123', 'demo-key-file');
    expect(await store.read('demo.key-file.0123'), 'demo-key-file');
    expect(await store.migrate(), ['demo.repository-key.0123']);
    expect(await store.read('demo.repository-key.0123'), 'demo-repository-key');
    await store.delete('demo.key-file.0123');
    expect(await store.read('demo.key-file.0123'), isNull);
    // Another program's handle stays where it is.
    expect(await store.read('demo.admin.1'), isNull);
    expect(await legacyHandles(), ['demo.admin.1']);
  });

  test('a legacy item is moved in when it is asked for; a write or delete '
      'leaves no copy behind', () async {
    addLegacy('demo.a', 'value-a');
    addLegacy('demo.b', 'value-b');
    addLegacy('demo.c', 'value-c');
    final store = TomMacKeychainItemStore(
      item('lazy'),
      legacy: TomMacLegacyKeychain(service: _service, keychainPath: keychain),
    );
    expect(await store.read('demo.a'), 'value-a');
    expect(item('lazy').readAll(), {'demo.a': 'value-a'});
    expect(await legacyHandles(), unorderedEquals(['demo.b', 'demo.c']));
    await store.write('demo.b', 'value-b2');
    await store.delete('demo.c');
    expect(await legacyHandles(), isEmpty);
    expect(await store.read('demo.b'), 'value-b2');
    expect(await store.read('demo.c'), isNull);
    expect(await store.read('demo.never'), isNull);
  });

  test('TomDesktopSecretStore on macOS keeps its secrets in the program\'s '
      'item by default, moving what security kept before', () async {
    addLegacy('demo.old', 'kept-by-security');
    final store = TomDesktopSecretStore(
      service: _service,
      macAccount: '$_service.program.desktop',
      macKeychainPath: keychain,
    );
    expect(store.macItemStore, isNotNull);
    expect(await store.isAvailable(), isTrue);
    await store.write('demo.new', 'ü "quoted" \u{1F511}');
    expect(await store.read('demo.new'), 'ü "quoted" \u{1F511}');
    expect(await store.read('demo.old'), 'kept-by-security');
    expect(item('desktop').readAll(), {
      'demo.new': 'ü "quoted" \u{1F511}',
      'demo.old': 'kept-by-security',
    });
    expect(await legacyHandles(), isEmpty);
    // The old way on request.
    expect(
      TomDesktopSecretStore(
        service: _service,
        macSecurityCommand: true,
      ).macItemStore,
      isNull,
    );
  });

  test('a program\'s account when none is named', () {
    expect(tomMacProgramAccount('demo', program: 'tool'), 'demo.program.tool');
    expect(tomMacProgramAccount('demo'), startsWith('demo.program.'));
  });
}
