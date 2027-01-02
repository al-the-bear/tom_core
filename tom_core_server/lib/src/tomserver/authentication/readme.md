# authentication

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Server-side login. A `TomAuthenticationService` verifies credentials and returns
a `TomAuthenticationInfo` pairing the authenticated `TomPrincipal` with its
access-control definition. `TomAuthenticationServer` drives the flow (including
the optional second factor via `Tom2FAService`); `TomDummyAuthenticationService`
is a no-op implementation for tests and bring-up that accepts any non-`"GUEST"`
user.

## The seam every login goes through

**A credential is verified in exactly one place, and everything that happens
after it has been verified happens in exactly one place.** That is the whole
design of this module, and it is what the sections below elaborate rather than
qualify.

`TomAuthenticationService.authenticateUser` is the *first* half: it turns a
credential into a `TomPrincipal`. A deployment's user table, an LDAP directory
and an OAuth provider are three answers to that one question, so they are three
implementations of that one contract — never three entry points.

`TomAuthenticationServer._completeLogin` is the *second* half: given a resolved
principal it asks `Tom2FAPolicy` whether a second factor is owed, branches into
challenge or enrolment if so, and otherwise mints the token pair through
`_issueTokens`. Nothing in that half knows or asks *how* the principal was
resolved, and nothing may be re-stated outside it.

The consequence to hold on to: a login that resolves a principal by some new
means gets the 2FA policy, the enrolment offer, the stored-timezone
resolution, the interim-token discipline and the claim set **for free and
identically**, because it reaches them through the same code, not through a
second copy that agrees today.

### External identity (OAuth / OIDC) is an implementation of that seam

`TomOAuthAuthenticationService` **implements `TomAuthenticationService`**. It is
not a parallel login path and must never become one.

- It receives a `TomOAuthCredential` (authorization code + state) in
  `TomAuthenticationData.key` — the slot that carries a password for a password
  login, typed `Object?` for exactly this reason.
- It exchanges that code with the provider, maps the external claims onto a
  local account through the linking table, and returns an ordinary
  `TomAuthenticationInfo`.
- It then **stops**. It issues no token, consults no 2FA policy and makes no
  session decision. `TomAuthenticationServer.authenticateExternal` hands its
  result to the same `_completeLogin` a password login reaches, so an
  externally-authenticated principal is challenged for its second factor,
  offered enrolment, and issued exactly the claims a password login would have
  produced for that principal.
- Password logins are not disturbed by its presence: the service takes an
  optional `delegate` and passes any non-`TomOAuthCredential` straight through,
  so wiring it up is one line and an account may hold a password *and* several
  external identities at once.

**The decision this records, and which the implementation must not quietly
reverse:** there is no "OAuth login endpoint" that mints tokens. `/oauth/*`
carries the *protocol* (provider list, authorization redirect, callback); the
*login* it results in is the same login every other credential produces. Any
change that gives the external path its own token issuance, its own 2FA check,
or its own principal-to-claims projection is a regression of this design even if
every test still passes, because the two copies will drift and the copy that
drifts is the one that stops asking for a second factor.

### Single sign-on: one login over two protocols

An enterprise identity provider speaks OpenID Connect or SAML 2.0, and both are
the *same* external login. `TomOAuthProviderConfig` and `TomSamlProviderConfig`
both implement `TomExternalProvider` (`external_provider.dart`) — id, issuer,
provisioning mode, role mapping, clock skew — and `TomOAuthAuthenticationService`
links, provisions and maps roles against that type alone. `TomOAuthFlow` is the
one entry point: a provider id naming a SAML identity provider is begun and
completed through its `saml` field, a `TomSamlFlow` sharing the same
pending-authorization store, so a login page drives both through `/oauth/*`.

- **OpenID Connect** providers (Entra ID, Okta, Keycloak) set `discovery: true`
  and name their issuer; `TomOAuthProviders.load` reads the endpoints from the
  issuer's discovery document at start-up and refuses a document published for
  another issuer. Every `openid` flow sends a nonce the `id_token` must return.
  The `id_token` is believed only once `TomOAuthIdTokenVerifier`
  (`oauth_id_token.dart`) verified its signature against the provider's key set
  (`jwksUri`, discovered as `jwks_uri`): RS256 or ES256, never `none` or a
  symmetric algorithm, the key set cached and fetched again on an unknown `kid`.
  Then `iss`, `aud`, `azp`, `exp`, `nbf`, `iat` and — under the provider's
  `maxAgeSeconds`, sent as `max_age` — `auth_time`.
- **SAML 2.0** providers live under `saml.providers` (`saml_provider.dart`);
  `TomSamlProviders.load` fetches their metadata. The login has three legs
  (`saml_flow.dart`): the `AuthnRequest` out over the redirect binding, the
  identity provider's form post to `POST /saml/acs` (`saml_endpoints.dart`),
  which `TomSamlResponseValidator` verifies and answers with a `303` carrying a
  one-time handoff code, and the application's own `POST /oauth/complete` with
  that code. The third leg is what keeps the rule above: tokens travel only in
  the body of the application's call, never in a page answering a browser post.
- **Signatures** are verified by `TomXmlSignatureVerifier` over
  `TomExclusiveCanonicalizer` (`saml_xml_signature.dart`), in exactly the
  profile SAML peers use — RSA-SHA256/512 or ECDSA-SHA256, exclusive canonicalization,
  one reference to the signed element's unique `ID`. SHA-1 is refused, the
  signature's `KeyInfo` is ignored in favour of the configured certificates, and
  the assertion read is always the one verified, which is what defeats signature
  wrapping; `test/saml_wrapping_corpus_test.dart` runs the known wrapping
  variants (the eight classic wrapping attacks, namespace, comment and `ID`
  tricks) in every suite run.
- **Roles.** `TomExternalRoleMapping` (`groupsClaim`, `roleMapping`,
  `defaultRoles`) turns the provider's groups into Tom roles, recomputed on every
  login and added to the session's principal by `applyExternalRoles` before the
  access-control definition completes it. Nothing is written to a user store.
- **Provisioning** is `autoProvision` by default (just-in-time: behind an
  enterprise identity provider the provider is the account register),
  `linkExisting` for pre-provisioned accounts, `refuse` for a public provider.
  An existing account is never linked on an address the provider reports
  unverified.

### The provider's tokens: kept only when a provider is told to keep them

A provider's token response carries more than the claims a login needs. It
carries an **access token** — a credential for calling that provider's API as
the user — and usually a **refresh token**, which mints new access tokens for
months. Authentication needs neither: the framework has already learned who the
user is and issues its own session. So there is a real question about what to do
with them, and the answer is a decision rather than an oversight.

**The decision: the framework keeps nothing by default, and keeps the whole
grant properly when a provider opts in.** Both halves matter.

*Keeping nothing is the default* because most deployments want "Sign in with …"
and nothing else, and for them a stored refresh token is pure liability. A
framework session token is minted here and revocable here; a provider refresh
token is a long-lived credential **against a third party** that outlives the
session, is useful to anyone who obtains it, and is revocable only by the user
noticing. A deployment that never asked for delegated access must never end up
holding one, so `TomOAuthProviderConfig.storeTokens` defaults to `false` and
retention is opt-in per provider, exactly as scopes are.

*Keeping nothing as the only answer* was rejected, though it was tempting and is
the smaller surface. An application that genuinely needs to read the user's
calendar has to hold that credential somewhere, and refusing to hold it does not
remove the requirement — it pushes encryption at rest, retention limits and
refresh onto every application in turn. That is worse in a specific and
predictable way: the application that has to solve refresh reaches for the login
path, because the login path is the code that already knows how to talk to the
provider. Refreshing a token would then run the 2FA policy, touch the session and
mint claims — which is precisely the drift the seam decision above exists to
prevent. Better to own the capability and keep it off that path.

What that ownership consists of:

- **Always surfaced, retained only on request.** `TomOAuthExchange.tokens`
  carries the grant out of every exchange, so a caller that wants to use it for
  the duration of *this* request always may. "Keeps nothing" is therefore a
  statement about storage, not a capability the framework withholds.
- **Encrypted at rest, never in the clear.** `TomPersistentOAuthTokenStore`
  writes the whole grant as JSON into `tom_external_identity_token.token_data`,
  a `@TomEncrypted` column under the field keyring — the same at-rest
  encryption behind a 2FA enrolment secret and every encrypted column. The scopes and the timestamps sit beside it unencrypted
  on purpose: an operator must be able to ask "is this grant live and what does
  it cover?" without the private key, and none of those three columns is
  authoritative.
