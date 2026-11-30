/// Tests for the auth server's two resource endpoints.
///
/// The auth server serves the **public** login texts
/// (`/auth/resources/login`) and the **admin-gated** console texts
/// (`/admin/resources`). The done-when: the login bundle is reachable
/// unauthenticated and returns the login keys; the admin bundle returns the
/// console keys and is rejected for anyone but an `admin`. The bundles are pure
/// text, so this verifies directly against [AuthResourceBundles] and the
/// contract's access policy, with no server or MariaDB.
library;

import 'package:advanced_auth_server/advanced_auth_server.dart';
import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:test/test.dart';

TomPrincipal _principal({required List<String> roles}) => TomPrincipal(
  authenticated: true,
  aci: TomAccessControlInformation(roles: roles),
);

void main() {
  group('login resource bundle (public)', () {
    test('loginBundle carries the public login + adminLogin texts', () {
      final texts = AuthResourceBundles.loginBundle().texts;
      expect(texts['login.username.label'], 'Username');
      expect(texts['login.username.hint'], 'alice, bob, carol, dave or erin');
      expect(texts['login.password.label'], 'Password');
      expect(texts['adminLogin.username.hint'], 'admin');
      expect(texts['adminLogin.password.label'], 'Password');
    });

    test('loginBundle carries the second-factor texts for both clients', () {
      // The code phase is reached *mid-login*, when the only bundle in hand is
      // this public one — the authenticated bundle needs a session the interim
      // token does not provide. So the second-factor chrome ships here, as a
      // sibling scope of `login`/`adminLogin`, not in the console bundle.
      final texts = AuthResourceBundles.loginBundle().texts;
      // The app client renders the phase with the framework's own flow panel,
      // which resolves `two_factor.*` (Tom2FATexts) and the mechanism
      // descriptor's `two_factor.<type>.*` — so those keys, not a per-app
      // scope, are what the bundle must carry for it.
      expect(texts['two_factor.challenge.title'], 'Two-step verification');
      expect(texts['two_factor.totp.challenge.codeLabel'], 'Verification code');
      expect(texts['two_factor.totp.challenge.submit'], 'Verify');
      // The countdown the challenge panel renders, and the line it shows once a
      // rollover has overtaken a typed code. Both carry a placeholder or none;
      // the first must keep its, or the panel renders the sentence without the
      // number it is about.
      expect(
        texts['two_factor.totp.challenge.expiresIn'],
        contains(r'${seconds}'),
      );
      expect(texts['two_factor.totp.challenge.codeChanged'], isNotEmpty);
      expect(texts['two_factor.attemptsRemaining'], contains(r'${count}'));
      // Enrolment is the other half of the same flow: the chooser, the offer's
      // decline affordance, and the TOTP set-up panel.
      expect(texts['two_factor.choose.title'], 'Set up two-step verification');
      expect(texts['two_factor.skip.label'], 'Not now');
      expect(texts['two_factor.totp.name'], 'Authenticator app');
      // The two dead-end messages, which are about different dead ends: the
      // chooser cannot offer a factor to *set up*, while the challenge stop
      // cannot render the one already owed. A bundle carrying only the first
      // would show an enrolment message to a user being challenged.
      expect(texts['two_factor.error.noRenderableMethods'], contains('set up'));
      expect(
        texts['two_factor.error.unrenderableChallenge'],
        contains('newer version'),
      );
      // And the two lapsed-deadline notices, which are notices rather than
      // refusals: the panel stays up, so the wording has to tell the user what
      // to do rather than only that something is wrong.
      expect(texts['two_factor.error.enrolmentExpired'], contains('expired'));
      expect(texts['two_factor.error.challengeExpired'], contains('expired'));
      expect(texts['two_factor.totp.enrol.submit'], 'Confirm');
      // The admin console still renders its own code form, so it keeps its own
      // scope — including the `${digits}`/`${count}` texts it substitutes into.
      expect(texts['adminTwoFactor.code.label'], 'Verification code');
      expect(texts['adminTwoFactor.intro'], contains(r'${digits}'));
      expect(texts['adminTwoFactor.attemptsRemaining'], contains(r'${count}'));
    });

    test('the loginResources handler returns the login bundle', () async {
      final dto = await AdvancedAuthApiService().loginResources();
      // Reflection-first DTOs carry no value `==`; compare the wire payload.
      expect(dto.texts, AuthResourceBundles.loginBundle().texts);
    });

    test('login resources are reachable unauthenticated', () {
      expect(
        authApi.endpoints['authLoginResources']!.access!.checkAccessibility(
          null,
        ),
        isTrue,
      );
    });
  });

  group('admin console resource bundle (admin-gated)', () {
    test('adminConsoleBundle carries the editor + grants texts', () {
      final texts = AuthResourceBundles.adminConsoleBundle().texts;
      expect(texts['adminConsole.title'], 'Advanced Todo — Admin console');
      expect(texts['user.username.label'], 'Username');
      expect(texts['user.displayName.label'], 'Display name');
      expect(texts['role.key.label'], 'Key');
      expect(texts['group.name.label'], 'Name');
      expect(texts['grants.title'], isNotNull);
    });

    test('the adminResources handler returns the console bundle', () async {
      final dto = await AdvancedAdminApiService().resources();
      // Reflection-first DTOs carry no value `==`; compare the wire payload.
      expect(dto.texts, AuthResourceBundles.adminConsoleBundle().texts);
    });

    test(
      'admin resources require the admin role (reject anon + non-admin)',
      () {
        final access = adminApi.endpoints['adminResources']!.access!;
        expect(access.checkAccessibility(null), isFalse);
        expect(
          access.checkAccessibility(_principal(roles: ['editor'])),
          isFalse,
        );
        expect(access.checkAccessibility(_principal(roles: ['admin'])), isTrue);
      },
    );
  });
}
