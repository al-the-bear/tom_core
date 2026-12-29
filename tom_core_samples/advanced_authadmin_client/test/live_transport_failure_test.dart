// A live backend whose server cannot be reached: the transport throws instead
// of answering. `LiveAdminBackend` must still raise the one exception the UI
// catches, so the login screen and the editor dialogs report it instead of
// hanging.

import 'dart:io';

import 'package:advanced_authadmin_client/backend/backend.dart';
import 'package:advanced_authadmin_client/reflection_seed.dart';
import 'package:advanced_client_core/advanced_client_core.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'support/admin_console_harness.dart';

/// A transport whose every request fails as a refused connection does.
class _UnreachableTransport implements JsonTransport {
  int calls = 0;

  @override
  Future<HttpJsonResponse> send({
    required String method,
    required Uri uri,
    Map<String, String> headers = const {},
    String? body,
  }) async {
    calls++;
    throw const SocketException('Connection refused');
  }
}

/// A live backend over [transport], wired as `LiveAdminBackend.fromConfig`
/// wires it.
LiveAdminBackend _liveOver(JsonTransport transport) {
  final server = Uri.parse('http://127.0.0.1:1');
  final auth = AuthClient(server, transport: transport);
  final http = AuthorizedHttp(transport, auth);
  return LiveAdminBackend(
    auth,
    AdminApiClient(server, http),
    authenticatedFileTransferClient(server, http),
  );
}

/// The in-memory console, except that creating an account goes to a live
/// backend whose server cannot be reached.
class _CreateGoesNowhere extends InMemoryAdminBackend {
  _CreateGoesNowhere(this.live);

  final LiveAdminBackend live;

  @override
  Future<UserDto> createUser(CreateUserRequest request) =>
      live.createUser(request);
}

void main() {
  setUpAll(initializeReflection);

  setUp(() {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(const <String, dynamic>{}),
    );
  });

  test('TC-37-01: an unreachable server is an AdminBackendException, not the '
      'transport\'s own error', () async {
    final transport = _UnreachableTransport();
    final backend = _liveOver(transport);
    for (final call in <Future<Object?> Function()>[
      () => backend.loginResources(),
      () => backend.login(LoginRequest(username: 'admin', password: 'pw')),
      () => backend.listUsers(),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<AdminBackendException>().having(
            (e) => e.key,
            'key',
            LiveAdminBackend.serverUnreachableKey,
          ),
        ),
      );
    }
    expect(transport.calls, greaterThan(0));
  });

  testWidgets('TC-37-02: a create the server never answers leaves the editor '
      'dialog not busy, with a message', (tester) async {
    await pumpSignedInConsole(
      tester,
      _CreateGoesNowhere(_liveOver(_UnreachableTransport())),
    );
    await tester.tap(find.byKey(const Key('users-create')));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'carol');
    await tester.enterText(fields.at(1), 'pw');
    await tester.enterText(fields.at(2), 'Carol');
    await tester.enterText(fields.at(3), 'carol@todo.example');
    await saveEditor(tester);

    expect(find.byKey(const Key('admin-editor-dialog')), findsOneWidget);
    expect(
      find.textContaining('could not be reached'),
      findsOneWidget,
      reason: 'the failure is reported in the dialog',
    );
    expect(
      tester
          .widget<FilledButton>(
            find.descendant(
              of: find.byKey(const Key('admin-editor-save')),
              matching: find.byType(FilledButton),
            ),
          )
          .onPressed,
      isNotNull,
      reason: 'no longer busy: Save is offered again',
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
