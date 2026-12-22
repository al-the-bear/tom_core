/// The assertions of `external_identity_per_tenant_test.dart` and its `_db`
/// sibling: one provider account linked in two tenants, run against the stores
/// a caller hands in.
library;

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

const _issuer = 'https://idp.example.com';
const _subject = 'sub-shared';
const sharedExternalIdentity = TomExternalIdentity(
  issuer: _issuer,
  subject: _subject,
);

TomOAuthTokenGrant _grant(String token) =>
    TomOAuthTokenGrant(accessToken: token, scope: 'openid');

/// The per-tenant assertions, over [identities] and [tokens] with [runFor]
/// running a body as a tenant.
void externalIdentityPerTenantCases({
  required TomExternalIdentityStore Function() identities,
  required TomOAuthTokenStore Function() tokens,
  required Future<T> Function<T>(String tenant, Future<T> Function() body)
  runFor,
}) {
  Future<void> linkBoth() async {
    await runFor('acme', () async {
      await identities().link(sharedExternalIdentity, 'alice');
      await tokens().store(_issuer, _subject, _grant('acme-token'));
    });
    await runFor('globex', () async {
      await identities().link(sharedExternalIdentity, 'gus');
      await tokens().store(_issuer, _subject, _grant('globex-token'));
      // An equal username in the other tenant, linked to another subject.
      await identities().link(
        const TomExternalIdentity(issuer: _issuer, subject: 'sub-other'),
        'alice',
      );
    });
  }

  test('EI-1: the same issuer and subject link to an account in each tenant, '
      "and each tenant's lookup finds its own", () async {
    await linkBoth();
    expect(
      await runFor(
        'acme',
        () => identities().localUsernameFor(sharedExternalIdentity),
      ),
      'alice',
    );
    expect(
      await runFor(
        'globex',
        () => identities().localUsernameFor(sharedExternalIdentity),
      ),
      'gus',
    );
    expect(
      (await runFor(
        'acme',
        () => tokens().read(_issuer, _subject),
      ))!.accessToken,
      'acme-token',
    );
    expect(
      (await runFor(
        'globex',
        () => tokens().read(_issuer, _subject),
      ))!.accessToken,
      'globex-token',
    );
  });

  test(
    "EI-2: identitiesOf in one tenant lists none of the other's links",
    () async {
      await linkBoth();
      final acme = await runFor(
        'acme',
        () => identities().identitiesOf('alice'),
      );
      expect([for (final link in acme) link.subject], [_subject]);
      expect(acme.single.issuer, _issuer);
      final globex = await runFor(
        'globex',
        () => identities().identitiesOf('alice'),
      );
      expect([for (final link in globex) link.subject], ['sub-other']);
      expect(
        await runFor('globex', () => identities().identitiesOf('gus')),
        hasLength(1),
      );
      expect(
        await runFor('acme', () => identities().identitiesOf('gus')),
        isEmpty,
      );
    },
  );

  test(
    'EI-3: unlink in one tenant removes only its link and its grant',
    () async {
      await linkBoth();
      await runFor('acme', () => identities().unlink(_issuer, _subject));
      expect(
        await runFor(
          'acme',
          () => identities().localUsernameFor(sharedExternalIdentity),
        ),
        isNull,
      );
      expect(
        await runFor('acme', () => tokens().read(_issuer, _subject)),
        isNull,
      );
      expect(
        await runFor(
          'globex',
          () => identities().localUsernameFor(sharedExternalIdentity),
        ),
        'gus',
      );
      expect(
        (await runFor(
          'globex',
          () => tokens().read(_issuer, _subject),
        ))!.accessToken,
        'globex-token',
      );
    },
  );
}
