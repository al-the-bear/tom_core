/// The session's refresh token kept in this desktop's real keychain: a
/// sign-in keeps it, the next run resumes the session from it, a renewal
/// replaces it and signing out deletes it — read back from the operating
/// system's store at every step.
///
/// macOS: a scratch keychain the test creates and deletes (never the login
/// keychain). Linux: the session's Secret Service — on a headless machine run
/// the test inside `dbus-run-session` with an unlocked gnome-keyring
/// (`doc/secure_token_store.md`). Windows: the Credential Manager of an
/// interactive logon (a key-based SSH logon has none). Where the keychain does
/// not answer the test is skipped, saying why.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_flutter/tom_core_flutter.dart';
import 'package:tom_core_storage/io.dart';

const _service = 'tom-core-flutter-os-test';

/// A token the client can store: not signed, which the client never checks.
String _jwt(String generation) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(minutes: 15));
  return '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${part({'username': 'ada', 'generation': generation, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.'
      'c2lnbmF0dXJl';
}

TomAuthenticationResult _pair(String refresh) => TomAuthenticationResult()
  ..authenticationToken = _jwt(refresh)
  ..authorizationToken = _jwt(refresh)
  ..refreshToken = refresh;

/// A server rotating `r<n>` to `r<n+1>`.
class _Server implements TomSessionTransport {
  int generation = 0;
  final presented = <String>[];

  @override
  Future<TomAuthenticationResult> refresh(String refreshToken) async {
    presented.add(refreshToken);
    if (refreshToken != 'r$generation') {
      return TomAuthenticationResult('login.error.session.refresh.reused');
    }
    generation++;
    return _pair('r$generation');
  }

  @override
  Future<void> logout() async {}
}

void main() {
  Directory? scratch;
  late TomDesktopSecretStore os;
  late TomSecureTokenStore tokens;
  String? skip;

  setUpAll(() async {
    String? keychain;
    if (Platform.isMacOS) {
      scratch = Directory.systemTemp.createTempSync('tomsts');
      keychain = '${scratch!.path}/scratch.keychain-db';
      for (final args in [
        ['create-keychain', '-p', 'demo-keychain-pw', keychain],
        ['unlock-keychain', '-p', 'demo-keychain-pw', keychain],
        ['set-keychain-settings', keychain],
      ]) {
        Process.runSync('/usr/bin/security', args);
      }
    }
    os = TomDesktopSecretStore(
      service: _service,
      macAccount: '$_service.program.test',
      macKeychainPath: keychain,
    );
    tokens = await TomSecureTokenStore.open(service: _service, secrets: os);
    if (!tokens.persists) {
      skip =
          'the keychain of this session does not answer '
          '(${Platform.operatingSystem})';
    }
  });

  tearDownAll(() async {
    if (skip == null) await os.delete(TomSecureTokenStore.defaultHandle);
    if (scratch != null) {
      Process.runSync('/usr/bin/security', [
        'delete-keychain',
        '${scratch!.path}/scratch.keychain-db',
      ]);
      scratch!.deleteSync(recursive: true);
    }
  });

  test('STS-OS: kept on sign-in, resumed by the next run, replaced on '
      'renewal, deleted on sign-out — in the operating system\'s keychain '
      '(${Platform.operatingSystem})', () async {
    if (skip != null) {
      markTestSkipped(skip!);
      return;
    }
    final server = _Server();
    Future<String?> inKeychain() => os.read(TomSecureTokenStore.defaultHandle);

    TomBearerAuthentication.clearTokens();
    await TomSessionClient(server, tokenStore: tokens).store(_pair('r0'));
    expect(await inKeychain(), 'r0');

    // The next run: nothing in memory, the session resumed from the keychain.
    TomBearerAuthentication.clearTokens();
    final nextRun = TomSessionClient(
      server,
      tokenStore: await TomSecureTokenStore.open(
        service: _service,
        secrets: os,
      ),
    );
    expect(await nextRun.resume(), TomSessionRenewal.renewed);
    expect(server.presented, ['r0']);
    expect(TomBearerAuthentication.refreshToken, 'r1');
    expect(await inKeychain(), 'r1');

    await nextRun.logout();
    expect(await inKeychain(), isNull);
    expect(TomBearerAuthentication.refreshToken, isNull);
  });
}
