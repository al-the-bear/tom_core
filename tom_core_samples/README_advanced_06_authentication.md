# Authentication (JWT)

<!-- doc-samples: packages tom_core_kernel, tom_core_samples/advanced_todo_contracts, tom_core_samples/advanced_auth_server, tom_core_samples/advanced_client_core -->

*Part 06 of the Tom Core advanced-sample user guide — see the [guide index](README_advanced_sample.md#user-guide).*

Authentication is where the two servers meet a single principal: the **auth
server issues** a signed JWT pair on a verified login, and the **app server
verifies** it — without ever calling back to the auth server — because it holds
the auth server's *public* signing key. This part covers the `/auth/*` endpoints
and the token service that backs them, password hashing, the bearer-token pair
and the key configuration that makes cross-server trust work, the **two-factor
second pass** (TOTP), the Flutter-free client auth layer (`auth_client.dart` +
`authorized_http.dart`) and its refresh-once-on-401, and the pre-login vs
authenticated request paths.

> **Development credentials.** Every password in this part — the `*-pass`
> demo passwords and the shared `admin` account's `admin-pass` — and the
> machine's development signing keys are for running the sample, not for a
> deployment. A production application names its administrators as people (or
> takes identities from an identity provider), gives its servers a real signing
> key, and for production identities and administration uses Tom UAM; see the
> samples' [hardening note](README.md#before-you-copy-anything-hardening-for-production).

## Token issuance at the auth server

The auth server exposes five `/auth/*` endpoints (plus the public login-resources
endpoint covered in part [08](README_advanced_08_resources_texts.md)), implemented
by `AdvancedAuthApiService` — the `@tomComponent` the endpoint pipeline routes to:

| Endpoint | Access | What it does |
| --- | --- | --- |
| `POST /auth/login` | **public** | Verify credentials, issue the token pair, return a `LoginResult`. |
| `POST /auth/second-factor` | **public** | Answer the challenge a `requires2FA` login came back with; on success returns the same token pair a 2FA-free login would have. See [Two-factor login](#two-factor-login-the-second-pass). |
| `POST /auth/refresh` | public (bearer sent) | Renew the server-side session by its refresh token (`RefreshRequest`): a new pair and the next refresh token; a token presented twice ends the session (`login.error.session.refresh.reused`). |
| `GET /auth/me` | authenticated | Return the caller's `UserDto`. |
| `POST /auth/logout` | authenticated | Ends the caller's server-side session: its tokens are refused by the auth server and its refresh token renews nothing. |

The component is a deliberately thin boundary adapter. The real work splits across
two collaborators (the same seam philosophy as the persistence stores):

- **`AdvancedAuthenticationService`** (`implements TomAuthenticationService`) is
  the credential check the framework delegates each login to. It reads the account
  through an `AuthUserStore` seam — `RepositoryAuthUserStore` (live `auth_db`
  queries) in production, `InMemoryAuthUserStore` (seeded) under test — verifies
  the password, loads the user's role keys and group names, and builds the
  authenticated `TomPrincipal` + `TomAccessControlDefinition`.
- **`AuthTokenService`** is the pure, request-free logic that turns a verified
  login (or an already-authenticated principal) into the signed JWT pair and the
  wire `LoginResult`. Taking its collaborators by constructor is what lets the
  accept/reject/echo behaviour be unit-tested with no server, zone, or reflection.

`me` and `logout` recover the caller from the **request zone**
(`getFromCurrentZone<TomPrincipal>()`, and the bearer token itself for
`logout`, which names the session to end), which the server's authentication
middleware populates from the bearer token — *not* from the
`TomBearerAuthentication` client-side singleton, which the server never fills.
The contract-declared `TomAuthenticatedAccess` (`TomApiEndpoint.access`)
guarantees the pipeline already rejected any request without a principal, so the
zone value is non-null inside those methods.

A rejected login is the *expected* outcome of bad credentials, so the `login`
endpoint declares a `LoginUnauthorizedErrorHandler` that maps
`TomLoginException` to **HTTP 401** carrying only the stable error key; any
other error falls back to the opaque 500. Crucially, an unknown user and a
wrong password are rejected with the
*same* generic key (`error.invalid-user-or-password`), so the response never
reveals which of the two failed — no account-existence leak. A suspended account
is rejected distinctly (`error.user.suspended`) because that is an actionable
state, not a credential guess.

## Password hashing

Plaintext is turned into stored credentials in exactly one place —
`password_hashing.dart`, a thin adapter over the kernel `TomPasswordHasher`:

- **`hashPassword(plaintext)`** runs the kernel's default **Argon2** key
  derivation and returns a `(hash, hashType)` pair — a `salt$hash` value and its
  algorithm spec. A fresh random salt is generated per call, so the same plaintext
  hashes to a different value every time and the plaintext cannot be recovered —
  only re-derived and compared.
- The two halves are stored split across `UserRecord.passwordHash` (the `salt$hash`)
  and `UserRecord.hashType` (the spec the verifier needs to re-derive). The column
  split lives here and nowhere else.
- **`verifyUserPassword(record, plaintext)`** re-derives and compares; a user with
  no stored hash (a freshly seeded row) can never authenticate — it returns
  `false` rather than throwing.

This is why the migrations leave `password_hash` **NULL** (part
[05](README_advanced_05_persistence_database.md#migrations-schema-creation-vs-sample-data)):
hashing is the server's job, not the SQL's. At boot the auth server runs an
idempotent `seedDemoPasswords()` that fills a demo password onto each seed user
that still has none (<!-- account-roster: auth-db -->`admin`/`alice`/`bob`/`carol`/`dave`/`erin`/`audrey`<!-- /account-roster --> → `*-pass`), so
the README `curl`s authenticate on first run; a user that already carries a hash
is left untouched, so a real credential is never clobbered. It runs at every
boot, whatever the environment: outside `dev`/`test` the only row it finds is
the `[002]` administrator, which then gets `admin-pass` — one more reason the
sample auth server is not a production bootstrap.

## The bearer token and the signing keys

A successful login mints **two** JWTs, mirroring what
`TomAuthenticationServer.authenticateUser` produces:

- the **authentication token** (`authToken`) — the public principal payload:
  who the session is (username, id, context, locale), nothing personal;
- the **authorization token** (`authzToken`) — the same public payload plus the
  *encrypted* section: the personal fields (name, email, address…) and the
  access-control data (the roles/groups definition). The auth server reads the
  login DTO's display name and email back from this token, decrypted.

The principal carries **two locale pairs**, and the login fills them from
different places. `language` / `country` are the account's *stored* preference,
read from `auth_users` (and set by an administrator through the console's user
editor); `clientLanguage` / `clientCountry` are what this device sent with the
login. `TomTextLocale.fromPrincipal` prefers the stored pair and falls back to
the device's, so a text the server renders for this user during a request —
a second-factor or share mail — is in the language they chose, not the one their
browser happens to report. An account with no preference leaves the stored pair
empty rather than copying the device's into it, because a copy would turn "no
preference" into one. Both pairs travel in the public token payload, and
`LoginResult.user` / `GET /auth/me` report the stored pair.

The login deliberately does **not** bake the principal's effective per-resource
role map into the token. The bearer token is opaque to the
client and is never read for enforcement, so a `resourceRoles` claim would have
no reader and could only go stale over the token's 2-hour life. Instead the
per-resource role map is resolved **live** wherever it is needed: the app
server's `ResourceRoleResolver` re-resolves the C-5 ownership grants
(`tom_principal_resource_grant`) **and** the C-6 `share`-mode delegations
(`tom_principal_delegation`) from `auth_db` on every request via
`TomDelegationResolver.resolveEffectiveRoles` (strongest role per resource,
resolving "now" so a revoked share stops granting access immediately, not at
token expiry), and its `GET /resource-roles` endpoint returns that same live map
to the client. The client reads its roles from that endpoint, never from
the token — so there is a single live source of truth rather than a token claim
that must be kept consistent with it. `AdvancedAuthenticationService` therefore
leaves `aci.resourceRoles` empty at issue time.

Both are built by `TomBearerAuthentication.convertPrincipalToTokenPayload` +
`TomServerJwtToken(...).getJWT(issuer)`, signed with the key and under the
issuer and audience of `TomJwtSigning.current` — what `installJwtSigning` built
from the configuration at boot — and expire after a **2-hour** `tokenLifetime`,
also the `LoginResult.expiresAt` horizon. The `LoginResult` carries the
`UserDto`, both tokens, and that expiry.

Cross-server trust rests on **the auth server's public key**. Each server calls
the framework's `installJwtSigning(configuration)`, which reads its signing
configuration off the merged server configuration:

| Field | Environment name | Auth server | App server |
| --- | --- | --- | --- |
| `jwtAlgorithm` | `JWT_ALGORITHM` | `RS256` (the default) | the same |
| `jwtSigningKeyFile` | `JWT_SIGNING_KEY_FILE` | the PEM private key tokens are **signed** with | unset — it issues no tokens |
| `jwtVerificationKeyFiles` | `JWT_VERIFICATION_KEY_FILES` | the keys it rotated away from, during a rotation | the auth server's **public** key(s) |
| `jwtIssuer` / `jwtAudience` | `JWT_ISSUER` / `JWT_AUDIENCE` | written into every token | required of every token — **the same values** |
| `jwtRsaPrivKey` / `jwtRsaPubKey` | `JWT_RSA_PRIV_KEY` / `JWT_RSA_PUB_KEY` | the pair that encrypts the access-control payload | the same pair, which decrypts it |
| `jwtSharedSecretKey` | `JWT_SHARED_SECRET_KEY` | read only with `JWT_ALGORITHM=HS256` | the same secret, then |

The auth server signs RS256 with its private key; every token names that key
in its `kid` header (the RFC 7638 thumbprint of the public key, which both
servers derive from the key itself). The app server, given the public key in
`JWT_VERIFICATION_KEY_FILES` and no signing key, is **verify-only**: it checks a
token the auth server issued **without a network call back**, and could not mint
one. This is the standard "resource server trusts the auth server's key"
pattern, with the private key on one machine only. The auth server also
publishes its public keys at `GET /.well-known/jwks.json`, so a gateway or a
service in another language verifies the same tokens without being handed a
file.

### Development keys, the boot refusal, and the development-key warning (G-AUTH-2)

**Neither sample sets any of the JWT fields.** Key material left unset falls
back to the *development keys of this machine* (tom_crypto's
`TomDevelopmentKeys`): an HS256 secret and an RSA pair generated at the first
start into `~/.tom/dev_keys/jwt_keys.json` (folder owner-only with a
`.gitignore` ignoring everything, file owner-only) and read back by every later
start. The RSA pair becomes the RS256 signing key on both servers — both read
the same file, also when they start at the same moment — and that is the only
reason the two servers trust each other out of the box: not a configured key,
but a shared development fallback. Nothing is committed, so every machine has
keys of its own; delete the folder and the next start generates a new set
(tokens issued before then stop verifying). Those keys are still a
**development convenience, not a certificate**: no deployment chose them.

The framework says so three times over, in increasing severity:

1. **It refuses to boot on them outside development.** `installJwtSigning`
   resolves the runtime environment and, unless it is a development or test one
   or development mode is on (`TOM_DEV_MODE=TRUE`, tom_basics' `TomDevMode`),
   throws `TomSigningKeyException` naming the fields that were not configured.
   A server that never declared an environment counts as *not* development — the
   safe reading of silence is the strict one. This is why both sample servers are
   started with `env=dev` (the `.env.example` files end with that line, and
   `tool/run_cross_tier_integration.sh` passes it on the command line).
2. **It warns once at boot** when the fallback is permitted, naming the
   unconfigured fields.
3. **tom_crypto guards every use.** A `TomJwtConfiguration` that holds a
   development key is a *dummy* one (`isDummy == true`, derived from the keys
   themselves). Signing, encrypting or decrypting with it is refused outside a
   development or test runtime and outside development mode, and inside them it
   logs the development-key warning once per operation and process. The sample does
   **not** suppress it, and there is no flag to: development mode permits the
   keys, it does not hide them. Configure the key material and `isDummy` is
   `false`, so the warning stops on its own.

**Watching it work.** Generate a key pair:

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out jwt.pem
openssl pkey -in jwt.pem -pubout -out jwt.pub.pem
```

In `advanced_auth_server/.env` and `advanced_app_server/.env` (copy each from
`.env.example`), set

```bash
# advanced_auth_server/.env
JWT_SIGNING_KEY_FILE=/path/to/jwt.pem
# advanced_app_server/.env
JWT_VERIFICATION_KEY_FILES=/path/to/jwt.pub.pem
```

and log in again: the servers still trust each other, now on a key you made, and
the app server holds only its public half. Give the app server another public
key and it rejects the auth server's tokens; set `JWT_ISSUER` or `JWT_AUDIENCE`
in one server only and it rejects them too — the configuration observably
load-bearing rather than asserted. Under `env=prod` with the lines still
commented out, the boot refuses to start at all.

The same values can equally come from the process environment (what a container
sets), from the command line (`jwtSigningKeyFile=…`, undashed), or from a
`config-resources_*.yaml` overlay — they are ordinary configuration keys and the
usual precedence applies: config resources, then OS environment, then `.env`,
then the command line.

## Two-factor login: the second pass

Not every login finishes at `POST /auth/login`. An account enrolled in a second
factor gets back a `LoginResult` with **`requires2FA: true`** and an *interim*
token pair that authorizes nothing; the session only exists once the client
answers the challenge at `POST /auth/second-factor`. The sample ships this
working end-to-end with **TOTP** (RFC 6238 authenticator codes) and a seeded
dev/test account you can drive yourself — see [Trying it
locally](#trying-two-factor-login-locally).

### Enrolment is data, not code

Whether an account owes a second factor is two nullable columns on `auth_users`,
added by migration `[004]`:

| Column | Meaning |
| --- | --- |
| `two_factor_type` | The mechanism key, e.g. `'totp'`. **NULL/empty → password-only login.** |
| `two_factor_secret` | The mechanism's per-user secret (for TOTP, the base32 shared secret). |

So enabling or revoking 2FA for a user is a row update, not a deployment. The
secret is **server-only**: `AdvancedAuthenticationService` never projects it onto
the `TomPrincipal`, so it cannot reach a token claim. (It is deliberately not
carried in `TomUser.attributes` either — those *are* projected into the token's
public claims.)

### Pass 1 — the password is checked, but you are not authenticated

`AdvancedAuthenticationService` verifies the password in the ordinary way and
then builds a principal that says so out loud:

```dart
final twoFactorType = record.twoFactorType ?? '';
final requires2FA = twoFactorType.isNotEmpty;

final principal = TomPrincipal(
  authenticated: !requires2FA,     // ← passing the password is not enough
  requires2FA: requires2FA,
  twoFactorType: requires2FA ? twoFactorType : null,
```

`authenticated` is stated the same way the kernel *restores* it from a token
(`authenticated = username != GUEST && !requires2FA`), so the in-memory principal
and the token-restored one can never disagree. Bad credentials still fail here,
with the same generic key as always — a wrong password never reaches the second
pass.

Seeing `requires2FA`, `TomAuthenticationServer.authenticateUser` does not return
a session. It looks the mechanism's adaptor up in `Tom2FARegistry`, asks it to
`issueChallenge(...)`, and mints the **interim** pair carrying that challenge.

### What the interim token carries

The challenge lives *in the token* — there is no server-side pending-login
record, which is what keeps the auth server stateless and horizontally scalable.
Its **public** claims (`Tom2FAClaims`) hold:

| Claim | Content |
| --- | --- |
| `requires2FA` | The flag that marks this pair as interim. |
| `twoFactorType` | Mechanism key — `'totp'` here. |
| `twoFactorHint` | Short displayable hint (a masked phone number for a delivery mechanism). TOTP sets none: the code is already on the user's device. |
| `twoFactorAttempt` / `twoFactorAttemptsAllowed` | Attempts consumed / permitted (**3** for TOTP). |
| `twoFactorExpiresAt` | ISO-8601 UTC instant the challenge lapses (**5 minutes** for TOTP). |
| `twoFactorClientData` | The mechanism's opaque payload for the UI. TOTP sends `{digits: 6, periodSeconds: 30}` so an input field can size itself without hard-coding the mechanism. |

The token's **encrypted** section carries the access-control payload pass 1
already resolved, plus a `twoFactorVerification` slot for anything the adaptor
needs back on pass 2. Two consequences worth naming:

- pass 2 needs **no second trip to the user store** to rebuild the principal, and
  the principal **cannot be swapped** between the passes — it is recovered from
  the token the client presents;
- TOTP leaves `twoFactorVerification` **empty on purpose**. It re-resolves the
  secret from the database at verification time, so the secret never travels in a
  token at all — and revoking an enrolment takes effect on the very next login.

### Why the DTO only carries a flag

`LoginResult` exposes just `requires2FA` and `twoFactorType`. Everything else —
hint, attempts remaining, expiry, `clientData` — is read out of the stored token
by the kernel:

```dart
Tom2FAChallenge? get pendingChallenge =>
    TomBearerAuthentication.pendingTwoFactorChallenge;
```

One source of truth. A client that mirrored the attempt counter into its own
state would eventually disagree with the server about how many tries are left.

### Pass 2 — answering the challenge

`POST /auth/second-factor` takes a `SecondFactorRequest { code, challengeToken }`
and is declared **`TomPublicAccess()` with `includeBearerAuthentication: false`**
in `api_registry.dart`. That is forced, not lax: the interim principal is
`authenticated: false`, so a bearer gate would reject the very request the
endpoint exists to serve. The interim token therefore travels in the **body**,
not the `Authorization` header.

`AuthClient.submitSecondFactor(code)` reads the stored token, posts it with the
code, and on success stores the completed pair — the same call a UI makes:

```dart
final result = await authClient.login(
    LoginRequest(username: 'dave', password: 'dave-pass'));
if (result.requires2FA) {
  final challenge = authClient.pendingChallenge;   // digits, attempts, expiry
  await authClient.submitSecondFactor(codeFromUser);
}
```

On acceptance the returned pair is **exactly what a 2FA-free login would have
produced** — same claims, `requires2FA` cleared. That is not a coincidence:
`TomAuthenticationServer._issueTokens` is the single point at which either pass
mints, so the only difference between them is the challenge fed into the
projection. `AuthTokenService` delegates to `authenticatePass1` /
`authenticatePass2` rather than minting itself, which is what buys the sample the
second pass essentially for free.

### Refusal, retry, and what the attempt counter really bounds

A wrong code with attempts left comes back **401** carrying the stable key
`login.error.2fa.invalid-code` *and a re-issued `challengeToken`* with the
attempt spent (`SecondFactorRetryException` → `LoginUnauthorizedErrorHandler`).
`AuthClient` stores that token **before** throwing, and sets
`AuthClientException.canRetrySecondFactor`, so retrying is just another
`submitSecondFactor` call with a new code.

Storing it is load-bearing rather than tidy: the counter lives *inside* the
token, so a client that kept retrying against its previous copy would never spend
an attempt and would show the user "3 tries left" forever. Exhausting the
attempts (`login.error.2fa.attempts-exhausted`) or letting the challenge lapse
(`login.error.2fa.expired`) burns the chain — the client must restart at
`/auth/login`.

> **This is not a brute-force defence, and the sample says so.** A stateless
> server keeps no record of which interim tokens it has already answered, so it
> cannot distinguish a replay of an *earlier* token in the chain — still valid,
> still carrying its lower count — from the original presentation. The counter
> bounds a *cooperative* client and gives a UI its "2 tries left". What bounds an
> uncooperative one is the challenge's **5-minute** expiry. A deployment needing
> a hard per-challenge cap must add the server-side state that stateless
> verification deliberately omits (a spent-token denylist or a per-user counter),
> or rely on the mechanism's own rate limiting. `two_factor_login_test.dart`
> asserts this replay behaviour on purpose, so the limitation stays visible
> rather than being quietly assumed away.

### Mechanism selection and the secret resolver

`Tom2FARegistry` finds adaptors **by annotation**: it scans
`tomReflector.annotatedClasses` for `@Tom2FAAdaptor('<key>')`, so the running
server auto-registers `TomTotp2FAService` with no wiring. (The scan tolerates a
program with no generated reflection, which is why unit tests can call
`Tom2FARegistry.register` by hand instead.)

`TomTotp2FAService` ships **without** a secret source on purpose — a framework
class cannot know where your secrets live, and an unwired one fails every
challenge with `login.error.2fa.not-enrolled` rather than silently accepting. The
sample points it at the column from `AuthTokenService`'s constructor:

```dart
void installTotpSecretResolver(AuthUserStore store) {
  TomTotp2FAService.globalSettingSecretResolver = (context) async {
    final record = await store.findByUsername(context.principal.username);
    final secret = record?.twoFactorSecret ?? '';
    return secret.isEmpty ? null : secret;
  };
}
```

The TOTP policy is static settings, changeable at boot: `globalSettingDigits`
(6), `globalSettingPeriod` (30 s), `globalSettingWindowSteps` (1 step either
side, for clock skew), `globalSettingAttemptsAllowed` (3),
`globalSettingChallengeValidity` (5 min). Codes are compared in constant time,
and a submission of the wrong width is rejected before any HMAC is computed.

### Trying two-factor login locally

Migration `[005]-auth_two_factor_seed@dev,test.sql` is tagged `@dev,test`, so a
**production** database never gets it. In dev/test it enrols one demo account:

| | |
| --- | --- |
| Username | `dave` (Dave Dijkstra) |
| Password | `dave-pass` — NULL in SQL, hashed at boot by `seedDemoPasswords()` like every other demo user |
| Mechanism | `totp` |
| Secret | `JBSWY3DPEHPK3PXP` (base32) |

That secret is the RFC's own test vector — a **sample credential**, fine to print
in a README and useless anywhere real. Add it to any authenticator app (or
generate codes with `TomTotp2FAService.expectedCode('JBSWY3DPEHPK3PXP')`, which
applies the server's own digits/period so your code cannot drift from the
verifier's).

With the auth server running on `:8081`:

```bash
# Pass 1 — password accepted, but the session is not open yet.
curl -s -X POST http://localhost:8081/auth/login \
  -H 'Content-Type: application/json' \
  -d '{"username":"dave","password":"dave-pass"}'
# → {"requires2FA":true,"twoFactorType":"totp","authzToken":"<interim>", ...}

# Pass 2 — answer with the current 6-digit code and the interim token.
curl -s -X POST http://localhost:8081/auth/second-factor \
  -H 'Content-Type: application/json' \
  -d '{"code":"123456","challengeToken":"<interim>"}'
# → the completed pair: {"requires2FA":false,"authzToken":"<real>", ...}

# The completed token works everywhere a password-only one does.
curl -s http://localhost:8081/auth/me -H 'Authorization: Bearer <real>'
```

Try it wrong once and you get `401 {"error":"login.error.2fa.invalid-code",
"challengeToken":"<re-issued>"}` — use *that* token for the next attempt, and the
third failure ends the challenge.

Compare with `alice` / `alice-pass`, whose `two_factor_type` is NULL: the same
`POST /auth/login` returns `requires2FA: false` and a usable pair immediately.

### In the Flutter clients

Both Flutter clients complete the second pass. `advanced_app_client`'s sign-in
screen is **two phases on one screen**: `AppSession.login` branches on
`requires2FA` and — deliberately storing nothing but a flag, because the interim
token authorizes no call — leaves `isLoggedIn` false, so the shell keeps showing
the login screen while it switches to a code phase. Staying on one screen rather
than pushing a route is what keeps the shell's rule intact: the home is a pure
function of `isLoggedIn`, with no navigator state to unwind when a spent
challenge drops back to the credentials phase. The code field is sized from the
challenge's own `clientData['digits']`, never from a hardcoded 6, so a mechanism
with a different code width needs no client change. Sign in as `dave` /
`dave-pass` and enter the code your authenticator shows for `JBSWY3DPEHPK3PXP`.

The refusal path is the interesting half. `AuthClientException.canRetrySecondFactor`
travels across the backend seam as `AppBackendException.canRetrySecondFactor`,
and it is the only signal separating *wrong code, try again* from *the challenge
is spent, start over* — two different screens. On a retryable refusal the client
core has **already stored** the re-issued challenge token, so a retry is simply
another `submitSecondFactor` call and the screen re-reads `pendingChallenge` for
the decremented attempt count. When it is false the session abandons the pending
login and the screen falls back to username/password.

`advanced_authadmin_client` does the same, with one ordering consequence: its
login *probes* an admin call, because the `admin` role gate is per-operation
rather than on login. That probe moves to after pass 2 — it cannot run against an
interim token that authorizes nothing — so an enrolled non-admin is still
refused, just one pass later.

No administrator is 2FA-enrolled in the seeded `auth_db`, so
`InMemoryAdminBackend` enrols none either; an offline console that demanded a
code the real one does not would teach the wrong thing. But an enrolment is an
*account* property the console does not control, so the fake takes
`twoFactorUsernames` as a constructor argument, and
`advanced_authadmin_client/test/admin_login_two_factor_test.dart` uses it to
prove the console still works the day someone enrols `admin`.

Neither in-memory backend fakes the crypto: both verify with the kernel's own
`TomTotp`, against the same secret the migration seeds — so the offline path
accepts exactly what the server accepts, and the widget tests derive their code
the way a human derives one.

The second pass is asserted by `advanced_auth_server/test/two_factor_login_test.dart`
(server side), `advanced_client_core/test/auth_client_two_factor_test.dart`
(client side), `auth_client_integration_test.dart`'s `TC-22-12` (the whole
two-pass loop over a real socket against the running server), and
`advanced_app_client/test/login_two_factor_test.dart` +
`advanced_authadmin_client/test/admin_login_two_factor_test.dart` (the two
screens).

## The client auth layer

The Flutter-free `advanced_client_core` carries two cooperating pieces:

**`AuthClient`** (`auth_client.dart`) sequences the `/auth/*` calls and owns token
storage. On a successful `login` / `refresh` it stores the returned pair through
`TomBearerAuthentication.setTokens(...)` and the session's refresh token through
`setRefreshToken`, so every following request can attach the bearer and the next
renewal has its token; `logout` ends the session on the auth server and then
**always** discards the local tokens (even if the server call fails). It maps any
non-success status to a typed `AuthClientException` carrying the HTTP status and
the server's stable error key — so a UI can branch on the key without parsing a
message, and a rejected login still never says *which* credential was wrong. It
talks through a `JsonTransport` seam (live `HttpJsonTransport`, or a fake under
test).

> **Opaque token, by design.** `AuthClient` defaults `decryptTokens: false`: this
> Flutter-free sample treats the authorization token as an *opaque* bearer — it
> reads identity from `LoginResult.user` and field grades from the app API, so no
> RSA key needs to be configured client-side.

**`AuthorizedHttp`** (`authorized_http.dart`) is the decorator the app and admin
API clients send through. It composes — rather than reimplements — the two pieces
above: the `JsonTransport` carries the call, and `AuthClient.refresh` re-mints the
pair. The bearer is read from `TomBearerAuthentication` **fresh on every attempt**,
which is what makes the retry transparently pick up a just-refreshed token.

## Server-side sessions and token refresh

The auth server installs `TomSessions` over `TomSqlSessionStore` at start
(`installSessions`; the `tom_session` table is migration `[011]`), so every
completed sign-in opens a session whose tokens carry `sid`, `auth_time`, `acr`
and `amr`, and the login answers a **refresh token** (`LoginResult.refreshToken`)
beside the pair. `/auth/refresh` takes it (`RefreshRequest`) instead of signing
in again: the framework spends it, answers a new pair and the next refresh
token, and ends the whole session when a spent token is presented again. The
refused renewal answers `401` with its `login.error.session.*` key, and
`AuthClient` then clears the stored session. `/auth/logout` ends the session on
the auth server. The sign-in screen's **Stay signed in** choice
(`LoginRequest.staySignedIn`) gives the session its longer stay-signed-in limits.
The cross-tier runner's TC-37-11 asserts a renewal, a reuse and a logout end to
end.

The app server verifies the auth server's tokens with its public key and keeps
no session of its own: an access token stays valid there until it expires,
since the two servers share no invalidation channel.

`AuthorizedHttp.send` attaches the current bearer and defers the recovery
decision to the framework's pluggable policy (`tom_core_kernel`'s
`tomRunWithAuthRetry`, G-AUTH-3) — **refresh-once-on-401**: it sends the request
with the current bearer; a 2xx or any non-401 status (403/404/… the API client
interprets itself) returns as-is; a **401** triggers a single `AuthClient.refresh`
and *exactly one* retry with the freshly stored bearer. If the retry is still 401,
the session is genuinely dead and the kernel throws `TomAuthExpiredException`
(never loops); a refresh that itself fails surfaces its own `AuthClientException`.
So a single token expiry is invisible to the caller, while a dead session surfaces
as a typed error. `refresh` itself requires a stored refresh token — without one
it throws `auth.no_refresh_token`, and the refresher answers that (and a session
ended by the server) with `false`, so the original `401` stands.

A **step-up demand** — `403` with `authentication.step_up.required` and the
class and age asked for in the envelope's `details` — is not an expiry and
triggers no refresh: `AuthorizedHttp.send` throws it as the kernel's typed
`TomStepUpRequiredError`, so a screen runs the step-up and retries.

## Pre-login vs authenticated request paths

Two request shapes coexist, divided by whether a bearer is present:

- **Pre-login (public).** `POST /auth/login` and `GET /auth/resources/login` carry
  **no** bearer — they must be reachable before a token exists, because you cannot
  obtain a token without logging in, and you cannot render the login screen without
  its texts. `AuthClient.login` / `loginResources` send these unauthenticated. The
  public login bundle is part [08](README_advanced_08_resources_texts.md); the
  end-to-end request lifecycle is appendix [A3](README_advanced_A3_request_lifecycle.md).
- **Authenticated.** Every other endpoint goes through `AuthorizedHttp`, which
  injects `Authorization: Bearer <authzToken>` and applies the refresh-once policy.
  The server's middleware decodes the bearer into the request-zone principal that
  the contract-declared `TomAuthenticatedAccess` (and the role/field gates of part
  [07](README_advanced_07_authorization.md)) check.

## Primary sources

- [`advanced_auth_server/README.md`](advanced_auth_server/README.md), [`advanced_client_core/README.md`](advanced_client_core/README.md)
- `advanced_auth_server/lib/src/auth/authentication_service.dart`, `.../auth/password_hashing.dart`, `.../endpoints/auth_endpoints.dart`; both servers' `bin/*_start.dart` `installJwtSigning(configuration)`, which is `tom_core_server`'s `src/tomserver/authentication/jwt_signing.dart`
- `advanced_client_core/lib/src/auth/auth_client.dart`, `.../http/authorized_http.dart`
- **Two-factor:** `tom_core_server/lib/src/tomserver/authentication/two_factor.dart` (`Tom2FARegistry`, `TomTotp2FAService`) and `.../authentication_server.dart` (`authenticatePass1` / `authenticatePass2`); `tom_core_kernel/lib/src/tombase/security/two_factor.dart` (`Tom2FAChallenge`, `Tom2FAClaims`, `TomTotp`); migrations `[004]-auth_two_factor_columns.sql` / `[005]-auth_two_factor_seed@dev,test.sql`; tests `advanced_auth_server/test/two_factor_login_test.dart`, `advanced_client_core/test/auth_client_two_factor_test.dart`

---

← Prev: [05 · Persistence & the two databases](README_advanced_05_persistence_database.md) · Next: [07 · Authorization](README_advanced_07_authorization.md) →
