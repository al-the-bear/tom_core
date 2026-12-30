/// A login whose tokens arrived but whose session could not be built.
///
/// [AppSession] completes a login in two steps: the backend answers with the
/// principal and the token pair, then the session fetches the principal's
/// resource roles and the authenticated text bundle. If either fetch fails, the
/// login must not be half done — `isLoggedIn` true with no role adapter or no
/// texts behind it. The session stays logged out, the credentials screen shows
/// with the error, and the backend's session is ended.
///
/// Both login paths are driven through the screens: a plain sign-in, and a
/// sign-in that passes its second factor first.
library;

import 'package:advanced_app_client/app/app.dart';
import 'package:advanced_app_client/backend/backend.dart';
import 'package:advanced_app_client/reflection_seed.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Which of the two post-login fetches fails.
enum _Failing { resourceRoles, resources }

/// The in-memory backend, with one of the post-login fetches refused.
class _FailingTailBackend extends InMemoryAppBackend {
  _FailingTailBackend(this.failing);

  final _Failing failing;

  /// How many times the session ended the backend's session.
  int logouts = 0;

  static const message = 'The session could not be loaded.';

  @override
  Future<Map<String, String>> resourceRoles() async {
    if (failing == _Failing.resourceRoles) {
      throw const AppBackendException(message, key: 'test.resource_roles');
    }
    return super.resourceRoles();
  }

  @override
  Future<ResourceBundleDto> resources() async {
    if (failing == _Failing.resources) {
      throw const AppBackendException(message, key: 'test.resources');
    }
    return super.resources();
  }

  @override
  Future<void> logout() async {
    logouts++;
    await super.logout();
  }
}

void main() {
  setUpAll(initializeReflection);

  setUp(() {
    TomTextResourceProvider.setAppResourceProvider(
      TomTextResourceProvider.from(
        Map<String, dynamic>.from(InMemoryAppBackend.loginTexts),
      ),
    );
  });
  tearDown(TomAuthorization.reset);

  final boardFinder = find.byKey(const Key('board-screen'));
  final loginErrorFinder = find.byKey(const Key('login-error'));
  final signInFinder = find.widgetWithText(FilledButton, 'Sign in');

  Future<AppSession> pumpApp(WidgetTester tester, AppBackend backend) async {
    final session = AppSession(backend);
    await tester.pumpWidget(AdvancedTodoApp(session: session));
    await tester.pumpAndSettle();
    return session;
  }

  Future<void> signIn(WidgetTester tester, String user, String pw) async {
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), user);
    await tester.enterText(fields.at(1), pw);
    await tester.tap(signInFinder);
    await tester.pumpAndSettle();
  }

  Future<void> submitChallenge(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const Key('tom-2fa-totp-challenge-code')),
      TomTotp.codeFor('JBSWY3DPEHPK3PXP'),
    );
    await tester.tap(find.byKey(const Key('tom-2fa-totp-challenge-submit')));
    await tester.pumpAndSettle();
  }

  void expectLoggedOutOnCredentials(
    WidgetTester tester,
    AppSession session,
    _FailingTailBackend backend,
  ) {
    expect(session.isLoggedIn, isFalse);
    expect(session.awaitingTwoFactor, isFalse);
    expect(session.authToken, isEmpty);
    expect(session.resourceRoles, isEmpty);
    expect(boardFinder, findsNothing);
    expect(signInFinder, findsOneWidget, reason: 'the credentials phase');
    expect(
      find.descendant(
        of: loginErrorFinder,
        matching: find.text(_FailingTailBackend.message),
      ),
      findsOneWidget,
    );
    expect(backend.logouts, 1, reason: "the backend's session is ended");
  }

  for (final failing in _Failing.values) {
    testWidgets(
      'TC-28-${failing == _Failing.resourceRoles ? '09' : '10'}: a plain '
      'login whose ${failing.name}() fails stays logged out',
      (tester) async {
        final backend = _FailingTailBackend(failing);
        final session = await pumpApp(tester, backend);

        await signIn(tester, 'alice', 'alice-pass');

        expectLoggedOutOnCredentials(tester, session, backend);
      },
    );

    testWidgets(
      'TC-28-${failing == _Failing.resourceRoles ? '11' : '12'}: a second '
      'factor whose ${failing.name}() fails returns to the credentials',
      (tester) async {
        final backend = _FailingTailBackend(failing);
        final session = await pumpApp(tester, backend);

        await signIn(tester, 'dave', 'dave-pass');
        expect(session.awaitingTwoFactor, isTrue);
        await submitChallenge(tester);

        expectLoggedOutOnCredentials(tester, session, backend);
      },
    );
  }
}