- **Revoked, then deleted with the link.** `TomExternalIdentityStore.unlink`
  revokes the grant at the provider (RFC 7009, where a `revocationEndpoint` is
  configured) and then deletes it *before* the link it belongs to. Forgetting a
  credential is not ending one — a copy taken before the unlink goes on working
  until the provider's own lifetime runs out. Best effort: a provider that
  cannot be reached is logged and the deletion proceeds, because refusing to
  unlink would leave the deployment holding the credential it was told to drop.
- **Deleted when dead.** `TomOAuthFlow.accessTokenFor` deletes a grant it finds
  expired with no refresh token, rather than answering `null` and leaving it. It
  can never mint another token, so it is a fact about the past, not a credential
  — and the store would otherwise accumulate rows an operator cannot tell apart
  from live but idle ones. A *rejected* refresh is kept and thrown on instead: a
  provider erroring during an outage is not proof the grant is dead.
- **Refreshed through the flow, never through the service.**
  `TomOAuthFlow.refreshGrant` and `TomOAuthFlow.accessTokenFor` are one HTTP call
  to a token endpoint on behalf of a user who consented some time ago. They
  consult no `TomAuthenticationService`, ask no 2FA policy, touch no session and
  produce no principal. Refreshing is not a login; a change that makes it reach
  `_completeLogin` is a regression of the seam decision above.

A deployment that opts in usually has to say so to the provider as well — Google
returns no refresh token without `access_type=offline` — which is what
`TomOAuthProviderConfig.authorizationParameters` is for. Those extras are applied
*before* the flow's own parameters, so a configuration typo cannot replace
`state`, `redirect_uri` or the PKCE challenge.

### The pending authorization is *shared state*, not process state

An authorization-code flow is **two HTTP requests**, and the second one is not
issued by the client at all — the provider redirects the browser to the callback,
and a load balancer sends that redirect to whichever node it likes. So the record
written by the first request must be readable by *any* node serving the second.
Held in a field, it is readable by exactly one, and a flow that lands elsewhere
fails as `oauth.flow.unknown_state` — the same key an expired or replayed state
produces, which is why the symptom reads as "external login works, but
intermittently, and the log says replay attack".

`TomSqlOAuthStateStore` puts the record in `tom_oauth_state`, a framework table
declared once as a `TomFrameworkTable` like every other. Three decisions in it
are worth stating outright, because each could plausibly have gone the other way:

- **The PKCE verifier is stored as written, not encrypted.** It is a
  single-use, ten-minute nonce whose only purpose is to prove that the party
  redeeming the code is the party that began the flow, and it is worthless
  without the authorization code, which the store never sees. Encrypting it
  would need a key shared by every node — a second piece of distributed state
  to protect the first, guarding nothing that outlives the request pair. What
  the deployment *does* owe this table is ordinary database access control; it
  is not a public table.
- **Expiry is a predicate, not a job.** Every read carries
  `expires_at > :now`, so an expired row is invisible from the instant it
  expires regardless of whether anything has swept it — the correctness does
  not depend on the cleanup running. A throttled sweep on write then deletes
  what is invisible, so the table does not grow without bound. A scheduled job
  would have made liveness a dependency of correctness; this way it is only a
  dependency of size. That sweep runs `purgeExpired`, which is also what a
  deployment calls to prune from a job of its own: one predicate, so the
  background prune and an operator's prune cannot come to disagree about what
  "expired" means.
- **Completion is one statement.** `consume` is a single
  `DELETE … RETURNING`, so two nodes racing the same callback cannot both see
  the row: the database picks a winner and the loser gets nothing back. Reading
  and then deleting would have opened exactly the window that lets a state be
  spent twice.

Which store a deployment gets is configuration, read from `oauth.stateStore`
beside `oauth.providers` and defaulting to memory — a single-node deployment and
a test suite keep the in-memory store and need no database at all.

### Provisioning: the identity provider keeps the accounts

Over SCIM 2.0 the identity provider creates users and groups before anyone
signs in, keeps them current, and deactivates or deletes them. That is not a
second login path either: it is a register the login reads.
`TomScimService` (`scim_service.dart`) serves the identity provider's requests
over a `TomScimStore` — `TomMemoryScimStore`, or `TomSqlScimStore`
(`sql_scim_store.dart`) over the `tom_scim_resource` framework table
`scimResourceTable` declares (`scim_sql.dart`) — with the filter and
PATCH-path language in `scim_filter.dart`. `TomScimServer`
(`scim_endpoints.dart`) mounts it under `/scim/v2` once a `TomScimProvisioning`
read from `scim.bearerTokens` is installed, and installing claims `/scim/v2/` in
`TomEndpointCredentials`, so the framework leaves the identity provider's static
secret to the endpoint instead of refusing it as a token.

- **Deprovisioning revokes.** A deactivated, deleted or renamed user, and every
  member a group change touches, is passed to `TomScimService.revoke` —
  `TomCacheInvalidator.revokePrincipal` by default — so the sessions they
  already hold are refused on every node, not only their next login.
- **The login reads the register.** `TomScimIdentityDirectory`
  (`scim_directory.dart`) is the `TomExternalIdentityDirectory` over the
  provisioned users: under `provisioning: linkExisting` a single sign-on login
  resolves to the provisioned account, a deactivated one is refused with
  `login.error.scim.inactive`, and the roles come from the account's groups
  through a `TomExternalRoleMapping` — so the login still ends in the one
  `_completeLogin`.
- **A domain store, and who wrote.** A `TomScimQueryStore` maps SCIM onto
  the application's own users, groups and organizations: queries are pushed
  down to it (the parsed filter and the page), a user's groups come from
  `groupsOf`, and `findMatches` links a created user to an existing account
  (`matchExisting`); `userDeletion: freeze` freezes instead of deleting. A
  client is admitted by a static secret or, through
  `TomScimServiceAccountAuthenticator` (`scim_auth.dart`), a service account's
  OAuth token; the `TomScimActor` is in the zone, a stale `If-Match` is `412`,
  and every change reaches the `TomScimService.audit` hook, attributed to the
  actor.
- **LDAP and Active Directory are not provided.** An on-premises directory
  reaches this server through an identity provider that speaks SCIM, OpenID
  Connect or SAML.

### Service accounts: a credential that is not a login

A service account — a nightly import, another service, a partner's integration
— authenticates with an API key in `X-API-Key` rather than by logging in.
`TomApiKeys` (`api_keys.dart`) issues a key once as `tomk.<keyId>.<secret>`,
keeps only the SHA-256 of the secret, scopes the key to a subset of the
account's roles, and rotates and revokes it; `TomSqlApiKeyStore`
(`sql_api_key_store.dart`) keeps accounts and keys where every node sees them.

- **The key resolves a principal; it mints nothing.** The request pipeline reads
  `X-API-Key` only when no `Authorization` header was sent, and the key yields an
  authenticated principal — `service:<accountId>`, the key's roles intersected
  with the account's — that every access rule reads as it reads a user's. There
  is no token, no second factor and no session: a key is presented on every
  request.
- **A refusal looks like no key.** A malformed, unknown, revoked or expired key
  and a disabled account all authenticate nothing alike, and the request
  proceeds unauthenticated; the reason is logged, never the key.
- **Revocation reaches every node** that shares the cache invalidation channel:
  a node caches the key records it looked up for at most a minute, and `revoke`
  and `rotate` drop the entry through `TomCacheInvalidator`.

### An application's own credentials: request authenticators

A protocol that carries its own credentials — a session token under its own
`Authorization` scheme, a bearer that is not a JWT this deployment issued, a
signature over the JSON body — resolves its principal and tenant before the
handler through a `TomRequestAuthenticator`
(`request_authenticators.dart`), installed with
`TomRequestAuthenticators.install([...])`.

- **Asked last, in order.** `tomDefaultAuthenticationMiddleware` asks the
  authenticators about a request nothing else authenticated — after the JWT
  (or session cookie), the API key, the key-signed request and the client
  certificate. A JWT of this deployment (an expired one included) and a path
  an endpoint claims (`TomEndpointCredentials`) are never theirs; another
  scheme, or a bearer that is no JWT of this deployment, is.
