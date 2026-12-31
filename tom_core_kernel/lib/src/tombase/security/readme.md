# security

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

The kernel's authentication and authorization model: principals, groups, roles
and entitlements; a composable `TomAccessControl` hierarchy; and the
`TomAuthState` four-state enum the forms/UI layers honour when deciding whether
an element is hidden, locked, read-only, or fully editable.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomAuthState` | Four UI authorization states: `none` (hidden), `disabled` (locked), `read` (read-only), `full` (editable). |
| `TomAuthorization` / `TomAuthorizer` | Decide the effective access for a principal against a resource. `TomAuthorization.refresh()` (with `revision` and listeners) tells the UI to ask again when the principal or the policy changed. |
| `TomAccessControl` (+ `TomNoAccess` / `TomPublicAccess` / `TomAuthenticatedAccess` / `TomRoleAccess` / `TomEntitlementAccess` / `TomGroupAccess` / `TomResourceKeyAccess` / `TomCustomAccess`) | Composable access-control rules attached to resources. `resolveAuthState` bridges the binary `checkAccessibility` to `TomAuthState` (granted → `full`, denied → `none`). |
| `TomGradedAccess` | Composes `full` / `read` / `disabled` controls into all four `TomAuthState` values, so a single rule can express `full` / `read` / `disabled` / `none`. |
| `TomResourceRoleRegistry` / `TomResourceRoleAdapter` | Per-principal-per-resource roles: the `roleName → TomAuthState` table, and the kernel's `TomAuthorizationAdapter` for data keys, which resolves a resource key through the principal's role for it. Closed by design — an ungranted resource or an unregistered role yields `none`, never a fallback. |
| `TomCatalogueAuthorization` / `TomCatalogueAuthorizationAdapter` / `TomNarrowedAuthorizationAdapter` | UI authorization from an application's assembled `{app}_auth.json`: the catalogue of protectable UI elements (default grades and tags, `TomAuthTags`, elements named by `TomUiElementNames`) and the policy (per role, path patterns and tags → grade; `global` ceilings; the role `*`). The adapter resolves every UI path for the current principal's roles; `narrowedBy` combines it with a data adapter. Malformed files raise `TomCatalogueAuthorizationException` naming the place. In `catalogue_authorization.dart`. |
| `TomAuthCatalogueNode` / `TomAuthPolicy` / `TomAuthRolePolicy` / `TomAuthPathRule` / `TomAuthPathPattern` / `TomAuthFallback` | The parsed parts of the authorization file: a catalogue node with its own default and tags, the policy with its `global` rules and roles, a role's fallback, path rules and tag rules, a path pattern (exact, `prefix.*`, `*`) and its specificity. |
| `TomParameterizedResourceKey` / `TomResourceParameter` / `TomResourceParameterType` / `TomDataScopedKeys` | Data-scoped grants: a resource key with typed parameters (`orders.{region}.{amount}`), declared as the application's manifest declares it. In `data_scoped_grants.dart` (tom_core_kernel_base). |
| `TomDataScopedGrant` / `TomParameterBinding` (`TomAnyBinding`, `TomValueBinding`, `TomSetBinding`, `TomComparisonBinding` with `TomComparisonOperator`, `TomRangeBinding`) | A grant binding every parameter to one value, `*`, a set, one comparison or a closed range (`orders.region:{north,east}.amount:<=10000`), parsed against the declared types; `TomAccessControlInformation.holdsDataScopedKey` checks values against the principal's `dataScopedGrants`. A refusal is a `TomDataScopedGrantException`. |
| `TomDataScopedGrantConformance` / `TomDataScopedGrantCase` | The cases every evaluator of data-scoped grants answers alike, Tom UAM's server included. |
| `TomItemType` / `TomItemTypeRegistry` / `TomItemPermissions` | Item permission levels: an application's item types with ordered levels (view < comment < edit < manage by default), each mapped to a grade. Items are named at run time (`<type>:<id>`) and a level on a pattern (`<type>:<prefix>*`) covers a category; `allows` answers in the application's vocabulary, the adapter in grades. In `item_permissions.dart`. |
| `TomUser` / `TomPrincipal` | Authenticated identity and its security context. |
| `TomGroup` / `TomRole` / `TomEntitlement` | Authorization subjects a user can hold. |
| `TomClientContext` | The language, country and timezone a principal carries when nothing better is known. Named once because they are compared as often as assigned: `noCountry` (`XX`) is a non-locale sentinel a locale key must drop, not a country. |
| `TomBearerAuthentication` | Bearer-token authentication: the stored pair, the session's refresh token beside it, and whether a renewal is due. |
| `TomSessionClient` / `TomSessionTransport` / `TomSessionRenewal` / `TomSessionClientException` / `TomRefreshTokenStore` | The client side of a server-side session: renewal by refresh token (also as the auth retry's refresher), the session dropped when the server refuses a renewal for good, sign-out on the server; the refresh token kept beyond the process in a `TomRefreshTokenStore` and the session resumed from it at the next start (`resume`). In `session_client.dart`. |
| `TomStepUpDemand` / `TomStepUpRequiredError` | The server's step-up demand (`authentication.step_up.required`, its class and age) read from an error response, and the typed error a client throws with it. Declared in `tom_core_kernel_base` (`step_up_demand.dart`), where the UI packages can name them, and re-exported by `session_client.dart`. |
| `TomTokenLifetimeException` | A token refused because it is not live — expired, without a readable `exp`, or with a `validUntil` more than two minutes from its `exp`. Raised before any principal is built. |
| `TomAuthenticationMessage` / `TomAuthenticationResult` | Authentication request/response payloads. A failed result carries its key in `error` and its reason in `loginFailureReason`. |
| `TomLoginFailure` | Why a login failed, as the closed set a client branches on — the same value the server's `TomLoginException` carries. |
| `TomAuthorizationGroup` / `AuthGroupMode` | Collective authorization: widgets register with a group, and the mode decides how the group's state applies to its members. |
| `TomAuthorizerStrategy` | How a `TomAuthorizer`'s verdict combines with resource authorization rather than replacing it. |
| `TomUIStateController` | The last layer of the resolution: given the combined authorization state, it returns the final UI state. Build-time, and narrowing only. |
| `TomAuthorizable` | Implemented by anything that carries authorization and can be asked for its state. |
| `TomAccessControlHandler` | The function signature a `TomCustomAccess` rule supplies. |
| `TomAccessControlInformation` / `TomAccessControlDefinition` | The ACI a principal carries, and the entitlement/role definitions it is resolved against — both populated from your authorization store at login. |
| `TomResourceKeyProtection` | Resource-key protection: `resourceStateFor` grades a key from the principal's flat `resourceKeys` grants (exact, `prefix.*`, `*`) and its `resourceRoles`, and `isProtectedFor` / `protectFor` are that grade collapsed to two outcomes. Also the switches: resource-key enforcement (off by default) and the four automatic tiers — endpoint, JSON, database, UI — on by default and switched off by a `tom.protection…` define, by `applyArguments`, or by `disableAll`. `automaticState` is the grade every tier applies. |
| `TomProtectedField` | Field annotation naming the resource key that protects it; the JSON tier leaves the field out of reflective output, and the server's database tier masks and write-protects the column, when its grade shows no content. |
| `TomProtectionSettingException` | Raised by `applyArguments` for an unknown `tom.protection…` setting (`security.protection.unknown_setting`) or a non-boolean value (`security.protection.invalid_value`), before any switch changes. |
| `TomGuestAccess` | The rule for endpoints reachable by anyone, authenticated or not. |
| `TomServerPrincipal` | The process's own identity, installed from a service token. `isConfigured` answers which regime is in force — unconfigured is the designed default, not a failure. |
| `TomServerIdentityTrust` / `TomServerIdentityProof` | A server's identity key checked by a client: the signed answer to its nonce verified, the key judged against the pins (`TomServerPinVerdict`: pinned, rotated, compared words, trust on first use; a changed key refused with `TomServerIdentityException`). In `server_identity.dart`. |
| `TomServerIdentityPins` / `TomMemoryServerIdentityPins` / `TomServerIdentityPinFile` / `TomServerIdentityPin` / `TomServerPinSource` | The pinned servers: in memory, or in a file of the user's alone (`tom_core_kernel_io.dart`, the Tom Secrets Manager's pin file format). |
| `TomServerIdentityFormat` / `TomServerIdentityChange` / `tomServerIdentityMessage` / `tomSealToServer` / `tomServerIdentitySeal` / `tomServerIdentityOpen` | The exchange's labels and bytes, a key-change statement, and a value sealed to the server's one-time key. |
| `TomServerIdentityCrypto` / `TomServerIdentityAlgorithm` / `TomServerIdentitySigningKey` / `TomServerOneTimeKey` / `TomServerIdentityAlgorithms` | The algorithms behind interfaces, so the kernel links no post-quantum code; `tom_core_pqc` implements them. |
| `tomItemAuthorityApi` / `TomItemAuthorityApiClient` / `TomItemAuthorityOperations` / `TomItemAuthorityErrorCodes` | The item interface of an item authority (Tom UAM): eleven `POST /api/v1/<operation>` operations answering the result envelope, and a client free of Flutter and of the server that maps the envelope's error arm by its code (`TomItemAuthorityException` and its subclasses `TomItemAuthorityRefusedException`, `TomItemAuthorityNotFoundException`, `TomItemAuthorityConflictException`, `TomItemAuthorityRateLimitedException` past a bounded wait, `TomItemAuthorityTransportException`). Its answers are `TomRemoteItemAuthorization`, `TomRemoteItemPage`, `TomRemoteItemAuthorizationPage`, `TomRemoteItemChange`, `TomRemoteItemChangePage` and `TomRemoteShareSubject`. In `item_authority_api.dart`. |
| `TomClientLimitsInformation` | Per-client limits, travelling in the **public** half of the JWT. |
| `TomClientLimitsProvider` | The source of a client's limits — the seam a subscription service fills (no implementation ships). Installed process-wide; asked at login before tokens are minted, and by `TomBearerAuthentication.refreshClientLimits` mid-session. |

### Second factor

| Type | Responsibility |
| --- | --- |
| `Tom2FAChallenge` | A second-factor challenge awaiting an answer. |
| `Tom2FAClaims` / `Tom2FAEnrolmentClaims` | The claim names a pending challenge and a pending enrolment travel under in a token. |
| `Tom2FAMethodDescriptor` | One available mechanism — produced by the server's registry, consumed by a client choosing between them. |
| `Tom2FAPendingEnrolment` | An enrolment mid-confirmation: the mechanism and the client data needed to set it up (for TOTP, the `otpauth://` URI and the base32 secret). |
| `TomTotp` | The TOTP primitive itself, shared so the tiers that must agree about a code cannot disagree. |
| `TomWebAuthnCreationOptions` · `TomWebAuthnRequestOptions` · `TomWebAuthnRegistrationResponse` · `TomWebAuthnAuthenticationResponse` | The passkey wire types the server issues and the client returns, in WebAuthn's own JSON forms; a response travels through the second factor's `String` seam as `toSubmission()`. |
| `TomWebAuthnUserVerification` · `TomWebAuthnResidentKey` · `TomWebAuthnMediation` · `TomWebAuthnAlgorithms` · `TomBase64Url` | The user-verification requirement, whether a passkey must be discoverable, how the browser presents a sign-in (conditional autofill for one without a username), the COSE algorithm ids, and the unpadded base64url codec every WebAuthn field uses. |

