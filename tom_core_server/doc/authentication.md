# Authentication Module

Server-side login orchestration. The module turns an incoming authentication
request into JWT tokens by delegating credential checking to an
application-supplied `TomAuthenticationService`, then encoding the resulting
principal into an authentication token and an authorization token. External
identity — "Sign in with …" over OAuth 2.0 / OpenID Connect, and enterprise
single sign-on over OpenID Connect or SAML 2.0 — is one more implementation of
that service contract. User provisioning over SCIM 2.0 lets the identity
provider keep the accounts themselves: it creates, updates and deactivates
users and groups, and a deactivation revokes the sessions the user holds.
Service accounts authenticate with API keys — a non-human caller with roles of
its own, presenting `X-API-Key` instead of a bearer token, and held to the same
access rules as a user.

## Table of Contents

- [Overview](#overview)
- [The Login Flow](#the-login-flow)
  - [Tenancy and the token](#tenancy-and-the-token)
  - [The sign-in organization](#the-sign-in-organization)
- [Implementing a Service](#implementing-a-service)
  - [Your service is the source of what the principal asserts](#your-service-is-the-source-of-what-the-principal-asserts)
- [Wiring the Server](#wiring-the-server)
  - [The signing keys](#the-signing-keys)
  - [Key ids](#key-ids)
  - [The JSON Web Key Set](#the-json-web-key-set)
  - [Rotating the signing key](#rotating-the-signing-key)
  - [Verify-only servers](#verify-only-servers)
  - [Verifying an inbound token](#verifying-an-inbound-token)
  - [What a verifier refuses](#what-a-verifier-refuses)
  - [Third-party verification](#third-party-verification)
  - [Signing failure keys](#signing-failure-keys)
- [Two-Factor Authentication](#two-factor-authentication)
  - [The whole path, across both packages](#the-whole-path-across-both-packages)
  - [The interim token is not a session](#the-interim-token-is-not-a-session)
  - [The pending sign-in](#the-pending-sign-in)
  - [The policy decides](#the-policy-decides)
  - [Enrolment](#enrolment)
  - [Wiring a second factor](#wiring-a-second-factor)
  - [Mechanisms that need something installed](#mechanisms-that-need-something-installed)
  - [Codes delivered by email or SMS](#codes-delivered-by-email-or-sms)
  - [Passkeys (WebAuthn)](#passkeys-webauthn)
  - [Passkey sign-in without a username](#passkey-sign-in-without-a-username)
  - [Sign-in with a device's own key](#sign-in-with-a-devices-own-key)
  - [Requests signed with a device's key](#requests-signed-with-a-devices-key)
  - [An application's own credentials](#an-applications-own-credentials)
  - [Workloads admitted by their cloud identity](#workloads-admitted-by-their-cloud-identity)
  - [TOTP codes are single use](#totp-codes-are-single-use)
  - [Recovery codes](#recovery-codes)
  - [Password peppers](#password-peppers)
  - [Native password hashing and token signing](#native-password-hashing-and-token-signing)
  - [How a mechanism names itself](#how-a-mechanism-names-itself)
  - [Writing your own mechanism](#writing-your-own-mechanism)
  - [Outcomes](#outcomes)
  - [The attempt counter, and what makes it a bound](#the-attempt-counter-and-what-makes-it-a-bound)
- [Server Self-Login](#server-self-login)
  - [Why a server logs in](#why-a-server-logs-in)
  - [The credential](#the-credential)
  - [Lifecycle](#lifecycle)
  - [The principal is renewed, not installed once](#the-principal-is-renewed-not-installed-once)
  - [Failure keys](#failure-keys)
  - [Swapping the transport](#swapping-the-transport)
- [External Identity (OAuth 2.0 / OIDC)](#external-identity-oauth-20--oidc)
  - [The shape](#the-shape)
  - [Wiring it up](#wiring-it-up)
  - [Provider configuration is data](#provider-configuration-is-data)
  - [Two registrations against one IdP](#two-registrations-against-one-idp)
  - [First login with no local account: `refuse`, `linkExisting` or `autoProvision`](#first-login-with-no-local-account-refuse-linkexisting-or-autoprovision)
  - [The linking table](#the-linking-table)
  - [The handshake](#the-handshake)
  - [Delegated access: the provider's tokens](#delegated-access-the-providers-tokens)
  - [Where pending authorizations live](#where-pending-authorizations-live)
  - [The endpoints](#the-endpoints)
  - [The completion is your call, not the provider's redirect](#the-completion-is-your-call-not-the-providers-redirect)
  - [A second factor proven upstream](#a-second-factor-proven-upstream)
  - [Failure keys](#failure-keys-1)
- [Single sign-on with enterprise identity providers](#single-sign-on-with-enterprise-identity-providers)
  - [Wiring it up at start-up](#wiring-it-up-at-start-up)
  - [OpenID Connect: Entra ID, Okta, Keycloak](#openid-connect-entra-id-okta-keycloak)
  - [SAML 2.0 identity providers](#saml-20-identity-providers)
  - [What to register at the identity provider](#what-to-register-at-the-identity-provider)
  - [Claim mapping: groups to roles](#claim-mapping-groups-to-roles)
  - [Claim mapping: tenant and organization](#claim-mapping-tenant-and-organization)
  - [Provisioning modes](#provisioning-modes)
  - [The SAML flow has three legs](#the-saml-flow-has-three-legs)
  - [What a SAML response must be](#what-a-saml-response-must-be)
  - [Encrypted assertions](#encrypted-assertions)
  - [SAML keys per tenant](#saml-keys-per-tenant)
  - [The SAML identity provider](#the-saml-identity-provider)
  - [Security notes](#security-notes)
  - [The interoperability suite](#the-interoperability-suite)
  - [SAML failure keys](#saml-failure-keys)
- [User provisioning with SCIM 2.0](#user-provisioning-with-scim-20)
  - [Enabling SCIM](#enabling-scim)
  - [SCIM clients as service accounts](#scim-clients-as-service-accounts)
  - [Configuring Entra ID and Okta](#configuring-entra-id-and-okta)
  - [The SCIM endpoints](#the-scim-endpoints)
  - [What is supported](#what-is-supported)
  - [Versions and If-Match](#versions-and-if-match)
  - [A domain user store](#a-domain-user-store)
  - [Auditing SCIM changes](#auditing-scim-changes)
  - [PATCH forms accepted](#patch-forms-accepted)
  - [Deprovisioning revokes access](#deprovisioning-revokes-access)
  - [Single sign-on over provisioned accounts](#single-sign-on-over-provisioned-accounts)
  - [Where provisioned resources are kept](#where-provisioned-resources-are-kept)
  - [SCIM error keys](#scim-error-keys)
- [Identity export](#identity-export)
- [Authorization server](#authorization-server)
  - [The hooks](#the-hooks)
  - [The authorization endpoint](#the-authorization-endpoint)
  - [The token endpoint](#the-token-endpoint)
  - [Userinfo](#userinfo)
  - [Introspection and revocation](#introspection-and-revocation)
  - [RP-initiated logout](#rp-initiated-logout)
  - [One-time protocol state](#one-time-protocol-state)
  - [Client authentication](#client-authentication)
  - [The sign-in decision point and the pending sign-in](#the-sign-in-decision-point-and-the-pending-sign-in)
  - [Configuration](#configuration)
  - [The sample](#the-sample)
- [Guest logins backed by Tom UAM](#guest-logins-backed-by-tom-uam)
- [The Client-Credentials Grant](#the-client-credentials-grant)
- [Service Accounts and API Keys](#service-accounts-and-api-keys)
  - [The shape](#the-shape-1)
  - [Wiring it up](#wiring-it-up-1)
  - [A key is shown once](#a-key-is-shown-once)
  - [Scoped roles](#scoped-roles)
  - [Rotation and revocation](#rotation-and-revocation)
  - [Authenticating a request](#authenticating-a-request)
  - [Where accounts and keys live](#where-accounts-and-keys-live)
  - [API key failure keys](#api-key-failure-keys)
- [Browser Sessions in a Cookie](#browser-sessions-in-a-cookie)
  - [The cookies](#the-cookies)
  - [Setting and clearing them](#setting-and-clearing-them)
  - [The CSRF check](#the-csrf-check)
  - [The `sessionCookie` key](#the-sessioncookie-key)
  - [Session cookie failure keys](#session-cookie-failure-keys)
- [Server-side Sessions](#server-side-sessions)
  - [The session record](#the-session-record)
  - [The claims](#the-claims)
  - [Renewal and reuse detection](#renewal-and-reuse-detection)
  - [Ending sessions](#ending-sessions)
  - [Application sessions and the logout tokens](#application-sessions-and-the-logout-tokens)
  - [Step-up](#step-up)
  - [Key-recovery sessions](#key-recovery-sessions)
  - [When a tenant's keys change](#when-a-tenants-keys-change)
  - [The `sessions` key](#the-sessions-key)
  - [Session failure keys](#session-failure-keys)
- [Sign-in Policies and Callouts](#sign-in-policies-and-callouts)
  - [The decision point](#the-decision-point)
  - [Asked again at a refresh and a single sign-on](#asked-again-at-a-refresh-and-a-single-sign-on)
  - [The address's location and anonymizing networks](#the-addresss-location-and-anonymizing-networks)
  - [The callouts](#the-callouts)
  - [Callout claims at a refresh](#callout-claims-at-a-refresh)
  - [Sessions that ask no callout](#sessions-that-ask-no-callout)
  - [Sign-in policy failure keys](#sign-in-policy-failure-keys)
- [Tenant Keys](#tenant-keys)
  - [Generating, importing and rotating](#generating-importing-and-rotating)
  - [Where the keys live](#where-the-keys-live)
  - [The compromised list](#the-compromised-list)
  - [A tenant's own key-encryption key](#a-tenants-own-key-encryption-key)
    - [An HSM reached with a credential](#an-hsm-reached-with-a-credential)
    - [The emergency temporary key](#the-emergency-temporary-key)
  - [Tenant key failure keys](#tenant-key-failure-keys)
- [Tenant Issuers](#tenant-issuers)
  - [Minting and verifying](#minting-and-verifying)
  - [A key set per tenant](#a-key-set-per-tenant)
  - [Rotation without a restart](#rotation-without-a-restart)
  - [Session-only keys](#session-only-keys)
- [Encrypted Tokens for Applications](#encrypted-tokens-for-applications)
  - [JWE failure keys](#jwe-failure-keys)
- [Server Identity](#server-identity)
  - [The key and where it is kept](#the-key-and-where-it-is-kept)
  - [The proof](#the-proof)
  - [Sealed values](#sealed-values)
  - [Rotation](#rotation)
  - [Server identity failure keys](#server-identity-failure-keys)
- [Verification](#verification)
- [Core Components](#core-components)
  - [`TomAuthenticationServer`](#tomauthenticationserver)
  - [`TomAuthenticationService` / `TomAuthenticationInfo`](#tomauthenticationservice--tomauthenticationinfo)
  - [`TomAuthenticationData`](#tomauthenticationdata)
  - [`Tom2FAService` / `Tom2FARegistry`](#tom2faservice--tom2faregistry)
  - [`Tom2FAPrerequisite`](#tom2faprerequisite)
  - [`Tom2FAPolicy` / `Tom2FADecision` / `Tom2FARequirement`](#tom2fapolicy--tom2fadecision--tom2farequirement)
  - [`Tom2FAEnrolmentStore` / `Tom2FAEnrolmentSupport`](#tom2faenrolmentstore--tom2faenrolmentsupport)
  - [`TomMemory2FAEnrolmentStore` / `TomPersistent2FAEnrolmentStore`](#tommemory2faenrolmentstore--tompersistent2faenrolmentstore)
  - [`TomTotp2FAService`](#tomtotp2faservice)
  - [`TomDeliveredCode2FAService`](#tomdeliveredcode2faservice)
  - [`TomEmailCode2FAService` / `TomSmsCode2FAService`](#tomemailcode2faservice--tomsmscode2faservice)
  - [`TomWebAuthn2FAService`](#tomwebauthn2faservice)
  - [`TomWebAuthnVerifier` / `TomWebAuthnSoftwareAuthenticator`](#tomwebauthnverifier--tomwebauthnsoftwareauthenticator)
  - [Adaptor annotations](#adaptor-annotations)
  - [`TomServerSelfLogin` / `TomServiceCredential`](#tomserverselflogin--tomservicecredential)
  - [`TomOAuthAuthenticationService` / `TomExternalIdentityDirectory`](#tomoauthauthenticationservice--tomexternalidentitydirectory)
  - [`TomOAuthProviders` / `TomOAuthProviderConfig` / `TomOAuthProvisioning`](#tomoauthproviders--tomoauthproviderconfig--tomoauthprovisioning)
  - [`TomOAuthFlow` / `TomOAuthPkce` / `TomOAuthStateStore` / `TomOAuthTokenTransport`](#tomoauthflow--tomoauthpkce--tomoauthstatestore--tomoauthtokentransport)
  - [`TomClientCredentialsGrant`](#tomclientcredentialsgrant)
  - [`TomSqlOAuthStateStore` / `TomOAuthStateStoreSettings`](#tomsqloauthstatestore--tomoauthstatestoresettings)
  - [`TomExternalIdentityStore` / `TomExternalIdentityLink`](#tomexternalidentitystore--tomexternalidentitylink)
  - [`TomOAuthTokenGrant`](#tomoauthtokengrant)
  - [`TomOAuthTokenStore` / `TomPersistentOAuthTokenStore` / `TomExternalIdentityToken`](#tomoauthtokenstore--tompersistentoauthtokenstore--tomexternalidentitytoken)
  - [`TomOAuthServer`](#tomoauthserver)
  - [`TomExternalProvider` / `TomExternalRoleMapping` / `applyExternalRoles`](#tomexternalprovider--tomexternalrolemapping--applyexternalroles)
  - [`TomSamlProviders` / `TomSamlProviderConfig` / `TomSamlIdpMetadata` / `TomSamlCertificates`](#tomsamlproviders--tomsamlproviderconfig--tomsamlidpmetadata--tomsamlcertificates)
  - [`TomSamlFlow` / `TomSamlResponseValidator`](#tomsamlflow--tomsamlresponsevalidator)
  - [`TomXmlSignatureVerifier` / `TomExclusiveCanonicalizer` / `TomXmlDsig` / `TomSamlNames`](#tomxmlsignatureverifier--tomexclusivecanonicalizer--tomxmldsig--tomsamlnames)
  - [`TomSamlXml` / `TomSamlMessageKind` / `TomSamlRedirectBinding`](#tomsamlxml--tomsamlmessagekind--tomsamlredirectbinding)
  - [`TomSamlIdentityProvider` / `TomSamlIdentityProviderMetadata` and their hooks](#tomsamlidentityprovider--tomsamlidentityprovidermetadata-and-their-hooks)
  - [`TomSamlTenantKeys` / `TomSamlKeyPair` / `TomSelfSignedCertificate` / `TomXmlEncryption`](#tomsamltenantkeys--tomsamlkeypair--tomselfsignedcertificate--tomxmlencryption)
  - [`TomSamlService` / `TomSamlServer`](#tomsamlservice--tomsamlserver)
  - [`TomSamlException`](#tomsamlexception)
  - [`TomJwtSigning` / `TomJwtKey` / `TomJwtSigningKey` / `TomJwtAlgorithm`](#tomjwtsigning--tomjwtkey--tomjwtsigningkey--tomjwtalgorithm)
  - [`TomJwe` / `TomApplicationEncryptionKeys`](#tomjwe--tomapplicationencryptionkeys)
  - [`TomJwksService` / `TomJwksServer`](#tomjwksservice--tomjwksserver)
  - [`TomScimProvisioning` / `TomScimApi` / `TomScimServer`](#tomscimprovisioning--tomscimapi--tomscimserver)
  - [`TomScimService`](#tomscimservice)
  - [`TomScimResource` / `TomScimResourceType` / `TomScimSchemas`](#tomscimresource--tomscimresourcetype--tomscimschemas)
  - [`TomScimStore` / `TomMemoryScimStore` / `TomSqlScimStore`](#tomscimstore--tommemoryscimstore--tomsqlscimstore)
  - [`TomScimFilter` / `TomScimPath`](#tomscimfilter--tomscimpath)
  - [`TomScimIdentityDirectory`](#tomscimidentitydirectory)
  - [`TomScimException`](#tomscimexception)
  - [`TomApiKeys` / `TomServiceAccount` / `TomApiKey`](#tomapikeys--tomserviceaccount--tomapikey)
  - [`TomApiKeyStore` / `TomMemoryApiKeyStore` / `TomSqlApiKeyStore`](#tomapikeystore--tommemoryapikeystore--tomsqlapikeystore)
  - [`TomSessionCookie` / `TomSameSite` / `TomSessionCookieException`](#tomsessioncookie--tomsamesite--tomsessioncookieexception)
- [Status and Limitations](#status-and-limitations)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomAuthenticationServer` | class | Orchestrates the login flow and issues JWTs; reflected (`@tomReflector`) |
| `TomAuthenticationService` | abstract class | The contract an app implements to verify a login; reflected (`@tomReflector`) |
| `TomAuthenticationData` | class | The data carried into one authentication attempt; reflected (`@tomReflector`) |
| `TomAuthenticationInfo` | class | A service's success result: principal + access-control definition |
| `TomDummyAuthenticationService` | class | Scaffolding-only default service (accepts any non-`GUEST` user) |
| `TomSignInOrganizationDirectory` | abstract interface class | The deployment's hook for the sign-in organization: a principal's organizations, and the principal signed in for one |
| `TomSignInOrganizations` · `TomSignInOrganization` · `TomOrganizationFallback` | class / class / enum | A principal's organizations, the default, whether a choice is offered, and what a non-member organization at sign-in does |
| `TomAuthenticationAdaptor` | class | The annotation that marks an adaptor and constrains it to guest/user flows; reflected (`@tomReflector`) |
| `Tom2FAAdaptor` | class | The annotation that marks a 2FA adaptor for a mechanism `type`; reflected (`@tomReflector`) |
| `Tom2FAService` | abstract class | The contract a second-factor mechanism implements: issue a challenge, verify a submission; reflected (`@tomReflector`) |
| `Tom2FARegistry` | class | Maps a mechanism `type` to its adaptor; scans `@Tom2FAAdaptor` classes on first use. Statics only |
| `Tom2FAPrerequisite` | abstract class | What an adaptor implements to say it cannot run here; the scan skips it and logs why |
| `Tom2FAContext` | class | What the adaptor is told about the login: the principal and its request context |
| `Tom2FAChallengeSpec` | class | What an adaptor returns from `issueChallenge` — hint, client blob, verification blob, attempts, validity |
| `Tom2FASubmission` | class | What an adaptor is handed on `verifySubmission` — the submitted factor plus its challenge |
| `TomTotp2FAService` | class | The shipped authenticator-app (RFC 6238 TOTP) mechanism, registered as `@Tom2FAAdaptor('totp')` |
| `TomTotpSecretResolver` | typedef | The fallback hook `TomTotp2FAService` reads when no `Tom2FAEnrolmentStore` is installed: a user in, their base32 secret or `null` out |
| `TomDeliveredCode2FAService` | abstract class | The shape every *delivered* code shares: generate, seal, send, recognise, and prove the destination by enrolment |
| `TomEmailCode2FAService` | class | A one-time code mailed through the Messaging module, registered as `@Tom2FAAdaptor('email')` |
| `TomSmsCode2FAService` | class | A one-time code texted through the Messaging module, registered as `@Tom2FAAdaptor('sms')` |
| `TomWebAuthn2FAService` | class | Passkeys: a credential made by an authenticator and verified by its signature, registered as `@Tom2FAAdaptor('webauthn')` |
| `TomWebAuthnVerifier` / `TomWebAuthnRegisteredCredential` / `TomWebAuthnVerifiedAssertion` | abstract final class / classes | The WebAuthn ceremony checks as pure functions, and what each yields |
| `TomWebAuthnSoftwareAuthenticator` | class | A passkey authenticator in software, for tests and bring-up **only** |
| `TomTotpStepStore` | abstract class | Records the TOTP time step each account last signed in with, so a code is single use |
| `TomMemoryTotpStepStore` | class | The default step store — a map in this process |
| `TomSqlTotpStepStore` | class | The step record in `tom_totp_step`, shared by every node |
| `totpStepTable` · `defaultTotpStepTable` | function / const String | The `tom_totp_step` declaration and its default name |
| `TomRecoveryCodes` | abstract final class | Makes, checks and spends a user's recovery codes: hashed, single use, regenerated as a set |
| `TomKeyRecoveryCodes` | abstract final class | The key-recovery one-time passwords of a holder of the tenant's key right: hashed, single use, revoked as a set |
| `TomOneTimeCodeSet` | class | A user's set of one-time codes stored as hashes in the enrolment store — the storage of both code sets |
| `TomSessions` | class | The server-side sessions: opens, renews, steps up, lists and ends them, on every node |
| `TomSessionRecord` | class | What the server knows of one sign-in: methods, times, client, device, acting-for, limits, end and cause |
| `TomSessionStore` · `TomMemorySessionStore` · `TomSqlSessionStore` | abstract interface class / class / class | Where session records live: in memory, or in `tom_session` |
| `TomSessionRow` · `TomSessionRowRepository` | class / class | A session as stored in `tom_session`, a tenant table, and its repository |
| `TomSessionSettings` · `TomSessionLimits` | class / class | The idle and absolute limits of ordinary, administrator and stay-signed-in sessions (`sessions` key) |
| `TomSessionKind` · `TomSessionEndCause` | enum / enum | What a session may do, and why it ended |
| `TomOpenedSession` · `TomRefreshedSession` | class / class | A session with the secrets that exist in plain text only now |
| `TomRefreshReuseGrace` | typedef | The successor a reused refresh token is forgiven with, within a reuse grace |
| `TomSessionEnded` · `TomLogoutTokenDelivery` | class / abstract interface class | An ended session with its application sessions, and where the end is handed on to the applications |
| `TomSessionClaims` · `TomAcr` · `TomAmr` | abstract final classes | The claims a session puts into its tokens, the context classes and the method references |
| `TomStepUp` · `TomStepUpRequiredException` | abstract final class / class | The step-up check of an operation and its typed demand, `authentication.step_up.required` |
| `TomSessionKinds` | abstract final class | The allow-list of operations of each restricted session kind |
| `TomSignInPolicy` · `TomSignInPolicies` · `TomSignInAttempt` · `TomSignInStage` | abstract interface class / abstract final class / class / enum | The sign-in decision point: the application's policies, how the framework asks them, what they are asked about and where |
| `TomIpLocations` · `TomMmdbIpLocations` · `TomIpLocation` · `TomMmdbReader` · `TomMmdbMetadata` · `TomIpLocationException` | abstract interface class / class / class / class / class / class | Where an IP address is — country and approximate place — from a local MaxMind DB file (DB-IP Lite or a replacement), reloaded when the file changes |
| `TomAnonymizingNetworks` · `TomAnonymizingNetworkList` · `TomAnonymizingNetworkSource` · `TomAnonymizingNetworkHit` · `TomAnonymizingNetworkKind` · `TomAddressSignals` | class / class / class / class / enum / class | Whether an address is on an anonymizing-network list (Tor exits, VPNs, proxies), the lists fetched by a cluster job or imported and held per node; an address's signals for a sign-in policy |
| `TomSignInDecision` · `TomSignInAllowed` · `TomSignInBlocked` · `TomSignInSecondFactorRequired` | sealed class / final class / final class / final class | The decision point's answer: allow (a remembered device), block, require a (phishing-resistant) second factor |
| `TomSignInCallouts` · `TomCalloutRequest` · `TomCalloutStage` | abstract interface class / class / enum | The sign-in and token-issuance callouts, what they are asked about and where |
| `TomCalloutAnswer` · `TomCalloutAllowed` · `TomCalloutDenied` | sealed class / final class / final class | A callout's answer: allow with claims, or deny |
| `TomSessionException` | class | A session failure: unknown, ended, a refresh token refused or reused |
| `TomKeyRecoverySignIn` · `TomKeyRecoveryCredential` | abstract final class / class | The hooks of a key-recovery sign-in (the key right, the lockout, the sign-in policies) and its credential |
| `Tom2FAEnrolmentLookup` | abstract class | What an enrolment store implements to find an enrolment by its id alone |
| `Tom2FALocatedEnrolment` | class | An enrolment together with the principal it belongs to |
| `TomPasskeySignIn` | abstract final class | Passkeys as a sign-in of their own: discoverable registration, request options without a username |
| `TomPasskeyCredential` | class | A passkey's answer as the credential of a login |
| `TomPasskeyChallengeStore` | abstract class | The passkey sign-in challenges issued and not yet spent |
| `TomMemoryPasskeyChallengeStore` | class | The default passkey challenge store — a map in this process |
| `TomSqlPasskeyChallengeStore` | class | The passkey challenges in `tom_key_challenge` (kind `passkey`), shared by every node |
| `TomSqlAuthenticationStores` | abstract final class | Installs the shared TOTP step, attempt, send-limit, passkey challenge, device-key challenge and workload replay stores over one data source |
| `TomPasskeyAuthenticationService` | class | Signs in with a passkey without a username; hands every other credential to its delegate |
| `TomKeyChallengeAuthentication` | abstract final class | Issues device-key challenges (`beginChallenge`, `messageOf`) and verifies the answers (`verify`). Statics only |
| `TomKeyChallengeAuthenticationService` | class | Signs a device in by its own key; hands every other credential to its delegate |
| `TomKeyChallengeCredential` · `TomKeyChallenge` | class / class | A device's answer to a challenge, and an issued challenge |
| `TomDeviceKeyDirectory` · `TomDeviceKey` · `TomMemoryDeviceKeyDirectory` | abstract class / class / class | Which device keys exist — implemented by the application — one key, and a directory over a map |
| `TomKeyChallengeStore` · `TomMemoryKeyChallengeStore` · `TomSqlKeyChallengeStore` | abstract class / class / class | The challenges issued and the nonces of signed requests seen: in this process, or in `tom_key_challenge` |
| `keyChallengeTable` · `defaultKeyChallengeTable` | function / const String | The `tom_key_challenge` declaration and its default name |
| `TomKeySignedRequests` | class | Requests signed with a device key, for clients without a session; off until installed |
| `TomRequestAuthenticator` · `TomRequestAuthenticators` | abstract class / abstract final class | An application's own credentials, resolved before the handler; installed in order |
| `TomRequestBody` | final class | A request's body, read once on demand and handed on to the handler |
| `TomRequestAuthentication` · `TomRequestAuthenticated` · `TomRequestAuthenticationRefused` | sealed class / final class / final class | What an authenticator answers: a principal, or a refusal with status and body |
| `TomWorkloadIdentityAuthentication` | class | Admits workloads by their verified cloud identity through a policy; caches results; a request authenticator for `Authorization: Workload` |
| `TomWorkloadIdentityAuthenticationService` | class | Signs a workload in by its cloud identity; hands every other credential to its delegate |
| `TomWorkloadIdentityCredential` | class | A workload's proof: its platform and the proof text |
| `TomWorkloadIdentityPolicy` · `TomWorkloadIdentityRules` · `TomWorkloadIdentityRule` | abstract class / class / class | Which identities are admitted, as which principal, in which tenant |
| `TomWorkloadAdmission` · `TomWorkloadAdmitted` | class / class | What an identity is admitted as, and the identity with its admission |
| `TomSqlWorkloadReplayGuard` | class | The single-use workload proofs already accepted, in `tom_workload_proof`, shared by every node |
| `TomWorkloadReplayGuards` | abstract final class | `resolve()`: the installed `TomWorkloadReplayGuard`, else one per process (`shared`) |
| `workloadProofTable` · `defaultWorkloadProofTable` | function / const String | The `tom_workload_proof` declaration and its default name |
| `TomPasswordPepperConfiguration` | abstract final class | Installs the password pepper keys from the configuration (`passwordPeppers`, `passwordPepperVersion`) |
| `Tom2FAPolicy` | abstract class | Decides per login whether a second factor is owed and which mechanisms may answer for it |
| `Tom2FARequirement` | enum | `disabled` / `optional` / `required` — what a policy concluded |
| `Tom2FADecision` | class | One policy answer: the requirement, the permitted mechanisms, and any grace logins |
| `TomPrincipalFlag2FAPolicy` | class | The default policy, `const`-constructible: reads `requires2FA` / `twoFactorType` off the principal |
| `TomRole2FAPolicy` | class | A requirement per role; the strictest matched role wins |
| `Tom2FAGraceAccounting` | abstract class | Implemented *by a policy* that wants to be told when a grace login is spent |
| `Tom2FAGraceStore` | abstract class | Where the grace a principal has already spent is remembered, so a budget counts down |
| `TomMemory2FAGraceStore` | class | The default grace store — a map in this process |
| `Tom2FAEnrolmentStore` | abstract class | Where a principal's set-up factors live. **No default** — see [Enrolment](#enrolment) |
| `TomServerSession` | class | What a self-login produced: the deployment's principal and when its tokens expire |
| `Tom2FAAttemptStore` | abstract class | Records that an interim token has been answered, so a replay cannot mint a fresh allowance. `Tom2FAMemoryAttemptStore` is the per-process default |
| `Tom2FAAttempt` | class | One presentation of an interim token: its fingerprint, whose it is, the mechanism, and when the challenge lapses |
| `Tom2FAMemoryAttemptStore` | class | The default attempt store — a map in this process, pruned as it is written |
| `TomSqlTwoFactorAttemptStore` | class | The answered interim tokens in `tom_two_factor_attempt`, shared by every node |
| `twoFactorAttemptTable` · `defaultTwoFactorAttemptTable` | function / const String | The `tom_two_factor_attempt` declaration and its default name |
| `Tom2FASendLimiter` | abstract class | Paces the codes a delivered second factor sends to one address — each later code waits twice as long, up to 30 days; a correct code ends the run. `Tom2FAMemorySendLimiter` is the per-process default |
| `Tom2FASend` | class | One request to send a code: channel, address, and the pace the service asks for |
| `Tom2FAMemorySendLimiter` | class | The default send limiter — a map in this process, pruned as it is written |
| `TomSqlTwoFactorSendLimiter` · `TomTwoFactorSendRow` | class / class | The runs of sent codes in `tom_two_factor_send`, shared by every node; the row as the data source maps it |
| `twoFactorSendTable` · `defaultTwoFactorSendTable` | function / const String | The `tom_two_factor_send` declaration and its default name |
| `tom2FATokenFingerprint` | function | The SHA-256 an attempt store keys on, so the log holds a digest rather than a usable token |
| `TomPendingSignIn` · `TomPendingStep` | class / enum | A local sign-in's state while a second factor is answered or enrolled: the challenge with its verification data and attempts, a step-up's session, the pending enrolment with its offer, what the sign-in decided; its step, `challenge` or `enrolment` |
| `TomPendingSignInStore` | abstract interface class | Where the pending sign-ins live: insert, read, a compare-and-swap update, take once, purge. `TomMemoryPendingSignInStore.shared` is the per-process default |
| `TomMemoryPendingSignInStore` | class | The default store — a map in this process, swept as it is written |
| `TomSqlPendingSignInStore` · `TomPendingSignInRow` | class / class | The pending sign-ins in `tom_pending_sign_in`, shared by every node; the row as the data source maps it |
| `pendingSignInTable` · `pendingSignInTableDdl` · `defaultPendingSignInTable` | function / function / const String | The `tom_pending_sign_in` declaration, its DDL and its default name |
| `TomPendingSignIns` | abstract final class | The token claim naming the record (`idClaim`), the enrolment window, the sweep age, and record ids |
| `TomSourceSecondFactors` | abstract interface class | The hook answering the second factors an imported user's source required; a non-empty answer makes an enrolment required inside the pending sign-in |
| `TomMemory2FAEnrolmentStore` | class | In-memory store, for tests and single-process development |
| `TomPersistent2FAEnrolmentStore` | class | Store over `TomUserTwoFactorEnrolment`, secrets encrypted at rest |
| `TomUserTwoFactorEnrolment` | class | One persisted enrolment row; the entity behind `@TomDbTable('tom_user_two_factor_enrolment')`, its `principalId` declared the data subject and its `hint` personal for the privacy module; read from the primary, never a read replica (`@TomPrimaryReads`) |
| `TomUserTwoFactorEnrolmentRepository` | class | The repository over that table |
| `Tom2FAEnrolment` | class | One set-up factor: type, id, hint, primary flag, and the mechanism's secret data |
| `Tom2FAEnrolmentSupport` | abstract class | What an adaptor adds to become *enrollable*: begin an offer, confirm it |
| `Tom2FAEnrolmentOffer` | class | What `beginEnrolment` returns — client blob, server blob, attempts, validity |
| `Tom2FAEnrolmentState` | class | The server's view of a pending enrolment, carried in the interim token |
| `Tom2FAException` | class | A mis-wired 2FA deployment; never client-facing |
| `TomServerSelfLogin` | class | Logs the deployment in as itself and installs its principal. Statics only |
| `TomServiceCredential` | class | The deployment's own credential and where to present it |
| `TomServiceLoginTransport` | abstract class | The one JSON POST behind the self-login, so it is swappable and testable |
| `TomHttpServiceLoginTransport` | class | The default transport, over `TomServerChannel` without bearer auth |
| `TomServiceLoginResponse` | class | A raw status + body from that transport |
| `TomServerSelfLoginException` | class | A *configured* deployment that could not log itself in; never client-facing |
| `TomOAuthAuthenticationService` | class | A `TomAuthenticationService` that authenticates an authorization code |
| `TomOAuthCredential` | class | The code + state pair carried in `TomAuthenticationData.key` |
| `TomExternalIdentityDirectory` | abstract class | What the deployment supplies: local account lookup and first-login provisioning |
| `TomOAuthProviderConfig` | class | One provider, as data: endpoints (or `discovery: true`), client credentials, claim names, provisioning, role mapping |
| `TomOAuthProviders` | class | The configured provider set, read from `oauth.providers`; `load` reads each discovery document |
| `TomOAuthProvisioning` | enum | What a first external login with no local account does: `refuse`, `linkExisting` or `autoProvision` (the default) |
| `TomOAuthFlow` | class | The authorization-code + PKCE handshake with an OpenID Connect nonce, and the dispatch to `TomSamlFlow` for a SAML provider id |
| `TomOAuthPkce` | class | A verifier / `S256` challenge pair |
| `TomOAuthAuthorizationState` | class | One pending authorization: state handle, verifier, and the login context it started in |
| `TomOAuthExchange` | class | A completed code exchange: which provider it was against, who that provider says this is, and which pending flow it completes |
| `TomOAuthStateStore` | abstract class | Where pending authorizations live; `TomOAuthMemoryStateStore` is the default |
| `TomOAuthMemoryStateStore` | class | The default in-process store, with expiry enforced on read and a sweep on each write, so no library timer has to be shut down |
| `TomSqlOAuthStateStore` | class | A state store over `tom_oauth_state`, so every node of a cluster sees the same pending authorizations |
| `TomOAuthStateRow` | class | One `tom_oauth_state` row, as the store reads it back; reflected (`@tomReflector`) |
| `oauthStateTable` | function | The `tom_oauth_state` declaration, from which its DDL, its statements and the convergence guard's schema model all derive |
| `oauthStateTableDdl` | function | The `CREATE TABLE` text of that declaration, for a deployment that applies schema by hand |
| `TomOAuthStateStoreType` | enum | `memory` (the default) or `sql` — which store a deployment selected |
| `TomOAuthStateStoreSettings` | class | The `oauth.stateStore` block as data, and `createStore()` for what it names |
| `TomOAuthTokenTransport` | abstract class | The provider HTTP calls, so a test can stub the provider |
| `TomHttpOAuthTokenTransport` | class | The live transport, over `package:http` |
| `TomOAuthIdTokenVerifier` | class | Verifies an `id_token`'s signature (RS256 / ES256) against the provider's key set before a claim is read; the key sets cached per transport |
| `TomClientCredentialsGrant` | class | The server's own access token for a service it calls as itself (RFC 6749 § 4.4), cached until shortly before it expires |
| `TomExternalIdentity` | class | What the provider asserted: issuer, subject, username, display name, raw claims, groups, the roles its mapping grants, and how it authenticated the user (`authenticationMethods`: `amr`, SAML authentication context) |
| `TomUpstreamSecondFactors` · `TomStaticUpstreamSecondFactors` | abstract interface class / class | Whether a second factor proven at an identity source counts here — the installation's setting per source, a bean; the reference counts the sources it names |
| `TomUpstreamAuthentication` | abstract final class | Which upstream `amr` values and SAML authentication contexts prove a second factor |
| `TomExternalIdentityStore` | abstract class | The linking table: (issuer, subject) → local account |
| `TomMemoryExternalIdentityStore` | class | Links in a map, for tests and bring-up **only** — links that vanish on restart cost a user their account |
| `TomPersistentExternalIdentityStore` | class | The store over `tom_external_identity` |
| `TomExternalIdentityLink` | class | One persisted link row; reflected (`@tomReflector`); read from the primary, never a read replica (`@TomPrimaryReads`) |
| `TomExternalIdentityLinkRepository` | class | The repository over that table |
| `TomOAuthTokenGrant` | class | One token grant as a provider issued it, with `expires_in` already resolved against a clock so nothing downstream needs to know when the response arrived |
| `TomOAuthTokenStore` | abstract class | Where grants live — separate from the link store, so holding credentials and holding links are two choices rather than one |
| `TomMemoryOAuthTokenStore` | class | Grants in a map, for tests and bring-up; a grant lost on restart costs one re-consent |
| `TomPersistentOAuthTokenStore` | class | The store over `tom_external_identity_token`, grant JSON encrypted at rest under its own optional cipher |
| `TomExternalIdentityToken` | class | One persisted grant row; the encrypted `tokenData` is the source of truth and the plain columns beside it are the operator projection; read from the primary, never a read replica (`@TomPrimaryReads`) |
| `TomExternalIdentityTokenRepository` | class | The repository over that table |
| `TomOAuthServer` | class | The three `/oauth/*` endpoints, exposed via `@TomApiImplementation` |
| `TomOAuthException` | class | A mis-configured provider set or a refused handshake |
| `TomExternalProvider` | abstract interface class | What every external identity provider has in common, whatever its protocol: id, issuer, provisioning, role mapping, clock skew |
| `TomExternalRoleMapping` | class | How a provider's group claim becomes Tom roles: `groupsClaim`, `roleMapping`, `defaultRoles` |
| `TomExternalTenancyMapping` | class | Which claims name the tenant and the sign-in organization: `tenantClaim`, `organizationClaim`, `organizationParameter` |
| `applyExternalRoles` | function | Adds the mapped roles to a principal for this session, beside the account's own |
| `TomSamlProviderConfig` | class | One SAML 2.0 identity provider and this server's side of the trust |
| `TomSamlProviders` | class | The configured SAML providers, read from `saml.providers`; `load` fetches their metadata |
| `TomTenantProviderSets` | class | Provider sets keyed by tenant — `TomOAuthProviders.tenants` and `TomSamlProviders.tenants`; a tenant with a set of its own sees only its providers |
| `TomSamlIdpMetadata` | class | What an identity provider's metadata says: entity id, single sign-on address, signing certificates |
| `TomSamlCertificates` | abstract final class | Reads the certificates and keys a SAML configuration names |
| `TomSamlNames` | abstract final class | SAML 2.0 namespace and binding identifiers |
| `TomSamlFlow` | class | SAML 2.0 Web Browser SSO: the request out, the response in, the handoff to the application |
| `TomSamlResponseValidator` | class | Verifies a SAML response for one provider and answers the identity it asserts |
| `TomXmlSignatureVerifier` | class | Verifies an enveloped XML signature against the configured keys, in the profile identity providers use |
| `TomExclusiveCanonicalizer` | abstract final class | Exclusive XML Canonicalization 1.0, without comments |
| `TomXmlDsig` | abstract final class | XML Signature namespace and algorithm identifiers |
| `TomSamlXml` | abstract final class | The one hardened parse of every SAML message this server reads |
| `TomSamlMessageKind` | enum | A SAML request or response: its form field and the keys its parse refuses with |
| `TomSamlRedirectBinding` | abstract final class | The HTTP-Redirect binding: encoding a message into a signed query, reading it, and verifying the query signature |
| `TomSamlService` | abstract class | `POST /saml/acs` and `GET /saml/metadata/<providerId>`; reflected (`@tomReflector`) |
| `TomSamlServer` | class | The default SAML endpoint component; reflected (`@tomReflector`) |
| `TomSamlException` | class | A SAML message, configuration value or signature that cannot be used |
| `installJwtSigning` | function | Installs the configured JWT key material at boot, and refuses the development keys generated for this machine outside development |
| `verifyBearerToken` | function | Checks an inbound bearer token's algorithm, key id, signature, issuer and audience against the installed signing, returning it decoded or `null` |
| `selfTestJwtSigning` | function | Signs a probe token with the installed signing key and verifies it at start; a failure stops the start (`TomSigningSelfTestException`) |
| `TomSigningKeyException` | class | Raised by that refusal; names the unset fields and the environment variables that would fill them |
| `TomSigningSelfTestException` | class | Raised at start when the installed signing key cannot sign a probe token that verifies (`selfTestJwtSigning`); stops the start |
| `TomJwtSigning` | class | How this process signs and verifies tokens: algorithm, keys, signing key id, issuer, audience; `current` is the installed one |
| `TomJwtAlgorithm` | enum | `rs256` (the default), `es256`, `hs256` |
| `TomJwtKey` | class | One key a token can be verified with, under its `kid` — the RFC 7638 thumbprint of its public JWK |
| `TomJwtSigningKey` | class | A private key tokens are signed with, and the public key it publishes |
| `TomTenantKeys` | class | A tenant's own keys: `setTenantKey`, `generateTenantKey`, `rotateTenantKey`, `checkTenantKey`, `signingKey`, `verificationKey(s)` |
| `TomTenantSigningKey` · `TomTenantSigningKeyRepository` | class | One tenant key as stored in `tom_tenant_signing_key`, a tenant table; its private half `@TomEncrypted` |
| `TomTenantKeyMaterial` | class | A key's private material: generated (RS256, ES256, EdDSA), imported from a PEM, read from its stored JSON |
| `TomTenantKeyInfo` · `TomTenantKeyCheck` | class | A key's public description; what `checkTenantKey` finds |
| `TomTenantKeyPurpose` · `TomTenantKeyState` | enum | What a key is for (token signing, SAML signing, SAML service provider, encryption); next, active or retired |
| `TomTenantKeyException` | class | A tenant key refused; `tenant_keys.*` |
| `TomTenantKeyEncryption` | class | A tenant's own key-encryption key ("bring your own key"): its data key wrapped by the tenant's key, cached and renewed, checked, re-wrapped |
| `TomTenantKekReference` · `TomTenantKekRecord` · `TomTenantKekCheck` · `TomTenantKekUnavailable` | class | Where a tenant's key is (no credential); what is recorded; what a check finds; a revoked or unreachable key reported |
| `TomTenantKekStatus` | enum | `notEnabled`, `available`, `revoked`, `unreachable` |
| `TomTenantKekReturn` | enum | What `tryReturn` did: `notTemporary`, `ownKeyFailing`, `waiting`, `returned` |
| `TomTenantEmergencyKey` | class | What `TomTenantKeys.useTemporaryKey` did: the emergency key's fingerprint and the new keys |
| `TomTenantKekMaterial` · `TomTenantKekMaterialKind` | class / enum | A tenant's key material — the emergency temporary key, an HSM's credential — in memory |
| `TomTenantKekMaterialStore` | abstract interface class | Where the key material is kept |
| `TomMemoryTenantKekMaterialStore` · `TomSqlTenantKekMaterialStore` · `TomTenantKekMaterialRow` · `TomTenantKekMaterialRowRepository` | class | The key material in memory, or in `tom_tenant_key_material`, a tenant table with an encrypted column |
| `TomTenantKekStore` | abstract interface class | Where the records are kept |
| `TomMemoryTenantKekStore` · `TomSqlTenantKekStore` · `TomTenantKekRow` · `TomTenantKekRowRepository` | class | The records in memory, or in `tom_tenant_key_encryption_key`, a tenant table |
| `TomTenantKekException` | class | A tenant key-encryption key refused; `tenant_kek.*` |
| `TomCompromisedKeys` | abstract interface class | The platform's list of compromised key ids, refused whichever tenant holds the key |
| `TomMemoryCompromisedKeys` · `TomSqlCompromisedKeys` · `TomCompromisedKeyRow` | class | The list in memory, or in a system table every node reads, and one of its rows |
| `compromisedKeyTable` · `compromisedKeyTableDdl` | function | The list's table, declared once as a framework-owned system table, and its DDL |
| `defaultCompromisedKeyTable` | const String | The table's default name, `tom_compromised_key` |
| `TomJwtKeyException` | class | A key or signing setting that cannot be used: an unknown algorithm, an unreadable key file, or a verify-only server asked to issue |
| `readPemFile` | function | Reads a configured key file, naming it in the error a missing file raises |
| `TomJwksService` | abstract class | The `GET /.well-known/jwks.json` endpoint; reflected (`@tomReflector`) |
| `TomJwksServer` | class | The default JSON Web Key Set component, publishing `TomJwtSigning.current`'s keys; reflected (`@tomReflector`) |
| `TomTenantIssuers` | class | Token issuers per tenant over `TomTenantKeys`: issuer and audience per tenant, minting with its key, verifying by its issuer, its key set, rotation without a restart |
| `TomTenantTokenSigning` | class | How one tenant signs: issuer, audience and the signing configuration of its active key |
| `TomTenantJwksService` | abstract class | The `GET /t/<segment>/.well-known/jwks.json` endpoint; reflected (`@tomReflector`) |
| `TomTenantJwksServer` | class | The default per-tenant key set component, publishing a tenant's next, active and retired keys; reflected (`@tomReflector`) |
| `TomSessionSigningKeys` · `TomSessionSigningKey` | class | Signing keys made for one session alone, verified in this process and published in no key set |
| `TomSamlTenantKeys` · `TomSamlKeyPair` | class | A tenant's SAML identity-provider signing key and service-provider key in its tenant key store, with their certificates and the overlapping roll-over |
| `TomSelfSignedCertificate` | abstract final class | A self-signed X.509 certificate derived from an RSA key, the same for the same key |
| `TomXmlEncryption` | abstract final class | XML Encryption of SAML assertions: decrypts an `EncryptedAssertion` with the service-provider keys, encrypts one to a certificate |
| `TomSamlIdentityProvider` | class | The SAML 2.0 identity provider as a protocol feature: each tenant issuer's signed metadata at `/t/<segment>/saml/metadata`, over its hooks |
| `TomSamlIdentityProviderMetadata` | abstract final class | The identity-provider metadata of one issuer, both bindings of both services, before its signature |
| `TomSamlNameIdFormat` | enum | The NameID formats issued: persistent (the default), transient, emailAddress, unspecified |
| `TomSamlEndpoint` | class | A binding at a location: an assertion consumer service or a single logout service |
| `TomSamlServiceProvider` | class | A service provider registered with a tenant's identity provider, a client of an application |
| `TomSamlServiceProviderRegistry` | abstract interface class | The service providers registered with each tenant's identity provider |
| `TomMemorySamlServiceProviderRegistry` | class | The reference registry, in memory per tenant |
| `TomSamlIdentityProviderSwitch` | abstract interface class | Whether a tenant's identity provider answers at all; the emergency switch turns it off |
| `TomStaticSamlIdentityProviderSwitch` | class | The reference switch: on unless disabled per tenant or for all |
| `TomSamlIdentityProviderSettings` | abstract interface class | A tenant's settings: signed requests, the assertion lifetime |
| `TomStaticSamlIdentityProviderSettings` | class | The reference settings, the same for every tenant unless named |
| `TomSamlSigningCredential` | class | One signing key of a tenant's identity provider with its certificate |
| `TomSamlIdentityProviderKeys` | abstract interface class | The signing keys each tenant's metadata publishes |
| `TomTenantSamlIdentityProviderKeys` | class | The reference keys: the tenant's identity-provider keys in its tenant key store |
| `TomStaticSamlIdentityProviderKeys` | class | Fixed keys per tenant, for tests and samples |
| `TomSamlEvent` | class | One SAML event: a sign-on, a refusal with its reason, a logout |
| `TomSamlAuditSink` | abstract interface class | Where the identity provider's events go |
| `TomAuditTrailSamlAuditSink` | class | The reference sink: the audit trail |
| `TomMemorySamlAuditSink` | class | A sink in memory, for tests |
| `TomSamlOperations` | abstract final class | The operation names the identity provider's endpoints count as |
| `TomSamlRateLimitClasses` | abstract interface class | The rate-limit class of each endpoint |
| `TomDefaultSamlRateLimitClasses` | class | The reference classes: sign-on and logout in `authentication` |
| `TomSamlAuthenticationRequest` | class | What a sign-on asks of the user's sign-in |
| `TomSamlUserAuthentication` | abstract interface class | Signs the user in for a sign-on and says whether they may reach the application |
| `TomFixedSamlUserAuthentication` | class | The reference signing everyone in as one user |
| `TomCallbackSamlUserAuthentication` | class | The reference answering through the application's sign-in and access check |
| `TomSamlSignIn` | typedef | The application's sign-in for a sign-on |
| `TomSamlAccessCheck` | typedef | The application's access check for a sign-on |
| `TomSamlSubjectClaims` | class | A user's verified e-mail and claims, mapped to the attributes a provider names |
| `TomSamlClaimsProvider` | abstract interface class | The claims an assertion is built from |
| `TomMapSamlClaimsProvider` | class | The reference claims provider, from a map |
| `TomSamlParticipant` | class | One sign-on to a provider within a session |
| `TomSamlParticipants` | abstract interface class | The sign-ons each session holds |
| `TomMemorySamlParticipants` | class | The reference sign-ons, in memory |
| `TomSamlSingleSignOn` | class | The identity provider's single sign-on service: SP-initiated by either binding, IdP-initiated, answered by the HTTP-POST binding |
| `TomSamlSignOnResponse` | abstract final class | The `Response` documents of a sign-on: one assertion, or a status |
| `TomSamlStatus` | abstract final class | The SAML 2.0 status codes |
| `TomSamlStatusRefusal` | class | A sign-on refused with a SAML status posted to the provider |
| `TomSamlAuthnContext` | abstract final class | The authentication context class of a sign-in, from its `acr` and `amr` |
| `TomSamlNameIds` | abstract final class | The persistent, transient and random ids the identity provider issues |
| `TomSamlSignOnRefusal` | class | A sign-on refused with the error page: its key and message |
| `TomSamlErrorPages` | abstract interface class | The pages a refused sign-on is answered with |
| `TomPlainTextSamlErrorPages` | class | The reference error pages: a plain-text `400` naming the key |
| `TomSamlNameIdSecrets` | abstract interface class | The secret a tenant's persistent NameIDs are derived under |
| `TomDerivedSamlNameIdSecrets` | class | The reference secrets, derived per tenant from one installation secret |
| `TomSamlSingleLogout` | class | The identity provider's single logout service: SP- and IdP-initiated, front-channel, both bindings |
| `TomSamlLogoutMessages` | abstract final class | The `LogoutRequest` and `LogoutResponse` documents of single logout |
| `TomSamlCurrentSession` | typedef | The application's lookup of a browser's session |
| `tomSamlPartialLogout` | const String | SAML 2.0's `PartialLogout` second-level status code |
| `TomJwe` | abstract final class | JSON Web Encryption, `RSA-OAEP-256` and `A256GCM`, compact |
| `TomJweException` | class | A JWE that cannot be made or opened; `jwe.*` |
| `TomApplicationEncryptionKeys` | abstract interface class | The applications' registered encryption keys; an application with one has its authorization token encrypted to it |
| `TomApplicationEncryptionKey` · `TomMemoryApplicationEncryptionKeys` · `TomSqlApplicationEncryptionKeys` · `TomApplicationEncryptionKeyRow` | class | One application's key, the keys in memory or in a system table, and one of its rows |
| `applicationEncryptionKeyTable` · `applicationEncryptionKeyTableDdl` | function | The keys' table, declared once as a framework-owned system table, and its DDL |
| `defaultApplicationEncryptionKeyTable` | const String | The table's default name, `tom_application_encryption_key` |
| `TomServerIdentity` | final class | The server's identity key that clients pin: made, wrapped or supplied; the proof, sealed values, rotation, the `serverIdentity` configuration |
| `TomServerIdentityKeyException` | final class | The identity key could not be made, read, kept or used (extends `TomServerException`) |
| `TomServerIdentityService` | abstract class | `GET` / `POST /server-identity`; reflected (`@tomReflector`) |
| `TomServerIdentityServer` | class | The default identity endpoint component, answering from `TomServerIdentity.current`; reflected (`@tomReflector`) |
| `tomServerOwnerOnly` | function | Makes a file its owner's alone (libc `chmod 600`) |
| `TomScimSchemas` | abstract final class | The SCIM schema and message URNs the service uses — core `User` and `Group`, the enterprise extension, list response, PATCH, error and the discovery schemas |
| `TomScimResourceType` | enum | `user` and `group`: resource name, endpoint, core schema and name attribute (`userName` / `displayName`) |
| `TomScimException` | class | A SCIM request that cannot be served, with the HTTP status and SCIM `scimType` it is answered with |
| `TomScimResource` | class | One stored user or group: its id, the client-managed JSON document, its lifecycle instants and change counter |
| `TomScimStore` | abstract interface class | Where provisioned resources are kept: create, read, find by name, list, replace, delete |
| `TomScimQueryStore` | abstract interface class | A store that answers queries itself — the hooks of a domain user store: `query` (the parsed filter and the page), `groupsOf`, `findMatches` |
| `TomScimQuery` · `TomScimPage` | class / class | The filter and page handed to a `TomScimQueryStore`, and the page it answers with its total |
| `TomMemoryScimStore` | class | A store in one process's memory — a single node, a test, or a deployment that mirrors resources into its own table |
| `TomSqlScimStore` | class | A store over the `tom_scim_resource` table, shared by every node |
| `TomScimResourceRow` | class | One `tom_scim_resource` row, as the store reads it back; reflected (`@tomReflector`) |
| `scimResourceTable` | function | The `tom_scim_resource` declaration, from which its DDL, its statements and the convergence guard's schema model all derive |
| `scimResourceTableDdl` | function | The `CREATE TABLE` text of that declaration, for a deployment that applies schema by hand |
| `TomScimPath` | class | A PATCH attribute path: optional schema URN, attribute, optional value filter, optional sub-attribute |
| `TomScimFilter` | sealed class | A parsed SCIM filter expression, evaluated against a resource's JSON representation |
| `TomScimAnd` / `TomScimOr` / `TomScimNot` | classes | The logical filter operators |
| `TomScimValuePath` | class | `attr[filter]` — some element of a multi-valued attribute matches |
| `TomScimComparison` | class | `attr op value`, or `attr pr` |
| `scimValues` | function | The values at an attribute path in a JSON document, multi-valued attributes flattened |
| `scimLookup` | function | A JSON value by attribute name, matched case-insensitively |
| `scimKeyOf` | function | The key of a JSON object that equals an attribute name case-insensitively |
| `TomScimService` | class | The SCIM service provider over a `TomScimStore`, independent of HTTP — and the revocations a deprovisioning change makes, the `If-Match` check, account matching and the audit hook |
| `TomScimUserDeletion` | enum | What a DELETE of a user does: `delete`, or `freeze` (`active: false`) |
| `TomScimContext` | class | The context a store write runs in: the actor and the origin |
| `TomScimAuditEvent` | class | One change, for the `TomScimService.audit` hook, with its actor |
| `TomScimProvisioning` | class | The installed SCIM service and the authenticators that may call it, read from `scim` |
| `TomScimAuthenticator` | abstract interface class | Admits a SCIM client by its `Authorization` header |
| `TomScimSecretAuthenticator` · `TomScimServiceAccountAuthenticator` | class / class | A static secret of the deployment or the tenant; a service account's OAuth access token holding the provisioning right |
| `TomScimActor` | class | The caller a SCIM request runs as, in the zone (`TomScimActor.current`) |
| `tomScimBearerOf` | function | The bearer token of an `Authorization` header, or `null` |
| `TomIdentityExport` | class | The identity export into Tom UAM's JSON import format, one file per tenant |
| `TomIdentityExportAccounts` | abstract interface class | The application's hook: its accounts, page by page |
| `TomExportedAccount` · `TomExportedRole` · `TomExportedAccountPage` | classes | One account with its roles, and a page of them |
| `TomIdentityExportSource` · `TomSqlIdentityExportSource` · `TomMemoryIdentityExportSource` | abstract interface class / class / class | tom_core's own tables the export reads — directly, or from rows given |
| `TomIdentityExportManifest` · `TomIdentityExportResult` | classes | The manifest role names are checked against; one tenant's file and summary |
| `TomIdentityExportException` | class | A refusal of the export: a manifest without roles, an unregistered enrolment data source; never reaches a client |
| `identityExportSchemaJson` | const | The JSON Schema of the file |
| `TomAuthorizationServer` | class | The OAuth 2.0 / OpenID Connect authorization server as a protocol feature: each tenant's issuer, its discovery document, client authentication |
| `TomOidcIssuer` · `TomOidcIssuerResolver` · `TomTenantOidcIssuerResolver` | class / abstract interface class / class | An issuer of the authorization server, and which issuer a `/t/<segment>` path names |
| `TomOidcClient` · `TomOidcClientAuthMethod` · `TomOidcGrantTypes` · `TomOidcClientRegistry` · `TomMemoryOidcClientRegistry` | class / enum / abstract final class / abstract interface class / class | A registered client, how it authenticates, the grant types, and the registry |
| `TomOidcUserAuthentication` · `TomOidcAuthenticationRequest` · `TomOidcAuthenticatedUser` · `TomOidcInteraction` · `TomOidcSignedIn` · `TomOidcInteractionRequired` · `TomOidcInteractionRefused` · `TomFixedOidcUserAuthentication` · `TomCallbackOidcUserAuthentication` | abstract interface class / class / class / sealed class / final class / final class / final class / class / class | Signing the user in or up for an authorization request |
| `TomOidcConsentStore` · `TomMemoryOidcConsentStore` · `TomOidcConsents` | abstract interface class / class / extension | The users' consents per client, each with its time, and the tenant's consent period; `granted`, the scopes still inside it |
| `TomOidcClaimsProvider` · `TomOidcClaimsRequest` · `TomMapOidcClaimsProvider` | abstract interface class / classes | The claims of the ID token, the access token and userinfo |
| `TomOidcScopePolicy` · `TomDefaultOidcScopePolicy` | abstract interface class / class | The scopes a client is granted and the audience of its tokens |
| `TomOidcGrantPolicy` · `TomOidcTokenExchange` · `TomDefaultOidcGrantPolicy` | abstract interface class / classes | The grants a client may use, refresh tokens, token exchange |
| `TomOidcAuditSink` · `TomOidcEvent` · `TomAuditTrailOidcAuditSink` · `TomMemoryOidcAuditSink` | abstract interface class / classes | Where the protocol events go |
| `TomOidcRateLimitClasses` · `TomOidcOperations` · `TomDefaultOidcRateLimitClasses` | abstract interface class / abstract final class / class | The rate-limit class of each endpoint |
| `TomOidcSignIn` · `TomOidcExchangeDecision` | typedef / typedef | The application's sign-in callback; the decision on a token exchange |
| `TomOidcError` | class | An OAuth 2.0 error response |
| `TomOidcAuthorizationEndpoint` | class | The authorization endpoint: the code flow with PKCE, sign-in, consent, the code kept once |
| `TomOidcTokenEndpoint` | class | The token endpoint: the authorization code, refresh token, client credentials and token exchange grants |
| `TomOidcUserinfoEndpoint` · `TomOidcIntrospectionEndpoint` · `TomOidcRevocationEndpoint` | class / class / class | Userinfo, token introspection (RFC 7662) and token revocation (RFC 7009) |
| `TomOidcLogoutEndpoint` · `TomOidcLogoutRequest` · `TomOidcLogoutPages` · `TomDefaultOidcLogoutPages` | class / class / abstract interface class / class | RP-initiated logout, and its confirmation and signed-out pages |
| `tomOidcAccessTokenType` · `tomOidcJwtTokenType` | const String / const String | The token types of a token exchange |
| `TomOidcConsentPrompt` · `TomOidcConsentRequest` · `TomOidcConsentAnswer` · `TomOidcConsentGiven` · `TomOidcConsentInteraction` · `TomOidcConsentDenied` · `TomAutoOidcConsentPrompt` · `TomCallbackOidcConsentPrompt` | abstract interface class / class / sealed class / final class / final class / final class / class / class | Asking the user's consent to the scopes the store lacks |
| `TomOidcAskConsent` | typedef | The application's consent page, as `TomCallbackOidcConsentPrompt` calls it |
| `TomProtocolStateStore` · `TomMemoryProtocolStateStore` · `TomSqlProtocolStateStore` · `TomProtocolStateKind` · `TomProtocolStateException` | abstract interface class / class / class / enum / class | The one-time protocol state: codes, pushed-request URIs and once-ids, taken once across nodes, per tenant, left out of backups |
| `protocolStateTable` · `protocolStateKeyHash` | function / function | The `tom_protocol_state` tenant table's declaration; the SHA-256 a key is stored as |
| `defaultProtocolStateTable` | const String | `tom_protocol_state` |
| `TomUamGuestAuthenticationService` | class | The guest service whose rights Tom UAM keeps: the guest preset's rights, cached by the `rights` epoch, none on failure |
| `TomGuestRightsAuthority` · `TomHttpGuestRightsAuthority` · `TomGuestRightsConnection` | abstract interface class / class / class | Where the guest principal's rights come from: the port, Tom UAM's `effectiveRights` (`guest: true`), and a tenant's connection |
| `TomGuestRight` · `TomGuestRightsException` | class / class | One right of the guest; an authority that could not answer |
| `TomScimApi` | abstract class | The SCIM 2.0 endpoints under `/scim/v2`; reflected (`@tomReflector`) |
| `TomScimServer` | class | The default SCIM endpoint component, answering in `application/scim+json`; reflected (`@tomReflector`) |
| `TomScimIdentityDirectory` | class | The `TomExternalIdentityDirectory` over the provisioned users: single sign-on resolves the provisioned account, with roles from its groups |
| `TomServiceAccount` | class | A non-human caller with roles of its own; every key it issues is bounded by them |
| `TomApiKey` | class | One API key's stored record — the hash of its secret, never the secret — with its roles, label, expiry, revocation and last use |
| `TomIssuedApiKey` | class | A key as issued: the record, and the one time the full `tomk.<keyId>.<secret>` value is visible |
| `TomApiKeyIdentity` | class | The key and service account a request authenticated with, in the request zone |
| `TomApiKeyStore` | abstract class | Where service accounts and key records live |
| `TomMemoryApiKeyStore` | class | The default store — maps in this process, for a single node and tests |
| `TomSqlApiKeyStore` | class | A store over `tom_service_account` and `tom_api_key`, shared by every node |
| `TomServiceAccountRow` | class | One `tom_service_account` row, as the store reads it back; reflected (`@tomReflector`) |
| `TomApiKeyRow` | class | One `tom_api_key` row, as the store reads it back; reflected (`@tomReflector`) |
| `serviceAccountTable` / `apiKeyTable` | function | The two tables' declarations, from which the store's DDL derives |
| `TomApiKeys` | class | Issues, rotates, revokes and checks API keys; `install` makes it the one the request pipeline reads `X-API-Key` with |
| `TomApiKeyException` | class | An API-key operation that cannot be done: an unknown account or key, or a role the account does not hold |
| `TomSessionCookie` | final class | A browser session's access token in an `HttpOnly` cookie, with a page-readable CSRF token beside it; `current` is installed by `configure` from the `sessionCookie` key, and the request pipeline reads the cookie and holds a cookie-authenticated request to `checkCsrf` |
| `TomSameSite` | enum | The `SameSite` attribute of the session cookies: `strict`, `lax`, `none` |
| `TomSessionCookieException` | class | The `sessionCookie` settings cannot be applied, or a cookie-authenticated request failed the CSRF check |

One type every service in the list throws lives in `little_things`, with the
rest of the package's exception hierarchy:

| Name | Module | Purpose |
| --- | --- | --- |
| `TomLoginException` | `little_things` | A login failure; carried back as a failed result rather than propagated. Carries a required `TomLoginFailure` reason — the closed set a client branches on, documented in [little_things.md](little_things.md#tomloginexception-and-its-reason) |

## The Login Flow

```text
TomAuthenticationMessage            (wire request)
        │
        ▼
TomAuthenticationServer.authenticatePass1 / authenticateGuest
        │  builds TomAuthenticationData
        ▼
TomAuthenticationService.authenticateUser   ← your implementation
        │  returns TomAuthenticationInfo (principal + acd)
        │  or throws TomLoginException
        ▼
        │
        ├─ 2FA policy owes a factor ?  ──► see Two-Factor Authentication
        ▼
TomBearerAuthentication.convertPrincipalToTokenPayload
        │  → (public claims, encrypted private claims)
        ▼
TomAuthenticationResult
   ├─ authenticationToken   (JWT of public claims)
   └─ authorizationToken    (JWT of public claims + encrypted acd)
```

A thrown `TomLoginException` is **not** propagated — the server catches it and
returns a `TomAuthenticationResult` carrying the exception's `key` in `error`, so
the client can show a localized message, and its reason in
`loginFailureReason`, so the client can branch on the closed `TomLoginFailure`
set rather than on the key. Any other error becomes a `"login.error.unknown"`
result classified `providerError`. A refused second factor that is offered
again — a re-issued challenge or enrolment token — carries its reason the same
way.

### Tenancy and the token

In a multi-tenant deployment (see [tenancy.md](tenancy.md)) a login request
carries no token yet, so the request pipeline resolves its tenant from the host
or a header, and the login runs inside it. Before the tokens are minted,
`TomAuthenticationServer` binds the principal to that tenant: `TomPrincipal.tenant`
is set to `TomTenantContext.currentId`, and both tokens carry it as the `tenant`
claim — separately from `organization`, the business unit inside the tenant the
login is for. From then on the claim decides which tenant the session's requests
are for.

A principal the `TomAuthenticationService` already placed in **another** tenant
is refused:

| Key | Reason | When |
| --- | --- | --- |
| `login.error.tenant-mismatch` | `TomLoginFailure.accountProblem` | The account belongs to another tenant than the one signed in to — an account of one tenant signing in through another tenant's host would otherwise receive a token for the tenant it reached. |

A service that places no tenant on its principals leaves the choice to the
request; a service whose accounts are a tenant's rows reads them through a
`@TomTenantTable` entity and finds only the current tenant's. With no tenant in
context — a deployment without tenancy, or a login naming none — the token
carries no `tenant` claim.

### The sign-in organization

A user can be a member of several organizations of a tenant. A session is signed
in for one of them — `TomPrincipal.organization`, the token's `organization`
claim — and its rights are that organization's. The deployment knows the
memberships and tells the server through a `TomSignInOrganizationDirectory`
bean:

```dart
/// Answers from the deployment's own memberships: username -> organization
/// ids, the first the user's default.
class MyOrganizations implements TomSignInOrganizationDirectory {
  MyOrganizations(this.memberships);

  final Map<String, List<String>> memberships;

  @override
  Future<TomSignInOrganizations> organizationsFor(TomPrincipal p) async {
    final ids = memberships[p.username] ?? const <String>[];
    return TomSignInOrganizations(
      [for (final id in ids) TomSignInOrganization(id)],
      defaultOrganization: ids.isEmpty ? null : ids.first,
      choiceOffered: ids.length > 1,
      fallback: TomOrganizationFallback.useDefault,
    );
  }

  @override
  Future<TomAuthenticationInfo> signInFor(TomPrincipal p, String org) async {
    // A real directory also loads the organization's roles into p.aci.
    p.organization = org;
    return TomAuthenticationInfo(p, TomAccessControlDefinition());
  }
}

TomBean.withType<TomSignInOrganizationDirectory>(
  MyOrganizations({'alice': ['acme-hq', 'acme-sales']}),
);
```

**At sign-in** the server settles the organization before the second factor is
decided and the tokens are minted, on every login path (password, external
identity, the passes that follow): the organization the authentication service
put on the principal stands when the user is a member of it; a login that named
none is signed in for the default; a login naming an organization the user is
not a member of is refused, or signed in for the default when the list's
`fallback` is `TomOrganizationFallback.useDefault`. When the settled
organization is not the one the service resolved, `signInFor` supplies the
principal and its rights for it. A guest is not settled, and with no directory
installed the organization stays the service's.

**Within a session** a user switches to another organization without signing in
again. `TomAuthenticationServer.switchOrganization(message)` takes the
organization from the message and the session's principal from the request,
and issues new tokens for it — no credential is checked, and the session's
second factor carries over. It refuses an organization the user is not a member
of, a list that offers no choice, and a session that is not fully signed in;
every switch is recorded in the audit trail under `session.organizationSwitched`
with the previous and the new organization. `signInOrganizations()` answers the
list for a client offering the choice (`TomSignInOrganizations.toJson`). The
deployment exposes both through endpoints of its own, beside its login
endpoints. Because the organization is always in the token, switching is the
only way a session's rights stay correct when the user works for another
organization.

An application signing in through a Tom identity provider switches with a new
authorization naming the organization (`organizationParameter`, see
[Claim mapping: tenant and organization](#claim-mapping-tenant-and-organization)),
which the provider answers from its session.

| Key | Reason | When |
| --- | --- | --- |
| `login.error.organization.not-member` | `TomLoginFailure.accountProblem` | A login or a switch names an organization the user is not a member of (under `TomOrganizationFallback.refuse` for a login). |
| `login.error.organization.none` | `TomLoginFailure.accountProblem` | The user is a member of no organization to sign in for. |
| `login.error.organization.choice-not-offered` | `TomLoginFailure.accountProblem` | A switch, where the user's list offers no choice. |
| `login.error.not-authenticated` | `TomLoginFailure.accountProblem` | A switch or a listing without a fully signed-in session. |
| `login.error.organization.no-directory` | `TomLoginFailure.providerError` | A switch or a listing with no `TomSignInOrganizationDirectory` installed. |

## Implementing a Service

Implement `TomAuthenticationService` to resolve credentials against your store:

```dart
class MyAuthService implements TomAuthenticationService {
  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    final user = await _lookup(authData.client, authData.username);
    if (!_verify(authData.key, user)) {
      throw TomLoginException(
        'error.invalid-user-or-password',
        'Invalid login',
        reason: TomLoginFailure.accountProblem,
      );
    }
    final principal = _buildPrincipal(user, authData);
    final acd = await _accessControl(user);
    return TomAuthenticationInfo(principal, acd);
  }
}
```

`authData` identifies *what* is being logged into (`organization`,
`application`, `process`, `client`) and *who* (`username`), plus the credential
(`key`) and client locale (`language` / `country` / `timezone`).

### Your service is the source of what the principal asserts

Everything the returned principal carries is your answer. That includes the part
it is easy to assume the framework fills in: `principal.cli`, the client limits —
the `enabledModules` and `quotas` the client's subscription grants. There is no
subscription store in `tom_core_server` and no environment lookup behind it. If
your service does not put the limits on the principal, and no provider supplies
them, the principal has none, and the tokens will say so.

```dart
final principal = TomPrincipal(
  // ... identity, ids, locale ...
  aci: TomAccessControlInformation(roles: user.roles),
  cli: TomClientLimitsInformation(
    enabledModules: subscription.modules,   // what the client bought
    quotas: subscription.quotas,
  ),
);
```

Two values are resolved after the credential is accepted, each because your
service is not their authority:

- **`principal.timezone`**, from the user's stored preference — a server-held
  preference rather than a fact about the identity being asserted.
- **`principal.cli`**, from the kernel's `TomClientLimitsProvider`, when one is
  installed (`TomClientLimitsProvider.installed = …`). The provider is the seam
  a subscription and quota service fills — Tom SQM, when it exists — so that
  what a client bought is answered by the service that sells it. The server asks
  it for every principal before minting tokens; an answer of `null` keeps your
  service's limits, and a provider that fails is logged and your service's
  limits are minted, so an unreachable subscription service does not stop every
  sign-in. With no provider installed, your service's answer stands. The
  framework ships the contract and these call sites, and no implementation.

Two consequences worth knowing before you rely on it. The token carries a
**login-time snapshot** — the limits ride in the *public* half of the JWT as the
`subscription_enabledModules` / `subscription_quotas` claims and are read back
into `principal.cli` when a token is parsed. A client revises its copy
mid-session with `TomBearerAuthentication.refreshClientLimits()` (which asks the
provider) or `replaceClientLimits(...)` (values already in hand), the way
`replacePrincipalAci` revises the ACI; neither re-mints the token, so a server
reading limits from a request's token sees the snapshot until the next login and
asks the provider itself when it needs current figures. And because that half is
public, the quota figures are readable by anyone holding the token: they are a
ceiling to enforce against, not a secret. Nothing in the framework counts usage
or refuses the 1001st call — carrying the ceiling to where the application can
read it is the whole of what the kernel does.

## Wiring the Server

Register the service(s) through the static settings, then expose a subclass of
`TomAuthenticationServer` as endpoints:

```dart
TomAuthenticationServer.globalSettingUserAuthenticationService = MyAuthService();
TomAuthenticationServer.globalSettingGuestAuthenticationService = MyGuestService();

// A @tomComponent subclass exposes authenticateGuest / authenticatePass1 as
// HTTP endpoints (see tom_uam_server for a full example).
class ServerAuthenticationServer extends TomAuthenticationServer { /* ... */ }
```

With Tom UAM the guest service is `TomUamGuestAuthenticationService` (see
[Guest logins backed by Tom UAM](#guest-logins-backed-by-tom-uam)).

Until a real service is registered, the default
`TomDummyAuthenticationService` authenticates any non-`"GUEST"` user and logs an
error on every call — acceptable only while scaffolding.

The issued tokens' issuer, audience and signing key are not settings of
`TomAuthenticationServer`: they are the server configuration's, read once at
boot by `installJwtSigning` into `TomJwtSigning.current`, and the same values
the inbound check requires.

### The signing keys

A token is only worth what its signing key is worth, so a server that mints or
verifies one calls `installJwtSigning(configuration)` **once at boot** — after
the runtime environment is selected, before anything touches a token. It reads
the fields below off the `TomBaseServerConfiguration`, installs the result as
`TomJwtSigning.current` and as `TomJwtConfiguration.defaultSignConfiguration`,
and returns the latter.

**Four algorithms** are configurable, by `jwtAlgorithm`:

| Algorithm | Signs with | Verifies with | Published |
| --- | --- | --- | --- |
| `RS256` (the default) | The RSA private key in `jwtSigningKeyFile` | Its public half, and every key in `jwtVerificationKeyFiles` | Yes, as a JSON Web Key Set |
| `ES256` | The EC (P-256) private key in `jwtSigningKeyFile` | Its public half, and every key in `jwtVerificationKeyFiles` | Yes, as a JSON Web Key Set |
| `EdDSA` | The Ed25519 private key in `jwtSigningKeyFile` (RFC 8037) | Its public half, and every key in `jwtVerificationKeyFiles` | Yes, as an `OKP` key in the JSON Web Key Set |
| `HS256` | The secret `jwtSharedSecretKey` | The same secret | Never |

The asymmetric algorithms separate the two halves: the private key stays on the
server that issues tokens, and the public key verifies them anywhere — on
another Tom server, in an API gateway, in any JWT library. HS256 remains for a
single service, where one secret both signs and verifies; whoever holds it can
mint a token, so it is never published.

| Field | Environment spelling | Role |
| --- | --- | --- |
| `jwtAlgorithm` | `JWT_ALGORITHM` | `RS256` (when unset), `ES256`, `EdDSA` or `HS256`, in any case. Anything else is refused with `jwt.keys.unknown_algorithm` |
| `jwtSigningKeyFile` | `JWT_SIGNING_KEY_FILE` | Path of the PEM file holding the private key RS256, ES256 or EdDSA tokens are signed with |
| `jwtVerificationKeyFiles` | `JWT_VERIFICATION_KEY_FILES` | Comma-separated paths of PEM files holding public keys that still verify: retired keys on the issuing server, the issuer's keys on a verify-only server |
| `jwtIssuer` | `JWT_ISSUER` | The `iss` every issued token carries and every verified token must carry; `tom` when unset |
| `jwtAudience` | `JWT_AUDIENCE` | The `aud` every issued token carries and every verified token must carry; none when unset |
| `jwtSharedSecretKey` | `JWT_SHARED_SECRET_KEY` | The HMAC secret, read only under `HS256` |
| `jwtRsaPrivKey` | `JWT_RSA_PRIV_KEY` | Decrypts the access-control payload carried inside the token |
| `jwtRsaPubKey` | `JWT_RSA_PUB_KEY` | Encrypts it |

The last two are not signing keys. The authorization token carries its
access-control definition in an `encrypted` section, and this RSA pair encrypts
and decrypts it under every algorithm; a server that reads that section — the
issuer and every server verifying its tokens — holds the pair.

**Key files are PEM**: a private key in PKCS#8 (`-----BEGIN PRIVATE KEY-----`),
a public key in SPKI (`-----BEGIN PUBLIC KEY-----`). An EC key must name the
curve P-256 (`prime256v1`) rather than spell out explicit parameters:

```bash
# RS256
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out jwt_signing.pem
openssl pkey -in jwt_signing.pem -pubout -out jwt_signing.pub.pem

# ES256 — a PKCS#8 key on the named curve P-256 (prime256v1)
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 \
  -pkeyopt ec_param_enc:named_curve -out jwt_signing.pem
openssl pkey -in jwt_signing.pem -pubout -out jwt_signing.pub.pem

# EdDSA — an Ed25519 key (OpenSSL 1.1.1 or later; LibreSSL cannot make one)
openssl genpkey -algorithm ed25519 -out jwt_signing.pem
openssl pkey -in jwt_signing.pem -pubout -out jwt_signing.pub.pem
```

EdDSA keys and signatures are the smallest (32 and 64 bytes), and an EdDSA
signature is deterministic. It is computed in pure Dart (dart_jsonwebtoken's
Ed25519), so it needs no native library; `tom_core_native_crypto`'s signer
leaves it to Dart.

A file that cannot be read, or holds no key of the configured algorithm's kind,
stops the boot with `jwt.keys.unreadable_key_file`, naming the file.

Every field defaults to `null` — the framework ships no key of its own, because
a default key is a key everyone has. Key material left unset falls back to the
development keys of this user and machine (tom_crypto's `TomDevelopmentKeys`):
an HS256 secret and an RSA pair generated with a secure random source at the
first fallback, kept in `~/.tom/dev_keys/jwt_keys.json` (folder owner-only with
a `.gitignore` ignoring everything, file owner-only) and read back by every
later server of the user — the RSA pair as the RS256 signing key, the secret as
the HS256 secret, and the RSA pair as the payload-encryption pair. Nothing is
committed: every machine has keys of its own, while the advanced sample's auth
server (signing) and app server (verifying) on one machine agree without
configuration. That fallback is a scaffolding convenience and is treated as
one:

- **Outside a development or test environment, and outside development mode
  (`TOM_DEV_MODE=TRUE`, tom_basics' `TomDevMode`), it is refused.** The
  variable is ignored, with a warning, under an environment that is neither a
  development nor a test one: a server running as production does not take the
  development keys because a stray `TOM_DEV_MODE=TRUE` was left in its image; only
  `TomDevMode.enabled = true` set in code would. Any unset
  field makes the boot throw `TomSigningKeyException`, naming the fields and the
  environment variables that would fill them, before any development key is
  read or generated. A server that would have signed with a key nobody chose
  does not start.
- **Inside them it warns**, once at boot, and tom_crypto warns again once per
  operation (signing, encrypting, decrypting): the installed configuration holds
  a development key, so its `isDummy` is true. tom_crypto applies the same rule
  itself, so code that signs with tom_crypto directly, without the server, is
  refused the development keys too.
- **ES256 and EdDSA have no fallback.** No EC or Ed25519 development key is
  generated, so
  an ES256 or EdDSA server without a `jwtSigningKeyFile` (and without
  verification keys) is refused in every environment.

Two servers trust each other's tokens when the verifier holds the issuer's
public key — in `jwtVerificationKeyFiles`, or under HS256 the same
`jwtSharedSecretKey` — and both name the same issuer and audience. The fields are
ordinary configuration, so they can come from a YAML resource, the process
environment, a `.env` file, or the command line, in that order of increasing
precedence — see [configuration.md](configuration.md#source-precedence) for the
merge and for how the `SCREAMING_SNAKE_CASE` spellings above reach the fields.

### Key ids

Every token signed with an asymmetric key carries a `kid` header naming the key,
and the id is not configured: it is the **RFC 7638 JWK thumbprint** of the
public key — the base64url SHA-256 of its required members (`e`, `kty`, `n` for
RSA; `crv`, `kty`, `x`, `y` for EC; `crv`, `kty`, `x` for an Ed25519 `OKP` key)
in lexicographic order. A private key and its
public half yield the same id, and every server derives the same id from the
same key without being told it, so the issuer's `kid` and the verifier's key
list agree by construction. `TomJwtKey.thumbprint` computes it.

An HS256 secret has no id. Its tokens carry no `kid`, and the one secret
answers for every token.

### The JSON Web Key Set

`TomJwksService` serves `GET /.well-known/jwks.json` — the path OpenID Connect
discovery points to — and `TomJwksServer`, its default component, is mounted by
the endpoints pipeline like every other component endpoint, with nothing to
register. The set holds the public half of every key a token of this
deployment may be verified with: the signing key first, then the retired keys
still verifying. Each entry carries `kty`, its key members, `kid`, `use: sig` and
`alg`; the private part is never in it.

| Property | Value |
| --- | --- |
| Access | `@TomPublicAccess` — a verifier fetching the set holds no token yet, and the set holds public keys only |
| `content-type` | `application/jwk-set+json` |
| `cache-control` | `public, max-age=300` (`TomJwksServer.cacheFor`, five minutes) |
| Under HS256 | `404`: there is no public key, and the secret is never published |

```json
{
  "keys": [
    {"e": "AQAB", "kty": "RSA", "n": "…", "kid": "…", "use": "sig", "alg": "RS256"}
  ]
}
```

An EdDSA deployment publishes its key as RFC 8037 defines it:
`{"crv": "Ed25519", "kty": "OKP", "x": "…", "kid": "…", "use": "sig", "alg": "EdDSA"}`.
Not every JWT library reads `OKP` keys (`package:jose` does not); a verifier
outside the framework checks the library before an EdDSA deployment counts on
it.

### Rotating the signing key

A new key signs as soon as it is configured; the key it replaces moves to the
verification keys, so the tokens it signed keep verifying until they expire, and
is removed afterwards. The steps:

1. **Generate the new key** pair (see [The signing keys](#the-signing-keys)).
2. **Reconfigure every server.** On the issuing server, set `jwtSigningKeyFile`
   to the new private key and add the **old key's public PEM** to
   `jwtVerificationKeyFiles`. On every verify-only server, add the new key's
   public PEM to `jwtVerificationKeyFiles` beside the old one. Restart them.
3. **The new key signs immediately**, and tokens signed with the old key keep
   verifying everywhere, because every server still holds it.
4. **The JSON Web Key Set publishes both keys**, the signing key first. A
   verifier that reads the set picks up the new key within the five-minute cache
   window. Update the verify-only servers, and let caches of the set refresh,
   before relying on new tokens being accepted elsewhere.
5. **After the longest token lifetime has passed**, remove the old key from
   `jwtVerificationKeyFiles` on every server. Its tokens have expired, and once
   it is gone they stop verifying.

The `kid` is what carries a token through this: it names the key that signed it,
and the verifier looks that key up rather than trying each one.

### Verify-only servers

A server configured with `jwtVerificationKeyFiles` and no `jwtSigningKeyFile`
only verifies. It holds the issuer's public keys, accepts the issuer's tokens,
and refuses to mint one: `TomJwtSigning.canSign` is `false`, and
`requireSigning()` — which `TomAuthenticationServer` calls before issuing —
throws `jwt.keys.verify_only`. An application server beside an auth server is
the typical case; it needs no private signing key at all, so the one that exists
lives on one machine.

A verify-only server falls back to no development key: its verification keys are its
configuration. It still holds the payload-encryption pair, `jwtRsaPrivKey` /
`jwtRsaPubKey`, because it decrypts the access-control section of the tokens it
accepts.

### Verifying an inbound token

Signing is half of it. A JWT's public section is base64, not ciphertext: the
holder can read every claim in it and can just as easily rewrite one and send it
back. Decoding notices nothing — the same string comes apart the same way — so
the signature is the only thing that separates a token this server minted from a
token a client typed.

`verifyBearerToken` is where that is checked, and `extractAuthentication` is the
one place it is called, because the `Authorization: Bearer` header is the one
path a client-supplied token enters by. A token that fails is treated as **no
credentials at all**: the request is served anonymously and refused by the
ordinary access-denied path, which is the same answer a request presenting
nothing gets. That is deliberate — throwing would turn a hostile request into an
HTTP 500 and tell the sender the difference between a rejected signature and an
accepted one. Every rejection is logged at warning level, because a bad
signature on a live server is either two deployments configured with different
keys or somebody probing, and an operator wants to see both. The warning names
the reason and never the token.

The check is unconditional and has no opt-out. A flag permitting an unverified
token would be the same exposure with a name on it, and the deployment shape
that might have wanted one — a server running the development keys — is
already refused at boot by `installJwtSigning`.

**The signature, and not the validity window.** `verifyBearerToken` passes
`checkExpiresIn: false` / `checkNotBefore: false`, which looks like a gap and is
not. An expired token still has to reach the request zone: it is the only thing
left identifying who is asking, and a refresh or re-login endpoint is reached
with exactly it. Expiry is answered one layer up, where
`tomDefaultAuthenticationMiddleware` resolves an expired session to *no
principal* while leaving the credentials in place. The two questions are
different — *is this ours* and *is it still current* — and only the first can be
forged.

**Why not in `TomClientJwtToken`.** Verifying in the constructor would be the
tighter guarantee, since no code path could then hold an unverified token. But
the same class runs in Flutter clients that hold no verifying key, so it would
need an opt-out, and the opt-out is the hole again. The check therefore lives on
the server, next to the configuration that installs the key it checks against.
What the value class does offer is that `payload` hands back an **unmodifiable
view**: a reader of a token cannot quietly become a writer of it, so the
signature check keeps meaning something after the moment it was made.

### What a verifier refuses

`verifyBearerToken` checks a token against `TomJwtSigning.current`, and answers
`null` for any of these:

| The token | Why it is refused |
| --- | --- |
| Names another algorithm in its `alg` header | The algorithm is this deployment's, never the token's. A verifier that took `alg` from the header could be told to check an RS256 public key as an HMAC secret — and the public key is public, so anyone could compute that HMAC |
| Names no `kid`, or a `kid` this deployment does not hold | Under RS256 or ES256 the key is looked up by id among the signing key and the retired keys still verifying; there is no "try each key" |
| Carries a signature that does not verify against that key | It was not signed by the key it names |
| Carries another `iss` | The issuer is the configured `jwtIssuer` (`tom` when unset) |
| Carries another `aud`, or none, when an audience is configured | A token minted for one service is not accepted by another |
| Does not decode, or its signed body does not decrypt | It is not a token this deployment can read |
| Carries a tenant's issuer and a `kid` that is not one of that tenant's keys | A tenant's token verifies only under its own keys ([Tenant Issuers](#tenant-issuers)) |
| Carries a tenant's issuer and names another tenant in its `tenant` claim | A tenant's issuer vouches for its own tenant only |

### Third-party verification

Under RS256 and ES256 nothing about verifying a token is specific to this
framework. A verifier fetches `/.well-known/jwks.json`, picks the key whose
`kid` the token names, and checks the signature with any JWT library — an API
gateway, a service in another language, or `package:jose` in Dart. It then
checks `iss` and `aud` against the deployment's `jwtIssuer` and `jwtAudience`,
and `exp` by its own policy. `test/jwt_keys_test.dart` holds this to a library
that shares no code with the framework: `package:jose` fetches the set over HTTP
and verifies RS256 and ES256 tokens through it.

What a third party cannot read is the authorization token's `encrypted`
section, which is encrypted to the payload-encryption pair; the public claims
are readable by any verifier.

### Signing failure keys

All raised at boot or on issue, never by a request, and all `clientThrow: false`.

| Key | Exception | Raised when |
| --- | --- | --- |
| `jwt.signing.key.unconfigured` | `TomSigningKeyException` | Key material would fall back to the development keys outside a development or test environment, or an ES256 server has no key. `parameters`: `fields` |
| `jwt.signing.self_test_failed` | `TomSigningSelfTestException` | At start the installed signing key could not sign a probe token (the signer's error, e.g. BoringSSL's, as root) or the token did not verify with the key's public half; the start stops. `parameters`: `reason` |
| `jwt.keys.unknown_algorithm` | `TomJwtKeyException` | `jwtAlgorithm` names no supported algorithm (`RS256`, `ES256`, `EdDSA`, `HS256`). `parameters`: `algorithm` |
| `jwt.keys.unreadable_key_file` | `TomJwtKeyException` | A configured key file cannot be read or holds no key of the configured algorithm's kind. `parameters`: `source`, `algorithm` |
| `jwt.keys.verify_only` | `TomJwtKeyException` | A token was to be issued by a server configured with verification keys only |

## Two-Factor Authentication

A login that needs a second factor runs in **two passes**. Pass 1 checks the
primary credential exactly as above, then asks the resolved [`Tom2FAPolicy`](#the-policy-decides)
whether a factor is owed. If one is, the login does not finish there: the
adaptor registered for the mechanism **issues a challenge**, and the server
answers with an *interim* token carrying it. The client answers the challenge;
pass 2 hands the submitted factor back to the same adaptor to **verify**, and on
success re-issues the token pair without the challenge.

That final pair is byte-for-byte what a 2FA-free login would have produced for
the same user: both passes mint tokens through the one private helper
(`_issueTokens`), so the only difference between a completed pass 2 and a
single-pass login is the cleared `requires2FA` claim.

A user who owes a factor but has not set one up is not turned away. Pass 1
branches instead into an **[enrolment offer](#enrolment)**, carried by the same
interim token, and the user sets the factor up as part of the login that
demanded it. Which of the two branches a login takes is decided in one place,
and the four shapes a deployment can be in are these:

| Policy says | User has a usable factor | Pass 1 answers with |
| --- | --- | --- |
| `disabled` | — | the completed token pair, with no mention of 2FA |
| `required` / `optional` | yes | an interim token + a **challenge**, answered by pass 2 |
| `required` | no | an interim token + an **enrolment offer** |
| `optional`, or `required` with grace left | no | the same offer, additionally **declinable** |

### The whole path, across both packages

```text
┌─ tom_core_server ────────────────────────────────────────────────────────┐
│ authenticatePass1(message)                                               │
│   └─ TomAuthenticationService.authenticateUser  → principal              │
│        principal.requires2FA == true, twoFactorType == 'totp'            │
│   └─ Tom2FAPolicy.resolve().decideFor(ctx)      → required, ['totp']     │
│   └─ Tom2FARegistry.lookup('totp')              → Tom2FAService          │
│   └─ service.issueChallenge(Tom2FAContext)      → Tom2FAChallengeSpec    │
│        .clientData        ──► public claims     (the client's UI reads)  │
│        .verificationData  ──► pending sign-in   (server; pass 2 reads)   │
└──────────────────────────────┬───────────────────────────────────────────┘
                               │ TomAuthenticationResult
                               │   requires2FA = true, twoFactorType = 'totp'
                               │   authenticationToken / authorizationToken
                               ▼        = the INTERIM token pair
┌─ tom_core_kernel (client) ───────────────────────────────────────────────┐
│ TomBearerAuthentication.setTokens(auth, authz)                           │
│ TomBearerAuthentication.pendingTwoFactorChallenge  → Tom2FAChallenge     │
│      .type .hint .attemptsRemaining .expiresAt .clientData               │
│ user enters the factor; the client calls pass 2 with the interim token   │
│ as its bearer and the factor in the message's `password` slot            │
└──────────────────────────────┬───────────────────────────────────────────┘
                               ▼
┌─ tom_core_server ────────────────────────────────────────────────────────┐
│ authenticatePass2(message)                                               │
│   └─ Tom2FAChallenge.fromClaims(bearer.payload)  (kernel type)           │
│   └─ pending sign-in read, attempt spent (shared), then lookup(type)     │
│   └─ service.verifySubmission(context, Tom2FASubmission)  → bool         │
└──────────────────────────────┬───────────────────────────────────────────┘
                               ▼
       TomAuthenticationResult — the same token pair a single-pass login
       would have issued. TomBearerAuthentication.setTokens again;
       pendingTwoFactorChallenge is now null, which is the "login done" signal.
```

`Tom2FAChallenge`, `Tom2FAClaims` and `TomTotp` live in **`tom_core_kernel`**
(`security/two_factor.dart`), not here: the challenge is a wire shape that the
server writes and the client reads, and the TOTP derivation must give the same
answer on both sides. This module owns the *server* half — the registry, the
adaptor contract, and the orchestration in `TomAuthenticationServer`.

### The interim token is not a session

It is a **challenge carrier**. It looks like a token pair and is presented like
one, but:

- its `requires2FA` public claim is `"true"`, so
  `TomBearerAuthentication.convertTokenPayloadToPrincipal` builds a principal
  with `authenticated == false` — every guard that tests `authenticated`
  rejects it;
- it exists only to carry the challenge back to pass 2. Presenting it to an
  ordinary endpoint gains nothing;
- it lapses on the challenge's own short validity (default 5 minutes), not on
  the session lifetime.

It *does* carry the access-control payload pass 1 resolved. That is deliberate:
pass 2 needs no second trip to the user store, and the principal cannot be
swapped for another between the passes. The claims are there; the
`authenticated` flag that would make them usable is not.

What the server must remember between the passes — the challenge's
verification data, the wrong-code count, an enrolment offer — is not in the
token: it is the **pending sign-in** the token names, a record every node
shares (see [The pending sign-in](#the-pending-sign-in)). Any node completes a
sign-in another began.

### The pending sign-in

A local sign-in that owes a second factor keeps its state on the server, as one
`TomPendingSignIn` in the installed `TomPendingSignInStore`. The interim token
carries only its id, in the public claim `pending_sign_in`
(`TomPendingSignIns.idClaim`); the record holds:

- the step — `challenge` (a factor to answer) or `enrolment` (one to set up);
- the open challenge: its mechanism, its `verificationData` (for a sent code a
  salt and a hash, never the code), the attempts spent and allowed;
- a step-up's session id, when the challenge steps up a session instead of
  opening one;
- the pending enrolment: the types offered, whether it may be skipped, and once
  begun the offer with its `enrolmentData` (for an e-mail or SMS code its hash
  and the address it proves) and its own deadline;
- what the sign-in decided before the factor: the session's kind, whether a
  phishing-resistant factor is required, whether the callouts run.

**Shared across nodes.** `TomSqlPendingSignInStore` keeps the records in
`tom_pending_sign_in`, a system table whose rows record their tenant, beside
the pending external sign-ins of `tom_oauth_state`; its reference migration is
`example/authentication/migrations/system/main/tomcore/[11]-create_tom_pending_sign_in.sql`.
Without a store installed, `TomMemoryPendingSignInStore.shared` serves one
process; `TomSqlPendingSignInStore.named` on a data source that is not
registered throws `pending_sign_in.store.unknown_datasource`. A challenge begun on one node is answered on another, and its count
holds across them:

- a wrong answer spends an attempt with a compare-and-swap on the record's
  version, **before** the mechanism is asked, so two nodes cannot both spend
  the last one; the attempts left are the record's, not the token's;
- an accepted answer takes the record, so a code is used once — a second answer
  finds nothing (`login.error.2fa.challenge-already-answered`);
- a lapsed record answers `login.error.2fa.expired` (an enrolment
  `login.error.2fa.enrolment-expired`) and is taken; the store sweeps records
  lapsed for ten minutes (`TomPendingSignIns.sweepAfter`).

A step-up (`beginStepUp`) and an enrolment of an SMS or e-mail factor use the
same record: the code is sent, its hash kept there, and the answer takes it.

**Enrolment inside the pending sign-in.** The record's `enrolment` step runs
after the password was accepted and before any session opens, authenticated by
that password and bounded by `TomPendingSignIns.enrolmentWindow` (15 minutes by
default; an offer's own validity bounds its confirmation inside it). Besides a
policy that requires a factor the user does not have, two cases put a sign-in
there whatever the settings require:

- **an imported user whose source required a second factor:** the application
  installs a `TomSourceSecondFactors` bean, which answers the factors the
  user's source required (`secondFactorsOf(principal)`); a non-empty answer
  makes an enrolment required, offering those mechanisms first;
- **a user whose factors are all of disabled methods:** every factor the user
  holds is of a mechanism the settings no longer permit or the deployment no
  longer has; the recovery sets do not count.

Neither may be skipped. Once the factor is confirmed, the sign-in opens its
session; past the window every enrolment pass answers
`login.error.2fa.enrolment-expired`.

### The policy decides

Whether a login owes a second factor is **a decision, not a field read**.
`TomAuthenticationServer` asks `Tom2FAPolicy.resolve().decideFor(context)` once
per login and does what the answer says.

```dart
abstract class Tom2FAPolicy {
  Future<Tom2FADecision> decideFor(Tom2FAContext context);
  static Tom2FAPolicy resolve() { ... } // the installed bean, else the default
}
```

`resolve()` returns whatever bean is registered for `Tom2FAPolicy`, and
`TomPrincipalFlag2FAPolicy` when none is. That default reproduces the behaviour
that existed before policies did: `TomPrincipal.requires2FA` maps to `required`
or `disabled`, and `TomPrincipal.twoFactorType` names the one mechanism allowed.
A deployment that installs nothing therefore sees no change.

**What a decision says.** `Tom2FADecision` carries three things:

| Field | Meaning |
| --- | --- |
| `requirement` | `Tom2FARequirement.disabled`, `optional` or `required` |
| `allowedMechanisms` | The mechanism keys this login may use, in **preference order**. Unmodifiable |
| `graceLogins` | How many more times this user may decline a `required` factor. Default `0`. What the *decision* reports is what is **left**, where the policy counts — `TomRole2FAPolicy` does |

and derives two more:

- `isSatisfiedWithoutFactor` — true only for `disabled`. This is the test the
  server actually makes, so a policy that means "no factor" says it once.
- `offerableMechanisms` — `allowedMechanisms` **intersected with**
  `Tom2FARegistry.registeredTypes`. Permission and availability are different
  questions: a policy states what a user *may* use, the registry states what
  this process *can* run. Intersecting them at the branch that decides the login
  is what turns a wiring fault — a policy naming `'webauthn'` in a deployment
  that registers no such adaptor — into `login.error.2fa.unsupported-mechanism`
  at the login, rather than a null adaptor ten frames further on.

  Registration carries the whole weight of "can run". That is why an adaptor
  that would need a collaborator this deployment never installed is kept *out*
  of the registry rather than registered and found wanting later — see
  [Mechanisms that need something installed](#mechanisms-that-need-something-installed).

**What each requirement does to a login with no enrolment** is the part that is
not visible from the enum:

| Requirement | Has a factor | Has none |
| --- | --- | --- |
| `disabled` | never asked | never asked — the login completes on the primary credential |
| `optional` | challenged | offered enrolment, **declinable** at no cost |
| `required` (no grace) | challenged | offered enrolment, **not** declinable — the login cannot complete otherwise |
| `required` with `graceLogins > 0` | challenged | offered enrolment, declinable — and declining **spends one grace login** |

`optional` therefore means *offer it, but let them in either way*, which is
exactly the state the principal flags could never express: `requires2FA` is a
boolean, and a boolean cannot distinguish "may use a factor" from "must".

**`TomRole2FAPolicy`** is the shipped alternative, and states the requirement
per role rather than per user:

```dart
TomBean.withType<Tom2FAPolicy>(
  TomRole2FAPolicy(
    requirementByRole: const {
      'admin':   Tom2FARequirement.required,
      'auditor': Tom2FARequirement.optional,
    },
    defaultRequirement: Tom2FARequirement.disabled,
    mechanisms: const [TomTotp2FAService.mechanismType],
    graceLogins: 3,
  ),
);
```

Roles are read from `context.principal.aci.roles`, and a principal holding
several **gets the strictest** of their requirements — `Tom2FARequirement`
orders `disabled < optional < required` and `strictest` folds along that order.
An unmatched principal gets `defaultRequirement`, which is `disabled` unless
stated. A `disabled` outcome returns a bare decision with no mechanisms at all,
because naming mechanisms for a login that will never be challenged only invites
a reader to think they matter.

`mechanisms` has a third state that is easy to miss:

| `mechanisms` | Means |
| --- | --- |
| `null` (default) | the policy **does not restrict** the choice — every registered mechanism is permitted |
| a non-empty list | only these, in this order |
| `[]` | **no** mechanism is permitted. A `required` decision then has nothing to satisfy it and the login fails with `login.error.2fa.unsupported-mechanism` |

Neither shipped policy carries `@TomComponent`. Installing one is a deliberate
act — `TomBean.withType<Tom2FAPolicy>(...)` — because a policy that got picked
up by a component scan would silently start demanding second factors from a
deployment that only added a dependency.

**Grace is a budget, and `TomRole2FAPolicy` counts it.** `graceLogins: 3` means
three logins in all: the policy implements `Tom2FAGraceAccounting`, the server
tells it the moment one is spent, and `Tom2FAGraceStore` holds the running
total, so the next decision reports what is left. After the third, the enrolment
offer stops being declinable.

The server calls the hook **only at the moment grace is actually spent** — a
user declining an offer that was declinable *because* of grace — never when the
offer was merely made, and never for an `optional` decline, which costs nothing.

```dart
abstract class Tom2FAGraceStore {
  Future<int> consumedBy(Tom2FAContext context);
  Future<void> recordConsumed(Tom2FAContext context);
}
```

`TomMemory2FAGraceStore` is installed by default and is **per process**. Unlike
`Tom2FAEnrolmentStore`, which has no default because an enrolment that vanished
on restart would lose a user their factor, losing a grace count degrades to
exactly the behaviour that preceded counting it: the user is offered enrolment
again and gets another few logins. A restart can therefore make the budget
longer and never shorter, so a per-process default cannot cost anyone access —
and a store that had to be installed before the counter counted is a counter
most deployments would not have.

A deployment that wants the budget to survive a restart, or to be one budget
across a cluster, implements the two methods against its own user data, where
the principal already lives. The framework ships no table for it: the count is a
fact about a user, and this package has no user table.

```dart
class MyGraceStore implements Tom2FAGraceStore {
  @override
  Future<int> consumedBy(Tom2FAContext context) =>
      _users.graceLoginsSpentBy(context.principal);

  @override
  Future<void> recordConsumed(Tom2FAContext context) =>
      _users.recordGraceLoginSpentBy(context.principal);
}
```

The count is keyed on the **principal**, deliberately not on the principal and
mechanism: grace is spent by declining to enrol at all, which is a decision
about the obligation rather than about any one way of meeting it. Keying by
mechanism would hand a user a fresh allowance for every mechanism the deployment
offers.

A policy of your own that grants grace implements `Tom2FAGraceAccounting` the
same way, and may use the store or its own records; one that does not implement
it grants the same grace every time, which is a valid deployment — "warn, do not
enforce yet" — but no longer the default's behaviour.

### Enrolment

A user who owes a factor and has not got one is offered the chance to set one up
**inside the login that demanded it**. That needs two things, supplied by two
different parties.

**What the adaptor supplies: `Tom2FAEnrolmentSupport`.**

```dart
abstract class Tom2FAEnrolmentSupport {
  Future<Tom2FAEnrolmentOffer> beginEnrolment(Tom2FAContext context);
  Future<Tom2FAEnrolment> confirmEnrolment(
    Tom2FAContext context,
    Tom2FAEnrolmentOffer offer,
    String submitted,
  );
}
```

It is a **separate** contract from `Tom2FAService`, not two more methods on it,
because not every mechanism can be enrolled through a login — a hardware token
an administrator provisions is set up somewhere else entirely, and widening the
base contract would force such an adaptor to carry a throw-only body. Keeping
them apart makes "can this be enrolled?" a real question, answered by an `is`
check in one place: `Tom2FARegistry.enrolmentSupportFor(type)` for one
mechanism, `Tom2FARegistry.enrollableMethods` for the whole catalog. All three
shipped mechanisms implement it.

`beginEnrolment` returns an **offer**, never a stored factor:

| `Tom2FAEnrolmentOffer` | Purpose |
| --- | --- |
| `type` | The mechanism being set up |
| `hint` | What to show the user about the destination or device |
| `clientData` | Public — travels in the interim token's public claims. For TOTP, the secret and the `otpauth://` URI to scan |
| `enrolmentData` | Server-only — kept in the pending sign-in, never in a token, and is what `confirmEnrolment` checks the typed answer against |
| `attemptsAllowed` | Default 3 |
| `validity` | Default 10 minutes |

`confirmEnrolment` either returns the `Tom2FAEnrolment` to store or **throws a
`TomLoginException`**. There is no `false` return: a wrong code and an unusable
offer are both failures, and the exception's `key` is what the client is told.

**What the deployment supplies: `Tom2FAEnrolmentStore`.**

```dart
abstract class Tom2FAEnrolmentStore {
  Future<List<Tom2FAEnrolment>> enrolmentsFor(Tom2FAContext context);
  Future<void> store(Tom2FAContext context, Tom2FAEnrolment enrolment);
  Future<void> remove(Tom2FAContext context, String enrolmentId);
  static Tom2FAEnrolmentStore? resolve() { ... } // nullable — deliberately so
}
```

`store` is an **upsert on `enrolmentId`**, so re-enrolling a mechanism replaces
the old factor rather than accumulating one per attempt; `remove` on an id that
is not there is a no-op, so a double-delete is not an error.
`Tom2FAEnrolmentStore.principalKeyOf(context)` is the one place the persistent
store derives its key from, so a store keying rows differently only has one
method to disagree with.

**That key is the principal's tenant-qualified id — the tenant is part of it,
the organization is not.** A `TomPrincipal.id` is unique within its tenant only:
another tenant's `u1` is a different person. The key is
`TomPrincipal.qualifiedId` — `tenant:<tenant>/<id>`, or the bare id in a
deployment without tenancy — so under `shared` isolation, where every tenant's
enrolments sit in one `tom_user_two_factor_enrolment`, two tenants' `u1` keep two
sets of factors; under `schema` and `database` isolation the table is the
tenant's own and the key is the same, so a tenant's rows move between models
unchanged. The organization is left out, so a user's second factors are theirs in
every organization they sign in for: enrolling an authenticator once is enough.
The table is a tenant table (`@TomTenantTable`): a `tenant_id` column leads its
unique key `(tenant_id, principal_id, enrolment_id)`. Every framework table that
files rows per principal keys them the same way — see
[tenancy.md](tenancy.md#principals-per-tenant). The methods take the whole
`Tom2FAContext`, so a deployment can supply a store that keys rows its own
way.

Two implementations ship: `TomMemory2FAEnrolmentStore` (plus a `clear()` for
tests) and `TomPersistent2FAEnrolmentStore`, which stores rows in
`tom_user_two_factor_enrolment` through `TomUserTwoFactorEnrolmentRepository` and
**encrypts `secretData` at rest** with the JWT configuration's RSA key. A row
whose secret cannot be decrypted yields an *empty* secret map rather than
throwing, so one unreadable row costs that factor and not the whole login.

**The rule that is invisible from the signatures.** `resolve()` is nullable and
has no fallback, where `Tom2FAPolicy.resolve()` has one. That is not an
oversight — an empty fallback store would be indistinguishable from a real store
holding nothing, and the server draws exactly that distinction:

| What the store lookup yields | Means | Pass 1 does |
| --- | --- | --- |
| `null` | **No store is installed.** Nobody tracks enrolments here | Challenges the mechanism, as a deployment with no enrolment support does. The adaptor remains the only authority on whether the user has a factor |
| `[]` | A store **is** installed, and this user has enrolled nothing | Branches into the enrolment offer |
| a non-empty list | These are the user's factors | Challenges the primary one |

Collapsing the first two would force enrolment on every deployment that never
opted in, and offering an enrolment that could not then be saved would be a lie.
So: **installing a store changes what pass 1 means by "this user has a factor"**
— before, the question went to the mechanism; after, the store is the authority.
Migrating a deployment therefore does not have to be done all at once. A store
may report a legacy flag as one synthetic enrolment while it has nothing of its
own for that principal, which keeps already-provisioned users on the challenge
path while everyone else enrols; `TomTotp2FAService` cooperates by asking the
store for a secret first and falling back to
`globalSettingSecretResolver` only when it has none.

**The round trip.** Three passes, each answering the interim token from the one
before, and **nothing is written until a confirmation succeeds**:

```text
pass 1  → offer:   Tom2FAEnrolmentState(offeredTypes: [...], skippable: ...)
                   ─ interim token; result.requires2FAEnrolment = true
                   ─ result.availableTwoFactorMethods = the descriptors
                   ─ result.twoFactorEnrolmentSkippable
beginTwoFactorEnrolment(message..password = chosenType)
                   → support.beginEnrolment(context) → Tom2FAEnrolmentOffer
                   ─ interim token: offer.clientData public,
                     the whole offer in the pending sign-in
completeTwoFactorEnrolment(message..password = typedCode)
                   → support.confirmEnrolment(context, offer, typed)
                   → store.store(context, enrolment)   ← the first write
                   ─ the FULL token pair, with no further challenge
   or
skipTwoFactorEnrolment(message)    (only when the token says skippable)
                   ─ the full token pair; grace spent if the token says so
```

The client reads its side through the kernel:
`TomBearerAuthentication.pendingTwoFactorEnrolment` yields a
`Tom2FAPendingEnrolment`, whose `hasOffer` distinguishes the two states — *choose
a mechanism* (`offeredTypes` populated, no offer yet) from *confirm this one*
(an offer with its `clientData` and attempt counter).

Five properties of the round trip are worth stating outright, because each one
is a decision that could have gone the other way:

- **It is shared across nodes.** The pending enrolment is the pending sign-in's
  (see [The pending sign-in](#the-pending-sign-in)): the offered types, the
  offer with its server-only `enrolmentData` and the attempts spent. The token
  announces the offered types and the offer's `clientData` publicly and names
  the record; any node finishes what another began.
- **The server names what may be enrolled, not the client.**
  `beginTwoFactorEnrolment` refuses a type that was not in the offer *this token
  was issued with* (`login.error.2fa.enrolment-not-offered`), and the offer was
  built from `decision.offerableMechanisms` narrowed to those that are
  enrollable.
- **A skip must have been permitted by the server.**
  `skipTwoFactorEnrolment` refuses unless the presented — server-signed — token
  says `skippable`, so a client that decides for itself that it may decline
  achieves nothing (`login.error.2fa.enrolment-required`). "Server-signed" is
  load-bearing and is only worth anything because the signature is checked: see
  [Verifying an inbound token](#verifying-an-inbound-token). A JWT's public
  section is plain base64, so without that check the flag would be a claim the
  caller writes.
- **Confirming completes the login outright.** A user who has just derived a
  code from the secret they were handed has demonstrated possession; challenging
  them for a second code a moment later would prove nothing. A wrong code spends
  one attempt and hands the same offer back, exactly as a wrong challenge answer
  does.
- **The deadline is the server's.** A begun offer lapses at its own validity or
  at the end of the enrolment window, whichever comes first; both are kept in
  the pending sign-in, so a client that rewrites the `enrolmentExpiresAt` it is
  shown moves nothing. Past it the pass answers
  `login.error.2fa.enrolment-expired`.

The first factor a user confirms is stored with `isPrimary: true`, so the next
login has something to challenge without anyone having to nominate it.

**No store, but an offer reached anyway?** That cannot happen from pass 1 —
without a store the login is never routed to enrolment. It can happen if a store
is removed between the passes, and `completeTwoFactorEnrolment` answers
`login.error.2fa.enrolment-unavailable` rather than confirming a factor it has
nowhere to put.

### Wiring a second factor

Five steps, all of them in application code, and only the first two are
mandatory:

**1 — Say who owes a factor.** With no `Tom2FAPolicy` installed this is a per-user
flag your `TomAuthenticationService` sets on the principal, naming the one
mechanism that answers for it:

```dart
return TomAuthenticationInfo(
  TomPrincipal(
    user: user,
    authenticated: true,
    requires2FA: user.totpEnrolled,
    twoFactorType: TomTotp2FAService.mechanismType, // 'totp'
    // ...
  ),
  acd,
);
```

Install a [policy](#the-policy-decides) instead as soon as the answer is not
per-user — "everyone in role `admin`", "offer it to anyone but insist for
nobody", "insist, but allow three more logins first". The flags cannot express
any of those; a policy is one bean:

```dart
TomBean.withType<Tom2FAPolicy>(
  TomRole2FAPolicy(
    requirementByRole: const {'admin': Tom2FARequirement.required},
    mechanisms: const [TomTotp2FAService.mechanismType],
  ),
);
```

**2 — Register the mechanism.** A class carrying `@Tom2FAAdaptor('<type>')` and
`@tomReflector` is found automatically the first time the registry is consulted.
A deployment that composes its adaptors explicitly registers them instead:

```dart
Tom2FARegistry.register('webauthn', MyWebAuthnService());
```

Both routes fill the same map; `Tom2FARegistry.registeredTypes` reports it. A
duplicate registration for one type is a `Tom2FAException` at start-up rather
than a surprise at the login that happens to need the other one.

"The first time it is consulted" means the first time the scan can actually
run. A registry consulted before the program's generated reflection has been
initialized logs one informational line and stays armed, so the annotated
adaptors are picked up as soon as reflection arrives rather than being written
off for the life of the process; explicitly registered adaptors resolve the
whole time.

The scan also asks each annotated candidate whether it can run *here*, and
leaves out the ones that cannot — which is why a deployment that mails codes
has to install its `TomEmailService` before the first login, not merely before
the first code. See
[Mechanisms that need something installed](#mechanisms-that-need-something-installed).

**3 — Install an enrolment store**, so users can set a factor up themselves:

```dart
TomBean.withType<Tom2FAEnrolmentStore>(
  TomPersistent2FAEnrolmentStore(TomUserTwoFactorEnrolmentRepository()),
);
```

Skipping this step is a supported choice, not an omission: with no store the
login is only ever *challenged*, never routed to enrolment, and whether a user
has a factor stays the mechanism's own question. Read [Enrolment](#enrolment)
before installing one — it changes what pass 1 means by "this user has a
factor".

**4 — Configure the mechanism.** For the shipped TOTP adaptor, an installed
store already answers where a user's secret lives. What the resolver is still
for is the accounts that predate the store:

```dart
TomTotp2FAService.globalSettingSecretResolver =
    (context) => secretStore.lookup(context.principal.username);
```

That callback is a `TomTotpSecretResolver` — `FutureOr<String?> Function(
Tom2FAContext)`, answering the base32 secret the user's authenticator app was
provisioned with, or `null` when that user has none enrolled.

The adaptor asks the store first and the resolver only when the store has
nothing, which is what lets a deployment migrate one user at a time. With
neither, every TOTP challenge fails with `login.error.2fa.not-enrolled` rather
than accepting anything. Note the secret is read from your own store,
deliberately **not** from `TomUser.attributes` — those are projected into the
token's *public* claims.

For the mailed and texted codes there is no resolver to set: the destination is
already on the user record, and what a deployment supplies instead is the
message the code arrives in — see
[Codes delivered by email or SMS](#codes-delivered-by-email-or-sms).

**5 — Drive it from the client.** Pass 1's result tells the client what
happened; the kernel reads the challenge out of the token for it:

```dart
var result = await api.login(message);
TomBearerAuthentication.setTokens(
  result.authenticationToken,
  result.authorizationToken,
);

var challenge = TomBearerAuthentication.pendingTwoFactorChallenge;
if (challenge != null) {
  // challenge.type / .hint / .attemptsRemaining / .clientData drive the UI
  final code = await promptForCode(challenge);
  // The interim token is the ambient bearer, so the pass-2 call carries it.
  result = await api.loginPass2(message..password = code);
  TomBearerAuthentication.setTokens(
    result.authenticationToken,
    result.authorizationToken,
  );
}
// pendingTwoFactorChallenge == null → the login is complete.
```

The enrolment branch is read from the same token through its own accessor, and
answers the three enrolment passes rather than pass 2:

```dart
var enrolment = TomBearerAuthentication.pendingTwoFactorEnrolment;
if (enrolment != null && !enrolment.hasOffer) {
  // No offer yet: the user picks from result.availableTwoFactorMethods, whose
  // descriptors carry resource keys — never literal names — to render.
  result = await api.beginEnrolment(message..password = chosenType);
  // ... setTokens, then re-read pendingTwoFactorEnrolment
}
if (enrolment != null && enrolment.hasOffer) {
  // enrolment.clientData carries what the user must act on — for TOTP the
  // secret and the otpauth:// URI to scan.
  result = await api.completeEnrolment(message..password = typedCode);
}
// enrolment.skippable → api.skipEnrolment(message) completes the login instead.
```

On a **wrong** code with attempts left, pass 2 answers with
`login.error.2fa.invalid-code` *and a fresh interim token* whose attempt counter
has advanced — so the loop above simply repeats. On a wrong code with no
attempts left, or a lapsed challenge, there is no token and the client must
restart at pass 1.

### Mechanisms that need something installed

Some mechanisms cannot work alone. A mailed code needs a `TomEmailService`, a
texted one needs a `TomSmsService`, and a deployment that installed neither has
no way to send anything — while the adaptors themselves ship annotated, so the
scan finds them in *every* reflected program whether or not anybody asked for
mail.

Left at that, the failure lands in the worst possible place. `registeredTypes`
is the only thing `Tom2FADecision.offerableMechanisms` consults, so an adaptor
that merely *exists* is an adaptor that is *offered*; the user picks `email`,
the login issues the challenge, and the adaptor only then discovers there is
nothing to send through. What it raises is a `Tom2FAException`, which is not
client-throwable — so the user is shown an opaque failure halfway through
signing in, having been offered an option that never could have worked.

An adaptor answers the question in advance by implementing
`Tom2FAPrerequisite`:

```dart
abstract class Tom2FAPrerequisite {
  /// What this deployment did not install, or `null` when the adaptor can run.
  String? get unmetPrerequisite;
}
```

`TomDeliveredCode2FAService` already implements it — its answer is "no
`TomEmailService` is installed, so no `"email"` code could be sent" — so an
adaptor extending that base inherits the behaviour by supplying
`resolveDeliveryService()` and `deliveryServiceType`. Anything else opts in by
implementing the one getter.

**The scan skips; it does not refuse.** A server with no mail relay is a
legitimate deployment, not a broken one, and throwing would make one
uninstalled channel cost that deployment every *other* mechanism it wired —
turning a supported shape into a total 2FA outage. So the candidate is left out
of the registry, the scan carries on, and the reason is logged:

```text
2FA adaptor scan: mechanism "email" (TomEmailCode2FAService) was not registered
because no TomEmailService is installed, so no "email" code could be sent. It
will not be offered to any principal. Install what it needs before the first
login, or remove the mechanism from your policies.
```

The answer is a *reason* rather than a flag for exactly that line's sake. A
mechanism that quietly disappears is the hardest kind of absence to debug —
every lookup answers `null`, which is also what a mechanism nobody ever wrote
answers — so the log names both halves: which mechanism went, and what to
install to get it back.

`Tom2FARegistry.register` is deliberately **not** gated. Naming an adaptor in a
call is asking for it, and a deployment that builds its adaptors before its
collaborators needs that escape; the problem the prerequisite answers is the
*automatic* registration nobody asked for.

**Install collaborators during start-up, before the first login.** The scan
runs once, lazily, and a successful scan is not repeated. An adaptor whose
service is not installed *yet* is indistinguishable from one whose service was
never installed at all, so it is skipped — and the mechanism then stays absent
for the life of the process, however many `TomEmailService` beans arrive
afterwards. Ordering is the deployment's duty; the logged skip is what makes a
mis-ordered start-up a one-line diagnosis rather than a hunt.

### Codes delivered by email or SMS

Two mechanisms ship alongside TOTP: `TomEmailCode2FAService` (`'email'`) and
`TomSmsCode2FAService` (`'sms'`). Both send a one-time numeric code to an
address the user already controls, and both are thin skins over
`TomDeliveredCode2FAService` — code generation, sealing, the constant-time
compare, destination masking, the enrolment round trip and the delivery-failure
rule live there once. A subclass supplies only its channel.

**Wiring.** Install the messaging service the adaptor will use, and write the
templates. Nothing else:

```dart
TomBean.withType<TomEmailService>(TomEmailService(outbox: outbox, texts: texts));
TomBean.withType<TomSmsService>(TomSmsService(outbox: outbox, texts: texts));
```

Install them **before the first login**, not merely before the first code: the
adaptor that finds no service at the moment the registry is scanned is left out
of the registry for the life of the process, and the mechanism is then never
offered. Install one and not the other and you keep exactly the channel you
wired — the two are judged separately. See
[Mechanisms that need something installed](#mechanisms-that-need-something-installed).

```yaml
# The four templates, resource-keyed like all user-facing text (G-RES-1).
email.two_factor_code.subject: "Your ${application} sign-in code"
email.two_factor_code.text: "Your code is ${code}. It expires in ${minutes} minutes."
email.two_factor_enrolment.subject: "Confirm this address"
email.two_factor_enrolment.text: "Enter ${code} to confirm this address."
sms.two_factor_code.text: "${code} is your ${application} code."
sms.two_factor_enrolment.text: "Enter ${code} to confirm this number."
```

Every template is rendered with `code`, `minutes`, `username`, `firstname`,
`lastname` and `application` in scope, whether or not it mentions them — an
unreferenced parameter costs nothing, while a template that wants `${firstname}`
and finds no parameter renders the placeholder.

**Where the destination comes from.** A *confirmed* enrolment first, then the
user record — `TomUser.email` for mail, `TomUser.mobile` then `TomUser.phone`
for SMS. The ordering is the point: an attacker who can edit a profile field
must not thereby redirect the second factor, so a proven address outranks an
asserted one. A user with neither fails the challenge with
`login.error.2fa.not-enrolled` rather than being silently let through.

**What is kept where.** This is the mechanism the split between the token and
the pending sign-in exists for:

| Blob | Contents | Who reads it |
| --- | --- | --- |
| `clientData` (public claims) | the **masked** destination (`a***e@example.com`, `+*******4567`) and the code's length | the client's UI, to prompt |
| `verificationData` (the pending sign-in) | a 16-byte random **salt** and the SHA-256 of `salt + code` | pass 2, to compare |

The code itself appears in neither. It exists in memory long enough to be sent
and is never written down: the interim token the client carries while typing
holds none of it, and a read of the pending sign-in yields a salted hash, not
the code. The accepted answer takes the record, so the code is used once, and
it lapses with the challenge.

**A code that was not sent is not a challenge.** Delivery happens *before* the
challenge spec is built, and synchronously — through
`TomTemplatedMessageService.deliverNow`, which reports the transport's own
outcome, rather than through the outbox. That is a deliberate exception to
"everything goes through the outbox": a one-time code expires with the
challenge, so the outbox's retry budget outlives the message's usefulness and
would only hide that the first attempt failed. A user staring at a prompt for a
code that is never coming cannot tell that from a slow relay, so a failed
delivery fails the login with `login.error.2fa.delivery-failed`. The retry this
message actually wants is the user pressing *resend*, which issues a fresh
challenge with a fresh code.

A missing messaging service is a different fault and reports as one: it raises
`Tom2FAException` (`authentication.2fa.email.no_service` /
`…sms.no_service`), which passes through the delivery wrapper unchanged so that
whoever is on call is not sent to the logs of a relay that was never asked.

**Enrolment is proof of control.** Both adaptors implement
`Tom2FAEnrolmentSupport`. There is no secret to hand over here, so enrolment
sends a code to the destination *on record* and refuses to yield a
`Tom2FAEnrolment` until it comes back — `confirmEnrolment` throws
`login.error.2fa.enrolment-code-invalid` rather than returning something
nullable, so a caller cannot store an unproven address by forgetting a check.
The confirmed destination is stored under a stable `enrolmentId` (the mechanism
type), which makes re-confirmation an upsert — what changing your phone number
should do.

**Sending is paced.** Guessing a code is bounded by the attempt counter;
*asking* for codes is bounded here. Every login that passes the first factor
issues a fresh challenge, and so a fresh mail or a fresh paid text — so without
a pace, one stolen password could flood a phone and run up the deployment's SMS
bill. Before a code is generated, at a challenge and at enrolment alike, the
adaptor claims a send from the `Tom2FASendLimiter`:

- the first code to an address goes out at once;
- each later one in the run must wait twice as long as the one before —
  30 seconds, 1 minute, 2 minutes, … — so a user who lost a text asks again
  half a minute later, while a script asking without pause meets an hour's wait
  after eight sends;
- the wait never exceeds 30 days, and a run that reaches it stays there: one
  code a month to an address nobody is answering;
- **a correct code ends the run** — at login (`verifySubmission`) or at
  enrolment (`confirmEnrolment`) — so a legitimate user's next login starts
  afresh rather than inheriting the wait earlier logins built up. A run also
  lapses after twice the cap with no send.

A send too soon fails the login with `login.error.2fa.send-limit`
(`TomLoginFailure.rateLimited`), carrying `retryAfterSeconds` — the pace is a
fact about the address, so a client may show the wait. The claim is made before
delivery and stands whether delivery succeeds or not: a failed send may still
have been charged, and a free retry would let a failing relay be hammered.
Addresses are paced per channel, and compare without case or surrounding
whitespace. The pace is `sendInterval` (30 s) and `maxSendInterval` (30 days) on
`TomDeliveredCode2FAService`, overridable per adaptor; the record is the
installed `Tom2FASendLimiter`, by default `Tom2FAMemorySendLimiter` — per
process, like the attempt store, so a cluster that wants one pace across its
nodes installs `TomSqlTwoFactorSendLimiter`. It keeps each run in the system
table `tom_two_factor_send`, keyed by a SHA-256 of channel and address — the address
is never stored — with the run's length, its last send, when it lapses and a
revision. A claim reads the run, computes the wait, and records the send with
one conditional statement: an insert a row refuses when there is none, else an
`UPDATE ... WHERE revision = :revision`. Of sends racing on one address, on one
node or on several, one writes the row; the others read the run again and are
told to wait. Its reference migration is
`example/authentication/migrations/system/main/tomcore/[9]-create_tom_two_factor_send.sql`.

**Tuning.** Static settings, per adaptor: `globalSettingCodeDigits` (6),
`globalSettingAttemptsAllowed` (3), `globalSettingChallengeValidity`
(10 minutes for mail, 5 for SMS — a mail may be greylisted; a text is not),
`globalSettingChallengeTemplateKey` / `globalSettingEnrolmentTemplateKey`,
`globalSettingEnrolmentAttemptsAllowed` and `globalSettingEnrolmentValidity`.

### Passkeys (WebAuthn)

`TomWebAuthn2FAService` is the strongest factor the framework ships. A passkey is
a key pair made by an authenticator — a phone's secure enclave, a security key,
a laptop's TPM — whose private half never leaves it. Enrolment stores the public
half; a challenge asks the authenticator to sign a fresh random value together
with the origin the page is on. A phishing page cannot get a usable answer,
because the browser writes the page's *real* origin into what is signed and the
server refuses any other.

```dart
TomWebAuthn2FAService.globalSettingRelyingPartyId = 'example.com';
TomWebAuthn2FAService.globalSettingAllowedOrigins = {'https://app.example.com'};
```

**It is offered only once a relying party is configured.** The RP id is the
registrable domain passkeys are bound to, forever: a guessed one would make
every passkey enrolled under it unusable once the guess is corrected, so an
unset RP id keeps the mechanism out of the registry (`Tom2FAPrerequisite`). The
allowed origins default to `https://<RP id>`; list every origin the login page
is served from, including `http://localhost:…` for development (browsers allow
WebAuthn on `localhost` without TLS) and the `android:apk-key-hash:…` origin of
an Android app.

**What travels.** The challenge's `clientData` carries the W3C request options
under `publicKey` (`TomWebAuthnRequestOptions` in the kernel), and enrolment's
carries the creation options the same way; the challenge itself is kept in the
encrypted half, so the client cannot choose it. The answer comes back through the
same `String` a typed code does — the authenticator's response in its W3C JSON
form, base64url, decoded by `TomWebAuthnAuthenticationResponse.fromSubmission`.

**What is verified**, following WebAuthn Level 2 §7.1 and §7.2, by
`TomWebAuthnVerifier`:

| Check | Registration | Assertion |
| --- | --- | --- |
| client data names the ceremony (`webauthn.create` / `webauthn.get`) | ✓ | ✓ |
| client data carries exactly the challenge this server issued | ✓ | ✓ |
| client data's origin is an allowed origin | ✓ | ✓ |
| authenticator data's RP id hash is SHA-256 of the RP id | ✓ | ✓ |
| user-present flag set; user-verified flag set when verification is `required` | ✓ | ✓ |
| the attested credential id is the response's id, and its COSE key is ES256 or RS256 | ✓ | |
| the signature over authenticator data and SHA-256 of the client data verifies | | ✓ |
| the signature counter rose, whenever either it or the stored one is non-zero | | ✓ |
| the user handle, when returned, is this user's | | ✓ |

A counter that does not rise means two copies of the credential exist, and the
login is refused. Synced passkeys report `0` every time, which is accepted. The
new counter is written back to the enrolment after every successful login.

**Attestation is not verified, deliberately.** The creation options request
attestation `none`, and a statement that arrives anyway is not checked.
Attestation answers *which model of authenticator* made a credential — useful
to a deployment that admits only certified hardware keys, and a certificate
trust store to maintain for everyone else. The server trusts what the credential
signs, never what it claims to be, which is what every consumer passkey provider
expects.

Each passkey is its own enrolment (`webauthn:<credential id>`), so a user may
hold one per device and any of them answers a challenge; creating a second for a
credential the user already has is excluded by the creation options. A
registration that fails any check refuses the confirmation with
`login.error.2fa.webauthn-registration-invalid`; an assertion that fails is a
wrong answer and spends an attempt, like a wrong code.

`TomWebAuthnSoftwareAuthenticator` makes real P-256 key pairs, CBOR and
signatures in memory, so a suite drives the whole mechanism without a browser.
Its private key lives in the process and its "user verification" is a flag: it
proves nothing about anyone, and is for tests and bring-up only.

### Passkey sign-in without a username

A passkey can carry the whole sign-in, not only the second factor. Two things
make that safe: the passkey is **discoverable** (made with a required resident
key, so the authenticator finds it without the server naming it), and it is used
with **user verification required** — the device and its PIN or biometric, two
factors in one answer. `TomPasskeySignIn` registers such passkeys and issues the
request options; `TomPasskeyAuthenticationService` verifies the answer.

```dart
// Once, at start-up: passkeys in front of the password service.
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomPasskeyAuthenticationService(directory: myAccounts, delegate: myPasswords);

// A signed-in user registers a sign-in passkey.
final offer = await TomPasskeySignIn.beginRegistration(context);
// ... the browser answers offer.clientData['publicKey'] with create() ...
await TomPasskeySignIn.confirmRegistration(context, offer, answer);

// The sign-in page, before anyone typed anything.
final options = await TomAuthenticationServer().beginPasskeySignIn();
// ... the browser answers options with get(), offering the passkeys in the
// username field's autofill (conditional mediation) ...
final result = await TomAuthenticationServer().authenticatePasskey(
  TomAuthenticationMessage()..password = answer,
);
```

**What the request options say.** No allowed credentials — the authenticator
offers every discoverable passkey it holds for the relying party; user
verification required; and `mediation: conditional`, which the kernel's
`TomWebAuthnRequestOptions` carries beside the public-key options and
`tom_core_flutter`'s web binding passes on the `navigator.credentials.get` call.
`TomWebAuthnPlatform.isConditionalMediationAvailable` tells a page whether the
browser offers that autofill; one that does not shows a passkey button.

**What the service checks**, beyond everything the second factor checks:

- the challenge the browser signed was issued by `beginPasskeySignIn` and is
  spent now (`TomPasskeyChallengeStore`, a map in this process by default, or
  `TomSqlPasskeyChallengeStore`, which keeps the challenges in
  `tom_key_challenge` under the kind `passkey` and spends one by a single
  `DELETE`, so a challenge issued by one node is answered on another), so an
  answer works once;
- the credential, found by its id through the enrolment store's
  `Tom2FAEnrolmentLookup`, was registered for sign-in, and the answer names its
  user handle;
- the user-verified flag is set;
- the account the deployment's `TomExternalIdentityDirectory` answers for the
  registered username is the account that registered the passkey, so a username
  given to someone else does not inherit it.

Every refusal is `login.error.passkey.invalid`, whichever check failed. The
login completes without a second-factor challenge
(`TomAuthenticationInfo.secondFactorSatisfied`). A sign-in passkey is stored as
an ordinary `webauthn` enrolment, so it also answers a passkey second factor.

### Sign-in with a device's own key

A device — an app installation, a command-line client, a server of another
party — can sign in with a key pair it made itself and never hands out: the
server issues a single-use challenge, the device signs it, and the server
verifies the signature with the public key the **application** says the device
holds. No password and no username. The application decides which keys exist,
by implementing `TomDeviceKeyDirectory`:

```dart
class MyDeviceKeys implements TomDeviceKeyDirectory {
  @override
  Future<TomDeviceKey?> lookup(String keyId) async {
    final device = await devices.find(keyId);     // the application's own list
    if (device == null) return null;
    return TomDeviceKey(
      keyId: keyId,
      publicKey: device.publicKey,                // raw, in the algorithm's encoding
      algorithm: device.algorithm,                // e.g. TomSignatures.ed25519
      principal: device.principal,                // an authenticated principal
      acd: device.accessControl,
      tenant: device.tenant,                      // the token's tenant claim
      revoked: device.revoked,
    );
  }
}

// Once, at start-up: device keys in front of the password service.
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomKeyChallengeAuthenticationService(
      directory: MyDeviceKeys(),
      delegate: myPasswords,
    );
```

**The ceremony.**

1. The device asks `TomAuthenticationServer.beginKeyChallenge(keyId)`
   (`TomKeyChallengeAuthentication.beginChallenge`): 32 random bytes, base64url,
   answerable for `TomKeyChallengeAuthentication.globalSettingChallengeValidity`
   (two minutes) and recorded for that key id. A challenge is issued for any key
   id, so asking tells nobody which keys exist; an empty key id, or one longer
   than 191 characters, is refused with `login.error.device-key.invalid-key-id`.
2. The device signs `TomKeyChallenge.message` —
   `tom-key-challenge-v1\n<keyId>\n<challenge>`, UTF-8
   (`TomKeyChallengeAuthentication.messageOf`) — so a signature made for anything
   else, or for another key, never answers.
3. It sends `{"keyId", "challenge", "signature"}` (`TomKeyChallengeCredential`,
   the signature base64url) as the password of
   `TomAuthenticationServer.authenticateKeyChallenge`.

**What the service checks**, in this order: the challenge is spent — it was
issued, for this key id, and has not lapsed or been answered; the directory knows
the key and it is not revoked; the signature verifies under the key's algorithm
(`TomSignatures`). Every refusal is `login.error.device-key.invalid`, whichever
check failed; the reason goes to the log. The login then completes as every
login does (`_completeLogin`): the principal's tenant is the key's, written into
the token's `tenant` claim, and a login inside another tenant is refused with
`login.error.tenant-mismatch`. The 2FA policy decides whether a second factor is
owed, as for a password; `satisfiesSecondFactor: true` makes the device key
complete the login on its own. Any other credential goes to `delegate`; without
one it is refused with `login.error.device-key.credential-not-supported`.

**Algorithms.** Whatever tom_crypto's `TomSignatures` has registered:

| Name | Provided by |
| --- | --- |
| `ed25519` | built in, pure Dart |
| `ml-dsa-65` | package `tom_core_pqc` (`TomPqcSignatures.install()`) |
| `ml-dsa-65-ed25519` | package `tom_core_pqc`; the composite of RFC 10073, both halves must verify |

ML-DSA-65 comes from `tom_pqc`, which compiles C code through a build hook; a
package with a build hook makes a program unbuildable with `dart compile exe`,
so the post-quantum algorithms are a package of their own, and a server that
accepts them is built with `dart build cli`. An application may register an
algorithm of its own (`TomSignatures.register`). A key whose algorithm is not
registered never verifies.

**Where challenges live.** `TomKeyChallengeStore`: by default a map in this
process (`TomMemoryKeyChallengeStore`). On several nodes the answer must reach
the node that issued its challenge, unless the deployment installs
`TomSqlKeyChallengeStore` as a bean
(`TomBean.withType<TomKeyChallengeStore>(TomSqlKeyChallengeStore(datasource))`),
which keeps the challenges — and the nonces of signed requests — in the system
table `tom_key_challenge`, spent by one `DELETE` so two answers racing on one
challenge cannot both win. Its reference migration is
`example/authentication/migrations/system/main/tomcore/[4]-create_tom_key_challenge.sql`.
The passkey sign-in challenges of `TomSqlPasskeyChallengeStore` live in the
same table under the kind `passkey`, with `-` as the key id (a passkey
challenge names no key until it is answered).
`TomSqlAuthenticationStores.install(datasource)` installs this store, the
passkey challenge store, the TOTP step store, the attempt store, the send
limiter and the workload replay guard in one call; each `withType`
refuses a store already installed.

| Column | Type | Meaning |
| --- | --- | --- |
| `kind` | `VARCHAR(16)` | `challenge` or `nonce` |
| `key_id` | `VARCHAR(191)` | The key it belongs to |
| `token` | `VARCHAR(191)` | The challenge or the nonce |
| `not_after` | `DATETIME(6)` | When it lapses; keyed, for the sweep every hundredth write runs |

The primary key is `(kind, key_id, token)`.

### Requests signed with a device's key

A client without a session can sign every request instead. This is **off until
installed**:

```dart
TomKeySignedRequests.install(
  TomKeySignedRequests(directory: MyDeviceKeys()),  // maxSkew: 5 minutes
);
```

Then `tomDefaultAuthenticationMiddleware` reads the `X-Tom-Key-Signature`
header of a request that presents no other credential — no bearer token, no
session cookie, no API key:

```text
X-Tom-Key-Signature: keyId=<id>;time=<ISO 8601>;nonce=<up to 128 chars>;signature=<base64url>
```

The signature is over `TomKeySignedRequests.messageOf`: the lines
`tom-key-request-v1`, the key id, the method in upper case, the path with its
query as sent, the time as in the header, the nonce, and the base64url SHA-256
of the body. A request is accepted when the key is known and not revoked, the
signature verifies, the time is within `maxSkew` of the server's, and the nonce
has not been used by that key within the window (`TomKeyChallengeStore.claimNonce`)
— so a captured request cannot be sent again, and a changed body, path, query or
method does not verify. It then runs as the key's principal, in the key's tenant
(the tenant tenancy resolution reads, as a token's claim). The body is read for
the signature and handed on as read.

A refused signature leaves the request **unauthenticated**, with the reason in
the log, as a refused API key does; what it may then reach is the access
control's decision.

### An application's own credentials

A protocol that carries its own credentials resolves its principal and tenant
before the handler through a request authenticator:

- a session token under the application's own `Authorization` scheme;
- a bearer that is not a JWT this deployment issued (an instance token);
- a signature over the JSON body (a signed request object).

**Off until installed:**

```dart
TomRequestAuthenticators.install([
  SessionTokens(store),   // Authorization: App <token>
  SignedRequests(keys),   // {..., signature} in the body
]);
```

`tomDefaultAuthenticationMiddleware` asks them, **in order**, about a request
nothing else authenticated — after the JWT (or session cookie), the API key,
the key-signed request and the client certificate. A JWT of this deployment
(an expired one, kept for a refresh endpoint, included) and a path an endpoint
claims (`TomEndpointCredentials`) are never theirs; a header of another
scheme, or a bearer that is no JWT of this deployment, is.

Each answers one of three things:

| Answer | Meaning | What happens |
| --- | --- | --- |
| `null` | Not its credentials | The next one is asked; with none left the request goes on unauthenticated |
| `TomRequestAuthenticated(principal)` | Its credentials, verified | The request runs as `principal`, in its `tenant` — through `TomTenancy.resolveRequest` as a token's claim, so `TomTenantContext` is set before the handler |
| `TomRequestAuthenticationRefused(...)` | Its credentials, not verified | Answered at once with its `status`, its `body` (the protocol's own error) or `{error, message, details}`, and its `headers` — no handler runs |

```dart
final class SessionTokens extends TomRequestAuthenticator {
  SessionTokens(this.store);
  final SessionStore store;

  @override
  bool readsAuthorizationScheme(String scheme) => scheme == 'app';

  @override
  Future<TomRequestAuthentication?> authenticate(
    Request request,
    TomRequestBody body,
  ) async {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('App ')) return null;
    final session = await store.find(header.substring(4));
    if (session == null) {
      return const TomRequestAuthenticationRefused(
        errorKey: 'app.session_unknown',
        message: 'Sign in again.',
        body: {'op': 'error', 'kind': 'auth', 'reason': 'session_unknown'},
      );
    }
    return TomRequestAuthenticated(session.principal); // roles, tenant
  }
}
```

An authenticator that verifies a signature over the body reads it through
`TomRequestBody` (`bytes()`, `text()`) — never `request.read()` — and the
handler still reads the whole body. `readsAuthorizationScheme` names the
schemes it reads (lower case, `bearer` for a non-JWT bearer), so such a header
is not logged as one the server cannot read.

Endpoints then declare their access as for any principal —
`@TomAuthenticatedAccess()`, `@TomRoleAccess(['device'])` over the roles the
authenticator gave; a request that stays unauthenticated, or holds another
role, meets that check (a bare `404`).

### Workloads admitted by their cloud identity

A machine or service running in a cloud signs in, or authenticates each
request, by the identity its platform gives it — an AWS IAM principal or EC2
instance, a Google service account, an Azure managed identity, a Kubernetes
service account. Nothing is handed out to it: the platform vouches, and the
application maps the identity it vouches for to a principal and a tenant
(`workload_identity_sign_in.dart`).

```dart
final workloads = TomWorkloadIdentityAuthentication(
  verifiers: [
    TomAwsCallerIdentityVerifier(serverId: 'vault.example.com'),
    TomKubernetesTokenVerifier(
      issuer: 'https://oidc.cluster.example.com',
      audiences: {'vault.example.com'},
      namespaces: {'tsm'},
    ),
  ],
  policy: const TomWorkloadIdentityRules([
    TomWorkloadIdentityRule(
      platform: TomWorkloadPlatform.aws,
      account: '123456789012',
      principal: 'arn:aws:sts::123456789012:assumed-role/tsm-*',
      username: 'aws-{attribute:roleName}',
      roles: ['gateway'],
      tenant: 'acme',
    ),
    TomWorkloadIdentityRule(
      platform: TomWorkloadPlatform.kubernetes,
      account: 'tsm',
      username: 'k8s-{attribute:serviceAccount}',
      roles: ['workload'],
      tenant: 'acme',
    ),
  ]),
);
TomRequestAuthenticators.install([workloads]);            // per request
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomWorkloadIdentityAuthenticationService(
      authentication: workloads,
      delegate: myPasswords,
    );                                                    // as a login
```

**The proofs** are checked by `tom_core_cloud_credentials`' verifiers, one per
platform, each answering a `TomWorkloadIdentity` (platform, account,
principal, attributes, until when, single use): AWS's signed
`GetCallerIdentity` request (`TomAwsCallerIdentityVerifier`, the caller's
proof made by `TomAwsIdentityProof.create`) or instance identity document
(`TomAwsInstanceIdentityVerifier`), Google identity tokens
(`TomGcpIdentityTokenVerifier`), Azure managed-identity tokens
(`TomAzureManagedIdentityVerifier`), Kubernetes service-account tokens by the
cluster's issuer or the TokenReview API (`TomKubernetesTokenVerifier`). Their
checks — audience, issuer, account, namespace, expiry, replay, the server a
signed request names — are that package's guide.

**The policy decides.** A `TomWorkloadIdentityPolicy` answers a
`TomWorkloadAdmission` — the principal, its access control and its tenant — or
nothing. `TomWorkloadIdentityRules` asks its `TomWorkloadIdentityRule`s in
order: the platform; account and principal patterns (`*`, a prefix ending in
`*`, or exact); attribute patterns; the username (`{account}`, `{principal}`,
`{attribute:<name>}`, by default the identity's key
`<platform>:<account>:<principal>`); the roles; the tenant.

**A single-use proof is spent once per cluster.** AWS's signed request stays
valid for its five-minute window, so its verifier claims it in a
`TomWorkloadReplayGuard` under `aws:<signature>` and refuses it the second time,
before STS is asked. The verifier's default guard is a map in its process: in a
cluster, a proof one node accepted could be presented to another within its
window and accepted there too, because the server id signed into it binds it to
the deployment, not to a node. `TomSqlWorkloadReplayGuard` keeps the spent
proofs in the system table `tom_workload_proof`: `claim` is one insert whose
primary key is the proof id, a conflict read as refused, and a record whose
`not_after` passed is taken over by one conditional `UPDATE`, so it never
refuses; every hundredth claim sweeps the lapsed rows (`expire`). Install it as
the bean of `TomWorkloadReplayGuard` — `TomSqlAuthenticationStores.install`
does — and build the verifier with the resolved guard:

```dart
TomSqlAuthenticationStores.install(datasource);
final aws = TomAwsCallerIdentityVerifier(
  serverId: 'vault.example.com',
  replayGuard: TomWorkloadReplayGuards.resolve(),
);
```

`TomWorkloadReplayGuards.resolve()` answers the process-wide
`TomWorkloadReplayGuards.shared` when nothing is installed. Its reference
migration is
`example/authentication/migrations/system/main/tomcore/[10]-create_tom_workload_proof.sql`.

| Column | Type | Meaning |
| --- | --- | --- |
| `proof_id` | `VARCHAR(191)` | The id the verifier claims the proof under (`aws:<signature>`); primary key |
| `not_after` | `DATETIME(6)` | When the proof can no longer verify; a record past it refuses nothing |

**Results are cached** by the proof's SHA-256 until the identity's
verification lapses — at most `maxCacheFor` (fifteen minutes), for at most
`maxCacheEntries` proofs — so a token presented on every request is verified
once. A single-use proof, AWS's signed request, is never cached: its verifier
refuses it the second time. `clearCache()` forgets them when the policy
changes.

**Per request**, `Authorization: Workload <platform> <proof>` runs as the
admitted principal in its tenant; a refused proof is answered 401 with
`WWW-Authenticate: Workload`, a platform that could not be asked 503.

**As a login**, `TomAuthenticationServer.authenticateWorkloadIdentity` takes
the proof as the message's password
(`TomWorkloadIdentityCredential.toSubmission()`, `{"platform", "proof"}`); the
login completes as every login does, the tenant in the token's claim, and the
proof satisfies the second factor (`satisfiesSecondFactor`) — a workload has
none to give. Every other credential goes to `delegate`.

**One refusal.** A proof that does not verify and an identity the policy does
not admit are both `login.error.workload-identity.invalid`, so the answer does
not tell which; the reason goes to the log.
`login.error.workload-identity.unavailable` means STS, a key set or the
TokenReview API could not be asked: the same proof may pass later.

### TOTP codes are single use

A TOTP code is valid for its time step, and the verifier accepts the steps
either side of now as well. Without a record of what was used, one code would
sign in as often as it is presented for about a minute and a half. RFC 6238
§5.2 forbids that, and `TomTotpStepStore` records the step each account last
signed in with: a code is accepted only for a later step. The same code is
refused the second time, and so is an older code of the window once a newer one
signed in. The code that confirms an enrolment is spent the same way.
`TomMemoryTotpStepStore` is the per-process default; a cluster installs
`TomSqlTotpStepStore`, which keeps the record in the system table
`tom_totp_step` — one row per account (its tenant-qualified principal id), the
step and when it leaves the window. A claim is an insert that a row of the
account refuses, then one conditional `UPDATE ... WHERE step < :step OR
not_after <= :now`: one row written means the code is the first of its step, so
two requests racing with one code cannot both sign in, on one node or on two.
Every hundredth claim sweeps the lapsed rows (`expire`). Its reference
migration is
`example/authentication/migrations/system/main/tomcore/[7]-create_tom_totp_step.sql`.
`TomSqlAuthenticationStores.install(datasource)` installs it together with the
shared attempt store, send limiter, passkey and device-key challenge stores and
the workload replay guard.

### Recovery codes

`TomRecoveryCodes.regenerate(context)` makes a set of ten codes
(`ABCD-EFGH-IJKL-MNOP`, 80 random bits each), stores their SHA-256 hashes as the
user's `recovery_code` enrolment in place of any earlier set, and returns the
codes — the only time they exist in plain text. A user whose phone or security
key is lost answers the pending challenge with one through
`TomAuthenticationServer.authenticateRecoveryCode`: the same token checks and
attempt counting as the challenged factor, and the code is removed when it signs
in. Case, spaces and hyphens do not matter. The recovery set is never the factor
a login is challenged for. Its storage, `TomOneTimeCodeSet`, also keeps the
key-recovery one-time passwords (`TomKeyRecoveryCodes`, see
[Key-recovery sessions](#key-recovery-sessions)).

### Password peppers

tom_crypto's `TomPasswordPeppers` mixes a secret key into every password
before Argon2 (HMAC-SHA256 of the password under the key), and every hash
records the version of the key it was made with (`…;utf8-nfkc;pepper=2`). A
stolen table of hashes cannot be guessed against without the key, which the
database never holds. `TomServer.start()` installs the keys from two
configuration keys, unless the application installed its own:

```yaml
passwordPeppers:
  1: secret:vault:secret/data/tom/peppers#v1
  2: secret:vault:secret/data/tom/peppers#v2
passwordPepperVersion: 2
```

Each value's UTF-8 bytes are the key — at least 16 of them — and a value is
usually a `secret:` reference that tom_core_secrets resolves like every other
secret of the configuration. Rotating the key means adding a version and
making it current: a hash made under an older version keeps verifying under
its own key, and `TomPasswordHasher.verifyAndRehash` hashes it again under the
current one at the next sign-in, so no stored password is invalidated. A
version can be removed once no stored hash names it; a hash naming a version
whose key is gone fails with tom_crypto's
`password.error.unknown_pepper_version` instead of reading as a wrong
password. `TomPasswordPepperConfiguration.installFromConfiguration` refuses a
malformed configuration at start:

| Key | Raised when |
| --- | --- |
| `configuration.password_peppers.incomplete` | `passwordPeppers` without `passwordPepperVersion`, or the other way round |
| `configuration.password_peppers.not_a_map` | `passwordPeppers` is not a map of versions to keys |
| `configuration.password_peppers.invalid_version` | A version in `passwordPeppers` is not a whole number |
| `configuration.password_peppers.key_too_short` | A key has fewer than 16 bytes |
| `configuration.password_peppers.unknown_version` | `passwordPepperVersion` names a version `passwordPeppers` has no key for |

### Native password hashing and token signing

Argon2 (pointycastle), RS256 signing and verification and ES256 signing
(dart_jsonwebtoken), and ES256 verification (tom_crypto's `TomEcdsa`, the
signature exactly `r || s`) run in pure Dart unless a server installs native
implementations behind tom_crypto's seams —
`TomPasswordHasher.globalSettingArgon2Engine` and `TomJws.globalSettingSigner`.
Package `tom_core_native_crypto` installs libsodium's Argon2id and BoringSSL's
RS256/ES256 with one call, `await TomNativeCrypto.install()` at the start of
`main`.

Measured on an Apple Silicon core: a password verification at tom_crypto's
default (64 MiB, two passes, one lane) takes about 60 ms natively against
about 600 ms in Dart; an RS256 signature with a 3072-bit key 1.5 ms against
5.2 ms; an ES256 signature 0.044 ms against 4.5 ms. Tokens are minted through
the signer (`TomServerJwtToken.getJWT` signs through `TomJws.algorithm`), and
`verifyBearerToken` asks `TomJws.verifySignature` first: when the signer
verifies the signature, the server checks the issuer and the audience as
`JWT.verify` checks them; when it declines (HS256, another algorithm), `JWT.verify`
checks everything in Dart. Hashes and tokens are the same either way.
`TomServer.start()` logs which implementation is in use
(`Password hashing: native; RS256/ES256 token signing: native.`), then — when
`installJwtSigning` installed the keys — proves them: `selfTestJwtSigning`
signs a probe token with the signing key through that signer and verifies it,
logging `Token signing self-test passed: RS256, native.` (`verify only` for a
server without a signing key). A key the signer refuses, or whose public half
does not verify its signatures, stops the start with
`jwt.signing.self_test_failed` instead of failing every login. An RSA key's
public half is derived with tom_crypto's `RsaKeyHelper.publicKeyOf`, so a key
file written by OpenSSL 3 (its private exponent reduced modulo λ(n)) publishes
and verifies with its true exponent. The native
libraries ship through build hooks, so such a server is built with
`dart build cli`; tom_core_server itself has no native dependency.

### How a mechanism names itself

A user choosing between second factors reads words: *Authenticator app*,
*Code by email*. Those words are **never** in the adaptor. Every
`Tom2FAService` supplies a `Tom2FAMethodDescriptor` instead, which is four
strings — an identifier and three resource keys:

```dart
@override
Tom2FAMethodDescriptor get descriptor =>
    Tom2FAMethodDescriptor.scoped('webauthn');
```

`scoped(type)` derives all three keys under the one scope
(`Tom2FAMethodDescriptor.resourceScope`, `'two_factor'`), so a resource bundle
can be searched by prefix and no adaptor has to spell the convention out:

| Field | For `scoped('webauthn')` | Rendered as |
| --- | --- | --- |
| `type` | `'webauthn'` | Not shown — the key the client sends back |
| `displayNameKey` | `two_factor.webauthn.name` | The option's label |
| `descriptionKey` | `two_factor.webauthn.description` | The sentence under it |
| `iconKey` | `two_factor.webauthn.icon` | Whatever the client's icon set calls it |

The unnamed constructor exists for a mechanism whose keys do not follow the
convention — a deployment fitting an adaptor into an existing resource
bundle — but `scoped` is the one to use.

**Why the descriptor sits on the service and not on the registry.** Only the
mechanism knows what it is called. A registry that held the descriptions would
have to be edited every time an adaptor was added, which is the exact coupling
the adaptor contract exists to remove. Deriving it the other way costs nothing
and cannot drift: `Tom2FARegistry.availableMethods` maps the registered adaptors
to their descriptors, and `enrollableMethods` does the same for the subset that
implements `Tom2FAEnrolmentSupport`. A mechanism that is not registered is not
describable, and one that is registered describes itself without anyone
remembering to list it.

Both catalogs are the same for every principal. Narrowing them to *this* user's
permitted mechanisms is `Tom2FADecision.offerableMechanisms`' job — that needs
the policy's answer, and a registry has no principal to ask about. What reaches
the client is narrower still: `TomAuthenticationResult.availableTwoFactorMethods`
carries the descriptors of exactly the types the enrolment offer named, looked
up from the registry at the moment the result is built rather than carried in
the token, so a token minted before a mechanism's resource keys were corrected
cannot keep handing out the old ones.

### Writing your own mechanism

For another *delivered* channel — a push notification, a voice call — extend
`TomDeliveredCode2FAService` and supply the things that differ. The type
argument is the service the channel sends through, which is also what makes the
mechanism [skippable when nobody installed
one](#mechanisms-that-need-something-installed):

```dart
@tomReflector
@Tom2FAAdaptor('push')
class MyPushCode2FAService
    extends TomDeliveredCode2FAService<MyPushGateway> {
  @override
  String get type => 'push';

  // Resolved per call, never held in a field: the registry builds the adaptor
  // before a deployment has necessarily finished installing its beans, so a
  // captured service would be captured as null and stay that way.
  @override
  MyPushGateway? resolveDeliveryService() {
    final installed = TomBean.getBeanByType(MyPushGateway);
    return installed is MyPushGateway ? installed : null;
  }

  // A Type, not a name, so the "install this" diagnostics survive a rename.
  @override
  Type get deliveryServiceType => MyPushGateway;

  // From your own store, not TomUser.attributes — those are projected into the
  // token's public claims.
  @override
  String? destinationOnRecord(Tom2FAContext context) =>
      deviceTokens[context.principal.username];

  @override
  String maskDestination(String destination) => '***${destination.substring(
        destination.length - 4,
      )}';

  @override
  Future<void> deliver(
    Tom2FAContext context, {
    required String destination,
    required String code,
    required String templateKey,
    required Duration validity,
  }) =>
      // requireDeliveryService() rather than the field: it throws a named,
      // logged Tom2FAException if the gateway was uninstalled after the scan.
      // The send itself throws if the gateway refuses — which is what makes the
      // challenge fail instead of a code silently never arriving.
      requireDeliveryService().send(
        destination,
        text: myTexts.text(
          '$templateKey.text',
          locale: localeFor(context),
          parameters: templateParameters(
            context,
            code: code,
            validity: validity,
          ),
        ),
      );
  // ... plus the seven getters naming digits, attempts, validity and templates.
}
```

The salted seal, the constant-time compare, the enrolment round trip and the
delivery-failure rule all come with the base — which is the point of extending
it rather than reimplementing them.

For a mechanism that is *not* a delivered code — a hardware key, a push
approval the user taps rather than reads — implement `Tom2FAService` directly:

```dart
@tomReflector
@Tom2FAAdaptor('webauthn')
class MyWebAuthnService implements Tom2FAService {
  @override
  Tom2FAMethodDescriptor get descriptor =>
      Tom2FAMethodDescriptor.scoped('webauthn'); // two_factor.webauthn.*

  @override
  Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context) async {
    final nonce = _randomNonce();
    return Tom2FAChallengeSpec(
      hint: _credentialLabel(context.principal),
      clientData: {'challenge': nonce},   // public; the browser signs it
      verificationData: {'challenge': nonce}, // encrypted; server-only
      validity: const Duration(minutes: 5),
    );
  }

  @override
  Future<bool> verifySubmission(
    Tom2FAContext context,
    Tom2FASubmission submission,
  ) async => _verifySignature(
        context.principal,
        signature: submission.submitted,
        expectedChallenge: submission.verificationData['challenge'] as String,
      );
}
```

Three rules make the rest of the flow work:

- **A descriptor names the mechanism in resource keys, never in literal text** —
  see [How a mechanism names itself](#how-a-mechanism-names-itself). Implement
  `Tom2FAEnrolmentSupport` as well if the mechanism can be *set up* through a
  login and not only verified; see [Enrolment](#enrolment).
- **The two blobs are yours; the framework never looks inside either.**
  `clientData` travels in the token's **public** claims, for your own client
  UI. `verificationData` is kept in the pending sign-in on the server, for your
  own `verifySubmission`. Anything a client must not see goes in the second one —
  and if a client could compute the answer from what you put in the first one,
  the mechanism is broken.
- **Adaptors must be stateless between the two calls.** Pass 1 and pass 2 may
  run in different isolates or on different server instances. Anything you need
  to remember belongs in `verificationData`; a field on the adaptor will not be
  there. The two shipped families sit at the ends of that range:
  `TomTotp2FAService` stores nothing at all, re-resolving the secret on pass 2
  so it never travels, while `TomDeliveredCode2FAService` has nothing to
  re-derive from and therefore stores a salted hash of the code — which is what
  `verificationData` was designed for.

Expiry, the attempt counter and adaptor dispatch are generic and handled once in
`TomAuthenticationServer`; a mechanism never implements them.

### Outcomes

| Key | Meaning | Token returned |
| --- | --- | --- |
| *(none — success)* | The factor verified | The completed pair |
| `login.error.2fa.invalid-code` | Wrong answer, attempts remain | A re-issued interim token |
| `login.error.2fa.attempts-exhausted` | Wrong answer, no attempts left | None — restart at pass 1 |
| `login.error.2fa.expired` | The challenge lapsed | None — restart at pass 1 |
| `login.error.2fa.challenge-already-answered` | This interim token has been answered before — a replay, or an honest double-submit — or its pending sign-in was already taken by an accepted answer | None; the answer that spent it already returned the token to continue with |
| `login.error.2fa.no-challenge` | No interim token was presented, it carries none, or it names no pending sign-in | None |
| `login.error.2fa.unsupported-mechanism` | No adaptor registered for the mechanism | None |
| `login.error.2fa.not-enrolled` | Nothing to challenge against: no TOTP secret resolves, or no address is on record for a delivered code | None |
| `login.error.2fa.delivery-failed` | A delivered code could not be handed to its transport, so no challenge was issued | None |
| `login.error.2fa.send-limit` | A code was sent to this address too recently; `retryAfterSeconds` says how long to wait. Nothing was sent | None |
| `login.error.2fa.no-destination` | Enrolment was begun for a delivered code with no address on record to confirm | None |
| `login.error.2fa.enrolment-code-invalid` | The confirmation code did not match the one just sent; nothing is stored | A re-issued offer, until attempts run out |
| `login.error.2fa.enrolment-offer-invalid` | The enrolment offer is unusable — no destination for a delivered code, or a confirmation of a pending sign-in on which nothing was begun | None |
| `login.error.2fa.webauthn-registration-invalid` | The authenticator's registration response failed a check — another challenge, origin, ceremony or RP id, an unverified user where verification is required, or a key this server cannot verify with; nothing is stored | A re-issued offer, until attempts run out |

The enrolment passes add their own, all of them from
`TomAuthenticationServer` rather than from a mechanism:

| Key | Meaning | Token returned |
| --- | --- | --- |
| `login.error.2fa.no-enrolment` | No interim token was presented, or the one presented carries no pending enrolment. This is what stops the enrolment passes from being an unauthenticated way to attach a factor to an account | None |
| `login.error.2fa.enrolment-not-offered` | The chosen mechanism was not among the types *this token* was issued offering | None |
| `login.error.2fa.unsupported-mechanism` | No **enrollable** adaptor is registered for the chosen mechanism, or none of the permitted mechanisms can be enrolled here | None |
| `login.error.2fa.enrolment-unavailable` | There is no `Tom2FAEnrolmentStore`, so a confirmed factor could not be recorded | None |
| `login.error.2fa.enrolment-expired` | The offer lapsed (default 10 minutes), or the pending sign-in's enrolment window did (default 15 minutes) | None — restart at pass 1 |
| `login.error.2fa.enrolment-attempts-exhausted` | The confirmation was wrong once too often | None — restart at pass 1 |
| `login.error.2fa.enrolment-already-answered` | This offer token has been answered before | None; the answer that spent it already returned the token to continue with |
| `login.error.2fa.enrolment-required` | A skip was attempted on an offer the server did not mark skippable | None |

Recovery codes and passkey sign-in add these:

| Key | Meaning | Token returned |
| --- | --- | --- |
| `login.error.2fa.no-enrolment-store` | Recovery codes or a sign-in passkey were to be stored, and no `Tom2FAEnrolmentStore` is installed | None |
| `login.error.passkey.invalid` | A passkey sign-in was refused — an unknown or spent challenge, a credential not registered for sign-in, another user handle, no user verification, a signature that does not verify, or an account that is not the one that registered it. One key for all, so the answer does not tell which check failed | None |
| `login.error.passkey.not-configured` | A passkey sign-in or sign-in registration was begun with no relying party id | None |
| `login.error.passkey.no-lookup` | The installed enrolment store cannot find an enrolment by its id (`Tom2FAEnrolmentLookup`) | None |
| `login.error.passkey.credential-not-supported` | A `TomPasskeyAuthenticationService` without a delegate was handed a credential that is not a passkey | None |
| `login.error.device-key.invalid` | A device-key sign-in was refused — a malformed answer, a challenge that is unknown, lapsed, used or another key's, an unknown or revoked key, an algorithm that is not registered, or a signature that does not verify. One key for all, so the answer does not tell which check failed | None |
| `login.error.device-key.invalid-key-id` | A challenge was asked for an empty key id or one longer than 191 characters | None |
| `login.error.device-key.credential-not-supported` | A `TomKeyChallengeAuthenticationService` without a delegate was handed a credential that is not a device key's answer | None |
| `login.error.workload-identity.invalid` | A workload's proof was refused, or its identity is not admitted by the policy — a malformed submission, no verifier for the platform, a proof that does not verify, or a policy that admits nobody for it. One key for all | None |
| `login.error.workload-identity.unavailable` | A workload's proof could not be checked: STS, a key set or the TokenReview API could not be reached | None |
| `login.error.workload-identity.credential-not-supported` | A `TomWorkloadIdentityAuthenticationService` without a delegate was handed a credential that is not a workload's proof | None |

A wrong code is an ordinary outcome and yields a failed
`TomAuthenticationResult`. A *mis-wired deployment* is a `Tom2FAException`
instead, raised at registration with `clientThrow: false` so it surfaces in the
server log rather than to a caller. These three are the keys a deployment is
likeliest to meet first, because they fire at wiring time — before any user has
typed anything:

| Key | Meaning |
| --- | --- |
| `authentication.2fa.duplicate_adaptor` | A *different* adaptor is already registered for the mechanism. Re-registering the identical instance is a no-op, so a double boot is harmless. Raised by `Tom2FARegistry.register` |
| `authentication.2fa.adaptor_instantiation_failed` | An annotated class could not be constructed: its unnamed no-argument constructor threw, or it has none |
| `authentication.2fa.adaptor_does_not_implement_service` | A class carries `@Tom2FAAdaptor` but does not implement `Tom2FAService` |

The last two are raised by the `@Tom2FAAdaptor` scan, which is all-or-nothing:
a failed `registerAnnotated` registers none of the candidates and restores the
registrations that preceded it, so a retried scan cannot collide with leftovers
from the attempt that failed. An adaptor skipped for an unmet
`Tom2FAPrerequisite` is neither of these — that is a logged warning, not a
failure, and the mechanisms that *were* wired stay registered.

### The attempt counter, and what makes it a bound

The counter is the pending sign-in's
([The pending sign-in](#the-pending-sign-in)): every answer spends an attempt of
the shared record, with a compare-and-swap, before the mechanism is asked. So
the challenge admits its `attemptsAllowed` answers however a client orders its
requests and whichever nodes receive them; the token's public count only tells
a UI its "2 tries left".

One more recorded fact refuses a replay: *this token has been answered*.
`Tom2FAAttemptStore` holds it, and `authenticatePass2` consults it before the
count is spent:

```dart
abstract class Tom2FAAttemptStore {
  /// True when this token had not been answered before.
  Future<bool> spend(Tom2FAAttempt attempt);
}
```

Each token in the chain is then answerable exactly once. A replay is refused
with `login.error.2fa.challenge-already-answered` — including a replay of a
*correct* answer, so one interim token cannot mint two sessions. An honest
client that double-submits meets the same refusal, and should: it already holds
the re-issued token the answer gave it.

The store is keyed on a **fingerprint** of the token — `tom2FATokenFingerprint`,
a SHA-256 of the encoded string — not on the token. An attempt log is a thing a
deployment points at shared infrastructure, and one holding usable bearer
credentials would be a worse hazard than the one it closes. `Tom2FAAttempt`
also carries the username and mechanism, because the seam is where a
per-principal rate limit would go, and such a limiter has to know whose attempt
it is refusing.

**`Tom2FAMemoryAttemptStore` is installed by default, and is per process.** In
a load-balanced cluster a replay to another node passes it and is refused by the
pending sign-in's count; a deployment that wants each token refused on every
node installs `TomSqlTwoFactorAttemptStore`: the system table `tom_two_factor_attempt`,
keyed by the fingerprint, where `spend` is one insert a row of the token
refuses (read as `false`) and a lapsed record is taken over by one conditional
`UPDATE`, so it never refuses. Its reference migration is
`example/authentication/migrations/system/main/tomcore/[8]-create_tom_two_factor_attempt.sql`. One that wants no
replay record installs a store whose `spend` always answers `true`; the count
still bounds the guesses.

The challenge's own short validity still bounds the chain in time on top of all
this.

Enrolment confirmation is bounded the same way — the pending sign-in's count
and the same store — refusing a
replay with `login.error.2fa.enrolment-already-answered`. It matters for the
mechanisms whose confirmation is a code sent out of band: an authenticator app
hands the secret to whoever holds the token, so guessing its code proves
nothing, but an emailed code is exactly as brute-forceable there as a challenge
code is here.

## Server Self-Login

Everything above is about authenticating a *user*. A deployment authenticates
too — as **itself**, once, at startup.

### Why a server logs in

A deployed server is a principal like any other client. It presents a service
credential, receives a token pair, and that token reconstructs a `TomPrincipal`
whose entitlements are **the feature grants of this deployment**. Those grants
then cap every user's grants: every access decision in the framework resolves to
`min(user grade, deployment grade)`, so a feature this deployment is not
licensed for is refused no matter what the user holds.

That is the whole point of the exercise — a per-deployment feature ceiling that
no user grant, and no bug in a user grant, can exceed. The kernel side of it is
`TomServerPrincipal` and the meet; see `tom_core_kernel`'s
`doc/security/security.md` §"The Server Principal and the Meet" for how the two
operands combine.

### The credential

`TomServiceCredential` is what the deployment presents. It is built from the
server configuration by `TomServiceCredential.fromConfiguration`:

| Configuration field | Required | Purpose |
| --- | --- | --- |
| `authServerLoginUri` | **yes** | Absolute URI of the auth server's login endpoint, e.g. `https://auth.example.com/auth/login` |
| `serviceAccountName` | **yes** | The service account's login name |
| `serviceAccountCredential` | **yes** | The service account's secret |
| `serviceAccountOrganization` | no | The organization the deployment logs in for; omit when it has none |
| `serviceAccountApplication` | no | Application the deployment logs into |
| `serviceAccountProcess` | no | Process (sub-context of the application) |
| `serviceAccountClient` | no | Client identifier the login originates from |

`serviceAccountCredential` is **secret-bearing**. Its *declaration* lives in the
configuration class so the shape and source key are known; its **value is never
authored**. Supply it out-of-band at deploy time through the ordinary
configuration precedence chain — OS environment, `.env`, or command line — and
never write it into a spec or a checked-in configuration tree. The same rule
governs the JWT keys. `TomServiceCredential.toString()` redacts it, and the
request body is built by hand rather than through reflection so the secret never
passes through a general-purpose serialiser that might log or cache it.

There is **no locale to configure**, and that absence is deliberate rather than
an omission. `TomAuthenticationMessage` carries three locale fields alongside
the identity ones, but a deployment is a process, not a device: there is no
browser to read a language from, no operator present to have a country, and its
own clock is UTC. So the self-login body sends the message type's **own
defaults** — `en`, `XX` (the ISO 3166-1 user-assigned code the kernel uses for
"none") and `utc` — and it *reads* them from that type rather than restating
them. Building the body by hand is what buys the credential its isolation, and
it costs exactly one thing: nothing otherwise keeps the body agreeing with the
type it claims to be shaped as. Three literals would have been a second copy of
the kernel's defaults, right on the day they were written and quietly stale the
day the kernel moved one.

### Lifecycle

```dart
// Only for a process with no TomServer — a worker isolate or a scheduled job
// that talks to the same capped services but serves no HTTP:
final installed = await TomServerSelfLogin.loginAndInstall(configuration);
```

`TomServer.start()` already does this for you, and the **ordering is
load-bearing**: the login runs *before* the socket is bound.
Binding first would open a window in which requests are served uncapped — the
one direction in which getting it wrong grants access rather than denying it.

The three outcomes are deliberately not symmetric:

| Situation | Result | Rationale |
| --- | --- | --- |
| Not configured (any required field absent, blank, or an unparseable URI) | Returns `false`, installs nothing, logs at **info** | The supported default. Every server built before server self-login existed keeps working byte-for-byte, running uncapped. |
| Configured, login succeeds | Returns `true`, installs the principal, logs at **info** | Deployment grants now cap user grants. |
| Configured, login fails | Throws `TomServerSelfLoginException`; `TomServer` logs it and **refuses to bind the socket** | An operator asked to be capped. Degrading to uncapped would silently *widen* access — so a misconfiguration must be seen, not absorbed. |

A *partially* configured deployment counts as unconfigured, on purpose: half a
credential cannot authenticate, and failing startup over a value the operator
may be mid-way through rolling out is worse than running uncapped. The info-level
log is what makes the state visible.

"Blank" in that first row means **whitespace as well as empty, for all three
required values including the credential**, and the credential is the one where
it matters most. An unsubstituted `${SERVICE_CREDENTIAL}` leaves whitespace
behind in some templating setups; read literally that is a configured deployment
with a secret, so the server takes the third row — it attempts a login, the login
is refused, and startup fails reporting a *rejected* credential. That is the
harder of the two diagnoses, because the redaction policy correctly hides the
value that would have explained it. Whitespace is a missing credential and is
reported as one.

The trim decides *whether* a credential was configured, and nothing else: the
value itself reaches the auth server exactly as written. A secret is opaque, so
if the auth server expects a trailing space then that space has to be presented,
and quietly reshaping the value would turn a correct deployment into the same
undiagnosable rejected login — the identical fault, inverted.
`TomSmtpSettings.fromConfiguration` splits the analogous `smtpPassword` the same
way.

### The principal is renewed, not installed once

The server principal caps every user's grants, so a stale one keeps capping at
yesterday's entitlements: a change made in the auth server would otherwise reach
this deployment at its next restart and not before. `loginAndInstall` therefore
schedules its own renewal, driven off the token's own `exp`:

```dart
// What TomServer.start() does for you.
await TomServerSelfLogin.loginAndInstall(configuration);

TomServerSelfLogin.installedUntil;   // when the installed session expires
TomServerSelfLogin.isRenewing;       // whether a renewal is scheduled
await TomServerSelfLogin.renewNow(); // renew now, without waiting for the lead
TomServerSelfLogin.stopRenewal();    // disarm; the principal stays installed
```

The next attempt lands one `globalSettingRenewalLead` (two minutes) before
expiry, clamped to `minimumRenewalDelay` so a session shorter than the lead —
legitimate, if the auth server issues short service tokens — schedules a prompt
attempt rather than a negative delay, and logs that it is doing so. A token
carrying no `exp` is refused (`server.selflogin.bad_token`): no principal is
built from a token that is not live, so every installed session has a deadline
to renew against. Pass `renew: false` to decline the loop, and read `installedUntil` to build your
own.

**A failed renewal keeps the principal it has.** The old cap may be stale, and a
stale cap is still a cap; dropping it would widen every user's access at the
moment the auth server became unreachable, which is exactly when widening is
least defensible. So the failure is logged — naming the staleness — the
principal stands, and another attempt is scheduled `globalSettingRenewalRetry`
later. Note the same direction in `TomServerPrincipal.clear()`: it *widens*
access, so it is never the right response to an expired token, and nothing in
the renewal path calls it.

### Failure keys

`TomServerSelfLoginException` carries `clientThrow: false` — it is an operator
signal, never surfaced to a client.

| Key | Meaning |
| --- | --- |
| `server.selflogin.unreachable` | The auth server could not be reached. |
| `server.selflogin.rejected` | The auth server refused the credential. Only the HTTP status is reported — the body may echo the credential back. |
| `server.selflogin.bad_response` | The response was not JSON, or was JSON that is not an object. |
| `server.selflogin.no_token` | The response carried no token under any accepted name. |
| `server.selflogin.bad_token` | A token field was present but could not be turned into a principal: it was not a decodable JWT, its payload was not an object, its encrypted section would not unwrap under this deployment's key, or it is not live — expired, without an `exp`, or with a `validUntil` that disagrees with its `exp`. One key for all of them, because the operator's move is the same in each — look at what the auth server put in that field. |

The response is read for `authenticationToken`/`authToken` and
`authorizationToken`/`authzToken` — both spellings, because both are in the
field: the kernel's `TomAuthenticationResult` serialises the long names while
application login DTOs commonly shorten them. When only one token is present it
serves both roles. Nothing is guessed; the names are unambiguous.

### Swapping the transport

The login is one JSON POST, held behind `TomServiceLoginTransport`:

```dart
class MyLoginTransport extends TomServiceLoginTransport {
  const MyLoginTransport();

  @override
  Future<TomServiceLoginResponse> postJson(Uri uri, String body) async {
    // ... your call ...
    return const TomServiceLoginResponse(200, '{"authToken": "..."}');
  }
}

await TomServerSelfLogin.loginAndInstall(
  configuration,
  transport: const MyLoginTransport(),
);
```

Two things this buys: the credential handling, response parsing and principal
reconstruction are testable without a live auth server, and a deployment whose
auth server speaks a different dialect swaps one HTTP call instead of
reimplementing the flow. The default `TomHttpServiceLoginTransport` posts
through `TomServerChannel` with bearer authentication explicitly disabled —
there is no token yet to present.

`decryptTokens` (default `true`) controls whether the authorization token's
encrypted section is unwrapped locally. It must stay `true` for a deployment
whose entitlements travel in the encrypted claims, which is the normal case for
a server holding the RSA private key.

## External Identity (OAuth 2.0 / OIDC)

"Sign in with …" is **not a second login path.** It is one more implementation
of the contract every login already goes through, and everything below follows
from that single decision.

### The shape

`TomOAuthAuthenticationService` implements `TomAuthenticationService`. It
receives a `TomOAuthCredential` (authorization code + state) in
`TomAuthenticationData.key` — the slot a password login fills with a password,
typed `Object?` for exactly this reason — exchanges it with the provider,
resolves the local account, and returns an ordinary `TomAuthenticationInfo`.

Then it stops. It issues no token, consults no 2FA policy and makes no session
decision, because `TomAuthenticationServer.authenticateExternal` hands its
result to the same `_completeLogin` a password login reaches:

```text
POST /oauth/authorize        →  TomOAuthFlow.beginAuthorization
        │                        stores the pending state + PKCE verifier
        ▼
   (browser visits the provider, user consents, provider redirects the
    browser to the application's own redirectUri page with ?code&state)
        │
POST /oauth/complete         ←  the application's page, forwarding them
        │
        ▼
TomAuthenticationServer.authenticateExternal
        │  builds TomAuthenticationData with a TomOAuthCredential as the key
        ▼
TomOAuthAuthenticationService.authenticateUser
        │  code exchange → claims → linking table → TomAuthenticationInfo
        ▼
_completeLogin  ← the *same* continuation a password login reaches
        │
        ├── Tom2FAPolicy says a second factor is owed → challenge / enrolment
        └── otherwise → _issueTokens
```

An externally-authenticated principal is therefore challenged for its second
factor, offered enrolment, and issued exactly the claims a password login would
have produced — not because this module reproduces those rules, but because it
never touches them. `oauth_test.dart` asserts the parity claim-by-claim rather
than describing it.

### Wiring it up

A deployment installs *one* authentication service, so enabling external login
must not mean disabling passwords. The service takes the existing one as a
`delegate` and passes any non-`TomOAuthCredential` straight through:

```dart
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomOAuthAuthenticationService(
      directory: MyExternalIdentityDirectory(),
      delegate: TomAuthenticationServer.globalSettingUserAuthenticationService,
    );

TomBean.withType<TomOAuthProviders>(TomOAuthProviders.fromConfiguration());
TomBean.withType<TomExternalIdentityStore>(
  TomPersistentExternalIdentityStore(TomExternalIdentityLinkRepository()),
);
```

An account may hold a password *and* several external identities at once.

### Provider configuration is data

Providers are read from the ordinary configuration tree under `oauth.providers`
— no new configuration module, and `${...}` env-var substitution already applies
because `yaml_resources` performs it:

```yaml
oauth:
  providers:
    google:
      issuer: https://accounts.google.com
      authorizationEndpoint: https://accounts.google.com/o/oauth2/v2/auth
      tokenEndpoint: https://oauth2.googleapis.com/token
      revocationEndpoint: https://oauth2.googleapis.com/revoke   # optional
      clientId: 1234.apps.googleusercontent.com
      clientSecret: ${GOOGLE_CLIENT_SECRET}
      redirectUri: https://app.example.com/oauth/callback
      scopes: openid email profile      # a list or a space-separated string
      provisioning: refuse              # a public provider; the default is autoProvision
    github:
      issuer: https://github.com
      authorizationEndpoint: https://github.com/login/oauth/authorize
      tokenEndpoint: https://github.com/login/oauth/access_token
      userInfoEndpoint: https://api.github.com/user
      clientId: Iv1.abc
      clientSecret: ${GITHUB_CLIENT_SECRET}
      redirectUri: https://app.example.com/oauth/callback
      subjectClaim: id                  # non-OIDC providers name them differently
      usernameClaim: login
      usePkce: false
```

Every *required* value is demanded rather than defaulted: a provider missing its
token endpoint is a configuration error, and one that must fail at startup
rather than as a failed login weeks later. An absent `oauth:` block is not an
error — it is the majority case, and yields an empty provider set.

`TomOAuthProviders.fromConfiguration()` reads it; the endpoints resolve the
installed bean, so a deployment that installs nothing offers nothing.

**A tenant can have providers of its own.** `TomOAuthProviders.tenants` (and
`TomSamlProviders.tenants`) hold a provider set per tenant, read from
`oauth.tenants.<id>.providers` by `TomOAuthProviders.loadTenants()` or installed
at run time with `tenants.install(tenantId, set)`. `resolve()` answers the set of
the tenant in context, and the deployment's bean for a tenant without one, so a
sign-in in a tenant with its own set offers and accepts only its providers. See
[tenancy.md](tenancy.md#identity-federation-per-tenant).

### Two registrations against one IdP

A provider is keyed by **its own id**, and the `issuer` is an ordinary field
underneath. Nothing makes it unique, and that is deliberate: registering the
same IdP twice is how a deployment offers it under two scope sets, or two client
registrations — one that asks for calendar access and retains the grant, one
that only signs the user in.

```yaml
oauth:
  providers:
    google:                             # sign-in only
      issuer: https://accounts.google.com
      scopes: openid email profile
      # …endpoints, clientId, clientSecret, redirectUri…
    google-calendar:                    # the same IdP, delegating
      issuer: https://accounts.google.com
      scopes: openid email profile https://www.googleapis.com/auth/calendar
      storeTokens: true
      # …endpoints, a second clientId, clientSecret, redirectUri…
```

Every decision a login takes out of provider configuration — `provisioning`,
`storeTokens` — follows **the registration the flow began with**, never
"whichever is configured against this issuer". The two are not the same choice
when twins exist, and taking them apart is what would let a login provision
under one registration's policy while retaining under the other's. The flow
resolves the provider once, when it spends the pending record, and hands it on
as [`TomOAuthExchange.provider`](api/api_summary_authentication.md#tomoauthexchange);
nothing downstream resolves it again.

The identity is unaffected: `TomExternalIdentity.issuer` names the **IdP**, not
the registration, so twins assert the same identity and therefore share one row
in the linking table and one slot in the token store. That is the intended
reading — it is one Google account either way, and a user who consented through
`google-calendar` has not acquired a second local account by doing so.

### First login with no local account: `refuse`, `linkExisting` or `autoProvision`

This is a **configuration choice per provider**, never a hardcoded policy,
because each answer is correct for a different deployment:

| `provisioning` | A first external login with no linked account |
| --- | --- |
| `autoProvision` (default) | `TomExternalIdentityDirectory.provisionFromExternalIdentity` creates the account, and the link is written to the username the *directory* settled on — not to the asserted claim, which a deployment may normalise, prefix or de-duplicate. Just-in-time provisioning, the right answer behind an enterprise identity provider. |
| `linkExisting` | Linked to an existing local account carrying the asserted username; rejected with `login.error.oauth.no-local-account` when there is none. For accounts an administrator, or SCIM, created before their owners first sign in. |
| `refuse` | Rejected with `login.error.oauth.no-local-account`. Only identities already linked are admitted — the setting for a public provider. |

`autoProvision` and `linkExisting` **link an existing local account** that
already carries the asserted username, which is how a user who signed up with a
password later adds "Sign in with …". That behaviour is deliberately gated on
the mode: on a provider configured to `refuse`, an unlinked local account under
the asserted name is precisely the case being refused — an attacker who can make
*any* provider assert an address must not thereby acquire the local account that
already uses it. For the same reason a provider that states `email_verified:
false` links no existing account (`login.error.oauth.unverified-email`).

The default is `autoProvision` because single sign-on against an enterprise
identity provider is the case this module is built for — see
[Provisioning modes](#provisioning-modes). A provider anyone can hold an account
at, such as Google or GitHub, is configured with `provisioning: refuse`.

The default `provisionFromExternalIdentity` throws
`login.error.oauth.provisioning-unsupported`, so a deployment that turns
auto-provisioning on without implementing it gets a clear error rather than a
silently half-created account.

### The linking table

`(issuer, subject)` → local username, unique on the pair and indexed on the
account, so one account may hold several external identities:

```dart
abstract class TomExternalIdentityStore {
  Future<String?> localUsernameFor(TomExternalIdentity identity);
  Future<void> link(TomExternalIdentity identity, String localUsername);
  Future<void> recordLogin(TomExternalIdentity identity);
  Future<List<TomExternalIdentityLink>> identitiesOf(String localUsername);
  Future<void> unlink(String issuer, String subject);

  static TomExternalIdentityStore? resolve() { ... }
}
```

`unlink` **revokes the grant at the provider, then** removes the link and every
provider token held through it — the cascade is part of the contract, not the
caller's responsibility, so a user who presses *disconnect* cannot leave a live
refresh token behind. Forgetting a credential is not ending one: a copy taken
before the unlink — a log line, a backup, a compromised process — goes on
working until the provider's own lifetime runs out, and for a refresh token that
is months.

Revocation is RFC 7009 and needs the provider's `revocationEndpoint`, which is
optional configuration: a great many providers publish none, and a deployment
holding no tokens has nothing to revoke. Where it is absent, nothing is called
and nothing is logged as wrong.

**Best effort, and the deletion happens regardless.** Refusing to unlink because
the provider is unreachable would leave the deployment holding the credential it
was just told to drop, which is the opposite of what disconnect asked for. So a
failure is logged — naming what remains valid where — and the link and the local
copy go anyway.

**Every registration sharing the issuer is asked.** Two registrations against
one IdP is a shape this module supports, and the token store is keyed by issuer
rather than by registration, so which client credentials minted a grant is not
recorded. Asking all of them is what makes the revocation reliable, and costs
nothing: RFC 7009 makes a token the provider does not recognise a success. The
refresh token is what is revoked when there is one — it ends the chain, where an
access token would outlive it by minutes.

Keyed on the pair rather than on the subject alone because a subject is only
unique *within* an issuer — two providers may both call a user `12345`.

`identitiesOf` answers a **snapshot**: the list is unmodifiable and every
`TomExternalIdentityLink` in it is detached, so editing one changes nothing a
later call reports, and two calls hand back distinct instances. `link` and
`recordLogin` are how a change is written back; there is no path from a returned
row. The entity is mutable and has to be — the repository fills a blank instance
column by column — so this is the store's guarantee rather than the type's, and
it is in the contract because the two implementations would otherwise disagree
about it: a database-backed store materialises fresh rows on every read whether
it means to or not, an in-memory one aliases its own state unless it copies. A
test written against the store that aliases would pass for a reason that does
not hold in production, which is the failure worth spending a copy to avoid.

`TomPersistentExternalIdentityStore` is the production implementation over
`TomExternalIdentityLinkRepository`; `TomMemoryExternalIdentityStore` exists for
tests. Both keep a tenant's links its own: the persistent store's table is a
tenant table whose unique key leads with `tenant_id`, the memory store keys by
the tenant in context, so the same provider account may be linked in two
tenants under every isolation model. There is no in-memory *default*: a link that vanishes on restart sends a
returning user through provisioning again, so a deployment that installs no
store is told what is missing rather than given a store that loses its rows.

The persistent store needs `TomExternalIdentityLink.createTableSql`, shipped as
`example/authentication/migrations/tenant/default/main/[3]-create_tom_external_identity.sql`.

A link pointing at an account that no longer exists **refuses** the login rather
than provisioning a replacement — recreating a deleted account from a stale row
is exactly the state an administrator was trying to reach when they deleted it.

### The handshake

`TomOAuthFlow` implements authorization code + PKCE (`S256`). What it verifies,
and why each check is not optional:

| Check | Failure key |
| --- | --- |
| The `state` was issued by this server, has not expired, and has not been used | `oauth.flow.unknown_state` |
| The redirect carried an authorization code | `oauth.flow.missing_code` |
| The code exchange presents the verifier the challenge was derived from | (the provider rejects the exchange) |
| The `id_token` is signed RS256 or ES256 — never `none`, never a symmetric algorithm, no `crit` extension | `oauth.flow.id_token_algorithm_refused` |
| Its signature verifies under the key its `kid` names in the provider's key set (`jwksUri`) | `oauth.flow.id_token_signature_invalid` · `oauth.flow.id_token_key_unknown` · `oauth.flow.no_jwks_uri` · `oauth.flow.jwks_unavailable` |
| The claims carry `iss` equal to the configured issuer | `oauth.flow.issuer_mismatch` |
| The claims carry `aud` containing the configured client id | `oauth.flow.audience_mismatch` |
| A token for several audiences names this client as `azp`; any `azp` names this client | `oauth.flow.authorized_party_missing` · `oauth.flow.authorized_party_mismatch` |
| The `id_token` carries an `exp`, and has not passed it | `oauth.flow.missing_expiry` · `oauth.flow.id_token_expired` |
| The `id_token`'s `nbf`, when it sends one, has arrived | `oauth.flow.id_token_not_yet_valid` |
| The `id_token` carries an `iat` that is not in the future | `oauth.flow.missing_issued_at` · `oauth.flow.id_token_issued_in_future` |
| Under `maxAgeSeconds`: the `id_token` carries an `auth_time` no longer ago than that | `oauth.flow.missing_auth_time` · `oauth.flow.authentication_too_old` |
| The `id_token` carries the `nonce` the authorization request sent (whenever the scopes include `openid`) | `oauth.flow.nonce_mismatch` |
| The claims carry a subject | `oauth.flow.missing_subject` |

An unknown, expired and already-spent state are deliberately **indistinguishable
to a caller**: telling them apart tells an attacker whether a handle was ever
valid.

**The `id_token` is verified before a claim is read.** `TomOAuthIdTokenVerifier`
checks its signature against the provider's JSON Web Key Set, published at its
`jwksUri` — read from the discovery document's `jwks_uri` for a
`discovery: true` provider, configured otherwise:

```yaml
oauth:
  providers:
    google:
      issuer: https://accounts.google.com
      jwksUri: https://www.googleapis.com/oauth2/v3/certs
      # … endpoints and client as above
```

- **Algorithms.** RS256 and ES256 only. `none`, every symmetric algorithm
  (`HS256` and the rest — an HMAC "verified" under a published key would be one
  anybody could compute) and anything else are refused, and so is a header naming
  a `crit` extension.
- **Keys.** The key whose `kid` the header names; a token without a `kid` is
  matched only when the set holds exactly one key for its algorithm. Keys marked
  for another use than `sig` are not used.
- **Fetching.** The key set is fetched through the flow's
  `TomOAuthTokenTransport` — the outbound HTTP client, so the configured proxy
  and address guard apply ([configuration.md](configuration.md#outgoing-http-calls))
  — and cached per key-set address for an hour. A token naming a key the cache
  does not hold fetches the set again, at most every 30 seconds, so a provider's
  key rotation is picked up without a restart and a stream of tokens naming
  unknown keys does not turn every sign-in into a fetch.
- **Required.** A provider whose scopes include `openid` and that names no
  `jwksUri` is refused at start-up (`oauth.config.missing_value`); a provider
  constructed in code without one refuses its `id_token`s
  (`oauth.flow.no_jwks_uri`).

The token arrives as the answer to a TLS-authenticated POST this server made to
the provider's token endpoint, which OIDC Core §3.1.3.7 would accept in place of
the signature. The signature is checked all the same, so the token's
authenticity rests on the provider's key and not on every hop between — a
TLS-intercepting proxy, a misdirected token endpoint.

Then the claims a signature does not settle: `iss` must be the configured
issuer and `aud` must contain the configured client id. A token issued to several
audiences must name this client as its authorized party (`azp`), and any `azp`
present must be this client (OIDC Core §3.1.3.7, items 4 and 5) — a token minted
for another relying party at the same provider is refused, signed or not.

**Freshness is checked, and is a different question.** A verified signature says
who minted the token; it does not say the token is *current*, and a token can be
unquestionably the issuer's and hours out of date. So `exp` is verified, `nbf`
when the provider sends one, and `iat`, which must be present and not in the
future.

All three are read against a tolerance, `clockSkewSeconds`, which defaults to 60
and is configured per provider:

```yaml
oauth:
  providers:
    slow-clock-idp:
      clockSkewSeconds: 300
```

The tolerance is what stops the check turning ordinary NTP drift into a failed
login, and it is per provider because the drift being tolerated belongs to one
specific IdP — widening it for the badly-synchronised one must not loosen every
other. `clockSkewSeconds: 0` is a legitimate setting; negative is
`oauth.config.invalid_clock_skew`.

An `id_token` with **no** `exp` or **no** `iat` is refused rather than read as
unbounded: OIDC Core §2 requires both, so their absence is a non-conformant
provider, and treating "cannot check" as "check passed" would make the
verification true only of providers that chose to cooperate.

**How recently the user authenticated** is a policy, set per provider as
`maxAgeSeconds`:

```yaml
oauth:
  providers:
    corporate:
      maxAgeSeconds: 900
```

With it, the authorization request carries `max_age`, the `id_token` must carry
`auth_time` (`oauth.flow.missing_auth_time`), and a sign-in the provider answered
from a session older than that, beyond the clock skew, is refused with
`oauth.flow.authentication_too_old` — a provider that ignored `max_age` is not
believed. Without it, `auth_time` is not read. A negative or non-numeric value is
`oauth.config.invalid_max_age`.

Providers that predate OIDC return no `id_token`; for those, configure
`userInfoEndpoint` and the flow fetches the claims with the access token
instead. A provider with neither fails clearly rather than producing an
anonymous identity.

`TomOAuthTokenTransport` is the one HTTP seam. `resolve()` answers the installed
bean, or `TomHttpOAuthTokenTransport` — the live implementation over
`package:http`, and a working default for the same reason the state store has
one: talking to the provider is not optional. It turns any non-2xx answer into
`oauth.provider.http_error` carrying the provider's own error body, which is the
only thing that says *why* (`invalid_grant`, `redirect_uri_mismatch`); the body
stays server-side. Stubbing the seam — which is all `oauth_test.dart` does —
leaves every other line of the flow executing exactly as it does against a real
provider.

The live transport sends through the kernel's `TomResilientClient`, under the
policy of the provider's destination (the `httpClient` key, see
[configuration.md](configuration.md#outgoing-http-calls)): a provider that does
not answer fails at the timeout instead of holding the sign-in open, and a
failing one opens its own circuit and leaves the other providers alone. Its
`GET`s — the discovery document, SAML metadata, user info — are retried; its
`POST`s to the token endpoint are not, because an authorization code is
single-use.

### Delegated access: the provider's tokens

Authentication asks *who the user is*; delegated authorization asks *what this
application may do as them*. The token response answers both, and the framework
treats the two answers very differently.

**Nothing is retained unless a provider opts in.** `storeTokens` defaults to
`false`, because a framework session token is minted here and revocable here
while a provider refresh token is a long-lived credential against a **third
party** — one that outlives the session, is useful to anyone who obtains it, and
is revocable only by the user noticing. A deployment that only wants "Sign in
with …" must never end up holding one.

The grant is nonetheless handed back on every exchange, so "keeps nothing" is a
statement about *storage* and not a capability withheld.

`completeAuthorization` answers a **`TomOAuthExchange`**: a completed code
exchange, and the four things a caller needs to know about one. `identity` is
who the provider says this is; `pending` is the record the exchange consumed,
which carries the login context the session must be issued in; `provider` is the
registration it was completed against; and `tokens` is what the token endpoint
returned, or `null` when it delegated nothing. `provider` is carried rather than
re-derived because a login makes several decisions out of provider configuration
at points far enough apart that two of them could resolve differently and
disagree about which login this was — see
[Two registrations against one IdP](#two-registrations-against-one-idp).

```dart
final exchange = await flow.completeAuthorization(code: code, state: state);
final grant = exchange.tokens;      // null when the provider delegated nothing
grant?.accessToken;                 // usable for the rest of this request
```

A deployment that needs the credential *later* opts the provider in and installs
a store:

```yaml
oauth:
  providers:
    google:
      # …issuer, endpoints, clientId, clientSecret, redirectUri, scopes…
      scopes: [openid, email, https://www.googleapis.com/auth/calendar.readonly]
      storeTokens: true
      # Google returns no refresh token without these two.
      authorizationParameters:
        access_type: offline
        prompt: consent
```

```dart
TomBean.withType<TomOAuthTokenStore>(
  TomPersistentOAuthTokenStore(TomExternalIdentityTokenRepository()),
);
```

`authorizationParameters` are merged into the authorization redirect **before**
the flow's own parameters, so a configuration typo cannot replace `state`,
`redirect_uri` or the PKCE challenge.

What the store guarantees:

| Guarantee | How |
| --- | --- |
| Neither token is readable in the row | The whole grant is JSON in `token_data`, a `@TomEncrypted` column: AES-256-GCM under the field keyring's active data key |
| An operator can still triage | `token_scope`, `obtained_at`, `expires_at` sit beside it in the clear; none of them is authoritative |
| One grant per identity in a tenant | `UNIQUE KEY (tenant_id, issuer, subject)` — a second row would make which credential is presented depend on row order |
| A credential never outlives its link | `TomExternalIdentityStore.unlink` revokes at the provider, then deletes the grant *before* the link |
| A credential never outlives its usefulness | `accessTokenFor` deletes a grant it finds expired with nothing to refresh it |

Using it later is one call, and it is deliberately **not** on the authentication
service:

```dart
final grant = await flow.accessTokenFor(
  providerId: 'google',
  subject: identity.subject,
);
if (grant == null) {
  // Nothing held, or expired past refreshing: send the user through consent.
}
```

`accessTokenFor` reads the held grant, answers it when it is still live, and
otherwise refreshes it and writes the result back — the three steps every caller
would otherwise write, where the caller that writes them wrong writes back
nothing and refreshes on every call until the provider's rate limiter objects.
`refreshGrant` is the lower-level form for a caller holding a grant already.

**A grant found expired with no refresh token is deleted, not merely reported as
`null`.** It can never mint another token, so it is not a credential the
deployment holds — it is a fact about the past, and a credential store is the
wrong home for one. Leaving it would grow the table without bound, make every
later call repeat the same read for the same answer, and leave an operator
unable to tell a dead row from a live but idle one. The identity link still
records that this user once consented; a deployment that wants a *history* of
consent wants [the audit module](audit.md), not a table of unusable secrets.

A **rejected refresh is deliberately not purged**, and the contrast is the point:
a provider answering `invalid_grant` during an outage is not proof the grant is
dead, and destroying a credential a retry would have used is worse than keeping
one that is stale. That path throws `oauth.flow.token_exchange_rejected` instead,
because a provider rejecting a refresh token it issued is something an operator
needs to see rather than an empty answer a job retries forever. A grant that
declares no expiry at all is never expired, so it is never purged.

**Refreshing is not a login.** Neither method consults a
`TomAuthenticationService`, asks the 2FA policy, touches a session or produces a
principal. That separation is the point: reusing the login path to renew a
background job's calendar token would run a second-factor decision for a user who
is not present.

### Where pending authorizations live

The handshake is **two HTTP requests**, and the second one is not issued by the
client: the provider redirects the browser to the application's page, whose
`POST /oauth/complete` a load balancer routes to whichever node it likes. Whatever
`/oauth/authorize` wrote must therefore be readable by *any* node — including
one that has never heard of the flow.

`TomOAuthMemoryStateStore` keeps it in one isolate's memory, which is exactly
right for a single node and wrong for a cluster: a callback that lands on
another node fails as `oauth.flow.unknown_state`, indistinguishable from an
expired or replayed state. The symptom is a deployment where external login
works, but intermittently, and the log claims replay.

`TomSqlOAuthStateStore` puts the record in `tom_oauth_state` — the value of
`defaultOAuthStateTable`, and a framework table declared once as a
`TomFrameworkTable` by `oauthStateTable(table)` (see
[Database Migration](db_migration.md#the-frameworks-own-tables)) and so covered
by the same convergence checks as every other. `oauthStateTableDdl(table)` is
that declaration's `CREATE TABLE`, which is what `createSchema: true` issues and
what a deployment building the schema itself can print. Declaring the shape once
is what keeps the DDL, the column lists the store's statements interpolate and
the model the convergence guard compares from drifting apart; the shipped
migration under `example/authentication/migrations/` stays hand-written, because
a migration is what a DBA applies and must remain readable, and
`test/framework_schema_test.dart` fails if the two disagree. Three decisions in
the shape are worth stating outright:

- **The PKCE verifier is stored as written, not encrypted.** It is a
  single-use, ten-minute nonce whose only job is to prove that the party
  redeeming the code is the party that began the flow, and it is useless
  without the authorization code — which the store never sees. Encrypting it
  would require a key shared by every node, a second piece of distributed state
  protecting the first, guarding nothing that outlives the request pair. The
  deployment owes this table ordinary database access control; it is not
  public.
- **Expiry is a predicate, not a job.** Every statement carries
  `expires_at > :now`, so a row becomes invisible the instant it expires whether
  or not anything has swept it — correctness does not depend on the cleanup
  running. A throttled sweep on write then deletes what is already invisible, so
  the table does not grow without bound. A scheduled job would have made
  liveness a precondition of correctness; this way it is only a precondition of
  size. The sweep prunes by calling `purgeExpired` — the same entry point a
  deployment drives from a job of its own — so the predicate is written once and
  the two prunes cannot come to disagree about what "expired" means.
- **A flow completes only in its tenant.** A record names the tenant of the
  request that began the flow (`tenant`, `''` for none), and every read and
  the completion carry `tenant = :tenant` with the tenant in context — the
  memory store applies the same rule. A callback that reaches another tenant
  finds nothing and spends nothing. The table itself stays deployment-wide.
- **Completion is one statement.** `consume` is a single `DELETE … RETURNING`,
  so two nodes racing the same callback cannot both see the row: the database
  picks a winner and the loser is handed nothing. A read followed by a delete
  would open precisely the window that lets one state be spent twice.

Which store a deployment gets is configuration, read from `oauth.stateStore`
beside `oauth.providers` and defaulting to memory — so nothing changes for a
deployment that does not ask:

```yaml
oauth:
  stateStore:
    type: sql               # memory (default) | sql
    datasource: main        # required for sql
    table: tom_oauth_state  # optional
    timeToLiveSeconds: 600  # optional
    createSchema: true      # optional; create the table on first use
  providers:
    google: { ... }
```

```dart
// Read the block and install whatever it named. TomOAuthStateStore.resolve()
// picks the installed bean up; nothing else changes.
TomBean.withType<TomOAuthStateStore>(
  TomOAuthStateStoreSettings.fromConfiguration().createStore(),
);
```

A `type` that is neither value, or `sql` with no `datasource`, fails at startup
rather than falling back to memory — a typo that quietly selected the
per-process store would reintroduce the intermittent failure on a cluster whose
operator believes it is configured against exactly that.

### The endpoints

Three, declared as an ordinary typed contract (`tomOAuthApi` in the kernel) and
implemented by `TomOAuthServer`. All three are public: there is no caller to
authenticate — that is the point of logging in — and the unguessable `state`
handle is what ties a callback to an authorization this server started.

| Method | URI | Purpose |
| --- | --- | --- |
| `GET` | `/oauth/providers` | The configured providers — OAuth and SAML alike — as resource keys only; no endpoint, client id or secret reaches a client |
| `POST` | `/oauth/authorize` | Begins an authorization; returns the provider URL to send the browser to, and the `state` handle |
| `POST` | `/oauth/complete` | Completes the login from the `code` and `state` the application received |

### The completion is your call, not the provider's redirect

The provider redirects a **browser**, and not to this server: a provider's
`redirectUri` names a page of *your* application — that is what every example
above configures. That page reads `code` and `state` off its own query string
and posts them to `/oauth/complete`, which answers the same
`TomAuthenticationResult` a password login answers, in a response body the front
end controls.

```text
  provider  ──302──▶  https://app.example.com/oauth/callback?code&state
                              │  (your page, your framework)
                              ▼
                      POST /oauth/complete  { code, state }
                              │
                              ▼
                      TomAuthenticationResult  → the front end's own hands
```

Nothing in this module is browser-facing, and that is a decision rather than an
omission. An endpoint the provider redirects *to* answers a browser navigation,
so the token pair would land in the address bar, in the session's history, in
the access log and in the `Referer` of whatever the page loaded next; a
cancelled authorization would render a fault body as a page. The completion was
a `GET` at `/oauth/callback` once, which invited exactly that reading — hence
the verb and the name it has now, and hence no `urlParameterMapping`: `code`
and `state` travel in a body, not in every log and proxy between your page and
this server.

What your page does with a refusal — `?error=access_denied` when the user
presses cancel — is likewise yours: it never has to reach this server, and
posting it here only buys the `oauth.callback.provider_error` key. Where the
user goes after a successful login is your decision too, which is the other
reason the framework does not own the redirect: it would have to be told.

A deployment that genuinely wants the provider to reach the server directly
writes that handler itself, in its own application, and calls this endpoint
from it.

`registerFrameworkApis()` registers the contract, so a router resolves it
without the application registering anything.

A SAML provider adds two endpoints of its own, `POST /saml/acs` and
`GET /saml/metadata/<providerId>` — see
[Single sign-on with enterprise identity providers](#single-sign-on-with-enterprise-identity-providers).

### A second factor proven upstream

An identity provider says how it authenticated the user: an OpenID Connect
provider in the ID token's `amr` claim (RFC 8176), a SAML identity provider in
the assertion's authentication context (`AuthnContextClassRef` of its
`AuthnStatement`) and, for Microsoft Entra ID, in the attribute
`http://schemas.microsoft.com/claims/authnmethodsreferences`. Both reach
`TomExternalIdentity.authenticationMethods`, and a SAML identity keeps them
across the assertion consumer service's handoff.

Whether a second factor among them counts as the user's second factor here is
the installation's setting **per identity source**, not the provider's word
alone: an upstream factor is only as good as the provider's enforcement of it.
`TomUpstreamSecondFactors`, installed as a bean (Tom UAM answers it per identity
source), is asked `countsFrom(source, identity)`; `TomStaticUpstreamSecondFactors`
counts the sources whose provider ids it names. When the source counts and the
methods prove a second factor (`TomUpstreamAuthentication.provesSecondFactor`),
`TomOAuthAuthenticationService` reports `TomAuthenticationInfo.secondFactorSatisfied`
and the sign-in completes without a local challenge, its `amr` `fed` and `mfa`.
Otherwise — no setting installed, the source not allowed, or no second factor
among the methods — the local second factor is asked as for any sign-in. A
sign-in policy that demands a phishing-resistant factor is not satisfied by an
upstream one.

What proves a second factor is two editable sets:

- `TomUpstreamAuthentication.secondFactorAmr`: `mfa`, and the `amr` values of
  possession or inherence — `otp`, `hwk`, `swk`, `sms`, `tel`, `sc`, `pop`,
  `fpt`, `face`, `iris`, `retina`, `vbm`;
- `TomUpstreamAuthentication.secondFactorSamlContexts`: the SAML 2.0 classes
  `MobileTwoFactorContract`, `MobileTwoFactorUnregistered`, `TimeSyncToken`,
  `Smartcard` and `SmartcardPKI`, the REFEDS MFA profile
  (`https://refeds.org/profile/mfa`) and Entra ID's
  `http://schemas.microsoft.com/claims/multipleauthn`.

```dart
TomBean.withType<TomUpstreamSecondFactors>(
  const TomStaticUpstreamSecondFactors({'entra'}),
);
```

### Failure keys

| Key | Meaning |
| --- | --- |
| `oauth.config.missing_value` · `oauth.config.not_a_map` · `oauth.config.provider_not_a_map` · `oauth.config.unknown_provisioning` · `oauth.config.invalid_clock_skew` · `oauth.config.invalid_max_age` · `oauth.config.invalid_role_mapping` | The `oauth.providers` block is malformed — `missing_value` also for an OpenID Connect provider without its `jwksUri`. Startup-time. |
| `oauth.config.discovery_not_loaded` · `oauth.config.discovery_failed` · `oauth.config.discovery_issuer_mismatch` | A `discovery: true` provider was read without fetching its document, the document could not be read, or it names another issuer. Startup-time. |
| `oauth.config.duplicate_provider_id` | One id is configured as both an OAuth and a SAML provider. |
| `oauth.config.tenants_not_a_map` · `saml.config.tenants_not_a_map` | The `oauth.tenants` or `saml.tenants` block, or one tenant's entry in it, is not a map. Startup-time. |
| `oauth.config.parameters_not_a_map` · `oauth.config.parameter_not_a_scalar` | A provider's `authorizationParameters` is not a map, or one of its values is a map or list where a query parameter can only carry a scalar. Startup-time — stringifying `{a: b}` into the redirect would surface later as a provider error whose text says nothing about the YAML that caused it. |
| `oauth.config.unknown_provider` | A request named a provider that is not configured. |
| `oauth.config.state_store_not_a_map` · `oauth.config.unknown_state_store` · `oauth.config.missing_state_store_datasource` · `oauth.config.invalid_state_store_ttl` | The `oauth.stateStore` block is malformed. Startup-time, and never defaulted away. |
| `oauth.state_store.unknown_datasource` | The SQL state store names a data source that is not registered. Startup-time. |
| `oauth.callback.unknown_state` · `oauth.flow.unknown_state` | The state handle is unknown, expired, already used, or of a flow begun in another tenant — raised by the endpoint and by the flow respectively. |
| `oauth.callback.provider_error` | The provider itself refused (e.g. the user pressed cancel). |
| `oauth.flow.missing_code` · `oauth.flow.token_exchange_rejected` | The redirect carried no code, or the token endpoint refused the exchange. |
| `oauth.flow.revocation_rejected` | The provider refused to revoke a grant. Raised by `TomOAuthFlow.revokeGrant`; `unlink` catches it, logs it and deletes anyway. |
| `oauth.flow.id_token_algorithm_refused` · `oauth.flow.id_token_signature_invalid` · `oauth.flow.id_token_key_unknown` | The `id_token` is unsigned, signed with a refused algorithm or names a `crit` extension; its signature does not verify; or no key of the provider's set matches its `kid`, also after fetching the set again. |
| `oauth.flow.no_jwks_uri` · `oauth.flow.jwks_unavailable` | The provider names no key set, or it cannot be fetched or read. |
| `oauth.flow.issuer_mismatch` · `oauth.flow.audience_mismatch` · `oauth.flow.authorized_party_missing` · `oauth.flow.authorized_party_mismatch` · `oauth.flow.missing_subject` · `oauth.flow.malformed_id_token` | The claims failed verification. |
| `oauth.flow.missing_expiry` · `oauth.flow.id_token_expired` · `oauth.flow.id_token_not_yet_valid` · `oauth.flow.missing_issued_at` · `oauth.flow.id_token_issued_in_future` | The `id_token` is outside its own validity window, carries no `exp` or `iat`, or was issued in the future. Read against the provider's `clockSkewSeconds`. |
| `oauth.flow.missing_auth_time` · `oauth.flow.authentication_too_old` | Under the provider's `maxAgeSeconds`: the `id_token` carries no `auth_time`, or the user authenticated longer ago. |
| `oauth.flow.nonce_mismatch` | The `id_token` does not carry the nonce this flow sent. |
| `oauth.flow.no_claims_source` · `oauth.flow.no_access_token` | The provider returned neither an `id_token` nor a usable `userInfoEndpoint` call. |
| `oauth.flow.no_refresh_token` | `refreshGrant` was given a grant that carries none. Not a login failure at all: the caller cannot recover by retrying, and must send the user through consent again — a different action, not a slower one. |
| `oauth.provider.http_error` · `oauth.provider.malformed_json` | The provider's HTTP call failed or answered with something that is not a JSON object. |
| `login.error.oauth.no-local-account` | Authenticated, but unlinked, and the provider's mode provisions no account (`refuse`, or `linkExisting` with no account under the asserted username). |
| `login.error.oauth.unverified-email` | The asserted username names an existing account, and the provider reports the address unverified, so the account is not linked. |
| `login.error.oauth.linked-account-missing` | The link outlived the account it pointed at. |
| `login.error.oauth.provisioning-unsupported` | `autoProvision` is configured but the directory does not implement it. |
| `login.error.oauth.no-identity-store` | No `TomExternalIdentityStore` is installed. |
| `login.error.oauth.credential-not-supported` | A non-OAuth credential arrived and there is no `delegate`. |
| `login.error.oauth.tenant-missing` · `login.error.oauth.organization-missing` | The provider configures `tenantClaim` or `organizationClaim` and the token or assertion does not carry it. |
| `login.error.oauth.tenant-invalid` | The token names a tenant that is not a tenant id. |
| `login.error.tenant-mismatch` | The token names another tenant than the one the request resolved to; refused before any account is linked or provisioned. |

## Single sign-on with enterprise identity providers

An enterprise identity provider — Microsoft Entra ID, Okta, Keycloak, ADFS,
Google Workspace — is reached over one of two protocols: OpenID Connect, which is
the OAuth flow above with an `id_token`, or SAML 2.0. Both end in the same place.
`TomOAuthProviderConfig` and `TomSamlProviderConfig` both implement
`TomExternalProvider` — an id, an issuer, a provisioning mode, a role mapping and
a clock skew — and everything from "the provider has said who this is" onwards
is written against that type: the linking table, provisioning, the mapped roles,
the second factor and the token pair. A login page lists both kinds from
`GET /oauth/providers` and drives both through `POST /oauth/authorize` and
`POST /oauth/complete`; provider ids are one namespace across the two protocols,
and an id configured under both fails with `oauth.config.duplicate_provider_id`.

### Wiring it up at start-up

An OpenID Connect provider that names only its issuer, and a SAML provider that
names only its metadata address, are completed from documents the identity
provider publishes. Reading those is network I/O, so it happens once, at
start-up, through the asynchronous loaders, and the result is installed as a
bean:

```dart
TomBean.withType<TomOAuthProviders>(await TomOAuthProviders.load());
TomBean.withType<TomSamlProviders>(await TomSamlProviders.load());

TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomOAuthAuthenticationService(
      directory: MyExternalIdentityDirectory(),
      delegate: TomAuthenticationServer.globalSettingUserAuthenticationService,
    );
TomBean.withType<TomExternalIdentityStore>(
  TomPersistentExternalIdentityStore(TomExternalIdentityLinkRepository()),
);
```

A document that cannot be fetched, or that describes another issuer than the one
configured, stops the start — that is when an operator is watching. The
synchronous readers (`TomOAuthProviders.fromConfiguration`,
`TomSamlProviders.fromConfiguration`) fetch nothing, and refuse a provider that
depends on a document with `oauth.config.discovery_not_loaded` or
`saml.config.metadata_not_loaded`, naming the loader to use.

`TomOAuthFlow.fromBeans` picks both sets up and shares one pending-authorization
store between them, so a cluster that set `oauth.stateStore.type: sql` (see
[Where pending authorizations live](#where-pending-authorizations-live)) shares
SAML logins across nodes too. `TomSamlServer` is a component, so its two
endpoints are mounted without registration.

### OpenID Connect: Entra ID, Okta, Keycloak

With `discovery: true` a provider names its issuer and its client, and the
endpoints are read from `<issuer>/.well-known/openid-configuration`, the
address OpenID Connect Discovery 1.0 defines — or from `discoveryUrl` when the
provider publishes the document elsewhere. The document supplies
`authorizationEndpoint`, `tokenEndpoint`, `userInfoEndpoint` and
`revocationEndpoint`; any of them
configured explicitly wins.

```yaml
oauth:
  providers:
    entra:
      issuer: https://login.microsoftonline.com/<tenant-id>/v2.0
      discovery: true
      clientId: ${ENTRA_CLIENT_ID}
      clientSecret: ${ENTRA_CLIENT_SECRET}
      redirectUri: https://app.example.com/sso/callback
      usernameClaim: preferred_username
      groupsClaim: roles               # app roles; see below
      roleMapping:
        Tom.Admin: [tom.admin]
    okta:
      issuer: https://<org>.okta.com/oauth2/default
      discovery: true
      clientId: ${OKTA_CLIENT_ID}
      clientSecret: ${OKTA_CLIENT_SECRET}
      redirectUri: https://app.example.com/sso/callback
      scopes: openid email profile groups
      roleMapping:
        tom-admins: [tom.admin]
    keycloak:
      issuer: https://login.example.com/realms/<realm>
      discovery: true
      clientId: tom-console
      clientSecret: ${KEYCLOAK_CLIENT_SECRET}
      redirectUri: https://app.example.com/sso/callback
      defaultRoles: [employee]
      roleMapping:
        admins: [tom.admin]
        staff: [tom.user, tom.reporting]
```

The document's `issuer` must equal the configured one exactly, as OpenID
Connect Discovery 1.0 requires.
A document published for a different issuer would send this deployment's users,
and its client secret, to endpoints nobody configured, so a mismatch fails the
start with `oauth.config.discovery_issuer_mismatch`.

What each provider needs on its own side:

| Provider | Issuer | Groups |
| --- | --- | --- |
| Microsoft Entra ID | `https://login.microsoftonline.com/<tenant>/v2.0`. Name the tenant by its id: the discovery document states the issuer with the tenant id, and a tenant *domain* in the configured issuer does not match it. | The `groups` claim carries group **object ids** (GUIDs), not names, unless the app registration is configured otherwise — so a `roleMapping` keyed by names matches nothing. App roles, assigned in the enterprise application and sent in the `roles` claim, are names the deployment chooses; `groupsClaim: roles` reads them. Entra sends no `email_verified`. |
| Okta | `https://<org>.okta.com/oauth2/default` — the issuer of the authorization server, not the bare org URL. | Add a `groups` claim to the authorization server, with the filter that selects the groups to send. |
| Keycloak | `https://<host>/realms/<realm>`. | A *Group Membership* mapper on the client, claim `groups`, with *Full group path* off so the claim carries `admins` rather than `/admins`. Realm roles need no mapper: `groupsClaim: realm_access.roles`. |

Register `redirectUri` — your application's page — as the client's redirect URI,
and request the `openid` scope, which is in the default scope set.

### SAML 2.0 identity providers

SAML providers are read from `saml.providers`, one map per identity provider.
Most identity providers publish their entity id, single sign-on address and
signing certificates as a metadata document, so the shortest configuration names
that document and this server's own side:

```yaml
saml:
  providers:
    corporate-saml:
      metadataUrl: https://login.example.com/realms/staff/protocol/saml/descriptor
      spEntityId: https://app.example.com/saml
      acsUrl: https://app.example.com/saml/acs
      redirectUri: https://app.example.com/sso/callback
      nameIdFormat: urn:oasis:names:tc:SAML:1.1:nameid-format:emailAddress
      usernameAttribute: email
      displayNameAttribute: displayName
      spSigningKeyFile: /etc/tom/saml-sp.key.pem
      spCertificateFile: /etc/tom/saml-sp.cert.pem
      groupsClaim: groups
      roleMapping:
        admins: [tom.admin]
```

Without metadata, the identity provider's side is configured directly — `issuer`
(its entity id), `ssoUrl` (its HTTP-Redirect single sign-on service) and
`idpCertificates` (its signing certificates, PEM or bare base64, one or a list)
or `idpCertificateFiles`. A value configured explicitly wins over the metadata's;
an `issuer` that disagrees with the metadata's entity id fails with
`saml.config.metadata_issuer_mismatch`. The metadata is trusted because of where
it was fetched from, so `metadataUrl` must be an `https` address.

| Key | Meaning |
| --- | --- |
| `metadataUrl` | The identity provider's metadata document, fetched by `TomSamlProviders.load`. |
| `issuer` · `ssoUrl` · `idpCertificates` · `idpCertificateFiles` | The identity provider's side, when there is no metadata or to override it. Several certificates verify side by side, for a key rotation. |
| `spEntityId` | This server's entity id: the audience every assertion must name. Required. |
| `acsUrl` | The public address of this server's `POST /saml/acs`. Required. |
| `redirectUri` | The application's page the browser is sent to afterwards. Required. |
| `nameIdFormat` | The `NameIDPolicy` format requested; omitted, the identity provider chooses. |
| `subjectAttribute` | An attribute holding the stable subject, instead of the `NameID`. |
| `usernameAttribute` · `displayNameAttribute` | Attributes the local username and the display name are read from; without `usernameAttribute` the username is the subject. |
| `requireSignedAssertion` | `true` to refuse a response whose assertion is not itself signed. |
| `spSigningKeyFile` · `spCertificateFile` | This server's RSA key (PEM) to sign `AuthnRequest`s with, and its certificate, published in its metadata. Both optional. |
| `provisioning` · `groupsClaim` · `defaultRoles` · `roleMapping` · `clockSkewSeconds` · `displayNameKey` · `iconKey` | As for an OpenID Connect provider. |

**Choose the `NameID` format deliberately.** The subject — the `NameID`, or
`subjectAttribute` — is half of the key the identity is linked under, so it must
be stable. Ask for a persistent format, or for an email address or username the
directory does not reuse. A transient `NameID` changes on every login, and an
identity whose subject changes is a new identity each time: under
`autoProvision` it provisions a new account on every login.

### What to register at the identity provider

The identity provider is configured from this server's metadata, served for each
provider at `GET /saml/metadata/<providerId>` as `application/samlmetadata+xml`.
Most identity providers import it from the URL; what it carries is:

| Item | Value |
| --- | --- |
| Entity id (audience) | `spEntityId` |
| Assertion consumer service | `acsUrl`, HTTP-POST binding |
| Signing certificate | `spCertificateFile`, when configured — and the metadata states `AuthnRequestsSigned="true"` when `spSigningKeyFile` is |
| `NameID` format | `nameIdFormat`, when configured |
| Assertions signed | `WantAssertionsSigned` follows `requireSignedAssertion` |

At the identity provider, sign the response or the assertion (or both) with
RSA-SHA256, RSA-SHA512 or ECDSA-SHA256 and exclusive canonicalization — the
defaults of every current identity provider — and send the groups as an
attribute. Enable assertion encryption only where this service provider holds a
key that decrypts it ([Encrypted assertions](#encrypted-assertions)).

### Claim mapping: groups to roles

Every provider of either protocol carries a `TomExternalRoleMapping`:

```yaml
groupsClaim: groups            # a claim, attribute or dotted path
defaultRoles: [employee]       # every login from this provider
roleMapping:
  admins: [tom.admin]          # external group -> Tom roles
  staff: [tom.user, tom.reporting]
```

| Key | Meaning |
| --- | --- |
| `groupsClaim` | The claim (OIDC) or attribute (SAML) carrying the user's groups; `groups` when unset. A dotted path reaches into a nested claim (`realm_access.roles`); a claim whose own name contains a dot (`https://example.com/groups`) is found before the path is split. |
| `roleMapping` | External group → the Tom roles it grants; a single role may be written without a list. |
| `defaultRoles` | Roles every login from this provider receives. |

The groups are read as the provider sends them: a list, a single string — which
is one group and is never split on commas — or nothing. A SAML attribute that
arrives as several `Attribute` elements, one per value, as Keycloak sends it,
contributes every value. Groups the mapping does not name grant nothing: an
identity provider asserts dozens of groups, most about mailing lists, and a group
nobody mapped is not a permission. A `roleMapping` that is not a map of group to
role list fails the start with `oauth.config.invalid_role_mapping`, because a
mistyped security setting must not grant nothing quietly.

**The mapping is applied per login and persisted nowhere.** The roles are
recomputed from the claims on every login and added to that session's principal
beside the roles the local account holds (`applyExternalRoles`), before the
access-control definition completes the principal's rights — so a mapped role
brings everything the definition derives from it. The provider is the authority
for the roles it maps: a user removed from a group at the identity provider loses
the mapped role at their next login. The framework does not write to the
deployment's user store, which it does not own; a deployment that wants the
mapped roles stored reads them off `TomExternalIdentity.roles` in
`provisionFromExternalIdentity`.

### Claim mapping: tenant and organization

A provider that is itself a Tom identity provider — Tom UAM, for the Tom
applications that sign their users in through it — names the user's tenant and
sign-in organization in its tokens. Every provider of either protocol carries a
`TomExternalTenancyMapping` that reads them:

```yaml
tenantClaim: tenant                    # a claim, attribute or dotted path
organizationClaim: organization
organizationParameter: organization    # OIDC only: sent with the authorization request
```

| Key | Meaning |
| --- | --- |
| `tenantClaim` | The claim (OIDC) or attribute (SAML) naming the tenant. The principal is placed in that tenant. A sign-in whose request resolved to another tenant is refused with `login.error.tenant-mismatch` **before** any account is linked or provisioned — a token for one tenant is not a pass to another. |
| `organizationClaim` | The claim or attribute naming the sign-in organization. It becomes the login's organization before the directory is asked for the account, and the principal's organization: the identity provider decides the sign-in organization from the user's memberships, whatever organization the login asked for. |
| `organizationParameter` | The OIDC authorization-request parameter the organization the login asked for is sent under. Signing in for another organization is a new authorization naming it; a provider that still holds the user's session issues the new token without asking for credentials again. SAML has no counterpart. |

A configured claim is required: a token without it is refused
(`login.error.oauth.tenant-missing`, `login.error.oauth.organization-missing`),
and a tenant that is not a tenant id is refused
(`login.error.oauth.tenant-invalid`). An identity provider that is the authority
for tenant and organization does not leave them out, and a session that fell back
to a default would carry the rights of the wrong one. A provider configuring
neither claim leaves the tenant to the request and the organization to the
login. See [tenancy.md](tenancy.md#identity-federation-per-tenant).

### Provisioning modes

`provisioning` decides what a successful login does when no local account is
linked to the identity. The same three modes apply to both protocols:

| `provisioning` | An identity with no linked account |
| --- | --- |
| `autoProvision` (default) | Linked to the existing account carrying the asserted username, or provisioned through `TomExternalIdentityDirectory.provisionFromExternalIdentity`. Just-in-time provisioning: the identity provider is the account register. |
| `linkExisting` | Linked to the existing account carrying the asserted username; refused with `login.error.oauth.no-local-account` when there is none. For accounts created elsewhere — by an administrator, or pushed by SCIM — before their owners first sign in. |
| `refuse` | Refused with `login.error.oauth.no-local-account`. Only identities already linked are admitted. |

`autoProvision` is the default because single sign-on against an enterprise
identity provider is the case this module is built for, and there an employee
the identity provider authenticates is an employee. **A deployment offering a
public provider** — anyone with a Google or GitHub account can authenticate —
**sets `provisioning: refuse` for it**, or `linkExisting` where the asserted
address is trustworthy.

### The SAML flow has three legs

A SAML login is service-provider initiated and runs through the same two calls
as an OpenID Connect login, with one leg the protocol adds in between:

```text
POST /oauth/authorize { providerId }   →  TomSamlFlow.beginAuthorization
        │   stores a pending record whose nonce is the AuthnRequest's ID;
        │   answers the IdP's SSO address + SAMLRequest + RelayState (+ Signature)
        ▼
   (browser at the identity provider; the user signs in)
        │
POST /saml/acs  SAMLResponse, RelayState  →  TomSamlFlow.acceptResponse
        │   spends the pending record, verifies the response, stores the
        │   verified identity under the same handle with the digest of a
        │   fresh one-time code
        ▼
303  https://app.example.com/sso/callback?code&state
        │   (your page, exactly as for an OpenID Connect provider)
        ▼
POST /oauth/complete { code, state }   →  TomSamlFlow.completeAuthorization
        │   checks the code, hands the verified identity to the login
        ▼
TomOAuthAuthenticationService → _completeLogin → the token pair
```

The third leg exists because the identity provider's response arrives as a
**browser form post**, and the answer to a browser form post can only be a page:
a token pair returned there would land in the browser's history and the access
log. The handoff keeps the rule [the OAuth completion](#the-completion-is-your-call-not-the-providers-redirect)
follows — tokens travel only in the body of the application's own call — and lets
a login page treat every provider alike. The code is single-use, its digest is
what is stored, and it is compared in constant time.

A response the validator refuses sends the browser to the same page with
`error=access_denied`, `error_description=<key>` and `state` — the shape an
OAuth provider's refusal takes — and the reason is logged on the server. A post
whose `RelayState` names no pending SAML login answers `400`
(`saml.acs.unknown_state`): there is no page to send the browser to.

Only service-provider-initiated login is supported. An **unsolicited
(identity-provider-initiated) response** carries no `InResponseTo` linking it to
a request this server sent, and is refused; a deployment that offers the login
from the identity provider's portal configures the portal tile to start at the
application's login page instead.

### What a SAML response must be

`TomSamlResponseValidator` refuses a response, with its own key, unless every
one of these holds:

| Requirement | Refused with |
| --- | --- |
| Base64, at most a megabyte decoded, XML, and a `samlp:Response` | `saml.response.malformed` |
| No document type declaration | `saml.response.doctype` |
| `Destination`, when present, is this server's `acsUrl` | `saml.response.wrong_destination` |
| `InResponseTo` names the request this login sent | `saml.response.wrong_request` |
| The response and the assertion are issued by the configured entity | `saml.response.wrong_issuer` |
| The status is `Success` | `saml.response.status_not_success` |
| An encrypted assertion only where this service provider holds a key that decrypts it ([Encrypted assertions](#encrypted-assertions)) | `saml.response.encrypted_unsupported` · `saml.encryption.*` |
| Exactly one assertion | `saml.response.assertion_count` |
| The response or the assertion is signed, and every signature present verifies | `saml.signature.*` |
| The assertion is signed, when `requireSignedAssertion` | `saml.assertion.unsigned` |
| A subject — the `NameID` or `subjectAttribute` | `saml.assertion.missing_subject` |
| A bearer `SubjectConfirmation` for `acsUrl`, this request, and the present moment | `saml.assertion.no_bearer_confirmation` |
| Inside the `Conditions` validity window, within the clock skew | `saml.assertion.not_yet_valid` · `saml.assertion.expired` |
| An `AudienceRestriction` admitting `spEntityId` | `saml.assertion.wrong_audience` |

The pending record is spent when the response arrives, so a response posted twice
finds nothing the second time, and `InResponseTo` binds the response to this
user's request, so a response captured from another user's flow cannot complete
this one.

### Encrypted assertions

An identity provider may encrypt the assertion to this service provider's
certificate (an `EncryptedAssertion`, XML Encryption 1.1). The service-provider
key decrypts it: the tenant's `saml-sp` keys when `TomSamlTenantKeys` is
installed and the tenant in context holds one ([SAML keys per
tenant](#saml-keys-per-tenant)), else the provider's `spSigningKeyFile` key —
the same key that signs the authentication requests. Without a key the response
is refused with `saml.response.encrypted_unsupported`.

The assertion is decrypted into a document of its own, where its own signature
is verified; a response signature covers the `EncryptedAssertion` as it arrived.
The accepted profile (`TomXmlEncryption`):

| Part | Algorithms |
| --- | --- |
| Key transport | `rsa-oaep-mgf1p`, and XML Encryption 1.1 `rsa-oaep` with SHA-1, SHA-256 or SHA-512 and MGF1 with SHA-1 (the default), SHA-256 or SHA-512 |
| Content | `aes128-gcm`, `aes256-gcm`, `aes128-cbc`, `aes256-cbc` |

RSA PKCS #1 v1.5 key transport (`rsa-1_5`) is refused: it is open to
padding-oracle attacks.

### SAML keys per tenant

`TomSamlTenantKeys` keeps a tenant's SAML keys in its tenant key store
([Tenant Keys](#tenant-keys)), each an RSA key under its own purpose:

| Key | Purpose | Does |
| --- | --- | --- |
| Identity-provider signing key | `saml-signing` | Signs the assertions and responses the tenant issues (`signAsIdentityProvider`, its certificate in the signature's `KeyInfo`); published in the tenant's identity-provider metadata ([The SAML identity provider](#the-saml-identity-provider)) |
| Service-provider key | `saml-sp` | Signs the tenant's authentication requests (`TomSamlFlow.beginAuthorization`), decrypts the assertions encrypted to it; published for signing and for encryption in `TomSamlFlow.metadataFor` |

```dart
final saml = TomSamlTenantKeys(tenantKeys);
TomSamlTenantKeys.install(saml);
await TomTenancy.current!.runFor('acme', () async {
  await saml.generateKey(TomTenantKeyPurpose.samlSigning, activate: true);
  await saml.generateKey(TomTenantKeyPurpose.samlServiceProvider, activate: true);
});
```

Each key is published as a self-signed X.509 certificate derived from the key
itself (`TomSelfSignedCertificate`: the same key always gives the same
certificate), so no certificate is stored and every node publishes the same one.

**The roll-over has an overlap.** `generateKey(purpose)` makes the next key,
which the metadata lists beside the active one from then on, so a peer learns
the new certificate before it is used. `rotateTenantKey(purpose:)` makes it
active; the old key, now retired, stays listed and still verifies and decrypts
until its window ends or `withdrawRetiredKeys(purpose:)` withdraws it, which
ends the overlap. During it an assertion signed with either key verifies
against the metadata, and one encrypted to either certificate decrypts.

### The SAML identity provider

`TomSamlIdentityProvider` is the issuing side: a protocol feature, off until
installed, that makes each tenant's issuer `https://<host>/t/<segment>` — the
authorization server's ([`TomOidcIssuerResolver`](#authorization-server)) —
also its SAML entity id, with its endpoints under `<issuer>/saml/`:

```dart
final providers = TomMemorySamlServiceProviderRegistry()
  ..register(
    const TomSamlServiceProvider(
      id: 'wiki',
      entityId: 'https://wiki.example.com/saml',
      applicationId: 'wiki',
      assertionConsumerServices: [
        TomSamlEndpoint(
          binding: TomSamlNames.postBinding,
          location: 'https://wiki.example.com/saml/acs',
          index: 0,
        ),
      ],
    ),
    tenant: 'acme',
  );
TomProtocolFeatures.install([
  TomSamlIdentityProvider(serviceProviders: providers),
]);
```

Its hooks, each with a reference implementation:

| Hook | Reference | Decides |
| --- | --- | --- |
| `TomOidcIssuerResolver` | `TomTenantOidcIssuerResolver` | Which tenant a `/t/<segment>` path names — one issuer for both protocols |
| `TomSamlServiceProviderRegistry` | `TomMemorySamlServiceProviderRegistry` | The registered service providers per tenant (`TomSamlServiceProvider`): entity id, the application it is a client of, assertion consumer services with binding and index, signing and encryption certificates, single logout service, NameID format (persistent by default, transient, emailAddress, unspecified with `nameIdAttribute`), attribute mapping, `wantAssertionsSigned`, `wantAssertionsEncrypted`, `requireSignedRequests`, `idpInitiated` (off by default), active or disabled |
| `TomSamlIdentityProviderSwitch` | `TomStaticSamlIdentityProviderSwitch` | Whether a tenant's identity provider answers at all; off — per tenant, or for all by the emergency switch — every endpoint of the tenant answers `404` |
| `TomSamlIdentityProviderSettings` | `TomStaticSamlIdentityProviderSettings` | Whether requests must be signed (`WantAuthnRequestsSigned`) and the assertion lifetime (five minutes) |
| `TomSamlIdentityProviderKeys` | `TomTenantSamlIdentityProviderKeys` | The signing keys: the tenant's `saml-signing` keys of `TomSamlTenantKeys` — next, active and retired within its window, never a compromised one |
| `TomSamlAuditSink` | `TomAuditTrailSamlAuditSink` | Where the events go (`saml.signOn`, `saml.signOnRefused` with its reason, `saml.logout`, ...) |
| `TomSamlRateLimitClasses` | `TomDefaultSamlRateLimitClasses` | The class of each operation: `samlSingleSignOn` and `samlSingleLogout` in `authentication`, `samlMetadata` in none |
| `TomSamlUserAuthentication` | `TomFixedSamlUserAuthentication`, `TomCallbackSamlUserAuthentication` | The user's sign-in for a sign-on, and whether they may reach the provider's application |
| `TomSamlClaimsProvider` | `TomMapSamlClaimsProvider` | The claims an assertion's attributes are mapped from; only what the provider's mapping names is sent |
| `TomSamlParticipants` | `TomMemorySamlParticipants` | The sign-ons each session holds, which single logout reads |
| `TomSamlNameIdSecrets` | `TomDerivedSamlNameIdSecrets` | The secret persistent NameIDs are derived under; none, no persistent NameID is issued |
| `TomSamlErrorPages` | `TomPlainTextSamlErrorPages` | The page a refused sign-on is answered with |

**The metadata.** `GET /t/<segment>/saml/metadata` answers the tenant's
identity-provider metadata as `application/samlmetadata+xml`: an
`EntityDescriptor` with `entityID` the issuer, an `ID` and a `validUntil`
(`metadataValidity`, seven days), one `IDPSSODescriptor` with
`WantAuthnRequestsSigned` from the tenant's setting, a signing `KeyDescriptor`
per published key — so during a roll-over both certificates are listed, the
retired one until its window ends, and a key put on the compromised list
leaves at once — the NameID formats, and `SingleLogoutService` and
`SingleSignOnService` at `<issuer>/saml/slo` and `<issuer>/saml/sso` for both
the HTTP-Redirect and the HTTP-POST binding. The whole document is signed with
the tenant's active key (an enveloped signature on the `EntityDescriptor`,
RSA-SHA256, or ECDSA-SHA256 for an EC key, its certificate in `KeyInfo`). An
unknown segment and a switched-off tenant answer `404`; a tenant without an
active key answers `503`. The metadata validates against the OASIS SAML 2.0
metadata schema (`test/saml_identity_provider_test.dart`, with the schemas in
`test/fixtures/saml_schema/`).

**Single sign-on.** `GET <issuer>/saml/sso` takes an `AuthnRequest` by the
HTTP-Redirect binding, `POST <issuer>/saml/sso` by the HTTP-POST binding
(`TomSamlSingleSignOn`), each read through `TomSamlXml.parse`. The request is
trusted before anything is asked of the user: its `Issuer` names a registered,
active provider of an enabled application; a signature — required where the
provider or the tenant requires signed requests, verified wherever one is
present — verifies against the provider's signing certificates (the query
signature of the Redirect binding, the enveloped signature of the POST one);
`Destination` is this endpoint (and present on a signed request);
`IssueInstant` lies within `requestLifetime` (five minutes) and `clockSkew`
(sixty seconds); the assertion consumer service it names by URL or index is
registered and of the HTTP-POST binding, else the provider's default one. A
request that fails any of these is answered with the error page
(`TomSamlErrorPages`, a plain-text `400` naming the key by default) and audited
`saml.signOnRefused` with its key; nothing goes to the provider.

The user then signs in through `userAuthentication` (`TomSamlUserAuthentication`)
with the request's `ForceAuthn`, `IsPassive` and requested authentication
contexts. A sign-in page it answers is returned as it is, the request still
unanswered, so the page sends the browser back with it. Once the user is signed
in, the request's `ID` is accepted once per provider in `protocolState`
(`saml.sso.replayed` for a second time), and the hook says whether the user has
access to the provider's application. What the provider can be told goes back
as a SAML status in a signed `Response` without an assertion: `NoPassive`
(`saml.sso.no_passive`), `AuthnFailed` (`saml.sso.authn_failed`),
`RequestDenied` (`saml.sso.access_denied`), `InvalidNameIDPolicy` for a
`NameIDPolicy` the provider is not registered for (`saml.sso.name_id_policy`)
or a NameID the user has no value for (`saml.sso.name_id_unavailable`).

**The response** (`TomSamlSignOnResponse`) is a `samlp:Response` with exactly
one `saml:Assertion`: the tenant's issuer, a fresh `ID` each, `InResponseTo`
the request (absent for an IdP-initiated sign-on), `Destination` and
`Recipient` the assertion consumer service, a bearer `SubjectConfirmation`, a
validity from now for the tenant's assertion lifetime (five minutes by
default) restricted to the provider's entity id, an `AuthnStatement` with the
sign-in's time, a fresh `SessionIndex` and its authentication context class
(`TomSamlAuthnContext`: the session's `acr`, else the REFEDS MFA profile for a
second factor in its `amr`, else `PasswordProtectedTransport` for `pwd`), and an
`AttributeStatement` of only the claims the provider's attribute mapping
names (a name with `:` in the URI name format, else the basic one). The NameID
(`TomSamlNameIds`) is the provider's format: **persistent**, the HMAC-SHA256 of
the subject and the provider's entity id under the tenant's NameID secret
(`nameIdSecrets`, `TomDerivedSamlNameIdSecrets` from one installation secret)
— stable for the provider, different for every other, never the account id;
**transient**, fresh each sign-on; **emailAddress**, the verified address; or
**unspecified**, the claim `nameIdAttribute` names. The assertion is signed with
the tenant's active key where the provider wants signed assertions (the
default), then encrypted to its encryption certificate where it wants
encrypted ones (`TomXmlEncryption.encryptAssertion`); the response is signed
where the provider wants that (`wantResponsesSigned`) and always when the
assertion is not.

It goes out by the HTTP-POST binding (`TomSamlSingleSignOn.postForm`): a page
whose form posts `SAMLResponse` and `RelayState` to the assertion consumer
service, submitted by the one script its content security policy admits
(`script-src` with the script's hash, `form-action` the assertion consumer
service, `default-src 'none'`, no framing), never cached and never referred.
The sign-on is recorded with the user's session in `participants` (its
session index, NameID and provider), which single logout reads, and audited
`saml.signOn`.

**IdP-initiated.** `GET <issuer>/saml/start/<provider>` — from the tenant's
application list, with an optional `RelayState` — sends an unsolicited
response (no `InResponseTo`) to the provider registered under that id, at its
default assertion consumer service, only where its `idpInitiated` is on
(`saml.sso.idp_initiated_off` otherwise).

A configuration that cannot answer is an error page too:
`saml.sso.not_configured` (no user authentication), `saml.sso.no_signing_key`,
`saml.sso.no_name_id_secret` (a persistent NameID without `nameIdSecrets`),
`saml.sso.no_encryption_certificate`.

**Single logout** (`TomSamlSingleLogout`) is front-channel, in both
directions. A provider's `LogoutRequest` arrives at `GET` (HTTP-Redirect) or
`POST` (HTTP-POST) `<issuer>/saml/slo`, read through `TomSamlXml.parse`: its
`Issuer` a registered provider with a single logout service, its signature
verified where the provider or the tenant requires signed requests or where
one is present, `Destination` this endpoint (required when signed), issued
within `requestLifetime` and `clockSkew` and not past its `NotOnOrAfter`, its
`ID` accepted once per provider. Its `NameID` and `SessionIndex` name the
recorded sign-ons (`TomSamlParticipants.byNameId`); every other provider
signed on in those sessions that registered a single logout service then gets
a `LogoutRequest` in turn through the browser — a redirect with the signed
query (HTTP-Redirect) or the auto-submitting form of the enveloped-signed
message (HTTP-POST), signed with the tenant's active key — and its
`LogoutResponse` comes back at `<issuer>/saml/slo`. A provider without a
single logout service is skipped. Once none is left, the sessions end
(`sessions`, `TomSessions.end` with `signOut`), their sign-ons are forgotten,
and the first provider gets its `LogoutResponse` with its `RelayState`:
`Success`, with the second-level `PartialLogout` when a provider answered
anything else. A signed `LogoutRequest` naming no recorded sign-on is answered
`Success` at once — the session is already gone.

The chain's progress is kept in `protocolState`
(`TomProtocolStateKind.samlLogoutChain`) under the id of the `LogoutRequest`
it awaits the answer to, taken once by the `LogoutResponse` that answers it,
for `logoutLifetime` (ten minutes): another node sharing the store carries the
chain on. The sessions' sign-ons are `participants` — `TomMemorySamlParticipants`
by default, one process's memory.

**IdP-initiated.** `TomSamlIdentityProvider.logout(issuer, sessionId,
returnUrl:)` — and `GET <issuer>/saml/logout?return=<url>` for the
application's sign-out page, the session the browser is signed in with read
through `TomSamlUserAuthentication.currentSession` — runs the same chain for a
session that signs out, then redirects to the return URL (a path, or a URL
under the issuer's origin; `saml.slo.bad_return` otherwise; the issuer itself
by default). Every step is audited: `saml.logoutRequestSent` per provider,
`saml.logout` at the end (`failed` for a partial one), `saml.logoutRefused`
with its key for a refusal.

### Security notes

- **The OpenID Connect nonce.** Whenever the scopes include `openid`, the
  authorization request carries a fresh `nonce`, stored with the pending record,
  and the `id_token` must carry it back (OIDC Core §3.1.3.7) or the login fails
  with `oauth.flow.nonce_mismatch`. `state` protects the redirect; the nonce binds
  the token to this flow rather than to any flow at this client.
- **`email_verified`.** Linking an identity to an *existing* account by its
  asserted address is refused with `login.error.oauth.unverified-email` when the
  provider states `email_verified: false`: linking on it would hand the account
  to whoever typed that address into the provider's sign-up form. An absent claim
  is not `false` — SAML identity providers and Entra ID send none, and their
  directories are the organisation's own.
- **The signature profile.** Exactly what SAML peers use and nothing wider:
  exclusive canonicalization, RSA PKCS#1 v1.5 with SHA-256 or SHA-512 or ECDSA
  with SHA-256 on P-256 (its value the raw `r‖s` of RFC 4051 section 3.3, not
  DER), one reference to the signed element's `ID`, the enveloped-signature
  transform, a SHA-256 or SHA-512 digest. SHA-1 is refused for the signature and
  the digest. `TomXmlSignatureVerifier` trusts RSA keys and EC keys on P-256
  (`TomSamlCertificates.verificationKeyOf` reads either from a certificate); a
  key of the other kind, or on another curve, verifies nothing.
  `signEnveloped` signs RSA-SHA256 with an RSA key and ECDSA-SHA256 with an EC
  key, the ECDSA nonce derived from key and message (RFC 6979).
- **`KeyInfo` is ignored.** A signature verifies against the identity provider's
  certificates as configured, never against a key the document encloses —
  otherwise anyone could sign a response with their own key and attach it.
- **Signature wrapping.** A signature is checked on the element it is a direct
  child of; its one reference must name that element's `ID`, which must be unique
  in the document; and the assertion is read only from the element that was
  verified, never found by searching the document. Moving a validly signed
  assertion aside and planting an unsigned one where a careless reader looks
  therefore fails. `test/saml_wrapping_corpus_test.dart` holds the known
  variants — the eight classic signature-wrapping attacks (a forged response or
  assertion before, around or inside the signed one, or the signed one changed
  in place beside an unchanged copy), a forged assertion
  under the assertion prefix in another namespace or unprefixed in the real one,
  comments splitting a signed value (which canonicalization drops, so the value
  read is the whole signed one), `ID` written `Id` or `xml:id`, references to the
  whole document, by XPointer or to a second element, a transform outside the
  profile, a signature below its element, the attacker's key in `KeyInfo`, and a
  document type expanding an entity. It carries no tag, so every
  `testkit :test` — the run before every release — runs it.
- **One hardened parse.** Every SAML message this server reads — a `Response`
  as service provider, an `AuthnRequest`, `LogoutRequest` or `LogoutResponse`
  as identity provider — goes through `TomSamlXml.parse`: base64, at most a
  megabyte decoded and, for the HTTP-Redirect binding, at most a megabyte
  inflated (the inflation stops at the limit, so a DEFLATE bomb is never held
  whole), UTF-8 only, and the root element checked. A message, or a metadata
  document, that declares a document type or an entity is refused before it is
  parsed — the vector for XML external entities and entity expansion, and never
  part of SAML. A response is refused as `saml.response.malformed` /
  `saml.response.doctype`, a request as `saml.request.malformed` /
  `saml.request.doctype`.
- **Redirect-binding signatures.** A message of the HTTP-Redirect binding is
  signed over the query string, not the XML (SAML Bindings 2.0, section
  3.4.4.1). `TomSamlRedirectBinding.verifySignature` rebuilds the signed
  octets — `SAMLRequest` or `SAMLResponse`, `RelayState` when present, `SigAlg`,
  in that order — from the query **as received**, each value still URL-encoded
  by its sender; decoding and re-encoding them would let two encoders that
  differ in case or escaping disagree. A value re-encoded on the way, or a
  signature its sender computed over another order, does not verify
  (`saml.signature.invalid`); `SigAlg` is RSA-SHA256 or ECDSA-SHA256 only
  (`saml.signature.unsupported_algorithm`); a parameter sent twice is refused
  (`saml.redirect.malformed`) rather than guessed at. Where the parameters stand
  in the received query does not matter.
- **Signed requests by the HTTP-POST binding.** `verifyMessage` verifies the
  enveloped signature on a protocol message's root — its one reference naming
  the root's `ID`, unique in the document. `test/saml_xml_profile_test.dart`
  holds the request corpus: an unsigned request, the signed request moved under
  `Extensions` of a forged one, a forged request carrying the original's
  signature, a duplicated `ID`, a comment injected into the `Issuer` (read as
  the whole signed value) and one that also changes it, a reference to another
  `ID`, a key not trusted, a signature below its element, a SHA-1 signature; and
  the parse's and the Redirect binding's refusals, with the ECDSA known-answer
  vector of RFC 6979.

### The interoperability suite

`test/sso_keycloak_test.dart` (tag `sso`) logs in against a real Keycloak 26
over OpenID Connect and over SAML 2.0 — once with a signed response to a signed
request, once with a signed assertion, once with a signed assertion encrypted to
this service provider's certificate — driving the browser's part the way a
browser does, and completes each login through the framework's own path. It
skips itself when no Keycloak is listening, so the default run stays green.
`testkit :test --profile sso` starts one from `docker-compose.sso.yaml` on host port
8089, with the realm in `test/fixtures/keycloak/tom-realm.json`, runs the tagged
tests, and tears it down:

```bash
testkit :test --profile sso
```

### SAML failure keys

| Key | Meaning |
| --- | --- |
| `saml.config.not_a_map` · `saml.config.provider_not_a_map` · `saml.config.missing_value` | The `saml.providers` block is malformed. Startup-time. |
| `saml.config.metadata_not_loaded` | A provider takes a value from its metadata and was read without fetching it; use `TomSamlProviders.load`. |
| `saml.config.metadata_failed` · `saml.config.malformed_metadata` · `saml.config.metadata_issuer_mismatch` | The metadata could not be fetched, is not an identity-provider `EntityDescriptor`, or describes another entity. Startup-time. |
| `saml.config.no_idp_certificate` · `saml.config.unreadable_certificate` · `saml.config.unreadable_key` · `saml.config.unreadable_file` | No signing certificate is configured, or a certificate, key or file cannot be read. Startup-time. |
| `saml.config.unknown_provider` | A request named a SAML provider that is not configured. |
| `saml.acs.unknown_state` | A response's `RelayState` names no pending SAML login — unknown, expired or already used. |
| `saml.flow.not_asserted` · `saml.flow.handoff_mismatch` | The application completed before the identity provider answered, or with another code than the one issued. |
| `saml.response.*` · `saml.assertion.*` | The response was refused — see [What a SAML response must be](#what-a-saml-response-must-be). Reported to the application's page as `error_description`. |
| `saml.signature.missing` · `saml.signature.ambiguous` · `saml.signature.malformed` · `saml.signature.unsupported_algorithm` · `saml.signature.wrong_reference` · `saml.signature.digest_mismatch` · `saml.signature.invalid` | A signature is absent, doubled, malformed, outside the accepted profile, referencing another element, over changed content, or not by a configured key. |
| `saml.xml.unbound_prefix` | The XML uses a namespace prefix it never declares, so it cannot be canonicalised. |
| `saml.request.malformed` · `saml.request.doctype` | A request (`AuthnRequest`, `LogoutRequest`) is not base64, not DEFLATE, too large decoded or inflated, not UTF-8, not XML or not of the kind expected, or declares a document type or an entity. |
| `saml.redirect.malformed` | A query of the HTTP-Redirect binding carries a parameter twice, no message or both a request and a response, or a value that is not URL-encoded. |
| `saml.sso.missing_issuer` · `saml.sso.unknown_provider` · `saml.sso.provider_disabled` · `saml.sso.application_disabled` | The identity provider's single sign-on: the request names no provider, an unregistered one, or one that (or whose application) is disabled. Answered with the error page. |
| `saml.sso.wrong_destination` · `saml.sso.stale` · `saml.sso.missing_id` · `saml.sso.replayed` | The request is addressed elsewhere, issued outside the request lifetime and clock skew, carries no `ID`, or was answered before. Answered with the error page. |
| `saml.sso.unknown_acs` · `saml.sso.unsupported_binding` | The assertion consumer service is not registered, or not of the HTTP-POST binding. Answered with the error page. |
| `saml.sso.idp_initiated_off` | An IdP-initiated start for a provider that takes none. Answered with the error page. |
| `saml.sso.not_configured` · `saml.sso.no_signing_key` · `saml.sso.no_name_id_secret` · `saml.sso.no_encryption_certificate` | The identity provider cannot answer: no user authentication, no active signing key, no NameID secret, no encryption certificate where one is wanted. Answered with the error page. |
| `saml.slo.missing_issuer` · `saml.slo.unknown_provider` · `saml.slo.no_endpoint` | Single logout: a message naming no provider, an unregistered one, or one without a single logout service. Answered with the error page. |
| `saml.slo.wrong_destination` · `saml.slo.stale` · `saml.slo.missing_id` · `saml.slo.replayed` · `saml.slo.unexpected_response` | A logout message addressed elsewhere, issued outside the request lifetime and clock skew, without an `ID`, seen before (or a `LogoutResponse` no chain awaits), or from another provider than the chain awaits. Answered with the error page. |
| `saml.slo.unknown_session` · `saml.slo.bad_return` · `saml.slo.no_signing_key` | An unsigned `LogoutRequest` naming no sign-on, a return URL outside the issuer's origin, no active signing key. Answered with the error page. |
| `saml.sso.no_passive` · `saml.sso.authn_failed` · `saml.sso.access_denied` · `saml.sso.name_id_policy` · `saml.sso.name_id_unavailable` | Answered to the provider as a SAML status (`TomSamlStatusRefusal`): `NoPassive`, `AuthnFailed`, `RequestDenied`, `InvalidNameIDPolicy`. |
| `saml.response.malformed` · `saml.response.doctype` · `saml.response.wrong_destination` · `saml.response.wrong_request` · `saml.response.wrong_issuer` · `saml.response.status_not_success` · `saml.response.encrypted_unsupported` · `saml.response.assertion_count` | The response itself was refused. |
| `saml.assertion.unsigned` · `saml.assertion.missing_subject` · `saml.assertion.no_bearer_confirmation` · `saml.assertion.not_yet_valid` · `saml.assertion.expired` · `saml.assertion.wrong_audience` | The assertion was refused. |
| `saml.encryption.malformed` · `saml.encryption.unsupported_algorithm` · `saml.encryption.undecryptable` | An encrypted assertion is malformed, uses an algorithm outside the profile, or does not decrypt under any service-provider key. |

## User provisioning with SCIM 2.0

Single sign-on answers *who is signing in*; provisioning answers *who has an
account at all*. Over SCIM 2.0 (RFC 7643 and RFC 7644) the identity provider
becomes the register of accounts: it creates users before their owners first
sign in, keeps their attributes and group memberships current, and deactivates
or deletes them when they leave. The module is the service-provider side —
the endpoints Microsoft Entra ID, Okta and any other SCIM client call — in
three layers:

| Layer | Types | What it does |
| --- | --- | --- |
| Resources and store | `TomScimResource`, `TomScimStore`, `TomMemoryScimStore`, `TomSqlScimStore`; `TomScimQueryStore`, `TomScimQuery`, `TomScimPage` | Users and groups kept as the JSON document the identity provider sent, minus what the service owns (`id`, `meta`, a user's `groups`) — or, through a `TomScimQueryStore`, mapped onto the application's own users, groups and organizations |
| Service | `TomScimService`, `TomScimFilter`, `TomScimPath`, `TomScimContext`, `TomScimAuditEvent`, `TomScimUserDeletion` | Create, read, query, replace, patch and delete, independent of HTTP — and the access consequences, the version check and the audit of every change |
| HTTP | `TomScimProvisioning`, `TomScimApi`, `TomScimServer`; `TomScimAuthenticator`, `TomScimSecretAuthenticator`, `TomScimServiceAccountAuthenticator`, `TomScimActor` | The endpoints under `/scim/v2/`, the credentials that admit the identity provider (a static secret, or a service account's OAuth token), and the `application/scim+json` wire format |

`TomScimIdentityDirectory` joins provisioning to single sign-on: a login
resolves to the provisioned account, with roles taken from its groups.

### Enabling SCIM

Nothing is served until a deployment installs a `TomScimProvisioning` at
start-up — before that every SCIM path answers `404` with
`scim.not_enabled`. `TomScimServer` is a component, so its endpoints are
mounted by the endpoints pipeline like every other; installing the
provisioning is what switches them on:

```dart
final store = TomSqlScimStore.named('main', createSchema: false);

TomScimProvisioning.install(
  TomScimProvisioning.fromConfiguration(TomScimService(store)),
);
```

`fromConfiguration` reads the `scim` block of the server configuration:

```yaml
scim:
  bearerTokens:
    - ${SCIM_TOKEN_ENTRA}     # one per identity provider; several during a rotation
  baseUrl: https://app.example.com/scim/v2   # behind a proxy; optional
```

| Key | Meaning |
| --- | --- |
| `scim.bearerTokens` | The secrets an identity provider may present on a request outside every tenant — a list, or a single string. At least one secret, here or for a tenant, is required: `fromConfiguration` throws `scim.not_enabled` when none is configured, because an endpoint that admits nobody is a configuration mistake worth stopping the start for. |
| `scim.tenants.<id>.bearerTokens` | The secrets of one tenant's identity provider. A request that resolves to the tenant is admitted only by these — not by another tenant's and not by the deployment's — so no single secret writes into every tenant. |
| `scim.serviceAccountRole` | A role: a service account holding it is admitted by the OAuth access token it obtained with the client-credentials grant — see [SCIM clients as service accounts](#scim-clients-as-service-accounts). With this key set, no secret is required. |
| `scim.baseUrl` | The address resources are published under (`meta.location`, `$ref`, the `Location` header). By default, the address the request arrived at — set it when a proxy rewrites the host or path. |

The secrets are held only as SHA-256 digests and a presented secret is
compared against every one of them in constant time, so a rotation is two
entries for as long as the identity provider takes to switch. A request
without a configured secret is answered `401` with
`WWW-Authenticate: Bearer realm="scim"` and `scim.unauthorized`.

In a multi-tenant deployment the resources follow the tenant too:
`TomSqlScimStore.named` reaches the table of the tenant in context and reads only
its rows, and `TomMemoryScimStore` keeps a partition per tenant. Two tenants'
identity providers each see only their own users and groups, and the same
`userName` in two tenants is two users. See
[tenancy.md](tenancy.md#identity-federation-per-tenant).

### SCIM clients as service accounts

Instead of a static secret, a SCIM client can authenticate as a service
account of the tenant: it obtains an access token from this server with the
client-credentials grant and sends it as the bearer. A
`TomScimServiceAccountAuthenticator` — installed by `scim.serviceAccountRole`,
or passed in `TomScimProvisioning(authenticators: ...)` — verifies the token as
every token of this server is verified (signature, the tenant's issuer and
audience, lifetime), turns it into the service account's principal, refuses a
principal of another tenant, and admits it when it may provision
(`TomScimServiceAccountAuthenticator.withRole`, or any `mayProvision`
predicate). A service account without the right is answered `403`
(`scim.forbidden`); the static secrets keep working beside it.

The admitted caller is a `TomScimActor` — the service account (`kind:
serviceAccount`, its principal) or the secret (`kind: secret`, named `scim` or
`scim:<tenant>`) — and stays in the zone for the rest of the request
(`TomScimActor.current`). A service account's principal is also the zone's
`TomPrincipal`, so rights checks and the audit trail see the service account
rather than an anonymous caller. An application with another credential —
an mTLS client, an API key — implements `TomScimAuthenticator` and passes it
in `authenticators`; the authenticators are tried after the secrets.

Installing also claims `/scim/v2/` in `TomEndpointCredentials` (see
[server](server.md#endpoint-owned-credentials)). The identity provider's
secret is not a token of this deployment, and the framework's bearer
middleware would otherwise verify it as a JWT, refuse it, and log a refused
credential on every call; for a claimed path it leaves the header to the
endpoint. `TomScimProvisioning.reset()` uninstalls and releases the claim.

### Configuring Entra ID and Okta

At the identity provider, provisioning is configured with two values and a set
of attribute mappings:

| Setting | Value |
| --- | --- |
| Tenant URL (Entra ID) / SCIM connector base URL (Okta) | `https://<host>/scim/v2` |
| Secret token (Entra ID) / API token, authentication mode *HTTP Header* (Okta) | One of the `scim.bearerTokens`, or of the tenant's `scim.tenants.<id>.bearerTokens` |
| Unique identifier field (Okta) | `userName` |

The attribute mappings the service relies on:

| SCIM attribute | Typical source | Used for |
| --- | --- | --- |
| `userName` | Entra ID `userPrincipalName`; Okta username | The account's name — unique, compared case-insensitively, and the username a login resolves |
| `active` | Entra ID `Switch([IsSoftDeleted], …)`; Okta's deactivation | Deactivation — see [Deprovisioning revokes access](#deprovisioning-revokes-access) |
| `emails[type eq "work"].value` | `mail` / primary email | The account's email; the `primary` one, or the first |
| `name.givenName` · `name.familyName` | `givenName` · `surname` | The account's first and last name |
| `externalId` | Entra ID `objectId`; Okta's user id | The identity provider's own id, kept for its reconciliation |
| `displayName` (groups) | The group's name | The name a role mapping is keyed on |
| `members` (groups) | Group membership | The roles a login receives |

Every other attribute an identity provider maps — `title`, `phoneNumbers`,
the enterprise extension's `department` or `manager` — is kept in the
resource's document and returned as sent, which is what the identity
provider's own reconciliation reads back. For groups, enable group
provisioning (Entra ID: *Provision Microsoft Entra ID Groups*; Okta: *Push
Groups*): a group's membership is what the roles of its members come from.

Before creating a user, both identity providers query for it —
`GET /scim/v2/Users?filter=userName eq "…"` — and create it only when the
query finds nothing. That query is answered by one lookup in the store rather
than a scan.

### The SCIM endpoints

All under `/scim/v2`, all `@TomPublicAccess` to the framework and
authenticated by `TomScimServer` against the installed secrets, all answered
in `application/scim+json`:

| Method | Path | Answer |
| --- | --- | --- |
| `GET` | `/ServiceProviderConfig` | What is supported — see below |
| `GET` | `/ResourceTypes` | `User` and `Group`, as a list response |
| `GET` | `/ResourceTypes/<name>` | One resource type |
| `GET` | `/Schemas` | The `User` and `Group` schemas, as a list response |
| `GET` | `/Schemas/<schemaId>` | One schema, by its URN |
| `GET` | `/Users` | A page of users matching `filter` |
| `POST` | `/Users` | `201` with the created user and a `Location` header |
| `GET` | `/Users/<id>` | One user; `404` for an unknown id |
| `PUT` | `/Users/<id>` | The user, replaced |
| `PATCH` | `/Users/<id>` | The user, with the operations applied |
| `DELETE` | `/Users/<id>` | `204` |
| `GET` | `/Groups` | A page of groups matching `filter` |
| `POST` | `/Groups` | `201` with the created group and a `Location` header |
| `GET` | `/Groups/<id>` | One group |
| `PUT` | `/Groups/<id>` | The group, replaced |
| `PATCH` | `/Groups/<id>` | The group, with the operations applied |
| `DELETE` | `/Groups/<id>` | `204` |

A user's representation carries `groups` — every group it is a member of, as
`value`, `display`, `$ref` and `type: direct` — derived from the groups and
read-only. A group's `members` carry a `$ref` to the member. Every resource
carries `meta` with `resourceType`, `created`, `lastModified`, `location` and
`version` (`W/"<n>"`, counting the changes).

### What is supported

The subset identity providers use, which is what their own validators exercise:

| Feature | Supported |
| --- | --- |
| Users and groups | Create, read, query, replace (`PUT`), patch, delete |
| Filtering | `eq` `ne` `co` `sw` `ew` `gt` `ge` `lt` `le` `pr`; `and`, `or`, `not ( … )`, parentheses; `attr.sub`, a schema-URN prefix, and value filters `attr[filter]` |
| Paging | `startIndex` (1-based) and `count` — `100` when a query names none, at most `200` (`filter.maxResults`) |
| Projection | `attributes` and `excludedAttributes`; `schemas`, `id` and `meta` are always returned |
| Discovery | `ServiceProviderConfig`, `ResourceTypes`, `Schemas` |
| Uniqueness | `userName` among users and `displayName` among groups, case-insensitively — a second one is `409` `uniqueness` |
| Enterprise extension | Kept and patched; advertised as an optional extension of `User` |

Attribute names are case-insensitive, and so is string comparison, except for
the attributes SCIM defines as case-exact — `id`, `externalId` and the `value`
of a member or group reference.

**Not supported, and said so in `ServiceProviderConfig`:** bulk operations,
sorting, `/Me`, `POST …/.search`, and changing passwords. The identity
providers that are the target do not use them; a client that does reads the
configuration and does not ask.

### Versions and If-Match

Every resource is answered with an `ETag` header — its `meta.version`,
`W/"<n>"` — and `ServiceProviderConfig` announces `etag.supported: true`. A
`PUT`, `PATCH` or `DELETE` that sends `If-Match` is applied only while the
resource still has a version it names (`W/"3"`, `"3"`, a list of them, or `*`
for any); otherwise it is answered `412 Precondition Failed`
(`scim.precondition_failed`) and nothing changes. A request without
`If-Match` is applied unconditionally — Entra ID and Okta send none.

### A domain user store

A deployment whose accounts live in its own tables — users, groups,
organizations with columns and indexes — implements `TomScimQueryStore`
rather than keeping SCIM's documents. It renders its domain objects as SCIM
resources, and three more methods keep a query from reading every resource:

| Method | The service calls it for |
| --- | --- |
| `query(type, TomScimQuery)` | every `GET /Users` and `GET /Groups`: the parsed filter and the page (`startIndex`, `count`) are handed over, and the store answers a `TomScimPage` — the page's resources and `totalResults` — from its indexes |
| `groupsOf(memberId)` | a user's `groups` in every representation, and taking a deleted user out of its groups — instead of listing every group |
| `findMatches(document)` | account matching: the existing users that are the same person (same `externalId`, same primary e-mail) |

The filter is evaluated against a resource's representation, `groups`
included; a store answers what its indexes serve and may evaluate the rest
with `TomScimFilter.matches`. The service's settings decide what a change does
to a domain account:

| Setting | Effect |
| --- | --- |
| `userDeletion: TomScimUserDeletion.freeze` | A `DELETE` of a user sets `active: false` — the store freezes the account — instead of deleting it; the user's sessions are revoked all the same. |
| `matchExisting: true` | A created user that matches one existing account is linked to it: the account is replaced and keeps its id (answered `201`, audited as `link`). Two or more candidates refuse the request `409 uniqueness` (`scim.match_ambiguous`) and nothing is created, until an administrator resolves the match. |
| `origin` | Recorded by the store on what SCIM creates — `scim` by default; the store reads it from `TomScimContext.current`, with the actor. |

Uniqueness is the store's scope: `findByName` answers within it — a tenant, an
organization — and a store may refuse a write itself with a
`TomScimException` (`scim.uniqueness`), an e-mail unique in the tenant, say.
Attributes the domain has no column for (the enterprise extension's
`manager`, `title`, a custom extension) are the store's extension attributes;
the enterprise `department` can map onto an existing organization. Rendering
them back as sent is what the identity provider's reconciliation reads.

`tom_core_server`'s own suite runs the whole interoperability suite — the
requests Entra ID and Okta send — over such a store of typed users, groups and
organizations (`test/fixtures/scim_domain_store.dart`), and shows that a
filtered query over 100,000 users reads only the resources it answers.

### Auditing SCIM changes

Every change is handed to `TomScimService.audit` as a `TomScimAuditEvent`:
the operation (`create`, `link`, `replace`, `patch`, `delete`, `freeze`), the
resource type, id and name, the document before and after, and the
`TomScimActor`. The default, `TomScimService.recordInAuditTrail`, writes it to
the framework's audit trail when one is installed: target `scim.User` or
`scim.Group`, the resource id as `targetKey`, attributed to the service
account's principal or to the secret's name. A deployment passes its own hook
to write elsewhere.

### PATCH forms accepted

RFC 7644 PATCH is written loosely by identity providers, and the service
accepts the forms they send:

- **Operation names in any case** — `Add`, `Replace`, `Remove` as Entra ID
  writes them, `add` as Okta does.
- **`active` as the string `"False"` or `"True"`** — Entra ID has sent the
  boolean as a string; any other non-boolean `active` is `scim.invalid_value`.
- **An operation without a `path`**, whose value is an object of attributes —
  including an extension object keyed by its schema URN, whose attributes are
  applied under the extension.
- **Sub-attribute paths** — `name.givenName`.
- **Schema-qualified paths** —
  `urn:ietf:params:scim:schemas:extension:enterprise:2.0:User:department`.
- **Value-filtered paths** — `emails[type eq "work"].value`. When no element
  matches an `eq` filter on `add` or `replace`, the element the filter
  describes is created, which is what an identity provider sending this form
  for a user with no work email expects; for any other filter that matches
  nothing the operation is `scim.no_target`.
- **Membership changes** in all three shapes: `add` on `members` with a list of
  `{value}`, `remove` on `members` with a list of `{value}` (Entra ID), and
  `remove` on `members[value eq "<id>"]` (Okta). Adding a member already present
  adds nothing.

```json
{
  "schemas": ["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
  "Operations": [
    {"op": "Replace", "path": "active", "value": "False"},
    {"op": "Add", "path": "emails[type eq \"work\"].value", "value": "ada@example.com"},
    {"op": "Remove", "path": "members", "value": [{"value": "17"}]}
  ]
}
```

What is refused: an attribute the service owns (`id`, `meta`, `schemas`, a
user's `groups`) is `scim.mutability`; a `remove` without a path is
`scim.no_target`; a body without an `Operations` list, or an unknown operation,
is `scim.invalid_syntax`; a member that is neither a user nor a group is
`scim.invalid_value`. A PATCH is applied to a copy and validated whole, so a
request with one bad operation changes nothing.

### Deprovisioning revokes access

A provisioning change that takes access away is applied to the sessions the
user already holds, not only to the next login. `TomScimService.revoke` —
`TomCacheInvalidator.revokePrincipal` by default — is called for every
affected username:

| Change | Revoked |
| --- | --- |
| a user is deactivated (`active` becomes `false`) | that user |
| a user is deleted | that user |
| a user's `userName` changes | the old name |
| a group's membership changes | every member added or removed |
| a group is renamed or deleted | every member |

`revokePrincipal` refuses every token the user holds that was issued at or
before the revocation, and drops the principals cached for them. Through the
cross-node invalidation channel (see
[cache](cache.md#cross-node-invalidation)) that reaches every node within the
channel's staleness bound — so a user removed at the identity provider is
refused everywhere in the time an invalidation takes, not when their token
expires.

A group change revokes because the roles a session carries are derived from
its groups: the client re-authenticates and receives a token with the roles the
groups now grant — fewer after a removal, more after an addition. A
deactivated user's next login is refused by `TomScimIdentityDirectory` with
`login.error.scim.inactive`; a deleted user's next login finds no account.
Deleting a user also takes it out of every group it was a member of.

A deployment that mirrors the provisioned accounts into a user table of its
own passes its own `revoke` to `TomScimService` and calls
`revokePrincipal` from it, so the mirror and the revocation happen together.

### Single sign-on over provisioned accounts

`TomScimIdentityDirectory` is the `TomExternalIdentityDirectory` over the
provisioned users. Installed under `TomOAuthAuthenticationService`, it makes
single sign-on and provisioning meet in one place:

```dart
TomAuthenticationServer.globalSettingUserAuthenticationService =
    TomOAuthAuthenticationService(
      directory: TomScimIdentityDirectory(
        store,
        roleMapping: const TomExternalRoleMapping(
          roles: {
            'Admins': ['tom.admin'],
          },
        ),
      ),
    );
```

with the identity provider configured `provisioning: linkExisting` (see
[Provisioning modes](#provisioning-modes)) — the login links to the
provisioned account and never creates one:

```yaml
oauth:
  providers:
    entra:
      discovery: true
      issuer: https://login.microsoftonline.com/<tenant-id>/v2.0
      clientId: ${ENTRA_CLIENT_ID}
      clientSecret: ${ENTRA_CLIENT_SECRET}
      redirectUri: https://app.example.com/sso/callback
      usernameClaim: preferred_username   # the value provisioned as userName
      provisioning: linkExisting
```

The provider's username claim must carry the value the identity provider
provisions as `userName` — for Entra ID, `preferred_username` against a
`userName` mapped from `userPrincipalName` — because that is the name the
directory looks the account up by.

| Account | Answer |
| --- | --- |
| not provisioned | `null` — the login takes its provider's provisioning branch, which under `linkExisting` refuses it with `login.error.oauth.no-local-account` |
| provisioned and active | a principal whose roles come from its groups |
| provisioned and inactive | refused, `login.error.scim.inactive` (`TomLoginFailure.accountProblem`) |

The principal's user carries `userName`, the given and family name, the primary
email (or the first), and `scimId` and `externalId` in its attributes; the
names of the groups it is a member of are in `aci.groups`. Roles are derived on
every login, through the directory's `roleMapping` applied to the groups'
**display names** — its `groupsClaim` is not consulted, because the groups come
from the store, not from a claim. A group change at the identity provider
therefore reaches the next session, and, because the service revokes the
members of a changed group, the current one too.

### Where provisioned resources are kept

| Store | For |
| --- | --- |
| `TomMemoryScimStore` | A single node, a test, or a deployment that mirrors the resources into its own user table through `revoke`. Ids are a counter; everything is lost on restart. |
| `TomSqlScimStore` | A deployment with more than one node, or with provisioned users that must outlive a restart. |

`TomSqlScimStore` keeps one row per resource in `tom_scim_resource`
(`defaultScimResourceTable`), declared once by `scimResourceTable(table)` and
listed by `frameworkOwnedTables` (see
[db_migration](db_migration.md)):

| Column | Type | Meaning |
| --- | --- | --- |
| `id` | `BIGINT` auto-increment, primary key | The resource's SCIM `id`, in decimal — never reused |
| `resource_type` | `VARCHAR(16)` | `User` or `Group` |
| `name_key` | `VARCHAR(191)` | The name attribute, lower-cased; unique per `resource_type` within a tenant |
| `external_id` | `VARCHAR(191)`, nullable | The identity provider's `externalId`; indexed with `tenant` and `resource_type` |
| `document` | `LONGTEXT` | The resource's JSON without `id` and `meta` |
| `created_at` · `last_modified` | `DATETIME(6)`, UTC | The lifecycle instants |
| `version` | `BIGINT` | The change counter, published as `meta.version` |
| `tenant` | `VARCHAR(32)` | The tenant the resource belongs to, `''` for none; every statement names the tenant in context |

The unique `(tenant, resource_type, name_key)` key arbitrates the one race the store
has: two identity-provider requests creating the same user at once both pass
the service's uniqueness check, and only one of them writes. The reference
migration is
`example/authentication/migrations/tenant/default/main/[4]-create_tom_scim_resource.sql`;
`scimResourceTableDdl(table)` returns the same `CREATE TABLE`, and
`test/framework_schema_test.dart` fails if the two drift apart. With
`createSchema: true` (the default) the store creates the table on first use; a
deployment whose schema is owned by the migration module passes `false`.

### SCIM error keys

Every refusal is a `TomScimException` (`clientThrow: true` — the message
describes the caller's own request, and the identity provider shows it to the
administrator who configured it), answered with its status and the SCIM error
body (RFC 7644, section 3.12): `schemas`, `status`, `scimType` and `detail`.

| Key | Status | `scimType` | Meaning |
| --- | --- | --- | --- |
| `scim.not_found` | 404 | — | No resource, resource type or schema has that id. |
| `scim.uniqueness` | 409 | `uniqueness` | Another user has the `userName`, or another group the `displayName`, in any case. |
| `scim.invalid_filter` | 400 | `invalidFilter` | The `filter` parameter cannot be read. |
| `scim.invalid_path` | 400 | `invalidPath` | A PATCH `path` cannot be read. |
| `scim.invalid_value` | 400 | `invalidValue` | A resource without its name attribute, a non-boolean `active`, a `members` that is not a list, or a member that is neither a user nor a group. |
| `scim.invalid_syntax` | 400 | `invalidSyntax` | The body is not a JSON object, or a PATCH has no `Operations` list or an unknown operation. |
| `scim.no_target` | 400 | `noTarget` | A `remove` without a path, or a value filter that matches nothing. |
| `scim.mutability` | 400 | `mutability` | A PATCH of `id`, `meta`, `schemas` or a user's `groups`. |
| `scim.unauthorized` | 401 | — | The request carries neither a configured bearer secret nor a token an authenticator admits. |
| `scim.forbidden` | 403 | — | A service account of this server that may not provision (`TomScimServiceAccountAuthenticator`). |
| `scim.precondition_failed` | 412 | — | `If-Match` names a version the resource no longer has. |
| `scim.match_ambiguous` | 409 | `uniqueness` | Account matching found two or more existing accounts for the created user. |
| `scim.not_enabled` | 404 | — | No `TomScimProvisioning` is installed; or, at start-up, nobody is admitted — no secret and no authenticator. |
| `scim.store.unknown_datasource` | — | — | `TomSqlScimStore.named` names a data source that is not registered; raised at start-up as a `TomServerException`. |

The one key raised to a login rather than to the identity provider:

| Key | Exception | Meaning |
| --- | --- | --- |
| `login.error.scim.inactive` | `TomLoginException` (`accountProblem`) | The account has been deactivated by its identity provider. |

## Identity export

When a Tom application moves its users to Tom UAM, it exports its identities
once into Tom UAM's JSON import format — one standard export, not a script per
application. tom_core has no user table: the accounts and their roles belong
to the application's `TomAuthenticationService`, so the export asks the
application for them through a hook, `TomIdentityExportAccounts`, and reads
tom_core's own tables directly (`TomSqlIdentityExportSource`):

| Source | Becomes |
| --- | --- |
| The application's accounts (the hook) | user records — principal id, username, e-mail, display name, status, last activity, the password hash, second-factor kinds, organizations, groups, category — and their roles as role grants (organization, application, role) |
| `tom_principal_resource_grant` | resource grants at the level `TomResourceRoleRegistry` resolves for the role, the role kept as `sourceRole` |
| `tom_principal_delegation`, mode `share`, active | resource grants of the delegate (`via: share`, `sharedBy`) |
| `tom_external_identity` (by `local_username`) | external identity link records (issuer, subject) |
| `tom_user_two_factor_enrolment` | the user's `secondFactorKinds` — the mechanism only; `secret_data` is never read |
| `tom_user_preference` | preference records |

The hook pages over the accounts of one tenant:

```dart
class TodoAccounts implements TomIdentityExportAccounts {
  TodoAccounts(this.users);

  final UserRepository users;

  @override
  Future<TomExportedAccountPage> accounts({
    required String? tenant,
    required int offset,
    required int limit,
  }) async {
    // The tenant is also in context, so the repository reads its rows.
    final page = await users.findAll(TomPageRequest(offset: offset, limit: limit));
    return TomExportedAccountPage([
      for (final u in page)
        TomExportedAccount(
          principalId: u.id,
          username: u.username,
          email: u.email,
          displayName: u.displayName,
          status: u.locked ? 'frozen' : 'active',
          lastActivity: u.lastLoginAt,
          passwordHash: u.passwordHash,
          passwordSpec: u.hashSpec,
          roles: [for (final r in u.roles) TomExportedRole(r.name, organization: r.org)],
        ),
    ], hasMore: page.length == limit);
  }
}

final export = TomIdentityExport(
  application: 'todo',
  accounts: TodoAccounts(userRepository),
  apiKeys: TomApiKeys.current?.store,      // service accounts and keys to list
  manifest: TomIdentityExportManifest.fromFile('uam_manifest.yaml'),
);
await export.writeTenants('/secure/export', ['acme', 'globex'], dryRun: true);
await export.writeTenants('/secure/export', ['acme', 'globex']);
```

- **One file per tenant** — `<application>.<tenant>.identity-export.json`,
  format `tom-uam-identity-import`, version 1. Every user's source key is
  `<application>/<tenant>/<principal id>`; Tom UAM's import report maps each to
  the account it created or matched, which the application uses to re-key its
  own per-user data. Without tenancy the tenant is `default`.
- **The password hash is carried over unchanged** (`<salt>$<key>`) with its
  `scheme` — the spec's `Argon2;variant,version,iterations,memoryKiB,lanes,keyLength`
  — and its `encoding`: a spec with tom_crypto's encoding segment is
  `utf8-nfkc` (UTF-8 of the NFKC-normalized password); a spec without it was
  written before that fix and is marked `codeUnits8`. A peppered hash names its
  `pepperVersion`; the pepper is not in the file, and the summary counts such
  hashes.
- **Not exported:** `tom_resource_grant` (role definitions arrive through the
  application's manifest), second-factor secrets and passkeys,
  `tom_external_identity_token`, `tom_oauth_state`, `tom_scim_resource`,
  service accounts and API keys (issued anew by the tenant), absences and
  intentional delegations, the audit trail. The file's `summary.toRecreate`
  lists the service accounts, API keys and delegations a person must recreate;
  `summary.unknownRoles` the role names the manifest lacks.
- **Run by a person** on the application's server, never scheduled. A dry run
  builds the same text and writes nothing. Two runs over the same data give the
  same bytes apart from `exportedAt`.
- **The file holds password hashes.** It is written owner-only (`0600`); delete
  it once Tom UAM has imported it.
- **The schema** is the package's `schemas/tom-uam-identity-import-1.schema.json`
  (`identityExportSchemaJson`, JSON Schema 2020-12), checked into tom_core until
  Tom UAM publishes its import schema.

This is not the tenant backup: `TomTenancy.exportTenant` (`tom-tenant-backup/1`)
copies a tenant's rows for a restore; the identity export moves identities to
another system.

The export refuses two things, each as a `TomIdentityExportException`:

| Key | Raised when |
| --- | --- |
| `identity_export.source.unknown_datasource` | `TomSqlIdentityExportSource` reads the second-factor enrolments from a data source that is not a registered SQL data source. |
| `identity_export.manifest.without_roles` | `TomIdentityExportManifest.fromFile` reads a manifest with no top-level `roles` list. |

## Authorization server

tom_core_server is also an OAuth 2.0 / OpenID Connect **authorization
server**: each tenant's issuer `https://<host>/t/<segment>` signs its users in
for the tenant's applications and issues their tokens. It is a protocol
feature, off until installed:

```dart
TomProtocolFeatures.install([
  TomAuthorizationServer(
    clients: TomMemoryOidcClientRegistry()
      ..register(
        TomOidcClient(
          clientId: 'todo-web',
          authMethod: TomOidcClientAuthMethod.none,
          redirectUris: ['https://todo.example.com/callback'],
          scopes: {'openid', 'profile', 'email'},
        ),
        tenant: 'acme',
      ),
    userAuthentication: TomCallbackOidcUserAuthentication(mySignIn),
  ),
]);
```

The issuers are the tenants' issuers of `TomTenantIssuers` whose path is
`/t/<segment>` ([Tenant Issuers](#tenant-issuers)); each publishes its
discovery document at `<issuer>/.well-known/openid-configuration` and its key
set at `<issuer>/.well-known/jwks.json` — the feature's own route, answering
the issuer hook's `keySet` (with `TomTenantOidcIssuerResolver`, what
`TomTenantJwksServer` publishes too).
Discovery announces the endpoints under the issuer — `authorize`, `token`,
`userinfo`, `introspect`, `revoke`, `logout` —, the response type `code`, PKCE
with `S256` only, the grant types (authorization code, refresh token, client
credentials, token exchange), the scopes and claims of the hooks, the signing
algorithms of the tenant's keys and the client authentication methods.

### The hooks

An installation decides everything about its users and clients through
hooks; each has a reference implementation the samples use:

| Hook | Decides | Reference implementation |
| --- | --- | --- |
| `TomOidcIssuerResolver` | the issuer a request's `/t/<segment>` names, and its keys | `TomTenantOidcIssuerResolver`, over `TomTenantIssuers` |
| `TomOidcClientRegistry` | the registered clients (`TomOidcClient`): redirect URIs matched exactly, grant types, scopes, how it authenticates, its secret as a hash, whether it is first-party | `TomMemoryOidcClientRegistry` |
| `TomOidcUserAuthentication` | signing the user in or up for an authorization request (`prompt`, `max_age`, `acr_values`), answered as `TomOidcSignedIn` with `sub`, `amr`, `acr`, `auth_time` and the session, `TomOidcInteractionRequired` with the page to show, or `TomOidcInteractionRefused` | `TomFixedOidcUserAuthentication`, `TomCallbackOidcUserAuthentication` |
| `TomOidcConsentStore` | the scopes each user consented to per client, with when, and the tenant's consent period | `TomMemoryOidcConsentStore` |
| `TomOidcConsentPrompt` | asking the user's consent to the scopes the store lacks, answered `TomOidcConsentGiven`, `TomOidcConsentInteraction` with the consent page, or `TomOidcConsentDenied` | `TomAutoOidcConsentPrompt` (consents to everything, for tests and samples), `TomCallbackOidcConsentPrompt` |
| `TomOidcClaimsProvider` | the user claims of the ID token, the access token and userinfo, per client and scope | `TomMapOidcClaimsProvider` (the standard scopes' claims) |
| `TomOidcScopePolicy` | the scopes a client is granted and the audience of its tokens | `TomDefaultOidcScopePolicy` (a client's own scopes; another is `invalid_scope`) |
| `TomOidcGrantPolicy` | the grants a client may use, refresh tokens, token exchange | `TomDefaultOidcGrantPolicy` (registered grants; a refresh token with `offline_access` or for a first-party client; token exchange refused unless allowed) |
| `TomOidcAuditSink` | where each protocol event (`TomOidcEvent`) goes | `TomAuditTrailOidcAuditSink` (the audit trail), `TomMemoryOidcAuditSink` |
| `TomOidcLogoutPages` | the end-session endpoint's confirmation page (a logout without `id_token_hint`) and signed-out page | `TomDefaultOidcLogoutPages` (two plain HTML pages) |
| `TomOidcRateLimitClasses` | the rate-limit class of each endpoint (`TomOidcOperations`) | `TomDefaultOidcRateLimitClasses` (authorize, token, logout in `authentication`; userinfo, introspection, revocation in `authorization`) |

### The authorization endpoint

`GET` and `POST <issuer>/authorize` run the authorization code flow
(`TomOidcAuthorizationEndpoint`), in this order:

1. **The client and its redirect URI.** `client_id` must name a registered
   client and `redirect_uri` one of its registered URIs, exactly (its query
   included). Until both hold — and for a parameter sent twice — the request
   is answered with an error page, `400`, never a redirect: nobody can make
   the server send a browser somewhere the client did not register.
2. **The request.** `response_type` must be `code`
   (`unsupported_response_type`); request objects are refused; the client
   must be allowed the authorization code grant (`unauthorized_client`);
   PKCE is required with `S256` only — no `code_challenge`, the method
   `plain` or none (which defaults to `plain`), or a challenge that is no
   S256 challenge are `invalid_request`; `scope` goes through the scope
   policy (`invalid_scope`); `prompt=none` with other values and a `max_age`
   that is no number of seconds are `invalid_request`.
3. **The sign-in.** The user-authentication hook is asked with `prompt`,
   `max_age`, `acr_values` and `login_hint`, and `forceSignIn` for
   `prompt=login`. A sign-in page it answers is answered; with
   `prompt=none` it is `login_required` instead. A sign-in older than
   `max_age` is asked for again with `forceSignIn`; still too old, or with
   `prompt=none`, it is `login_required`. The hook's refusal goes back to the
   client as it names it. A single sign-on from another address than the
   session's is decided by the sign-in policies again
   ([Asked again at a refresh and a single sign-on](#asked-again-at-a-refresh-and-a-single-sign-on)).
4. **Consent.** A first-party client is granted its scopes without asking.
   For any other, the scopes the consent store lacks — all of them with
   `prompt=consent` — are asked of the consent prompt; what the user consents
   to is recorded with its time, so the next request does not ask again. A
   consent holds for the tenant's consent period, which the consent store
   answers (`TomOidcConsentStore.consentPeriod(issuer)`; `null`: it does not
   expire); past it the scope is missing again (`TomOidcConsents.granted`) and
   the next authorization asks for it, and consenting renews it.
   `TomMemoryOidcConsentStore(periodOf: ...)` answers the period per issuer. With `prompt=none`,
   or without a consent prompt, a missing consent is `consent_required`; a
   refusal is `access_denied`.
5. **The code.** 32 random bytes, kept once in the one-time protocol state
   (`protocolState`, a `TomSqlProtocolStateStore` for a cluster) for
   `codeLifetime` (60 seconds) with what its exchange needs: the client, the
   redirect URI, the PKCE challenge, the `nonce` (for the ID token), the
   granted scopes, the subject, the session, `auth_time`, `acr` and `amr`.
   The browser goes back to the redirect URI with `code`, `state` unchanged
   and `iss` (RFC 9207).

Every refusal after step 1 goes back to the redirect URI as RFC 6749
§ 4.1.2.1 says — `error`, `error_description`, `state` and `iss`, the
registered query kept — and is an audit event (`oidc.authorize.refused`); an
issued code is `oidc.code.issued`. The endpoint counts in the rate-limit class
of `oidcAuthorize`. The suite is `test/oidc_authorization_endpoint_test.dart`.

### The token endpoint

`POST <issuer>/token` (`TomOidcTokenEndpoint`) answers a client authenticated
as it is registered ([Client authentication](#client-authentication)) for the
grant its `grant_type` names: none is `invalid_request`, an unknown one
`unsupported_grant_type`, one the grant policy does not give the client
`unauthorized_client`. Every answer is JSON with `Cache-Control: no-store`;
every refusal an RFC 6749 § 5.2 error. It counts in the rate-limit class of
`oidcToken`.

Its tokens are JWTs signed with the issuer's own key
(`TomOidcIssuerResolver.signingFor`; `TomTenantOidcIssuerResolver` takes the
tenant's active key of `TomTenantIssuers`) under the issuer, so a tenant's
tokens verify against its key set and no other. A tenant with no signing key
is answered `server_error` (`oidc.server_error`). Lifetimes are
`accessTokenLifetime` and `idTokenLifetime`, five minutes each by default.

**The authorization code.** The code is taken from the protocol state before
anything is checked, so its first presentation spends it, right or wrong. It
must have been issued by this issuer to this client, `redirect_uri` must be
the authorization request's, and `code_verifier` (43 to 128 unreserved
characters) must give its S256 challenge; each failure is `invalid_grant`, a
missing parameter `invalid_request`. The answer holds:

- an access token: the claims provider's access-token claims, `sub`,
  `client_id`, `scope`, `jti`, `auth_time`, `sid`, the audience of the scope
  policy;
- with the `openid` scope an ID token: the claims provider's ID-token claims,
  `sub`, `aud` the client, `nonce`, `auth_time`, `acr`, `amr`, `sid` and
  `at_hash` (the left half of the access token's SHA-256, SHA-512 for EdDSA,
  base64url);
- a refresh token, when the server has sessions (`sessions`, else
  `TomSessions.current`), the code names the user's session and the grant
  policy allows one. It is the refresh token of an application session for
  the client under the user's session
  ([Application sessions and the logout tokens](#application-sessions-and-the-logout-tokens)), so ending the user's
  session ends it too.

The token-issuance callouts are asked first
([The callouts](#the-callouts)); their claims go into the access and the ID
token and onto the application session, and a denial is `access_denied`.
The event is `oidc.signin.completed`.

**The refresh token.** What a refresh family was granted — the client, the
subject, the scopes — is kept in the protocol state (`refreshGrant`, read and
not taken) for the session's absolute limit. A refresh presents the token with
the client that holds it (another client's is `invalid_grant`) and may narrow
the scope, never widen it (`invalid_scope`). The session rotates the token
([Renewal and reuse detection](#renewal-and-reuse-detection)), and the answer
carries fresh tokens and the next refresh token. A token presented again ends
the family (`oidc.refresh.reused`, denied), except within the **reuse grace**:
for `refreshReuseGrace` after a rotation (30 seconds by default, per issuer,
held between 0 and 60 seconds), the token just rotated is answered once more
with the same successor, so a client whose answer was lost, or two requests of
one client racing, go on; the next presentation ends the family. A grace of
zero turns it off. The grant is left out of a tenant backup like the rest of
the protocol state, so after a restore every refresh token of the tenant is
`invalid_grant` and its users sign in again. Before the family rotates the
sign-in policies are asked again; a block, or a factor the session did not
prove, is `invalid_grant` with the event `oidc.refresh.refused`, and the
token stays unspent. The refreshed tokens carry the application session's
last callout claims, with no callout
([Callout claims at a refresh](#callout-claims-at-a-refresh)).

**Client credentials.** A confidential client gets an access token for
itself (`sub` its `client_id`), for the scopes it asks or all of its own but
`openid` and `offline_access`, which are a user's (`invalid_scope`); no ID
token, no refresh token, no user hook and no callout asked. A public client
has no credentials (`unauthorized_client`).

**Token exchange** (RFC 8693). `subject_token`, with `subject_token_type`
the access-token or JWT type, must be a token this issuer signed and that has
not expired (`invalid_grant`, also for another tenant's token); an
`actor_token` likewise. The actor is the actor token's `sub`, else the
client. The scope may narrow the subject token's, never widen it, and only an
access token can be requested (`requested_token_type`). The grant policy's
`mayExchange` decides (`TomOidcTokenExchange`: subject, actor, audience,
scopes); refused, it is `invalid_grant` and `oidc.token.exchange_refused`.
The token issued has `sub` the subject and `act` the actor, with the subject
token's own `act` nested inside it, its `sid`, and the `audience` asked for;
the answer names `issued_token_type`, and no refresh token. The
token-issuance callouts are asked before it, their claims in the token. The
event is `oidc.token.exchanged`; every other issue is `oidc.token.issued`.

The suite is `test/oidc_token_endpoint_test.dart`; the tenants' real keys in
`test/tenant_issuers_db_test.dart` (TI-AS2).

### Userinfo

`GET` and `POST <issuer>/userinfo` (`TomOidcUserinfoEndpoint`) answer the
claims of the user an access token was issued for: the claims provider's
`userinfoClaims` for the token's client and granted scopes, and `sub`. The
token is a bearer — the `Authorization: Bearer` header, or the
`access_token` of a form-encoded `POST` — and must be a live access token of
the issuer: signed with its key, unexpired, naming its `client_id`, and not
revoked (`TomAuthorizationCache.isRevoked`: its `jti`, its session, its
tenant). Refusals are RFC 6750 bearer challenges:

| Request | Status | `WWW-Authenticate` |
| --- | --- | --- |
| no token | 401 | `Bearer realm="<issuer>"` |
| a token that is no live access token of the issuer — invalid, expired, revoked, an ID token, another tenant's | 401 | `Bearer realm="<issuer>", error="invalid_token"` |
| a token without the `openid` scope (a client-credentials token) | 403 | `..., error="insufficient_scope", scope="openid"` |
| a header and a form token at once | 400 | `..., error="invalid_request"` |

### Introspection and revocation

`POST <issuer>/introspect` (`TomOidcIntrospectionEndpoint`, RFC 7662) tells a
confidential client — a resource server — about a token (`token`,
`token_type_hint` saying which kind to try first). A public client is
`unauthorized_client`.

- A live access token is `active: true` with `scope`, `client_id`, `sub`,
  `exp`, `iat`, `iss`, `aud`, `token_type` `Bearer`, `jti`, `sid` and, for an
  exchanged token, `act`.
- A refresh token is answered only to the client holding it, while it is the
  current token of a live session's family (`TomSessions.liveByRefreshToken`):
  `active: true`, `scope`, `client_id`, `sub`, `exp` (when the session ends
  unless used), `iat` (its last rotation), `iss`, `sid` and `token_type`
  `refresh_token`.
- Anything else — revoked, expired, another tenant's, spent, unknown — is
  `{"active": false}`.

`POST <issuer>/revoke` (`TomOidcRevocationEndpoint`, RFC 7009) revokes a
token of the authenticated client (public clients included):

- a refresh token ends the application session holding its family
  (`TomSessions.endByRefreshToken`, cause `revoked`), so no token of the
  family refreshes any more; the access tokens already issued name the
  user's session and live until they expire unless revoked themselves;
- an access token is revoked by its `jti` on every node
  (`TomCacheInvalidator.revokeToken`): the framework refuses it from then on,
  userinfo answers `invalid_token` and introspection `active: false`;
- another client's token is `unauthorized_client`; an unknown, expired or
  already revoked token is `200` all the same.

Each revocation is the audit event `oidc.token.revoked` (the detail says
which kind).

### RP-initiated logout

`GET` and `POST <issuer>/logout` (`TomOidcLogoutEndpoint`, OpenID Connect
RP-Initiated Logout 1.0) end the user's session:

1. `id_token_hint`, when given, must be an ID token the issuer signed —
   expired or not —, and its audience is the client; `client_id`, when given
   too, must be the same.
2. `post_logout_redirect_uri` needs the client (by `client_id` or the hint)
   and must be one of its registered `postLogoutRedirectUris`, exactly.
3. The session is the hint's `sid`. Without a hint a `GET` is answered with
   the confirmation page (`TomOidcLogoutPages.confirm`), whose form posts back
   with `client_id`, `post_logout_redirect_uri` and `state`; a `POST` without
   a hint ends the session of the request's own token — its bearer, or the
   session cookie, whose `POST` the framework's CSRF check admits.
4. `TomSessions.end` ends the session (cause `signOut`) with its application
   sessions, so every client's refresh family, and every token naming the
   session is refused on every node. The event is `oidc.logout`.
5. The browser goes back to `post_logout_redirect_uri` with `state`, the
   registered query kept, or gets the signed-out page.

A request failing step 1 or 2 — an invalid hint, a `client_id` other than
the hint's audience, an unknown client, a redirect URI without its client or
not registered — is answered with an error page, `400`, never a redirect, and
nothing ends. The suite of the four endpoints is
`test/oidc_token_status_and_logout_test.dart`; discovery announces them
(`userinfo_endpoint`, `introspection_endpoint`, `revocation_endpoint`,
`end_session_endpoint`).

### One-time protocol state

What a protocol uses once lives in one store, `TomProtocolStateStore`, with
take-once semantics: authorization codes (with the PKCE challenge, nonce,
redirect URI, client, subject, session, scopes, `auth_time`, `acr`, `amr` the
exchange needs), pushed-request URIs, device and user codes, domain hand-over
codes, and the ids a protocol accepts once — DPoP proofs and nonces, client
assertions, workload tokens, inbound logout tokens, SAML logout requests,
received authentication requests, received Security Event Tokens; and the
token endpoint's refresh grants and reuse graces (`TomProtocolStateKind`).

| Method | Does |
| --- | --- |
| `put(kind, key, payload, lifetime:)` | keeps the payload; `false` while the key is held and not expired |
| `take(kind, key)` | the payload, removed: the first take on any node answers it, every later one `null` |
| `read(kind, key)` | the payload, kept; `null` once expired |
| `acceptOnce(kind, id, lifetime:)` | `true` for the first presentation of an id, `false` for a replay |
| `expire()` | removes the tenant's expired entries |

Every entry is the tenant's in context and expires on its own after its
lifetime plus the store's `skew` (60 seconds by default).
`TomMemoryProtocolStateStore` keeps them in one process; `TomSqlProtocolStateStore`
in the tenant table `tom_protocol_state` (`protocolStateTable`) in the tenant's
own placement, resolved at each call — a schema or database of its own, or the
shared one under its id — never in a system table. A row is keyed by the
tenant, the kind and the key's SHA-256 (`protocolStateKeyHash`), so a code
never stands in the database in clear; a take is one conditional `DELETE`, so
of two nodes taking one code exactly one answers it. The table is left out of
every tenant backup and restore (`TomTenancy.leftOutOfBackups`, see
[tenancy.md](tenancy.md)): a restore can never bring back a used code or id.
The reference migration is
`example/authentication/migrations/tenant/default/main/[9]-create_tom_protocol_state.sql`
(and its PostgreSQL and SQLite forms); a store whose data source is not
registered throws `protocol_state.store.unknown_datasource`.

Two once-ids of the deployment keep their own stores, under the same rules —
a single-use key claimed by one conditional write, expiring after its window,
swept every hundredth write: the spent workload-identity proofs
(`TomSqlWorkloadReplayGuard`, `tom_workload_proof`) and the device-key
challenges and nonces (`TomSqlKeyChallengeStore`, `tom_key_challenge`). Both
are system tables, because a workload identity and a device key are the
deployment's, not a tenant's. The suites are
`test/oidc_protocol_state_test.dart` and, on MariaDB and PostgreSQL,
`test/oidc_protocol_state_db_test.dart` — two nodes, expiry, two tenants, a
restore.

### Client authentication

A client authenticates at the token-side endpoints as it is registered
(`TomAuthorizationServer.authenticateClient`): HTTP Basic
(`client_secret_basic`, the id and secret form-encoded before the base64),
the form (`client_secret_post`), or not at all for a public client (`none`,
its `client_id` alone; it proves itself with PKCE). A client secret is random
(`TomOidcClient.generateSecret`) and kept only as its SHA-256
(`TomOidcClient.hashSecret`), compared in constant time. The feature claims
the `Basic` scheme, so the framework leaves such a header to it.

Errors are answered as RFC 6749 § 5.2 says — JSON `{error,
error_description}`, `Cache-Control: no-store` — by `TomOidcError`:

| Key | Error | Status | Raised when |
| --- | --- | --- | --- |
| `oidc.invalid_request` | `invalid_request` | 400 | a parameter is missing, repeated or malformed; two authentication methods or two client ids |
| `oidc.invalid_client` | `invalid_client` | 401 with `WWW-Authenticate: Basic realm="<issuer>"` | an unknown client, a missing or wrong secret, another method than the registered one |
| `oidc.invalid_grant` | `invalid_grant` | 400 | a code or refresh token that is invalid, expired, revoked or another client's |
| `oidc.unauthorized_client` | `unauthorized_client` | 400 | a client using a grant it may not |
| `oidc.unsupported_grant_type` | `unsupported_grant_type` | 400 | a grant the server does not know |
| `oidc.invalid_scope` | `invalid_scope` | 400 | a scope that is unknown or not the client's |
| `oidc.access_denied` | `access_denied` | 403 | the user or a policy refused |
| `oidc.unsupported_response_type` | `unsupported_response_type` | 302 to the client | an authorization request for another response type than `code` |
| `oidc.server_error` | `server_error` | 500 | the issuer has no key to sign with |

Each client authentication is an audit event (`oidc.client.authenticated`,
or `oidc.client.refused` with the error); an endpoint counts in its
rate-limit class with the installed `TomRateLimits` and answers a refusal
`429` with `temporarily_unavailable`. The suite is
`test/oidc_authorization_server_test.dart`, with the discovery of two real
tenants' issuers and key sets in `test/tenant_issuers_db_test.dart` (TI-AS).

### The sign-in decision point and the pending sign-in

The authorization server signs users in through its
`TomOidcUserAuthentication` hook. An installation whose hook signs its users in
with the framework's own sign-in (`TomAuthenticationServer`) brings what that
sign-in decides to every authorization; the authorization and token endpoints
ask the sign-in policies and callouts themselves where a session is renewed or
reused:

- **The sign-in policies** (`TomSignInPolicy`) are asked after the credential
  check and before the second factor, again at a refresh (the refresh grant:
  `login.error.signin.second-factor-required` for a factor the session lacks,
  the token unspent) and at a single sign-on from another address (the
  authorization endpoint) — see
  [Sign-in Policies and Callouts](#sign-in-policies-and-callouts).
- **The callouts** (`TomSignInCallouts`) are asked before an authorization
  code's tokens and before a token exchange's (`access_denied` on a denial),
  never for client credentials.
- **The pending sign-in** (`TomPendingSignIn`): between the password and the
  session, the open second-factor challenge, a step-up's challenge and an
  enrolment are kept on the server and shared by every node
  (`TomSqlPendingSignInStore`) — see [The pending sign-in](#the-pending-sign-in).
  A sign-in the authorization endpoint forces (`prompt=login`, a `max_age` or
  `acr_values` the session does not meet) goes through the installation's
  sign-in, and so through it.
- **A second factor proven upstream** counts only where the source's setting
  allows it — see [A second factor proven upstream](#a-second-factor-proven-upstream).

### Configuration

`TomAuthorizationServer`'s constructor takes the hooks (each defaulting to its
reference implementation, the client registry to an empty one) and these
settings:

| Parameter | Default | What |
| --- | --- | --- |
| `issuers` | `TomTenantOidcIssuerResolver()` | the issuer hook; the reference reads `TomTenantIssuers.current` |
| `protocolState` | `TomMemoryProtocolStateStore()` | the one-time state; a cluster passes `TomSqlProtocolStateStore('<data source>')` |
| `sessions` | `TomSessions.current` | the sessions refresh tokens are kept in; without any, no refresh token is issued |
| `codeLifetime` | 60 seconds | how long an authorization code is kept |
| `accessTokenLifetime` / `idTokenLifetime` | 5 minutes each | the tokens' `exp` |
| `refreshReuseGrace` | 30 seconds per issuer (`defaultRefreshReuseGrace`) | how long a reused refresh token answers the token it was rotated to; past it a reuse ends the family |
| `consentPrompt` | none | asks a third-party client's consent; without one a missing consent is `consent_required` |
| `logoutPages` | `TomDefaultOidcLogoutPages()` | the end-session endpoint's pages |

Installed with `TomProtocolFeatures.install([server])`, the feature mounts its
routes with the endpoint pipeline's (`TomProtocolFeatures.mountAll`) and claims
the `Basic` scheme. What the reference issuer resolver needs besides:

1. **Tenancy** (`TomTenancy`), whose tenants are the issuers' tenants — see
   [tenancy.md](tenancy.md).
2. **Each tenant's signing key** (`TomTenantKeys.generateTenantKey`, or an
   imported one), in the tenant table `tom_tenant_signing_key` (reference
   migration `[5]-create_tom_tenant_signing_key.sql`), its private half
   encrypted under field encryption (`TomFieldEncryption.install` with a
   key-encryption key) — see [Tenant Keys](#tenant-keys).
3. **The tenant issuers** (`TomTenantIssuers.install(TomTenantIssuers.template(
   keys: ..., issuerTemplate: 'https://id.example.com/t/{tenant}'))`), whose
   issuer path must be `/t/<segment>`.
4. For refresh tokens, **sessions** (`TomSessions` over `TomSqlSessionStore`,
   the tenant table `tom_session`, migrations `[8]` and `[10]`); for a cluster,
   **the one-time state** in `tom_protocol_state` (created on first use, or
   migration `[9]`).

### The sample

`tom_core_samples/oidc_server_sample` installs the authorization server with
the reference implementation of every hook: two tenants (`acme` at
`/t/acme-corp` with an RS256 key, `globex` at `/t/globex-inc` with an ES256
key), a confidential client `web` and a public client `spa` per tenant, and a
test user `alice`, over MariaDB or PostgreSQL. Its README says how to start it
and how to point the OpenID conformance suite at it. Its end-to-end suite
(`test/end_to_end_test.dart`, `testkit :test --profile live-mariadb --profile
live-postgresql`) drives it over HTTP: the two tenants' discovery documents,
issuers and keys; the code flow with PKCE, enforced; the code exchange;
userinfo; a refresh rotating the token and a reused one ending the family;
client credentials; token exchange carrying `act`; introspection; revocation;
RP-initiated logout.

## Guest logins backed by Tom UAM

Every client signs in as a guest first, to reach what its sign-in needs
(`authenticateGuest`, a token named `GUEST`, `TomGuestAccess` for the endpoints
a guest may call). In an application whose Tom UAM manifest allows guests, a
tenant makes one of the application's authorization presets its **guest
preset**: the application's guest principal then holds that preset's rights,
and none without one. `TomUamGuestAuthenticationService` is the guest service
that gives the guest token exactly those rights:

```dart
TomAuthenticationServer.globalSettingGuestAuthenticationService =
    TomUamGuestAuthenticationService(
      TomHttpGuestRightsAuthority(
        connectionFor: (tenant, application) => TomGuestRightsConnection(
          baseUri: Uri.parse('https://uam.example.com/t/${tenant ?? 'acme'}'),
          tokenUri: Uri.parse(
            'https://uam.example.com/t/${tenant ?? 'acme'}/oauth/token',
          ),
          clientId: 'todo-server',
          clientSecret: secrets['uam.todo-server'],
          applicationId: '7d6c2b2e-0000-4000-8000-000000000001',
        ),
      ),
    );
```

The service is `TomUamGuestAuthenticationService`; its rights come from a
`TomGuestRightsAuthority`, which a test passes as a double and a deployment as
`TomHttpGuestRightsAuthority` with a `TomGuestRightsConnection` per tenant. Each
right is a `TomGuestRight`, an access level on a resource-key pattern; an
authority that cannot answer throws `TomGuestRightsException`.

- **The rights.** For the tenant in context and the login's application the
  service asks the authority. `TomHttpGuestRightsAuthority` posts
  `{guest: true, applicationId}` to `<baseUri>/api/v1/effectiveRights` with the
  token of the tenant's client-credentials grant (asked again once after a
  `401`) and reads the result envelope's `value.rights`, each
  `{resourceKeyPattern, accessLevel}`.
- **The token.** The principal is not authenticated, named `GUEST`, of the
  login's tenant and application. It holds the role `guest`; the access-control
  definition defines that role with every `full` right as a resource key
  (`todo.list.*`), and every narrower right is a resource role
  (`todo.archive → read`). The levels `full`, `read` and `disabled` are
  registered in `TomResourceRoleRegistry` under their own names when the
  application has not registered them. A right of any other level is left
  out, as is everything a guest preset cannot hold — no principal kind or
  token flow of its own.
- **Closed by default.** No guest preset gives an empty list and a token
  without rights. Tom UAM unreachable, a refusal
  (`authentication.guest_rights.refused`, its code in the parameters), an
  answer outside the envelope (`authentication.guest_rights.unreachable`) or a
  tenant without a connection (`authentication.guest_rights.no_connection`) give
  the same token, with a warning in the log; such an outcome is not cached, so
  the next guest login asks again.
- **Cached like other rights.** An answer is kept per tenant and application,
  tagged with the tenant's `rights` epoch (`TomCacheEpochs`, namespace
  `TomUamGuestAuthenticationService.rightsEpochNamespace`, key the tenant id or
  `default`). Raising that epoch — on any node — drops it everywhere within the
  epochs' poll interval. The application's Tom UAM webhook handler calls
  `invalidate(tenant:, application:)` when a preset changes, and an answer
  older than `maximumAge` (five minutes by default) is asked again, so a preset
  change reaches the next guest login.

The guest's rights are what a client may do before signing in; the user's own
rights come with the user's login, as every login's do.

## The Client-Credentials Grant

When a server calls another service as itself — not for a user — it signs in
with its own client credentials (RFC 6749 § 4.4). `TomClientCredentialsGrant`
asks the authorization server's token endpoint for the token and keeps it:

```dart
final grant = TomClientCredentialsGrant(
  tokenUri: Uri.parse('https://login.example.com/oauth2/token'),
  clientId: 'documents-app',
  clientSecret: secret,
  scope: 'items',
);
final token = await grant.token(); // asked once, then cached
```

- The form carries `grant_type=client_credentials`, `scope` and `audience`
  when given; the client authenticates with HTTP Basic
  (`client_secret_basic`), or with `client_id` and `client_secret` in the form
  when `credentialsInBody` is set (`client_secret_post`).
- The token is reused until `renewBefore` (a minute) ahead of its `expires_in`,
  measured on the framework's clock; concurrent callers share one request; a
  token without `expires_in` is kept until `invalidate()`, which a caller
  calls when the service refuses the token.
- A failure — the endpoint unreachable, a status other than `200`, an answer
  without `access_token` — throws `TomOAuthException`
  (`authentication.client_credentials.failed`, with `tokenUri` and
  `clientId`), and the next call asks again.

The item authorization module's `TomHttpItemAuthority` keeps one grant per
tenant for the application's calls to Tom UAM.

## Service Accounts and API Keys

A **service account** is a non-human caller — a nightly import, another
service, a partner's integration — with roles of its own. It authenticates with
an **API key** in the `X-API-Key` header instead of a bearer token, and the
request then runs as an authenticated principal holding the key's roles, so
every access rule — `@TomAuthenticatedAccess`, `@TomRoleAccess`, row and column
grades — applies to it exactly as to a user. Nothing about an endpoint changes
to admit service accounts.

### The shape

| Part | What it is |
| --- | --- |
| `TomServiceAccount` | The account: `id`, `name`, `roles`, `tenant`, `organization`, `disabled` |
| `TomApiKey` | One key's stored record — everything but the secret: `id`, `accountId`, `secretHash`, `roles`, `label`, `createdAt`, `expiresAt`, `revokedAt`, `lastUsedAt` |
| `TomIssuedApiKey` | A key as issued: its record, and the one time its full value is visible |
| `TomApiKeyIdentity` | The key and account a request authenticated with, in the request zone |
| `TomApiKeyStore` | Where accounts and key records live: `TomMemoryApiKeyStore` per process, `TomSqlApiKeyStore` in a shared data source |
| `TomApiKeys` | Issues, rotates, revokes and checks keys; installed once per process |

### Wiring it up

```dart
final keys = TomApiKeys(
  store: TomSqlApiKeyStore(TomDataSourceInfo.getDataSourceInfo('main')!.datasource),
);
TomApiKeys.install(keys);

await keys.saveAccount(
  const TomServiceAccount(
    id: 'importer',
    name: 'Nightly import',
    roles: ['import', 'read'],
  ),
);
final issued = await keys.issue('importer', roles: ['import'], label: 'nightly');
// Hand issued.value over once; nothing stores it.
```

`TomApiKeys.install` makes the service the one the request pipeline reads
`X-API-Key` with and registers the node's lookup cache; `TomApiKeys.reset`
uninstalls it. A server with no `TomApiKeys` installed reads no `X-API-Key`: it
ignores the header with a warning and the request proceeds unauthenticated.

Install it before the server starts, beside the other start-up stores. The
tables are system tables: the store keeps them in the system data source
whichever pool it was built over, and an account names its tenant itself.

### A key is shown once

`issue` answers the key as `tomk.<keyId>.<secret>` once, in
`TomIssuedApiKey.value`. The `tomk` prefix (`TomApiKeys.prefix`) tells a key
from any other secret in a configuration file or a log line; the key id is
sixteen hex characters; the secret is 32 random bytes from `Random.secure`,
base64url-encoded. The store keeps the key id and the SHA-256 of the secret
(`TomApiKeys.hashSecret`), never the secret, so a read of the key table hands
nobody a working key. A fast hash is the right one here: a slow password hash
exists to protect guessable secrets, and nothing about 256 random bits is
guessable. A lost key is replaced, not recovered.

### Scoped roles

A key may carry fewer roles than its account. Its effective roles are the
intersection of the two, so the account's roles bound every key it issues, and
narrowing an account narrows its keys at the next request. A key with no roles
of its own carries the account's. `issue` refuses a role the account does not
hold (`api_key.issue.role_not_held`) and an account that does not exist
(`api_key.issue.unknown_account`).

The principal a key authenticates as:

| Field | Value |
| --- | --- |
| `user.username` | `service:<accountId>` |
| `aci.roles` | the key's roles ∩ the account's roles, or the account's when the key has none |
| `authenticated` | `true` |
| `tenant` | the account's `tenant` |
| `organization` | the account's `organization` |
| `context` | `{serviceAccount: <accountId>, apiKey: <keyId>}` |

### Rotation and revocation

`rotate(keyId)` issues a successor with the old key's account, roles and label,
and ends the old key after `overlap` — **zero by default**, so a rotation revokes
the old key at once unless a grace period is asked for. With an overlap the old
key expires at the earlier of `now + overlap` and its own expiry; an overlap
never extends a key. `revoke(keyId)` ends a key at once. Both refuse a key that
does not exist (`api_key.rotate.unknown_key`, `api_key.revoke.unknown_key`).
`expiresIn` on `issue` and `rotate` gives a key an expiry of its own.

A disabled account (`TomServiceAccount.disabled`, saved with `saveAccount`)
authenticates nothing through any of its keys, without revoking them one by
one, and enabling it again restores them. `keysOf(accountId)` lists an account's
keys, live and ended — never their secrets.

A node caches the key records it has looked up, in the `tom.apiKeys` cache
(`TomApiKeys.lookupCacheName`), for at most `lookupCacheSeconds` (60).
`revoke` and `rotate` drop the entry through `TomCacheInvalidator`, so on a
cluster with a shared invalidation channel every node drops it; the cache's
lifetime bounds the staleness where the drop does not reach.

### Authenticating a request

`tomDefaultAuthenticationMiddleware` reads `X-API-Key` **only when the request
carries no `Authorization` header**. A request presenting both is answered as
the bearer it presented, so a key never widens what a signed-in user may do.
`TomApiKeys.authenticate` answers the principal and its `TomApiKeyIdentity`, or
`null`:

- `null` for every failure alike — a malformed key, an unknown key, a wrong
  secret, a revoked or expired key, a disabled or deleted account — so a caller
  probing keys learns nothing from the answer. The reason is logged, never the
  key. The secret's hash is compared in constant time.
- On success the middleware puts the principal in the zone as for a bearer
  token, and the `TomApiKeyIdentity` beside it — what a rate limit keyed per API
  key counts by (see [ratelimit.md](ratelimit.md#scopes)).

A key that authenticates nothing leaves the request unauthenticated, like a
refused token. See
[server.md](server.md#request-context-and-zone-values).

A key's `lastUsedAt` is written at most once a minute (`touchInterval`), so a
busy integration does not turn every request into a write.

### Where accounts and keys live

`TomMemoryApiKeyStore` keeps them in this process — right for a single node and
for tests; on a cluster each node would know only the keys issued on it.
`TomSqlApiKeyStore` keeps them in two tables of a shared data source:

| Table | Default name | Columns |
| --- | --- | --- |
| service accounts | `tom_service_account` (`defaultServiceAccountTable`) | `id`, `name`, `roles` (a JSON array), `tenant`, `organization`, `disabled` |
| API keys | `tom_api_key` (`defaultApiKeyTable`) | `id`, `account_id` (indexed), `secret_hash` (`CHAR(64)`), `roles`, `label`, `created_at`, `expires_at`, `revoked_at`, `last_used_at` |

A write replaces the row whole (`REPLACE`). The store creates both tables on
first use unless `createSchema` is `false`; `serviceAccountTable(table)` and
`apiKeyTable(table)` are the declarations a deployment's own migration renders.
A store of another kind implements `TomApiKeyStore`'s six methods.

### API key failure keys

| Key | Raised by | Meaning |
| --- | --- | --- |
| `api_key.issue.unknown_account` | `issue` | There is no service account with that id. |
| `api_key.issue.role_not_held` | `issue` | A requested role the account does not hold — a key cannot carry more than its account. |
| `api_key.rotate.unknown_key` | `rotate` | There is no key with that id. |
| `api_key.revoke.unknown_key` | `revoke` | There is no key with that id. |

Each is a `TomApiKeyException`, which extends `TomServerException`. A presented
key that authenticates nothing raises nothing: the request proceeds
unauthenticated, and a protected endpoint refuses it downstream.

## Browser Sessions in a Cookie

A browser client can keep its access token in an `HttpOnly` cookie instead of
script-readable storage, where any script that runs in the page — an injected
one included — can read it. `TomSessionCookie` sets the cookie on the response
that hands out the token, and the request pipeline reads it back. A cookie
travels with every request the browser sends to the server — including one a
hostile page triggers — so a request authenticated by the cookie is held to a
CSRF check before it may change anything.

Nothing of it is active until `TomSessionCookie.current` is installed: without
it no request is authenticated by a cookie, whatever cookies it carries.

### The cookies

| Cookie | Holds | Attributes |
| --- | --- | --- |
| `name` (`tom_session`) | the access token | `HttpOnly; Secure; SameSite=Strict; Path=/` |
| `csrfCookieName` (`tom_csrf`) | a random CSRF token, 32 bytes base64url | `Secure; SameSite=Strict; Path=/` — readable by the page, which copies it into the `X-CSRF-Token` header |
| `sessionSecretCookieName` (`tom_sid`) | a server-side session's secret, set by `attachSession` at sign-in and step-up ([Server-side Sessions](#server-side-sessions)) | `HttpOnly; Secure; SameSite=Strict; Path=/` |

`Secure`, `SameSite` (`TomSameSite.strict`, `lax` or `none`), `Path` and
`Domain` are configured once and apply to both cookies. `SameSite=Strict` is the
default: the browser sends neither cookie on a request another site starts, so
the CSRF check is a second line rather than the only one.

### Setting and clearing them

`attach` sets both cookies on the response that hands out the token — a login, a
refresh — and `clear` deletes both, which is a logout. Both append to the
`Set-Cookie` headers the response already carries:

```dart
final response = TomSessionCookie.current!.attach(
  Response.ok('signed in'),
  accessToken,                          // the token the login handed out
  maxAge: const Duration(hours: 1),     // a browser session when omitted
);
// Set-Cookie: tom_session=<token>; Path=/; Max-Age=3600; Secure; HttpOnly; SameSite=Strict
// Set-Cookie: tom_csrf=<random>; Path=/; Max-Age=3600; Secure; SameSite=Strict

final loggedOut = TomSessionCookie.current!.clear(Response.ok(''));
```

The calls and the two headers are those `test/web_security_test.dart` asserts.

Each `attach` draws a fresh CSRF token. `tokenOf(request)` reads the access
token back, `TomSessionCookie.cookiesOf(request)` every cookie of the request by
name.

When a request carries **no `Authorization` header**,
`tomDefaultAuthenticationMiddleware` takes the session cookie's token as its
bearer token: it is verified, and the principal resolved, exactly as a token in
the header would be. A request presenting a header is answered as the bearer it
presented, and the cookie is not read. A substitute authentication middleware
that should admit cookie sessions has to read the cookie and run the CSRF check
the same way (see [server.md](server.md#cors-and-session-cookies)).

### The CSRF check

A cookie-authenticated request with a method other than `GET`, `HEAD`,
`OPTIONS` and `TRACE` must pass a double-submit check
(`TomSessionCookie.checkCsrf`):

- it carries the `X-CSRF-Token` header (`csrfHeader`) equal to the `tom_csrf`
  cookie, compared in constant time — a page of another origin can neither read
  that cookie nor set it; and
- when it carries an `Origin`, that origin is the server's own or one the CORS
  policy admits (`TomCors.current.admits`; see
  [endpoints.md](endpoints.md#cors)).

Otherwise the middleware answers `403` with `authentication.csrf.rejected`,
whose `reason` parameter names the failure — `missing_token`, `token_mismatch`
or `foreign_origin` — and logs a warning naming the method, the path and the
reason. A safe method always passes, which is why it must not change anything.
A request authenticated by an `Authorization` header or an API key is not
checked: a browser never attaches those by itself.

A web client of another origin needs `allowCredentials` in the `cors` settings
before its browser sends the cookies at all, and its origin on the allow-list.

### The `sessionCookie` key

The settings are the `sessionCookie` key of the server configuration
(`TomSessionCookie.configurationKey`), applied at start by
`TomServer.configureSecurity`:

```yaml
sessionCookie:
  name: tom_session
  csrfCookieName: tom_csrf
  csrfHeader: X-CSRF-Token
  path: /
  domain: example.com        # optional; the host alone when absent
  sameSite: Strict           # Strict | Lax | None
  secure: true
```

Every setting is optional and defaults as shown; the key being present — an
empty map included — is what switches cookie sessions on. A test or an
embedding application installs `TomSessionCookie.current` directly.

### Session cookie failure keys

| Key | Raised by | Meaning |
| --- | --- | --- |
| `authentication.session_cookie.config.invalid` | `TomSessionCookie.configure` | The value is not a map, has an unknown key, a name or header that is not a token, a `path` not starting with `/`, a `domain` that is not a host name, a `sameSite` other than `Strict`, `Lax` or `None`, a `secure` that is not a boolean, or `SameSite=None` without `Secure`. Stops the start. |
| `authentication.csrf.rejected` | `TomSessionCookie.checkCsrf` | A cookie-authenticated request with an unsafe method failed the CSRF check; answered `403`. |

Each is a `TomSessionCookieException`, which extends `TomServerException`.

## Server-side Sessions

Without sessions a sign-in yields a token pair and nothing else: the server
holds no record of it, renewal means signing in again, and a client's logout
is forgetting its tokens. With `TomSessions` installed every completed sign-in
opens a session record, and the server can renew it, step it up, list it and
end it.

```dart
TomSessions.install(
  TomSessions(
    store: TomSqlSessionStore(),              // tom_session, a tenant table
    settings: TomSessionSettings.fromConfiguration(config['sessions']),
    delivery: myLogoutTokenDelivery,          // optional
    applicationSessionLimit: (application) => 3,
  ),
);
```

### The session record

A `TomSessionRecord` holds what the server knows of one sign-in: the user and
tenant, how they authenticated (`methods`, the `amr` values, and `acr`), when
(`authTime`, and `secondFactorAt` for the last second factor), the client and
device, the principal acted for, its kind, its idle and absolute limits, the
client address the sign-in policies last decided for (`address`), the claims
of the last callout's answer (`calloutClaims`), and, once it ended, when and
why (`endCause`). Its `id` is an opaque random value, the `sid` claim of its
tokens.

Two secrets belong to a session, and the server keeps only their SHA-256
hashes:

- **The cookie secret**, made at sign-in and replaced at every step-up.
  `TomAuthenticationServer.sessionSecretOf(result)` holds it beside the result,
  not in it, and `TomSessionCookie.attachSession` sets it as the `HttpOnly`
  cookie `tom_sid`. `TomSessions.bySecret` finds the session by it.
- **The refresh token**, `TomAuthenticationResult.refreshToken`.

`TomSqlSessionStore` keeps the records in `tom_session`, a tenant table
(reference migrations `[8]-create_tom_session.sql` and
`[10]-add_tom_session_sign_in_state.sql` of this module's tenant tree — the
second adds `address` and `callout_claims`, `TomSessionRow.addSignInStateSql`),
and `TomMemorySessionStore` keeps them in one process.

A session's kind is `interactive` (an ordinary sign-in), `keyRecovery`
([Key-recovery sessions](#key-recovery-sessions)), or one the application
opens with `authenticatePass1(m, kind: ...)`: `breakGlass` (emergency
access), `accountRecovery` or `setup` (installation setup). Every kind but
`interactive` reaches only the operations `TomSessionKinds.allow` lists for
it, and asks no sign-in callout
([Sessions that ask no callout](#sessions-that-ask-no-callout)).

### The claims

Every token a sign-in mints carries:

| Claim | Holds |
| --- | --- |
| `auth_time` | When the user last authenticated, in seconds since the epoch |
| `acr` | `urn:tom:acr:1fa` (`TomAcr.singleFactor`) or `urn:tom:acr:2fa` (`TomAcr.multiFactor`) |
| `amr` | The methods (RFC 8176): `pwd`, `otp`, `hwk`, `sms`, `fed`, `mfa` (`TomAmr`) |
| `sid` | The session's id, with sessions installed |
| `skind` | The session kind, when it is not interactive |

`auth_time` and `acr` are minted with or without sessions. `amr` is minted on
interim tokens too, so the factor proved in pass 2 is added to the method of
pass 1.

### Renewal and reuse detection

`TomAuthenticationServer.refresh` takes the refresh token in
`TomAuthenticationMessage.password` and answers a new token pair and the next
refresh token. Each refresh token is good for one use. Every session's family
of tokens counts its generations, and a token of an earlier generation
presented again is a reuse: the session ends (`refreshReuse`), on every node,
and `login.error.session.refresh.reused` is answered. Two presentations of one
token that race rotate it once (an optimistic-locking version on the row); the
loser is treated as a reuse.

`liveByRefreshToken` answers the live session whose family's current token
is the one given, or `null`, reading only (introspection asks it);
`endByRefreshToken` ends the session holding a token's family, by any of its
tokens, current or spent (revocation).

`refresh` takes a `reuseGrace` callback for a caller that forgives a reuse
shortly after a rotation (the authorization server's token endpoint does,
[The token endpoint](#the-token-endpoint)): presented the token of the
generation just before the current one, the callback may answer the token it
was rotated to, and that token is answered without ending the session. An
older generation, or a callback answering `null`, is a reuse as above.

A family bound to a DPoP key keeps the key's thumbprint (`jkt`) across every
rotation and is renewed only by a request naming the same thumbprint
(`keyThumbprint`).

The principal of the new pair comes from
`globalSettingSessionPrincipalResolver` when one is installed, which reads the
user's current grants. Without one it comes from the token the request
presents, which must name the session and must not have been revoked since it
was issued (`login.error.session.reauthorize`).

### Ending sessions

| Call | Ends |
| --- | --- |
| `TomAuthenticationServer.logout` | The session the request's token names (`signOut`) |
| `TomAuthenticationServer.logoutEverywhere` | Every session of that user (`signOut`) |
| `TomSessions.end(sid, cause)` | One session, with its application sessions |
| `TomSessions.endAllFor(username, cause)` | Every session of a user in the tenant in context |
| `TomSessions.endAllForTenant(tenant, cause)` | Every session of a tenant, and every token of the tenant issued until then |
| `TomSessions.endApplication(application)` | Every application session of a disabled or removed client (`clientRemoved`) |

An end is recorded with its cause, `TomSessionEndCause`: `signOut`,
`idleTimeout`, `absoluteTimeout`, `revoked`, `frozen`, `deleted`, `suspended`,
`restored`, `refreshReuse`, `signInPolicy`, `keyCompromised`,
`tenantKeyChanged`, `providerLogout`, `concurrentLimit`, `clientRemoved` and
`passwordChanged`. A session's secrets are cleared at its end, and its
session-only signing key ends.

Every node refuses an ended session's tokens within the invalidation channel's
bound. `TomCacheInvalidator.endSession` carries the end, and
`TomCacheInvalidator.revokeTenant` carries a tenant's end. Both are kept with
the principal revocations, so a node that joins later applies them too.

A session that passed its idle or absolute limit is ended with that cause the
next time it is used: renewed, found by its secret, or touched.

### Application sessions and the logout tokens

`TomSessions.openApplicationSession` opens a session of one application under
a live session (single sign-on). It has its own `sid` and its own refresh
family, and records the session index of a SAML sign-on (`samlSessionIndex`).
When the application's concurrent-session limit is reached, the user's oldest
session of that application ends (`concurrentLimit`).

Each end is handed to the installed `TomLogoutTokenDelivery` as a
`TomSessionEnded`. It carries exactly the application sessions that ended:

- every one under a session that ended;
- the one session, when an application session ended alone (a limit, a
  disabled client).

`TomSessionEnded.logoutTokenClaims` gives the claims of an OpenID Connect
back-channel logout token for one of them, with the opaque `sid`; the delivery
signs and sends it.

### Step-up

An operation that needs a fresher or stronger authentication calls
`TomStepUp.require(acr: ..., maxAge: ...)`. It throws
`TomStepUpRequiredException`, keyed `authentication.step_up.required`
(`TomStepUp.requiredKey`), with the class and age asked for in its parameters.
An endpoint answers it `403` — not `401`, which a client reads as an expired
token to renew — with the class and age in the error envelope's `details`,
which the kernel's `TomStepUpDemand.fromResponseBody` reads; a client throws it
as the typed `TomStepUpRequiredError`.
The client answers that key with `TomAuthenticationServer.beginStepUp`, which
challenges the user's second factor. The answer goes through
`authenticatePass2` into the same session: `auth_time` and `acr` are renewed,
the method is added to `amr` and recorded as `stepUpMethod`, the cookie secret
is replaced, and the `sid` stays.

### Key-recovery sessions

While a tenant's own key cannot be used, an account holding the tenant's key
right can sign in for key recovery. Its credentials are its password and one
of its key-recovery one-time passwords, `TomKeyRecoveryCodes`, which are
stored hashed like recovery codes and good for one use each. Both travel in
`TomAuthenticationMessage.password` as `TomKeyRecoveryCredential`.
`TomAuthenticationServer.authenticateKeyRecovery` checks, in order:

1. The tenant's own key cannot be used: its check fails, or the emergency key
   stands in (`TomKeyRecoverySignIn.globalSettingKeyUnusable` decides
   otherwise); else `login.error.key_recovery.not_needed`.
2. The password, through the configured authentication service.
3. The key right, `globalSettingHoldsKeyRight`, which is the application's
   check. Without it the holder's whole set of codes is revoked and
   `login.error.key_recovery.no_right` is answered;
   `TomKeyRecoverySignIn.revokeHolder` does the same when the right is
   withdrawn.
4. The one-time password. A wrong one is counted towards the lockout
   (`globalSettingWrongCode`) and answered `login.error.key_recovery.code_invalid`.
5. The tenant's sign-in policies (`globalSettingSignInPolicy`). A block
   outcome is answered `login.error.key_recovery.blocked`, the policy's own
   key in the parameter `policyKey`. The one-time password meets a factor
   requirement.

The session is of kind `keyRecovery`:

- It has an administrator's limits, no refresh token and no application
  sessions.
- Its tokens are signed by a key made for it alone (`TomSessionSigningKeys`),
  which is in no published key set, so no application accepts them.
- It reaches only the operations its kind's allow-list names
  (`TomSessionKinds.allow(TomSessionKind.keyRecovery, ['POST /tenant-keys/*'])`);
  every other endpoint answers as it does to a denied request.
- It ends at sign-out, at its limits, and when the tenant's keys change.

A step-up inside it is met by one of the holder's enrolled second factors
(`beginStepUp`). A holder without one uses another one-time password of the
set (`stepUpWithKeyRecoveryCode`). The session records which method met the
last step-up.

### When a tenant's keys change

Setting, replacing or removing a tenant's own key, letting the emergency key
stand in, and going back to the own key all end every session of the tenant
with the cause `tenantKeyChanged`. They also revoke every token of the tenant,
on every node, and the cause is handed on to the applications. Re-wrapping by
the same key, which follows that key's own rotation, ends nothing.

### The `sessions` key

| Key | Default | Meaning |
| --- | --- | --- |
| `idleMinutes` | 30 | Idle limit of an ordinary session |
| `absoluteHours` | 12 | Absolute limit of an ordinary session |
| `administratorIdleMinutes` | 15 | Idle limit of an administrator's and every key-recovery session |
| `administratorAbsoluteHours` | 8 | Their absolute limit |
| `staySignedInIdleDays` | 14 | Idle limit when the user asked to stay signed in (`TomAuthenticationMessage.staySignedIn`) |
| `staySignedInAbsoluteDays` | 30 | Absolute limit then |

A value that is no positive number is refused (`session.config.invalid`). Who
is an administrator is `TomAuthenticationServer.globalSettingIsAdministrator`'s
answer.

### Session failure keys

| Key | Meaning |
| --- | --- |
| `session.unknown` | No session of that id or secret |
| `session.ended` | The session ended, or passed a limit now |
| `session.refresh.invalid` | Not a live refresh token of this server |
| `session.refresh.reused` | A used refresh token was presented again; the session is ended |
| `session.refresh.key_mismatch` | A DPoP-bound family renewed with another key |
| `session.single_sign_on.refused` | A key-recovery session opens no application session |
| `session.config.invalid` | A `sessions` setting that is no positive number |
| `authentication.step_up.required` | The operation needs a step-up |
| `login.error.session.none` | No `TomSessions` is installed |
| `login.error.session.reauthorize` | A renewal without its own, unrevoked token |
| `login.error.session.refresh.invalid` | A renewal with a token that is not a live one (`session.refresh.invalid`, `session.unknown`) |
| `login.error.session.refresh.reused` | A renewal with a used token; the session is ended |
| `login.error.session.refresh.key_mismatch` | A renewal of a DPoP-bound family with another key |
| `login.error.session.ended` | A renewal of an ended session |
| `login.error.step_up.no_session` | A step-up without a session |
| `login.error.step_up.no_factor` | A step-up for a user without a second factor |
| `login.error.step_up.refused` | A key-recovery code step-up outside a key-recovery session |
| `login.error.step_up.factor_required` | A key-recovery code step-up by a holder with a second factor |
| `login.error.key_recovery.not_needed` | The tenant's key can be used, or there is no tenant |
| `login.error.key_recovery.invalid` | A malformed key-recovery submission |
| `login.error.key_recovery.no_right` | The account does not hold the key right |
| `login.error.key_recovery.code_invalid` | A wrong or used key-recovery code |
| `login.error.key_recovery.blocked` | A sign-in policy blocks it (`policyKey`) |

## Sign-in Policies and Callouts

Two hooks let the application take part in a sign-in: the **decision
point**, its sign-in policies, asked before the second factor; and the
**callouts**, its tenants' services, asked before a session opens and
before tokens are issued. Both are beans:

```dart
TomBean.withType<TomSignInPolicy>(mySignInPolicies);
TomBean.withType<TomSignInCallouts>(myCallouts);
```

With neither installed every sign-in is allowed and no callout is asked.

### The decision point

`TomAuthenticationServer` asks the installed `TomSignInPolicy` in its login
completion, after the credential check and before the second factor
(`TomSignInStage.signIn`; a guest is not asked). The `TomSignInAttempt`
names the account, the principal, the request's client address
(`TomSignInPolicies.addressOf`: the socket's peer, or the `X-Forwarded-For`
chain behind the rate limits' trusted proxies), the request itself — from
which the policy reads what identifies the device, its own cookie or header
—, the session kind, the client and the application. The answer:

| Answer | The sign-in |
| --- | --- |
| `TomSignInAllowed()` | goes on: the second factor is what the settings (`Tom2FAPolicy`) decide |
| `TomSignInAllowed(rememberedDevice: true)` | goes on without the second factor the settings require — the device is one the user had the application remember |
| `TomSignInSecondFactorRequired()` | needs a second factor whatever the settings say, and whether or not the device is remembered |
| `TomSignInSecondFactorRequired(phishingResistant: true)` | needs a phishing-resistant one: only such mechanisms are offered, and no recovery code answers the challenge (`login.error.2fa.phishing-resistant-required`) |
| `TomSignInBlocked(reason)` | is refused, `login.error.signin.blocked`; the reason goes to the audit trail (`signin.blocked`), never to the client |

A phishing-resistant mechanism is one of `TomAmr.phishingResistantMechanisms`
(`webauthn`, `passkey`): its answer is bound to the page's origin, and a
session that proved one records `hwk` among its methods. A required factor
offers the mechanisms the settings permit (every registered one when they
permit none), narrowed to the phishing-resistant ones where asked. A factor
an upstream provider proved counts as the second factor unless a
phishing-resistant one is required.

### Asked again at a refresh and a single sign-on

The decision point is asked again with the live session
(`TomSignInPolicies.checkSession`):

- **At a refresh** (`TomSignInStage.refresh`) — `TomAuthenticationServer.refresh`
  and the authorization server's refresh grant — before the family rotates.
  A block is `login.error.signin.blocked` (the authorization server:
  `invalid_grant` and the event `oidc.refresh.refused`); a required factor the
  session did not prove (a phishing-resistant one: `hwk` among its methods) is
  `login.error.signin.second-factor-required`. The token is not spent, so the
  client signs in again.
- **At a single sign-on from another address**
  (`TomSignInStage.singleSignOn`, `TomSignInPolicies.checkSingleSignOn`) — the
  authorization server's authorize endpoint reusing a session — when the
  request's address differs from the session's `address`. A block is
  `access_denied`; a factor the session lacks asks the sign-in again with
  `forceSignIn` once, then is `login_required` (at once with `prompt=none`).

An allowed address is recorded on the session (`TomSessions.noteAddress`),
so the next single sign-on from it is not asked again.

### The address's location and anonymizing networks

A policy decides on the client's address — its country, how far it is from
the last sign-in, whether it belongs to an anonymizing network. The address
is `TomSignInAttempt.address`: the request's client address as the rate limits
read it (`TomSignInPolicies.addressOf`, `TomClientAddress.of`) — the socket's
peer, or, when the peer is one of the trusted proxies (`rateLimits.trustedProxies`,
`TomCidrRange`), the `X-Forwarded-For` chain read from the right past them. An
`X-Forwarded-For` from a peer that is no trusted proxy is ignored: the peer is
the client. `TomSignInAttempt.addressSignals()` answers both signals of that
address at once (`TomAddressSignals`):

```dart
class RiskPolicy implements TomSignInPolicy {
  @override
  Future<TomSignInDecision> decide(TomSignInAttempt attempt) async {
    final signals = await attempt.addressSignals();
    if (signals?.anonymizing != null) {
      return const TomSignInSecondFactorRequired(phishingResistant: true);
    }
    if (signals?.location?.countryCode case final country?
        when country != 'DE') {
      return const TomSignInSecondFactorRequired();
    }
    return const TomSignInAllowed();
  }
}
```

**Where an address is** — `TomIpLocations`, installed as a bean; the reference
is `TomMmdbIpLocations(path)`, over a local database file in the MaxMind DB
format (MMDB): DB-IP Lite (`dbip-city-lite-<yyyy>-<mm>.mmdb`, CC BY 4.0), which
an installation ships, or a replacement of the same format it mounts (a
GeoIP2 or GeoLite2 City database). The file is read into memory by
`TomMmdbReader` (format 2.0: 24-, 28- and 32-bit records, every data type), and
a lookup makes no network call. `locate(address)` answers a `TomIpLocation`:
the country's code and name, the continent, the first subdivision, the city,
the coordinates with the accuracy radius in kilometres and the time zone — each
`null` when the database does not carry it — or `null` when it holds nothing
for the address. At most every `checkInterval` (30 seconds) a lookup compares
the file's modification time and size and reads it again when either changed:
a replaced file is used without a restart; one that cannot be read keeps the
copy in memory, logged.

```dart
TomBean.withType<TomIpLocations>(
  TomMmdbIpLocations('/var/lib/tom/dbip-city-lite.mmdb'),
);
```

**Anonymizing networks** — `TomAnonymizingNetworks`, installed as a bean:
lists of Tor exit nodes, VPN endpoints, proxies and hosting ranges
(`TomAnonymizingNetworkKind`), each one address or CIDR range per line with `#`
comments. `refresh()` fetches every `TomAnonymizingNetworkSource` through the
outbound HTTP client (`TomResilientClient`, so the installed forward proxy and
address guard apply) and writes it to a blob store every node reads, with an
index; it runs once for the cluster as the job `refreshJobDefinition()`
(`tom.authentication.anonymizing_networks.refresh`, every six hours by
default). An installation without outbound access imports a list instead
(`import(name, kind, text)`). Each node holds the lists in memory
(`TomAnonymizingNetworkList`, ranges merged and looked up by binary search; an
IPv4-mapped IPv6 address as IPv4) and reads the store again at most every
`reloadInterval` (10 minutes); `lookup(address)` answers the list an address is
on (`TomAnonymizingNetworkHit`). A source that fails keeps the list the store
held.

```dart
final networks = TomAnonymizingNetworks(
  store: blobStore,
  sources: [
    TomAnonymizingNetworkSource(
      name: 'tor-exits',
      kind: TomAnonymizingNetworkKind.tor,
      uri: Uri.parse('https://check.torproject.org/torbulkexitlist'),
    ),
  ],
);
TomBean.withType<TomAnonymizingNetworks>(networks);
scheduler.register(networks.refreshJobDefinition());
```

| Key | Raised when |
| --- | --- |
| `ip_location.mmdb.invalid` | The file is no MaxMind DB (format 2.0); `reason` says why |
| `ip_location.mmdb.missing` | There is no file at `path` |
| `ip_location.address.invalid` | A lookup was given text that is no IP address |

The suite is `test/ip_location_test.dart`, over the test databases of
`test/fixtures/geo/` (written by `build_test_mmdb.dart`).

### The callouts

The installed `TomSignInCallouts` is asked through
`TomSignInCallouts.consult` with a `TomCalloutRequest` — the stage, the
account and principal, the organization, client, application and scopes,
the address, the session when it exists, and its kind:

| Stage | Where |
| --- | --- |
| `signIn` | `TomAuthenticationServer`: after the second factor, before the session opens |
| `tokenIssuance` | the authorization server: before the tokens of an authorization code, and of a token exchange |
| `organizationSwitch` | `TomAuthenticationServer.switchOrganization`: before the new organization's tokens |

`TomCalloutAllowed(claims)` lets it go on, and the tokens carry the claims —
which the callouts place under their own namespace; a claim the server sets
itself (`sub`, `sid`, `acr`, the principal's) is never replaced
(`TomSignInCallouts.merge`). `TomCalloutDenied(reason)` refuses it:
`login.error.signin.callout-denied`, or `access_denied` at the token
endpoint; the reason goes to the audit trail (`signin.calloutDenied`).
Tokens by client credentials ask no callout, nor does a workload's sign-in.

### Callout claims at a refresh

The claims of the last answer are kept on the session
(`TomSessionRecord.calloutClaims`): the signed-in session's at a sign-in, the
application session's at an authorization code, the session's again at an
organization switch (`TomSessions.setCalloutClaims`). A refreshed token
carries them as they are, with no callout.

### Sessions that ask no callout

Break-glass access, account recovery, installation setup and key recovery
ask no callout: `TomSignInCallouts.asksFor` is true for an `interactive`
session only. The application opens such a session with
`authenticatePass1(m, kind: TomSessionKind.breakGlass)` (or
`accountRecovery`, `setup`); the kind survives a second factor answered in
between. The decision point is asked for every kind, with the kind in the
attempt.

### Sign-in policy failure keys

| Key | Meaning |
| --- | --- |
| `login.error.signin.blocked` | A sign-in policy refused the sign-in, the renewal or the single sign-on |
| `login.error.signin.second-factor-required` | A sign-in policy requires a second factor the session did not prove; sign in again |
| `login.error.signin.callout-denied` | A callout refused the sign-in or the tokens |
| `login.error.2fa.phishing-resistant-required` | A sign-in policy requires a phishing-resistant factor; another, or a recovery code, does not answer the challenge |

The suites are `test/sign_in_decisions_test.dart` and
`test/oidc_sign_in_decisions_test.dart`.

## Tenant Keys

A tenant of a multi-tenant deployment can hold keys of its own — the keys its
tokens are signed with, and its SAML and encryption keys — beside the one key
of the deployment (`jwtSigningKeyFile`). `TomTenantKeys` keeps them: each in a
row of `tom_tenant_signing_key`, with the private half encrypted under the field
keyring and every key refused once the platform lists it as compromised. It
works on the tenant in context; a tenant sees and changes its own keys only.

```dart
final keys = TomTenantKeys(
  TomTenantSigningKeyRepository(),
  compromised: TomSqlCompromisedKeys(
    TomDataSourceInfo.getDataSourceInfo('main')!.datasource,
  ),
);
await TomTenancy.current!.runFor('acme', () async {
  await keys.generateTenantKey(activate: true);        // RS256 unless chosen
  final signing = await keys.signingKey();             // TomJwtSigningKey
  final published = await keys.verificationKeys();     // for the JWKS
});
```

### Generating, importing and rotating

| Call | Does |
| --- | --- |
| `generateTenantKey(algorithm:, purpose:, activate:)` | Generates a key — RSA 2048 for RS256 (the default), P-256 for ES256, Ed25519 for EdDSA — as the `next` key published ahead, or the active one with `activate` |
| `setTenantKey(pem, algorithm:, purpose:)` | Makes a key the tenant brings (a PKCS#8 PEM) its active key |
| `rotateTenantKey(purpose:, algorithm:)` | The `next` key becomes active, else a new one does; the previous active key is retired and still verifies for `retiredVerificationWindow` (a day by default) |
| `checkTenantKey(purpose:)` | The active, next and retired keys, which of them are compromised, and `problems` (`noActiveKey`, `activeCompromised`, `nextCompromised`) |
| `signingKey(purpose:)` / `verificationKey(keyId)` / `verificationKeys(purpose:)` | The key to sign with, a key to verify a token's `kid` with, and every key that verifies — what the tenant's JWKS publishes |

A key's id is the RFC 7638 thumbprint of its public JWK, as for the
deployment's keys. A key has a purpose (`TomTenantKeyPurpose`): token signing,
SAML signing, the SAML service-provider key or encryption, each rotated on its
own. HS256 has no key pair and is refused.

### Where the keys live

`tom_tenant_signing_key` is a tenant table (`@TomTenantTable`): under `schema`
or `database` isolation it is in the tenant's own schema or database, under
`shared` it holds the tenant's rows under its tenant id — never a platform
table. So the keys go with the tenant's deletion (`purgeTenant`), and
`moveTenant`, `exportTenant` and `importTenant` carry them, still encrypted. A
restore over the tenant's data — `importTenant(backup, replace: true)` — keeps
the current keys: the table is in `TomTenancy.keptOnRestore`, so the backup's
rows of it are not written and the tenant's are not deleted. An import into an
empty placement brings them back.

The private half is a `@TomEncrypted` column: AES-256-GCM under the field
keyring's data key, which the installation's key-encryption key wraps (see
[object_persistence.md](object_persistence.md)), so a key-encryption-key change
reaches every tenant key the way it reaches every encrypted column — list the
new key-encryption key first, `rotateDataKey`, run the
`object_persistence.reencrypt` job in each tenant, `rewrap`. The field keyring
must be installed (`fieldEncryption`). The reference migration is
`example/authentication/migrations/tenant/default/main/[5]-create_tom_tenant_signing_key.sql`.

### The compromised list

`tom_compromised_key` is a system table: the platform's list of key ids that
are refused for signing and verifying, whichever tenant holds the key and
however it got there — a restore, an import or a move cannot bring a listed key
back. `TomSqlCompromisedKeys.mark(keyId, reason:)` lists one;
`TomTenantKeys` reads the list at every use, so a key marked on one node is
refused on every node at once, and `verificationKeys` leaves it out of the
published keys. `TomMemoryCompromisedKeys` keeps a list in one process. The
reference migration is
`example/authentication/migrations/system/main/tomcore/[5]-create_tom_compromised_key.sql`.

### A tenant's own key-encryption key

A tenant may wrap its keys a second time by a key it holds in its own key
service ("bring your own key"): `TomTenantKeys.useTenantKeyEncryption(reference)`
gives it a data key of its own (AES-256), wrapped by that key, and seals every
private key of the tenant under the data key before the field keyring encrypts
the column. From then on the tenant's keys are used only while its key unwraps.

```dart
final encryption = TomTenantKeyEncryption(
  store: TomSqlTenantKekStore(),
  cacheTime: const Duration(minutes: 15),     // Tom UAM: keys.tenantKeyCacheMinutes
)..startRenewal();
TomTenantKeyEncryption.install(encryption);
encryption.onUnavailable((report) => notifyAdministrators(report));
final keys = TomTenantKeys(
  TomTenantSigningKeyRepository(),
  compromised: compromised,
  tenantEncryption: encryption,
);
await TomTenancy.current!.runFor('acme', () => keys.useTenantKeyEncryption(
  TomTenantKekReference(
    kind: 'aws-kms',
    id: 'acme-2027',
    settings: {'kmsKeyId': 'arn:aws:kms:eu-central-1:111122223333:key/…'},
  ),
));
```

- **The reference, never a credential.** `TomTenantKekReference` names the
  key's kind — one a provider package registered with
  `TomKeyEncryptionKeyKinds` (`aws-kms`, `vault-transit`, `azure-keyvault`,
  `gcp-kms` in `tom_core_secrets_providers`; `tsm`, a key the tenant holds in
  its Tom Secrets Manager, in `tom_secrets_provider`'s `tenant_keys.dart`) —
  and where it is; settings that
  look like a credential are refused (`tenant_kek.credential_in_reference`).
  The key service is reached with the installation's workload identity (AWS web
  identity or Pod Identity, Azure managed identity, the GCP metadata server),
  which the tenant grants wrap and unwrap on its key; the operator never holds
  the key itself. The reference and the wrapped data key are a row of
  `tom_tenant_key_encryption_key`, a tenant table: in the tenant's own schema or
  database, or under its tenant id, carried by its export and move, kept by a
  restore (`TomTenancy.keptOnRestore`), deleted with it. The reference
  migration is
  `example/authentication/migrations/tenant/default/main/[6]-create_tom_tenant_key_encryption_key.sql`.
- **The cache.** The unwrapped data key is kept in memory for `cacheTime` (15
  minutes by default); a use within it calls no key service. `startRenewal`
  runs `renewDue` every `renewalInterval`, which unwraps the data key of a
  tenant in use again once less than `renewBefore` is left, so a sign-in never
  waits for the key service. A failed renewal keeps the cached key until its
  time ends and is reported; a revocation therefore takes effect within
  `cacheTime`.
- **Revoked or unreachable.** Once the time has ended, the tenant's keys are
  refused with `tenant_kek.revoked` (the key service refused: revoked,
  disabled, deleted, or access withdrawn) or `tenant_kek.unreachable` (it did
  not answer), and every listener of `onUnavailable` is called with a
  `TomTenantKekUnavailable` so the administrators can be told at once; the
  event is logged as an error as well. `check(tenant)` asks the key service now
  and answers `available`, `revoked`, `unreachable` or `notEnabled`. A key
  cannot be lost, only revoked: the wrapped data key stays stored, and once the
  tenant grants access again its keys open again. Verifying tokens and
  publishing key sets read only the public halves and go on.
- **Re-wrap.** `rewrap(tenant)` unwraps the data key and wraps it again by the
  same key — its current version after the tenant rotated it — and
  `rewrap(tenant, to: reference)` by the key the tenant moves to; the sealed
  keys stay as they are. `rewrapJob(schedule:)` is the installation's schedule
  for it: a job planned once per tenant that re-wraps the tenant in context.
- **Stopping.** `stopTenantKeyEncryption()` opens every key once more, stores it
  wrapped by the installation alone and removes the reference and the tenant's
  key material.

#### An HSM reached with a credential

A KMIP or PKCS #11 HSM that cannot trust a workload identity is the one
exception to "never a credential": its key kind is registered with
`takesCredential: true` (`tom_core_pkcs11`'s `pkcs11` is), and the tenant
grants a credential — the token's user PIN — given with the reference:

```dart
final encryption = TomTenantKeyEncryption(
  store: TomSqlTenantKekStore(),
  materials: TomSqlTenantKekMaterialStore(),
);
await TomTenancy.current!.runFor('acme', () => keys.useTenantKeyEncryption(
  TomTenantKekReference(
    kind: 'pkcs11',
    id: 'acme-hsm',
    settings: {'module': '/opt/hsm/lib/libpkcs11.so', 'tokenLabel': 'acme', 'keyLabel': 'acme-kek'},
  ),
  credential: pin,      // a TomProtectedValue
  setBy: administratorId,
));
```

The credential is kept in the tenant's key material (`TomTenantKekMaterialStore`,
kind `hsmCredential`): in `tom_tenant_key_material`, a tenant table — the
tenant's own schema or database, or under its tenant id, never a platform
schema — whose `material` is an `@TomEncrypted` column under the installation's
field keyring, so only ciphertext is stored. It is never part of the reference
or its JSON (`TomTenantKekReference.withCredential` carries it to the key's
factory only while the key is built), is read again for each build, and is kept
only once the data key is wrapped by its key: a failed move to another key
keeps the credential of the key in use. A move to a kind that takes none deletes
it; a credential for such a kind is refused (`tenant_kek.credential_not_accepted`),
and any credential without a material store (`tenant_kek.no_material_store`).
A PIN the HSM no longer takes, or a key destroyed on it, stops the tenant like a
revoked key.

#### The emergency temporary key

While the tenant's own key cannot be used, an emergency key may stand in (in
Tom UAM where the tenant's setting allows it):
`TomTenantKeys.useTemporaryKey({key, setBy})` takes a 32-byte key, or generates
one, and answers a `TomTenantEmergencyKey`:

- the key is kept in the tenant's key material (kind `temporaryKey`), encrypted
  by the installation alone, and wraps a **new** data key of the tenant — the
  keys sealed under the old one cannot be read while the own key refuses;
- every purpose whose active key no longer opens gets a new active key of the
  same algorithm, sealed under the emergency key and published at once; the
  unreadable keys are withdrawn (no overlap: they can sign nothing). The
  caller ends the tenant's sessions and tells its SAML partners of the new
  keys;
- it is refused while the own key still answers
  (`tenant_kek.own_key_available`); set again while one stands in, the new key
  replaces the old and wraps the same data key;
- `check` reports it (`isTemporary`, `standsInFor`, `temporarySince`).

`TomTenantKeyEncryption.tryReturn(tenant, stability:)` tries the own key (a wrap
and an unwrap) and records when it answered without interruption; once it has
answered for `stability` (Tom UAM: `keys.tenantKeyStabilityHours`) it goes back
to it — the data key re-wrapped by it, so every key made meanwhile is the own
key's, and the emergency key deleted — and answers `returned`; a failure starts
the period again. `returnJob(schedule:, stabilityFor:, onReturned:)` runs it per
tenant on the installation's schedule (every `keys.tenantKeyCacheMinutes`), and
`onReturned` ends the tenant's sessions. A `rewrap` to a key of the tenant's own
ends the emergency key at once. The record keeps the state in
`tom_tenant_key_encryption_key` (`stands_in_for`, `temporary_since`,
`own_key_tried_at`, `own_key_answering_since`); the key material table is
kept by a restore like the record (`TomTenancy.keptOnRestore`). The reference
migration of the material is
`example/authentication/migrations/tenant/default/main/[7]-create_tom_tenant_key_material.sql`.

The tests: `tenant_key_encryption_test.dart` (the cache, renewal, check, reports
and re-wrap), `tenant_kek_material_test.dart` (the HSM credential and the
emergency key), `tenant_key_encryption_db_test.dart` (through `TomTenantKeys` on
MariaDB and PostgreSQL, the emergency key and an HSM's credential stored as
ciphertext included), `tom_core_pkcs11`'s suite against SoftHSM2 (a tenant
signing through its HSM, stopping when the key is destroyed, the emergency key
and the return), and in `tom_core_secrets_providers` the scenario
against the KMS emulators — AWS KMS (LocalStack), Vault Transit and Azure Key
Vault (Lowkey Vault): the keys sign while the key is usable, stop and are
reported once it is revoked, renew in the background, and re-wrap after a
rotation.

### Tenant key failure keys

| Key | Raised when |
| --- | --- |
| `tenant_keys.no_active_key` | `signingKey` finds no active key for the purpose |
| `tenant_keys.compromised` | The key to sign or verify with is on the compromised list |
| `tenant_keys.unknown_key` | `verificationKey` names a key the tenant does not hold, or a retired one past its window |
| `tenant_keys.unreadable_key` | A key to import, or a stored key, cannot be read |
| `tenant_keys.unsupported_algorithm` | HS256, which has no key pair |
| `tenant_kek.not_enabled` | A sealed key of a tenant without a key-encryption key, or a re-wrap of one |
| `tenant_kek.credential_in_reference` | A reference whose settings carry a credential |
| `tenant_kek.unknown_kind` | A reference of a kind no provider package registered |
| `tenant_kek.revoked` | The tenant's key refuses to unwrap |
| `tenant_kek.unreachable` | The tenant's key service does not answer |
| `tenant_kek.unreadable` | A sealed value that does not open under the tenant's data key, or an emergency key that is not 32 bytes |
| `tenant_kek.credential_not_accepted` | A credential for a key kind reached with the workload identity |
| `tenant_kek.no_material_store` | A credential or an emergency key without a `TomTenantKekMaterialStore` |
| `tenant_kek.own_key_available` | An emergency key while the tenant's own key still answers |

## Tenant Issuers

`TomTenantIssuers` gives each tenant a token issuer of its own over the keys of
[Tenant Keys](#tenant-keys): the tenant's tokens carry its issuer and audience,
are signed with its active key, are verified only against its keys, and are
published under its own issuer path. Tenants it gives no issuer, and tenants
without an active key while `fallbackToDeployment` holds (the default), are
issued the deployment's tokens.

```dart
TomTenantIssuers.install(
  TomTenantIssuers.template(
    keys: keys,                                          // a TomTenantKeys
    issuerTemplate: 'https://id.example.com/t/{tenant}',
    audienceTemplate: 'api:{tenant}',
    segments: {'acme': 'acme-gmbh'},                     // tenant id -> slug
  ),
);
```

`{tenant}` stands for the tenant's path segment: its slug from `segments`, else
its id — the segment the tenancy path resolver (`TomTenantPathResolver`) reads,
so the issuer, the key set's path and a request's tenant agree.

### Minting and verifying

`TomAuthenticationServer` mints a principal's tokens under
`signingFor(tenant)`: the tenant's issuer and audience and a
`TomJwtConfiguration` of its active key (the deployment's payload-encryption
pair beside it). RS256, ES256 and EdDSA are chosen per tenant by the key the
tenant generates or imports (`generateTenantKey(algorithm:)`).

`verifyBearerToken` reads a token's `iss` first: when it is a tenant's issuer
(`tenantOf`), the token is held to that tenant — its `kid` must name one of the
tenant's keys and `alg` that key's algorithm, `iss` and `aud` must be the
tenant's, and its `tenant` claim must name the tenant. A token signed with
another tenant's key, or the deployment's, under a tenant's issuer is refused,
and so is a tenant's token naming another tenant. Every other token is the
deployment's and is verified against `TomJwtSigning.current`.

Verification stays synchronous: the authentication middleware calls
`TomTenantIssuers.prepare(token)` before it, which reads the tenant's keys
when they are stale or lack the token's key, and drops a key the compromised
list names.

### A key set per tenant

`TomTenantJwksService` publishes a tenant's keys at
`GET /t/<segment>/.well-known/jwks.json` — the issuer with
`/.well-known/jwks.json` appended, for an issuer template ending in
`/t/{tenant}`. The set holds the tenant's next key (published ahead of a
rotation), its active key and its retired keys within their window, none on the
compromised list; it is public and cacheable for five minutes. A segment that
names no tenant, or a tenant without an issuer, answers `404`. A deployment
whose issuers use another path publishes `TomTenantJwksServer.responseFor`
under a route of its own.

### Rotation without a restart

The keys are read from the tenant key store and kept for `refreshAfter` (a
minute by default). A rotation needs no reconfiguration and no restart:

1. `generateTenantKey()` makes the `next` key, which the tenant's key set
   publishes from the next read on, so verifiers have it before it signs.
2. `rotateTenantKey()` makes it active. Every node mints with it within
   `refreshAfter`; `invalidate(tenant)` makes the rotating node use it at once.
   A token naming a key a node has not read yet makes that node read the store
   again (at most once per `missRetryAfter`), so it verifies everywhere at
   once.
3. The previous key is retired and still verifies, and is still published,
   for `retiredVerificationWindow` — at least the life of the tokens it signed
   (two hours by default, a day of window by default).

### Session-only keys

`TomSessionSigningKeys.current.create(session)` makes a key for one session
alone (EdDSA unless chosen, fifteen minutes unless chosen): a token signed
with its `configuration` verifies through `verifyBearerToken` under the issuer
and audience of the deployment or tenant whose token it is, while the key
lives. No key set publishes it, so no other party can verify it; `end(session)`
ends it. The keys are in process memory: the session is served by the node
that made its key.

## Encrypted Tokens for Applications

An application can register an RSA public key (at least 2048 bits, as a JWK);
its authorization token is then minted encrypted to that key — a JSON Web
Encryption (`TomJwe`: `RSA-OAEP-256`, `A256GCM`, compact serialization) around
the signed JWT, its `kid` the key's RFC 7638 thumbprint and its `cty` `JWT`.
Only that application opens it, with its private key; it presents the signed
JWT inside, which the server verifies as any token. The authentication token is
not encrypted, and an application without a key receives its tokens as they
are.

```dart
TomApplicationEncryptionKeys.install(
  TomSqlApplicationEncryptionKeys(
    TomDataSourceInfo.getDataSourceInfo('main')!.datasource,
  ),
);
await TomApplicationEncryptionKeys.current!.register('console', publicJwk);

// In the application:
final signed = TomJwe.decrypt(result.authorizationToken, privateKey);
```

`TomSqlApplicationEncryptionKeys` keeps one key per application in
`tom_application_encryption_key`, a system table read at every use;
`TomMemoryApplicationEncryptionKeys` keeps them in one process. The reference
migration is
`example/authentication/migrations/system/main/tomcore/[6]-create_tom_application_encryption_key.sql`.

### JWE failure keys

| Key | Raised when |
| --- | --- |
| `jwe.unsupported_key` | The key is no RSA key of at least 2048 bits |
| `jwe.malformed` | The text is no compact JWE of five parts, or its header is not JSON |
| `jwe.unsupported_algorithm` | The header names another `alg` or `enc` than `RSA-OAEP-256` and `A256GCM` |
| `jwe.undecryptable` | The key does not open the content key, or the content fails its integrity check |

## Server Identity

A server can hold an identity key of its own (`TomServerIdentity`), which its
clients pin as SSH pins a host key: a server reached by an address, through a
relay or a tunnel, or before any certificate exists is still the server the
client pinned. The client side is the kernel's `TomServerIdentityTrust` (see
the kernel's security guide).

The key algorithm sits behind the kernel's `TomServerIdentityAlgorithm`, so the
server links no post-quantum code. `tom_core_pqc`'s
`TomPqcServerIdentity.install()` puts the composite ML-DSA-65 + Ed25519 key and
ML-KEM-768 + X25519 one-time keys in place; without an algorithm installed the
identity refuses to start (`server_identity.no_algorithm`).

### The key and where it is kept

```yaml
serverIdentity:
  file: /var/lib/app/keys/server-identity.json   # made at the first start
  keyEncryptionKey:                               # optional
    id: identity-kms
    kind: aws-kms                                 # a kind a provider package registered
    keyId: arn:aws:kms:...
```

| Where | How |
| --- | --- |
| A private file (`file`) | Made at the first start, mode 0600, the same at every later start. A file that cannot be read is never replaced: every client pinned it. |
| Wrapped (`keyEncryptionKey`) | The secret is kept wrapped by a key-encryption key — an entry as `fieldEncryption.keys` takes one (`aes`, `aws-kms`, `azure-keyvault`, `vault-transit`, ...). A file in the clear is rewritten wrapped at the next start; a wrapped file without its key stops the start. |
| Supplied (`secretKey`) | The secret key in base64, or a `secret:` reference to it. |

`TomServer.start` reads the key after `fieldEncryption`
(`configureServerIdentity`) and installs it as `TomServerIdentity.current`. In
code: `TomServerIdentity.loadOrCreate(file, keyEncryptionKey: ...)`,
`fromSecretKey(...)` or `generate()`. `words` is the key's fingerprint as eight
words, which an operator reads out and a user compares.

### The proof

`GET /server-identity` answers the key, its fingerprint, words and statements;
it proves nothing. `POST /server-identity` with `{"nonce": <32 bytes>,
"oneTimeKey": true?}` answers `TomServerIdentity.present`:

```json
{
  "publicKey": "<the identity key>",
  "serverNonce": "<the server's own nonce>",
  "serverStart": 1700000000000,
  "signature": "<over both nonces, the start and the one-time key>",
  "oneTimeKey": "<on request: a one-time public key>",
  "oneTimeKeyId": "<the id the server holds it under>",
  "changes": [{ "from": "...", "to": "...", "signature": "..." }]
}
```

The signature covers the client's nonce, the server's nonce, the start (when
this process started serving the key; 8 bytes, big-endian) and the one-time
key, with the identity context. `changes` holds the key-change statements of
the last eight earlier keys; bytes are base64.

Both endpoints are public and answer `404` while no identity is installed.

### Sealed values

A client seals a value to the one-time key (the kernel's `tomSealToServer`):
HKDF-SHA-256 of the shared secret, salted with the SHA-256 of the signed bytes,
under the format's seal info; AES-256-GCM. The application's endpoint hands it
to `TomServerIdentity.current!.openSealed(sealed)`, which opens it once: the
one-time key is gone afterwards, and expires after `oneTimeKeySeconds` (300 by
default). At most 1024 are held, the oldest dropped first.

### Rotation

`rotate()` makes a new key and signs it with the old one; the statement is
kept in the file and presented with every proof, so a client that pinned any
of the last eight keys follows to the new one. `loadOrCreate(file, previous:
oldFile)` moves a key to another file the same way.

The labels are a `TomServerIdentityFormat` (`format` in the configuration):
the framework's, or the Tom Secrets Manager's (`tsm-identity-v1`,
`tsm-identity-change-v1`, `tsm-claim-v1`), under which its key files, proofs,
statements and sealed claims are read and written byte for byte.

`test/authentication_server_identity_test.dart` holds this section to the code
with a test-double algorithm (the file, the wrapping, the proof, sealed values
opened once and expiring, rotation, the configuration and the endpoint);
`tom_core_pqc`'s suite runs it with the post-quantum algorithms and the Tom
Secrets Manager's vectors.

### Server identity failure keys

| Key | When |
| --- | --- |
| `server_identity.no_algorithm` | No `TomServerIdentityAlgorithm` installed or named. |
| `server_identity.unreadable` | The key file or supplied key is no key of the algorithm; the file is left as it is. |
| `server_identity.wrapped` | The file is wrapped by a key-encryption key this server was not given. |
| `server_identity.config.invalid` | The `serverIdentity` configuration has the wrong shape. |
| `server_identity.sealed_refused` | A sealed value names no one-time key held here (unknown, used, expired) or does not open. |
| `server_identity.not_private` | The key file could not be made its owner's alone (`chmod 600`); it is not written. |

## Verification

`test/authentication_test.dart` covers the module's own contract:
`TomAuthenticationData`, the dummy service, the `TomAuthenticationService`
contract every service satisfies, the adaptor annotations the registry scans,
and `TomAuthenticationServer` including its login flow.

The surfaces this module grew later are covered by suites named after the
mechanism rather than the module: `two_factor_test.dart`,
`two_factor_delivered_code_test.dart` and `two_factor_enrolment_db_test.dart`
for [Two-Factor Authentication](#two-factor-authentication);
`authentication_shared_stores_db_test.dart` (DB-tagged) for the shared TOTP
step and passkey challenge stores — a code claimed through one node's store
refused through another's, one of four racing claims winning, a challenge
spent once across nodes —, the shared attempt store and send limiter — a
token answered through one node refused through another, one of four racing
answers and of four racing sends let through, the pace kept across nodes, the
address stored only as a digest —, the workload replay guard — a proof
accepted through one node refused through another, one of four racing claims
winning, a lapsed record claimed again, and an AWS verifier built with the
resolved guard refusing a signed request another node's verifier accepted —
and `TomSqlAuthenticationStores.install`;
`server_self_login_test.dart` for [Server Self-Login](#server-self-login);
`jwt_signing_test.dart` and `jwt_keys_test.dart` for the signing keys, key ids,
rotation, verify-only servers, what a verifier refuses and the JSON Web Key Set,
whose mounted route `endpoints_pipeline_test.dart` asserts in the group
`JSON Web Key Set GET /.well-known/jwks.json route`; and
`oauth_test.dart`, `oauth_state_store_test.dart`,
`oauth_state_store_db_test.dart` and `oauth_tokens_db_test.dart` for
[External Identity](#external-identity-oauth-20--oidc). The three `_db` suites
there are tagged `db` and skip when no server is reachable.
[Single sign-on](#single-sign-on-with-enterprise-identity-providers) is
`oauth_test.dart`'s group `single sign-on over OpenID Connect` — the nonce,
discovery, role mapping and the provisioning modes — and `saml_test.dart`, which
covers canonicalization, every refusal of the response validator including
signature wrapping, the three legs of the flow, identity-provider metadata and
the two endpoints against a scripted identity provider.
`sso_keycloak_test.dart` repeats the logins against a real Keycloak; it is
tagged `sso`, skips when none is listening, and `testkit :test --profile sso` starts
one.
[User provisioning](#user-provisioning-with-scim-20) is `scim_test.dart` — the
filter and path language, a conformance subset driven over HTTP through the
endpoint pipeline in the request shapes Entra ID and Okta send (discovery, the
bearer secret, users, groups, every PATCH form above), and the group
`deprovisioning revokes access`, which signs a provisioned user in through
`TomScimIdentityDirectory` and shows each deprovisioning change refusing the
session it should. `scim_store_db_test.dart` runs the relational store and the
service over it; it is tagged `db` and skips when no server is reachable.
[Service accounts and API keys](#service-accounts-and-api-keys) are
`api_keys_test.dart` — issuing, a key shown once and stored as a hash, the
refusal of an unknown account and of a role the account does not hold;
authenticating as the account with the key's scope, narrowing and disabling the
account, the failures that all answer alike, expiry and the last-use stamp;
revocation, even of a cached key; and rotation with and without an overlap.
`ratelimit_api_keys_db_test.dart`, tagged `db`, runs `TomSqlApiKeyStore` across
two nodes — a key revoked or rotated on one is refused by the other at once —
and `ratelimit_test.dart`'s group `the middleware` reads a key through the
request pipeline. `example/ratelimit/rate_limit_example.dart` walks a service
account from issuing to revocation; it is the rate-limiting module's example,
because a key is what an `apiKey` limit counts by.
[Browser sessions in a cookie](#browser-sessions-in-a-cookie) are
`web_security_test.dart`'s group `a browser session in a cookie`: `attach`
setting the token `HttpOnly` beside a readable CSRF token, a request carrying
only the cookie authenticated, an unsafe method refused with
`authentication.csrf.rejected` without a matching CSRF header, a foreign
`Origin` refused unless the CORS policy admits it, a bearer header not held to
the check, and the `sessionCookie` key read from the server configuration and
refused with `authentication.session_cookie.config.invalid` when malformed.

```bash
dart run example/authentication/authentication_example.dart
dart run example/authentication/two_factor_login_example.dart
dart run example/authentication/two_factor_enrolment_example.dart
dart run example/authentication/oauth_login_example.dart
dart run example/authentication/scim_provisioning_example.dart
```

Five examples, because the module has five flows and one program showing all of
them would show none of them clearly. The first configures the seams; the other
four run a flow end to end against a scripted seam — the two-pass login, the
enrolment round trip that turns "you must use 2FA" from a lockout into an
onboarding step, the OAuth handshake against a scripted provider, so no
network and no browser is involved, and SCIM provisioning from the identity
provider's first call to the deactivation that ends a session, in eight
numbered steps through the server's own router. Each checks every step through
the package's throwing `check` helper, and `test/examples_test.dart` runs all
five.

## Core Components

### `TomAuthenticationServer`

The orchestrator. `authenticateGuest` and `authenticatePass1` run the flow
above (guest vs. user service); `authenticatePass2` completes a second-factor
login against the challenge the interim token carries. The two static settings
select the services process-wide; the issued tokens' issuer, audience and
signing key are `TomJwtSigning.current`'s, and a verify-only server refuses to
issue (`jwt.keys.verify_only`).

### `TomAuthenticationService` / `TomAuthenticationInfo`

The contract you implement and the value it returns. `authenticateUser` either
returns a `TomAuthenticationInfo` (the `TomPrincipal` plus its
`TomAccessControlDefinition`) or throws a `TomLoginException`.

### `TomAuthenticationData`

A mutable carrier for one attempt; the server builds it from the wire message.

### `Tom2FAService` / `Tom2FARegistry`

The second-factor contract and the map from mechanism `type` to the adaptor
implementing it. An adaptor supplies a `descriptor`, issues a challenge and
verifies a submission; nothing else. `Tom2FARegistry` scans
`@Tom2FAAdaptor`-annotated classes the first time it is consulted; `register` /
`lookup` / `registeredTypes` / `registerAnnotated` drive it explicitly, and
`availableMethods` / `enrollableMethods` / `enrolmentSupportFor` derive the
catalogs from what is registered. The scan skips an annotated candidate whose
`Tom2FAPrerequisite.unmetPrerequisite` names something this deployment did not
install; `register` is unconditional. See
[Two-Factor Authentication](#two-factor-authentication) and
[Mechanisms that need something installed](#mechanisms-that-need-something-installed).

### `Tom2FAPrerequisite`

The one-getter interface an adaptor implements when it can only run if
something *else* was installed — a mail service, an SMS gateway, a push
credential. `unmetPrerequisite` answers a reason string rather than a flag, so
the skip can be logged with what to install;
`TomDeliveredCode2FAService` implements it in terms of `deliveryServiceType`.
Consulted only by the automatic scan, which is where mechanisms nobody asked
for come from. See
[Mechanisms that need something installed](#mechanisms-that-need-something-installed).

### `Tom2FAPolicy` / `Tom2FADecision` / `Tom2FARequirement`

Whether a login owes a second factor, which mechanisms may answer for it, and
how many grace logins remain. `Tom2FAPolicy.resolve()` returns the installed
bean or the default `TomPrincipalFlag2FAPolicy`, which reproduces the
principal-flag behaviour that predates policies; `TomRole2FAPolicy` states the
requirement per role and takes the strictest match. `Tom2FAGraceAccounting` is
the optional second interface a policy implements to be told when a grace login
is spent. See [The policy decides](#the-policy-decides).

### `Tom2FAEnrolmentStore` / `Tom2FAEnrolmentSupport`

The two halves of enrolment: the deployment supplies the store a confirmed
factor is written to, the adaptor supplies the offer/confirm round trip.
`Tom2FAEnrolment` is one set-up factor, `Tom2FAEnrolmentOffer` is one pending
setup and `Tom2FAEnrolmentState` is the server's view of it inside an interim
token. `resolve()` on the store is **nullable with no fallback**, and that null
is load-bearing — see [Enrolment](#enrolment).

### `TomMemory2FAEnrolmentStore` / `TomPersistent2FAEnrolmentStore`

The two shipped stores. The first keeps enrolments in a map (plus `clear()`) for
tests and single-process development; the second persists them as
`TomUserTwoFactorEnrolment` rows through
`TomUserTwoFactorEnrolmentRepository`. The secret map is JSON in
`secretDataJson`, a `@TomEncrypted` column, so it is stored as AES-256-GCM
ciphertext under the field keyring's active data key (`TomFieldEncryption`, the
`fieldEncryption` configuration key — see
[object_persistence.md](object_persistence.md)), rotated and re-encrypted with
every other encrypted column; the store needs a keyring installed. A stored
value that is not the JSON of a map reads as an empty secret, so that factor
cannot answer a challenge while the user's others still can. The entity declares its `principalId` the
row's data subject (`@TomDataSubject`, so erasing the principal deletes their
enrolments) and its `hint` personal data (`@TomPersonal`, sealed for the
principal in the audit trail); registering the repository with `TomPrivacy`
takes enrolments into erasure and subject-access export — see
[privacy.md](privacy.md#framework-entities-that-declare-subjects).

### `TomTotp2FAService`

The shipped RFC 6238 authenticator-app mechanism, registered under `'totp'`, and
enrollable: it also implements `Tom2FAEnrolmentSupport`, generating a secret and
an `otpauth://` URI in `beginEnrolment` and refusing to yield an enrolment until
the user types back a code derived from it. Its statics configure digits,
period, clock-skew window, attempts, challenge validity, issuer, secret length
and the enrolment attempt/validity budget. The secret is read from the enrolment
store first and from `globalSettingSecretResolver` — unset by default — only
when the store has none, which is what lets a deployment migrate one user at a
time.

### `TomDeliveredCode2FAService`

The shape every second factor that *sends* a code shares: generate a code from
the framework's CSPRNG (rejection-sampled, so no modulo bias), seal it as a
salt plus a SHA-256 into `verificationData`, deliver it synchronously, and
recognise it again with a constant-time compare. It also implements
`Tom2FAEnrolmentSupport`, where enrolment means proving the user can read what
is sent to the destination. Its type parameter is the delivery service the
channel sends through, which also makes it a `Tom2FAPrerequisite`: a code
mechanism with nothing to send through is left out of the registry rather than
discovered at the challenge. Every code it sends is paced by the
`Tom2FASendLimiter` — see [Codes delivered by email or SMS](#codes-delivered-by-email-or-sms).
A subclass supplies six things: `type`,
`destinationOnRecord`, `maskDestination`, `deliver`, `resolveDeliveryService`
and `deliveryServiceType`; `requireDeliveryService` is what `deliver` sends
through. The statics
`generateNumericCode`, `sealCode`, `matchesSealedCode` and `constantTimeEquals`
are public because two adaptors and their tests use them.

### `TomEmailCode2FAService` / `TomSmsCode2FAService`

The two shipped delivered-code mechanisms, registered under `'email'` and
`'sms'`. They resolve `TomEmailService` / `TomSmsService` from the bean locator
at call time and render `email.two_factor_code.*` / `sms.two_factor_code.*`
(and the matching `…_enrolment` templates). A missing service normally keeps
the mechanism out of the registry altogether; reached anyway — registered by
hand, or uninstalled after the scan — it is a `Tom2FAException`, not a delivery
failure. See [Codes delivered by email or SMS](#codes-delivered-by-email-or-sms)
and
[Mechanisms that need something installed](#mechanisms-that-need-something-installed).

### `TomWebAuthn2FAService`

Passkeys, registered under `'webauthn'`, offered once
`globalSettingRelyingPartyId` is set. Statics configure the RP id and name, the
allowed origins, the user-verification requirement and the attempt and validity
budgets. It implements `Tom2FAEnrolmentSupport` and `Tom2FAPrerequisite`. See
[Passkeys (WebAuthn)](#passkeys-webauthn).

### `TomWebAuthnVerifier` / `TomWebAuthnSoftwareAuthenticator`

`verifyRegistration` and `verifyAssertion` are the ceremony checks as pure
functions over the kernel's wire types; each answers `null` for anything that
fails, since every failure is the same "not a valid passkey answer" to the
caller. The software authenticator is the test double that makes real
credentials in memory.

### Adaptor annotations

`TomAuthenticationAdaptor` (with `guestOnly` / `userOnly`) and `Tom2FAAdaptor`
(with `type`) are reflection-discoverable markers a runtime enumerates to route
logins; `Tom2FARegistry` is the consumer of the latter. Changing their shape
requires regenerating reflection.

### `TomServerSelfLogin` / `TomServiceCredential`

The deployment's own login. `logIn` performs it and returns the principal;
`loginAndInstall` reads the credential from the server configuration, performs
it, and installs the result into the kernel's `TomServerPrincipal` — returning
`false` when the deployment configured no credential. See
[Server Self-Login](#server-self-login).

### `TomOAuthAuthenticationService` / `TomExternalIdentityDirectory`

The service is a `TomAuthenticationService` that authenticates a
`TomOAuthCredential` and delegates everything else. The directory is the half
the framework deliberately does not own — the framework has no user table, so
resolving "`alice@example.com` at `accounts.google.com`" to a local principal,
and deciding whether to create one, are both the deployment's.

### `TomOAuthProviders` / `TomOAuthProviderConfig` / `TomOAuthProvisioning`

Provider configuration as data, read from `oauth.providers` — by `load` when a
provider's endpoints come from its discovery document. `TomOAuthProvisioning` is
the per-provider first-login choice.

### `TomOAuthFlow` / `TomOAuthPkce` / `TomOAuthStateStore` / `TomOAuthTokenTransport`

The handshake, the verifier/challenge pair, the pending-authorization records,
and the one HTTP seam a stub provider replaces — `TomHttpOAuthTokenTransport`
being the live implementation of that seam, over `package:http`, which
`TomOAuthTokenTransport.resolve()` falls back to when no bean is installed.
`TomOAuthExchange` is what a completed handshake answers: the asserted identity,
the pending record it consumed, the provider registration, and the token grant.

### `TomClientCredentialsGrant`

The server's own access token for a service it calls as itself: `token()`
(cached, renewed `renewBefore` ahead of expiry) and `invalidate()`. See
[The Client-Credentials Grant](#the-client-credentials-grant).

### `TomSqlOAuthStateStore` / `TomOAuthStateStoreSettings`

The state store every node of a cluster shares, over the `tom_oauth_state`
framework table, and the `oauth.stateStore` block that selects it. `store` /
`peek` / `consume` / `purgeExpired`, with `consume` a single
`DELETE … RETURNING` so a state stays single-use under concurrent completions —
see [Where pending authorizations live](#where-pending-authorizations-live). The
table itself is declared by `oauthStateTable(table)`, named by default from
`defaultOAuthStateTable`, with `oauthStateTableDdl(table)` its `CREATE TABLE`.

### `TomExternalIdentityStore` / `TomExternalIdentityLink`

The linking table. `TomPersistentExternalIdentityStore` for production,
`TomMemoryExternalIdentityStore` for tests, and no default — see
[The linking table](#the-linking-table). `unlink` is the method that removes a
link, and it cascades into the token store: a provider credential never outlives
the link it was granted through.

### `TomOAuthTokenGrant`

One provider grant — `accessToken`, `refreshToken`, `tokenType`, `scope`,
`expiresAt`, `obtainedAt`. `expiresWithin` answers "will this still be valid when
the request arrives?", which is the question a caller actually has;
`fromTokenResponse` carries a previous grant's refresh token and scope forward,
because RFC 6749 §6 lets a provider omit them from a refresh response. `toString`
prints neither token.

### `TomOAuthTokenStore` / `TomPersistentOAuthTokenStore` / `TomExternalIdentityToken`

Where a grant lives, keyed `(issuer, subject)`. `resolve()` answers `null` when
no store is installed, which is the ordinary and safe state — nothing can be
written where there is nowhere to write it. `TomPersistentOAuthTokenStore` writes
the grant encrypted into `tom_external_identity_token`;
`TomMemoryOAuthTokenStore` is for tests and bring-up. See
[Delegated access](#delegated-access-the-providers-tokens).

### `TomOAuthServer`

The `/oauth/*` endpoints. It carries no login logic of its own: the callback
resolves the pending record for its context and calls
`TomAuthenticationServer.authenticateExternal`.

### `TomExternalProvider` / `TomExternalRoleMapping` / `applyExternalRoles`

The protocol-neutral half of external identity. `TomExternalProvider` is what
`TomOAuthProviderConfig` and `TomSamlProviderConfig` share, and what
`TomOAuthExchange.provider` is typed by. `TomExternalRoleMapping` reads
`groupsClaim`, `roleMapping` and `defaultRoles`, and `applyExternalRoles` adds
the roles it grants to the session's principal on every login. See
[Claim mapping: groups to roles](#claim-mapping-groups-to-roles).
`TomExternalTenancyMapping` reads `tenantClaim`, `organizationClaim` and
`organizationParameter`; `tenantIn` and `organizationIn` answer the tenant and
organization a token names, refusing a configured claim that is missing. See
[Claim mapping: tenant and organization](#claim-mapping-tenant-and-organization).

### `TomSamlProviders` / `TomSamlProviderConfig` / `TomSamlIdpMetadata` / `TomSamlCertificates`

SAML provider configuration as data, read from `saml.providers`. `load` fetches
each `metadataUrl` and parses it into `TomSamlIdpMetadata`; `TomSamlCertificates`
reads the certificates and keys the configuration names. See
[SAML 2.0 identity providers](#saml-20-identity-providers).

### `TomSamlFlow` / `TomSamlResponseValidator`

The three legs of a SAML login — `beginAuthorization`, `acceptResponse`,
`completeAuthorization` — over the pending-authorization store the OAuth flow
uses, and `metadataFor`, this server's metadata. The validator holds every check
a response must pass. See [The SAML flow has three legs](#the-saml-flow-has-three-legs).

### `TomXmlSignatureVerifier` / `TomExclusiveCanonicalizer` / `TomXmlDsig` / `TomSamlNames`

XML Signature verification in exactly the profile identity providers use, over
Exclusive XML Canonicalization, and the identifiers both protocols' XML is
written in. See [Security notes](#security-notes).

### `TomSamlXml` / `TomSamlMessageKind` / `TomSamlRedirectBinding`

`TomSamlXml.parse` is the one hardened parse of a SAML message, as a
`TomSamlMessageKind` (`request`: `SAMLRequest`, `saml.request.*`; `response`:
`SAMLResponse`, `saml.response.*`), `deflated` for the HTTP-Redirect binding,
with the accepted root elements; `parseXml` reads text already decoded.
`TomSamlRedirectBinding` encodes a message into its query (`encode`, signed
with an RSA or P-256 key), reads it back (`read`, `parameter`, `rawParameters`,
`isSigned`) and verifies its signature (`verifySignature`). See [Security
notes](#security-notes).

### `TomSamlIdentityProvider` / `TomSamlIdentityProviderMetadata` and their hooks

The SAML identity provider as a protocol feature, its metadata builder, its
single sign-on service (`TomSamlSingleSignOn`, `TomSamlSignOnResponse`,
`TomSamlStatus`, `TomSamlStatusRefusal`, `TomSamlAuthnContext`,
`TomSamlNameIds`, the error pages and the NameID secrets), and
the hooks it runs on — the service-provider registry, the switch, the
settings, the signing keys, the audit sink, the rate-limit classes, the user
sign-in, the claims and the sessions' sign-ons. See [The SAML identity
provider](#the-saml-identity-provider).

### `TomSamlTenantKeys` / `TomSamlKeyPair` / `TomSelfSignedCertificate` / `TomXmlEncryption`

A tenant's SAML identity-provider signing key and service-provider key in its
tenant key store, with their self-signed certificates and the overlapping
roll-over; XML Encryption of assertions. See [SAML keys per
tenant](#saml-keys-per-tenant) and [Encrypted assertions](#encrypted-assertions).

### `TomSamlService` / `TomSamlServer`

`POST /saml/acs` — the identity provider's form post, answered with a `303` to
the application's page — and `GET /saml/metadata/<providerId>`. Both public: the
signed response is the credential, and metadata is published by design.

### `TomSamlException`

A SAML message, configuration value or signature that cannot be used.
`clientThrow` is `false` unless the key is one a client acts on; what failed in a
response is the operator's business. See [SAML failure keys](#saml-failure-keys).

### `TomJwtSigning` / `TomJwtKey` / `TomJwtSigningKey` / `TomJwtAlgorithm`

`TomJwtSigning` is the process's token signing: `algorithm`, `keys` (the
signing key's public half first, then the retired keys), `signingKeyId`,
`canSign`, `issuer` and `audience`, with `keyFor(kid)` for the verifier,
`jwks` for the published set and `requireSigning()` for the issuer.
`TomJwtSigning.current` is what `installJwtSigning` installed — or, in a
process that never ran a server boot, HS256 with the `TomJwtConfiguration`
default secret and issuer `tom`. `TomJwtKey` is one verification key under its
thumbprint id, `TomJwtSigningKey` a private key with its public half, and
`TomJwtAlgorithm` the three algorithms. `TomJwtKeyException` reports a key or
setting that cannot be used. See [The signing keys](#the-signing-keys).

### `TomJwe` / `TomApplicationEncryptionKeys`

JSON Web Encryption and the applications' encryption keys. See [Encrypted
tokens for applications](#encrypted-tokens-for-applications).

### `TomJwksService` / `TomJwksServer`

The JSON Web Key Set at `GET /.well-known/jwks.json`, public, cacheable for
`TomJwksServer.cacheFor` (five minutes), and `404` under HS256. See
[The JSON Web Key Set](#the-json-web-key-set).

### `TomScimProvisioning` / `TomScimApi` / `TomScimServer`

`TomScimProvisioning` is the installed SCIM service, the secrets that may call
it (held as SHA-256 digests, compared in constant time) and the published
`baseUrl`. `install` enables SCIM and claims `pathPrefix` (`/scim/v2/`) in
`TomEndpointCredentials`; `reset` undoes both; `current` is the installed one;
`fromConfiguration` reads `scim.bearerTokens`, each tenant's
`scim.tenants.<id>.bearerTokens` and `scim.baseUrl`; `tenants` names the tenants
with secrets of their own. Inside a tenant only that tenant's secrets admit.
`TomScimApi` declares the seventeen endpoints and `TomScimServer` answers them.
See [Enabling SCIM](#enabling-scim) and [The SCIM endpoints](#the-scim-endpoints).

### `TomScimService`

The SCIM service provider independent of HTTP: `create`, `get`, `list`,
`replace`, `patch` and `delete` over users and groups, the discovery
documents `serviceProviderConfig`, `resourceTypes`, `resourceType` and
`schemas`, and the `revoke` hook a deprovisioning change calls. Pages are
`defaultCount` (100) by default and at most `maxCount` (200). See
[Deprovisioning revokes access](#deprovisioning-revokes-access).

### `TomScimResource` / `TomScimResourceType` / `TomScimSchemas`

One stored resource — `id`, `type`, the client-managed `document`, `created`,
`lastModified`, `version` — with `name`, `nameKey`, `externalId`, `active` and
the case-insensitive `attribute` lookup. `TomScimResourceType` is `user` or
`group`; `TomScimSchemas` the URNs.

### `TomScimStore` / `TomMemoryScimStore` / `TomSqlScimStore`

Where resources are kept. The memory store is per process, partitioned by the
tenant in context; the SQL store keeps them in `tom_scim_resource` — a tenant table
placed for the tenant in context on every call (`TomFrameworkTable.placed`),
over a data source name (`named`) or object, with a `tenant` column every
statement filters on — declared by `scimResourceTable(table)` and named
by default from `defaultScimResourceTable`, with `scimResourceTableDdl(table)`
its `CREATE TABLE`. See
[Where provisioned resources are kept](#where-provisioned-resources-are-kept).

### `TomScimFilter` / `TomScimPath`

The filter language and the PATCH attribute path, one grammar for both:
`TomScimFilter.parse` (`scim.invalid_filter`) yields a `TomScimAnd`,
`TomScimOr`, `TomScimNot`, `TomScimValuePath` or `TomScimComparison`, and
`TomScimPath.parse` (`scim.invalid_path`) a path. `scimValues`, `scimLookup`
and `scimKeyOf` read a JSON document the case-insensitive way SCIM attributes
are read. See [What is supported](#what-is-supported).

### `TomScimIdentityDirectory`

Single sign-on over the provisioned users: `null` for an account not
provisioned, a principal with roles from its groups for an active one, and
`login.error.scim.inactive` for a deactivated one. See
[Single sign-on over provisioned accounts](#single-sign-on-over-provisioned-accounts).

### `TomScimException`

A SCIM request that cannot be served, carrying its `status` and `scimType`;
`toJson` is the SCIM error body. `clientThrow` is `true`. See
[SCIM error keys](#scim-error-keys).

### `TomApiKeys` / `TomServiceAccount` / `TomApiKey`

Service accounts and the API keys they authenticate with. `TomApiKeys` —
`install`, `reset`, `current`; `saveAccount`, `issue`, `rotate`, `revoke`,
`keysOf`; `authenticate`, which the request pipeline calls for an `X-API-Key`
header; `hashSecret`; and the constants `header`, `prefix`, `lookupCacheName`,
`lookupCacheSeconds` and `touchInterval`. `TomServiceAccount` carries
`withDisabled` and `withRoles`; `TomApiKey` carries `isLiveAt` and `copyWith`.
`TomIssuedApiKey` is a key as issued and `TomApiKeyIdentity` the key a request
authenticated with. `TomApiKeyException` is every refusal. See
[Service Accounts and API Keys](#service-accounts-and-api-keys).

### `TomApiKeyStore` / `TomMemoryApiKeyStore` / `TomSqlApiKeyStore`

Where accounts and key records live. The memory store is per process; the SQL
store keeps them in `tom_service_account` and `tom_api_key`, declared by
`serviceAccountTable(table)` and `apiKeyTable(table)` and named by default from
`defaultServiceAccountTable` and `defaultApiKeyTable`, and reads them back as
`TomServiceAccountRow` and `TomApiKeyRow`. See
[Where accounts and keys live](#where-accounts-and-keys-live).

### `TomSessionCookie` / `TomSameSite` / `TomSessionCookieException`

Browser sessions in a cookie. `TomSessionCookie` — `configure`, `current`,
`configurationKey`; `attach`, `clear`, `tokenOf`, `cookiesOf` and `checkCsrf`;
the settings `name`, `csrfCookieName`, `csrfHeader`, `path`, `domain`,
`sameSite` and `secure`. `TomSameSite` is the cookies' `SameSite` attribute,
and `TomSessionCookieException` both refusals. See
[Browser Sessions in a Cookie](#browser-sessions-in-a-cookie).

## Status and Limitations

- **A renewal without a principal resolver re-issues the grants of the token
  presented.** The server keeps no copy of a principal's grants with its
  session, so unless `globalSettingSessionPrincipalResolver` reads them
  afresh, a renewal re-issues what the presented token carries — and refuses
  a token issued before the user's grants were revoked.
  <!-- pinned: test/authentication_sessions_test.dart › AS-3: a refresh renews the pair and rotates the token; a reused refresh token revokes the family and the next request is refused -->

- **`TomDummyAuthenticationService` is for scaffolding only** — it grants any
  non-`GUEST` login. Replace it before any test or production use.
  <!-- pinned: test/authentication_test.dart › authenticates any non-GUEST user -->
- **Four second-factor mechanisms ship**: `TomTotp2FAService` (authenticator
  app), `TomWebAuthn2FAService` (passkeys), and `TomEmailCode2FAService` and
  `TomSmsCode2FAService` (delivered codes). Anything else remains
  application-supplied — the mechanism set is open by design, and adding one
  needs no change here (see
  [Writing your own mechanism](#writing-your-own-mechanism)).
  <!-- unpinned: absence — further mechanisms are application-supplied; the set is open -->
- **The delivered-code factors have no shipped client panel.** `tom_core_flutter`
  ships the TOTP and passkey client mechanisms only. A deployment that offers `email` or `sms`
  codes writes and registers the client mechanism — a code field and an
  enrolment confirm step — and until it does, the client's enrolment chooser
  leaves the key out. For SMS that is deliberate: it is the weakest common
  factor and the dearest to run, so registering its panel is the deployment's
  explicit step, on top of installing an SMS service.
  <!-- unpinned: decision — no SMS or email client panel ships; the deployment registers one -->
- **The send pace is per address, not per principal.** A user is limited by
  each address they have, one run per channel — so a principal with both email
  and SMS enrolled can receive one escalating run on each. The pace bounds what
  any one inbox or phone receives, which is what flooding and SMS pumping cost;
  a per-principal budget across channels is not kept. And the default limiter
  is per process, so a cluster without a shared one paces per node.
  <!-- unpinned: decision — send pace keyed by channel and address -->
- **Passkey attestation is not verified.** The server requests attestation
  `none` and does not check a statement that arrives anyway, so it cannot admit
  only certified hardware keys. That is the trust model consumer passkeys
  expect; a deployment that needs an authenticator allow-list verifies the
  attestation statement itself. See [Passkeys (WebAuthn)](#passkeys-webauthn).
  <!-- unpinned: decision — attestation none; the server trusts what a credential signs -->
- **Two policies ship, and neither is a component.** `TomPrincipalFlag2FAPolicy`
  is the default and `TomRole2FAPolicy` is installed by hand. Neither carries
  `@TomComponent`, so a deployment that adds a dependency does not silently
  acquire a 2FA requirement; anything richer than "per role" or "per principal
  flag" is a `Tom2FAPolicy` the deployment writes.
  <!-- unpinned: decision — neither policy is a component, so a dependency adds no 2FA requirement -->
- **No enrolment store is installed by default**, deliberately.
  `Tom2FAEnrolmentStore.resolve()` returns `null` rather than an empty store,
  because "nobody tracks enrolments here" and "this user has enrolled nothing"
  must lead to different logins — see [Enrolment](#enrolment). A deployment
  installs `TomPersistent2FAEnrolmentStore` (and runs the DDL in
  `TomUserTwoFactorEnrolment.createTableSql`) to switch enrolment on.
  <!-- pinned: test/two_factor_test.dart › resolve returns null when no store is installed -->
- **The grace count is per process unless a deployment stores it.**
  `TomRole2FAPolicy` counts its budget down through `Tom2FAGraceStore`, and the
  default store is a map in this process — so a restart or a second node starts
  the count again. That lengthens a budget and never shortens it, which is why
  it is an acceptable default; a deployment that wants the count to survive
  implements the store against its own user data. The framework ships no table
  for it: the count is a fact about a user, and this package has no user table.
  <!-- unpinned: decision — the in-process default store is deliberate; a deployment stores the count itself -->
- **A delivered code's transport is not retried.** Delivery is synchronous and
  a failure fails the login, because a code that outlives its challenge is worse
  than none. The retry is the user asking for a new code. A deployment whose
  relay is unreliable therefore sees failed logins rather than late ones — which
  is the intended trade, not an oversight.
  <!-- pinned: test/two_factor_delivered_code_test.dart › a delivery failure fails the login rather than prompting -->
- **The per-challenge attempt cap is per process by default.** The counter in
  the token bounds a cooperative client; what bounds an uncooperative one is
  `Tom2FAAttemptStore`, which records that an interim token has been answered
  and refuses the replay. The default store is a map in this process, so a
  clustered deployment gets the cap *per node* — finite, and larger than the
  challenge's own allowance by the node count. A deployment wanting the exact
  cap installs a store its nodes share. See [the attempt counter, and what makes
  it a bound](#the-attempt-counter-and-what-makes-it-a-bound).
  <!-- unpinned: decision — the in-process default store is deliberate; a cluster installs a shared one -->
- **`TomOAuthMemoryStateStore` is the default state store, and is per-process.**
  Pending authorizations live for ten minutes in one isolate's memory, which is
  correct for a single-node deployment and wrong behind a load balancer that may
  route the callback to a different node. That default is deliberate — a single
  node and a test suite need no database — but it is a default, not the only
  choice.
  <!-- pinned: test/oauth_test.dart › the state store defaults to memory when nothing selects one -->
- **A clustered deployment sets `oauth.stateStore.type: sql`** and gets
  `TomSqlOAuthStateStore` over the shared `tom_oauth_state` table, where an
  authorization begun on one node completes on any other and a state stays
  single-use under concurrent completions. What is *not* implemented is any
  other backing: there is no Redis or other cache-backed store, and a deployment
  wanting one implements the same three-method contract. See
  [Where pending authorizations live](#where-pending-authorizations-live).
  <!-- unpinned: absence — no backing beyond memory and SQL ships -->
- **The identity *store* has no default at all**, deliberately — see
  [The linking table](#the-linking-table). `TomPersistentExternalIdentityStore`
  needs `TomExternalIdentityLink.createTableSql`, shipped as
  `example/authentication/migrations/tenant/default/main/[3]-create_tom_external_identity.sql`.
  <!-- pinned: test/documented_limitations_test.dart › no identity store is installed by default -->
- **The framework retains no provider token unless a provider opts in.**
  `storeTokens` defaults to `false`, so a deployment that only wants "Sign in
  with …" never acquires a third-party credential. The grant is still handed to
  the caller on every exchange; what is opt-in is *storing* it. See
  [Delegated access](#delegated-access-the-providers-tokens).
  <!-- pinned: test/oauth_test.dart › a provider that did not opt in has nothing retained -->
- **A retained grant needs a `TomOAuthTokenStore` and its table.** Opting a
  provider in without installing a store retains nothing and logs it — the two
  halves are separate on purpose, so a deployment can hold its identity links in
  a table of its own and still let the framework hold credentials, or the
  reverse. `TomPersistentOAuthTokenStore` needs
  `TomExternalIdentityToken.createTableSql`, shipped as
  `example/authentication/migrations/tenant/default/main/[2]-create_tom_external_identity_token.sql`.
  <!-- unpinned: decision — opting in and installing a store are separate halves on purpose -->
- **Revocation reaches only providers that publish an endpoint.** `unlink`
  revokes through `revocationEndpoint` (RFC 7009) where a provider configures
  one; where it does not, the framework's copy of the grant is deleted and the
  credential remains valid at the provider until it expires or the user
  withdraws consent there. Nothing can be done about that from here — there is
  no address to call.
  <!-- pinned: test/oauth_test.dart › a provider with no revocation endpoint is not called -->
- **An encrypted SAML assertion needs a service-provider key.** An
  `EncryptedAssertion` is decrypted only with a service-provider key — the
  tenant's `saml-sp` key or the provider's `spSigningKeyFile`; a provider with
  neither refuses it with `saml.response.encrypted_unsupported`. The assertion
  must still be signed.
  <!-- pinned: test/saml_test.dart › carrying an encrypted assertion is refused -->
- **SAML login is service-provider initiated only.** A response must answer a
  request this server sent, so an unsolicited, identity-provider-initiated
  response is refused with `saml.response.wrong_request`. A portal tile starts at
  the application's login page instead.
  <!-- pinned: test/saml_test.dart › answering another request is refused -->
- **Single logout is not implemented**, for either protocol. Signing out of the
  application ends the framework session; it does not end the identity
  provider's, and the identity provider ending its session does not reach this
  server.
  <!-- unpinned: absence — no SAML SingleLogout or OIDC logout endpoint ships -->
- **Mapped roles are not persisted.** The roles a provider's `roleMapping`
  grants are applied to each session and written nowhere, so the identity
  provider stays their authority. A deployment that wants them stored reads
  `TomExternalIdentity.roles` in its directory.
  <!-- unpinned: decision — the framework owns no user store to write them to -->
- **SCIM is the subset identity providers use.** Bulk operations, sorting,
  `/Me`, `.search` and changing passwords are not implemented, and
  `ServiceProviderConfig` says so. See [What is supported](#what-is-supported).
  <!-- pinned: test/scim_test.dart › the service provider configuration states what is supported -->
- **An API key's lookup is cached per node for up to a minute.** `revoke` and
  `rotate` drop the cached record through `TomCacheInvalidator`; where that drop
  does not reach a node — no shared invalidation channel — the node serves the
  record it holds until the entry expires, at most `lookupCacheSeconds` later.
  <!-- unpinned: decision — a node caches key lookups rather than reading the store on every request -->
- **SCIM is the only directory protocol.** LDAP and Active Directory are not
  provided: an on-premises directory reaches this server through an identity
  provider that speaks SCIM, OpenID Connect or SAML.
  <!-- unpinned: absence — no LDAP or Active Directory connector ships -->

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | 7 of 89 files | `Future`, `FutureOr`, the `Timer` the server principal's renewal is scheduled on, the `Completer` that serialises a recovery code's spend per account, the `Timer` a tenant key-encryption key's background renewal runs on, and the zone that carries a SCIM request's actor and context |
| `dart:collection` | dart | `workload_identity_sign_in.dart` | `LinkedHashMap`, the workload-identity cache in insertion order, the oldest evicted first |
| `dart:convert` | dart | 64 of 89 files | `base64`, `base64Url`, `json`, `jsonDecode`, `jsonEncode`, `utf8` |
| `dart:ffi` | dart | `server_identity.dart` | `DynamicLibrary`, `Pointer`: libc's `chmod`, making the identity key file its owner's alone on an image without a chmod program |
| `dart:io` | dart | 8 of 89 files | `File`, reading the configured key and certificate files, writing an identity export and reading the IP location database; `InternetAddress`, parsing the addresses an IP location and an anonymizing-network list are looked up for; `ZLibCodec` and `RawZLibFilter`, deflating a SAML message for the redirect binding and inflating one within a size bound; `SocketException` and `HandshakeException`, a tenant key service that does not answer |
| `dart:math` | dart | 18 of 89 files | `Random`, `exp`, and `pow` / `min` for the send pace's doubling interval; `Random.secure` for the unusable signing key a verify-only server holds, for an API key's id and secret, for a device-key challenge, for a session's CSRF token, for a server-side session's id, cookie secret and refresh tokens, and for a pending sign-in's id |
| `dart:typed_data` | dart | 18 of 89 files | `Uint8List`, `ByteData`, `BytesBuilder` |
| `crypto` | package | 22 of 89 files | `sha256` and `sha512`, for the JWK thumbprint a key id is, the hashes of a server-side session's cookie secret and refresh token, the cache key of a workload's proof, the body digest a key-signed request signs, the API-key secret digest, the recovery-code digest, the SCIM bearer-secret digests, the PKCE code challenge, the key a one-time protocol entry is stored under, the SAML handoff-code digest and XML Signature digests, the persistent SAML NameID and its per-tenant secret (HMAC-SHA256), the hash of the POST binding's submitting script, the interim-token fingerprint an attempt store keys on, the delivered-code digest, and the WebAuthn RP id hash, client-data hash and user handle |
| `dart_jsonwebtoken` | package | 8 of 89 files | `jwt.JWT.verify`, `jwt.JWTAlgorithm`, `jwt.RSAPrivateKey` / `jwt.RSAPublicKey`, `jwt.ECPrivateKey` / `jwt.ECPublicKey`, `jwt.EdDSAPrivateKey` / `jwt.EdDSAPublicKey`, `jwt.SecretKey`, and `toJWK` for the published set; the PEM readers a tenant key is imported with; reading an application's RSA JWK |
| `ffi` | package | `server_identity.dart` | `Utf8`, `toNativeUtf8`, `malloc`: the path handed to `chmod` |
| `http` | package | `anonymizing_networks.dart`, `client_credentials.dart`, `oauth_flow.dart`, `oauth_id_token.dart`, `uam_guest_authentication.dart` | `http.dart`, `http.get`, `http.post`; `http.BaseClient`, through which a provider's key set is fetched over the OAuth transport; the guest rights' call to Tom UAM; `http.Client`, through which the anonymizing-network lists are fetched |
| `meta` | package | `tenant_kek_material.dart`, `tenant_key_encryption.dart`, `tenant_keys.dart` | `@immutable` on a tenant key's public description and on the key check |
| `pointycastle` | package | 14 of 89 files | RSA PKCS#1 v1.5 and ECDSA P-256 signing and verification for XML Signature and the redirect binding, ECDSA P-256 and RSA PKCS#1 v1.5 signature verification for passkeys, and the software authenticator's key generation and signing; deriving a signing key's public half; generating a tenant's RSA and P-256 keys; RSA-OAEP and AES-GCM / AES-CBC for XML Encryption and JWE |
| `shelf` | package | 20 of 89 files | `Request` and `Response` (a workload's `Authorization` header is read from the `Request`) — the SCIM endpoints read the raw request and answer in `application/scim+json`; `Response`, which the JSON Web Key Set and SAML metadata endpoints answer with directly to set their content type — and, for the key set, its cache header; the session cookie reads a request's `Cookie` header and adds `Set-Cookie` to a response; a key-signed request's header and path are read from the `Request` |
| `shelf_router` | package | `authorization_server.dart`, `saml_identity_provider.dart` | `Router`, on which the authorization server and the SAML identity provider mount their routes |
| `tom_core_cloud_credentials` | package | `oauth_id_token.dart`, `sql_authentication_stores.dart`, `workload_identity_sign_in.dart`, `workload_replay_guard_sql.dart` | `TomJsonWebKeySet` and `TomJsonWebKey`, which fetch, cache and verify with an OpenID Connect provider's keys; `TomWorkloadIdentityVerifier`, `TomWorkloadIdentity`, `TomWorkloadIdentityException`: the verified identities a workload is admitted by; `TomWorkloadReplayGuard` and `TomMemoryWorkloadReplayGuard`, the seam and default of the shared replay guard |
| `tom_core_kernel` | package | 80 of 89 files | `TomPrincipal`, `TomAccessControlDefinition`, `TomBearerAuthentication`, `TomServerJwtToken`, the 2FA wire types `Tom2FAChallenge` / `Tom2FAClaims` / `Tom2FAPendingEnrolment` / `Tom2FAEnrolmentClaims`, the `Tom2FAMethodDescriptor` every adaptor describes itself with, the `TomTotp` derivation primitives, `TomServerPrincipal` (the holder server self-login installs into), the wire types `TomAuthenticationMessage` / `TomAuthenticationResult`, `TomResilientClient` (the OAuth transport's client), and tom_crypto's `TomSignatures`, re-exported, which verifies a device key's signature. The 2FA types live there and not here because the server writes them and the client reads them |
| `tom_core_secrets` | package | `password_peppers.dart`, `server_identity.dart`, `tenant_key_encryption.dart` | `TomSecrets.substitute`, which resolves the `secret:` references among the pepper keys; `TomKeyEncryptionKey` and `TomKeyEncryptionKeyKinds`, a tenant's own key-encryption key and the factories that build it |
| `xml` | package | 8 of 89 files | `XmlDocument`, `XmlElement`, parsing SAML responses and metadata, and the node walk exclusive canonicalization is written over |
| `yaml` | package | `identity_export.dart` | `loadYaml`, reading an identity export's manifest (JSON or YAML) |
| [audit](audit.md) | module | 10 of 89 files | `TomAuditOutcome`, the outcome of a protocol event, and `TomAuditTrail.recordAction`, where `TomAuditTrailOidcAuditSink` records it; `TomAuditTrail.recordAction`, `TomAuditAction` and `TomAuditOutcome` — the record of a switch of the sign-in organization (`session.organizationSwitched`); `TomAuditTrail.record`, `TomAuditRecord` and `TomAuditActor`, the default record of a SCIM change; `TomAuditTrail.recordAction` with `TomAuditOutcome.denied`, the record of a blocked sign-in and a denied callout |
| [authorization](authorization.md) | module | `authentication_server.dart`, `identity_export.dart`, `token_endpoint.dart` | `TomAuthorizationCache.isRevoked`, which a session's renewal asks of the token it presents and the authorization server of an access token it reads; `TomPrincipalResourceGrant` and `TomPrincipalDelegation`, the rows the identity export reads |
| [cache](cache.md) | module | `api_keys.dart`, `scim_service.dart`, `sessions.dart`, `token_status_endpoints.dart`, `uam_guest_authentication.dart` | `TomCacheEpochs` and `TomCacheEpochTag`, the tenant's `rights` epoch a guest's cached rights are tagged with; `TomCacheInvalidator.endSession` and `revokeTenant`, which carry the end of a session or of a tenant's sessions to every node, and `revokeToken`, which carries an access token revoked at the revocation endpoint; `TomCacheInvalidator.revokePrincipal`, the default revocation a SCIM deprovisioning change calls; `TomCache` and `TomCacheManager` for the node's API-key lookup cache, and `TomCacheInvalidator.invalidateCacheEntry`, which drops a revoked or rotated key from it |
| [configuration](configuration.md) | module | 7 of 89 files | `TomBaseServerConfiguration` supplies the JWT fields `installJwtSigning` reads and the service-account fields `TomServiceCredential.fromConfiguration` reads; `isDevelopmentOrTestRuntime` decides whether the sample-key fallback is permitted; `TomServerConfigResourceProvider` and `TomConfigurationException` serve `TomPasswordPepperConfiguration` |
| [datasources](datasources.md) | module | 23 of 89 files | `TomPrimaryReads` (on the external-identity link and token, the second-factor enrolment, the tenant key and the session row, whose reads stay on the primary; `oauth_identity.dart`, `oauth_tokens.dart`, `two_factor_enrolment.dart`, `tenant_keys.dart`, `session_sql.dart`), `TomDataSource`, `TomDataSourceInfo`, `TomFrameworkTable` (the single declaration of `tom_oauth_state`, `tom_scim_resource`, `tom_service_account`, `tom_api_key`, `tom_key_challenge`, `tom_totp_step`, `tom_two_factor_attempt`, `tom_two_factor_send`, `tom_pending_sign_in`, `tom_workload_proof` and `tom_compromised_key`), `TomSchemaProvisioning` and `sqlInstant` / `parseSqlInstant` |
| [endpoints](endpoints.md) | module | 8 of 89 files | `TomScimApi` declares its seventeen routes with `@TomEndpoint` and `@TomPublicAccess`; `TomSamlService` binds the identity provider's form post as a `TomMultipartForm` and answers it with a `TomRedirect`; `TomOAuthServer` implements the kernel's `tomOAuthApi` through `@TomApiImplementation`, and `registerFrameworkApis()` registers the contract; `TomJwksService` declares its route with `@TomEndpoint` and `@TomPublicAccess`; the CSRF check admits an origin `TomCors` admits; `TomProtocolFeature`, which the authorization server and the SAML identity provider are |
| [file_storage](file_storage.md) | module | `anonymizing_networks.dart` | `TomBlobStore`, where the anonymizing-network lists are kept for every node to read |
| [little_things](little_things.md) | module | 35 of 89 files | `TomServerException`, the base of `TomLoginException`, `Tom2FAException`, `TomServerSelfLoginException`, `TomOAuthException`, `TomSamlException`, `TomScimException`, `TomSigningKeyException`, `TomJwtKeyException`, `TomApiKeyException`, `TomIdentityExportException`, `TomProtocolStateException`, `TomGuestRightsException`, `TomSessionCookieException`, `TomTenantKeyException`, `TomTenantKekException`, `TomJweException`, `TomSessionException` and `TomStepUpRequiredException` |
| [messaging](messaging.md) | module | `two_factor_delivered_code.dart` | `TomEmailService` and `TomSmsService` deliver the one-time codes, through `TomTemplatedMessageService.deliverNow` rather than the outbox. A deployment that registers neither can still run TOTP |
| [object_persistence](object_persistence.md) | module | 16 of 89 files | `TomExternalIdentityLink` and `TomUserTwoFactorEnrolment` are ordinary entities over `TomSqlDatasourceRepository`. Neither table is created by the framework; each entity carries its own `createTableSql` for a deployment's migration to run |
| [preferences](preferences.md) | module | `authentication_server.dart`, `identity_export.dart` | `TomUserPreferences`; `TomUserPreference` and its repository, the rows the identity export reads |
| [privacy](privacy.md) | module | `two_factor_enrolment.dart` | `TomDataSubject` and `TomPersonal`, which declare `TomUserTwoFactorEnrolment`'s principal and its hint to erasure, export and audit sealing |
| [ratelimit](ratelimit.md) | module | `authorization_server.dart`, `authorization_server_hooks.dart`, `saml_identity_provider.dart`, `saml_identity_provider_hooks.dart`, `sign_in_decisions.dart` | `TomRateLimits.enforce` and `TomRateLimitedException`, the authorization server's and the SAML identity provider's endpoints counted in their classes; `TomClientAddress` and the rate limits' trusted proxies, from which the sign-in policies read a request's address; `TomRateLimitOperation`, the operations `TomDefaultOidcRateLimitClasses` and `TomDefaultSamlRateLimitClasses` register |
| [resources](resources.md) | module | `two_factor_delivered_code.dart` | no user-facing text originates in this module |
| [server](server.md) | module | `scim_endpoints.dart` | `TomEndpointCredentials`, which `TomScimProvisioning.install` claims `/scim/v2/` in |
| [tenancy](tenancy.md) | module | 8 of 89 files | `TomTenantData`, so a purged tenant's API keys, service accounts and pending sign-ins are deleted; `TomTenancy.runFor`, under which a tenant issuer reads the tenant's keys, a tenant's sessions are read and ended, and its tenants, which a key set's path segment is checked against |
| [transactions](transactions.md) | module | `application_encryption_keys.dart`, `compromised_keys.dart`, `tenant_keys.dart` | `TomTransactionManager`: a tenant key's rotation runs in one transaction, the compromised-key and application-key tables are created outside the caller's, and an application's key is replaced in one |

- **Server** (this package): `TomServerChannel` carries the default self-login
  transport, and `TomServer` calls `loginAndInstall` before binding its socket;
  `TomServer.configureSecurity` installs `TomSessionCookie.current` from the
  `sessionCookie` key, and `tomDefaultAuthenticationMiddleware` reads the cookie
  and runs the CSRF check.
- **Bean Locator** (kernel): `Tom2FAPolicy` and `Tom2FAEnrolmentStore` are
  resolved by type through `TomBean`, which is what makes both of them
  swappable without a configuration key.