- **Three answers.** Null: not its credentials, the next one is asked.
  `TomRequestAuthenticated(principal)`: the request runs as the principal, in
  its tenant (through `TomTenancy.resolveRequest`, as a token's claim, so
  `TomTenantContext` is set before the handler). A
  `TomRequestAuthenticationRefused`: its credentials, but they do not verify —
  answered at once with its status and body (the protocol's own error body,
  or `{error, message, details}`), before any handler.
- **The body stays the handler's.** `TomRequestBody` reads it once on demand;
  the handler gets the same bytes.
- **Endpoints declare access as usual** — `@TomAuthenticatedAccess`,
  `@TomRoleAccess([...])` over the roles the authenticator gives; a request
  that stays unauthenticated meets that check.
- A scheme an authenticator reads (`readsAuthorizationScheme`) is not logged
  as a header the server cannot read.

### Workloads: admitted by their cloud identity

A machine or service that runs in a cloud proves the identity the platform
gives it — an AWS IAM principal or EC2 instance, a Google service account, an
Azure managed identity, a Kubernetes service account — and is admitted as the
principal the application maps it to (`workload_identity_sign_in.dart`). The
proofs are checked by `tom_core_cloud_credentials`' verifiers, one per
platform, each answering a `TomWorkloadIdentity`.

- **The policy decides.** A `TomWorkloadIdentityPolicy` answers, for a
  verified identity, the principal, its access control and its tenant — or
  nothing. `TomWorkloadIdentityRules` is a list of rules: platform, account and
  principal patterns (`*`, a prefix with `*`, or exact), attribute patterns,
  the username (`{account}`, `{principal}`, `{attribute:<name>}`), the roles
  and the tenant; the first that matches admits.
- **The provider verifies, maps and caches.**
  `TomWorkloadIdentityAuthentication(verifiers: [...], policy: ...)` caches
  each result by the proof's SHA-256 until the identity's verification lapses
  (at most `maxCacheFor`, fifteen minutes, for at most `maxCacheEntries`
  proofs), so a token presented on every request is verified once. A
  single-use proof — AWS's signed `GetCallerIdentity` request — is never
  cached: its verifier refuses it the second time. Across a cluster, it is
  refused the second time on any node when the verifier is built with
  `replayGuard: TomWorkloadReplayGuards.resolve()` and
  `TomSqlWorkloadReplayGuard` is installed (`TomSqlAuthenticationStores.install`).
- **Per request.** Installed as a request authenticator
  (`TomRequestAuthenticators.install([workloads])`), a request carrying
  `Authorization: Workload <platform> <proof>` runs as the admitted principal
  in its tenant; a refused proof is answered 401, a platform that could not be
  asked 503.
- **As a login.** With `TomWorkloadIdentityAuthenticationService` installed as
  the user authentication service (other credentials go to its `delegate`),
  `TomAuthenticationServer.authenticateWorkloadIdentity` signs a workload in
  — the proof in the message's `password` as
  `TomWorkloadIdentityCredential.toSubmission()` — and the login completes as
  every login does, the tenant in the token's claim. The proof satisfies the
  second factor unless `satisfiesSecondFactor` is off.