### External identity (OAuth)

| Type | Responsibility |
| --- | --- |
| `TomOAuthApiService` | The typed service interface behind `tomOAuthApi`, carrying no server annotations for the same reason every framework contract does not. |
| `TomOAuthProviderDto` | One configured external provider, as offered to a client. |
| `TomOAuthAuthorizationRequest` / `TomOAuthAuthorizationDto` | Starting an external authorization, and what comes back. |
| `TomOAuthCallbackRequest` | The provider's callback, handed back to the server to complete. |
| `tomAuditReportsApi` · `TomAuditReportsApiService` · `tomAuditorRole` · `tomAuditorAccess` | The audit-report API under `/audit-reports`, every route requiring the `auditor` role, and its service interface. |
| `TomAuditReportQueryRequest` · `TomAuditReportResultDto` · `TomAuditReportEntryDto` · `TomAuditReportWritersDto` | A question asked once of the audit trail, its answer across the trail's writers, and the writers. |
| `TomAuditQuestionDto` · `TomAuditQuestionsDto` · `TomAuditQuestionIdRequest` | A saved question with its schedule, recipients and format; the caller's questions; the id a route names. |

## Quick start

```dart complete
import 'package:tom_core_kernel/tom_core_kernel.dart';

void main() {
  // The four authorization states, ordered least → most capable.
  const state = TomAuthState.read;

  print(state.isVisible);    // true  (not `none`)
  print(state.showsContent); // true  (`read` or `full`)
  print(TomAuthState.disabled.showsContent); // false (locked, no value)
}
```

---

Part of [`tom_core_kernel`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
