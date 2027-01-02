# OpenID Connect Authorization Server Sample

`TomAuthorizationServer` — tom_core_server's OAuth 2.0 / OpenID Connect
authorization server — with the reference implementation of every hook,
serving two tenants with their own issuers and signing keys. It is the server
the end-to-end suite runs against and the target of the OpenID conformance
suite.

> **API unstable.** The Tom Core packages are not semantically versioned yet;
> see `tom_core_server`'s README.

## What it sets up

| Part | What |
| --- | --- |
| Tenants | `acme` with issuer `/t/acme-corp` and an RS256 key, `globex` with issuer `/t/globex-inc` and an ES256 key — `TomTenancy` over the data source `main`, the tenants' keys generated once by `TomTenantKeys` and kept in `tom_tenant_signing_key`, their private halves encrypted under the sample's key-encryption key (`OIDC_SAMPLE_KEK`) |
| Issuers | `TomTenantOidcIssuerResolver` over `TomTenantIssuers.template('<public URL>/t/{tenant}')` |
| Clients | per tenant, `web` — confidential (`client_secret_basic` / `client_secret_post`, secret `web-secret`): authorization code, refresh token, client credentials, token exchange — and `spa` — public (no secret, PKCE): authorization code, refresh token (`TomMemoryOidcClientRegistry`) |
| User | `alice`, signed in at every authorization request with password and one-time password (`TomCallbackOidcUserAuthentication`, a session of `TomSessions` over `tom_session`); claims `name`, `email`, `phone_number` and the others of `TomMapOidcClaimsProvider` |
| Consent | `TomMemoryOidcConsentStore`, asked of `TomAutoOidcConsentPrompt` (consents to what is asked) |
| Policies | `TomDefaultOidcScopePolicy` (with the extra scope `api.read`), `TomDefaultOidcGrantPolicy` (token exchange with the actor `web`), `TomDefaultOidcRateLimitClasses`, `TomDefaultOidcLogoutPages` |
| One-time state | `TomSqlProtocolStateStore` over `tom_protocol_state` |
| Audit | `TomAuditTrailOidcAuditSink` |

Every endpoint of an issuer: `/.well-known/openid-configuration`,
`/.well-known/jwks.json`, `/authorize`, `/token`, `/userinfo`, `/introspect`,
`/revoke`, `/logout`. The registered redirect URIs are
`https://client.example.test/cb` (the end-to-end suite's) and the conformance
suite's (`https://localhost.emobix.co.uk:8443/test/a/tom-core/callback` of a
local suite, `https://www.certification.openid.net/test/a/tom-core/callback`
of the hosted one), with their `post_logout_redirect` siblings.

## Starting it

It needs a database — MariaDB or PostgreSQL, one of `docker-compose.yaml`'s:

```sh
docker compose up -d --wait mariadb
dart run bin/oidc_server_start.dart
```

It listens on `OIDC_SAMPLE_PORT` (default 8095) and prints each tenant's
issuer. The environment chooses the rest:

| Variable | Default | What |
| --- | --- | --- |
| `OIDC_DB_ENGINE` | `mariadb` | `mariadb` (port 3342) or `postgresql` (port 5442) |
| `OIDC_DB_HOST`, `OIDC_DB_PORT`, `OIDC_DB_USER`, `OIDC_DB_PASSWORD`, `OIDC_DB_NAME` | the compose services | the database |
| `OIDC_SAMPLE_PORT` | `8095` | the port |
| `OIDC_SAMPLE_PUBLIC_URL` | `http://localhost:<port>` | the URL clients reach the server at; the issuers are `<public URL>/t/<slug>` |
| `OIDC_SAMPLE_KEK` | a fixed development key | 32 bytes, base64: the key-encryption key the tenants' private keys are wrapped under |

The tenants' tables are made by the framework's reference migrations, copied
in each engine's form to `database_migrations/<engine>/tenant/default/main/`
(`tom_tenant_signing_key`, `tom_session`); the one-time state
(`tom_protocol_state`) and the data keys (`tom_encryption_key`) are created on
first use.

The deployment's own signing falls back to the machine's development key
(`TomDevMode`), as a sample may; a deployment configures its keys. Stop it with
Ctrl-C; a restart on the same database keeps the tenants' keys.

## The end-to-end suite

`test/end_to_end_test.dart` starts the sample on a free port and drives it over
HTTP: the two tenants' discovery documents, issuers and keys differ; the code
flow with PKCE (and without it, refused); the code exchange with the verifier;
userinfo; a refresh rotating the token and a reused one ending the family;
client credentials; token exchange carrying `act`; introspection; revocation;
RP-initiated logout; a confidential client's code flow. It runs on each engine
against a fresh database:

```sh
testkit :test --profile live-mariadb --profile live-postgresql
```

## Pointing the OpenID conformance suite at it

The OpenID Foundation's conformance suite tests an OpenID Provider from the
outside. It runs hosted (`https://www.certification.openid.net/`) or locally
(`https://gitlab.com/openid/conformance-suite`, `docker compose up` in its
checkout, then `https://localhost.emobix.co.uk:8443/`).

1. Make the sample reachable from the suite. The hosted suite needs a public
   HTTPS URL — a reverse proxy or tunnel in front of port 8095 — passed as
   `OIDC_SAMPLE_PUBLIC_URL`, e.g.
   `OIDC_SAMPLE_PUBLIC_URL=https://oidc.example.com dart run bin/oidc_server_start.dart`.
   A local suite in Docker reaches the host as `host.docker.internal`:
   `OIDC_SAMPLE_PUBLIC_URL=http://host.docker.internal:8095`.
2. Create a test plan — *OpenID Connect Core: Basic Certification Profile
   Authorization server test*, or the *Config* one (the *Dynamic* plans need a
   registration endpoint, which the server has none of) — with server metadata
   *discovery*, client registration *static_client*, and the alias `tom-core`
   (the registered redirect URIs end in `/test/a/tom-core/callback`).
3. Configuration: discovery URL
   `<public URL>/t/acme-corp/.well-known/openid-configuration`; client
   `web` with secret `web-secret` (client authentication
   `client_secret_basic`); second client `spa` — a public client, so use it only
   in plans that allow `none` — or `web` of `globex-inc`; the user is signed in
   without a page, so no login steps are needed.
4. Run the plan. The server offers the code flow only (`response_types_supported`
   is `code`) and no dynamic client registration.

The hand-run todo `tom_uam/uamoidc11_baaj-as-conformance-by-hand` records the runs.