- **One refusal.** A proof that does not verify and an identity the policy
  does not admit are both `login.error.workload-identity.invalid` (the reason
  goes to the log); `login.error.workload-identity.unavailable` means STS, a
  key set or the TokenReview API could not be asked — try again.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomAuthenticationService` | Abstract contract: `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData)`. |
| `TomAuthenticationInfo` | Successful outcome: the authenticated `principal` plus its `acd` (access-control definition). |
| `TomAuthenticationData` | The login attempt: `username` + `key` (credential) plus the org/app/process/locale/client context. |
| `TomAuthenticationServer` | Orchestrates pass-1 / pass-2 authentication, the external-identity pass and the 2FA handshake. |
| `Tom2FAService` · `Tom2FAAdaptor` | Optional second-factor contract and adaptor. |
| `TomDummyAuthenticationService` | No-op service that authenticates any non-`"GUEST"` user (tests / bring-up). |
| `TomLoginException` | A `TomServerException` raised on failed authentication. Declared in `little_things`, next to its base class, so the 2FA subsystem can throw it without importing the server that catches it. |
| `TomServerIdentity` · `TomServerIdentityKeyException` · `tomServerOwnerOnly` | The server's identity key: made at the first start in a private file, wrapped by a key-encryption key, or supplied; the signed answer to a client's nonce (`present`) with an optional one-time key, a value sealed to it opened once (`openSealed`), rotation with a statement the old key signs; the `serverIdentity` configuration. The algorithm is the kernel's `TomServerIdentityAlgorithm` (`tom_core_pqc`). In `server_identity.dart`. |
| `TomServerIdentityService` · `TomServerIdentityServer` | `GET` / `POST /server-identity`: the key and its words, and the proof; `404` without an identity. In `server_identity_endpoints.dart`. |
| `TomOAuthAuthenticationService` | `TomAuthenticationService` for authorization-code + PKCE logins; delegates everything else. |
| `TomUpstreamSecondFactors` · `TomStaticUpstreamSecondFactors` · `TomUpstreamAuthentication` | A second factor proven upstream — the ID token's `amr`, the SAML authentication context — counts as the second factor only where the installation's setting for the identity source allows it (a bean; Tom UAM answers it per source); otherwise the local second factor is asked. In `upstream_second_factor.dart`. |
| `TomOAuthProviderConfig` · `TomOAuthProviders` | Provider configuration as **data**, read from the configuration tree under `oauth.providers`. |
| `TomOAuthFlow` · `TomOAuthPkce` · `TomOAuthStateStore` | The authorization-code + PKCE handshake and its pending-authorization records. |
| `TomSqlOAuthStateStore` | A `TomOAuthStateStore` over the `tom_oauth_state` table — the one every node of a cluster shares. |
| `TomOAuthStateStoreSettings` | Which store a deployment gets, read from `oauth.stateStore`; memory unless told otherwise. |
| `TomOAuthIdTokenVerifier` | The `id_token`'s signature, verified against the provider's key set before a claim is read. In `oauth_id_token.dart`. |
| `TomOAuthTokenTransport` | The one HTTP call to a provider's token endpoint — the seam a stub provider replaces in tests. The live `TomHttpOAuthTokenTransport` sends through the kernel's `TomResilientClient`: every call is bounded by the provider's timeout and circuit breaker, a `GET` is retried, the token `POST` is not (a code is single-use). |
| `TomClientCredentialsGrant` | The OAuth 2.0 client-credentials grant: the server's own access token for a service it calls as itself (HTTP Basic or the credentials in the form), cached until shortly before it expires; `invalidate()` after the service refuses it; a failure is `authentication.client_credentials.failed`. |
| `TomExternalIdentityStore` · `TomExternalIdentityLink` | The linking table: (issuer, subject) → local account, many per account. |
| `TomExternalIdentityDirectory` | What the deployment supplies: local principal lookup, and provisioning for a first external login. |
| `TomOAuthTokenGrant` | One provider grant: access token, refresh token, scopes, lifetime. Never prints either token. |
| `TomOAuthTokenStore` · `TomMemoryOAuthTokenStore` | Where a grant lives, keyed `(issuer, subject)`. Unregistered means nothing is ever stored. |
| `TomPersistentOAuthTokenStore` · `TomExternalIdentityToken` | The grant over `tom_external_identity_token`, encrypted at rest. |
| `TomOAuthServer` | The three `/oauth/*` endpoints the handshake is driven through — list the providers, begin an authorization, complete one. |
| `TomExternalProvider` · `TomExternalRoleMapping` · `applyExternalRoles` · `TomExternalTenancyMapping` | What an OIDC and a SAML provider share, the group-to-role mapping applied to every login's principal, and the claims naming the tenant and sign-in organization of a Tom identity provider's tokens. In `external_provider.dart`. |
| `TomSamlProviders` · `TomSamlProviderConfig` · `TomSamlIdpMetadata` · `TomSamlCertificates` · `TomSamlNames` | SAML 2.0 identity providers as data, read from `saml.providers`, with their metadata fetched by `load`. In `saml_provider.dart`. |
| `TomTenantProviderSets` | Provider sets keyed by tenant: a tenant with a set of its own (`oauth.tenants.<id>.providers`, `saml.tenants.<id>.providers`, or installed at run time) offers only its providers. In `tenant_provider_sets.dart`. |
| `TomSamlFlow` · `TomSamlResponseValidator` | The three-leg SAML login and every check a response must pass. In `saml_flow.dart`. |
| `TomXmlSignatureVerifier` · `TomExclusiveCanonicalizer` · `TomXmlDsig` · `TomSamlException` · `TomSamlXml` · `TomSamlMessageKind` · `TomSamlRedirectBinding` | XML Signature signing and verification (RSA and ECDSA-SHA256), its canonicalization, the one hardened parse of a SAML message, the HTTP-Redirect binding with its query signature, and the SAML exception. In `saml_xml_signature.dart`. |
| `TomSamlService` · `TomSamlServer` | `POST /saml/acs` and `GET /saml/metadata/<providerId>`. In `saml_endpoints.dart`. |
| `oauthStateTable` · `oauthStateTableDdl` | The single declaration of `tom_oauth_state`, from which its DDL and the convergence check are derived; `defaultOAuthStateTable` is the name a deployment gets when it chooses none. |
| `Tom2FASendLimiter` · `Tom2FASend` · `Tom2FAMemorySendLimiter` | The bound on *sending*: the first email or SMS code to an address goes out at once, each later one waits twice as long, up to 30 days, and a correct code ends the run. Refused sends fail with `login.error.2fa.send-limit` (`rateLimited`). On by default, per process; a cluster installs one its nodes share. |
| `TomSqlTwoFactorSendLimiter` · `TomTwoFactorSendRow` · `twoFactorSendTable` · `defaultTwoFactorSendTable` | The send pace shared by a cluster's nodes, in the system table `tom_two_factor_send`, keyed by a digest of channel and address: a claim reads the run and records the send with one conditional statement on its revision. |
| `TomPendingSignIn` · `TomPendingStep` · `TomPendingSignInStore` · `TomMemoryPendingSignInStore` · `TomPendingSignIns` | The pending sign-in: what a local sign-in keeps on the server between the accepted password and the session — the open challenge with its verification data (a sent code as its hash) and attempts, a step-up's session, the pending enrolment and its offer, what the sign-in decided. The interim token names it (`pending_sign_in`); an attempt is spent with a compare-and-swap before the answer is checked, and the accepted answer takes it. In `pending_sign_in.dart`. |
| `TomSqlPendingSignInStore` · `TomPendingSignInRow` · `pendingSignInTable` · `pendingSignInTableDdl` · `defaultPendingSignInTable` | The pending sign-ins shared by a cluster's nodes, in the system table `tom_pending_sign_in`, so a challenge begun on one node is answered on another and its count holds. In `pending_sign_in_sql.dart`. |
| `TomSourceSecondFactors` | The second factors an imported user's source required: with a non-empty answer, or when every factor the user holds is of a disabled method, the sign-in enrols a factor inside the pending sign-in before its session opens, bounded by `TomPendingSignIns.enrolmentWindow`. In `pending_sign_in.dart`. |
| `Tom2FAAttemptStore` · `Tom2FAAttempt` · `tom2FATokenFingerprint` | A record that an interim token has been answered, so replaying an earlier token in the chain is refused before the pending sign-in's count is spent. `Tom2FAMemoryAttemptStore` is the default and is per process; a cluster installs one its nodes share. The store is keyed on a SHA-256 of the token, never the token. |
| `TomSqlTwoFactorAttemptStore` · `twoFactorAttemptTable` · `defaultTwoFactorAttemptTable` | The answered interim tokens shared by a cluster's nodes, in the system table `tom_two_factor_attempt`: `spend` is one insert whose primary key is the fingerprint, a conflict read as `false`. |
| `Tom2FAEnrolment` · `Tom2FAEnrolmentStore` · `Tom2FAEnrolmentSupport` | A factor a principal has set up, where those live, and the extra contract a mechanism implements to be enrollable *through* a login rather than out of band. `TomMemory2FAEnrolmentStore` and `TomPersistent2FAEnrolmentStore` are the two shipped stores; `TomUserTwoFactorEnrolment` is the row behind the second. |
| `TomDeliveredCode2FAService` | The shape every *delivered* one-time code shares — generate, seal, send, recognise — with `TomEmailCode2FAService` and `TomSmsCode2FAService` as the two shipped mechanisms. |
| `TomWebAuthn2FAService` · `TomWebAuthnVerifier` · `TomWebAuthnSoftwareAuthenticator` | Passkeys: a credential made by the user's authenticator and verified by its signature over the challenge and the page's origin, which is what makes it phishing-resistant. Offered once a relying party id is configured; attestation is requested as `none` and not checked. The software authenticator makes real credentials in memory, for tests and bring-up only. |
| `TomTotpStepStore` · `TomMemoryTotpStepStore` | What makes a TOTP code single use (RFC 6238 §5.2): the time step each account last signed in with. A code is accepted only for a later step, so it is refused the second time within its window. Per process by default; a cluster installs one its nodes share. |
| `TomSqlTotpStepStore` · `totpStepTable` · `defaultTotpStepTable` | The TOTP step record shared by a cluster's nodes, in the system table `tom_totp_step`: a claim is an insert a row refuses, then one conditional `UPDATE` only a higher step (or a lapsed record) changes, so a code is single use on every node. |
| `TomRecoveryCodes` | Recovery codes for a lost second factor: shown once, stored as SHA-256 hashes, single use, regenerated as a set. A code answers a pending challenge through `TomAuthenticationServer.authenticateRecoveryCode`. |
| `TomPasskeySignIn` · `TomPasskeyAuthenticationService` · `TomPasskeyCredential` · `TomPasskeyChallengeStore` · `TomMemoryPasskeyChallengeStore` · `Tom2FAEnrolmentLookup` · `Tom2FALocatedEnrolment` | Passkeys as a sign-in of their own: registered with a required resident key and user verification, so the page asks for a passkey with no username (conditional mediation) and the login completes without a further factor. The answer goes to `TomAuthenticationServer.authenticatePasskey`; the service finds the credential by its id through the enrolment store's lookup. |
| `TomKeyChallengeAuthentication` · `TomKeyChallengeAuthenticationService` · `TomKeyChallengeCredential` · `TomKeyChallenge` | Sign-in with a device's own key: a single-use challenge for a key id (`TomAuthenticationServer.beginKeyChallenge`), signed by the device over `tom-key-challenge-v1\n<keyId>\n<challenge>` and answered through `authenticateKeyChallenge`; the service spends the challenge, refuses an unknown or revoked key and verifies the signature with the key's algorithm (tom_crypto's `TomSignatures`: Ed25519 built in, ML-DSA-65 and the composite ML-DSA-65 + Ed25519 from package `tom_core_pqc`). The login then completes as every login does, with the key's tenant as the token's claim. Every refusal is `login.error.device-key.invalid`. In `key_challenge_sign_in.dart`. |
| `TomDeviceKeyDirectory` · `TomDeviceKey` · `TomMemoryDeviceKeyDirectory` | Which device keys exist: the application implements the directory (`lookup(keyId)`), answering the public key, its algorithm, the principal, its access control and tenant, and whether the key is revoked. In `key_challenge_sign_in.dart`. |
| `TomKeyChallengeStore` · `TomMemoryKeyChallengeStore` · `TomSqlKeyChallengeStore` · `keyChallengeTable` · `defaultKeyChallengeTable` | The challenges issued and not yet spent, and the nonces of signed requests: per process by default, or the system table `tom_key_challenge` a cluster installs as a bean. In `key_challenge_sign_in.dart` and `key_challenge_sql.dart`. |
| `TomSqlPasskeyChallengeStore` · `TomSqlAuthenticationStores` | The passkey sign-in challenges in `tom_key_challenge` under the kind `passkey`, spent by one `DELETE` on any node; and `install`, which puts the shared TOTP step, attempt, send-limit, passkey challenge, device-key challenge and workload replay stores behind their seams over one data source. |
| `TomKeySignedRequests` | Requests signed with a device key, for clients without a session — off until installed. The `X-Tom-Key-Signature` header carries the key id, a time, a nonce and the signature over the method, the path with its query, the body's SHA-256, the time and the nonce; accepted within `maxSkew` and once per nonce, the request runs as the key's principal in its tenant. In `key_signed_requests.dart`. |
| `TomRequestAuthenticator` · `TomRequestAuthenticators` · `TomRequestBody` · `TomRequestAuthentication` · `TomRequestAuthenticated` · `TomRequestAuthenticationRefused` | An application's own credentials, resolved before the handler: authenticators installed in order (`install`, `reset`, `current`), asked by the default authentication middleware about a request nothing else authenticated; each answers null, a principal (its tenant the request's), or a refusal answered with its status and body. The body is read once on demand and handed on. In `request_authenticators.dart`. |
| `TomWorkloadIdentityAuthentication` · `TomWorkloadIdentityAuthenticationService` · `TomWorkloadIdentityCredential` · `TomWorkloadIdentityPolicy` · `TomWorkloadIdentityRules` · `TomWorkloadIdentityRule` · `TomWorkloadAdmission` · `TomWorkloadAdmitted` | Workloads admitted by their cloud identity: the verifiers of `tom_core_cloud_credentials` (AWS, Google, Azure, Kubernetes) per platform, the application's policy mapping identities to principal and tenant, results cached until the verification lapses (never a single-use proof's). A request authenticator for `Authorization: Workload <platform> <proof>`, and a login through `TomAuthenticationServer.authenticateWorkloadIdentity`. Refusals are `login.error.workload-identity.invalid` / `.unavailable`. In `workload_identity_sign_in.dart`. |
| `TomSqlWorkloadReplayGuard` · `TomWorkloadReplayGuards` · `workloadProofTable` · `defaultWorkloadProofTable` | The single-use workload proofs (AWS's signed `GetCallerIdentity` request) already accepted, shared by a cluster's nodes in the system table `tom_workload_proof`: `claim` is one insert whose primary key is the proof id, a conflict read as `false`. `TomWorkloadReplayGuards.resolve()` answers the installed `TomWorkloadReplayGuard` (or one per process), the guard to build `TomAwsCallerIdentityVerifier` with. In `workload_replay_guard_sql.dart`. |
| `TomPasswordPepperConfiguration` | The password pepper keys from the configuration: `passwordPeppers` (version → key, a `secret:` reference as a rule) and `passwordPepperVersion`. `TomServer.start()` installs them into tom_crypto's `TomPasswordPeppers`; every hash records its pepper version, and rotating the key invalidates no stored password. |
| `TomServerSelfLogin` · `TomServerSession` | Logs the *deployment* in as itself and installs the `TomServerPrincipal` that caps user grants. `TomServer.start()` calls it before binding the socket. The session carries the token's expiry, and the install schedules its own renewal against it — a cap installed once would keep capping at yesterday's entitlements. A failed renewal keeps the principal it has, because dropping it widens access. |
| `TomServiceCredential` | The deployment's own credential and where to present it, read from the configuration; `null` when none was configured, which is what makes the whole feature opt-in. |
| `TomServiceLoginTransport` | The one JSON POST the self-login makes — the seam a test replaces instead of running an auth server. |
| `TomServerSelfLoginException` | Raised when a *configured* self-login cannot complete; it aborts `TomServer.start()` rather than degrading to uncapped. |
| `TomSignInOrganizationDirectory` · `TomSignInOrganizations` · `TomSignInOrganization` · `TomOrganizationFallback` | The sign-in organization: the deployment's hook listing a principal's organizations and signing it in for one; every login settles its organization against the list, and `TomAuthenticationServer.switchOrganization` re-issues tokens for another within a session, audited. In `sign_in_organization.dart`. |
| `installJwtSigning` | Builds the process-wide token signing from the server configuration — `jwtAlgorithm` (RS256 by default, ES256, EdDSA, HS256), the signing key in `jwtSigningKeyFile` (or `jwtSharedSecretKey` under HS256), the retired keys in `jwtVerificationKeyFiles`, `jwtIssuer`, `jwtAudience` and the payload-encryption pair `jwtRsaPrivKey` / `jwtRsaPubKey` — and installs it as `TomJwtSigning.current`. Key material left unset falls back to the development keys generated for this machine (tom_crypto's `TomDevelopmentKeys`) — permitted in a development or test environment, refused anywhere else, before any is generated; ES256 and EdDSA have no development key. |
| `verifyBearerToken` | The inbound check: the configured algorithm (never the token's `alg`), a `kid` naming a held key, the signature, the issuer and the audience. A failure is `null` — no credentials — and a warning. |
| `TomSigningKeyException` | Raised by `installJwtSigning` when a server outside development would have signed with the development keys generated for this machine; names the fields that were not configured. `clientThrow: false` — it is a deployment fault, not a request's. |
| `TomJwtSigning` | How this process signs and verifies tokens: the algorithm, every verification key, the signing key id, whether it can sign at all, the issuer and the audience. `requireSigning()` refuses to issue on a verify-only server. |
| `TomJwtAlgorithm` · `TomJwtKey` · `TomJwtSigningKey` · `readPemFile` | The four algorithms (RS256, ES256, EdDSA over Ed25519, HS256); a verification key under its `kid`, the RFC 7638 thumbprint of its public JWK, so every server derives the same id from the same key; a private key with its public half; and the PEM file reader. In `jwt_keys.dart`. |
| `TomTenantKeys` · `TomTenantSigningKey` · `TomTenantKeyMaterial` · `TomCompromisedKeys` · `TomSqlCompromisedKeys` | A tenant's own keys (token signing, SAML, encryption): generated (RS256, ES256, EdDSA), imported, rotated and checked, in `tom_tenant_signing_key`, a tenant table, with the private half `@TomEncrypted`; refused once the platform's compromised list (`tom_compromised_key`, a system table) names them. In `tenant_keys.dart` and `compromised_keys.dart`. |
| `TomTenantKeyEncryption` · `TomTenantKekReference` · `TomSqlTenantKekStore` | A tenant's own key-encryption key ("bring your own key"): its data key wrapped by a key in the tenant's own key service, reached with the installation's workload identity, recorded in `tom_tenant_key_encryption_key`; the tenant's keys sealed under it, the unwrapped data key cached and renewed in the background, a revoked or unreachable key reported, re-wrapped on rotation. In `tenant_key_encryption.dart`. |
| `TomTenantKekMaterialStore` · `TomSqlTenantKekMaterialStore` · `TomTenantKekMaterial` | A tenant's key material the installation holds itself — an HSM's credential, where the HSM cannot trust the workload identity, and the emergency temporary key that stands in while the tenant's own key cannot be used (`TomTenantKeys.useTemporaryKey`, `TomTenantKeyEncryption.tryReturn`) — in `tom_tenant_key_material`, a tenant table with an encrypted column. In `tenant_kek_material.dart`. |
| `TomJwtKeyException` | A key or signing setting that cannot be used. `clientThrow: false`. |
| `TomJwksService` · `TomJwksServer` | `GET /.well-known/jwks.json`: the public half of every verification key, public, cacheable for five minutes, `404` under HS256. Mounted by the endpoints pipeline like every component. In `jwks_endpoint.dart`. |
| `TomTenantIssuers` · `TomTenantJwksService` · `TomSessionSigningKeys` | Token issuers per tenant over the tenant keys: each tenant's tokens under its own issuer, audience and key, verified by their issuer against that tenant's keys only, published at `GET /t/<segment>/.well-known/jwks.json`, a rotation seen without a restart; and keys made for one session alone, published nowhere. In `tenant_issuers.dart` and `jwks_endpoint.dart`. |
| `TomSamlTenantKeys` · `TomSelfSignedCertificate` · `TomXmlEncryption` | A tenant's SAML identity-provider signing key and service-provider key in its tenant key store, published as self-signed certificates and rolled over with an overlap in which the metadata lists both; XML Encryption of assertions, decrypted with the service-provider key. In `saml_tenant_keys.dart`, `self_signed_certificate.dart` and `xml_encryption.dart`. |
| `TomSamlIdentityProvider` · `TomSamlIdentityProviderMetadata` · `TomSamlServiceProvider` · `TomSamlServiceProviderRegistry` · `TomSamlIdentityProviderSwitch` · `TomSamlIdentityProviderKeys` · `TomSamlUserAuthentication` | The SAML 2.0 identity provider as a protocol feature: each tenant issuer's signed metadata at `/t/<segment>/saml/metadata`, over hooks with reference implementations — the registered service providers, the per-tenant switch and settings, the signing keys, audit, rate limits, the user's sign-in, the claims and the sessions' sign-ons. In `saml_identity_provider.dart` and `saml_identity_provider_hooks.dart`. |
| `TomSamlSingleSignOn` · `TomSamlSignOnResponse` · `TomSamlStatus` · `TomSamlStatusRefusal` · `TomSamlNameIds` · `TomSamlErrorPages` | The identity provider's single sign-on: an `AuthnRequest` by the HTTP-Redirect or HTTP-POST binding, or an IdP-initiated start, answered by the HTTP-POST binding with one signed (and, where wanted, encrypted) assertion — or a SAML status, or the error page. In `saml_single_sign_on.dart`. |
| `TomSamlSingleLogout` · `TomSamlLogoutMessages` | The identity provider's single logout, front-channel in both directions: a provider's `LogoutRequest` by either binding, the session's other providers reached in turn, the session ended and the first provider answered (`PartialLogout` when one failed); IdP-initiated from the application's sign-out; the chain in the shared protocol state. In `saml_single_logout.dart`. |
| `TomJwe` · `TomApplicationEncryptionKeys` | JSON Web Encryption (`RSA-OAEP-256`, `A256GCM`), and the applications' registered public keys, to which their authorization tokens are encrypted when minted; in memory or in a system table. In `jwe.dart` and `application_encryption_keys.dart`. |
| `TomScimService` · `TomScimUserDeletion` · `TomScimContext` · `TomScimAuditEvent` | The SCIM 2.0 service provider over a store, independent of HTTP: users and groups created, read, queried, replaced, patched and deleted, `revoke` called for every user a change takes access from, a stale `If-Match` refused, a DELETE freezing under `TomScimUserDeletion.freeze`, account matching (`matchExisting`), every write in a `TomScimContext` (actor, origin) and every change handed to the `audit` hook (`recordInAuditTrail` by default). In `scim_service.dart`. |
| `TomScimStore` · `TomMemoryScimStore` · `TomSqlScimStore` · `TomScimResourceRow` | Where provisioned resources are kept: per process, or rows of `tom_scim_resource` every node shares — per tenant in both, the SQL store's table a tenant table, placed per call and filtered by its `tenant` column. In `scim_resource.dart` and `sql_scim_store.dart`. |
| `TomScimResource` · `TomScimResourceType` · `TomScimSchemas` · `TomScimException` | One provisioned user or group, the two resource types, the SCIM URNs, and the exception carrying a status and `scimType`. In `scim_resource.dart`. |
| `TomScimQueryStore` · `TomScimQuery` · `TomScimPage` | The hooks of a domain user store: a query answered by the store (the parsed filter and the page), a member's groups, and the existing accounts a new user matches. In `scim_resource.dart`. |
| `scimResourceTable` · `scimResourceTableDdl` · `defaultScimResourceTable` | The single declaration of `tom_scim_resource`. In `scim_sql.dart`. |
| `TomScimFilter` · `TomScimPath` · `TomScimAnd` · `TomScimOr` · `TomScimNot` · `TomScimValuePath` · `TomScimComparison` · `scimValues` · `scimLookup` · `scimKeyOf` | The SCIM filter and PATCH-path language, and the case-insensitive JSON reads it is written over. In `scim_filter.dart`. |
| `TomScimProvisioning` · `TomScimApi` · `TomScimServer` | The installed service and the authenticators that admit a client, and the seventeen endpoints under `/scim/v2` in `application/scim+json`, with `ETag` headers and `If-Match`. In `scim_endpoints.dart`. |
| `TomScimAuthenticator` · `TomScimSecretAuthenticator` · `TomScimServiceAccountAuthenticator` · `TomScimActor` · `tomScimBearerOf` | Who may call: a static secret (SHA-256 digests, compared in constant time) or a service account's OAuth access token holding the provisioning right, and the actor a request runs as. In `scim_auth.dart`. |
| `TomScimIdentityDirectory` | Single sign-on over the provisioned users, with roles from their groups. In `scim_directory.dart`. |
| `TomIdentityExport` · `TomIdentityExportAccounts` · `TomExportedAccount` · `TomExportedRole` · `TomExportedAccountPage` · `TomIdentityExportSource` · `TomSqlIdentityExportSource` · `TomMemoryIdentityExportSource` · `TomIdentityExportManifest` · `TomIdentityExportResult` · `TomIdentityExportException` · `identityExportSchemaJson` | The identity export into Tom UAM's JSON import format: the application's accounts through a hook, tom_core's own tables read directly (second-factor mechanisms only, never their secrets), the hash carried over with its scheme and encoding, one owner-only file per tenant, validated by the checked-in schema. In `identity_export.dart`. |
| `TomAuthorizationServer` · `TomOidcIssuer` · `TomOidcIssuerResolver` · `TomTenantOidcIssuerResolver` · `TomOidcClient` · `TomOidcClientRegistry` · `TomMemoryOidcClientRegistry` · `TomOidcUserAuthentication` · `TomOidcConsentStore` (consents expire after the tenant's consent period, `TomOidcConsents.granted`) · `TomOidcClaimsProvider` · `TomOidcScopePolicy` · `TomOidcGrantPolicy` · `TomOidcAuditSink` · `TomOidcRateLimitClasses` · `TomOidcError` | The OAuth 2.0 / OpenID Connect authorization server as a protocol feature: each tenant's issuer `/t/<segment>` with its discovery document and key set, client authentication (Basic, form, none), and the hooks an installation plugs in with their reference implementations. In `authorization_server.dart` and `authorization_server_hooks.dart`. |
| `TomOidcAuthorizationEndpoint` · `TomOidcConsentPrompt` · `TomAutoOidcConsentPrompt` · `TomCallbackOidcConsentPrompt` · `TomOidcConsentRequest` · `TomOidcConsentAnswer` · `TomOidcConsentGiven` · `TomOidcConsentInteraction` · `TomOidcConsentDenied` · `TomOidcAskConsent` | The authorization endpoint `<issuer>/authorize`: the code flow with PKCE (S256 only), the redirect URI matched exactly, sign-in through the user-authentication hook (`prompt`, `max_age`, `acr_values`), consent per scope through the consent prompt, the code kept once in the protocol state. In `authorization_endpoint.dart` and `authorization_server_hooks.dart`. |
| `TomOidcTokenEndpoint` · `tomOidcAccessTokenType` · `tomOidcJwtTokenType` | The token endpoint `<issuer>/token`: the authorization code (PKCE verified, the code spent by its first presentation), refresh tokens of an application session for the client rotated with reuse detection and a reuse grace, client credentials, and token exchange with `act`; tokens signed with the issuer's own key. In `token_endpoint.dart`. |
| `TomOidcUserinfoEndpoint` · `TomOidcIntrospectionEndpoint` · `TomOidcRevocationEndpoint` | Userinfo (the scoped claims of a live access token, RFC 6750 challenges), introspection (RFC 7662: access tokens to any confidential client, refresh tokens to their own) and revocation (RFC 7009: a refresh token ends its family, an access token is revoked by its `jti` on every node). In `token_status_endpoints.dart`. |
| `TomOidcLogoutEndpoint` · `TomOidcLogoutRequest` · `TomOidcLogoutPages` · `TomDefaultOidcLogoutPages` | RP-initiated logout: the `id_token_hint` names the session, `post_logout_redirect_uri` matched exactly, the session ended through `TomSessions`, a confirmation page without a hint. In `logout_endpoint.dart`. |
| `TomProtocolStateStore` · `TomMemoryProtocolStateStore` · `TomSqlProtocolStateStore` · `TomProtocolStateKind` · `TomProtocolStateException` · `protocolStateTable` · `protocolStateKeyHash` · `defaultProtocolStateTable` | The one-time protocol state: authorization codes, pushed-request URIs, device and user codes, hand-over codes and the ids a protocol accepts once, taken once across nodes, per tenant in the tenant table `tom_protocol_state`, keys stored as SHA-256, expiring after lifetime plus skew, left out of tenant backups. In `protocol_state.dart`. |
| `TomUamGuestAuthenticationService` · `TomGuestRightsAuthority` · `TomHttpGuestRightsAuthority` · `TomGuestRightsConnection` · `TomGuestRight` · `TomGuestRightsException` | Guest logins whose rights Tom UAM keeps: the guest preset's rights from `effectiveRights` (`guest: true`), asked as the application's service account, cached per tenant and application under the `rights` epoch, none when there is no guest preset or Tom UAM does not answer. In `uam_guest_authentication.dart`. |
| `TomApiKeys` · `TomApiKeyException` | Issues, rotates, revokes and checks API keys; `install` makes it the one the request pipeline reads `X-API-Key` with. In `api_keys.dart`. |
| `TomServiceAccount` · `TomApiKey` · `TomIssuedApiKey` · `TomApiKeyIdentity` | The account, a key's stored record (the hash of its secret, never the secret), a key as issued — the one time its value is visible — and the key a request authenticated with, in the request zone. In `api_keys.dart`. |
| `TomApiKeyStore` · `TomMemoryApiKeyStore` · `TomSqlApiKeyStore` · `TomServiceAccountRow` · `TomApiKeyRow` | Where accounts and key records live: per process, or rows of `tom_service_account` and `tom_api_key` every node shares. In `api_keys.dart` and `sql_api_key_store.dart`. |
| `serviceAccountTable` · `apiKeyTable` · `defaultServiceAccountTable` · `defaultApiKeyTable` | The two tables' declarations and default names. In `sql_api_key_store.dart`. |
| `TomSessionCookie` · `TomSameSite` · `TomSessionCookieException` | A browser session's access token in an `HttpOnly` cookie (`attach`, `clear`), with a page-readable CSRF token beside it. Once `TomSessionCookie.current` is installed from the `sessionCookie` key, the request pipeline reads the cookie from a request without an `Authorization` header and holds an unsafe method to the double-submit check (`checkCsrf`), answering `403` otherwise. In `session_cookie.dart`. |
| `TomSessions` · `TomSessionRecord` · `TomSessionStore` · `TomMemorySessionStore` · `TomSqlSessionStore` · `TomSessionRow` · `TomSessionRowRepository` | Server-side sessions: every completed sign-in opens one (`sid`, `auth_time`, `acr`, `amr` in its tokens, `TomSessionClaims`, `TomAcr`, `TomAmr`); its cookie secret (`TomSessionCookie.attachSession`) and refresh token are kept as hashes only, in memory or in `tom_session`, a tenant table. In `sessions.dart` and `session_sql.dart`. |
| `TomSessionSettings` · `TomSessionLimits` · `TomSessionKind` · `TomSessionEndCause` · `TomOpenedSession` · `TomRefreshedSession` · `TomSessionException` | The idle and absolute limits (`sessions` key; administrator and stay-signed-in limits of their own), what a session may do, why it ended, and what opening and renewing answer: the refresh token is rotated on every use, a reused one ends the session (`refreshReuse`), a DPoP-bound family keeps its key thumbprint. |
| `TomSessionEnded` · `TomLogoutTokenDelivery` | An ended session with exactly the application sessions that ended with it, handed on to the applications; `logoutTokenClaims` gives a back-channel logout token's claims with the opaque `sid`. |
| `TomSignInPolicy` · `TomSignInPolicies` · `TomSignInAttempt` · `TomSignInStage` · `TomSignInDecision` · `TomSignInAllowed` · `TomSignInBlocked` · `TomSignInSecondFactorRequired` · `TomSignInCallouts` · `TomCalloutRequest` · `TomCalloutStage` · `TomCalloutAnswer` · `TomCalloutAllowed` · `TomCalloutDenied` | The sign-in decision point — allow (a remembered device leaves out the settings' factor), block, or require a (phishing-resistant) second factor; asked after the credential check, again at a refresh and at a single sign-on from another address — and the sign-in and token-issuance callouts, asked before a session opens, before an authorization code's or an exchange's tokens and at an organization switch, never for client credentials nor break-glass, account-recovery, setup or key-recovery sessions; their claims kept on the session for refreshes. In `sign_in_decisions.dart`. |
| `TomIpLocations` · `TomMmdbIpLocations` · `TomIpLocation` · `TomMmdbReader` | Where an IP address is, from a local MaxMind DB file — DB-IP Lite or a replacement of the same format — read into memory and read again when the file changes; no network call per lookup. In `ip_location.dart`. |
| `TomAnonymizingNetworks` · `TomAnonymizingNetworkList` · `TomAddressSignals` | Whether an address is on an anonymizing-network list (Tor exits, VPNs, proxies): fetched through the outbound HTTP client by a cluster job into a blob store, or imported; held in memory per node; read with the location by a sign-in policy (`TomSignInAttempt.addressSignals`). In `anonymizing_networks.dart`. |
| `TomStepUp` · `TomStepUpRequiredException` · `TomSessionKinds` | The step-up check an operation runs (`authentication.step_up.required`), answered by `TomAuthenticationServer.beginStepUp` into the same session; and the allow-list of operations of a restricted session kind, checked by the endpoint pipeline. |
| `TomKeyRecoverySignIn` · `TomKeyRecoveryCredential` · `TomKeyRecoveryCodes` · `TomOneTimeCodeSet` | The key-recovery sign-in (`TomAuthenticationServer.authenticateKeyRecovery`): while a tenant's own key cannot be used, a holder of the key right signs in with its password and a one-time password of its set into a `keyRecovery` session signed by a key of its own. The right, the lockout and the sign-in policies are the application's hooks. In `key_recovery_session.dart`; the code sets in `two_factor_recovery_codes.dart`. |

### Error keys raised by the token signing

| Key | Exception | Meaning |
| --- | --- | --- |
| `jwt.signing.key.unconfigured` | `TomSigningKeyException` | Key material would fall back to the development keys outside development or test, or an ES256 server has no key. |
| `jwt.keys.unknown_algorithm` | `TomJwtKeyException` | `jwtAlgorithm` names no supported algorithm. |
| `jwt.keys.unreadable_key_file` | `TomJwtKeyException` | A configured key file cannot be read or holds no key of the configured algorithm's kind. |
| `jwt.keys.verify_only` | `TomJwtKeyException` | A token was to be issued by a server configured with verification keys only. |

### Error keys raised by single sign-on

| Key | Exception | Meaning |
| --- | --- | --- |
| `oauth.config.discovery_not_loaded` · `oauth.config.discovery_failed` · `oauth.config.discovery_issuer_mismatch` | `TomOAuthException` | A `discovery: true` provider read without its document, a document that cannot be read, or one naming another issuer. |
| `oauth.config.invalid_role_mapping` | `TomOAuthException` | `roleMapping` or `defaultRoles` has the wrong shape. |
| `oauth.config.duplicate_provider_id` | `TomOAuthException` | One id configured as both an OAuth and a SAML provider. |
| `oauth.flow.nonce_mismatch` | `TomOAuthException` | The `id_token` does not carry the flow's nonce. |
| `oauth.flow.id_token_algorithm_refused` · `oauth.flow.id_token_signature_invalid` · `oauth.flow.id_token_key_unknown` · `oauth.flow.no_jwks_uri` · `oauth.flow.jwks_unavailable` | `TomOAuthException` | The `id_token`'s signature is refused or cannot be checked against the provider's key set. |
| `oauth.flow.authorized_party_missing` · `oauth.flow.authorized_party_mismatch` · `oauth.flow.missing_issued_at` · `oauth.flow.id_token_issued_in_future` · `oauth.flow.missing_auth_time` · `oauth.flow.authentication_too_old` | `TomOAuthException` | The `id_token` was issued to another client, carries no or a future `iat`, or rests on an authentication older than the provider's `maxAgeSeconds`. |
| `login.error.oauth.unverified-email` | `TomLoginException` | An existing account would be linked on an address the provider reports unverified. |
| `saml.config.*` | `TomSamlException` | The `saml.providers` block, a provider's metadata, certificates or key files cannot be used. |
| `saml.acs.unknown_state` · `saml.flow.not_asserted` · `saml.flow.handoff_mismatch` | `TomSamlException` | A response or a completion that does not belong to a pending SAML login. |
| `saml.response.*` · `saml.assertion.*` · `saml.signature.*` · `saml.xml.unbound_prefix` | `TomSamlException` | A refused response; the key reaches the application's page as `error_description`. |

### Error keys raised by SCIM provisioning

| Key | Exception | Meaning |
| --- | --- | --- |
| `scim.not_found` | `TomScimException` (404) | No resource, resource type or schema has that id. |
| `scim.uniqueness` | `TomScimException` (409) | Another user has the `userName`, or another group the `displayName`, in any case. |
| `scim.invalid_filter` · `scim.invalid_path` | `TomScimException` (400) | A `filter` or a PATCH `path` cannot be read. |
| `scim.invalid_value` · `scim.invalid_syntax` | `TomScimException` (400) | A body that is not a resource, or a PATCH that is not a PATCH. |
| `scim.no_target` · `scim.mutability` | `TomScimException` (400) | A PATCH with nothing to act on, or of an attribute the service owns. |
| `scim.unauthorized` | `TomScimException` (401) | The request carries no configured bearer secret. |
| `scim.not_enabled` | `TomScimException` (404) | No `TomScimProvisioning` is installed, or none could be configured. |
| `scim.store.unknown_datasource` | `TomServerException` | `TomSqlScimStore.named` names a data source that is not registered. |
| `login.error.scim.inactive` | `TomLoginException` | A single sign-on login to an account its identity provider deactivated. |

### Error keys raised by the sign-in policies and callouts

| Key | Exception | Meaning |
| --- | --- | --- |
| `login.error.signin.blocked` | `TomLoginException` | A sign-in policy refused the sign-in or the renewal. |
| `login.error.signin.second-factor-required` | `TomLoginException` | A sign-in policy requires a second factor the session did not prove. |
| `login.error.signin.callout-denied` | `TomLoginException` | A callout refused the sign-in or the tokens. |
| `login.error.2fa.phishing-resistant-required` | `TomLoginException` | A sign-in policy requires a phishing-resistant factor; another, or a recovery code, does not answer the challenge. |

### Error keys raised by the identity export

| Key | Exception | Meaning |
| --- | --- | --- |
| `identity_export.source.unknown_datasource` | `TomIdentityExportException` | `TomSqlIdentityExportSource` reads the second-factor enrolments from a data source that is not a registered SQL data source. |
| `identity_export.manifest.without_roles` | `TomIdentityExportException` | `TomIdentityExportManifest.fromFile` reads a manifest with no top-level `roles` list. |

### Error keys raised by the authorization server

| Key | Exception | Meaning |
| --- | --- | --- |
| `oidc.invalid_request` | `TomOidcError` | A parameter is missing, repeated or malformed; two authentication methods or client ids (400). |
| `oidc.invalid_client` | `TomOidcError` | An unknown client, a missing or wrong secret, another method than the registered one (401, `WWW-Authenticate: Basic`). |
| `oidc.invalid_grant` | `TomOidcError` | A code or refresh token that is invalid, expired, revoked or another client's (400). |
| `oidc.unauthorized_client` | `TomOidcError` | A client using a grant it may not (400). |
| `oidc.unsupported_grant_type` | `TomOidcError` | A grant the server does not know (400). |
| `oidc.invalid_scope` | `TomOidcError` | A scope that is unknown or not the client's (400). |
| `oidc.access_denied` | `TomOidcError` | The user or a policy refused (403). |
| `oidc.server_error` | `TomOidcError` | The issuer has no key to sign with (500). |
| `oidc.unsupported_response_type` | `TomOidcError` | An authorization request for another response type than `code`. |

### Error keys raised by the one-time protocol state

| Key | Exception | Meaning |
| --- | --- | --- |
| `protocol_state.store.unknown_datasource` | `TomProtocolStateException` | `TomSqlProtocolStateStore` names a data source that is not registered. |

### Error keys raised by the guest rights

| Key | Exception | Meaning |
| --- | --- | --- |
| `authentication.guest_rights.no_connection` | `TomGuestRightsException` | No Tom UAM connection for the tenant and application; the guest holds no right. |
| `authentication.guest_rights.unreachable` | `TomGuestRightsException` | Tom UAM did not answer, or answered outside its envelope; the guest holds no right. |
| `authentication.guest_rights.refused` | `TomGuestRightsException` | Tom UAM answered its error arm (the code in `parameters`); the guest holds no right. |

### Error keys raised by API keys

| Key | Exception | Meaning |
| --- | --- | --- |
| `api_key.issue.unknown_account` | `TomApiKeyException` | `issue` names an account that does not exist. |
| `api_key.issue.role_not_held` | `TomApiKeyException` | `issue` asks for a role the account does not hold. |
| `api_key.rotate.unknown_key` · `api_key.revoke.unknown_key` | `TomApiKeyException` | `rotate` or `revoke` names a key that does not exist. |

### Error keys raised by the server identity

| Key | Exception | Meaning |
| --- | --- | --- |
| `server_identity.no_algorithm` | `TomServerIdentityKeyException` | No `TomServerIdentityAlgorithm` is installed or named. |
| `server_identity.unreadable` | `TomServerIdentityKeyException` | The key file or the supplied key is no key of the algorithm; the file is left as it is. |
| `server_identity.wrapped` | `TomServerIdentityKeyException` | The key file is wrapped by a key-encryption key this server was not given. |
| `server_identity.config.invalid` | `TomServerIdentityKeyException` | The `serverIdentity` configuration has a value of the wrong shape. |
| `server_identity.sealed_refused` | `TomServerIdentityKeyException` | A sealed value names no one-time key held here, or does not open. |
| `server_identity.not_private` | `TomServerIdentityKeyException` | The key file could not be made its owner's alone. |

### Error keys raised by session cookies

| Key | Exception | Meaning |
| --- | --- | --- |
| `authentication.session_cookie.config.invalid` | `TomSessionCookieException` | The `sessionCookie` settings have a value of the wrong shape, or `SameSite=None` without `Secure`. |
| `authentication.csrf.rejected` | `TomSessionCookieException` (403) | A cookie-authenticated request with an unsafe method failed the CSRF check: no or a mismatched `X-CSRF-Token`, or a foreign `Origin` the CORS policy does not admit. |

### Error keys raised by server-side sessions

| Key | Exception | Meaning |
| --- | --- | --- |
| `session.unknown` · `session.ended` · `session.refresh.invalid` · `session.refresh.reused` · `session.refresh.key_mismatch` · `session.single_sign_on.refused` · `session.config.invalid` | `TomSessionException` | A session or refresh token not known, ended, reused or bound to another key; single sign-on from a key-recovery session; a `sessions` setting that is no positive number. A renewal answers them as `login.error.session.*`. |
| `authentication.step_up.required` | `TomStepUpRequiredException` | The operation needs a fresher or stronger authentication (`acr`, `maxAge` in its parameters). |
| `login.error.key_recovery.not_needed` · `.invalid` · `.no_right` · `.code_invalid` · `.blocked` | `TomLoginException` | A key-recovery sign-in refused: the tenant's key can be used, a malformed submission, no key right (the holder's codes are revoked), a wrong or used code, a sign-in policy's block (its key in `policyKey`). |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

Future<void> main() async {
  // One login attempt carries the user plus its org/app/locale context.
  final data = TomAuthenticationData(
    username: 'alice',
    key: 'secret',
    organization: 'sales',
    application: 'todo',
    process: 'login',
    language: 'en',
    country: 'US',
    timezone: 'UTC',
    client: 'web',
  );

  // The dummy service authenticates any non-"GUEST" user — handy for tests.
  final TomAuthenticationService service = TomDummyAuthenticationService();
  final info = await service.authenticateUser(data);

  print(data.username);                 // alice
  print(info.principal.runtimeType);    // the authenticated TomPrincipal
}
```

See [`doc/authentication.md`](../../../../doc/authentication.md) for the two
authentication passes, the 2FA handshake, the external-identity path, SCIM
provisioning, service accounts with API keys and browser sessions in a cookie.
Five examples split the module along the seam described above:
`example/authentication/authentication_example.dart` is the local login,
`two_factor_enrolment_example.dart` and `two_factor_login_example.dart` the
second factor either side of enrolment, `oauth_login_example.dart` the
external path, and `scim_provisioning_example.dart` provisioning from the
identity provider's first call to the deactivation that ends a session — all
five connection-free and checking their own results.
`test/authentication_test.dart`, `test/two_factor_test.dart`,
`test/oauth_test.dart`, `test/saml_test.dart`, `test/scim_test.dart`,
`test/jwt_signing_test.dart`, `test/jwt_keys_test.dart` and
`test/api_keys_test.dart` cover the module, `test/web_security_test.dart` the
session cookie and its CSRF check,
`test/scim_store_db_test.dart` and `test/ratelimit_api_keys_db_test.dart`
(tag `db`) run the relational SCIM and API-key stores, and
`test/sso_keycloak_test.dart` (tag `sso`, started by `testkit :test --profile sso`)
logs in against a real Keycloak; `test/examples_test.dart` runs the five
examples and
`test/readme_quick_start_test.dart` runs the snippet above, so none of them can
drift away from the code.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
