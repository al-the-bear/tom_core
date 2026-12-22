/// One provider account in two tenants, with the memory stores: the same
/// (issuer, subject) linked to an account in `acme` and to one in `globex`,
/// each tenant's lookup (the sign-in's, `localUsernameFor` in
/// `TomOAuthAuthenticationService`) finding its own, `identitiesOf` listing only
/// the tenant's links and `unlink` removing only the tenant's link and grant.
/// The memory stores key by the tenant in context, so the cases run under each
/// isolation model alike; `external_identity_per_tenant_db_test.dart` runs them
/// against the persistent stores and a database.
library;

import 'package:tom_core_server/tom_core_server.dart';
import 'package:test/test.dart';

import 'fixtures/external_identity_cases.dart';
import 'fixtures/reflection_fixture.reflection.dart';

Future<T> _inTenant<T>(String tenant, Future<T> Function() body) =>
    TomTenantContext.run(tenant, body);

void main() {
  setUpAll(initializeReflection);

  group('the memory stores', () {
    for (final isolation in TomTenantIsolation.values) {
      group('with tenants isolated by ${isolation.name}', () {
        late TomMemoryOAuthTokenStore tokens;
        late TomMemoryExternalIdentityStore identities;

        setUp(() {
          tokens = TomMemoryOAuthTokenStore();
          identities = TomMemoryExternalIdentityStore(tokenStore: tokens);
        });

        externalIdentityPerTenantCases(
          identities: () => identities,
          tokens: () => tokens,
          runFor: _inTenant,
        );
      });
    }
  });
}
