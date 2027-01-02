# Tom Core Server API Reference: Authentication Module

Server-side login orchestration: reflection-discoverable adaptor markers, the
authentication-service contract, the data carried into a login attempt, the
two-pass second-factor flow, the JWT-issuing `TomAuthenticationServer`, the
token signing and verification keys with the JSON Web Key Set that publishes
them, the server's own self-login against an auth server, and single sign-on
against external identity providers over OAuth 2.0 / OpenID Connect and SAML
2.0, user provisioning over SCIM 2.0, service accounts authenticating with
API keys, and browser sessions held in an `HttpOnly` cookie with the CSRF check
they are held to.

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomAuthenticationAdaptor](#tomauthenticationadaptor)
  - [Tom2FAAdaptor](#tom2faadaptor)
  - [TomLoginException](#tomloginexception)
  - [Tom2FAException](#tom2faexception)
  - [TomAuthenticationData](#tomauthenticationdata)
  - [TomAuthenticationService](#tomauthenticationservice)
  - [Tom2FAContext](#tom2facontext)
  - [Tom2FAChallengeSpec](#tom2fachallengespec)
  - [Tom2FASubmission](#tom2fasubmission)
  - [Tom2FAService](#tom2faservice)
  - [Tom2FAPrerequisite](#tom2faprerequisite)
  - [Tom2FARegistry](#tom2faregistry)
  - [Tom2FARequirement](#tom2farequirement)
  - [Tom2FADecision](#tom2fadecision)
  - [Tom2FAPolicy](#tom2fapolicy)
  - [TomPrincipalFlag2FAPolicy](#tomprincipalflag2fapolicy)
  - [TomRole2FAPolicy](#tomrole2fapolicy)
  - [Tom2FAGraceAccounting](#tom2fagraceaccounting)
  - [Tom2FAGraceStore](#tom2fagracestore)
  - [TomMemory2FAGraceStore](#tommemory2fagracestore)
  - [Tom2FAEnrolment](#tom2faenrolment)
  - [Tom2FAEnrolmentOffer](#tom2faenrolmentoffer)
  - [Tom2FAEnrolmentSupport](#tom2faenrolmentsupport)
  - [Tom2FAEnrolmentState](#tom2faenrolmentstate)
  - [Tom2FAAttempt](#tom2faattempt)
  - [Tom2FAAttemptStore](#tom2faattemptstore)
  - [Tom2FAMemoryAttemptStore](#tom2famemoryattemptstore)
  - [TomSqlTwoFactorAttemptStore](#tomsqltwofactorattemptstore)
  - [TomPendingStep](#tompendingstep)
  - [TomPendingSignIn](#tompendingsignin)
  - [TomPendingSignInStore](#tompendingsigninstore)
  - [TomMemoryPendingSignInStore](#tommemorypendingsigninstore)
  - [TomSqlPendingSignInStore](#tomsqlpendingsigninstore)
  - [TomPendingSignInRow](#tompendingsigninrow)
  - [TomPendingSignIns](#tompendingsignins)
  - [TomSourceSecondFactors](#tomsourcesecondfactors)
  - [TomTotpStepStore](#tomtotpstepstore)
  - [TomMemoryTotpStepStore](#tommemorytotpstepstore)
  - [TomSqlTotpStepStore](#tomsqltotpstepstore)
  - [TomRecoveryCodes](#tomrecoverycodes)
  - [Tom2FASend](#tom2fasend)
  - [Tom2FASendLimiter](#tom2fasendlimiter)
  - [Tom2FAMemorySendLimiter](#tom2famemorysendlimiter)
  - [TomSqlTwoFactorSendLimiter](#tomsqltwofactorsendlimiter)
  - [TomTwoFactorSendRow](#tomtwofactorsendrow)
  - [Tom2FAEnrolmentStore](#tom2faenrolmentstore)
  - [TomMemory2FAEnrolmentStore](#tommemory2faenrolmentstore)
  - [Tom2FAEnrolmentLookup](#tom2faenrolmentlookup)
  - [Tom2FALocatedEnrolment](#tom2falocatedenrolment)
  - [TomUserTwoFactorEnrolment](#tomusertwofactorenrolment)
  - [TomUserTwoFactorEnrolmentRepository](#tomusertwofactorenrolmentrepository)
  - [TomPersistent2FAEnrolmentStore](#tompersistent2faenrolmentstore)
  - [TomTotpSecretResolver](#tomtotpsecretresolver)
  - [TomTotp2FAService](#tomtotp2faservice)
  - [TomDeliveredCode2FAService](#tomdeliveredcode2faservice)
  - [TomEmailCode2FAService](#tomemailcode2faservice)
  - [TomSmsCode2FAService](#tomsmscode2faservice)
  - [TomWebAuthn2FAService](#tomwebauthn2faservice)
  - [TomWebAuthnVerifier](#tomwebauthnverifier)
  - [TomWebAuthnRegisteredCredential](#tomwebauthnregisteredcredential)
  - [TomWebAuthnVerifiedAssertion](#tomwebauthnverifiedassertion)
  - [TomWebAuthnSoftwareAuthenticator](#tomwebauthnsoftwareauthenticator)
  - [TomPasskeySignIn](#tompasskeysignin)
  - [TomPasskeyCredential](#tompasskeycredential)
  - [TomPasskeyChallengeStore](#tompasskeychallengestore)
  - [TomMemoryPasskeyChallengeStore](#tommemorypasskeychallengestore)
  - [TomSqlPasskeyChallengeStore](#tomsqlpasskeychallengestore)
  - [TomSqlAuthenticationStores](#tomsqlauthenticationstores)
  - [TomPasskeyAuthenticationService](#tompasskeyauthenticationservice)
  - [TomDeviceKey](#tomdevicekey)
  - [TomDeviceKeyDirectory](#tomdevicekeydirectory)
  - [TomMemoryDeviceKeyDirectory](#tommemorydevicekeydirectory)
  - [TomKeyChallengeStore](#tomkeychallengestore)
  - [TomMemoryKeyChallengeStore](#tommemorykeychallengestore)
  - [TomSqlKeyChallengeStore](#tomsqlkeychallengestore)
  - [TomKeyChallengeCredential](#tomkeychallengecredential)
  - [TomKeyChallenge](#tomkeychallenge)
  - [TomKeyChallengeAuthentication](#tomkeychallengeauthentication)
  - [TomKeyChallengeAuthenticationService](#tomkeychallengeauthenticationservice)
  - [TomKeySignedRequests](#tomkeysignedrequests)
  - [TomRequestBody](#tomrequestbody)
  - [TomRequestAuthentication](#tomrequestauthentication)
  - [TomRequestAuthenticated](#tomrequestauthenticated)
  - [TomRequestAuthenticationRefused](#tomrequestauthenticationrefused)
  - [TomRequestAuthenticator](#tomrequestauthenticator)
  - [TomRequestAuthenticators](#tomrequestauthenticators)
  - [TomWorkloadIdentityCredential](#tomworkloadidentitycredential)
  - [TomWorkloadAdmission](#tomworkloadadmission)
  - [TomWorkloadIdentityPolicy](#tomworkloadidentitypolicy)
  - [TomWorkloadIdentityRule](#tomworkloadidentityrule)
  - [TomWorkloadIdentityRules](#tomworkloadidentityrules)
  - [TomWorkloadAdmitted](#tomworkloadadmitted)
  - [TomWorkloadIdentityAuthentication](#tomworkloadidentityauthentication)
  - [TomWorkloadIdentityAuthenticationService](#tomworkloadidentityauthenticationservice)
  - [TomWorkloadReplayGuards](#tomworkloadreplayguards)
  - [TomSqlWorkloadReplayGuard](#tomsqlworkloadreplayguard)
  - [TomPasswordPepperConfiguration](#tompasswordpepperconfiguration)
  - [TomAuthenticationInfo](#tomauthenticationinfo)
  - [TomDummyAuthenticationService](#tomdummyauthenticationservice)
  - [TomAuthenticationServer](#tomauthenticationserver)
  - [TomSignInOrganization](#tomsigninorganization)
  - [TomOrganizationFallback](#tomorganizationfallback)
  - [TomSignInOrganizations](#tomsigninorganizations)
  - [TomSignInOrganizationDirectory](#tomsigninorganizationdirectory)
  - [TomServiceCredential](#tomservicecredential)
  - [TomServiceLoginTransport](#tomservicelogintransport)
  - [TomServiceLoginResponse](#tomserviceloginresponse)
  - [TomHttpServiceLoginTransport](#tomhttpservicelogintransport)
  - [TomServerSelfLoginException](#tomserverselfloginexception)
  - [TomServerSession](#tomserversession)
  - [TomServerSelfLogin](#tomserverselflogin)
  - [TomOAuthException](#tomoauthexception)
  - [TomOAuthProvisioning](#tomoauthprovisioning)
  - [TomOAuthProviderConfig](#tomoauthproviderconfig)
  - [TomOAuthProviders](#tomoauthproviders)
  - [TomTenantProviderSets](#tomtenantprovidersets)
  - [TomOAuthPkce](#tomoauthpkce)
  - [TomOAuthAuthorizationState](#tomoauthauthorizationstate)
  - [TomOAuthStateStore](#tomoauthstatestore)
  - [TomOAuthMemoryStateStore](#tomoauthmemorystatestore)
  - [TomSqlOAuthStateStore](#tomsqloauthstatestore)
  - [TomOAuthStateRow](#tomoauthstaterow)
  - [TomOAuthStateStoreType](#tomoauthstatestoretype)
  - [TomOAuthStateStoreSettings](#tomoauthstatestoresettings)
  - [TomOAuthTokenTransport](#tomoauthtokentransport)
  - [TomHttpOAuthTokenTransport](#tomhttpoauthtokentransport)
  - [TomOAuthIdTokenVerifier](#tomoauthidtokenverifier)
  - [TomClientCredentialsGrant](#tomclientcredentialsgrant)
  - [TomExternalIdentity](#tomexternalidentity)
  - [TomOAuthExchange](#tomoauthexchange)
  - [TomUpstreamAuthentication](#tomupstreamauthentication)
  - [TomUpstreamSecondFactors](#tomupstreamsecondfactors)
  - [TomStaticUpstreamSecondFactors](#tomstaticupstreamsecondfactors)
  - [TomOAuthFlow](#tomoauthflow)
  - [TomOAuthTokenGrant](#tomoauthtokengrant)
  - [TomOAuthTokenStore](#tomoauthtokenstore)
  - [TomMemoryOAuthTokenStore](#tommemoryoauthtokenstore)
  - [TomExternalIdentityToken](#tomexternalidentitytoken)
  - [TomExternalIdentityTokenRepository](#tomexternalidentitytokenrepository)
  - [TomPersistentOAuthTokenStore](#tompersistentoauthtokenstore)
  - [TomExternalIdentityLink](#tomexternalidentitylink)
  - [TomExternalIdentityLinkRepository](#tomexternalidentitylinkrepository)
  - [TomExternalIdentityStore](#tomexternalidentitystore)
  - [TomPersistentExternalIdentityStore](#tompersistentexternalidentitystore)
  - [TomMemoryExternalIdentityStore](#tommemoryexternalidentitystore)
  - [TomOAuthCredential](#tomoauthcredential)
  - [TomExternalIdentityDirectory](#tomexternalidentitydirectory)
  - [TomOAuthAuthenticationService](#tomoauthauthenticationservice)
  - [TomOAuthServer](#tomoauthserver)
  - [TomExternalProvider](#tomexternalprovider)
  - [TomExternalRoleMapping](#tomexternalrolemapping)
  - [TomExternalTenancyMapping](#tomexternaltenancymapping)
  - [TomSamlException](#tomsamlexception)
  - [TomXmlDsig](#tomxmldsig)
  - [TomExclusiveCanonicalizer](#tomexclusivecanonicalizer)
  - [TomXmlSignatureVerifier](#tomxmlsignatureverifier)
  - [TomSamlMessageKind](#tomsamlmessagekind)
  - [TomSamlXml](#tomsamlxml)
  - [TomSamlRedirectBinding](#tomsamlredirectbinding)
  - [TomSamlNames](#tomsamlnames)
  - [TomSamlProviderConfig](#tomsamlproviderconfig)
  - [TomSamlCertificates](#tomsamlcertificates)
  - [TomSamlIdpMetadata](#tomsamlidpmetadata)
  - [TomSamlProviders](#tomsamlproviders)
  - [TomSamlFlow](#tomsamlflow)
  - [TomSamlResponseValidator](#tomsamlresponsevalidator)
  - [TomSamlService](#tomsamlservice)
  - [TomSamlServer](#tomsamlserver)
  - [TomJwtKeyException](#tomjwtkeyexception)
  - [TomJwtAlgorithm](#tomjwtalgorithm)
  - [TomJwtKey](#tomjwtkey)
  - [TomJwtSigningKey](#tomjwtsigningkey)
  - [TomJwtSigning](#tomjwtsigning)
  - [TomTenantKeyException](#tomtenantkeyexception)
  - [TomTenantKeyPurpose](#tomtenantkeypurpose)
  - [TomTenantKeyState](#tomtenantkeystate)
  - [TomTenantSigningKey](#tomtenantsigningkey)
  - [TomTenantSigningKeyRepository](#tomtenantsigningkeyrepository)
  - [TomTenantKeyInfo](#tomtenantkeyinfo)
  - [TomTenantKeyCheck](#tomtenantkeycheck)
  - [TomTenantKeyMaterial](#tomtenantkeymaterial)
  - [TomTenantKeys](#tomtenantkeys)
  - [TomTenantEmergencyKey](#tomtenantemergencykey)
  - [TomTenantKekException](#tomtenantkekexception)
  - [TomTenantKekReference](#tomtenantkekreference)
  - [TomTenantKekRecord](#tomtenantkekrecord)
  - [TomTenantKekStore](#tomtenantkekstore)
  - [TomMemoryTenantKekStore](#tommemorytenantkekstore)
  - [TomTenantKekRow](#tomtenantkekrow)
  - [TomTenantKekRowRepository](#tomtenantkekrowrepository)
  - [TomSqlTenantKekStore](#tomsqltenantkekstore)
  - [TomTenantKekStatus](#tomtenantkekstatus)
  - [TomTenantKekUnavailable](#tomtenantkekunavailable)
  - [TomTenantKekCheck](#tomtenantkekcheck)
  - [TomTenantKekReturn](#tomtenantkekreturn)
  - [TomTenantKeyEncryption](#tomtenantkeyencryption)
  - [TomTenantKekMaterialKind](#tomtenantkekmaterialkind)
  - [TomTenantKekMaterial](#tomtenantkekmaterial)
  - [TomTenantKekMaterialStore](#tomtenantkekmaterialstore)
  - [TomMemoryTenantKekMaterialStore](#tommemorytenantkekmaterialstore)
  - [TomTenantKekMaterialRow](#tomtenantkekmaterialrow)
  - [TomTenantKekMaterialRowRepository](#tomtenantkekmaterialrowrepository)
  - [TomSqlTenantKekMaterialStore](#tomsqltenantkekmaterialstore)
  - [TomCompromisedKeys](#tomcompromisedkeys)
  - [TomMemoryCompromisedKeys](#tommemorycompromisedkeys)
  - [TomSqlCompromisedKeys](#tomsqlcompromisedkeys)
  - [TomCompromisedKeyRow](#tomcompromisedkeyrow)
  - [TomJwksService](#tomjwksservice)
  - [TomJwksServer](#tomjwksserver)
  - [TomTenantTokenSigning](#tomtenanttokensigning)
  - [TomTenantIssuers](#tomtenantissuers)
  - [TomSessionSigningKey](#tomsessionsigningkey)
  - [TomSessionSigningKeys](#tomsessionsigningkeys)
  - [TomTenantJwksService](#tomtenantjwksservice)
  - [TomTenantJwksServer](#tomtenantjwksserver)
  - [TomSamlKeyPair](#tomsamlkeypair)
  - [TomSamlTenantKeys](#tomsamltenantkeys)
  - [TomSelfSignedCertificate](#tomselfsignedcertificate)
  - [TomXmlEncryption](#tomxmlencryption)
  - [TomSamlIdentityProvider](#tomsamlidentityprovider)
  - [TomSamlIdentityProviderMetadata](#tomsamlidentityprovidermetadata)
  - [TomSamlNameIdFormat](#tomsamlnameidformat)
  - [TomSamlEndpoint](#tomsamlendpoint)
  - [TomSamlServiceProvider](#tomsamlserviceprovider)
  - [TomSamlServiceProviderRegistry](#tomsamlserviceproviderregistry)
  - [TomMemorySamlServiceProviderRegistry](#tommemorysamlserviceproviderregistry)
  - [TomSamlIdentityProviderSwitch](#tomsamlidentityproviderswitch)
  - [TomStaticSamlIdentityProviderSwitch](#tomstaticsamlidentityproviderswitch)
  - [TomSamlIdentityProviderSettings](#tomsamlidentityprovidersettings)
  - [TomStaticSamlIdentityProviderSettings](#tomstaticsamlidentityprovidersettings)
  - [TomSamlSigningCredential](#tomsamlsigningcredential)
  - [TomSamlIdentityProviderKeys](#tomsamlidentityproviderkeys)
  - [TomTenantSamlIdentityProviderKeys](#tomtenantsamlidentityproviderkeys)
  - [TomStaticSamlIdentityProviderKeys](#tomstaticsamlidentityproviderkeys)
  - [TomSamlEvent](#tomsamlevent)
  - [TomSamlAuditSink](#tomsamlauditsink)
  - [TomAuditTrailSamlAuditSink](#tomaudittrailsamlauditsink)
  - [TomMemorySamlAuditSink](#tommemorysamlauditsink)
  - [TomSamlOperations](#tomsamloperations)
  - [TomSamlRateLimitClasses](#tomsamlratelimitclasses)
  - [TomDefaultSamlRateLimitClasses](#tomdefaultsamlratelimitclasses)
  - [TomSamlAuthenticationRequest](#tomsamlauthenticationrequest)
  - [TomSamlUserAuthentication](#tomsamluserauthentication)
  - [TomFixedSamlUserAuthentication](#tomfixedsamluserauthentication)
  - [TomSamlSignIn](#tomsamlsignin)
  - [TomSamlAccessCheck](#tomsamlaccesscheck)
  - [TomCallbackSamlUserAuthentication](#tomcallbacksamluserauthentication)
  - [TomSamlSubjectClaims](#tomsamlsubjectclaims)
  - [TomSamlClaimsProvider](#tomsamlclaimsprovider)
  - [TomMapSamlClaimsProvider](#tommapsamlclaimsprovider)
  - [TomSamlParticipant](#tomsamlparticipant)
  - [TomSamlParticipants](#tomsamlparticipants)
  - [TomMemorySamlParticipants](#tommemorysamlparticipants)
  - [TomSamlSingleSignOn](#tomsamlsinglesignon)
  - [TomSamlSignOnResponse](#tomsamlsignonresponse)
  - [TomSamlStatus](#tomsamlstatus)
  - [TomSamlStatusRefusal](#tomsamlstatusrefusal)
  - [TomSamlAuthnContext](#tomsamlauthncontext)
  - [TomSamlNameIds](#tomsamlnameids)
  - [TomSamlSignOnRefusal](#tomsamlsignonrefusal)
  - [TomSamlErrorPages](#tomsamlerrorpages)
  - [TomPlainTextSamlErrorPages](#tomplaintextsamlerrorpages)
  - [TomSamlNameIdSecrets](#tomsamlnameidsecrets)
  - [TomDerivedSamlNameIdSecrets](#tomderivedsamlnameidsecrets)
  - [TomSamlSingleLogout](#tomsamlsinglelogout)
  - [TomSamlLogoutMessages](#tomsamllogoutmessages)
  - [TomSamlCurrentSession](#tomsamlcurrentsession)
  - [TomJweException](#tomjweexception)
  - [TomJwe](#tomjwe)
  - [TomApplicationEncryptionKey](#tomapplicationencryptionkey)
  - [TomApplicationEncryptionKeys](#tomapplicationencryptionkeys)
  - [TomMemoryApplicationEncryptionKeys](#tommemoryapplicationencryptionkeys)
  - [TomSqlApplicationEncryptionKeys](#tomsqlapplicationencryptionkeys)
  - [TomApplicationEncryptionKeyRow](#tomapplicationencryptionkeyrow)
  - [TomServerIdentity](#tomserveridentity)
  - [TomServerIdentityKeyException](#tomserveridentitykeyexception)
  - [TomServerIdentityService](#tomserveridentityservice)
  - [TomServerIdentityServer](#tomserveridentityserver)
  - [TomScimSchemas](#tomscimschemas)
  - [TomScimResourceType](#tomscimresourcetype)
  - [TomScimException](#tomscimexception)
  - [TomScimResource](#tomscimresource)
  - [TomScimStore](#tomscimstore)
  - [TomMemoryScimStore](#tommemoryscimstore)
  - [TomSqlScimStore](#tomsqlscimstore)
  - [TomScimResourceRow](#tomscimresourcerow)
  - [TomScimPath](#tomscimpath)
  - [TomScimFilter](#tomscimfilter)
  - [TomScimAnd](#tomscimand)
  - [TomScimOr](#tomscimor)
  - [TomScimNot](#tomscimnot)
  - [TomScimValuePath](#tomscimvaluepath)
  - [TomScimComparison](#tomscimcomparison)
  - [TomScimService](#tomscimservice)
  - [TomScimProvisioning](#tomscimprovisioning)
  - [TomScimApi](#tomscimapi)
  - [TomScimServer](#tomscimserver)
  - [TomScimIdentityDirectory](#tomscimidentitydirectory)
  - [TomApiKeyException](#tomapikeyexception)
  - [TomServiceAccount](#tomserviceaccount)
  - [TomApiKey](#tomapikey)
  - [TomIssuedApiKey](#tomissuedapikey)
  - [TomApiKeyIdentity](#tomapikeyidentity)
  - [TomApiKeyStore](#tomapikeystore)
  - [TomMemoryApiKeyStore](#tommemoryapikeystore)
  - [TomApiKeys](#tomapikeys)
  - [TomSqlApiKeyStore](#tomsqlapikeystore)
  - [TomServiceAccountRow](#tomserviceaccountrow)
  - [TomApiKeyRow](#tomapikeyrow)
  - [TomSessionCookie](#tomsessioncookie)
  - [TomSameSite](#tomsamesite)
  - [TomSessionCookieException](#tomsessioncookieexception)
  - [TomKeyRecoveryCodes](#tomkeyrecoverycodes)
  - [TomOneTimeCodeSet](#tomonetimecodeset)
  - [TomSessionEndCause](#tomsessionendcause)
  - [TomSessionKind](#tomsessionkind)
  - [TomSessionClaims](#tomsessionclaims)
  - [TomAcr](#tomacr)
  - [TomAmr](#tomamr)
  - [TomSessionLimits](#tomsessionlimits)
  - [TomSessionSettings](#tomsessionsettings)
  - [TomSessionException](#tomsessionexception)
  - [TomSessionRecord](#tomsessionrecord)
  - [TomSessionStore](#tomsessionstore)
  - [TomMemorySessionStore](#tommemorysessionstore)
  - [TomOpenedSession](#tomopenedsession)
  - [TomRefreshedSession](#tomrefreshedsession)
  - [TomRefreshReuseGrace](#tomrefreshreusegrace)
  - [TomSessionEnded](#tomsessionended)
  - [TomLogoutTokenDelivery](#tomlogouttokendelivery)
  - [TomSessions](#tomsessions)
  - [TomStepUpRequiredException](#tomstepuprequiredexception)
  - [TomStepUp](#tomstepup)
  - [TomSessionKinds](#tomsessionkinds)
  - [TomSignInStage](#tomsigninstage)
  - [TomSignInAttempt](#tomsigninattempt)
  - [TomSignInDecision](#tomsignindecision)
  - [TomSignInAllowed](#tomsigninallowed)
  - [TomSignInBlocked](#tomsigninblocked)
  - [TomSignInSecondFactorRequired](#tomsigninsecondfactorrequired)
  - [TomSignInPolicy](#tomsigninpolicy)
  - [TomSignInPolicies](#tomsigninpolicies)
  - [TomIpLocationException](#tomiplocationexception)
  - [TomIpLocation](#tomiplocation)
  - [TomMmdbMetadata](#tommmdbmetadata)
  - [TomMmdbReader](#tommmdbreader)
  - [TomIpLocations](#tomiplocations)
  - [TomMmdbIpLocations](#tommmdbiplocations)
  - [TomAnonymizingNetworkKind](#tomanonymizingnetworkkind)
  - [TomAnonymizingNetworkSource](#tomanonymizingnetworksource)
  - [TomAnonymizingNetworkHit](#tomanonymizingnetworkhit)
  - [TomAnonymizingNetworkList](#tomanonymizingnetworklist)
  - [TomAnonymizingNetworks](#tomanonymizingnetworks)
  - [TomAddressSignals](#tomaddresssignals)
  - [TomCalloutStage](#tomcalloutstage)
  - [TomCalloutRequest](#tomcalloutrequest)
  - [TomCalloutAnswer](#tomcalloutanswer)
  - [TomCalloutAllowed](#tomcalloutallowed)
  - [TomCalloutDenied](#tomcalloutdenied)
  - [TomSignInCallouts](#tomsignincallouts)
  - [TomSessionRow](#tomsessionrow)
  - [TomSessionRowRepository](#tomsessionrowrepository)
  - [TomSqlSessionStore](#tomsqlsessionstore)
  - [TomKeyRecoveryCredential](#tomkeyrecoverycredential)
  - [TomKeyRecoverySignIn](#tomkeyrecoverysignin)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Sources: `lib/src/tomserver/authentication/authentication_server.dart`,
`lib/src/tomserver/authentication/identity_export.dart`,
`lib/src/tomserver/authentication/authorization_server.dart`,
`lib/src/tomserver/authentication/authorization_endpoint.dart`,
`lib/src/tomserver/authentication/token_endpoint.dart`,
`lib/src/tomserver/authentication/token_status_endpoints.dart`,
`lib/src/tomserver/authentication/logout_endpoint.dart`,
`lib/src/tomserver/authentication/authorization_server_hooks.dart`,
`lib/src/tomserver/authentication/protocol_state.dart`,
`lib/src/tomserver/authentication/uam_guest_authentication.dart`,
`lib/src/tomserver/authentication/scim_auth.dart`,
`lib/src/tomserver/authentication/server_identity.dart`,
`lib/src/tomserver/authentication/server_identity_endpoints.dart`,
`lib/src/tomserver/authentication/request_authenticators.dart`,
`lib/src/tomserver/authentication/workload_identity_sign_in.dart`,
`lib/src/tomserver/authentication/two_factor.dart`,
`lib/src/tomserver/authentication/two_factor_policy.dart`,
`lib/src/tomserver/authentication/two_factor_enrolment.dart`,
`lib/src/tomserver/authentication/two_factor_attempts.dart`,
`lib/src/tomserver/authentication/two_factor_totp_steps.dart`,
`lib/src/tomserver/authentication/two_factor_recovery_codes.dart`,
`lib/src/tomserver/authentication/sessions.dart`,
`lib/src/tomserver/authentication/session_sql.dart`,
`lib/src/tomserver/authentication/key_recovery_session.dart`,
`lib/src/tomserver/authentication/two_factor_send_limit.dart`,
`lib/src/tomserver/authentication/two_factor_delivered_code.dart`,
`lib/src/tomserver/authentication/two_factor_webauthn.dart`,
`lib/src/tomserver/authentication/webauthn_software_authenticator.dart`,
`lib/src/tomserver/authentication/passkey_sign_in.dart`,
`lib/src/tomserver/authentication/key_challenge_sign_in.dart`,
`lib/src/tomserver/authentication/key_challenge_sql.dart`,
`lib/src/tomserver/authentication/sql_authentication_stores.dart`,
`lib/src/tomserver/authentication/two_factor_totp_steps_sql.dart`,
`lib/src/tomserver/authentication/two_factor_attempts_sql.dart`,
`lib/src/tomserver/authentication/pending_sign_in.dart`,
`lib/src/tomserver/authentication/pending_sign_in_sql.dart`,
`lib/src/tomserver/authentication/two_factor_send_limit_sql.dart`,
`lib/src/tomserver/authentication/workload_replay_guard_sql.dart`,
`lib/src/tomserver/authentication/key_signed_requests.dart`,
`lib/src/tomserver/authentication/password_peppers.dart`,
`lib/src/tomserver/authentication/server_self_login.dart`,
`lib/src/tomserver/authentication/sign_in_organization.dart`,
`lib/src/tomserver/authentication/sign_in_decisions.dart`,
`lib/src/tomserver/authentication/ip_location.dart`,
`lib/src/tomserver/authentication/anonymizing_networks.dart`,
`lib/src/tomserver/authentication/oauth_provider.dart`,
`lib/src/tomserver/authentication/oauth_flow.dart`,
`lib/src/tomserver/authentication/oauth_id_token.dart`,
`lib/src/tomserver/authentication/client_credentials.dart`,
`lib/src/tomserver/authentication/oauth_state_sql.dart`,
`lib/src/tomserver/authentication/sql_oauth_state_store.dart`,
`lib/src/tomserver/authentication/oauth_identity.dart`,
`lib/src/tomserver/authentication/oauth_tokens.dart`,
`lib/src/tomserver/authentication/oauth_authentication_service.dart`,
`lib/src/tomserver/authentication/upstream_second_factor.dart`,
`lib/src/tomserver/authentication/oauth_endpoints.dart`,
`lib/src/tomserver/authentication/external_provider.dart`,
`lib/src/tomserver/authentication/saml_xml_signature.dart`,
`lib/src/tomserver/authentication/saml_provider.dart`,
`lib/src/tomserver/authentication/saml_flow.dart`,
`lib/src/tomserver/authentication/saml_endpoints.dart`,
`lib/src/tomserver/authentication/jwt_signing.dart`,
`lib/src/tomserver/authentication/jwt_keys.dart`,
`lib/src/tomserver/authentication/tenant_keys.dart`,
`lib/src/tomserver/authentication/compromised_keys.dart`,
`lib/src/tomserver/authentication/tenant_issuers.dart`,
`lib/src/tomserver/authentication/tenant_key_encryption.dart`,
`lib/src/tomserver/authentication/tenant_kek_material.dart`,
`lib/src/tomserver/authentication/saml_tenant_keys.dart`,
`lib/src/tomserver/authentication/self_signed_certificate.dart`,
`lib/src/tomserver/authentication/xml_encryption.dart`,
`lib/src/tomserver/authentication/saml_identity_provider.dart`,
`lib/src/tomserver/authentication/saml_identity_provider_hooks.dart`,
`lib/src/tomserver/authentication/saml_single_logout.dart`,
`lib/src/tomserver/authentication/saml_single_sign_on.dart`,
`lib/src/tomserver/authentication/jwe.dart`,
`lib/src/tomserver/authentication/application_encryption_keys.dart`,
`lib/src/tomserver/authentication/jwks_endpoint.dart`,
`lib/src/tomserver/authentication/scim_resource.dart`,
`lib/src/tomserver/authentication/scim_filter.dart`,
`lib/src/tomserver/authentication/scim_service.dart`,
`lib/src/tomserver/authentication/scim_sql.dart`,
`lib/src/tomserver/authentication/sql_scim_store.dart`,
`lib/src/tomserver/authentication/tenant_provider_sets.dart`,
`lib/src/tomserver/authentication/scim_endpoints.dart`,
`lib/src/tomserver/authentication/scim_directory.dart`,
`lib/src/tomserver/authentication/api_keys.dart`,
`lib/src/tomserver/authentication/sql_api_key_store.dart`,
`lib/src/tomserver/authentication/session_cookie.dart`.

The module orchestrates the server-side login flow. `TomAuthenticationServer`
receives a `TomAuthenticationMessage`, builds a `TomAuthenticationData` from it,
and delegates credential checking to a configured `TomAuthenticationService`
(the default `TomDummyAuthenticationService` accepts any non-`"GUEST"` user and
logs an error, for scaffolding only). On success the resolved
`TomAuthenticationInfo` (principal + access-control definition) is encoded into
two JWTs — an authentication token and an authorization token — inside the
returned `TomAuthenticationResult`. `TomLoginException` (a `TomServerException`)
is caught and turned into a failed result. `TomAuthenticationAdaptor`,
`Tom2FAAdaptor`, `TomAuthenticationService`, and `Tom2FAService` are
reflection-discoverable (`@tomReflector`) so a runtime can enumerate and route
to the registered adaptors.

Whether a login owes a second factor is `Tom2FAPolicy`'s answer, taken once per
login as a `Tom2FADecision` (a `Tom2FARequirement`, the permitted mechanism keys
in preference order, and any grace logins). `Tom2FAPolicy.resolve()` returns the
installed bean or the default `TomPrincipalFlag2FAPolicy`, which reads
`TomPrincipal.requires2FA` / `twoFactorType` and so reproduces the behaviour that
predates policies; `TomRole2FAPolicy` states a requirement per role and takes the
strictest match. `Tom2FADecision.offerableMechanisms` intersects the permitted
keys with `Tom2FARegistry.registeredTypes`, so a policy naming an unregistered
mechanism fails at the branch that decides the login rather than as a null
adaptor later. Registration therefore carries the whole weight of "can run",
which is why an adaptor that declares an unmet `Tom2FAPrerequisite` — a mailed
code in a deployment with no `TomEmailService` — is kept *out* of the registry
by the scan instead of being offered and failing mid-login. A policy that also
implements `Tom2FAGraceAccounting` is told when a grace login is spent.

Anything but `Tom2FARequirement.disabled` runs the login in two passes. Pass 1
asks the `Tom2FAService` registered in `Tom2FARegistry` for the chosen mechanism
to issue a `Tom2FAChallengeSpec`, and answers with an *interim* token carrying
the challenge — its client-visible half in the public claims (as the kernel's
`Tom2FAChallenge`), its server-only verification blob in the encrypted section.
`authenticatePass2` recovers the challenge from the presented bearer, hands the
submitted factor to the same adaptor as a `Tom2FASubmission`, and on success
re-issues the token pair without the challenge. Nothing is stored server-side
between the passes. `Tom2FAException` reports a mis-wired adaptor set and is
never client-facing.

A user who owes a factor but has none set up is branched into **enrolment**
instead. `Tom2FAEnrolmentStore` is where a principal's `Tom2FAEnrolment`s live;
`resolve()` on it is nullable **with no fallback**, and the three outcomes are
distinguished deliberately — `null` means no store is installed (the mechanism
stays the only authority on whether the user has a factor),
an empty list means a store is installed and this user has enrolled nothing
(branch into the offer), a non-empty list names what to challenge. Enrolment
itself is `Tom2FAEnrolmentSupport`, a contract separate from `Tom2FAService`
because not every mechanism can be set up through a login: `beginEnrolment`
returns a `Tom2FAEnrolmentOffer`, `confirmEnrolment` either yields the
`Tom2FAEnrolment` to store or throws. The pending setup rides in the interim
token as a `Tom2FAEnrolmentState` — offered types and attempt counter public,
the offer's server-only `enrolmentData` encrypted — so the round trip is as
stateless as the challenge one, and nothing is written until a confirmation
succeeds. `TomMemory2FAEnrolmentStore` and `TomPersistent2FAEnrolmentStore`
(over `TomUserTwoFactorEnrolment`, secrets encrypted at rest) ship; both also
implement `Tom2FAEnrolmentLookup`, which finds an enrolment by its id alone as a
`Tom2FALocatedEnrolment` — what a passkey sign-in without a username needs.

A TOTP code is single use: `TomTotpStepStore` records the time step each account
last signed in with (`TomMemoryTotpStepStore` by default, per process), and a
code is accepted only for a step above it (RFC 6238 §5.2). `TomRecoveryCodes`
makes, checks and spends a user's recovery codes — hashed, single use,
regenerated as a set — which answer a pending challenge for any mechanism
through `TomAuthenticationServer.authenticateRecoveryCode`.

Passkeys also sign in on their own (`TomPasskeySignIn`): a passkey registered
with a required resident key and user verification is discoverable, so
`beginPasskeySignIn` names no credential and asks for conditional mediation, and
`authenticatePasskey` hands the answer as a `TomPasskeyCredential` to a
`TomPasskeyAuthenticationService`, which spends the challenge
(`TomPasskeyChallengeStore`), finds the credential, verifies it with user
verification required and asks the deployment's `TomExternalIdentityDirectory`
for the account. The login completes without a second-factor challenge
(`TomAuthenticationInfo.secondFactorSatisfied`).

Devices sign in with their own keys (`TomKeyChallengeAuthentication`):
`beginKeyChallenge` issues a single-use challenge for a key id, recorded in a
`TomKeyChallengeStore` (in memory, or `TomSqlKeyChallengeStore` over
`tom_key_challenge`); the device signs it and `authenticateKeyChallenge` hands
the `TomKeyChallengeCredential` to a `TomKeyChallengeAuthenticationService`,
which spends the challenge, asks the application's `TomDeviceKeyDirectory` for
the `TomDeviceKey`, refuses an unknown or revoked one, verifies the signature
with tom_crypto's `TomSignatures` (Ed25519 built in; ML-DSA-65 and the
composite from package `tom_core_pqc`) and completes the login with the key's
tenant. `TomKeySignedRequests`, off until installed, accepts a request signed
with such a key instead of a session.

An application whose protocol carries its own credentials installs
`TomRequestAuthenticators`: the default authentication middleware asks them,
in order, about a request nothing else authenticated, and each answers null,
`TomRequestAuthenticated` (the request runs as its principal, in its tenant)
or `TomRequestAuthenticationRefused` (answered with its status and body before
any handler). `TomRequestBody` gives them the body without consuming it.

Workloads are admitted by their cloud identity
(`TomWorkloadIdentityAuthentication`): `tom_core_cloud_credentials`' verifiers
check an AWS, Google, Azure or Kubernetes proof, a `TomWorkloadIdentityPolicy`
(`TomWorkloadIdentityRules`) maps the identity to a principal and tenant, and
results are cached until the verification lapses. The provider is a request
authenticator for `Authorization: Workload <platform> <proof>`;
`authenticateWorkloadIdentity` signs a workload in through a
`TomWorkloadIdentityAuthenticationService`. A single-use proof — AWS's signed
request — is spent once across a cluster when its verifier is built with
`TomWorkloadReplayGuards.resolve()` and `TomSqlWorkloadReplayGuard` is
installed.

Four mechanisms ship. `TomWebAuthn2FAService` (passkeys) verifies a signature
by a key that never leaves the user's authenticator, against the origin the
browser reports — see its entry below. `TomTotp2FAService` (RFC 6238
authenticator app) needs no
delivery channel and stores nothing in `verificationData`, re-deriving its answer
from the shared secret. `TomEmailCode2FAService` and `TomSmsCode2FAService` are
*delivered* codes — both thin subclasses of `TomDeliveredCode2FAService`, which
generates a code, seals it as a salt plus a SHA-256 into `verificationData`,
sends it synchronously through the Messaging module's `TomEmailService` /
`TomSmsService`, and recognises it again with a constant-time compare. They are
the mechanisms that exercise the encrypted half of the challenge split, and they
also implement `Tom2FAEnrolmentSupport`: enrolling a delivered code means proving
the user can read what is sent to the destination. Because they need a
collaborator, they also implement `Tom2FAPrerequisite` — a deployment that
installed no `TomEmailService` never has `'email'` registered, and so is never
offered it.

`TomServerSelfLogin` covers the separate case of the deployment authenticating
*as itself*: it presents a `TomServiceCredential` over a
`TomServiceLoginTransport`, reconstructs the resulting principal, and installs
it as the server principal whose grants cap every user's. An unconfigured
deployment skips this silently; a configured one that fails raises
`TomServerSelfLoginException`.

Every token is signed and verified through `TomJwtSigning.current`, which
`installJwtSigning` builds from the server configuration at boot: the
`TomJwtAlgorithm` (RS256 by default, ES256, EdDSA or HS256), the `TomJwtSigningKey`
tokens are signed with, every `TomJwtKey` a token may be verified with, and the
issuer and audience every token carries. An asymmetric key's id (`kid`) is the
RFC 7638 thumbprint of its public JWK, so every server derives the same id from
the same key. `verifyBearerToken` checks the algorithm, the `kid`, the signature,
the issuer and the audience of an inbound token against that description.
`TomJwksService` publishes the public keys as a JSON Web Key Set at
`GET /.well-known/jwks.json`, so any JWT library or gateway verifies this
deployment's tokens without being handed a key. A misconfigured key or a server
that may only verify raises `TomJwtKeyException`.

With `TomTenantIssuers` installed, a tenant's tokens carry the tenant's own
issuer and audience and are signed with its own key from `TomTenantKeys`; a
token whose `iss` is a tenant's issuer is verified against that tenant's keys
only and must name the tenant; `TomTenantJwksService` publishes each tenant's
keys at `GET /t/<segment>/.well-known/jwks.json`. A key rotated in the store is
used and published without a restart. `TomSessionSigningKeys` makes a key for
one session alone, which signs and verifies there and is published nowhere.

External identity is one login over two protocols. `TomOAuthFlow` drives OAuth
2.0 / OpenID Connect providers — read from `oauth.providers`, with their
endpoints taken from the issuer's discovery document when a provider sets
`discovery: true` (`TomOAuthProviders.load`) — and, through its `saml` field, the
SAML 2.0 identity providers `TomSamlFlow` drives, read from `saml.providers`
(`TomSamlProviders.load`, which fetches each provider's metadata). Both provider
types implement `TomExternalProvider`, so `TomOAuthAuthenticationService` links,
provisions and maps roles the same way for either. `TomExternalRoleMapping`
turns a provider's group claim into Tom roles on every login, and
`applyExternalRoles` adds them to the session's principal. A SAML response is
verified by `TomSamlResponseValidator` over `TomXmlSignatureVerifier` and
`TomExclusiveCanonicalizer`; `TomSamlService` is its assertion consumer service
and metadata endpoint. Failures are `TomOAuthException` and `TomSamlException`.
The issuing side is `TomSamlIdentityProvider`, a protocol feature: each tenant
issuer's signed identity-provider metadata at `/t/<segment>/saml/metadata`, over
hooks with reference implementations — the registered service providers
(`TomSamlServiceProviderRegistry`), the per-tenant switch and settings, the
signing keys (`TomSamlIdentityProviderKeys`, the tenant key store by default),
the audit sink, the rate-limit classes, and the user sign-in, claims and
session sign-ons the single sign-on and single logout services use.

User provisioning is SCIM 2.0 (RFC 7643 and RFC 7644). `TomScimService` creates,
reads, queries, replaces, patches and deletes users and groups over a
`TomScimStore` — `TomMemoryScimStore`, or `TomSqlScimStore` over the
`tom_scim_resource` table `scimResourceTable` declares — and calls its `revoke`
hook (`TomCacheInvalidator.revokePrincipal` by default) for every user a
deprovisioning change takes access from. `TomScimFilter` and `TomScimPath` are
the filter and PATCH-path language. `TomScimApi` declares the seventeen
endpoints under `/scim/v2` and `TomScimServer` answers them, once a
`TomScimProvisioning` read from `scim.bearerTokens` is installed;
`TomScimIdentityDirectory` resolves a single sign-on login to the provisioned
account, with roles from its groups. Failures are `TomScimException`.

Service accounts are non-human callers with roles of their own
(`TomServiceAccount`) that authenticate with API keys in the `X-API-Key` header.
`TomApiKeys` issues a key once as a `TomIssuedApiKey` — `tomk.<keyId>.<secret>`,
with only the SHA-256 of the secret kept in the `TomApiKey` record — scopes it to
a subset of the account's roles, rotates and revokes it, and authenticates a
presented key into an authenticated principal and its `TomApiKeyIdentity`. The
records live in a `TomApiKeyStore`: `TomMemoryApiKeyStore`, or
`TomSqlApiKeyStore` over the `tom_service_account` and `tom_api_key` tables
`serviceAccountTable` and `apiKeyTable` declare. Failures are
`TomApiKeyException`.

A browser client can keep its access token in an `HttpOnly` cookie instead of
script-readable storage. `TomSessionCookie.attach` sets it — with a CSRF token
in a second, page-readable cookie — on the response that hands out the token,
and `clear` deletes both. When `TomSessionCookie.current` is installed, the
server's authentication middleware reads the token from a request that carries
no `Authorization` header and holds such a request to `checkCsrf`: a method
other than `GET`, `HEAD`, `OPTIONS` and `TRACE` must echo the CSRF cookie in
`X-CSRF-Token` and, when it carries an `Origin`, come from the server's own
origin or one `TomCors.current` admits — else `403`,
`authentication.csrf.rejected`. `TomSameSite` is the cookies' `SameSite`
attribute. `TomSessionCookie.configure` sets `current` from the `sessionCookie`
key and throws a `TomSessionCookieException` keyed
`authentication.session_cookie.config.invalid` for a value of the wrong shape.

With `TomSessions` installed every completed sign-in opens a server-side
session (`TomSessionRecord`, kept by a `TomSessionStore` — in memory or in
`tom_session`) whose `sid`, `auth_time`, `acr` and `amr` (`TomSessionClaims`)
its tokens carry; its cookie secret and refresh token are kept as hashes only.
`TomAuthenticationServer.refresh` rotates the refresh token on every use and
ends the session when a used one returns; `logout`, `TomSessions.end`,
`endAllFor` and `endAllForTenant` end sessions on every node with a
`TomSessionEndCause`, handed to a `TomLogoutTokenDelivery` with the application
sessions under them. `TomStepUp.require` raises the typed step-up demand,
answered by `beginStepUp`. A key-recovery session (`TomKeyRecoverySignIn`,
`TomKeyRecoveryCodes`) opens while a tenant's own key cannot be used, signs
with a key of its own and reaches only what `TomSessionKinds` allows it.

## Class Hierarchy

```text
TomServerException  (little_things)
    ├── TomLoginException
    ├── Tom2FAException
    ├── TomServerSelfLoginException
    ├── TomOAuthException
    ├── TomSamlException
    ├── TomScimException
    ├── TomSigningKeyException
    ├── TomSigningSelfTestException
    ├── TomJwtKeyException
    └── TomApiKeyException

TomJwksService  (@tomService, abstract)
    └── TomJwksServer  (@tomComponent, implements)

TomSamlService  (@tomService, abstract)
    └── TomSamlServer  (@tomComponent, implements)

TomExternalProvider  (abstract interface)
    ├── TomOAuthProviderConfig  (implements)
    └── TomSamlProviderConfig   (implements)

TomAuthenticationService  (abstract)
    ├── TomDummyAuthenticationService     (implements)
    └── TomOAuthAuthenticationService     (implements, delegates the rest)

TomOAuthStateStore  (abstract)
    ├── TomOAuthMemoryStateStore  (implements, per-process, the default)
    └── TomSqlOAuthStateStore     (implements, over tom_oauth_state, shared)

TomOAuthTokenTransport  (abstract)
    └── TomHttpOAuthTokenTransport  (implements)

TomClientCredentialsGrant

TomExternalIdentityStore  (abstract)
    ├── TomPersistentExternalIdentityStore  (implements)
    └── TomMemoryExternalIdentityStore      (implements)

TomOAuthTokenStore  (abstract, no default — unregistered means nothing is kept)
    ├── TomMemoryOAuthTokenStore      (implements)
    └── TomPersistentOAuthTokenStore  (implements, encrypted at rest)

TomExternalIdentityDirectory  (abstract, deployment-supplied)
    └── TomScimIdentityDirectory  (extends, over the SCIM-provisioned users)

TomScimApi  (@tomService, abstract)
    └── TomScimServer  (@tomComponent, implements)

TomScimStore  (abstract interface)
    ├── TomMemoryScimStore  (implements, per-process)
    └── TomSqlScimStore     (implements, over tom_scim_resource, shared)

TomScimFilter  (sealed)
    ├── TomScimAnd         (extends)
    ├── TomScimOr          (extends)
    ├── TomScimNot         (extends)
    ├── TomScimValuePath   (extends)
    └── TomScimComparison  (extends)

TomSqlDatasourceRepository<TomExternalIdentityLink, int>
    └── TomExternalIdentityLinkRepository  (extends)

TomSqlDatasourceRepository<TomExternalIdentityToken, int>
    └── TomExternalIdentityTokenRepository  (extends)

Tom2FAService  (@tomReflector, abstract)
    ├── TomTotp2FAService  (implements, @Tom2FAAdaptor('totp'),
    │                       + Tom2FAEnrolmentSupport)
    ├── TomWebAuthn2FAService  (implements, @Tom2FAAdaptor('webauthn'),
    │                           + Tom2FAEnrolmentSupport, + Tom2FAPrerequisite)
    └── TomDeliveredCode2FAService<S>  (implements, + Tom2FAEnrolmentSupport,
            │                           + Tom2FAPrerequisite)
            ├── TomEmailCode2FAService  (extends <TomEmailService>,
            │                            @Tom2FAAdaptor('email'))
            └── TomSmsCode2FAService    (extends <TomSmsService>,
                                         @Tom2FAAdaptor('sms'))

Tom2FAEnrolmentSupport  (abstract, mixed into an enrollable Tom2FAService)
    ├── TomTotp2FAService           (implements)
    ├── TomWebAuthn2FAService       (implements)
    └── TomDeliveredCode2FAService  (implements)

Tom2FAPrerequisite  (abstract, opt-in on an adaptor that needs a collaborator)
    ├── TomWebAuthn2FAService       (implements)
    └── TomDeliveredCode2FAService  (implements)

TomWebAuthnVerifier                 (abstract final, static checks)
TomWebAuthnRegisteredCredential     (value)
TomWebAuthnVerifiedAssertion        (value)
TomWebAuthnSoftwareAuthenticator    (test double)

Tom2FAAttemptStore  (abstract)
    ├── Tom2FAMemoryAttemptStore     (implements, per-process, the default)
    └── TomSqlTwoFactorAttemptStore  (implements, over tom_two_factor_attempt)

TomPendingSignInStore  (abstract interface)
    ├── TomMemoryPendingSignInStore  (implements, per-process, the default)
    └── TomSqlPendingSignInStore     (implements, over tom_pending_sign_in;
                                      also TomTenantData)

TomPendingSignIn        (value) — TomPendingStep (enum)
TomPendingSignInRow     (@tomReflector, @TomDbTable row type)
TomPendingSignIns       (abstract final: claim, window, ids)
TomSourceSecondFactors  (abstract interface, a bean)

Tom2FASendLimiter  (abstract)
    ├── Tom2FAMemorySendLimiter      (implements, per-process, the default)
    └── TomSqlTwoFactorSendLimiter   (implements, over tom_two_factor_send)

TomTwoFactorSendRow  (@tomReflector, the tom_two_factor_send row)

TomWorkloadReplayGuard  (abstract, tom_core_cloud_credentials)
    ├── TomMemoryWorkloadReplayGuard  (implements, per-process, the default)
    └── TomSqlWorkloadReplayGuard     (implements, over tom_workload_proof)

TomWorkloadReplayGuards  (abstract final, resolve)

TomTotpStepStore  (abstract)
    ├── TomMemoryTotpStepStore  (implements, per-process, the default)
    └── TomSqlTotpStepStore     (implements, over tom_totp_step)

TomRecoveryCodes  (abstract final, static)

TomPasskeySignIn  (abstract final, static)
TomPasskeyCredential  (value, the credential of a passkey login)

TomPasskeyChallengeStore  (abstract)
    ├── TomMemoryPasskeyChallengeStore  (implements, per-process, the default)
    └── TomSqlPasskeyChallengeStore     (implements, over tom_key_challenge, kind passkey)

TomSqlAuthenticationStores  (installs the five shared stores)

TomAuthenticationService  (abstract)
    └── TomPasskeyAuthenticationService  (implements, wraps a delegate)

TomDeviceKey  (value, a key the application's directory answers)
TomDeviceKeyDirectory  (abstract, the application's)
    └── TomMemoryDeviceKeyDirectory  (implements, a map)
TomKeyChallengeStore  (abstract)
    ├── TomMemoryKeyChallengeStore  (implements, per-process, the default)
    └── TomSqlKeyChallengeStore     (implements, over tom_key_challenge)
TomKeyChallengeCredential  (value, the credential of a device-key login)
TomKeyChallenge  (value, an issued challenge)
TomKeyChallengeAuthentication  (abstract final, static)
TomAuthenticationService  (abstract)
    └── TomKeyChallengeAuthenticationService  (implements, wraps a delegate)
TomKeySignedRequests  (installed process-wide)
TomRequestBody  (final, read once, handed on)
TomRequestAuthentication  (sealed)
    ├── TomRequestAuthenticated  (final)
    └── TomRequestAuthenticationRefused  (final)
TomRequestAuthenticator  (abstract, the application's)
TomRequestAuthenticators  (abstract final, static, installed process-wide)

TomPasswordPepperConfiguration  (abstract final, static)

Tom2FAPolicy  (abstract)
    ├── TomPrincipalFlag2FAPolicy  (implements, const, the default)
    └── TomRole2FAPolicy           (implements)

Tom2FAGraceAccounting  (abstract, second interface on a policy that counts grace)

Tom2FAEnrolmentStore  (abstract)
    ├── TomMemory2FAEnrolmentStore      (implements, + Tom2FAEnrolmentLookup)
    └── TomPersistent2FAEnrolmentStore  (implements, + Tom2FAEnrolmentLookup)

Tom2FAEnrolmentLookup  (abstract, second interface on a store)
Tom2FALocatedEnrolment  (value)

TomSqlDatasourceRepository<TomUserTwoFactorEnrolment, int>
    └── TomUserTwoFactorEnrolmentRepository  (extends)

TomServiceLoginTransport  (abstract)
    └── TomHttpServiceLoginTransport  (extends)

TomAuthenticationAdaptor   (@tomReflector, standalone)
TomSignInOrganization      (standalone, immutable)
TomOrganizationFallback    (enum)
TomSignInOrganizations     (standalone, immutable)
TomSignInOrganizationDirectory (abstract interface)
Tom2FAAdaptor              (@tomReflector, standalone)
Tom2FAContext              (standalone)
Tom2FAChallengeSpec        (standalone)
Tom2FASubmission           (standalone)
Tom2FARegistry             (standalone, statics only)
Tom2FARequirement          (enum)
Tom2FADecision             (standalone, immutable)
Tom2FAEnrolment            (standalone, immutable)
Tom2FAEnrolmentOffer       (standalone, immutable)
Tom2FAEnrolmentState       (standalone, immutable)
TomUserTwoFactorEnrolment  (@tomReflector, @TomDbTable entity)
TomAuthenticationData      (@tomReflector, standalone)
TomAuthenticationInfo      (standalone)
TomAuthenticationServer    (@tomReflector, standalone)
TomServiceCredential       (standalone)
TomServiceLoginResponse    (standalone)
TomServerSelfLogin         (standalone, statics only)
TomOAuthProvisioning       (enum)
TomOAuthProviderConfig     (standalone, immutable)
TomOAuthProviders          (standalone, immutable)
TomTenantProviderSets<T>   (standalone)
TomOAuthPkce               (standalone, immutable)
TomOAuthAuthorizationState (standalone, immutable)
TomOAuthStateRow           (@tomReflector, @TomDbTable row type)
TomOAuthStateStoreType     (enum)
TomOAuthStateStoreSettings (standalone, immutable)
TomExternalIdentity        (standalone, immutable)
TomOAuthExchange           (standalone, immutable)
TomOAuthFlow               (standalone, immutable)
TomOAuthTokenGrant         (standalone, immutable)
TomExternalIdentityLink    (@tomReflector, @TomDbTable entity)
TomExternalIdentityToken   (@tomReflector, @TomDbTable entity)
TomOAuthCredential         (standalone, immutable)
TomOAuthServer             (@tomReflector, @TomApiImplementation)
TomExternalRoleMapping     (standalone, immutable)
TomExternalTenancyMapping  (standalone, immutable)
TomSamlProviders           (standalone, immutable)
TomSamlIdpMetadata         (standalone, immutable)
TomSamlFlow                (standalone)
TomSamlResponseValidator   (standalone, immutable)
TomXmlSignatureVerifier    (standalone, immutable)
TomSamlMessageKind         (enum)
TomSamlXml                 (abstract final, statics only)
TomSamlRedirectBinding     (abstract final, statics only)
TomSamlNames               (abstract final, constants)
TomXmlDsig                 (abstract final, constants)
TomSamlCertificates        (abstract final, statics only)
TomExclusiveCanonicalizer  (abstract final, statics only)
TomJwtAlgorithm            (enum)
TomJwtKey                  (standalone, immutable)
TomJwtSigningKey           (standalone, immutable)
TomJwtSigning              (standalone, statics hold the installed one)
TomScimSchemas             (abstract final, constants)
TomScimResourceType        (enum)
TomScimResource            (standalone, immutable)
TomScimResourceRow         (@tomReflector, @TomDbTable row type)
TomScimPath                (standalone, immutable)
TomScimService             (standalone)
TomScimProvisioning        (standalone, statics hold the installed one)

TomApiKeyStore  (abstract)
    ├── TomMemoryApiKeyStore  (implements, per-process, the default)
    └── TomSqlApiKeyStore     (implements, over tom_service_account and tom_api_key, shared)

TomServiceAccount          (standalone, immutable)
TomApiKey                  (standalone, immutable)
TomIssuedApiKey            (standalone, immutable)
TomApiKeyIdentity          (standalone, immutable)
TomApiKeys                 (standalone, statics hold the installed one)
TomServiceAccountRow       (@tomReflector, @TomDbTable row type)
TomApiKeyRow               (@tomReflector, @TomDbTable row type)

TomSessions                (standalone, statics hold the installed one)
TomSessionRecord           (standalone, mutable)
TomSessionStore            (interface)
    ├── TomMemorySessionStore
    └── TomSqlSessionStore
TomSessionRow              (@tomReflector, @TomDbTable row type)
TomSessionEndCause · TomSessionKind (enum)
TomLogoutTokenDelivery     (interface)
TomServerException  (little_things)
    ├── TomSessionException
    └── TomStepUpRequiredException
TomOneTimeCodeSet          (standalone; the storage of the two code sets)

TomSessionCookie           (final, statics hold the installed one)
TomSameSite                (enum)
TomServerException  (little_things)
    └── TomSessionCookieException
```

## Classes

### TomAuthenticationAdaptor

Reflection-discoverable marker (`@tomReflector`) that tags a class as an
authentication adaptor and constrains which login flows it participates in.

#### Constructors

```dart
TomAuthenticationAdaptor({bool guestOnly = false, bool userOnly = false})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `guestOnly` | `bool` | Whether this adaptor handles only guest logins. |
| `userOnly` | `bool` | Whether this adaptor handles only authenticated-user logins. |

### Tom2FAAdaptor

Reflection-discoverable marker (`@tomReflector`) that tags a class as a
server-side two-factor (2FA) adaptor for a given `type`. The annotated class
must implement `Tom2FAService` and expose a no-argument constructor;
`Tom2FARegistry` discovers it by reflection and instantiates it once.

#### Constructors

```dart
const Tom2FAAdaptor(String type)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | The 2FA mechanism this adaptor implements (e.g. `'totp'`, `'sms'`). |

### TomLoginException

A server-side login failure carrying the `TomServerException` payload plus a
closed-set `TomLoginFailure` reason. Thrown by a `TomAuthenticationService` when
a login cannot succeed; `TomAuthenticationServer` catches it and turns its `key`
into a failed result.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomLoginException(
  String key,
  String defaultUserMessage, {
  required TomLoginFailure reason,
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `reason` | `TomLoginFailure` | Which closed-set failure this is — the five values are tabled in the kernel's [api_summary_security.md](../../../tom_core_kernel/doc/api/api_summary_security.md#tomloginfailure), beside the module that declares the enum. Required, and required rather than defaulted, because a default is a classification nobody made: every new throw site would silently join it and the value a client branches on would stop meaning anything. It does not replace `key` — the key stays as specific as the throw site can make it and is what the server logs. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* The base string extended with `login-failure: <reason>`, so a log line carries the classification beside the key it was classified from. |

### Tom2FAException

A 2FA *configuration* fault — a duplicate or unusable adaptor registration, or a
mechanism that cannot be constructed. Distinct from `TomLoginException`: a wrong
code is an expected outcome and yields a failed `TomAuthenticationResult`, while
a wrongly wired deployment must surface loudly. Constructed with
`clientThrow: false`, so an authentication misconfiguration is never described
to the caller.

- **Extends:** `TomServerException`

#### Constructors

```dart
Tom2FAException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```

### TomAuthenticationData

The data carried into a single authentication attempt (reflection-discoverable,
`@tomReflector`). Identifies what is being logged into and who, plus the
credential and client locale. Fields are mutable so a service can enrich them.

#### Constructors

```dart
TomAuthenticationData({
  required String username,
  Object? key,
  required String organization,
  required String application,
  required String process,
  required String language,
  required String country,
  required String timezone,
  required String client,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `organization` | `String` | The organization being logged into. |
| `application` | `String` | The application being logged into. |
| `process` | `String` | The process (sub-context of the application) being logged into. |
| `language` | `String` | The client's language code. |
| `country` | `String` | The client's country code. |
| `timezone` | `String` | The client's timezone identifier. |
| `client` | `String` | The client (front-end) identifier the login originates from. |
| `username` | `String` | The login name of the user (or `"GUEST"` for guest logins). |
| `key` | `Object?` | The credential to verify (typically the password); `null` for guests. |

### TomAuthenticationService

The contract an application implements to authenticate a login
(reflection-discoverable, `@tomReflector`). Implementations resolve the
`TomAuthenticationData` against their user store and return a
`TomAuthenticationInfo`, or throw a `TomLoginException` on failure.

Everything the returned principal asserts is the implementation's answer — the
identity, the locale, the ACI, and the client limits (`principal.cli`, the
subscription's enabled modules and quotas). The server holds no subscription
store. Two values it resolves after the credential is accepted:
`principal.timezone`, from the user's stored preference, and `principal.cli`,
from the kernel's installed `TomClientLimitsProvider` when there is one (a
`null` answer or a failure keeps the implementation's limits).

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | Authenticates `authData`, returning the principal and its access rights, or throwing a `TomLoginException` when rejected. |

### Tom2FAContext

Everything an adaptor is told about the login it is challenging: the identity
being authenticated plus the tenant and locale coordinates of the attempt. An
adaptor needing more resolves it from its own configuration.

#### Constructors

```dart
const Tom2FAContext({
  required TomPrincipal principal,
  String client = '',
  String organization = '',
  String application = '',
  String process = '',
  String language = '',
  String country = '',
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `principal` | `TomPrincipal` | The principal produced by the first pass. Not yet an authenticated session — it is exactly this principal's second factor that is in question. |
| `client` | `String` | The client (front-end) identifier the login originates from. |
| `organization` | `String` | The organization being logged into. |
| `application` | `String` | The application being logged into. |
| `process` | `String` | The process (sub-context of the application) being logged into. |
| `language` | `String` | The client's language code, for localising a delivered message. |
| `country` | `String` | The client's country code, for localising a delivered message. |

### Tom2FAChallengeSpec

What an adaptor produces when asked to issue a challenge. The split between
`clientData` and `verificationData` is the point: the first is what the client
may see, the second is what only the server may see.

#### Constructors

```dart
const Tom2FAChallengeSpec({
  String hint = '',
  Map<String, Object?> clientData = const {},
  Map<String, Object?> verificationData = const {},
  int attemptsAllowed = 3,
  Duration validity = const Duration(minutes: 5),
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `hint` | `String` | A short, displayable hint (a masked phone number, a device name). Empty when the mechanism has nothing worth showing. |
| `clientData` | `Map<String, Object?>` | The mechanism's client-visible payload; carried in the interim token's public claims and interpreted only by the mechanism's own client code. |
| `verificationData` | `Map<String, Object?>` | The mechanism's server-only payload; carried in the interim token's encrypted section and handed back to `verifySubmission`. |
| `attemptsAllowed` | `int` | How many submissions this challenge tolerates before it is burned. |
| `validity` | `Duration` | How long the challenge stays answerable. |

### Tom2FASubmission

One answer to a challenge, as presented to the adaptor.

#### Constructors

```dart
const Tom2FASubmission({
  required String submitted,
  required Tom2FAChallenge challenge,
  Map<String, Object?> verificationData = const {},
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `submitted` | `String` | What the user submitted (the typed code, the signed assertion, …). |
| `verificationData` | `Map<String, Object?>` | The `Tom2FAChallengeSpec.verificationData` recovered from the interim token's encrypted section; empty when the adaptor stored none. |
| `challenge` | `Tom2FAChallenge` | The challenge being answered, with this attempt already counted — so `challenge.attemptsRemaining` reads as it will *after* this submission. |

### Tom2FAService

The contract a second-factor mechanism implements (reflection-discoverable,
`@tomReflector`). Two questions, and only two: what challenge should this user
be given, and is this submission correct? Expiry, attempt counting, dispatch and
token issuance are the framework's job. Implementations must be stateless
between calls — pass 1 and pass 2 may run in different isolates or on different
server instances, so anything the adaptor needs to remember belongs in
`Tom2FAChallengeSpec.verificationData`. An adaptor that can also be *set up*
through a login implements `Tom2FAEnrolmentSupport` in addition.

- **Abstract**

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `descriptor` | `Tom2FAMethodDescriptor` | How this mechanism presents itself in a list of options — an identifier plus three resource keys, never literal text. On the service rather than on the registry because only the mechanism knows what it is called; a registry holding the descriptions would need editing every time an adaptor was added. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issueChallenge` | `Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context)` | Issues a challenge for `context`, or throws `TomLoginException` when this user cannot be challenged at all (no enrolled device, no configured secret). |
| `verifySubmission` | `Future<bool> verifySubmission(Tom2FAContext context, Tom2FASubmission submission)` | Whether `submission` correctly answers the challenge. Returns `false` for a wrong answer; throws only when verification could not be *performed*. |

### Tom2FAPrerequisite

What an adaptor implements when it can only work if something *else* was
installed — a mail service, an SMS gateway, a push credential. A separate
interface rather than a member on `Tom2FAService`, for the reason
`Tom2FAEnrolmentSupport` is separate from it: most mechanisms need nothing
beyond themselves, and a base contract whose implementations almost all answer
`null` teaches callers to stop reading the answer.

`Tom2FARegistry.registerAnnotated` asks and skips a candidate that answers;
`Tom2FARegistry.register` does not ask, because naming an adaptor in a call is
asking for it. The asymmetry is the point — the complaint this interface
answers is about the *automatic* registration nobody asked for, which is what
puts a mechanism the deployment cannot run into
`Tom2FADecision.offerableMechanisms`.

- **Abstract**

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `unmetPrerequisite` | `String?` | What this deployment did not install, phrased for the operator who has to install it — or `null` when the adaptor can run. A reason rather than a bool because a mechanism that quietly disappears is the hardest kind of absence to debug: every lookup answers `null`, which is also what a mechanism nobody ever wrote answers. Read at registration, so it must be cheap and synchronous; anything needing I/O belongs in `Tom2FAService.issueChallenge`, where a failure is a login outcome rather than a deployment shape. |

### Tom2FARegistry

Resolves a mechanism key to the adaptor that implements it. Populated on first
use by scanning the reflection registry for classes annotated `Tom2FAAdaptor`; a
deployment can also register an adaptor built by hand. Registration is
idempotent per key and rejects a second, *different* adaptor for the same key.
Statics only — the constructor is private.

Only a scan that *completed* counts as the first use. Consulted in a program
whose generated reflection has not been initialized yet, the registry says so
once in the log and stays armed, so the scan happens as soon as reflection
arrives; hand-registered adaptors resolve throughout.

The scan also asks each candidate `Tom2FAPrerequisite.unmetPrerequisite` and
**skips** the ones that answer, logging what was missing. A deployment that
ships mail or SMS codes must therefore install its `TomEmailService` /
`TomSmsService` beans during start-up, **before the first login**: a successful
scan is not repeated, so a mechanism skipped for a not-yet-installed
collaborator stays absent for the life of the process.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `registeredTypes` | `Set<String>` | The mechanism keys currently resolvable, scanning if needed. |
| `availableMethods` | `List<Tom2FAMethodDescriptor>` | How every registered mechanism describes itself, for a client that must render a choice. Derived from the registry rather than configured beside it, so "installed" and "describable" cannot drift. Every principal sees the same list — narrowing it to one user's permitted mechanisms is `Tom2FADecision.offerableMechanisms`' job. |
| `enrollableMethods` | `List<Tom2FAMethodDescriptor>` | The subset of `availableMethods` whose adaptors implement `Tom2FAEnrolmentSupport`. "Verifiable here" and "enrollable here" are different questions: a hardware token an administrator hands out is the first and not the second, and an enrolment step offering it would present a choice that cannot be acted on. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register(String type, Tom2FAService service)` | Registers `service` under `type`. Throws `Tom2FAException` (`authentication.2fa.duplicate_adaptor`) if a different adaptor is already registered for `type`; re-registering the identical instance is a no-op. `Tom2FAPrerequisite` is deliberately **not** consulted: naming an adaptor in a call is asking for it, and a deployment that builds its adaptors before its collaborators needs that escape. |
| `lookup` | `static Tom2FAService? lookup(String type)` | The adaptor for `type`, or `null` when the mechanism is unknown here. Triggers the annotation scan on first use. |
| `enrolmentSupportFor` | `static Tom2FAEnrolmentSupport? enrolmentSupportFor(String type)` | The adaptor for `type` when it can also be enrolled, else `null` — the one place the `is` check is made, so callers ask "can this be set up here?" rather than reproducing the test. |
| `registerAnnotated` | `static void registerAnnotated(Iterable<ClassMirror> candidates)` | Registers every class in `candidates` carrying a `Tom2FAAdaptor` annotation. Throws `Tom2FAException` on the first unusable candidate (`authentication.2fa.adaptor_instantiation_failed`, `authentication.2fa.adaptor_does_not_implement_service`), naming it — an adaptor set that is wrong is wrong at start-up. A call that throws registers nothing and leaves registrations made before it untouched, so a retried scan meets the same registry the first attempt found. A candidate whose `Tom2FAPrerequisite.unmetPrerequisite` is non-null is the other case and is **skipped**, loudly, rather than thrown on: a server with no mail relay is a legitimate deployment, and refusing to start would make one uninstalled channel cost it every other mechanism it wired. |
| `reset` | `static void reset()` | Drops every registration and forces a re-scan on next use. For tests. |

### Tom2FARequirement

How much second factor a login owes. Ordered, so that a principal matching
several rules can be given the strictest of them.

| Value | Meaning |
| --- | --- |
| `disabled` | No second factor. The login completes on the primary credential alone. |
| `optional` | Offered, but the login can complete without one — a user with no factor is offered enrolment and may decline at no cost. |
| `required` | Must be satisfied before an authorization token is issued. A user with no factor is offered enrolment and may decline only against a grace login. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `strictest` | `Tom2FARequirement strictest(Tom2FARequirement other)` | Whichever of the two demands more, by declaration order. What lets a policy fold several matched roles into one answer without spelling out the comparison. |

### Tom2FADecision

One policy answer about one login: how much is required, which mechanisms may
answer for it, and how much grace remains. Immutable — `allowedMechanisms` is
wrapped unmodifiable at construction.

#### Constructors

```dart
Tom2FADecision({
  required Tom2FARequirement requirement,
  List<String> allowedMechanisms = const [],
  int graceLogins = 0,
})
```

*(asserts `graceLogins >= 0`)*

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `requirement` | `Tom2FARequirement` | What this login owes. |
| `allowedMechanisms` | `List<String>` | The mechanism keys this principal may use, in **preference order** — the first is chosen when nothing else narrows it. Unmodifiable. |
| `graceLogins` | `int` | How many more times this principal may decline a `required` factor. `0` means none. |
| `offerableMechanisms` | `List<String>` | `allowedMechanisms` intersected with `Tom2FARegistry.registeredTypes`. Permission and availability are separate questions — a policy says what a user *may* use, the registry says what this process *can* run — and intersecting them here turns a wiring fault into `login.error.2fa.unsupported-mechanism` at the login rather than a null adaptor further on. Registration is the only thing consulted, which is why an adaptor that cannot run here (`Tom2FAPrerequisite`) is never registered in the first place. |
| `isSatisfiedWithoutFactor` | `bool` | `true` only for `disabled`. The single test the server makes, so a policy meaning "no factor" says it once. |

### Tom2FAPolicy

Decides, per login, whether a second factor is owed. A decision and not a field
read: `TomPrincipal.requires2FA` can say *this user must* and *this user need
not*, but not *everyone in role `admin` must*, not *offer it but let them
decline*, and not *insist, after three more logins*.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static Tom2FAPolicy resolve()` | The policy bean registered for `Tom2FAPolicy`, else `TomPrincipalFlag2FAPolicy`. Non-nullable with a meaningful fallback — unlike `Tom2FAEnrolmentStore.resolve()`, because "behave as this deployment did before policies existed" is a real answer here and "nobody records enrolments" is not one a store could give. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `decideFor` | `Future<Tom2FADecision> decideFor(Tom2FAContext context)` | The decision for this login. Called once per login, after the primary credential has been accepted. |

### TomPrincipalFlag2FAPolicy

The default policy, and the one that makes installing none a no-op: it reads
`TomPrincipal.requires2FA` and `twoFactorType` off the principal, exactly as the
server did before policies existed. `const`, so the fallback costs no
allocation. A principal that requires a factor but names no type yields
`required` with **no** allowed mechanism — the login then fails with
`login.error.2fa.unsupported-mechanism`, which is the honest outcome for an
account that has been told it must use a mechanism nobody named.

- **Implements:** `Tom2FAPolicy`

#### Constructors

```dart
const TomPrincipalFlag2FAPolicy()
```

### TomRole2FAPolicy

States the requirement per **role** rather than per user, which is the shape
most deployments actually want: "everyone in `admin`", not a flag maintained on
every account. Roles are read from `context.principal.aci.roles`, and a
principal holding several gets the **strictest** of their requirements. Carries
no `@TomComponent` — installing it is a deliberate `TomBean.withType`, because a
policy picked up by a component scan would silently start demanding second
factors from a deployment that only added a dependency.

- **Implements:** `Tom2FAPolicy`

#### Constructors

```dart
TomRole2FAPolicy({
  Map<String, Tom2FARequirement> requirementByRole = const {},
  Tom2FARequirement defaultRequirement = Tom2FARequirement.disabled,
  List<String>? mechanisms,
  int graceLogins = 0,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `requirementByRole` | `Map<String, Tom2FARequirement>` | Role name → requirement. Unmodifiable. |
| `defaultRequirement` | `Tom2FARequirement` | What a principal matching no listed role owes. `disabled` unless stated, so adding the policy changes nothing for anyone not named. |
| `mechanisms` | `List<String>?` | Which mechanisms the permitted logins may use. **`null` means the policy does not restrict the choice** — every registered mechanism is offered; a non-empty list means those, in that order; `[]` means none is permitted, which makes a `required` decision unsatisfiable. |
| `graceLogins` | `int` | Carried into every non-`disabled` decision. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `decideFor` | `Future<Tom2FADecision> decideFor(Tom2FAContext context)` | *(override)* Folds the principal's matched roles with `strictest`, then returns a decision. A `disabled` outcome carries no mechanisms at all — naming them for a login that will never be challenged only suggests they matter. |

### Tom2FAGraceAccounting

The second interface a `Tom2FAPolicy` implements when its `graceLogins` are
meant to run out. `TomRole2FAPolicy` implements it and counts through
`Tom2FAGraceStore`, so its `graceLogins: 3` is a budget of three rather than
three-every-login. A policy of your own that does not implement this grants the
same grace every time, which is a valid "warn, do not enforce yet" deployment
rather than an error.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `recordGraceLoginConsumed` | `Future<void> recordGraceLoginConsumed(Tom2FAContext context)` | Called at the moment grace is **spent** — a user declining an offer that was declinable because of grace — and never when the offer was merely made, nor for an `optional` decline, which costs nothing. |

### Tom2FAGraceStore

Where the grace a principal has already spent is remembered.
`Tom2FAGraceAccounting` says *when* one is used; something has to hold the
running total, and this is it. Without one a policy re-reads its configured
allowance every login and hands back the same number — a countdown that never
counts down.

**`resolve()` falls back to `TomMemory2FAGraceStore`**, unlike
`Tom2FAEnrolmentStore.resolve()`, which returns `null`. The asymmetry is the
consequence of losing the record: an enrolment that vanished would lose a user
their factor, where a grace count that vanishes degrades to exactly the
behaviour that preceded counting it — the user is offered enrolment again and
gets another few logins. A restart can lengthen a budget and never shorten it,
so a per-process default cannot cost anyone access, and a store that had to be
installed before the counter counted is a counter most deployments would not
have.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `Tom2FAGraceStore resolve()` | The installed bean, or the process-wide `TomMemory2FAGraceStore.shared`. |
| `principalKeyOf` | `String principalKeyOf(Tom2FAContext context)` | What a store files a count under — the principal's tenant-qualified id (`TomPrincipal.qualifiedId`), and deliberately not the principal *and mechanism*: grace is spent by declining to enrol at all, so keying by mechanism would hand a user a fresh allowance for every mechanism offered. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `consumedBy` | `Future<int> consumedBy(Tom2FAContext context)` | How many grace logins this principal has already spent. |
| `recordConsumed` | `Future<void> recordConsumed(Tom2FAContext context)` | Records that one more has just been spent. |

### TomMemory2FAGraceStore

The default store: a map in this process. A restart or a second node starts the
count again — see `Tom2FAGraceStore` for why that is acceptable here. A
deployment that wants the budget to survive implements the two methods against
its own user data; the framework ships no table, because the count is a fact
about a user and this package has no user table.

- **Implements:** `Tom2FAGraceStore`

#### Constructors

```dart
TomMemory2FAGraceStore()
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `TomMemory2FAGraceStore` | The process-wide instance `Tom2FAGraceStore.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many principals have spent anything. Test-support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `consumedBy` | `Future<int> consumedBy(Tom2FAContext context)` | *(override)* The count held for this principal, or `0`. |
| `recordConsumed` | `Future<void> recordConsumed(Tom2FAContext context)` | *(override)* Increments it. |
| `clear` | `void clear()` | Discards every count. Test-support only. |

### Tom2FAEnrolment

One second factor a principal has set up: what mechanism it is, how to name it
to the user, and whatever the mechanism needs to verify it later.

#### Constructors

```dart
Tom2FAEnrolment({
  required String type,
  required String enrolmentId,
  String hint = '',
  DateTime? enrolledAt,
  bool isPrimary = false,
  Map<String, Object?> secretData = const {},
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | The mechanism key — the same value `Tom2FARegistry.lookup` resolves. |
| `enrolmentId` | `String` | Identifies this enrolment among the principal's own. Chosen by whoever enrolled, not by the store, so a mechanism can make re-enrolment an upsert by reusing a stable id (`TomTotp2FAService` uses its `mechanismType`). |
| `hint` | `String` | What to show the user about this factor — a masked address, a device name. User *data*, deliberately not a resource key: a resource bundle cannot contain one entry per user's phone. |
| `enrolledAt` | `DateTime` | When it was set up, normalised to UTC. |
| `isPrimary` | `bool` | Whether this is the factor a login challenges by default. The first factor a user confirms is stored primary, so the next login has something to challenge without anyone nominating it. |
| `secretData` | `Map<String, Object?>` | The mechanism's own material. Treated as secret **in full** — encrypted at rest by `TomPersistent2FAEnrolmentStore` and never printed by `toString`. Unmodifiable. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `copyWith` | `Tom2FAEnrolment copyWith({String? type, String? enrolmentId, String? hint, DateTime? enrolledAt, bool? isPrimary, Map<String, Object?>? secretData})` | A copy with the named fields replaced. |

### Tom2FAEnrolmentOffer

What a mechanism proposes when a user begins setting it up — everything the
client needs to act on, plus everything the server needs to check the answer,
and **no stored state**. Nothing is written until the offer is confirmed.

#### Constructors

```dart
const Tom2FAEnrolmentOffer({
  required String type,
  String hint = '',
  Map<String, Object?> clientData = const {},
  Map<String, Object?> enrolmentData = const {},
  int attemptsAllowed = 3,
  Duration validity = const Duration(minutes: 10),
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | The mechanism being set up. |
| `hint` | `String` | What to tell the user about the destination or device. |
| `clientData` | `Map<String, Object?>` | Public — travels in the interim token's public claims. For TOTP, the secret and the `otpauth://` URI to scan. |
| `enrolmentData` | `Map<String, Object?>` | Server-only — travels in the **encrypted** section, and is what the confirmation checks against. A confirmation that trusted the public copy could be told to accept a secret the client chose. |
| `attemptsAllowed` | `int` | How many confirmations may be attempted. Defaults to `3`. |
| `validity` | `Duration` | How long the offer stays confirmable. Defaults to 10 minutes. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toClaim` | `Map<String, Object?> toClaim()` | The offer as one encrypted claim value. |
| `fromClaim` | `static Tom2FAEnrolmentOffer? fromClaim(Object? claim)` | Reads back what `toClaim` wrote, or `null` when the claim is not one — an unreadable offer degrades the pending state to *choose a mechanism* rather than throwing. |

### Tom2FAEnrolmentSupport

What an adaptor adds to become **enrollable**: begin an offer, confirm it.

A contract separate from `Tom2FAService` rather than two more methods on it,
because not every mechanism can be set up through a login — a hardware token an
administrator provisions is verifiable here and enrollable nowhere — and
widening the base contract would force such an adaptor to carry a throw-only
body. Keeping them apart makes "can this be enrolled?" a real question, answered
by `Tom2FARegistry.enrolmentSupportFor` for one mechanism and
`enrollableMethods` for the catalog.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `beginEnrolment` | `Future<Tom2FAEnrolmentOffer> beginEnrolment(Tom2FAContext context)` | Proposes a setup for `context`, or throws `TomLoginException` when this principal cannot enrol this mechanism at all (`login.error.2fa.no-destination` for a delivered code with no address on record). |
| `confirmEnrolment` | `Future<Tom2FAEnrolment> confirmEnrolment(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted)` | Checks `submitted` against `offer` and yields the enrolment to store. **Throws** rather than returning a nullable enrolment, so a caller cannot store an unconfirmed factor by forgetting a null check. |

### Tom2FAEnrolmentState

The server's view of one pending enrolment, carried in an interim token: which
mechanisms were offered, whether declining is permitted, and — once one is
chosen — the offer itself and how many attempts it has left. Immutable; every
transition returns a new state.

#### Constructors

```dart
Tom2FAEnrolmentState({
  List<String> offeredTypes = const [],
  bool skippable = false,
  bool skipSpendsGrace = false,
  Tom2FAEnrolmentOffer? offer,
  DateTime? expiresAt,
  int attempt = 0,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `offeredTypes` | `List<String>` | The mechanism keys offered, in preference order. The **server's** list — a chosen type not in it is refused with `login.error.2fa.enrolment-not-offered`. |
| `skippable` | `bool` | Whether the offer may be declined. Server-signed, so a client that decides for itself that it may decline achieves nothing. |
| `skipSpendsGrace` | `bool` | Whether declining costs a grace login — true for a `required` decision softened by grace, false for an `optional` one. |
| `offer` | `Tom2FAEnrolmentOffer?` | The chosen mechanism's offer, or `null` while the user is still choosing. |
| `expiresAt` | `DateTime?` | When the offer stops being confirmable. Null only while the user is still choosing; the server builds a begun state from its pending sign-in, whose offer always carries its deadline. |
| `attempt` | `int` | How many confirmations have been spent. |
| `hasOffer` | `bool` | Whether a mechanism has been chosen — the two states a client renders differently. |
| `attemptsRemaining` | `int` | `offer.attemptsAllowed - attempt`, floored at zero. |
| `isExhausted` | `bool` | Whether an offer exists and has no attempts left. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isExpired` | `bool isExpired([DateTime? now])` | Whether the offer has lapsed. False in the offered shape, which has no window to close; true for a *begun* state that somehow has no deadline, since a window that was never opened contains no instant. This is the backstop for a directly constructed state. |
| `withOffer` | `Tom2FAEnrolmentState withOffer(Tom2FAEnrolmentOffer chosen, {DateTime? now})` | The state after a mechanism is chosen. Restarts the attempt counter — the attempts belong to the offer, so choosing a different mechanism starts a fresh budget. |
| `withConsumedAttempt` | `Tom2FAEnrolmentState withConsumedAttempt()` | The state after one confirmation has been spent. |
| `toClaims` | `Map<String, Object?> toClaims()` | The public half, for the interim token's claims. |
| `fromClaims` | `static Tom2FAEnrolmentState? fromClaims(Map<String, dynamic>? payload)` | Reads the *offered* shape a token's public claims announce — the types, `skippable`, `skipSpendsGrace` — or `null` when it carries no enrolment. The offer and its window are the pending sign-in's and never travel in a token. Every boolean claim is read with `Tom2FAClaims.isTrue` (either wire encoding), the same rule the kernel's `Tom2FAPendingEnrolment.fromClaims` applies, so the two do not disagree about what `skippable` says. |

### Tom2FAAttempt

One presentation of an interim two-factor token, offered to a
`Tom2FAAttemptStore`. Carries more than the fingerprint the default store keys
on, because the seam is also where a per-principal rate limit would go — the
other remedy for the same attack — and such a limiter has to know whose attempt
it is refusing.

#### Constructors

```dart
const Tom2FAAttempt({
  required String fingerprint,
  required String username,
  required String challengeType,
  required DateTime notAfter,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `fingerprint` | `String` | A stable, opaque identifier for the presented token — a digest, never the token; see `tom2FATokenFingerprint` (final). |
| `username` | `String` | Who the chain belongs to, as the interim token's payload names them (final). |
| `challengeType` | `String` | The mechanism the challenge belongs to (final). |
| `notAfter` | `DateTime` | When the challenge lapses. After it every token in the chain is refused as expired, so a record older than this bounds nothing and a store may drop it (final). |

### Tom2FAAttemptStore

Records which interim two-factor tokens have already been answered — the one
fact that turns the in-token attempt counter into a bound.

The counter travels inside the token and advances only along the chain the
server hands back, which bounds a cooperative client. An uncooperative one
replays an earlier token: still valid, still carrying its lower count, and
indistinguishable to a stateless server from its first presentation. With this
store each token is answerable exactly once, and since a wrong answer is what
mints the next token, the chain admits exactly `attemptsAllowed` guesses however
the attacker orders it.

**`resolve()` is never null, unlike `Tom2FAEnrolmentStore.resolve()`.** An
absent installation is a single-process deployment, not a deployment that wants
no bound — a bound that has to be opted into is one most deployments will not
have — so it falls back to `Tom2FAMemoryAttemptStore.shared`. A deployment that
genuinely wants the old stateless behaviour installs a store whose `spend`
always answers `true`.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `Tom2FAAttemptStore resolve()` | The installed bean, or the process-wide `Tom2FAMemoryAttemptStore.shared`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `spend` | `Future<bool> spend(Tom2FAAttempt attempt)` | Records `attempt` and reports whether this token had **not** been answered before. `true` lets verification proceed; `false` refuses it with `login.error.2fa.challenge-already-answered`. One call rather than a check and a write, so two requests racing on one token cannot both be told they are the first — an implementation over shared storage makes it atomic (an insert whose unique key is the fingerprint, a duplicate-key error read as `false`). Called **before** the mechanism is asked, so a refused replay costs a request and buys no information. |

### Tom2FAMemoryAttemptStore

The default attempt store: a map in this process.

**Per process, and says so.** In a load-balanced cluster each node bounds only
the answers that reach it, so the effective allowance is the challenge's times
the node count — finite, which is the property that matters, and a deployment
wanting the exact cap installs a store its nodes share. Entries are pruned as
they are written rather than on a timer: a record whose challenge has lapsed
bounds nothing, so the map cannot grow beyond the tokens answered inside one
challenge validity.

- **Implements:** `Tom2FAAttemptStore`

#### Constructors

```dart
Tom2FAMemoryAttemptStore()
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `Tom2FAMemoryAttemptStore` | The process-wide instance `Tom2FAAttemptStore.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many records are held — test-support, and a size to assert on. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `spend` | `Future<bool> spend(Tom2FAAttempt attempt)` | *(override)* Prunes lapsed records, then records the fingerprint if it is new. |
| `clear` | `void clear()` | Discards every record. Test-support only. |

### TomSqlTwoFactorAttemptStore

The shared attempt store: one row per answered interim token in the system
table `tom_two_factor_attempt`, keyed by its fingerprint. `spend` is one insert a row
of the token refuses — read as `false` — so a token answered through one node
is refused through every other; a record whose challenge lapsed is taken over
by one conditional `UPDATE`. Every hundredth answer sweeps the lapsed rows.

- **Implements:** `Tom2FAAttemptStore`

#### Constructors

```dart
TomSqlTwoFactorAttemptStore(
  TomDataSource datasource, {
  String table = defaultTwoFactorAttemptTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the attempts live in — its system data source (final). |
| `table` | `String` | The attempt table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `spend` | `Future<bool> spend(Tom2FAAttempt attempt)` | *(override)* `true` for the one answer that recorded the fingerprint, or took over a lapsed record. |
| `expire` | `Future<int> expire()` | Deletes the records whose challenge lapsed; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomPendingStep

Which step a pending sign-in waits for.

| Value | Meaning |
| --- | --- |
| `challenge` | A second-factor challenge, at a sign-in or a step-up. |
| `enrolment` | The enrolment of a second factor, before the session opens. |

- `static TomPendingStep? tryParse(String? name)` — the step named `name`, or `null`.

### TomPendingSignIn

One pending sign-in: the state a local sign-in keeps on the server between the
accepted password and the opened session. The interim token names it
(`TomPendingSignIns.idClaim`); every node reads it from the installed
`TomPendingSignInStore`. A value: `copyWith` makes the next state, and a store
answers what it stored with `version` advanced. `toString` names it without its
material.

#### Constructors

```dart
TomPendingSignIn({
  required String id,
  required String? tenant,
  required String username,
  required TomPendingStep step,
  required DateTime createdAt,
  required DateTime expiresAt,
  int version = 0,
  int attempts = 0,
  int attemptsAllowed = 0,
  String? challengeType,
  Map<String, Object?> verificationData = const {},
  List<String> offeredTypes = const [],
  bool skippable = false,
  bool skipSpendsGrace = false,
  Tom2FAEnrolmentOffer? offer,
  DateTime? offerExpiresAt,
  String? stepUpSession,
  TomSessionKind sessionKind = TomSessionKind.interactive,
  bool phishingResistant = false,
  bool callouts = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The record's id, which the interim token names: 32 random bytes, base64url. |
| `tenant` | `String?` | The tenant the sign-in is in; a record is found only in its own. |
| `username` | `String` | The account signing in. |
| `step` | `TomPendingStep` | What it waits for. |
| `createdAt` / `expiresAt` | `DateTime` | When it began and lapses (UTC): the challenge's validity, or the enrolment window. |
| `version` | `int` | The compare-and-swap version a store advances on every update. |
| `attempts` / `attemptsAllowed` | `int` | The answers spent and allowed, of the challenge or of the begun offer. |
| `challengeType` | `String?` | The challenged mechanism. |
| `verificationData` | `Map<String, Object?>` | What the mechanism needs to check the answer — for a sent code its salt and hash, never the code. |
| `offeredTypes` / `skippable` / `skipSpendsGrace` | `List<String>` / `bool` / `bool` | The pending enrolment's choice. |
| `offer` / `offerExpiresAt` | `Tom2FAEnrolmentOffer?` / `DateTime?` | The begun offer, whole (its `enrolmentData` included), and its deadline: the offer's validity or the window's end, whichever comes first. |
| `stepUpSession` | `String?` | The session a step-up's challenge steps up. |
| `sessionKind` / `phishingResistant` / `callouts` | `TomSessionKind` / `bool` / `bool` | What the sign-in decided before the factor: the session's kind, a phishing-resistant requirement, whether callouts run. |
| `attemptsLeft` | `int` | *(getter)* `attemptsAllowed - attempts`, never negative. |
| `isExhausted` | `bool` | *(getter)* Whether every attempt was spent. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isExpired` | `bool isExpired([DateTime? now])` | Whether it lapsed as of `now` (default: the clock's time). |
| `copyWith` | `TomPendingSignIn copyWith({int? version, int? attempts, int? attemptsAllowed, Tom2FAEnrolmentOffer? offer, DateTime? offerExpiresAt})` | A copy with the fields given. |
| `toData` | `Map<String, Object?> toData()` | The details a store keeps as one JSON object: everything but the id, tenant, user, step, instants, version and attempts. |
| `fromParts` | `static TomPendingSignIn fromParts({required String id, required String? tenant, required String username, required TomPendingStep step, required DateTime createdAt, required DateTime expiresAt, required int version, required int attempts, required Map<String, Object?> data})` | A record from its stored parts, `data` as `toData` wrote it. |

### TomPendingSignInStore

Where pending sign-ins are kept. Every call names the tenant; a record is found
only in its own.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `insert` | `Future<void> insert(TomPendingSignIn record)` | Stores a new record. |
| `read` | `Future<TomPendingSignIn?> read(String? tenant, String id)` | The record — also when it lapsed, so the caller can say so — or `null`: never stored, taken, or swept. |
| `update` | `Future<TomPendingSignIn?> update(TomPendingSignIn record)` | A compare-and-swap: replaces the stored record when it still has `record.version`; answers the stored record with its version advanced, or `null` when it changed in between or is gone. |
| `take` | `Future<bool> take(String? tenant, String id)` | Removes the record; `true` for the one call that removed it. |
| `purgeExpired` | `Future<int> purgeExpired(DateTime before)` | Removes the records lapsed before `before`; answers how many. |
| `resolve` | `static TomPendingSignInStore resolve()` | The installed bean, or `TomMemoryPendingSignInStore.shared`. |

### TomMemoryPendingSignInStore

The store of one process: a map keyed by tenant and id, swept of records lapsed
longer than `TomPendingSignIns.sweepAfter` as it is written. Correct for one
node; a cluster installs `TomSqlPendingSignInStore`.

- **Implements:** `TomPendingSignInStore`

| Member | Signature | Description |
| --- | --- | --- |
| `shared` | `static final TomMemoryPendingSignInStore shared` | The process-wide default. |
| `size` | `int get size` | How many records it holds. |
| `clear` | `void clear()` | Drops every record. Test support. |

### TomSqlPendingSignInStore

The shared store: one row per pending sign-in in the system table
`tom_pending_sign_in`, whose rows record their tenant. `update` is one `UPDATE`
conditional on the version, so two nodes cannot both spend the last attempt;
`take` is one `DELETE`. Every hundredth write sweeps the records lapsed longer
than `TomPendingSignIns.sweepAfter`; a purged tenant's records go with it.

- **Implements:** `TomPendingSignInStore`, `TomTenantData`

#### Constructors

```dart
TomSqlPendingSignInStore(
  TomDataSource datasource, {
  String table = defaultPendingSignInTable,
  bool createSchema = true,
})

factory TomSqlPendingSignInStore.named(
  String datasourceName, {
  String table = defaultPendingSignInTable,
  bool createSchema = true,
})
```

`named` throws `pending_sign_in.store.unknown_datasource` for a data source
that is not registered.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the records live in — its system data source (final). |
| `table` | `String` | The table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | *(override)* Deletes the tenant's records. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

The `TomPendingSignInStore` methods as declared there.

### TomPendingSignInRow

One `tom_pending_sign_in` row, as the store reads it back — reflected,
`@TomDbTable`-mapped, and internal to the store. The instants are the stored
text, converted with `parseSqlInstant`.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `id` | `String` | `id` | The record's id. |
| `tenant` | `String` | `tenant` | The tenant, or `''`. |
| `username` | `String` | `username` | The account. |
| `step` | `String` | `step` | `TomPendingStep.name`. |
| `attempts` | `int` | `attempts` | The attempts spent. |
| `version` | `int` | `version` | The compare-and-swap version. |
| `data` | `String` | `data` | The details, a JSON object (`TomPendingSignIn.toData`). |
| `createdAt` | `String` | `created_at` | When it began, as the stored text. |
| `expiresAt` | `String` | `expires_at` | When it lapses, as the stored text. |

### TomPendingSignIns

The settings and helpers of pending sign-ins.

| Member | Signature | Description |
| --- | --- | --- |
| `idClaim` | `static const String idClaim = 'pending_sign_in'` | The public claim of an interim token that names its pending sign-in. |
| `enrolmentWindow` | `static Duration enrolmentWindow` | How long an enrolment inside a pending sign-in may take, from the accepted password to the confirmed factor. Default 15 minutes. |
| `sweepAfter` | `static const Duration sweepAfter` | How long a lapsed record is kept before a sweep removes it, so a late answer is told it lapsed. 10 minutes. |
| `newId` | `static String newId()` | A new record id: 32 random bytes, base64url. |

### TomSourceSecondFactors

The hook answering the second factors an imported user's source required of
them (Tom UAM's `User.sourceSecondFactors`), installed as a bean. A non-empty
answer makes an enrolment required inside the pending sign-in — offering those
mechanisms first — whatever the settings require, when the user holds no usable
factor.

| Method | Signature | Description |
| --- | --- | --- |
| `secondFactorsOf` | `Future<List<String>> secondFactorsOf(TomPrincipal principal)` | The mechanisms `principal`'s source required; empty for none. |
| `resolve` | `static TomSourceSecondFactors? resolve()` | The installed bean, or `null`. |

### TomTotpStepStore

Records the TOTP time step each account last signed in with, so a code is single
use (RFC 6238 §5.2): a code is accepted only for a step above the recorded one,
which refuses the same code a second time within its window and any older code
the window would still accept. Resolved like `Tom2FAAttemptStore` — `resolve()`
is never null and falls back to `TomMemoryTotpStepStore.shared`; a cluster
installs a store its nodes share.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static TomTotpStepStore resolve()` | The installed bean, or `TomMemoryTotpStepStore.shared`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claim` | `Future<bool> claim(String account, int step, DateTime notAfter)` | Records `step` as used by `account` (the principal key) and answers whether it was above every step that account used before. One call, so two requests racing with one code cannot both be first — a shared store makes it a conditional update. `notAfter` is when the step leaves the window; a store may drop the record then. |

### TomMemoryTotpStepStore

The default step store: a map in this process. **Per process**: on several
nodes a replayed code can still sign in once on each other node within its
window. Records are pruned once their step has left the window.

- **Implements:** `TomTotpStepStore`

#### Constructors

```dart
TomMemoryTotpStepStore()
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `TomMemoryTotpStepStore` | The process-wide instance `TomTotpStepStore.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many accounts are held. Test support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claim` | `Future<bool> claim(String account, int step, DateTime notAfter)` | *(override)* Prunes lapsed records, then accepts `step` only above the account's last. |
| `clear` | `void clear()` | Discards every record. Test support only. |

### TomSqlTotpStepStore

The shared step store: one row per account in the system table
`tom_totp_step`, so a code used on one node is refused on every other. A claim
is an insert that a row of the account refuses, then one conditional `UPDATE`
that only a higher step — or any step once the recorded one left the window —
makes change a row. Every hundredth claim sweeps the lapsed rows.

- **Implements:** `TomTotpStepStore`

#### Constructors

```dart
TomSqlTotpStepStore(
  TomDataSource datasource, {
  String table = defaultTotpStepTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the steps live in — its system data source (final). |
| `table` | `String` | The step table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `claim` | `Future<bool> claim(String account, int step, DateTime notAfter)` | *(override)* `true` when `step` is above the account's recorded step, or the record left the window. |
| `expire` | `Future<int> expire()` | Deletes the records whose step left the window; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomRecoveryCodes

Recovery codes: one-time codes shown once when made, the way back into an
account whose second factor is lost. Only their SHA-256 hashes are stored, as
one enrolment of type `recovery_code` in the user's `Tom2FAEnrolmentStore`
(each code carries 80 random bits, so a fast hash is the right one). A code that
signs in is removed; `regenerate` replaces the whole set. A code answers a
pending challenge for any mechanism through
`TomAuthenticationServer.authenticateRecoveryCode`; the recovery enrolment is
never the factor a login is challenged for. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | `'recovery_code'` — the enrolment type of the set. |
| `enrolmentId` | `String` | `'recovery_code'` — one set per user, so a regeneration replaces it. |
| `codeHashesKey` | `String` | `'codeHashes'` — the hash list in `Tom2FAEnrolment.secretData`. |
| `globalSettingCount` | `int` | How many codes a set holds. Defaults to `10`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `regenerate` | `static Future<List<String>> regenerate(Tom2FAContext context)` | Makes `globalSettingCount` codes (`ABCD-EFGH-IJKL-MNOP`, base32, from the framework's CSPRNG), stores their hashes in place of any earlier set and returns the codes — the only time they exist in plain text. `login.error.2fa.no-enrolment-store` without a store. |
| `remaining` | `static Future<int> remaining(Tom2FAContext context)` | How many unused codes the principal holds; `0` without a set or a store. |
| `consume` | `static Future<bool> consume(Tom2FAContext context, String submitted)` | Whether `submitted` is one of the principal's unused codes; a match is removed, so it never works again. Case, spaces and hyphens do not matter. Serialised per account in this process, so two presentations of one code sign in once. |
| `hash` | `static String hash(String code)` | SHA-256, hex, of `normalise(code)` — what a code is stored as. |
| `normalise` | `static String normalise(String code)` | Upper case, without spaces and hyphens. |

### Tom2FASend

One request to send a delivered code, as a send limiter is told about it: the
channel and address it would go to, and the pace the sending service asks for.

#### Constructors

```dart
const Tom2FASend({
  required String channel,
  required String destination,
  required Duration baseInterval,
  required Duration maxInterval,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `channel` | `String` | The mechanism sending (`'email'`, `'sms'`, …). Part of the key, so a user's email and phone are paced separately. |
| `destination` | `String` | The address the code would go to. |
| `baseInterval` | `Duration` | The gap required after the first send of a run, doubled for each send after it. |
| `maxInterval` | `Duration` | The longest gap a run can require. |
| `lapse` | `Duration` | *(getter)* Twice `maxInterval` — how long an address must go unsent to before its run lapses, so a run at the cap stays at the cap. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `intervalAfter` | `Duration intervalAfter(int sends)` | The gap required after a run of `sends` sends: `baseInterval × 2^(sends−1)`, capped at `maxInterval`; zero before the first. |
| `toString` | `String toString()` | *(override)* `Tom2FASend(<channel>)` — the address is deliberately left out of a string that ends up in logs. |

### Tom2FASendLimiter

Records the codes sent to each address and refuses one sent too soon. The first
code to an address goes out at once; each later one in a run waits twice as
long as the one before, up to `maxInterval`. A run is ended by proof — a code
sent to the address coming back correctly, at login or at enrolment — and lapses
after `Tom2FASend.lapse` without a send. Resolved like `Tom2FAAttemptStore`: a
missing installation is the in-process default, never "no pace".

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claim` | `Future<Duration?> claim(Tom2FASend send)` | *(abstract)* Records the send and answers `null` if it is allowed now; otherwise records nothing and answers how long until it is. One call, so two racing logins cannot both be told they are early enough. |
| `reset` | `Future<void> reset(String channel, String destination)` | *(abstract)* Ends the run for the address; called when a code sent there came back correctly. |
| `resolve` | `static Tom2FASendLimiter resolve()` | The installed bean, or the process-wide `Tom2FAMemorySendLimiter.shared`. |

### Tom2FAMemorySendLimiter

The default send limiter: a map in this process. **Per process, and says so** —
on a cluster each node paces the sends that pass through it, so an address can
receive one run per node; a deployment wanting one pace installs a limiter its
nodes share. Runs are pruned as they are written once their address has gone
unsent to for their lapse. Addresses compare without case and surrounding
whitespace.

- **Implements:** `Tom2FASendLimiter`

#### Constructors

```dart
Tom2FAMemorySendLimiter({DateTime Function()? clock})
```

`clock` is injectable because the pace is measured in seconds to days.

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `Tom2FAMemorySendLimiter` | The process-wide instance `Tom2FASendLimiter.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many addresses have a run — test-support, and a size to assert on. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claim` | `Future<Duration?> claim(Tom2FASend send)` | *(override)* Prunes lapsed runs, then allows and records the send, or answers the wait left. |
| `reset` | `Future<void> reset(String channel, String destination)` | *(override)* Drops the address's run. |
| `clear` | `void clear()` | Discards every run. Test-support only. |

### TomSqlTwoFactorSendLimiter

The shared send limiter: one row per run of codes sent to an address in the
system table `tom_two_factor_send`, keyed by `runKeyOf` — a SHA-256 of channel and
address, never the address. `claim` reads the run, computes the wait in Dart
(`Tom2FASend.intervalAfter`), and records the send with one conditional
statement: an insert a row refuses when there is none, else an `UPDATE ...
WHERE revision = :revision`. A claim that loses the race reads the run again,
at most five times, then answers the run's wait. Every hundredth claim sweeps
the lapsed runs.

- **Implements:** `Tom2FASendLimiter`

#### Constructors

```dart
TomSqlTwoFactorSendLimiter(
  TomDataSource datasource, {
  String table = defaultTwoFactorSendTable,
  bool createSchema = true,
  DateTime Function()? clock,
})
```

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `runKeyOf` | `static String runKeyOf(String channel, String destination)` | The run's key: SHA-256 of channel and the address trimmed and in lower case. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the runs live in — its system data source (final). |
| `table` | `String` | The send table's name (final). |
| `createSchema` | `bool` | Whether the limiter creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per limiter. |
| `claim` | `Future<Duration?> claim(Tom2FASend send)` | *(override)* `null` when the send is allowed and recorded, else the wait left. |
| `reset` | `Future<void> reset(String channel, String destination)` | *(override)* Drops the address's run. |
| `expire` | `Future<int> expire()` | Deletes the runs that lapsed; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomTwoFactorSendRow

One row of `tom_two_factor_send` as the data source maps it (`@tomReflector`,
`@TomDbTable`).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `sends` | `int` | `sends`. |
| `lastSent` | `String` | `last_sent`, as the data source answers it. |
| `notAfter` | `String` | `not_after`, as the data source answers it. |
| `revision` | `int` | `revision`. |

### Tom2FAEnrolmentStore

Where a principal's set-up factors live. Deployment-supplied: the framework
knows what an enrolment *is* but not where this deployment keeps its user data.
Every method takes a `Tom2FAContext` rather than a bare principal id for the
same reason the adaptors do — a deployment writing its own store sees the whole
attempt (client, organization, locale) and one handed only an id could not. What
the shipped stores actually file rows under is narrower; see `principalKeyOf`.

**`resolve()` is nullable and has no fallback, deliberately.** An empty fallback
store would be indistinguishable from a real store holding nothing, and the
server draws exactly that distinction: `null` means *no store is installed*, so
the login is challenged as it was before enrolment existed and the mechanism
stays the only authority on whether the user has a factor; an empty list means
*a store is installed and this user has enrolled nothing*, which routes the
login into the enrolment offer. Collapsing the two would force enrolment on
every deployment that never opted in.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static Tom2FAEnrolmentStore? resolve()` | The store bean registered for `Tom2FAEnrolmentStore`, or `null` when none is installed. |
| `principalKeyOf` | `static String principalKeyOf(Tom2FAContext context)` | The key a store files a principal's enrolments under — `context.principal.qualifiedId`, the principal id qualified by its tenant (the bare id without tenancy), matching `TomPrincipalResourceGrant.principalId`. One place, so the memory store and the persistent store cannot disagree on what "this user" means. The tenant is part of it because a principal id is unique within its tenant only: under `shared` isolation every tenant's enrolments sit in one `tom_user_two_factor_enrolment`, and two tenants' `u1` keep two sets of factors; under `schema` and `database` the key is the same. The organization is deliberately no part of it, so a user's factors are theirs in every organization they sign in for. A deployment keying rows its own way supplies its own store, which is handed the whole context — which is also why this staying `static` costs nothing. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `enrolmentsFor` | `Future<List<Tom2FAEnrolment>> enrolmentsFor(Tom2FAContext context)` | This principal's factors; empty when they have none. |
| `store` | `Future<void> store(Tom2FAContext context, Tom2FAEnrolment enrolment)` | Saves `enrolment`, **upserting on `enrolmentId`** — so re-enrolling a mechanism replaces the old factor instead of accumulating one per attempt. |
| `remove` | `Future<void> remove(Tom2FAContext context, String enrolmentId)` | Deletes an enrolment. An id that is not there is a no-op, so a double-delete is not an error. |

### TomMemory2FAEnrolmentStore

Enrolments in a map, for tests and single-process development. Everything is
lost on restart, which is the right behaviour for a store whose purpose is to be
predictable rather than durable.

- **Implements:** `Tom2FAEnrolmentStore`, `Tom2FAEnrolmentLookup`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `findByEnrolmentId` | `Future<Tom2FALocatedEnrolment?> findByEnrolmentId(String enrolmentId)` | *(override)* The enrolment with that id, whoever holds it. |
| `clear` | `void clear()` | Drops every enrolment. For tests. |

### Tom2FAEnrolmentLookup

What an enrolment store implements when it can find an enrolment by its id
alone, without knowing whose it is — what a passkey sign-in without a username
needs. A separate interface, so a deployment's own store is not broken by a
question it never had to answer; both shipped stores implement it.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `findByEnrolmentId` | `Future<Tom2FALocatedEnrolment?> findByEnrolmentId(String enrolmentId)` | The enrolment with `enrolmentId` and the principal it belongs to, or `null`. |

### Tom2FALocatedEnrolment

An enrolment together with the principal it belongs to.

#### Constructors

```dart
const Tom2FALocatedEnrolment(String principalKey, Tom2FAEnrolment enrolment)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `principalKey` | `String` | The principal's storage key (`Tom2FAEnrolmentStore.principalKeyOf`). |
| `enrolment` | `Tom2FAEnrolment` | The enrolment. |

### TomUserTwoFactorEnrolment

One persisted enrolment row (`@tomReflector`,
`@TomDbTable(datasource: 'main', table: 'tom_user_two_factor_enrolment',
primaryKeyFields: ['id'])`, `@TomTenantTable()`). A
`UNIQUE KEY (tenant_id, principal_id, enrolment_id)` makes the
upsert the database's rule and not only the store's; without it, which secret
answers a login would depend on row order. Every field defaults, because the
repository instantiates a blank entity and fills it column by column.

#### Properties

The column each field maps to is given beside it: the two spellings differ, and
the Dart name is the one a caller writes.

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `id` | `int` | `id` | Surrogate primary key, `-1` until persisted. Read-only: the database assigns it. |
| `tenantId` | `String` | `tenant_id` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'` leads the unique key. |
| `principalId` | `String` | `principal_id` | The principal the factor belongs to — `TomPrincipal.id` stringified, matching `TomPrincipalResourceGrant.principalId`. `@TomDataSubject()`: the row's data subject for the privacy module, so erasing the principal deletes the row. |
| `enrolmentId` | `String` | `enrolment_id` | The enrolment's stable client-facing handle (`Tom2FAEnrolment.enrolmentId`). |
| `mechanism` | `String` | `mechanism` | The mechanism key (`Tom2FAEnrolment.type`). |
| `hint` | `String` | `hint` | The displayable hint (`Tom2FAEnrolment.hint`). `@TomPersonal()`: personal data of the principal, sealed for them in the audit trail. |
| `enrolledAt` | `DateTime?` | `enrolled_at` | When the factor was set up, **UTC** — `DATETIME(6)`, the width the instant convention writes, so the microseconds it always renders are not rounded off. |
| `isPrimary` | `bool` | `is_primary` | Whether this is the user's default factor. |
| `secretDataJson` | `String` | `secret_data` | The JSON of `Tom2FAEnrolment.secretData`, empty for a mechanism that keeps no secret. `@TomEncrypted()`: stored as AES-256-GCM ciphertext under the field keyring's active data key, held in the entity as plaintext. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `String` | The table's DDL, for a deployment's migration to run. The framework creates no tables of its own. |

### TomUserTwoFactorEnrolmentRepository

`TomSqlDatasourceRepository<TomUserTwoFactorEnrolment, int>` — an ordinary
repository with no added behaviour, because the mapping is ordinary.

### TomPersistent2FAEnrolmentStore

The durable store: rows in `tom_user_two_factor_enrolment`, with `secretData`
JSON-encoded into `secretDataJson`, a `@TomEncrypted` column, so it is
**encrypted at rest** under the field keyring (`TomFieldEncryption`) — rotated
and re-encrypted with every other encrypted column. The store needs a keyring
installed. An empty map is stored as an empty string. A stored value that is
not the JSON of a map yields an **empty** secret map rather than throwing: the
honest reading is *this factor cannot answer a challenge*, and the user's
other factors still can.

- **Implements:** `Tom2FAEnrolmentStore`, `Tom2FAEnrolmentLookup`

#### Constructors

```dart
const TomPersistent2FAEnrolmentStore(
  TomSqlDatasourceRepository<TomUserTwoFactorEnrolment, int> repository,
)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomSqlDatasourceRepository<TomUserTwoFactorEnrolment, int>` | Where rows are read and written. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `findByEnrolmentId` | `Future<Tom2FALocatedEnrolment?> findByEnrolmentId(String enrolmentId)` | *(override)* The row with that `enrolment_id`, decrypted, with its `principal_id`. |

### TomTotpSecretResolver

Resolves the shared TOTP secret for the user being challenged, or `null` when
that user has no authenticator enrolled. The returned secret is the base32
string an authenticator app was provisioned with.

```dart
typedef TomTotpSecretResolver = FutureOr<String?> Function(
  Tom2FAContext context,
);
```

### TomTotp2FAService

The built-in RFC 6238 time-based one-time-password adaptor
(`@Tom2FAAdaptor('totp')`, `@tomReflector`). It needs no delivery channel, so
the whole path — challenge, submission, verification, retry — is exercisable
without an SMS gateway or mail server. The derivation itself is the kernel's
`TomTotp`; what lives here is only policy: which secret, how many digits, how
much clock skew to tolerate, how many attempts. The secret is read from the
installed `Tom2FAEnrolmentStore` under `secretDataKey`, falling back to
`globalSettingSecretResolver` when no store is installed or it holds no TOTP
enrolment for this user — which is what makes migrating one user at a time
possible. It is deliberately *not* read from `TomUser.attributes` (those are
projected into the token's public claims), and nothing is stored in
`verificationData` — the secret is re-resolved on pass 2, so it never travels.

It is also enrollable: `beginEnrolment` generates a secret and hands back both
the base32 string and an `otpauth://` URI built from **this verifier's own**
digits and period, so the authenticator is provisioned with the policy that will
be applied to it, and `confirmEnrolment` refuses to yield an enrolment until the
user has typed back a code derived from that very secret.

- **Implements:** `Tom2FAService`, `Tom2FAEnrolmentSupport`

#### Constructors

```dart
TomTotp2FAService()
```

No-argument, so the registry can reflect it into life.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | The mechanism key this adaptor answers to: `'totp'`. |
| `secretDataKey` | `String` | The key this adaptor's base32 secret is filed under in `Tom2FAEnrolment.secretData`: `'secret'`. Named rather than inlined because an enrolment tool writes the map this adaptor reads, and a typo on either side presents as *not enrolled* — the one failure mode indistinguishable from the ordinary case. |
| `clientDataUriKey` | `String` | The key the `otpauth://` URI travels under in an offer's `clientData`: `'otpauthUri'`. |
| `globalSettingSecretResolver` | `TomTotpSecretResolver?` | Resolves a user's base32 TOTP secret. Consulted only when the enrolment store has nothing; unset by default, so with neither, every TOTP challenge fails with `login.error.2fa.not-enrolled`. |
| `globalSettingDigits` | `int` | Number of digits in a generated code. Defaults to `TomTotp.defaultDigits` (6). |
| `globalSettingPeriod` | `Duration` | Length of one time step. Defaults to `TomTotp.defaultPeriod` (30 s). |
| `globalSettingWindowSteps` | `int` | How many time steps either side of "now" are accepted, to tolerate clock skew. Defaults to `1`. |
| `globalSettingAttemptsAllowed` | `int` | How many submissions one challenge tolerates. Defaults to `3`. |
| `globalSettingChallengeValidity` | `Duration` | How long a challenge stays answerable. Defaults to 5 minutes. |
| `globalSettingIssuer` | `String` | The name the authenticator app files this account under, shown beside the code. Empty (the default) means *use the application being logged into* — a framework that hardcoded it would put the same word in every deployment's authenticator. |
| `globalSettingSecretBytes` | `int` | How much entropy a generated secret carries, in bytes. Defaults to `20`. |
| `globalSettingEnrolmentAttemptsAllowed` | `int` | How many confirmation attempts one enrolment offer tolerates. Defaults to `3`. |
| `globalSettingEnrolmentValidity` | `Duration` | How long an enrolment offer stays confirmable. Defaults to 10 minutes. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `descriptor` | `Tom2FAMethodDescriptor` | *(override)* `Tom2FAMethodDescriptor.scoped('totp')` — the keys `two_factor.totp.name` / `.description` / `.icon`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issueChallenge` | `Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context)` | *(override)* Resolves the secret — throwing `TomLoginException('login.error.2fa.not-enrolled')` when there is none — and returns a spec whose `clientData` names the code shape (`digits`, `periodSeconds`) so a UI can size its input field. |
| `verifySubmission` | `Future<bool> verifySubmission(Tom2FAContext context, Tom2FASubmission submission)` | *(override)* Re-resolves the secret and compares the trimmed submission against the codes in the skew window, in constant time, then claims the matching time step in `TomTotpStepStore`: a code is accepted only for a step above the last one the account signed in with, so it is refused the second time. Rejects a submission of the wrong width before hashing. |
| `beginEnrolment` | `Future<Tom2FAEnrolmentOffer> beginEnrolment(Tom2FAContext context)` | *(override)* Generates a secret and offers it as `clientData` — the base32 string plus the `otpauth://` URI under `clientDataUriKey` — with the secret also held in the offer's server-only `enrolmentData`. |
| `confirmEnrolment` | `Future<Tom2FAEnrolment> confirmEnrolment(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted)` | *(override)* Checks `submitted` against the offered secret and yields the enrolment to store, filed under `enrolmentId: mechanismType` so re-enrolling replaces the old authenticator instead of accumulating one per attempt. The confirming code's step is claimed like a sign-in's, so it cannot answer the next login. Throws `TomLoginException` otherwise. |
| `generateSecret` | `static String generateSecret()` | A fresh base32 secret of `globalSettingSecretBytes` bytes from the framework's CSPRNG. |
| `provisioningUri` | `static String provisioningUri(String secret, Tom2FAContext context)` | The `otpauth://totp/...` URI an authenticator app scans, carrying this verifier's own digits and period. |
| `issuerFor` | `static String issuerFor(Tom2FAContext context)` | `globalSettingIssuer`, or the application being logged into when it is empty. |
| `expectedCode` | `static String expectedCode(String secret, {DateTime? at})` | The code this verifier expects right now for the base32 `secret` — the adaptor's own policy applied to `TomTotp`. For enrolment self-checks and tests. |

### TomDeliveredCode2FAService

The shape shared by every second factor that **sends a code somewhere**. Unlike
TOTP there is nothing to re-derive on pass 2, so this is the mechanism family
that actually uses `Tom2FAChallengeSpec.verificationData`: it carries a random
salt and the SHA-256 of `salt + code`, never the code, because the map travels
in a token the client holds. Delivery happens *before* the spec is built and
synchronously (`TomTemplatedMessageService.deliverNow`, not the outbox) — a code
that outlives its challenge is worse than none, so an undelivered code fails the
login rather than becoming a prompt nobody can answer. Subclasses supply six
things: `type`, `destinationOnRecord`, `maskDestination`, `deliver`,
`resolveDeliveryService` and `deliveryServiceType`.

The type parameter `S` is the delivery service the channel sends through, named
so that `requireDeliveryService` hands the subclass its own service back without
a cast. It is also what makes this family a `Tom2FAPrerequisite`: a code
mechanism with nothing to send through cannot be offered, and that has to be
answerable at registration rather than discovered at the challenge.

- **Implements:** `Tom2FAService`, `Tom2FAEnrolmentSupport`,
  `Tom2FAPrerequisite`
- **Abstract**
- **Type parameters:** `S extends Object` — the delivery service

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `destinationKey` | `String` | Key the destination is filed under in `Tom2FAEnrolment.secretData` and `Tom2FAEnrolmentOffer.enrolmentData`: `'destination'`. |
| `saltKey` | `String` | Key the code's random salt is filed under: `'salt'`. |
| `hashKey` | `String` | Key the salted hash is filed under: `'codeHash'` — named for the hash so that filing the code here would be visible at the assignment. |
| `maskedDestinationKey` | `String` | Key the *masked* destination is filed under in the client payload: `'destination'`. |
| `digitsKey` | `String` | Key the code's length is filed under in the client payload, so a UI can size its input: `'digits'`. |
| `saltBytes` | `int` | Bytes of salt per sealed code: `16` — enough that no two challenges share a salt, which is what stops a table of hashes of every six-digit code being precomputed once. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | *(abstract)* The mechanism key, and the scope its resource keys live under (`two_factor.<type>.*`). |
| `codeDigits` | `int` | *(abstract)* How many digits a generated code carries. |
| `attemptsAllowed` | `int` | *(abstract)* How many submissions one challenge tolerates. |
| `challengeValidity` | `Duration` | *(abstract)* How long a challenge stays answerable. |
| `challengeTemplateKey` | `String` | *(abstract)* Resource key prefix of the message carrying a login code. |
| `enrolmentTemplateKey` | `String` | *(abstract)* Resource key prefix of the message carrying an enrolment code. |
| `enrolmentAttemptsAllowed` | `int` | *(abstract)* How many confirmation attempts one enrolment offer tolerates. |
| `enrolmentValidity` | `Duration` | *(abstract)* How long an enrolment offer stays confirmable. |
| `sendInterval` | `Duration` | The gap required after the first code of a run to one address, doubling for each later code: 30 seconds by default. |
| `maxSendInterval` | `Duration` | The longest gap a run of codes to one address can require: 30 days by default. |
| `deliveryServiceType` | `Type` | *(abstract)* The bean type `resolveDeliveryService` looks for. A `Type` rather than a string so the "install this" diagnostics survive a rename: every message that has to name what is missing interpolates it. |
| `unmetPrerequisite` | `String?` | *(override)* `null`, unless this deployment installed no `deliveryServiceType` — in which case the adaptor could accept a challenge and send no code, so the scan leaves the mechanism out of the registry and logs this line. |
| `descriptor` | `Tom2FAMethodDescriptor` | *(override)* `Tom2FAMethodDescriptor.scoped(type)` — resource keys only, no literal text. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveDeliveryService` | `S? resolveDeliveryService()` | *(abstract)* The service this adaptor sends through, or `null` when the deployment installed none. Resolved per call rather than held: the registry constructs the adaptor before a deployment has necessarily finished installing its beans, so a service captured in a field would be captured as `null` and stay that way. |
| `requireDeliveryService` | `S requireDeliveryService()` | The delivery service, or a `Tom2FAException` (`authentication.2fa.<type>.no_service`) naming what is missing. Reached only when the prerequisite was bypassed — an adaptor registered by hand, or a service uninstalled after the scan — which is a wiring fault either way, so it is not client-throwable: the caller learns the login failed while the operator gets a logged, named cause. |
| `destinationOnRecord` | `String? destinationOnRecord(Tom2FAContext context)` | *(abstract)* The destination on the **user record**, or `null`. The asserted address; enrolment is what turns it into a proven one. |
| `maskDestination` | `String maskDestination(String destination)` | *(abstract)* `destination` reduced to what is safe to show a caller who has not yet proved anything. |
| `deliver` | `Future<void> deliver(Tom2FAContext context, {required String destination, required String code, required String templateKey, required Duration validity})` | *(abstract)* Sends `code` through this adaptor's channel. Must complete only once a transport has accepted the message, and must throw otherwise. |
| `issueChallenge` | `Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context)` | *(override)* Resolves the destination (throwing `login.error.2fa.not-enrolled` when there is none), delivers a fresh code, then returns a spec whose `clientData` holds the masked destination and the digit count and whose `verificationData` holds the sealed code. |
| `verifySubmission` | `Future<bool> verifySubmission(Tom2FAContext context, Tom2FASubmission submission)` | *(override)* Re-hashes the trimmed submission against the seal, in constant time; a match ends the address's send run. |
| `resolveDestination` | `Future<String?> resolveDestination(Tom2FAContext context)` | The destination a challenge goes to: the **confirmed** enrolment first, then the record — so an attacker who can edit a profile field cannot redirect the second factor. A malformed enrolment row is skipped rather than treated as an answer. |
| `beginEnrolment` | `Future<Tom2FAEnrolmentOffer> beginEnrolment(Tom2FAContext context)` | *(override)* Sends a code to the destination **on record** (not the confirmed one — that would be a tautology) and returns an offer carrying the sealed code and the destination in its encrypted half. Throws `login.error.2fa.no-destination` when the record names none. |
| `confirmEnrolment` | `Future<Tom2FAEnrolment> confirmEnrolment(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted)` | *(override)* Yields an enrolment only when `submitted` matches; throws `login.error.2fa.enrolment-code-invalid` (or `.enrolment-offer-invalid` for an offer with no destination) rather than returning a nullable, so an unproven destination cannot be stored by forgetting a check. `enrolmentId` is the mechanism type, making re-confirmation an upsert. |
| `requireSendAllowed` | `Future<void> requireSendAllowed(String destination)` | Claims a send from the `Tom2FASendLimiter`, or refuses with `TomLoginException('login.error.2fa.send-limit')` (`TomLoginFailure.rateLimited`, `retryAfterSeconds` in its parameters). Called before every challenge and enrolment code is generated; the claim stands whether delivery then succeeds or not. |
| `deliverOrFail` | `Future<void> deliverOrFail(Tom2FAContext context, {required String destination, required String code, required String templateKey, required Duration validity})` | Calls `deliver` and turns an unclassified failure into `TomLoginException('login.error.2fa.delivery-failed')`, logged, with the cause attached. `TomLoginException` and `Tom2FAException` pass through unchanged — both are already classified, and a wiring fault has a different owner from a relay that is down. |
| `localeFor` | `TomTextLocale? localeFor(Tom2FAContext context)` | The principal's stored language first, then the login attempt's client locale, then `null` so the bundle set applies its own default. |
| `templateParameters` | `Map<String, Object?> templateParameters(Tom2FAContext context, {required String code, required Duration validity})` | `code`, `minutes`, `username`, `firstname`, `lastname`, `application` — supplied whether or not a template mentions them. |
| `generateNumericCode` | `static String generateNumericCode(int digits)` | A decimal code from `RsaKeyHelper.getSecureRandom()`, rejection-sampled so `0`–`5` are no likelier than `6`–`9`. |
| `sealCode` | `static Map<String, Object?> sealCode(String code)` | `code` reduced to a fresh salt and a SHA-256 — the only form of it that may travel. |
| `matchesSealedCode` | `static bool matchesSealedCode(Map<String, Object?> sealed, String submitted)` | Whether `submitted` is the code `sealed` was built from. `false`, never a throw, for a malformed or absent seal. |
| `constantTimeEquals` | `static bool constantTimeEquals(String a, String b)` | Compares without leaking, through timing, how much of a submission was right. |

### TomEmailCode2FAService

A one-time code delivered by email (`@Tom2FAAdaptor('email')`, `@tomReflector`).
Resolves `TomEmailService` from the bean locator at call time. A deployment that
registered none does not normally reach the adaptor at all — the unmet
prerequisite keeps `'email'` out of the registry, so it is never offered;
reached anyway (registered by hand, or the service uninstalled after the scan)
it gets `Tom2FAException('authentication.2fa.email.no_service')`, which is a
wiring fault and not a delivery failure. The address comes from the user's
confirmed `'email'` enrolment, falling back to `TomUser.email`.

- **Extends:** `TomDeliveredCode2FAService<TomEmailService>`

#### Constructors

```dart
TomEmailCode2FAService()
```

No-argument, so the registry can reflect it into life.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | The mechanism key: `'email'`. |
| `globalSettingCodeDigits` | `int` | Digits per code. Defaults to `6`, matching TOTP — the user types into the same field. |
| `globalSettingAttemptsAllowed` | `int` | Submissions one challenge tolerates. Defaults to `3`. |
| `globalSettingChallengeValidity` | `Duration` | Defaults to 10 minutes — longer than TOTP's five, because a mail may be greylisted and then has to be found in an inbox. |
| `globalSettingChallengeTemplateKey` | `String` | Resource key prefix of the login-code mail. Defaults to `'email.two_factor_code'`. |
| `globalSettingEnrolmentTemplateKey` | `String` | Resource key prefix of the enrolment mail. Defaults to `'email.two_factor_enrolment'` — a separate template, because "here is your sign-in code" and "confirm this address" are different sentences. |
| `globalSettingEnrolmentAttemptsAllowed` | `int` | Defaults to `3`. |
| `globalSettingEnrolmentValidity` | `Duration` | Defaults to 15 minutes. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | *(override)* `mechanismType` — `'email'`. |
| `codeDigits` | `int` | *(override)* Reads `globalSettingCodeDigits` (`6`). |
| `attemptsAllowed` | `int` | *(override)* Reads `globalSettingAttemptsAllowed` (`3`). |
| `challengeValidity` | `Duration` | *(override)* Reads `globalSettingChallengeValidity` (10 minutes). |
| `challengeTemplateKey` | `String` | *(override)* Reads `globalSettingChallengeTemplateKey` (`'email.two_factor_code'`). |
| `enrolmentTemplateKey` | `String` | *(override)* Reads `globalSettingEnrolmentTemplateKey` (`'email.two_factor_enrolment'`). |
| `enrolmentAttemptsAllowed` | `int` | *(override)* Reads `globalSettingEnrolmentAttemptsAllowed` (`3`). |
| `enrolmentValidity` | `Duration` | *(override)* Reads `globalSettingEnrolmentValidity` (15 minutes). |
| `deliveryServiceType` | `Type` | *(override)* `TomEmailService` — what the skip message tells an operator to install. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveDeliveryService` | `TomEmailService? resolveDeliveryService()` | *(override)* `TomEmailService.resolve()` — the installed bean, or `null`. |
| `destinationOnRecord` | `String? destinationOnRecord(Tom2FAContext context)` | *(override)* `TomUser.email`. |
| `maskDestination` | `String maskDestination(String destination)` | *(override)* Delegates to `maskEmailAddress`. |
| `deliver` | `Future<void> deliver(Tom2FAContext context, {...})` | *(override)* Renders `templateKey` through `TomEmailService.deliverNow`, addressed with the user's display name when the record has one. |
| `maskEmailAddress` | `static String maskEmailAddress(String address)` | `alice@example.com` → `a***e@example.com`. The domain is kept whole — it is what tells a user *which* inbox to open — and a local part of two characters or fewer collapses to `***`. A value with no `@` is masked opaquely rather than rejected. |

### TomSmsCode2FAService

A one-time code delivered by SMS (`@Tom2FAAdaptor('sms')`, `@tomReflector`).
Resolves `TomSmsService` from the bean locator at call time; absent, the
mechanism is skipped at the scan rather than offered, and
`authentication.2fa.sms.no_service` is what a bypassed prerequisite raises. The
two channels are judged separately, so a deployment that sends mail but has no
SMS contract keeps its mail codes. The number comes from the user's confirmed
`'sms'` enrolment, falling back to `TomUser.mobile` and then `TomUser.phone` —
the same order `TomSmsRequest.toPrincipal` uses, so a code and a notification
reach the same handset.

- **Extends:** `TomDeliveredCode2FAService<TomSmsService>`

#### Constructors

```dart
TomSmsCode2FAService()
```

No-argument, so the registry can reflect it into life.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | The mechanism key: `'sms'`. |
| `globalSettingCodeDigits` | `int` | Digits per code. Defaults to `6`. |
| `globalSettingAttemptsAllowed` | `int` | Defaults to `3`. |
| `globalSettingChallengeValidity` | `Duration` | Defaults to 5 minutes — a text arrives in seconds, and a one-time code should live no longer than it needs to. |
| `globalSettingChallengeTemplateKey` | `String` | Defaults to `'sms.two_factor_code'`. |
| `globalSettingEnrolmentTemplateKey` | `String` | Defaults to `'sms.two_factor_enrolment'`. |
| `globalSettingEnrolmentAttemptsAllowed` | `int` | Defaults to `3`. |
| `globalSettingEnrolmentValidity` | `Duration` | Defaults to 10 minutes. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `type` | `String` | *(override)* `mechanismType` — `'sms'`. |
| `codeDigits` | `int` | *(override)* Reads `globalSettingCodeDigits` (`6`). |
| `attemptsAllowed` | `int` | *(override)* Reads `globalSettingAttemptsAllowed` (`3`). |
| `challengeValidity` | `Duration` | *(override)* Reads `globalSettingChallengeValidity` (5 minutes). |
| `challengeTemplateKey` | `String` | *(override)* Reads `globalSettingChallengeTemplateKey` (`'sms.two_factor_code'`). |
| `enrolmentTemplateKey` | `String` | *(override)* Reads `globalSettingEnrolmentTemplateKey` (`'sms.two_factor_enrolment'`). |
| `enrolmentAttemptsAllowed` | `int` | *(override)* Reads `globalSettingEnrolmentAttemptsAllowed` (`3`). |
| `enrolmentValidity` | `Duration` | *(override)* Reads `globalSettingEnrolmentValidity` (10 minutes). |
| `deliveryServiceType` | `Type` | *(override)* `TomSmsService` — what the skip message tells an operator to install. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolveDeliveryService` | `TomSmsService? resolveDeliveryService()` | *(override)* `TomSmsService.resolve()` — the installed bean, or `null`. |
| `destinationOnRecord` | `String? destinationOnRecord(Tom2FAContext context)` | *(override)* The first non-blank of `TomUser.mobile`, `TomUser.phone`. |
| `maskDestination` | `String maskDestination(String destination)` | *(override)* Delegates to `maskPhoneNumber`. |
| `deliver` | `Future<void> deliver(Tom2FAContext context, {...})` | *(override)* Renders `templateKey` through `TomSmsService.deliverNow`. |
| `maskPhoneNumber` | `static String maskPhoneNumber(String number)` | `+41791234567` → `+*******4567`. The last four **digits** are kept and non-digits are preserved, so `+41 79 …` and `0041 79 …` still look like the same handset. Counted over digits rather than characters, so spacing does not change which part survives. |

### TomWebAuthn2FAService

Passkeys as a second factor (`@Tom2FAAdaptor('webauthn')`, `@tomReflector`).
Issues WebAuthn creation and request options, verifies the authenticator's
response with `TomWebAuthnVerifier`, stores one enrolment per credential, and
writes the signature counter back after every login. Offered only once
`globalSettingRelyingPartyId` is set (`Tom2FAPrerequisite`). Attestation is
requested as `none` and not verified.

- **Implements:** `Tom2FAService`, `Tom2FAEnrolmentSupport`, `Tom2FAPrerequisite`

#### Constructors

```dart
TomWebAuthn2FAService()
```

No-argument, so the registry can reflect it into life.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | `'webauthn'`. |
| `optionsKey` | `String` | `'publicKey'` — the `clientData` key the options travel under. |
| `challengeKey` | `String` | `'challenge'` — where the issued challenge is kept in the encrypted half. |
| `credentialIdKey` / `publicKeyKey` / `signCountKey` / `userHandleKey` | `String` | The keys of an enrolment's `secretData`. |
| `usernameKey` | `String` | `'username'` — the account the credential was registered for, what a sign-in without a username finds it by. |
| `signInKey` | `String` | `'signIn'` — `true` on a credential registered for sign-in ([`TomPasskeySignIn`](#tompasskeysignin)): discoverable, with user verification. |
| `globalSettingRelyingPartyId` | `String` | The registrable domain passkeys are bound to. Empty (the default) keeps the mechanism out of the registry. |
| `globalSettingRelyingPartyName` | `String` | The RP display name; the context's application when empty. |
| `globalSettingAllowedOrigins` | `Set<String>` | The origins a ceremony may run on; empty means `https://<RP id>`. |
| `globalSettingUserVerification` | `TomWebAuthnUserVerification` | Defaults to `preferred`; `required` refuses an answer without the user-verified flag. |
| `globalSettingAttemptsAllowed` | `int` | Defaults to `3`. |
| `globalSettingChallengeValidity` | `Duration` | Defaults to 5 minutes. |
| `globalSettingEnrolmentAttemptsAllowed` | `int` | Defaults to `3`. |
| `globalSettingEnrolmentValidity` | `Duration` | Defaults to 10 minutes. |
| `allowedOrigins` | `Set<String>` | *(getter)* The effective origin set. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `descriptor` | `Tom2FAMethodDescriptor` | *(override)* Scoped under `'webauthn'`. |
| `unmetPrerequisite` | `String?` | *(override)* Names the unset RP id, or `null`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issueChallenge` | `Future<Tom2FAChallengeSpec> issueChallenge(Tom2FAContext context)` | *(override)* Request options allowing every enrolled credential; `login.error.2fa.not-enrolled` when there is none. |
| `verifySubmission` | `Future<bool> verifySubmission(Tom2FAContext context, Tom2FASubmission submission)` | *(override)* Verifies the assertion against the matching credential and stores the new counter. Any failure is `false`. |
| `beginEnrolment` | `Future<Tom2FAEnrolmentOffer> beginEnrolment(Tom2FAContext context)` | *(override)* Creation options, excluding the user's existing credentials. |
| `confirmEnrolment` | `Future<Tom2FAEnrolment> confirmEnrolment(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted)` | *(override)* Verifies the registration; `login.error.2fa.webauthn-registration-invalid` on any failed check, `login.error.2fa.enrolment-offer-invalid` for an offer with no challenge. |
| `userHandleOf` | `static String userHandleOf(Tom2FAContext context)` | The opaque user handle: SHA-256 of the principal key, base64url. |
| `beginRegistration` | `static Future<Tom2FAEnrolmentOffer> beginRegistration(Tom2FAContext context, {required TomWebAuthnResidentKey residentKey, required TomWebAuthnUserVerification userVerification})` | The creation options of a new credential as an enrolment offer — `beginEnrolment` with `preferred` and the configured verification, `TomPasskeySignIn.beginRegistration` with both required. |
| `confirmRegistration` | `static Future<Tom2FAEnrolment> confirmRegistration(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted, {required TomWebAuthnUserVerification userVerification, bool signIn = false})` | Verifies the registration and returns the enrolment, with the username; `signIn` marks it for sign-in (only with user verification required). |
| `enrolmentIdOf` | `static String enrolmentIdOf(String credentialId)` | `'webauthn:<credential id>'`, the enrolment id a credential is stored under. |
| `newChallenge` | `static String newChallenge()` | A fresh 32-byte challenge, base64url, from the framework's CSPRNG. |
| `signCountOf` | `static int signCountOf(Tom2FAEnrolment enrolment)` | The stored signature counter. |

### TomWebAuthnVerifier

The WebAuthn ceremony checks (WebAuthn Level 2 §7.1, §7.2) as pure functions.
Each answers `null` for anything that fails. Not constructible.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `verifyRegistration` | `static TomWebAuthnRegisteredCredential? verifyRegistration({required TomWebAuthnRegistrationResponse response, required String expectedChallenge, required String rpId, required Set<String> allowedOrigins, required TomWebAuthnUserVerification userVerification})` | Client data (type, challenge, origin), RP id hash, flags, the attested credential id and an ES256 or RS256 COSE key. |
| `verifyAssertion` | `static TomWebAuthnVerifiedAssertion? verifyAssertion({required TomWebAuthnAuthenticationResponse response, required String expectedChallenge, required String rpId, required Set<String> allowedOrigins, required TomWebAuthnUserVerification userVerification, required String publicKey, required int storedSignCount, String? expectedUserHandle})` | Client data, RP id hash, flags, the signature, the rising counter and the user handle. |

### TomWebAuthnRegisteredCredential

A credential registration verified: `credentialId`, `publicKey` (COSE,
base64url) and `signCount`.

#### Constructors

```dart
const TomWebAuthnRegisteredCredential({
  required String credentialId,
  required String publicKey,
  required int signCount,
})
```

### TomWebAuthnVerifiedAssertion

An assertion that verified: the new `signCount`, and `userVerified`.

#### Constructors

```dart
const TomWebAuthnVerifiedAssertion({
  required int signCount,
  required bool userVerified,
})
```

### TomWebAuthnSoftwareAuthenticator

A passkey authenticator in software, for tests and bring-up **only**: a P-256
key pair in memory, `none` attestation, and deterministic ECDSA signatures.

#### Constructors

```dart
factory TomWebAuthnSoftwareAuthenticator({
  required String origin,
  bool userVerified = true,
  bool countsSignatures = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `origin` | `String` | The origin the "browser" writes into client data; settable, so a test can sign on another one. |
| `userVerified` | `bool` | Whether the user-verified flag is set. |
| `countsSignatures` | `bool` | Whether the counter moves; synced passkeys report `0`. |
| `credentialId` | `Uint8List` | The credential id (final). |
| `signCount` | `int` | The signature counter. |
| `userHandle` | `String?` | The user handle the credential was made for; set by `create`, returned by `get`. |
| `discoverable` | `bool` | Whether `create` made it with a resident key other than `discouraged`, so a request naming no credential would find it. |
| `id` | `String` | The credential id, base64url. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `create` | `TomWebAuthnRegistrationResponse create(TomWebAuthnCreationOptions options)` | Answers a creation request. |
| `get` | `TomWebAuthnAuthenticationResponse get(TomWebAuthnRequestOptions options, {String? userHandle})` | Signs a request, returning the stored user handle unless `userHandle` overrides it. Signs whatever it is asked, named or not, so a suite can show what the server does with it. |

### TomPasskeySignIn

Passkeys as a sign-in of their own: registers discoverable passkeys with user
verification and issues the request options of a sign-in without a username.
Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `globalSettingChallengeValidity` | `Duration` | How long a sign-in challenge stays answerable. Defaults to 5 minutes. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `beginSignIn` | `static Future<TomWebAuthnRequestOptions> beginSignIn({TomWebAuthnMediation mediation = TomWebAuthnMediation.conditional})` | A fresh challenge, recorded in the `TomPasskeyChallengeStore`; no allowed credentials; user verification required; conditional mediation by default. `login.error.passkey.not-configured` without a relying party id. |
| `beginRegistration` | `static Future<Tom2FAEnrolmentOffer> beginRegistration(Tom2FAContext context)` | Creation options for a signed-in principal with a required resident key and required user verification. |
| `confirmRegistration` | `static Future<Tom2FAEnrolment> confirmRegistration(Tom2FAContext context, Tom2FAEnrolmentOffer offer, String submitted)` | Verifies the answer, user-verified flag included, and stores the passkey (marked `signInKey`) in the principal's `Tom2FAEnrolmentStore`; it also answers a passkey second factor. `login.error.2fa.webauthn-registration-invalid`, `login.error.2fa.no-enrolment-store`. |

### TomPasskeyCredential

A passkey's answer to a sign-in request as the credential of a login
(`TomAuthenticationData.key`).

#### Constructors

```dart
const TomPasskeyCredential(String submission)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `submission` | `String` | The browser's answer in its submission form (`TomWebAuthnAuthenticationResponse.toSubmission`). |

### TomPasskeyChallengeStore

The sign-in challenges issued and not yet spent: a sign-in without a username
has no interim token to carry its challenge, so the server remembers it and
spends it once. `resolve()` falls back to `TomMemoryPasskeyChallengeStore.shared`.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static TomPasskeyChallengeStore resolve()` | The installed bean, or the process-wide default. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issue` | `Future<void> issue(String challenge, DateTime notAfter)` | Records `challenge` as answerable until `notAfter`. |
| `spend` | `Future<bool> spend(String challenge)` | Removes `challenge` and answers whether it was issued and still answerable — one call, so two answers cannot both be first. |

### TomMemoryPasskeyChallengeStore

The default challenge store: a map in this process, pruned of lapsed
challenges. **Per process.**

- **Implements:** `TomPasskeyChallengeStore`

#### Constructors

```dart
TomMemoryPasskeyChallengeStore()
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `TomMemoryPasskeyChallengeStore` | The instance `TomPasskeyChallengeStore.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many challenges are held. Test support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issue` | `Future<void> issue(String challenge, DateTime notAfter)` | *(override)* |
| `spend` | `Future<bool> spend(String challenge)` | *(override)* |
| `clear` | `void clear()` | Discards every challenge. Test support only. |

### TomSqlPasskeyChallengeStore

The shared passkey challenge store: the sign-in challenges in the challenge
table (`keyChallengeTable`, `tom_key_challenge`) under the kind `passkey`, so a
challenge one node issued is answered on any other, once. A challenge is spent
by one `DELETE`; every hundredth issue sweeps the lapsed passkey challenges.

- **Implements:** `TomPasskeyChallengeStore`

#### Constructors

```dart
TomSqlPasskeyChallengeStore(
  TomDataSource datasource, {
  String table = defaultKeyChallengeTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the challenges live in — its system data source (final). |
| `table` | `String` | The challenge table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `issue` | `Future<void> issue(String challenge, DateTime notAfter)` | *(override)* |
| `spend` | `Future<bool> spend(String challenge)` | *(override)* One `DELETE`: `true` for the one answer that removed an issued, unlapsed challenge. |
| `expire` | `Future<int> expire()` | Deletes the lapsed passkey challenges; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every passkey challenge. Test support. |

### TomSqlAuthenticationStores

One place to install the shared stores of authentication over one data source.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomDataSource datasource, {bool createSchema = true})` | Installs `TomSqlTotpStepStore`, `TomSqlTwoFactorAttemptStore`, `TomSqlTwoFactorSendLimiter`, `TomSqlPasskeyChallengeStore`, `TomSqlKeyChallengeStore` and `TomSqlWorkloadReplayGuard` as the beans of `TomTotpStepStore`, `Tom2FAAttemptStore`, `Tom2FASendLimiter`, `TomPasskeyChallengeStore`, `TomKeyChallengeStore` and `TomWorkloadReplayGuard`; throws `TomBeanLocatorException` when one is installed already. |

### TomPasskeyAuthenticationService

A `TomAuthenticationService` that signs in with a `TomPasskeyCredential` and
hands every other credential to `delegate` — installed wrapping the
deployment's own service, as `TomOAuthAuthenticationService` is. It spends the
challenge the browser signed, finds the credential by its id
(`Tom2FAEnrolmentLookup`), requires a credential marked for sign-in whose user
handle the answer names, verifies the assertion with user verification
required, asks `directory` for the account under the registered username and
refuses an account that is not the one that registered the passkey. It writes
the new counter back and sets `secondFactorSatisfied`. Every refusal is
`login.error.passkey.invalid`.

- **Implements:** `TomAuthenticationService`

#### Constructors

```dart
const TomPasskeyAuthenticationService({
  required TomExternalIdentityDirectory directory,
  TomAuthenticationService? delegate,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `directory` | `TomExternalIdentityDirectory` | The deployment's account lookup. |
| `delegate` | `TomAuthenticationService?` | The service for every other credential; `null` makes passkeys the only way in (`login.error.passkey.credential-not-supported`). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | *(override)* |

### TomDeviceKey

One device key, as the application's `TomDeviceKeyDirectory` answers it.

#### Constructors

```dart
TomDeviceKey({
  required String keyId,
  required Uint8List publicKey,
  required String algorithm,
  required TomPrincipal principal,
  TomAccessControlDefinition? acd,
  String? tenant,
  bool revoked = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key's id, as the device names it (final). |
| `publicKey` | `Uint8List` | The public key, raw, in the algorithm's encoding (final). |
| `algorithm` | `String` | The algorithm's name in tom_crypto's `TomSignatures`, e.g. `ed25519` (final). |
| `principal` | `TomPrincipal` | Who the key signs in as; an authenticated principal (final). |
| `acd` | `TomAccessControlDefinition` | The principal's access-control definition; empty when not given (final). |
| `tenant` | `String?` | The tenant the principal belongs to (final). |
| `revoked` | `bool` | Whether the key is revoked: known, never accepted (final). |
| `tenantedPrincipal` | `TomPrincipal` | *(getter)* `principal` with `tenant` set when it names none. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* |

### TomDeviceKeyDirectory

Which device keys exist; implemented by the application.

- **Abstract**

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `lookup` | `Future<TomDeviceKey?> lookup(String keyId)` | The key with id `keyId`, or `null`. |

### TomMemoryDeviceKeyDirectory

A `TomDeviceKeyDirectory` over a map, for tests and small deployments.

- **Implements:** `TomDeviceKeyDirectory`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `add` | `void add(TomDeviceKey key)` | Adds or replaces `key`. |
| `remove` | `void remove(String keyId)` | Removes the key with id `keyId`. |
| `lookup` | `Future<TomDeviceKey?> lookup(String keyId)` | *(override)* |

### TomKeyChallengeStore

The challenges issued and not yet spent, and the nonces of signed requests
already seen. `resolve()` falls back to `TomMemoryKeyChallengeStore.shared`; a
cluster installs `TomSqlKeyChallengeStore` as a bean.

- **Abstract**

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static TomKeyChallengeStore resolve()` | The installed bean, or the process-wide default. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issue` | `Future<void> issue(String challenge, String keyId, DateTime notAfter)` | Records `challenge` as issued for `keyId`, answerable until `notAfter`. |
| `spend` | `Future<bool> spend(String challenge, String keyId)` | Removes `challenge` and answers whether it was issued for `keyId` and is still answerable — one call, so two answers cannot both be first. |
| `claimNonce` | `Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter)` | Records `nonce` as seen for `keyId` until `notAfter`; whether it was new. |

### TomMemoryKeyChallengeStore

The default challenge store: maps in this process, pruned of lapsed entries.
**Per process.**

- **Implements:** `TomKeyChallengeStore`

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `shared` | `TomMemoryKeyChallengeStore` | The instance `TomKeyChallengeStore.resolve()` falls back to. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `size` | `int` | *(getter)* How many challenges and nonces are held. Test support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issue` | `Future<void> issue(String challenge, String keyId, DateTime notAfter)` | *(override)* |
| `spend` | `Future<bool> spend(String challenge, String keyId)` | *(override)* |
| `claimNonce` | `Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter)` | *(override)* |
| `clear` | `void clear()` | Discards everything. Test support. |

### TomSqlKeyChallengeStore

The shared challenge store: one row per challenge and per nonce in the system
table `tom_key_challenge`, so a challenge issued by one node is spent on
another and a nonce seen by one is refused by all. A challenge is spent by one
`DELETE`; a nonce is claimed by an insert that ignores a conflict, and a lapsed
one again by one conditional `UPDATE`. Every hundredth write sweeps the lapsed
rows.

- **Implements:** `TomKeyChallengeStore`

#### Constructors

```dart
TomSqlKeyChallengeStore(
  TomDataSource datasource, {
  String table = defaultKeyChallengeTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the challenges live in — its system data source (final). |
| `table` | `String` | The challenge table's name (final). |
| `createSchema` | `bool` | Whether the store creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per store. |
| `issue` | `Future<void> issue(String challenge, String keyId, DateTime notAfter)` | *(override)* |
| `spend` | `Future<bool> spend(String challenge, String keyId)` | *(override)* |
| `claimNonce` | `Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter)` | *(override)* |
| `expire` | `Future<int> expire()` | Deletes the lapsed challenges and nonces; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomKeyChallengeCredential

A device's answer to a challenge, as the credential of a login
(`TomAuthenticationData.key`).

#### Constructors

```dart
const TomKeyChallengeCredential({
  required String keyId,
  required String challenge,
  required String signature,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key's id (final). |
| `challenge` | `String` | The challenge the device answers (final). |
| `signature` | `String` | The signature, base64url (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toSubmission` | `String toSubmission()` | The answer as one JSON text, what a client sends in `TomAuthenticationMessage.password`. |
| `fromSubmission` | `static TomKeyChallengeCredential? fromSubmission(String? submission)` | The answer in `submission`, or `null` when it is not one. |
| `toString` | `String toString()` | *(override)* Names the key only. |

### TomKeyChallenge

A challenge issued for a key.

#### Constructors

```dart
const TomKeyChallenge({
  required String keyId,
  required String challenge,
  required DateTime expiresAt,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key the challenge is for (final). |
| `challenge` | `String` | The challenge, base64url (final). |
| `expiresAt` | `DateTime` | When it stops being answerable (final). |
| `message` | `Uint8List` | *(getter)* The bytes the device signs (`TomKeyChallengeAuthentication.messageOf`). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | `keyId`, `challenge` and `expiresAt` (ISO 8601, UTC), for a client. |

### TomKeyChallengeAuthentication

Issues device-key challenges and verifies the answers. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `globalSettingChallengeValidity` | `Duration` | How long a challenge stays answerable. Defaults to 2 minutes. |
| `challengeLabel` | `String` | `'tom-key-challenge-v1'` — the domain label of the signed text. |
| `maxKeyIdLength` | `int` | `191` — the longest key id accepted. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `beginChallenge` | `static Future<TomKeyChallenge> beginChallenge(String keyId)` | A fresh 32-byte challenge for `keyId`, recorded in the `TomKeyChallengeStore`; issued for any key id. `login.error.device-key.invalid-key-id` for an empty or overlong one. |
| `messageOf` | `static Uint8List messageOf(String keyId, String challenge)` | `tom-key-challenge-v1\n<keyId>\n<challenge>`, UTF-8 — what the device signs. |
| `verify` | `static Future<TomDeviceKey> verify(TomKeyChallengeCredential credential, TomDeviceKeyDirectory directory)` | The key the answer is signed with, verified: the challenge spent, the key known and not revoked, the signature valid under its algorithm. `login.error.device-key.invalid` for every refusal. |
| `decodeBase64Url` | `static Uint8List? decodeBase64Url(String text)` | `text` decoded as base64url, padded or not; `null` when it is not. |
| `refused` | `static TomLoginException refused(String why)` | The one refusal, `login.error.device-key.invalid`, with `why` logged. |

### TomKeyChallengeAuthenticationService

A `TomAuthenticationService` that signs in with a `TomKeyChallengeCredential`
and hands every other credential to `delegate`.

- **Implements:** `TomAuthenticationService`

#### Constructors

```dart
const TomKeyChallengeAuthenticationService({
  required TomDeviceKeyDirectory directory,
  TomAuthenticationService? delegate,
  bool satisfiesSecondFactor = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `directory` | `TomDeviceKeyDirectory` | The application's device keys (final). |
| `delegate` | `TomAuthenticationService?` | The service for every other credential; `null` makes device keys the only way in (final). |
| `satisfiesSecondFactor` | `bool` | Whether a verified device key also satisfies the second factor; `false`: the 2FA policy decides (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | *(override)* Verifies a device key's answer (`TomKeyChallengeAuthentication.verify`) and answers its principal, in its tenant; any other credential goes to `delegate`, or is refused with `login.error.device-key.credential-not-supported`. |

### TomKeySignedRequests

Requests signed with a device key, for clients without a session; read by
`tomDefaultAuthenticationMiddleware` for a request with no other credential,
once installed.

#### Constructors

```dart
TomKeySignedRequests({
  required TomDeviceKeyDirectory directory,
  Duration maxSkew = const Duration(minutes: 5),
})
```

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `header` | `String` | `'x-tom-key-signature'` — the request header carrying the signature. |
| `requestLabel` | `String` | `'tom-key-request-v1'` — the domain label of the signed text. |
| `current` | `TomKeySignedRequests?` | *(getter)* The installed check, or `null`: signed requests are not read. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `directory` | `TomDeviceKeyDirectory` | The application's device keys (final). |
| `maxSkew` | `Duration` | How far a request's time may be from the server's, either way (final). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomKeySignedRequests check)` | Installs `check`. |
| `reset` | `static void reset()` | Removes the installed check. |
| `messageOf` | `static Uint8List messageOf({required String keyId, required String method, required String pathAndQuery, required String time, required String nonce, required List<int> body})` | The text a client signs: the domain label, the key id, the method upper case, the path with its query, the time, the nonce and the base64url SHA-256 of the body, one per line. |
| `headerOf` | `static String headerOf({required String keyId, required String time, required String nonce, required String signature})` | `keyId=…;time=…;nonce=…;signature=…`. |
| `pathAndQueryOf` | `static String pathAndQueryOf(Request request)` | The path with its query of `request`, as the client signed it. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomDeviceKey?> authenticate(Request request, List<int> body)` | The key that signed `request`, or `null` when it carries no signature or the signature is refused — malformed, outside the time window, unknown or revoked key, not verifying, or a nonce used before (logged). |

### TomRequestBody

The body of a request, read once on demand and handed on unchanged: an
authenticator that verifies a signature over the body reads it here, and the
handler still reads the whole body.

#### Constructors

```dart
TomRequestBody(Request request)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `isRead` | `bool` | *(getter)* Whether the body has been read. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `bytes` | `Future<Uint8List> bytes()` | The body's bytes, read on the first call, the same bytes afterwards. |
| `text` | `Future<String> text()` | The body as UTF-8 text. |
| `handOn` | `Request handOn(Request request)` | `request` with the body as read, when it was read; else `request`. |

### TomRequestAuthentication

What an authenticator answers about a request that carries its credentials:
`TomRequestAuthenticated` or `TomRequestAuthenticationRefused`. Sealed.

### TomRequestAuthenticated

The credentials verified: the request runs as `principal`, in `principal`'s
tenant.

- **Extends:** `TomRequestAuthentication`

#### Constructors

```dart
const TomRequestAuthenticated(TomPrincipal principal)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `principal` | `TomPrincipal` | The principal, with its roles and tenant (final). |

### TomRequestAuthenticationRefused

The credentials are the authenticator's but do not verify: the request is
answered with `status` and `response()`'s body before any handler runs.

- **Extends:** `TomRequestAuthentication`

#### Constructors

```dart
const TomRequestAuthenticationRefused({
  int status = 401,
  required String errorKey,
  required String message,
  Map<String, Object?>? details,
  Object? body,
  Map<String, String> headers = const {},
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `status` | `int` | The HTTP status (final). |
| `errorKey` | `String` | The error key (final). |
| `message` | `String` | For people (final). |
| `details` | `Map<String, Object?>?` | More about the refusal, or null (final). |
| `body` | `Object?` | The body to answer with instead of the default (a JSON value), or null (final). |
| `headers` | `Map<String, String>` | Headers to answer with, e.g. `WWW-Authenticate` (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `response` | `Response response()` | The answer: `body`, else `{error, message, details?}`, as JSON with `status` and `headers`. |

### TomRequestAuthenticator

An application's authenticator of its own credentials. Abstract.

#### Constructors

```dart
const TomRequestAuthenticator()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomRequestAuthentication?> authenticate(Request request, TomRequestBody body)` | Null when `request` carries none of its credentials; `TomRequestAuthenticated` when they verify; `TomRequestAuthenticationRefused` when they are its but do not verify. |
| `readsAuthorizationScheme` | `bool readsAuthorizationScheme(String scheme)` | Whether an `Authorization` header of `scheme` (lower case; `bearer` for a non-JWT bearer) is its; such a header is not logged as unreadable. Default false. |

### TomRequestAuthenticators

The installed authenticators, process-wide, asked in order by
`tomDefaultAuthenticationMiddleware` about a request nothing else
authenticated (after the JWT, API key, key-signed request and client
certificate). Statics only.

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `current` | `List<TomRequestAuthenticator>` | *(getter)* The installed authenticators, in order (empty: none): the application's, then those protocol features contributed. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(List<TomRequestAuthenticator> authenticators)` | Installs `authenticators`, asked in this order. |
| `contribute` | `static void contribute(List<TomRequestAuthenticator> authenticators)` | Sets the authenticators protocol features contribute (`TomProtocolFeatures.install`), asked after the application's own; an application installing its own keeps them. |
| `reset` | `static void reset()` | Removes them, the contributed ones included. |
| `readsScheme` | `static bool readsScheme(String scheme)` | Whether an installed authenticator reads an `Authorization` header of `scheme`. |

### TomWorkloadIdentityCredential

A workload's proof: its `platform` and the `proof` text that platform's
verifier reads.

```dart
const TomWorkloadIdentityCredential({required String platform, required String proof})
```

| Member | Description |
| --- | --- |
| `platform`, `proof` | `String` (final). |
| `toSubmission()` | `String`: `{"platform", "proof"}` as JSON, the login's password. |
| `fromSubmission(submission)` | static: the credential, or `null` when it is none. |

### TomWorkloadAdmission

What an identity is admitted as.

```dart
TomWorkloadAdmission({required TomPrincipal principal, TomAccessControlDefinition? acd, String? tenant})
```

| Member | Description |
| --- | --- |
| `principal` | `TomPrincipal` (final). |
| `acd` | `TomAccessControlDefinition` (final). |
| `tenant` | `String?` (final). |
| `tenantedPrincipal` | *(getter)* `principal` with `tenant` set when it names none. |

### TomWorkloadIdentityPolicy

The application's decision. Abstract:
`Future<TomWorkloadAdmission?> admit(TomWorkloadIdentity identity)` — the
admission, or `null` when it is not admitted.

### TomWorkloadIdentityRule

One rule of a `TomWorkloadIdentityRules` policy.

```dart
const TomWorkloadIdentityRule({
  required String platform,
  String account = '*',
  String principal = '*',
  Map<String, String> attributes = const {},
  String? username,
  List<String> roles = const [],
  String? tenant,
})
```

| Member | Description |
| --- | --- |
| `platform`, `account`, `principal`, `attributes` | What it matches: patterns `*`, a prefix ending in `*`, or exact. |
| `username` | The template (`{account}`, `{principal}`, `{attribute:<name>}`); `null`: the identity's key. |
| `roles`, `tenant` | What it admits as. |
| `matches(identity)` | `bool`. |
| `usernameOf(identity)` | `String`. |

### TomWorkloadIdentityRules

- **Extends:** `TomWorkloadIdentityPolicy`

`const TomWorkloadIdentityRules(List<TomWorkloadIdentityRule> rules)`: the
first rule that matches admits, as an authenticated principal with the rule's
roles and tenant (the identity in the user's attributes `workloadPlatform`,
`workloadAccount`, `workloadPrincipal`).

### TomWorkloadAdmitted

`const TomWorkloadAdmitted(TomWorkloadIdentity identity, TomWorkloadAdmission admission)`:
the verified identity and what it was admitted as.

### TomWorkloadIdentityAuthentication

The provider: verifiers by platform, the policy, the cache.

- **Extends:** `TomRequestAuthenticator`

```dart
TomWorkloadIdentityAuthentication({
  required List<TomWorkloadIdentityVerifier> verifiers,
  required TomWorkloadIdentityPolicy policy,
  Duration maxCacheFor = const Duration(minutes: 15),
  int maxCacheEntries = 10000,
  DateTime Function()? clock,
})
```

| Member | Description |
| --- | --- |
| `scheme` | static `'workload'`: the `Authorization` scheme. |
| `verifiers` | `Map<String, TomWorkloadIdentityVerifier>` by platform (final). |
| `policy`, `maxCacheFor`, `maxCacheEntries` | The settings (final). |
| `verifications` | `int`: proofs verified, not answered from the cache. |
| `cacheSize` | *(getter)* proofs cached. |
| `admit(credential)` | `Future<TomWorkloadAdmitted>`: verified (or cached), admitted; throws `TomLoginException` `login.error.workload-identity.invalid` or `.unavailable`. |
| `clearCache()` | Forgets every cached result. |
| `refused(why)` | static: the one refusal, `why` logged. |
| `authenticate(request, body)` | *(override)* `Workload <platform> <proof>`: the admitted principal, or refused 401 / 503; null for other schemes. |
| `readsAuthorizationScheme(scheme)` | *(override)* `workload`. |

### TomWorkloadIdentityAuthenticationService

A `TomAuthenticationService` that signs workloads in with a
`TomWorkloadIdentityCredential` and hands every other credential to
`delegate`.

- **Implements:** `TomAuthenticationService`

```dart
const TomWorkloadIdentityAuthenticationService({
  required TomWorkloadIdentityAuthentication authentication,
  TomAuthenticationService? delegate,
  bool satisfiesSecondFactor = true,
})
```

| Member | Description |
| --- | --- |
| `authentication`, `delegate`, `satisfiesSecondFactor` | (final). |
| `authenticateUser(authData)` | *(override)* Admits the workload and answers its principal, in its tenant; any other credential goes to `delegate`, or is refused with `login.error.workload-identity.credential-not-supported`. |

### TomWorkloadReplayGuards

Resolves the `TomWorkloadReplayGuard` a workload identity verifier is built
with (`TomAwsCallerIdentityVerifier(replayGuard: TomWorkloadReplayGuards.resolve())`).

| Member | Signature | Description |
| --- | --- | --- |
| `shared` | `static final TomMemoryWorkloadReplayGuard shared` | The process-wide guard `resolve` falls back to. |
| `resolve` | `static TomWorkloadReplayGuard resolve()` | The bean installed as `TomWorkloadReplayGuard` (`TomSqlAuthenticationStores.install` installs `TomSqlWorkloadReplayGuard`), else `shared`. Never null. |

### TomSqlWorkloadReplayGuard

The shared replay guard: one row per accepted single-use workload proof in the
system table `tom_workload_proof`, keyed by the id its verifier claims it under
(`aws:<signature>`). `claim` is one insert a row of the proof refuses — read as
`false` — so a proof accepted through one node is refused through every other;
a record whose `not_after` passed is taken over by one conditional `UPDATE`.
Every hundredth claim sweeps the lapsed rows.

- **Implements:** `TomWorkloadReplayGuard` (`tom_core_cloud_credentials`)

#### Constructors

```dart
TomSqlWorkloadReplayGuard(
  TomDataSource datasource, {
  String table = defaultWorkloadProofTable,
  bool createSchema = true,
  DateTime Function()? clock,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the spent proofs live in — its system data source (final). |
| `table` | `String` | The spent-proof table's name (final). |
| `createSchema` | `bool` | Whether the guard creates its table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table when `createSchema` asks for it; once per guard. |
| `claim` | `Future<bool> claim(String proofId, DateTime notAfter)` | *(override)* `true` for the one claim that recorded the proof, or took over a lapsed record. |
| `expire` | `Future<int> expire()` | Deletes the records that lapsed; answers how many. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every row. Test support. |

### TomPasswordPepperConfiguration

Installs tom_crypto's `TomPasswordPeppers` from the server configuration:
`passwordPeppers` (a map of version → key text, each typically a
`secret:<provider>:<path>` reference that tom_core_secrets resolves) and
`passwordPepperVersion` (the version new hashes are made with). The UTF-8
bytes of a value are the key. `TomServer.start()` calls it when the
application installed no peppers of its own. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `peppersKey` | `String` | `'passwordPeppers'`. |
| `versionKey` | `String` | `'passwordPepperVersion'`. |
| `minimumKeyBytes` | `int` | `16` — the fewest bytes a pepper key may have. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `installFromConfiguration` | `static bool installFromConfiguration([TomServerConfigResourceProvider? config])` | Reads both keys (from the server configuration by default) and installs them; answers whether anything was installed — configuring neither installs nothing. Throws `TomConfigurationException` `configuration.password_peppers.incomplete` (one key without the other), `.not_a_map`, `.invalid_version` (a version that is not a whole number), `.key_too_short`, `.unknown_version` (a current version with no key). |

### TomAuthenticationInfo

The successful outcome of a `TomAuthenticationService.authenticateUser` call:
pairs the authenticated principal with its access-control definition.

#### Constructors

```dart
TomAuthenticationInfo(
  TomPrincipal principal,
  TomAccessControlDefinition acd, {
  bool secondFactorSatisfied = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `principal` | `TomPrincipal` | The authenticated principal (identity, locale, and user record). |
| `acd` | `TomAccessControlDefinition` | The principal's access-control definition (groups and roles). |
| `secondFactorSatisfied` | `bool` | Whether the credential already proved a second factor (a passkey verified with user verification), so the login completes without a challenge. Only a service that verified such a credential sets it. |

### TomDummyAuthenticationService

A no-op `TomAuthenticationService` that authenticates any non-`"GUEST"` user.
Provided as the default so a freshly scaffolded server can issue tokens; logs an
error on every call unless `showErrorMessage` is cleared.

- **Implements:** `TomAuthenticationService`

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `showErrorMessage` | `bool` | Whether to log the "you are using the dummy service" error on each call. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | *(override)* Builds a dummy principal (authenticated when username is not `"GUEST"`) and returns it. |

### TomAuthenticationServer

Orchestrates the server-side login flow and issues JWT tokens
(reflection-discoverable, `@tomReflector`). A server endpoint subclasses this
and exposes the pass methods as HTTP endpoints. The service used per flow is
selected via the static globals; the issued tokens' issuer, audience and
signing key are `TomJwtSigning.current`'s, and a verify-only server refuses to
issue with `jwt.keys.verify_only`.

Every issued token is bound to the tenant the login runs in: the principal's
`tenant` is set to `TomTenantContext.currentId` before the tokens are minted, so
they carry it as the `tenant` claim, and a principal the authentication service
already placed in another tenant is refused with `login.error.tenant-mismatch`
(`TomLoginFailure.accountProblem`).

With a `TomSignInOrganizationDirectory` installed, every login settles its
organization against the user's memberships before the second factor is decided
(`TomSignInOrganizations.settle`); `switchOrganization` issues tokens for another
organization within a session.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `switchAuditTarget` | `static const String` | `'session.organizationSwitched'` — the audit target a switch of the sign-in organization is recorded under. |
| `globalSettingUserAuthenticationService` | `TomAuthenticationService` | The service used for authenticated-user logins (pass 1). Defaults to `TomDummyAuthenticationService()`. |
| `globalSettingGuestAuthenticationService` | `TomAuthenticationService` | The service used for guest logins. Defaults to `TomDummyAuthenticationService()`. |
| `globalSettingIsAdministrator` | `bool Function(TomPrincipal principal)?` | Whether a principal signs in as an administrator — the administrator session limits. `null`: nobody does. |
| `globalSettingSessionPrincipalResolver` | `Future<TomAuthenticationInfo> Function(TomSessionRecord session)?` | Resolves a renewed session's current principal and grants; `null`: the presented token's. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `sessionSecretOf` | `static String? sessionSecretOf(TomAuthenticationResult result)` | The cookie secret of the session `result` opened or stepped up — held beside the result, never in it — for `TomSessionCookie.attachSession`. |

#### Constructors

```dart
TomAuthenticationServer()
```

The implicit default constructor.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateGuest` | `Future<TomAuthenticationResult> authenticateGuest(TomAuthenticationMessage m)` | Authenticates a guest login via `globalSettingGuestAuthenticationService`. |
| `authenticatePass1` | `Future<TomAuthenticationResult> authenticatePass1(TomAuthenticationMessage m, {TomSessionKind kind = TomSessionKind.interactive})` | First pass: validates user credentials via `globalSettingUserAuthenticationService` and issues tokens on success; `kind` opens a break-glass, account-recovery or setup session, which asks no sign-in callout. |
| `authenticatePass2` | `Future<TomAuthenticationResult> authenticatePass2(TomAuthenticationMessage m, {TomClientJwtToken? challengeToken})` | Second pass: answers the challenge issued by pass 1. The submitted factor travels in `m.password`; the challenge is recovered from the interim token the client presents as its bearer (`challengeToken` overrides that lookup, defaulting to the request zone's token). Returns the completed token pair, a re-issued interim token with `login.error.2fa.invalid-code`, or a failed result carrying `login.error.2fa.attempts-exhausted` / `.expired` / `.no-challenge` / `.unsupported-mechanism`. |
| `authenticateUser` | `Future<TomAuthenticationResult> authenticateUser(TomAuthenticationMessage m, bool guestLogin, {TomSessionKind kind = TomSessionKind.interactive})` | Runs a login: builds `TomAuthenticationData`, delegates to the guest or user service per `guestLogin`, and encodes the principal into the authentication/authorization JWTs of the result. After the credential check the sign-in decision point is asked (`TomSignInPolicies`): a block is `login.error.signin.blocked`, a remembered device leaves out the settings' factor, a required (phishing-resistant) factor is challenged whatever the settings say. What follows is the policy's to decide and not the principal's: the server asks `Tom2FAPolicy.resolve().decideFor(context)` once, and a decision that `isSatisfiedWithoutFactor` completes the login here. Otherwise it challenges the user's primary enrolled mechanism among those the decision permits — or offers enrolment instead, when a `Tom2FAEnrolmentStore` is installed and the user has none — and returns an interim token either way. Fails on `login.error.2fa.unsupported-mechanism` when no mechanism the decision permits has an adaptor in `Tom2FARegistry`. The default policy `TomPrincipalFlag2FAPolicy` reads `requires2FA` and `twoFactorType` off the principal, so a deployment that installs none keeps the pre-policy behaviour; one that installs `TomRole2FAPolicy` gets a second factor for principals whose `requires2FA` is false. |
| `authenticateExternal` | `Future<TomAuthenticationResult> authenticateExternal(TomAuthenticationMessage m, Object credential, {String method = TomAmr.federated})` | Authenticates a login whose credential was established by an external identity provider, and completes it exactly as a password login does. `credential` travels in `TomAuthenticationData.key` — the slot a password would occupy — and is verified by `globalSettingUserAuthenticationService`, which a deployment offering external identity wraps in a `TomOAuthAuthenticationService`. Adds no second way to authenticate: the 2FA policy, the enrolment offer, the stored-timezone resolution and the claim set all come from the same continuation `authenticateUser` reaches, so this method raises no error keys of its own. |
| `authenticateRecoveryCode` | `Future<TomAuthenticationResult> authenticateRecoveryCode(TomAuthenticationMessage m, {TomClientJwtToken? challengeToken})` | Answers a pending challenge with a recovery code (`TomRecoveryCodes`) instead of the challenged factor, the code in `m.password`. Everything else is `authenticatePass2`'s — one answer per token, a wrong code spends an attempt and re-issues the token, an accepted code completes the login and is used up. |
| `refresh` | `Future<TomAuthenticationResult> refresh(TomAuthenticationMessage m, {String? keyThumbprint, TomClientJwtToken? token})` | Renews a session by the refresh token in `m.password`: a new pair and the next refresh token (`TomSessions.refresh`). The principal is `globalSettingSessionPrincipalResolver`'s, else the presented token's, which must name the session and not be revoked (`login.error.session.reauthorize`). A session failure is answered `login.error.session.*`; `login.error.session.none` without sessions. The sign-in decision point is asked again first: a block is `login.error.signin.blocked`, a required factor the session lacks `login.error.signin.second-factor-required`, and the token stays unspent. The tokens carry the session's last callout claims, with no callout. |
| `signInBlocked` · `signInFactorRequired` · `calloutDenied` | `static TomLoginException signInBlocked()` · `static TomLoginException signInFactorRequired()` · `static TomLoginException calloutDenied()` | The refusals `login.error.signin.blocked`, `login.error.signin.second-factor-required` and `login.error.signin.callout-denied`. |
| `logout` | `Future<bool> logout({TomClientJwtToken? token})` | Ends the session the token (the request's) names (`signOut`) on every node; whether one ended. |
| `logoutEverywhere` | `Future<int> logoutEverywhere({TomClientJwtToken? token})` | Ends every session of the token's user; how many. |
| `beginStepUp` | `Future<TomAuthenticationResult> beginStepUp(TomAuthenticationMessage m, {TomClientJwtToken? token})` | A challenge for the user's second factor, answered through `authenticatePass2` into the same session. `login.error.step_up.no_session`, `login.error.step_up.no_factor`. |
| `authenticateKeyRecovery` | `Future<TomAuthenticationResult> authenticateKeyRecovery(TomAuthenticationMessage m)` | The key-recovery sign-in: password and one-time password in `m.password` (`TomKeyRecoveryCredential`); a `keyRecovery` session signed by a key of its own, without refresh token. `login.error.key_recovery.not_needed`, `.invalid`, `.no_right`, `.code_invalid`, `.blocked` (a sign-in policy's key in `policyKey`). |
| `stepUpWithKeyRecoveryCode` | `Future<TomAuthenticationResult> stepUpWithKeyRecoveryCode(TomAuthenticationMessage m, {TomClientJwtToken? token})` | Steps a key-recovery session up with another one-time password, for a holder without a second factor (`login.error.step_up.factor_required` otherwise, `login.error.step_up.refused` outside such a session). |
| `beginPasskeySignIn` | `Future<TomWebAuthnRequestOptions> beginPasskeySignIn()` | `TomPasskeySignIn.beginSignIn`: the request options of a passkey sign-in without a username. |
| `beginKeyChallenge` | `Future<TomKeyChallenge> beginKeyChallenge(String keyId)` | `TomKeyChallengeAuthentication.beginChallenge`: a single-use challenge for the device key `keyId`. |
| `authenticateKeyChallenge` | `Future<TomAuthenticationResult> authenticateKeyChallenge(TomAuthenticationMessage m)` | Signs in with a device's answer (in `m.password`, `TomKeyChallengeCredential.toSubmission`), handed through `authenticateExternal`; a malformed answer is `login.error.device-key.invalid`. |
| `authenticateWorkloadIdentity` | `Future<TomAuthenticationResult> authenticateWorkloadIdentity(TomAuthenticationMessage m)` | Signs a workload in by its cloud identity (in `m.password`, `TomWorkloadIdentityCredential.toSubmission`), handed through `authenticateExternal`; a malformed submission is `login.error.workload-identity.invalid`. |
| `authenticatePasskey` | `Future<TomAuthenticationResult> authenticatePasskey(TomAuthenticationMessage m)` | Signs in with the passkey's answer (in `m.password`, submission form), handed as a `TomPasskeyCredential` through `authenticateExternal`; no username needed. A passkey verified with user verification completes without a challenge. |
| `beginTwoFactorEnrolment` | `Future<TomAuthenticationResult> beginTwoFactorEnrolment(TomAuthenticationMessage m, {TomClientJwtToken? enrolmentToken})` | Enrolment pass 1: begins setting up the mechanism the user chose. The mechanism key travels in `m.password`; the offer is recovered from the interim token the client presents as its bearer (`enrolmentToken` overrides that lookup for tests running without a request zone). Returns an interim token whose public claims carry the mechanism's `Tom2FAEnrolmentOffer.clientData` — for TOTP the secret and the `otpauth://` URI to scan — and whose encrypted section carries the whole offer. Refuses a mechanism absent from the offer this token was issued with, failing on `login.error.2fa.enrolment-not-offered` or `.unsupported-mechanism`. |
| `completeTwoFactorEnrolment` | `Future<TomAuthenticationResult> completeTwoFactorEnrolment(TomAuthenticationMessage m, {TomClientJwtToken? enrolmentToken})` | Enrolment pass 2: confirms the offer and completes the login. The typed confirmation travels in `m.password`. On success the factor is written to the `Tom2FAEnrolmentStore` and the full token pair is issued immediately, with no further challenge. A wrong code stores nothing and re-issues the same offer with one attempt spent, exactly as `authenticatePass2` does, until `Tom2FAEnrolmentOffer.attemptsAllowed` is exhausted. Fails on `login.error.2fa.enrolment-offer-invalid` / `.enrolment-expired` / `.enrolment-attempts-exhausted` / `.unsupported-mechanism` / `.enrolment-unavailable`. |
| `skipTwoFactorEnrolment` | `Future<TomAuthenticationResult> skipTwoFactorEnrolment(TomAuthenticationMessage m, {TomClientJwtToken? enrolmentToken})` | Declines a skippable enrolment offer and completes the login with no factor. A pass of its own rather than a flag on `completeTwoFactorEnrolment`, because "I set up a factor" and "I chose not to" are different events with different consequences — only the second spends a grace login. Refuses unless the presented token, which this server signed, says the offer was skippable; fails on `login.error.2fa.enrolment-required` or `.no-enrolment`. |
| `signInOrganizations` | `Future<TomSignInOrganizations> signInOrganizations({TomPrincipal? principal})` | The organizations the session's principal (or `principal`) may sign in for, as the installed `TomSignInOrganizationDirectory` answers. Throws `login.error.not-authenticated` without a fully signed-in principal, `login.error.organization.no-directory` without a directory. |
| `switchOrganization` | `Future<TomAuthenticationResult> switchOrganization(TomAuthenticationMessage m, {TomPrincipal? principal})` | Issues new tokens for the session's principal (or `principal`) signed in for `m.organization`, without a credential check; the second factor carries over. Refuses a non-member organization (`login.error.organization.not-member`), a list offering no choice (`login.error.organization.choice-not-offered`), a session not fully signed in and a missing directory, as a failed result. Audits the switch under `switchAuditTarget` with the previous and the new organization. The callouts are asked again (`TomCalloutStage.organizationSwitch`): their claims replace the session's and are in the tokens; a denial is `login.error.signin.callout-denied`. |

### TomSignInOrganization

One organization a principal may sign in for. Immutable. In
`authentication/sign_in_organization.dart`.

```dart
const TomSignInOrganization(String id, {String? name})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The organization's id — what `TomPrincipal.organization` and the `organization` claim carry. |
| `name` | `String?` | The display name, or `null`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | `id` and, when set, `name`. |
| `toString` | `String toString()` | *(override)* The id, with the name. |

### TomOrganizationFallback

What a sign-in naming an organization the user is not a member of does.

| Value | Meaning |
| --- | --- |
| `refuse` | The sign-in is refused with `login.error.organization.not-member`. |
| `useDefault` | The sign-in is for the user's default organization instead. |

### TomSignInOrganizations

The organizations one principal may sign in for, the default among them, and
whether the user may choose. Immutable.

```dart
TomSignInOrganizations(
  List<TomSignInOrganization> organizations, {
  String? defaultOrganization,
  bool choiceOffered = false,
  TomOrganizationFallback fallback = TomOrganizationFallback.refuse,
})
```

Throws `ArgumentError` when `defaultOrganization` is not one of
`organizations`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `organizations` | `List<TomSignInOrganization>` | The organizations, in the order a client lists them; unmodifiable. |
| `defaultOrganization` | `String?` | The organization a sign-in naming none is for, or `null` when the user has none. |
| `choiceOffered` | `bool` | Whether the user may choose — at sign-in and by switching. |
| `fallback` | `TomOrganizationFallback` | What a sign-in naming a non-member organization does. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `contains` | `bool contains(String id)` | Whether `id` is one of `organizations`. |
| `settle` | `String settle(String? requested)` | The organization a sign-in that named `requested` is for: `requested` for a member, the default for none, the default or `login.error.organization.not-member` for a non-member per `fallback`; `login.error.organization.none` when the user has no organization. |
| `notMember` | `static TomLoginException notMember(String organization)` | The `login.error.organization.not-member` refusal. |
| `toJson` | `Map<String, Object?> toJson()` | `organizations`, `defaultOrganization`, `choiceOffered`. |

### TomSignInOrganizationDirectory

What a deployment installs (a bean) so that the sign-in organization is checked
and can be changed.

- **Kind:** `abstract interface class`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `organizationsFor` | `Future<TomSignInOrganizations> organizationsFor(TomPrincipal principal)` | The organizations `principal` may sign in for. |
| `signInFor` | `Future<TomAuthenticationInfo> signInFor(TomPrincipal principal, String organization)` | The principal signed in for `organization` and the access-control definition of its rights there, without a credential check — at sign-in when the settled organization differs from the service's, and for a switch. |
| `resolve` | `static TomSignInOrganizationDirectory? resolve()` | The installed bean, or `null`. |

### TomServiceCredential

The deployment's own login credential and where to present it. The `credential`
is secret-bearing: supplied out-of-band (OS environment, `.env`, command line)
and never written into a spec or a checked-in configuration tree. `toString` is
redacted.

#### Constructors

```dart
const TomServiceCredential({
  required Uri loginUri,
  required String username,
  required String credential,
  String organization = '',
  String application = '',
  String process = '',
  String client = '',
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `loginUri` | `Uri` | Absolute URI of the auth server's login endpoint. |
| `username` | `String` | The service account's login name. |
| `credential` | `String` | The service account's secret. Never logged, never serialised anywhere but into the login request body. |
| `organization` | `String` | The organization — a business unit within the tenant — presented with the login; empty when the deployment has none. |
| `application` | `String` | The application the deployment logs into. |
| `process` | `String` | The process (sub-context of `application`) the deployment logs into. |
| `client` | `String` | The client identifier the login originates from. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fromConfiguration` | `static TomServiceCredential? fromConfiguration(TomBaseServerConfiguration config)` | Reads the credential out of `config`, or returns `null` when self-login is not (or only partially) configured — the supported, silent default. All three required values count as absent when they are **whitespace**, the credential included; the trim decides only *whether* one was configured, and the value is carried through as written. |
| `toRequestBody` | `String toRequestBody()` | The login request body, shaped as the kernel's `TomAuthenticationMessage`. Written by hand so the credential never passes through a general-purpose serialiser. The identity fields come from the credential; the three locale fields are **read from `TomAuthenticationMessage`'s own defaults**, because a deployment is a process rather than a device and has no locale to assert. |

### TomServiceLoginTransport

One JSON POST, behind a seam, so the self-login flow can be tested without a
live auth server and so a deployment whose auth server speaks a different
dialect can swap the one HTTP call.

- **Abstract**

#### Constructors

```dart
const TomServiceLoginTransport()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `postJson` | `Future<TomServiceLoginResponse> postJson(Uri uri, String body)` | POSTs `body` as `application/json` to `uri` and returns the raw response. |

### TomServiceLoginResponse

The raw result of a `TomServiceLoginTransport.postJson` call.

#### Constructors

```dart
const TomServiceLoginResponse(int statusCode, String body)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `statusCode` | `int` | The HTTP status code. |
| `body` | `String` | The response body, decoded as text. |
| `isSuccess` | `bool` | Whether the status is in the 2xx range. |

### TomHttpServiceLoginTransport

The live transport, over the kernel's `TomServerChannel`. The call is made with
`includeBearerAuthentication: false` — the server has no bearer of its own yet,
which is precisely what this call obtains.

- **Extends:** `TomServiceLoginTransport`

#### Constructors

```dart
const TomHttpServiceLoginTransport()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `postJson` | `Future<TomServiceLoginResponse> postJson(Uri uri, String body)` | *(override)* Opens a `TomServerChannel` to the URI's host and port (scheme default when unspecified), POSTs the body, and closes the channel. |

### TomServerSelfLoginException

Raised when a *configured* deployment fails to log itself in. Never raised for
an unconfigured deployment — that path returns `false` instead. Constructed with
`clientThrow: false`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomServerSelfLoginException(
  String key,
  String defaultUserMessage, {
  TomServerCallError? serverCallError,
  Object? rootException,
})
```

`serverCallError` carries the kernel's account of the outbound HTTP call when
the failure came from one — the status, the body, the underlying exception —
which is what turns "could not be reached" from a sentence an operator reads
into a value anything can branch on. It never reaches a client: this type masks
its message, and `tomErrorEnvelope` does not serialise the field.

Keys raised: `server.selflogin.unreachable`, `server.selflogin.rejected`,
`server.selflogin.bad_response`, `server.selflogin.no_token`,
`server.selflogin.bad_token`.

### TomServerSession

What a self-login produced: the deployment's principal, and how long the tokens
that carry it are good for. The expiry is here rather than inferred by the
caller because it is the one fact renewal is scheduled against.

#### Constructors

```dart
const TomServerSession({
  required TomPrincipal principal,
  required DateTime expiresAt,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `principal` | `TomPrincipal` | The deployment, as a principal (final). |
| `expiresAt` | `DateTime` | The **earlier** of the two tokens' expiries — the session is only as good as its shorter half, and a still-valid authentication token beside an expired authorization token is a principal whose grants have lapsed. Never absent: a session is built only from live tokens, and a token without `exp` is refused (`server.selflogin.bad_token`), so every installed session has a deadline to renew against. |

### TomServerSelfLogin

Logs the deployment in as itself and installs the resulting principal, whose
entitlements are the feature grants of this deployment and therefore cap every
user's grants (the `min(user, server)` meet in the kernel's `TomAccessControl`).
Statics only — the constructor is private.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `logIn` | `static Future<TomServerSession> logIn(TomServiceCredential credential, {TomServiceLoginTransport transport = const TomHttpServiceLoginTransport(), bool decryptTokens = true})` | Logs in with `credential` and returns the deployment's session — the principal, and when its tokens expire. Throws `TomServerSelfLoginException` when the auth server is unreachable, refuses, answers in an unexpected shape, or returns a token that carries no payload. |
| `loginAndInstall` | `static Future<bool> loginAndInstall(TomBaseServerConfiguration config, {TomServiceLoginTransport transport = const TomHttpServiceLoginTransport(), bool decryptTokens = true, bool renew = true})` | Logs in from `config` and installs the principal into `TomServerPrincipal`; returns whether one was installed. Returns `false` silently when self-login is not configured, so a deployment that configures none is unaffected. `TomServer.start()` calls this itself before binding the socket; call it directly only from a process that has no `TomServer`. Schedules the renewal below unless `renew: false`. |
| `renewNow` | `static Future<bool> renewNow()` | Logs in again with the credential `loginAndInstall` used and installs the result; returns whether it succeeded. **A failure keeps the principal it has** — the old cap may be stale, and a stale cap is still a cap, where dropping it would widen every user's access at the moment the auth server became unreachable. The failure is logged and another attempt is scheduled. |
| `stopRenewal` | `static void stopRenewal()` | Cancels any scheduled renewal, leaving the installed principal in place. Not a way to drop the principal, and there is deliberately no such call: clearing it widens access. |
| `renewalDelayFor` | `static Duration renewalDelayFor(DateTime expiresAt, {DateTime? now, Duration? lead})` | How long to wait before renewing a session expiring at `expiresAt` — one lead before it, clamped to `minimumRenewalDelay` so a session shorter than the lead, or one already past, schedules a prompt attempt rather than a negative delay. Public and pure because the arithmetic has three edges and a timer is a poor place to discover which was taken. |

#### Static Members

| Member | Type | Description |
| --- | --- | --- |
| `globalSettingRenewalLead` | `Duration` | How long before expiry the next login is attempted (2 minutes). Long enough that a slow auth server does not leave the deployment capping at an expired principal, short enough that the extra logins are noise rather than load. |
| `globalSettingRenewalRetry` | `Duration` | How soon a *failed* renewal is tried again (30 seconds) — sooner than the lead, because the session is now closer to expiry than when the attempt was scheduled. |
| `minimumRenewalDelay` | `Duration` | The shortest delay the loop will schedule (1 second), reached when a session's whole life is shorter than the lead. Legitimate for very short service tokens, and a busy-wait without the clamp. |
| `installedUntil` | `DateTime?` | *(getter)* When the installed session expires, or `null` when nothing is installed or no token carried an `exp`. The fact a deployment needs to build its own renewal, exposed whether or not it uses the one here. |
| `isRenewing` | `bool` | *(getter)* Whether a renewal is currently scheduled. |

### TomOAuthException

An external-login handshake or provider configuration that could not proceed.
Raised at startup for a malformed `oauth.providers` block, and during a login
for a refused or unverifiable handshake.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomOAuthException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
  StackTrace? stack,
  bool clientThrow = false,
})
```

`clientThrow` defaults to `false` rather than to `TomServerException`'s `true`:
a misconfigured provider is an operator's problem, and its detail — endpoint
URLs, client ids — is not a caller's business. `autoLog` is the one inherited
parameter this constructor does *not* forward.

Keys raised: `oauth.config.missing_value`, `oauth.config.not_a_map`,
`oauth.config.provider_not_a_map`, `oauth.config.unknown_provider`,
`oauth.config.unknown_provisioning`, `oauth.config.invalid_clock_skew`,
`oauth.config.invalid_max_age`, `oauth.config.invalid_role_mapping`, `oauth.config.discovery_not_loaded`,
`oauth.config.discovery_failed`, `oauth.config.discovery_issuer_mismatch`,
`oauth.config.duplicate_provider_id`,
`oauth.flow.unknown_state`, `oauth.flow.nonce_mismatch`,
`oauth.flow.missing_code`, `oauth.flow.token_exchange_rejected`,
`oauth.flow.no_claims_source`, `oauth.flow.no_access_token`,
`oauth.flow.issuer_mismatch`, `oauth.flow.audience_mismatch`,
`oauth.flow.missing_subject`, `oauth.flow.malformed_id_token`,
`oauth.flow.missing_expiry`, `oauth.flow.id_token_expired`,
`oauth.flow.id_token_not_yet_valid`, `oauth.flow.missing_issued_at`,
`oauth.flow.id_token_issued_in_future`, `oauth.flow.authorized_party_missing`,
`oauth.flow.authorized_party_mismatch`, `oauth.flow.missing_auth_time`,
`oauth.flow.authentication_too_old`, `oauth.flow.id_token_algorithm_refused`,
`oauth.flow.no_jwks_uri`, `oauth.flow.jwks_unavailable`,
`oauth.flow.id_token_key_unknown`, `oauth.flow.id_token_signature_invalid`,
`oauth.provider.http_error`, `oauth.provider.malformed_json`.

### TomOAuthProvisioning

What a successful external login does when no local account is linked to the
identity. A **configuration choice per provider**, because each answer is
correct for a different deployment. `autoProvision` is the default of both
provider types — single sign-on against an enterprise identity provider is the
case the module is built for, and there the identity provider is the account
register. A deployment offering a public provider sets `refuse` for it.

| Value | Meaning |
| --- | --- |
| `refuse` | Admit only identities already linked to a local account. |
| `linkExisting` | Link an identity whose asserted username names an existing local account, and refuse one that names none — for accounts created elsewhere (by an administrator, or pushed by SCIM) before their owners first sign in. |
| `autoProvision` | Create the account through `TomExternalIdentityDirectory.provisionFromExternalIdentity`, and link an existing local account that already carries the asserted username. The default. |

Linking an existing account is refused with `login.error.oauth.unverified-email`
when the provider states `email_verified: false`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomOAuthProvisioning parse(String raw)` | Reads the configured spelling (`refuse`, `linkExisting`, `autoProvision`; case, `_` and `-` ignored). Throws `oauth.config.unknown_provisioning` for anything else rather than falling back to a default — a typo must not silently enable or disable provisioning. |

### TomOAuthProviderConfig

One identity provider *registration*, as data. Immutable, and keyed by its own
`id`: `issuer` is an ordinary field underneath and is deliberately not unique,
so a deployment may register one IdP twice under two scope sets or two client
registrations. Every decision a login takes from configuration follows the
registration the flow began with — see
[Two registrations against one IdP](../authentication.md#two-registrations-against-one-idp).

- **Implements:** `TomExternalProvider`

#### Constructors

```dart
const TomOAuthProviderConfig({
  required String id,
  required String issuer,
  required String authorizationEndpoint,
  required String tokenEndpoint,
  required String clientId,
  required String redirectUri,
  String? userInfoEndpoint,
  String? revocationEndpoint,
  String? clientSecret,
  List<String> scopes = const ['openid', 'email', 'profile'],
  bool usePkce = true,
  String subjectClaim = 'sub',
  String usernameClaim = 'email',
  String displayNameClaim = 'name',
  TomOAuthProvisioning provisioning = TomOAuthProvisioning.autoProvision,
  TomExternalRoleMapping roleMapping = TomExternalRoleMapping.none,
  TomExternalTenancyMapping tenancyMapping = TomExternalTenancyMapping.none,
  String displayNameKey = '',
  String iconKey = '',
  bool storeTokens = false,
  Map<String, String> authorizationParameters = const {},
  Duration clockSkew = TomOAuthProviderConfig.defaultClockSkew,
  String? jwksUri,
  Duration? maxAge,
})

factory TomOAuthProviderConfig.fromMap(String id, Map<Object?, Object?> map)
```

`fromMap` demands every required value rather than defaulting it: a provider
missing its token endpoint is a configuration error, and one that must fail at
startup rather than as a failed login weeks later. `scopes` is accepted as a
YAML list *or* a single space-separated string, which is how every provider's
own documentation writes them. A provider with `discovery: true` takes its
missing endpoints from its discovery document — which `fromMap` does not read;
asked for one it lacks, it throws `oauth.config.discovery_not_loaded`, naming
`TomOAuthProviders.load`. A provider whose scopes include `openid` must name its
`jwksUri` (or have it discovered as `jwks_uri`): without it `fromMap` throws
`oauth.config.missing_value`.

Two fields exist for the `id_token`:

| Field | Notes |
| --- | --- |
| `jwksUri` | Where the provider publishes the keys its `id_token`s are signed with; `TomOAuthIdTokenVerifier` verifies every token against them before a claim is read. Read from the discovery document's `jwks_uri` for a `discovery: true` provider. `null` for a provider that issues no `id_token`. |
| `maxAge` | The longest time since the user last actively authenticated that a sign-in accepts, or `null` for no limit. YAML key `maxAgeSeconds`; negative or non-numeric is `oauth.config.invalid_max_age`. When set, the authorization request carries `max_age`, the `id_token` must carry `auth_time`, and an older authentication beyond `clockSkew` is refused with `oauth.flow.authentication_too_old`. |

Two fields exist for single sign-on:

| Field | Notes |
| --- | --- |
| `roleMapping` | The `TomExternalRoleMapping` read from `groupsClaim`, `roleMapping` and `defaultRoles`; `TomExternalRoleMapping.none` unless configured. The roles it grants are applied to the principal on every login. |
| `tenancyMapping` | The `TomExternalTenancyMapping` read from `tenantClaim`, `organizationClaim` and `organizationParameter`; `TomExternalTenancyMapping.none` unless configured. With `organizationParameter`, `beginAuthorization` sends the organization the login asked for under that parameter. |

Three fields exist for delegated access rather than for login:

| Field | Notes |
| --- | --- |
| `revocationEndpoint` | Where a grant is revoked (RFC 7009), or `null` when the provider publishes none — the majority case, and never defaulted: guessing an address for a security-relevant call would mean posting a live credential at a URL nobody configured. `TomExternalIdentityStore.unlink` uses it, so pressing disconnect ends the credential rather than merely forgetting it. |
| `storeTokens` | Whether a completed exchange's `TomOAuthTokenGrant` is *retained*. `false` by default, and opt-in per provider exactly as scopes are: a deployment that only wanted "Sign in with …" must never end up holding a third-party refresh token. The grant is always *surfaced* on `TomOAuthExchange.tokens` regardless — this governs storage, not capability. |
| `authorizationParameters` | Extra query parameters merged into the authorization redirect, for the provider-specific opt-ins a grant needs (Google returns no refresh token without `access_type=offline`). Applied **before** the flow's own parameters, so a configuration typo cannot replace `state`, `redirect_uri` or the PKCE challenge. Must be a map of scalars — `oauth.config.parameters_not_a_map` / `oauth.config.parameter_not_a_scalar` otherwise. |

One field exists for the clocks:

| Field | Notes |
| --- | --- |
| `clockSkew` | How far this provider's clock may run ahead of or behind ours before the `id_token`'s `exp`, `nbf`, `iat` and `auth_time` are believed. `defaultClockSkew` (60 s) unless configured. YAML key `clockSkewSeconds`; `0` is a legitimate setting and is distinguished from absent, negative or non-numeric is `oauth.config.invalid_clock_skew`. Per provider because the drift being tolerated belongs to one specific IdP — widening it for the badly-synchronised one must not loosen every other. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isDiscovered` | `static bool isDiscovered(Map<Object?, Object?> map)` | Whether a provider's configuration map sets `discovery: true`. |
| `isOpenIdConnect` *(getter)* | `bool` | Whether the provider asks for the `openid` scope, so it can answer with an `id_token`. |
| `toDto` | `TomOAuthProviderDto toDto()` | The client-facing descriptor: `id`, `displayNameKey`, `iconKey`. No endpoint, client id or secret reaches a client. |

### TomOAuthProviders

The configured provider set. Immutable.

- **Constant:** `configurationKey = 'oauth.providers'`
- **Constant:** `tenantsConfigurationKey = 'oauth.tenants'`
- **Static:** `tenants` — `TomTenantProviderSets<TomOAuthProviders>`, the provider sets installed per tenant.

#### Constructors

```dart
TomOAuthProviders(Map<String, TomOAuthProviderConfig> providers)
factory TomOAuthProviders.fromConfiguration([TomServerConfigResourceProvider? config])
```

`fromConfiguration` answers an empty set when the key is absent, so calling it
unconditionally at startup is safe — a deployment with no `oauth:` block offers
nothing rather than failing. A *malformed* block still throws: absent and wrong
are different states. It reads no discovery document, so a `discovery: true`
provider without explicit endpoints is refused with
`oauth.config.discovery_not_loaded`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static TomOAuthProviders? resolve()` | The set of the tenant in context (`tenants`) or, for a tenant without one and outside every tenant, the installed bean — `null` when neither is there. `null` rather than a throw, because "this deployment offers no external login" is the majority case. |
| `loadTenants` | `static Future<void> loadTenants({TomServerConfigResourceProvider? config, TomOAuthTokenTransport? transport})` | Reads every tenant's `oauth.tenants.<id>.providers`, fetching what `discover` fetches, and installs each in `tenants`. Nothing when the key is absent; a malformed block throws `oauth.config.tenants_not_a_map`. |
| `load` | `static Future<TomOAuthProviders> load({TomServerConfigResourceProvider? config, TomOAuthTokenTransport? transport})` | The start-up call for a deployment with enterprise identity providers: reads `oauth.providers`, fetching the discovery document of every `discovery: true` provider. Empty when the key is absent. |
| `discover` | `static Future<TomOAuthProviders> discover(Object? raw, {TomOAuthTokenTransport? transport})` | The provider set `raw` configures, each `discovery: true` provider's `authorizationEndpoint`, `tokenEndpoint`, `userInfoEndpoint` and `revocationEndpoint` read from `discoveryUrl`, or from `<issuer>/.well-known/openid-configuration`. An endpoint configured explicitly wins. The document's `issuer` must equal the configured one exactly (`oauth.config.discovery_issuer_mismatch`); a document that cannot be read fails with `oauth.config.discovery_failed`. |
| `isEmpty` | `bool get isEmpty` | Whether any provider is configured. |
| `descriptors` | `List<TomOAuthProviderDto> get descriptors` | The providers as client-facing DTOs, in configuration order. |
| `lookup` | `TomOAuthProviderConfig? lookup(String id)` | The provider under `id`, or `null`. |
| `operator []` | `TomOAuthProviderConfig operator [](String id)` | The provider under `id`. Throws `oauth.config.unknown_provider` — a request that named a provider must not resolve to some other provider. |

### TomTenantProviderSets

Values of type `T` — an external-identity provider set — keyed by tenant id: the
sets `TomOAuthProviders.tenants` and `TomSamlProviders.tenants` hold. A sign-in
in a tenant with a set of its own offers and accepts only those providers; a
tenant without one uses the deployment's set. In
`authentication/tenant_provider_sets.dart`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `current` *(getter)* | `T?` | The set of the tenant in context, or `null` outside every tenant and for a tenant without one. |
| `tenants` *(getter)* | `Set<String>` | The tenants that have a set of their own. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `void install(String tenantId, T set)` | Installs `set` for `tenantId`, replacing its previous one. Throws `tenancy.id.invalid` for an id that is not a tenant id. |
| `remove` | `T? remove(String tenantId)` | Removes the tenant's set, so it uses the deployment's again; answers the removed set. |
| `forTenant` | `T? forTenant(String tenantId)` | The tenant's own set, or `null`. |
| `clear` | `void clear()` | Removes every tenant's set. |

### TomOAuthPkce

A PKCE verifier and its `S256` challenge. Immutable.

- **Constant:** `method = 'S256'`

#### Constructors

```dart
const TomOAuthPkce(String verifier, String challenge)
factory TomOAuthPkce.generate()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `challengeFor` | `static String challengeFor(String verifier)` | The base64url-unpadded SHA-256 of the verifier. |

### TomOAuthAuthorizationState

One pending authorization: the `state` handle, the `providerId`, the `pkce`
pair, `createdAt`, the `nonce` the next leg must echo, the `assertedIdentity` a
SAML response verified, the `tenant` the flow began in, and the login context the
flow started in (`client`, `application`, `process`, `organization`,
`clientLanguage`, `clientCountry`, `clientTimezone`).

```dart
TomOAuthAuthorizationState({
  required String state,
  required String providerId,
  required DateTime createdAt,
  String? tenant,
  TomOAuthPkce? pkce,
  String nonce = '',
  TomExternalIdentity? assertedIdentity,
  String client = '',
  String application = '',
  String process = '',
  String organization = '',
  String clientLanguage = '',
  String clientCountry = '',
  String clientTimezone = '',
})
```

| Field | Type | Notes |
| --- | --- | --- |
| `nonce` | `String` | For an OpenID Connect flow, the `nonce` sent in the authorization request, which the `id_token` must carry back. For a SAML flow, the `ID` of the `AuthnRequest` the response must name in `InResponseTo`, and, once the response is verified, the SHA-256 of the handoff code. `''` when the flow sent none. |
| `assertedIdentity` | `TomExternalIdentity?` | The identity a SAML response asserted, waiting between the assertion consumer service and the application's completion; `null` on every other record. |
| `tenant` | `String` | The tenant the flow began in, `''` for none; defaults to the tenant in context. Every store answers `peek` and `consume` with records of the tenant in context only, so a callback in another tenant finds no flow and cannot spend it. |
| `currentTenant` *(static getter)* | `String` | The tenant in context as a record names it — `''` for none. |

The context is recorded here because a provider callback is a browser
navigation with none of its own — replaying it is what makes an external login
land in the organization and locale the user actually started from.

### TomOAuthStateStore

Where pending authorizations live between the redirect out and the callback
back.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `store` | `Future<void> store(TomOAuthAuthorizationState pending)` | Records a pending authorization. |
| `peek` | `Future<TomOAuthAuthorizationState?> peek(String state)` | Reads without spending, so the callback endpoint can build its login context before the credential is authenticated. `null` for a record of another tenant than the one in context. |
| `consume` | `Future<TomOAuthAuthorizationState?> consume(String state)` | Reads and spends. The single-use guarantee lives here. A record of another tenant is neither answered nor spent. |
| `resolve` | `static TomOAuthStateStore resolve()` | The installed bean, or a shared `TomOAuthMemoryStateStore`. |

### TomOAuthMemoryStateStore

The default store: a per-process map with a time-to-live.

```dart
TomOAuthMemoryStateStore({
  Duration timeToLive = const Duration(minutes: 10),
  DateTime Function()? clock,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `timeToLive` | `Duration` | How long a pending authorization stays completable. |
| `clock` | `DateTime Function()` | The clock expiry is judged against; the wall clock unless given. Pass the flow's own clock, so a record's age is measured on one timeline. |

Expired and unknown handles are indistinguishable to a caller. Correct for a
single-node deployment; a cluster installs a shared store (see
[Status and Limitations](../authentication.md#status-and-limitations)).

### TomSqlOAuthStateStore

The shared store: pending authorizations as rows in `tom_oauth_state`, so an
authorization begun on one node completes on any other.

- **Implements:** `TomOAuthStateStore`, `TomTenantData`

```dart
TomSqlOAuthStateStore(
  TomDataSource datasource, {
  String table = defaultOAuthStateTable,
  bool createSchema = true,
  Duration timeToLive = const Duration(minutes: 10),
  Duration sweepInterval = const Duration(minutes: 1),
})

factory TomSqlOAuthStateStore.named(
  String datasourceName, {
  String table = defaultOAuthStateTable,
  bool createSchema = true,
  Duration timeToLive = const Duration(minutes: 10),
  Duration sweepInterval = const Duration(minutes: 1),
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | Where the table lives |
| `table` | `String` | The pending-authorization table |
| `createSchema` | `bool` | Create the table on first use |
| `timeToLive` | `Duration` | Measured from `createdAt`, as the memory store measures its own |
| `sweepInterval` | `Duration` | How often `store` prunes; a cost control, not a correctness one |

#### Methods

| Method | Returns | Description |
| --- | --- | --- |
| `ensureSchema()` | `Future<void>` | Creates the table if absent; idempotent, and called by every operation |
| `store(TomOAuthAuthorizationState)` | `Future<void>` | Records a pending authorization. `INSERT`, not `REPLACE` — a duplicate handle is an error, never an overwrite |
| `peek(String state)` | `Future<TomOAuthAuthorizationState?>` | Reads without spending; `null` for unknown *and* expired |
| `consume(String state)` | `Future<TomOAuthAuthorizationState?>` | Spends the record in **one** `DELETE … RETURNING`, so two racing callbacks cannot both be answered |
| `purgeExpired([DateTime now])` | `Future<int>` | Deletes what has expired; affects size, never behaviour. The **only** place the expiry predicate is written — `store`'s throttled sweep comes through here, passing the instant it stamped its throttle with |
| `deleteAll()` | `Future<void>` | Empties the table, for provisioning and tests |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | *(TomTenantData)* Deletes the tenant's pending authorizations — what `TomTenancy.purgeTenant` calls. Answers how many rows were deleted. |

`named` throws `oauth.state_store.unknown_datasource` when no such data source
is registered — a start-up failure rather than a first-login one. Expiry is a
predicate (`expires_at > :now`) on every read, so a row is invisible from the
instant it expires whether or not the sweep has reached it. The sweep prunes by
calling `purgeExpired`, so what it deletes and what an operator's prune deletes
are the same statement rather than two copies of one.

### TomOAuthStateRow

One `tom_oauth_state` row, as `peek` and `consume` read it back — reflected,
`@TomDbTable`-mapped, and internal to the store.

Sixteen `@TomDbColumn` fields. The two instants are typed `String` because the
driver decodes `DATETIME` as local time; `parseSqlInstant` turns them back into
UTC.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `state` | `String` | `state` | The opaque handle the provider echoes back. |
| `providerId` | `String` | `provider_id` | Which provider the flow is against. |
| `pkceVerifier` | `String?` | `pkce_verifier` | The PKCE secret, or `null` for a provider configured without PKCE. |
| `pkceChallenge` | `String?` | `pkce_challenge` | The PKCE challenge that travelled to the provider. |
| `createdAt` | `String` | `created_at` | When the flow began, as the stored `DATETIME(6)` text — see above for why it is not a `DateTime`. |
| `expiresAt` | `String` | `expires_at` | When the record stops being completable, as the stored text. |
| `client` | `String` | `client` | The client the login was started from. |
| `application` | `String` | `application` | The application the login is for. |
| `process` | `String` | `process` | The process the login is for. |
| `organization` | `String` | `organization` | The organization the login is for. |
| `clientLanguage` | `String` | `client_language` | The client's language code. |
| `clientCountry` | `String` | `client_country` | The client's country code. |
| `clientTimezone` | `String` | `client_timezone` | The client's IANA timezone name. |
| `nonce` | `String` | `nonce` | What the flow's next leg must echo, or `''`. |
| `assertedIdentity` | `String?` | `asserted_identity` | A verified SAML identity as JSON (`TomExternalIdentity.toJson`), or `null`. |
| `tenant` | `String` | `tenant` | The tenant the flow began in, or `''`. |

### TomOAuthStateStoreType

Which store a deployment selected.

| Value | Meaning |
| --- | --- |
| `memory` | `TomOAuthMemoryStateStore`, per-process. The default |
| `sql` | `TomSqlOAuthStateStore`, shared through a data source |

`TomOAuthStateStoreType.parse(String)` throws
`oauth.config.unknown_state_store` on anything else rather than falling back to
`memory`: a typo that quietly selected the per-process store would reintroduce
the intermittent clustered failure the SQL store exists to remove.

### TomOAuthStateStoreSettings

The `oauth.stateStore` block as data, read beside `oauth.providers`.

```dart
const TomOAuthStateStoreSettings({
  TomOAuthStateStoreType type = TomOAuthStateStoreType.memory,
  String datasourceName = '',
  String table = defaultOAuthStateTable,
  Duration timeToLive = const Duration(minutes: 10),
  bool createSchema = true,
})

factory TomOAuthStateStoreSettings.fromConfiguration([
  TomServerConfigResourceProvider? configuration,
])
```

#### Static Properties

| Property | Value | Description |
| --- | --- | --- |
| `configurationKey` | `'oauth.stateStore'` | Where the block is read from |

#### Methods

| Method | Returns | Description |
| --- | --- | --- |
| `createStore()` | `TomOAuthStateStore` | The store these settings describe, ready to install as a `TomBean` |

Configuration keys: `type`, `datasource`, `table`, `timeToLiveSeconds`,
`createSchema`. An absent block means `memory`, so a deployment that has never
heard of the SQL store configures nothing. A malformed one fails at start-up —
`oauth.config.state_store_not_a_map`, `oauth.config.unknown_state_store`,
`oauth.config.missing_state_store_datasource`,
`oauth.config.invalid_state_store_ttl`.

### TomOAuthTokenTransport

The provider HTTP calls, held behind a contract so a test can stub the provider
and leave every other line of the flow executing for real.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `postForm` | `Future<String> postForm(Uri uri, Map<String, String> form, Map<String, String> headers)` | The token-endpoint call; returns the raw body. |
| `getJson` | `Future<String> getJson(Uri uri, Map<String, String> headers)` | A `GET` returning the raw body: the user-info call for providers that predate OIDC, and the OIDC discovery document and SAML metadata reads. |
| `resolve` | `static TomOAuthTokenTransport resolve()` | The installed bean, or `TomHttpOAuthTokenTransport`. |

### TomHttpOAuthTokenTransport

The default transport, over real HTTP. Raises `oauth.provider.http_error` for a
non-2xx answer. Sends through one shared `TomResilientClient` (the kernel's), so
every call is bounded by its destination's timeout and circuit breaker;
`getJson` is retried after a connection failure, a timeout or a
`429`/`502`/`503`/`504`, and `postForm` is sent once — an authorization code is
single-use.

### TomOAuthIdTokenVerifier

Verifies the signature of a provider's `id_token` before a single claim is
read: the header's `alg` must be RS256 or ES256 (`none`, every symmetric
algorithm and a `crit` extension are refused), the key the header's `kid` names
is looked up in the provider's key set at `jwksUri`, and the signature over the
first two segments must verify under it. The key set is fetched through
`transport` — the outbound HTTP client, with its proxy and address guard — and
kept per transport and key-set address in a `TomJsonWebKeySet`: used for an hour,
fetched again at most every 30 seconds when a token names a key it does not
hold.

#### Constructors

```dart
TomOAuthIdTokenVerifier(TomOAuthTokenTransport transport)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `transport` | `TomOAuthTokenTransport` | The HTTP seam the key sets are fetched through. |
| `algorithms` *(static const)* | `Set<String>` | `{'RS256', 'ES256'}` — the algorithms an `id_token` may be signed with. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `verify` | `Future<void> verify(TomOAuthProviderConfig provider, String idToken)` | Throws `TomOAuthException` unless `idToken` is signed by a key of `provider`'s set: `oauth.flow.malformed_id_token`, `oauth.flow.id_token_algorithm_refused`, `oauth.flow.no_jwks_uri`, `oauth.flow.jwks_unavailable`, `oauth.flow.id_token_key_unknown`, `oauth.flow.id_token_signature_invalid`. |
| `resetCache` | `static void resetCache(TomOAuthTokenTransport transport)` | Forgets the key sets cached for `transport` (tests). |

### TomClientCredentialsGrant

An access token of the client-credentials grant (RFC 6749 § 4.4) at
`tokenUri`, cached until `renewBefore` ahead of its expiry; concurrent callers
share one request. HTTP Basic by default, the credentials in the form with
`credentialsInBody`. A failure throws `TomOAuthException`
(`authentication.client_credentials.failed`).

#### Constructors

```dart
TomClientCredentialsGrant({required Uri tokenUri, required String clientId, required String clientSecret, String? scope, String? audience, bool credentialsInBody = false, Duration renewBefore = const Duration(seconds: 60), http.Client? client})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tokenUri` | `Uri` | The token endpoint (final). |
| `clientId` | `String` | The client id (final). |
| `clientSecret` | `String` | The client secret (final). |
| `scope` | `String?` | The scopes asked for (final). |
| `audience` | `String?` | The audience asked for (final). |
| `credentialsInBody` | `bool` | Send the credentials in the form instead of HTTP Basic (final). |
| `renewBefore` | `Duration` | How long before its expiry a token is renewed (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `token` | `Future<String> token()` | The cached token, or a new one when none is cached or it is due. |
| `invalidate` | `void invalidate()` | Drops the cached token, so the next `token` asks again. |

### TomExternalIdentity

What the provider asserted, immutable: `issuer`, `subject`, `username`,
`displayName`, the raw `claims`, the `groups` read through the provider's
`TomExternalRoleMapping.groupsClaim`, the `roles` its mapping grants, and the
`authenticationMethods` the provider authenticated the user with. The
`(issuer, subject)` pair *is* the identity — a subject is only unique within its
issuer. For a SAML identity the claims are the assertion's attributes: a single
value as a string, several as a list.

```dart
const TomExternalIdentity({
  required String issuer,
  required String subject,
  String username = '',
  String displayName = '',
  Map<String, Object?> claims = const {},
  List<String> groups = const [],
  List<String> roles = const [],
  List<String> authenticationMethods = const [],
})

factory TomExternalIdentity.fromJson(Map<String, Object?> json)
```

| Member | Signature | Description |
| --- | --- | --- |
| `groups` | `List<String>` | The groups the provider asserted. |
| `roles` | `List<String>` | The Tom roles the provider's mapping grants for `groups`; applied to the session's principal on every login. |
| `authenticationMethods` | `List<String>` | How the provider authenticated the user: the ID token's `amr` values, or the SAML assertion's `AuthnContextClassRef`s and Entra ID's `authnmethodsreferences` values. Whether a second factor among them counts is `TomUpstreamSecondFactors`' decision. |
| `toJson` | `Map<String, Object?> toJson()` | The identity as JSON, for a store that holds a verified identity between two requests. |
| `fromJson` | `factory TomExternalIdentity.fromJson(Map<String, Object?> json)` | The inverse of `toJson`. |

### TomOAuthExchange

The result of a completed handshake: the `provider` it was against, the
`identity` that provider asserted, and the `pending` record it completed, so the
caller can replay the login context the flow captured.

| Field | Type | Notes |
| --- | --- | --- |
| `identity` | `TomExternalIdentity` | Who the provider says this is. |
| `pending` | `TomOAuthAuthorizationState` | The record the exchange spent, carrying the login context. |
| `provider` | `TomExternalProvider` | The provider this exchange was completed against — a `TomOAuthProviderConfig` or a `TomSamlProviderConfig` — resolved **once** from `pending.providerId`. Carried rather than re-derived, because a login takes several decisions out of provider configuration at points far enough apart that two of them could resolve differently and disagree about which login this was. Deriving it from `identity.issuer` is not equivalent: the issuer names the IdP and two registrations may share one — see [Two registrations against one IdP](../authentication.md#two-registrations-against-one-idp). |
| `tokens` | `TomOAuthTokenGrant?` | The provider's grant, or `null` when the response carried no access token (an `id_token`-only OIDC response). Surfaced on **every** exchange, whatever `storeTokens` says — retention is a storage decision, and a caller that wants the grant for the duration of *this* request may always have it. |

### TomUpstreamAuthentication

Which upstream authentication methods prove a second factor. In
`authentication/upstream_second_factor.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `secondFactorAmr` | `static Set<String> secondFactorAmr` | The `amr` values (RFC 8176) that prove one: `mfa`, `otp`, `hwk`, `swk`, `sms`, `tel`, `sc`, `pop`, `fpt`, `face`, `iris`, `retina`, `vbm`. |
| `secondFactorSamlContexts` | `static Set<String> secondFactorSamlContexts` | The SAML authentication context classes that prove one: `MobileTwoFactorContract`, `MobileTwoFactorUnregistered`, `TimeSyncToken`, `Smartcard`, `SmartcardPKI`, REFEDS MFA, Entra ID's `multipleauthn`. |
| `samlMethodsAttribute` | `static const String samlMethodsAttribute` | `http://schemas.microsoft.com/claims/authnmethodsreferences`, the attribute Entra ID lists its methods in. |
| `provesSecondFactor` | `static bool provesSecondFactor(Iterable<String> methods)` | Whether `methods` prove a second factor. |

### TomUpstreamSecondFactors

```dart
abstract interface class TomUpstreamSecondFactors
```

Whether a second factor proven at an identity source counts as the second
factor here — the installation's setting per source, a bean (Tom UAM answers
it per identity source). Without one, no source counts, and the local second
factor is asked. In `authentication/upstream_second_factor.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `countsFrom` | `Future<bool> countsFrom(TomExternalProvider source, TomExternalIdentity identity)` | Whether a second factor `source` proved for `identity` counts here. |
| `resolve` | `static TomUpstreamSecondFactors? resolve()` | The installed setting, or `null`. |
| `satisfiedBy` | `static Future<bool> satisfiedBy(TomExternalProvider source, TomExternalIdentity identity)` | Whether the identity's methods prove a second factor **and** the setting allows the source; `TomOAuthAuthenticationService` reports it as `TomAuthenticationInfo.secondFactorSatisfied`. |

### TomStaticUpstreamSecondFactors

```dart
class TomStaticUpstreamSecondFactors implements TomUpstreamSecondFactors
```

Counts the second factors of the sources whose provider ids are in `sources`
(`const TomStaticUpstreamSecondFactors(Set<String> sources)`). In
`authentication/upstream_second_factor.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `sources` | `final Set<String> sources` | The provider ids whose second factors count. |

### TomOAuthFlow

The authorization-code + PKCE handshake, and the entry point for every external
login: a provider id that names a SAML identity provider is begun and completed
through `saml`. Immutable; holds `providers`, `stateStore`, `transport` and
`saml`.

#### Constructors

```dart
TomOAuthFlow({
  required TomOAuthProviders providers,
  required TomOAuthStateStore stateStore,
  required TomOAuthTokenTransport transport,
  TomSamlFlow? saml,
})

factory TomOAuthFlow.fromBeans()
```

Provider ids are one namespace across both protocols: an id configured as both
an OAuth and a SAML provider throws `oauth.config.duplicate_provider_id`.
`fromBeans` resolves the `TomOAuthProviders` and `TomSamlProviders` beans,
falling back to configuration for each, and builds a `TomSamlFlow` over the same
state store when any SAML provider is configured.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `providers` | `TomOAuthProviders` | The OAuth 2.0 / OpenID Connect providers. |
| `stateStore` | `TomOAuthStateStore` | Where pending authorizations are kept, for both protocols. |
| `transport` | `TomOAuthTokenTransport` | The one HTTP seam. |
| `saml` | `TomSamlFlow?` | The SAML 2.0 identity providers, or `null` when the deployment has none. |
| `descriptors` *(getter)* | `List<TomOAuthProviderDto>` | Every provider a login page offers — the OAuth providers, then the SAML ones. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `beginAuthorization` | `Future<TomOAuthAuthorizationDto> beginAuthorization(TomOAuthAuthorizationRequest request)` | Records the pending authorization and answers where to send the browser. Sends a `nonce` whenever the scopes include `openid`. Dispatches to `saml` for a SAML provider id. Preserves any query the provider's authorization endpoint already carries (some tenanted providers encode the tenant there). |
| `completeAuthorization` | `Future<TomOAuthExchange> completeAuthorization({required String code, required String state})` | Spends the pending record, exchanges the code, verifies the claims, and answers who the provider says this is — or, for a SAML record, hands over the identity the assertion consumer service verified. Verification covers *who signed this* (the signature under the provider's key set, `TomOAuthIdTokenVerifier`), *whose flow this is* (the `nonce`, `oauth.flow.nonce_mismatch`), *who it was minted for* (`iss`, `aud`, `azp`) and *is it still valid* (`exp`, `iat`, `nbf` when sent and, under `maxAge`, `auth_time`, against the provider's `clockSkew`). Sends `max_age` when the provider sets `maxAge`. |
| `revokeGrant` | `Future<bool> revokeGrant({required String providerId, required TomOAuthTokenGrant grant})` | Revokes `grant` at the provider's `revocationEndpoint` (RFC 7009). `true` when the provider was asked and did not refuse; `false` when there was nothing to ask — no endpoint configured, or no token — which is a different fact from a refusal and acted on differently. The **refresh token** is what is revoked when there is one: it ends the chain, where an access token outlives it by minutes. An empty body is the success RFC 7009 specifies, for an unknown token as well as a real one; a body decoding to an object with `error` throws `oauth.flow.revocation_rejected`. |
| `revokeGrantsFor` | `static Future<int> revokeGrantsFor({required String issuer, required String subject, TomOAuthProviders? providers, TomOAuthTokenStore? tokenStore, TomOAuthTokenTransport? transport})` | What `TomExternalIdentityStore.unlink` calls, and it **never throws**: refusing to unlink because a provider is unreachable would leave the deployment holding the credential it was just told to drop. Every failure is logged, naming what stays valid where, and the deletion proceeds. Asks **every registration sharing the issuer**, because the token store is keyed by issuer and so does not record which client credentials minted the grant; RFC 7009 makes an unrecognised token a success, so the extra call costs nothing. Answers how many registrations accepted. |
| `refreshGrant` | `Future<TomOAuthTokenGrant> refreshGrant({required String providerId, required TomOAuthTokenGrant grant})` | Exchanges the grant's refresh token for a fresh one. **Not a login**: no `TomAuthenticationService`, no 2FA policy, no session, no principal. Throws `oauth.flow.no_refresh_token` when the grant carries none — the caller must send the user through consent again, which is a different action rather than a slower one. |
| `accessTokenFor` | `Future<TomOAuthTokenGrant?> accessTokenFor({required String providerId, required String subject, Duration minimumValidity = const Duration(seconds: 30), TomOAuthTokenStore? store})` | A live access token for the identity, refreshed and written back when it is within `minimumValidity` of expiry. `null` when nothing is held, when the held grant expired unrefreshably, or when no store is installed — the cue to send the user through consent. A grant found expired with no refresh token is **deleted** on the way out: it can never mint another token, so it is a fact about the past rather than a credential, and leaving it would grow the store with rows an operator cannot tell from live but idle ones. A failed *refresh* throws and keeps the grant, because a provider rejecting a token it issued is an event an operator needs to see rather than an empty answer a job retries forever — and an outage is not proof the grant is dead. |
| `decodeIdTokenClaims` | `static Map<String, Object?> decodeIdTokenClaims(String idToken)` | The `id_token` payload, decoded only — no signature, no claim is checked: this is the decoder, not the verifier. `completeAuthorization` calls it after `TomOAuthIdTokenVerifier` verified the token, and checks the claims after; a caller reaching for this method directly gets neither. |
| `randomHandle` | `static String randomHandle(int byteCount)` | `byteCount` cryptographically secure bytes, base64url without padding — the `state` handles, PKCE verifiers, nonces and SAML handoff codes the flows mint. |

### TomOAuthTokenGrant

One provider grant: the credential an application presents to call a provider's
API *as the user*. Immutable; both instants are normalised to UTC on
construction, because the value crosses a storage boundary and a local-time
instant read back on a server in another zone is silently wrong.

#### Constructors

```dart
TomOAuthTokenGrant({
  required String accessToken,
  String? refreshToken,
  String tokenType = 'Bearer',
  String scope = '',
  DateTime? expiresAt,
  DateTime? obtainedAt,
})

factory TomOAuthTokenGrant.fromTokenResponse(
  Map<String, Object?> response, {
  TomOAuthTokenGrant? previous,
  DateTime? now,
})
```

`fromTokenResponse` turns the provider's relative `expires_in` into an instant,
because the duration was only ever meaningful relative to a response that is long
gone by the time anything reads it back. `previous` is what keeps the long-lived
credential alive across a refresh: RFC 6749 §6 permits omitting `refresh_token`
from a refresh response, meaning *keep the one you have*, and a reader that took
the omission literally would work perfectly until the access token expired.

#### Fields

| Field | Type | Notes |
| --- | --- | --- |
| `accessToken` | `String` | The bearer token to present to the provider's API. |
| `refreshToken` | `String?` | Mints a new access token, or `null`. Absent far more often than deployments expect — most providers return one only when explicitly asked. |
| `tokenType` | `String` | `Bearer` in every practical case. |
| `scope` | `String` | The *granted* scopes, which may be narrower than the requested ones. What an application must check before assuming a capability, not `TomOAuthProviderConfig.scopes`. |
| `expiresAt` | `DateTime?` | When the access token stops being accepted (UTC), or `null` when the provider declared no lifetime. |
| `obtainedAt` | `DateTime` | When the grant was obtained (UTC). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `hasRefreshToken` | `bool get hasRefreshToken` | Whether the grant can mint a fresh access token by itself. |
| `isExpired` | `bool isExpired([DateTime? now])` | Whether the access token has expired. A grant with no declared lifetime is never expired — the provider said nothing, and guessing would throw away a working token. |
| `expiresWithin` | `bool expiresWithin(Duration margin, [DateTime? now])` | The question a caller actually has: not "is it still valid?" but "will it still be valid when the request arrives?". |
| `toJson` | `Map<String, Object?> toJson()` | The JSON that goes into the encrypted column. |
| `fromJson` | `static TomOAuthTokenGrant? fromJson(Object? json)` | Reads it back, or `null` for anything malformed. Nullable rather than throwing: the input has been through storage and possibly a key rotation, and "unreadable" has one sane response — treat the user as having granted nothing. |
| `toString` | `String toString()` | Names the grant **without printing either token**. Both are credentials and this value reaches log lines. |

### TomOAuthTokenStore

Where a grant lives, keyed `(issuer, subject)` — the same key as the identity
link, because a grant belongs to the external identity that consented to it.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `Future<TomOAuthTokenGrant?> read(String issuer, String subject)` | The held grant, or `null`. |
| `store` | `Future<void> store(String issuer, String subject, TomOAuthTokenGrant grant)` | Records or replaces it. One row per identity — a second would make which credential an application presents depend on row order. |
| `delete` | `Future<void> delete(String issuer, String subject)` | Removes it. A no-op when nothing is held. |
| `resolve` | `static TomOAuthTokenStore? resolve()` | The installed bean, or `null`. There is deliberately **no default**: unregistered means nothing is ever stored, which is the state a deployment that only wanted "Sign in with …" must land in without configuring anything. |

### TomMemoryOAuthTokenStore

A map-backed store for tests and single-process bring-up. Not a production
default — a grant that vanishes on restart is a user sent through consent again.
Its grants belong to the tenant in context (`TomTenantContext.currentId`), as
the persistent store's rows do: one provider account's grants in two tenants
are two grants.

- **Implements:** `TomOAuthTokenStore`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `clear` | `void clear()` | Drops every grant, so one test's grants cannot reach the next. The affordance a suite calls between cases; the persistent store has no counterpart, because a test that wants an empty table truncates it. |

### TomExternalIdentityToken

One persisted grant. `@tomReflector`, `@TomTenantTable()`,
`@TomDbTable(table: 'tom_external_identity_token')`.

| Field | Column | Notes |
| --- | --- | --- |
| `id` | `id` | Surrogate key, `-1` until persisted. |
| `tenantId` | `tenant_id` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'` leads the unique key. |
| `issuer` | `issuer` | The provider's issuer identifier. |
| `subject` | `subject` | The provider's stable identifier for the user, within `issuer`. |
| `tokenData` | `token_data` | The **whole grant, encrypted** — `TomOAuthTokenGrant.toJson` in a `@TomEncrypted` column, AES-256-GCM under the field keyring. Neither token is ever written in the clear. |
| `tokenScope` | `token_scope` | The granted scopes, deliberately **not** encrypted. |
| `obtainedAt` | `obtained_at` | When the grant was obtained, deliberately **not** encrypted. |
| `expiresAt` | `expires_at` | When the access token expires, deliberately **not** encrypted. |

The three cleartext columns are the *operator projection*: "is this grant live,
and what does it cover?" must be answerable by a query, because an operator who
has to hold the private key to answer it defeats the point of encrypting the
rest. None of the three is authoritative — the values the code decides from live
inside `token_data` — so a projection that drifted could not cause a stale token
to be presented.

`createTableSql` makes `(tenant_id, issuer, subject)` unique, matching the key of
`tom_external_identity`. There is deliberately **no foreign key** to that table,
because a deployment may keep its identity links in a table of its own and still
let the framework hold the credentials; the retention bound is enforced in code
by `TomExternalIdentityStore.unlink` instead.

### TomExternalIdentityTokenRepository

`TomSqlDatasourceRepository<TomExternalIdentityToken, int>`.

### TomPersistentOAuthTokenStore

The production implementation, over a
`TomSqlDatasourceRepository<TomExternalIdentityToken, int>`.

```dart
const TomPersistentOAuthTokenStore(
  TomSqlDatasourceRepository<TomExternalIdentityToken, int> repository,
)
```

The grant is JSON in `TomExternalIdentityToken.tokenData`, a `@TomEncrypted`
column under the field keyring — the same at-rest encryption behind a 2FA
enrolment secret; the store needs a keyring installed. Requires the `tom_external_identity_token` table;
the reference migration is
`example/authentication/migrations/tenant/default/main/[2]-create_tom_external_identity_token.sql`.

### TomExternalIdentityLink

One persisted link row. `@tomReflector`, `@TomTenantTable()`,
`@TomDbTable(table: 'tom_external_identity')`.

| Field | Column | Notes |
| --- | --- | --- |
| `id` | `id` | Surrogate key, `-1` until persisted. |
| `tenantId` | `tenant_id` | The row's tenant (`@TomTenantTable`): filled by the repository from the tenant in context and bound into every statement; `DEFAULT 'default'` leads the unique key. |
| `issuer` | `issuer` | The provider's issuer identifier. |
| `subject` | `subject` | The provider's stable identifier for the user, within `issuer`. |
| `localUsername` | `local_username` | The local account. A username rather than a numeric id, because that is the handle the directory and `TomAuthenticationData` both already speak. |
| `displayName` | `display_name` | What the provider asserted when the link was made — operator diagnostics. |
| `linkedAt` | `linked_at` | When the link was created (UTC). |
| `lastLoginAt` | `last_login_at` | When it was last used, or `null`. What lets an operator answer "is this link still in use?" before revoking a provider. |

`createTableSql` makes `(tenant_id, issuer, subject)` unique — a duplicate would
make which local account a sign-in reaches depend on row order, and the tenant
lets one provider account be linked in two tenants — and indexes
`local_username`, which turns "every identity linked to this account" into a
lookup rather than a scan. The reference migration is
`example/authentication/migrations/tenant/default/main/[3]-create_tom_external_identity.sql`.

### TomExternalIdentityLinkRepository

`TomSqlDatasourceRepository<TomExternalIdentityLink, int>`.

### TomExternalIdentityStore

The linking table.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `localUsernameFor` | `Future<String?> localUsernameFor(TomExternalIdentity identity)` | The linked account, or `null`. |
| `link` | `Future<void> link(TomExternalIdentity identity, String localUsername)` | Creates or updates the link. Relinking updates rather than duplicating. |
| `unlink` | `Future<void> unlink(String issuer, String subject)` | Removes the link **and every provider token held through it**, in that order. The cascade is part of the contract rather than the caller's responsibility: leaving the two deletions to whoever wrote the account-settings page fails in the one direction that matters — the user pressed *disconnect*, the page said *disconnected*, and the deployment still holds a live refresh token for their mailbox. Removing a link that is not there is a no-op. |
| `recordLogin` | `Future<void> recordLogin(TomExternalIdentity identity)` | Stamps `lastLoginAt`. |
| `identitiesOf` | `Future<List<TomExternalIdentityLink>> identitiesOf(String localUsername)` | Every identity linked to an account — the account-settings question. A **snapshot** in both senses: the list is unmodifiable and each link is detached, so editing one changes nothing a later call reports and two calls answer distinct instances. Write back through `link` or `recordLogin`. In the contract because the implementations would otherwise disagree — a database-backed store materialises fresh rows whether it means to or not, an in-memory one aliases its own state unless it copies, and a test written against the aliasing one passes for a reason production does not share. |
| `resolve` | `static TomExternalIdentityStore? resolve()` | The installed bean, or `null`. There is deliberately **no in-memory default**: a link that vanishes on restart sends a returning user through provisioning again. |

### TomPersistentExternalIdentityStore

The production implementation, over a
`TomSqlDatasourceRepository<TomExternalIdentityLink, int>`.

```dart
const TomPersistentExternalIdentityStore(
  TomSqlDatasourceRepository<TomExternalIdentityLink, int> repository, {
  TomOAuthTokenStore? tokenStore,
})
```

`tokenStore` is what `unlink` cascades into; left unset it follows the installed
`TomOAuthTokenStore` bean at *call* time, so a deployment that wires its token
store after its identity store still gets the cascade. Requires the
`tom_external_identity` table; the reference migration is
`example/authentication/migrations/tenant/default/main/[3]-create_tom_external_identity.sql`.

### TomMemoryExternalIdentityStore

A map-backed store for tests. Not a production default — see
`TomExternalIdentityStore.resolve`. Takes the same optional `tokenStore`.
Its links belong to the tenant in context (`TomTenantContext.currentId`), as
the persistent store's rows do under every isolation model: the same provider
account may be linked in two tenants, `localUsernameFor` finds the tenant's
own, `identitiesOf` lists only the tenant's links and `unlink` removes only the
tenant's.

`identitiesOf` copies each link on the way out, because here the entities *are*
the store's state and handing them out would make every caller an unwitting
writer to it. The persistent store owes the same snapshot guarantee and pays
nothing for it, which is the whole reason the guarantee is written into the
interface rather than left to each implementation to happen to provide.

### TomOAuthCredential

The credential an external login carries in `TomAuthenticationData.key`.

```dart
const TomOAuthCredential({required String code, required String state})
```

A typed value rather than a delimited string, because the pair is what the flow
needs and a `'code|state'` convention is a parser two files apart from its
formatter.

### TomExternalIdentityDirectory

What the deployment supplies. The framework has no user table — the whole point
of `TomAuthenticationService` is that a deployment owns that — so an external
login can go no further than "this is `alice@example.com` at
`https://accounts.google.com`" without asking the application who that is.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticatedPrincipalFor` | `Future<TomAuthenticationInfo?> authenticatedPrincipalFor(String username, TomAuthenticationData authData)` | The account lookup — note it is **not** passed a credential: the provider has already authenticated the user, and demanding a password here would be asking them to log in twice. `null` when no local account exists. |
| `provisionFromExternalIdentity` | `Future<TomAuthenticationInfo> provisionFromExternalIdentity(TomExternalIdentity identity, TomAuthenticationData authData)` | Creates a local account. Only ever called under `autoProvision`. The default implementation throws `login.error.oauth.provisioning-unsupported`, so turning provisioning on without implementing this gives a clear error rather than a half-created account. |
| `resolve` | `static TomExternalIdentityDirectory? resolve()` | The installed bean, or `null`. |

The two methods are separate because the second is a *decision* the first is
not: resolving a known account is a lookup, while creating one is a policy
choice.

### TomOAuthAuthenticationService

A `TomAuthenticationService` that authenticates an OAuth 2.0 / OIDC
authorization code — and nothing else. It issues no token, consults no 2FA
policy and makes no session decision; `TomAuthenticationServer.authenticateExternal`
hands its result to the same continuation a password login reaches.

```dart
const TomOAuthAuthenticationService({
  required TomExternalIdentityDirectory directory,
  TomAuthenticationService? delegate,
  TomOAuthFlow? flow,
  TomExternalIdentityStore? identityStore,
  TomOAuthTokenStore? tokenStore,
})
```

`delegate` is what keeps passwords working: a deployment installs *one*
authentication service, so any credential that is not a `TomOAuthCredential`
passes straight through. `null` makes external identity the only way in — a
legitimate choice, and not the default one.

`tokenStore` is where a retained grant goes, following the installed
`TomOAuthTokenStore` bean when unset. Retention happens only where the provider
declared `storeTokens: true`, and the service still issues no token and makes no
session decision — it writes the provider's grant and stops.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | *(override)* Completes the handshake, replays the flow's login context over the message's, resolves or provisions the local account, records the login, and returns an ordinary `TomAuthenticationInfo`. |

The roles the provider's `TomExternalRoleMapping` grants are applied to the
principal on every login — linked, linked-on-first-sight or provisioned — before
the access-control definition completes its rights.

Login failure keys: `login.error.oauth.no-identity-store`,
`login.error.oauth.linked-account-missing`,
`login.error.oauth.no-local-account`, `login.error.oauth.unverified-email`,
`login.error.oauth.provisioning-unsupported`,
`login.error.oauth.credential-not-supported`.

`provisioning` and `storeTokens` are both read from
`TomOAuthExchange.provider` — the registration the flow began with — so one
login cannot provision under one provider's policy and retain under another's
when two registrations share an issuer.

### TomOAuthServer

The `/oauth/*` endpoints. `@tomReflector @tomComponent
@TomApiImplementation(apiId: tomOAuthApiId)`, implementing the kernel's
`TomOAuthApiService`.

All three endpoints are public: there is no caller to authenticate — that is the
point of logging in — and the unguessable `state` handle is what ties a callback
to an authorization this server started.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `listOAuthProviders` | `Future<List<TomOAuthProviderDto>> listOAuthProviders()` | `GET /oauth/providers`. Resource keys only, for the OAuth and the SAML providers alike. |
| `beginOAuthAuthorization` | `Future<TomOAuthAuthorizationDto> beginOAuthAuthorization(TomOAuthAuthorizationRequest request)` | `POST /oauth/authorize`. |
| `completeOAuthAuthorization` | `Future<TomAuthenticationResult> completeOAuthAuthorization(TomOAuthCallbackRequest request)` | `POST /oauth/complete` — the *application's* call, forwarding the `code` and `state` the provider's redirect left on its own page. Refuses a provider-reported error (`oauth.callback.provider_error`) and an unknown state (`oauth.callback.unknown_state`), then delegates to `TomAuthenticationServer.authenticateExternal`. Returns a login result, not an OAuth result. Nothing here is browser-facing: an endpoint the provider redirected to would answer a browser navigation with a token pair. |

Keys raised: `oauth.callback.provider_error`, `oauth.callback.unknown_state`
(both `TomEndpointHandlerException`).

### TomExternalProvider

What every external identity provider has in common, whatever protocol it
speaks. `TomOAuthProviderConfig` (OAuth 2.0 / OpenID Connect) and
`TomSamlProviderConfig` (SAML 2.0) implement it, and everything downstream of
"the provider has said who this is" — linking, provisioning, the mapped roles,
the session — is written against it, so an enterprise identity provider behaves
the same over either protocol. `TomOAuthExchange.provider` is typed by it.

- **Kind:** `abstract interface class`

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The configuration id; what a login request names. Unique across both protocols. |
| `issuer` | `String` | The identifier identities are asserted under — the OIDC `iss`, or the SAML identity provider's entity id. Links are keyed by it. |
| `provisioning` | `TomOAuthProvisioning` | What a successful login with no local account does. |
| `roleMapping` | `TomExternalRoleMapping` | How the provider's group claims become Tom roles. |
| `tenancyMapping` | `TomExternalTenancyMapping` | Which claims name the tenant and the sign-in organization. |
| `clockSkew` | `Duration` | The tolerance applied to the provider's validity instants. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toDto` | `TomOAuthProviderDto toDto()` | The provider as the client-facing descriptor. |

### TomExternalRoleMapping

How an identity provider's group claims become Tom roles. Immutable, configured
per provider with `groupsClaim`, `roleMapping` and `defaultRoles`. The mapped
roles are recomputed from the claims on **every** login and applied to that
session's principal beside the account's own roles; the framework writes them to
no user store. Groups the mapping does not name grant nothing.

#### Constructors

```dart
const TomExternalRoleMapping({
  String groupsClaim = defaultGroupsClaim,
  Map<String, List<String>> roles = const {},
  List<String> defaultRoles = const [],
})

factory TomExternalRoleMapping.fromMap(String providerId, Map<Object?, Object?> map)
```

`fromMap` reads `groupsClaim`, `roleMapping` (a map of external group to a role
list, or to a single role) and `defaultRoles` from a provider's configuration
map. A `roleMapping` that is not a map, or a role list that is neither a list
nor a string, throws `oauth.config.invalid_role_mapping`: a mistyped security
setting stops the start rather than granting nothing quietly.

#### Static Properties

| Property | Value | Description |
| --- | --- | --- |
| `defaultGroupsClaim` | `'groups'` | The claim read when a provider names none. |
| `none` | `TomExternalRoleMapping()` | A mapping that grants nothing — the default of both provider types. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `groupsClaim` | `String` | The claim (OIDC) or attribute (SAML) carrying the user's groups. A dotted path reaches into a nested claim — Keycloak puts realm roles at `realm_access.roles` — and a claim whose own name contains a dot is found before the path is split. |
| `roles` | `Map<String, List<String>>` | External group → the Tom roles it grants. |
| `defaultRoles` | `List<String>` | The roles every login from this provider receives. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `groupsIn` | `List<String> groupsIn(Map<String, Object?> claims)` | The groups `claims` assert at `groupsClaim`: a list, a single string (one group, never split on commas), or absent. |
| `rolesFor` | `List<String> rolesFor(Map<String, Object?> claims)` | The `defaultRoles`, then the roles of every mapped group, without duplicates and in that order. |
| `claimAt` | `static Object? claimAt(Map<String, Object?> claims, String path)` | The claim named exactly `path` when there is one, otherwise the dotted path followed through nested maps. |
| `toString` | `String toString()` | Names the claim, the number of mapped groups and the default roles. |

### TomExternalTenancyMapping

Which claims (OIDC) or attributes (SAML) of an identity provider name the tenant
and the sign-in organization — for a provider that is itself a Tom identity
provider. Immutable, configured per provider with `tenantClaim`,
`organizationClaim` and `organizationParameter`. A configured claim is required.
The claimed tenant must be the one the request resolved to, or the sign-in is
refused (`login.error.tenant-mismatch`) before any account is linked or
provisioned; the claimed organization is the sign-in organization, whatever the
login asked for.

#### Constructors

```dart
const TomExternalTenancyMapping({
  String? tenantClaim,
  String? organizationClaim,
  String? organizationParameter,
})

factory TomExternalTenancyMapping.fromMap(Map<Object?, Object?> map)
```

`fromMap` reads the three keys from a provider's configuration map; an absent
or empty key is `null`.

#### Static Properties

| Property | Value | Description |
| --- | --- | --- |
| `none` | `TomExternalTenancyMapping()` | A mapping that reads neither — the default of both provider types. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tenantClaim` | `String?` | The claim naming the tenant — a name or a dotted path — or `null`. |
| `organizationClaim` | `String?` | The claim naming the sign-in organization, or `null`. |
| `organizationParameter` | `String?` | The OIDC authorization-request parameter the organization the login asked for is sent under, or `null`. |
| `isEmpty` *(getter)* | `bool` | Whether the mapping reads nothing. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `tenantIn` | `String? tenantIn(Map<String, Object?> claims)` | The tenant `claims` name, or `null` without a `tenantClaim`. Throws `login.error.oauth.tenant-missing` when the claim is configured and absent, `login.error.oauth.tenant-invalid` when it is not a tenant id. A one-element list — a SAML attribute — is its element. |
| `organizationIn` | `String? organizationIn(Map<String, Object?> claims)` | The organization `claims` name, or `null` without an `organizationClaim`. Throws `login.error.oauth.organization-missing` when the claim is configured and absent. |
| `toString` | `String toString()` | *(override)* Names both claims. |

### TomSamlException

A SAML message, configuration value or signature that cannot be used.
`clientThrow` defaults to `false`: what failed in a SAML response is the
operator's business, and telling a sender which check its forgery tripped helps
nobody but the sender. The client-facing keys (`saml.acs.unknown_state`,
`saml.flow.not_asserted`, `saml.flow.handoff_mismatch`,
`saml.config.unknown_provider`) pass `clientThrow: true`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomSamlException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
  bool clientThrow = false,
})
```

| Key | Raised when |
| --- | --- |
| `saml.config.not_a_map` · `saml.config.provider_not_a_map` | `saml.providers`, or one provider under it, is not a map. |
| `saml.config.missing_value` | A required setting (`issuer`, `ssoUrl`, `spEntityId`, `acsUrl`, `redirectUri`) is absent and no metadata supplies it. |
| `saml.config.metadata_not_loaded` | A provider relies on `metadataUrl` for a value and was read by the synchronous `fromConfiguration`. |
| `saml.config.metadata_failed` | The metadata document could not be fetched. |
| `saml.config.malformed_metadata` | The metadata is not an identity-provider `EntityDescriptor`, or declares a document type. |
| `saml.config.metadata_issuer_mismatch` | The metadata describes another entity than the configured `issuer`. |
| `saml.config.no_idp_certificate` | No identity-provider signing certificate is configured or published. |
| `saml.config.unreadable_certificate` · `saml.config.unreadable_key` · `saml.config.unreadable_file` | A certificate, the request signing key, or a named file cannot be read. |
| `saml.config.unknown_provider` | A lookup for an id no SAML provider is configured under. |
| `saml.acs.unknown_state` | A response's `RelayState` names no pending SAML login. |
| `saml.flow.not_asserted` · `saml.flow.handoff_mismatch` | A completion arrived before the identity provider's response, or with another code than the one issued. |
| `saml.response.*` · `saml.assertion.*` | A response the validator refuses — see `TomSamlResponseValidator`. |
| `saml.signature.*` · `saml.xml.unbound_prefix` | A signature the verifier refuses — see `TomXmlSignatureVerifier`. |

### TomXmlDsig

Namespace and algorithm identifiers of XML Signature. `abstract final`, constants
only.

#### Static Properties

| Property | Value |
| --- | --- |
| `namespace` | `http://www.w3.org/2000/09/xmldsig#` |
| `exclusiveC14n` | `http://www.w3.org/2001/10/xml-exc-c14n#` |
| `envelopedSignature` | `http://www.w3.org/2000/09/xmldsig#enveloped-signature` |
| `rsaSha256` | `http://www.w3.org/2001/04/xmldsig-more#rsa-sha256` |
| `rsaSha512` | `http://www.w3.org/2001/04/xmldsig-more#rsa-sha512` |
| `ecdsaSha256` | `http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha256` |
| `sha256` | `http://www.w3.org/2001/04/xmlenc#sha256` |
| `sha512` | `http://www.w3.org/2001/04/xmlenc#sha512` |
| `xmlNamespace` | `http://www.w3.org/XML/1998/namespace` |
| `xmlnsNamespace` | `http://www.w3.org/2000/xmlns/` |

### TomExclusiveCanonicalizer

Exclusive XML Canonicalization 1.0, without comments — the serialisation a
signature is computed over. Namespace declarations are rendered only where an
element or attribute uses them, attributes in canonical order, empty elements as
start and end tag, text and attribute values escaped one fixed way. `abstract
final`, statics only.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `canonicalize` | `static String canonicalize(XmlElement apex, {Set<String> inclusivePrefixes = const {}, XmlNode? omit})` | The canonical form of `apex` and its subtree, leaving out `omit` (the enveloped signature). `inclusivePrefixes` is the `InclusiveNamespaces` prefix list; `#default` names the default namespace. Throws `saml.xml.unbound_prefix` for a prefix used and never declared. |

### TomXmlSignatureVerifier

Verifies the enveloped XML signature on a SAML element against a fixed set of
trusted keys — exactly the profile SAML peers use: exclusive canonicalization,
RSA PKCS#1 v1.5 with SHA-256 or SHA-512 or ECDSA-SHA256 on P-256 (the raw
`r‖s` of RFC 4051 section 3.3), one reference to the signed element's `ID`, the
enveloped-signature transform, a SHA-256 or SHA-512 digest. SHA-1 is refused.
The signature's own `KeyInfo` is ignored: it verifies against the configured
certificates only.

#### Constructors

```dart
const TomXmlSignatureVerifier(List<pc.PublicKey> keys)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keys` | `List<pc.PublicKey>` | The keys a signature may verify against: `pc.RSAPublicKey` for RSA, `pc.ECPublicKey` on P-256 for ECDSA — several, so a key rotation at the peer verifies throughout. |

#### Static Properties

| Property | Value |
| --- | --- |
| `signatureAlgorithms` | RSA-SHA256, RSA-SHA512 and ECDSA-SHA256: the `SignatureMethod`s accepted. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `signatureOf` | `static XmlElement? signatureOf(XmlElement signed)` | The enveloped signature among `signed`'s children, or `null`. Throws `saml.signature.ambiguous` for several. |
| `verify` | `void verify(XmlElement signed, XmlDocument document)` | Verifies the signature that is a direct child of `signed` and covers it, in `document`. The reference must name `signed`'s `ID`, which must be unique in the document — the defence against signature wrapping. |
| `verifyMessage` | `void verifyMessage(XmlDocument document)` | Verifies the signature on `document`'s root — a protocol message of the HTTP-POST binding (`AuthnRequest`, `LogoutRequest`, `LogoutResponse`). Throws as `verify`. |
| `verifySignatureValue` | `static bool verifySignatureValue(String algorithm, pc.PublicKey key, List<int> data, List<int> signature)` | Whether `signature` is a valid `algorithm` signature of `data` by `key`; an RSA algorithm needs an RSA key, ECDSA-SHA256 an EC key on P-256 and a 64-byte value, anything else is `false`. |
| `signatureAlgorithmOf` | `static String signatureAlgorithmOf(pc.PrivateKey key)` | RSA-SHA256 for an RSA key, ECDSA-SHA256 for an EC key on P-256; throws `ArgumentError` for another key. |
| `signEnveloped` | `static void signEnveloped(XmlElement target, pc.PrivateKey key, {String? certificate})` | Signs `target` in place in the profile `verify` accepts (exclusive canonicalization, enveloped-signature transform, SHA-256, RSA-SHA256 or ECDSA-SHA256 by the key), after its `Issuer`; `certificate` (base64 DER) goes into the signature's `KeyInfo`. Throws `saml.signature.wrong_reference` for an element without an `ID`. |
| `signWith` | `static Uint8List signWith(String algorithm, pc.PrivateKey key, List<int> data)` | The `algorithm` signature of `data` with `key`; throws `saml.signature.unsupported_algorithm` for a combination the profile does not sign with. |
| `signRsa` | `static Uint8List signRsa(String algorithm, pc.RSAPrivateKey key, List<int> data)` | The RSA signing half, for a service provider that signs its `AuthnRequest`. |
| `signEcdsa` | `static Uint8List signEcdsa(pc.ECPrivateKey key, List<int> data)` | The ECDSA-SHA256 signature as XML Signature writes it — `r` and `s`, 32 bytes each — with the nonce of RFC 6979. |

| Key | Raised when |
| --- | --- |
| `saml.signature.missing` | The element carries no signature. |
| `saml.signature.ambiguous` | The element carries more than one. |
| `saml.signature.malformed` | A `SignedInfo` part is missing or repeated, or a value is not base64. |
| `saml.signature.unsupported_algorithm` | A canonicalization, transform, signature or digest algorithm outside the profile — SHA-1 included — or no enveloped-signature transform. |
| `saml.signature.wrong_reference` | The signature does not reference exactly the signed element, by an `ID` unique in the document. |
| `saml.signature.digest_mismatch` | The signed element was changed after signing. |
| `saml.signature.invalid` | The signature verifies against none of the configured keys. |

### TomSamlMessageKind

What kind of SAML message `TomSamlXml.parse` reads. Enum.

| Value | Parameter | Refused as |
| --- | --- | --- |
| `response` | `SAMLResponse` | `saml.response.malformed` · `saml.response.doctype` |
| `request` | `SAMLRequest` | `saml.request.malformed` · `saml.request.doctype` |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `parameter` | `String` | The form or query parameter the message travels in. |
| `malformedKey` | `String` | The key of a message that cannot be read. |
| `doctypeKey` | `String` | The key of a message that declares a document type or an entity. |

### TomSamlXml

The one hardened parse of every SAML message this server reads, as service
provider and as identity provider. `abstract final`, statics only.

#### Static Properties

| Property | Value |
| --- | --- |
| `protocolNamespace` | `urn:oasis:names:tc:SAML:2.0:protocol` |
| `maxMessageBytes` | 1 MiB: the largest message accepted, decoded and again inflated. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static XmlDocument parse(String encoded, {required TomSamlMessageKind kind, bool deflated = false, Set<String> roots = const {}})` | The document the base64 `encoded` holds — DEFLATE-compressed first when `deflated` (the HTTP-Redirect binding), inflated only up to `maxMessageBytes`. UTF-8 only, line ends normalised, no `<!DOCTYPE` or `<!ENTITY`, the root one of `roots` in the protocol namespace (any when empty). |
| `parseXml` | `static XmlDocument parseXml(String xml, {required TomSamlMessageKind kind, Set<String> roots = const {}})` | The same checks on text already decoded, from the declared encoding on. |

| Key | Raised when |
| --- | --- |
| `saml.request.malformed` · `saml.response.malformed` | Not base64, not DEFLATE, too large decoded or inflated, not UTF-8 or declaring another encoding, not XML, or another root element. |
| `saml.request.doctype` · `saml.response.doctype` | A document type or an entity is declared. |

### TomSamlRedirectBinding

The HTTP-Redirect binding (SAML Bindings 2.0, section 3.4): the message
DEFLATE-compressed and base64-encoded into the query, its signature over the
query string. The signed octets are rebuilt from the query as received —
`SAMLRequest` or `SAMLResponse`, `RelayState`, `SigAlg`, in that order, each
value as URL-encoded by its sender. `abstract final`, statics only.

#### Static Properties

| Property | Value |
| --- | --- |
| `signatureAlgorithms` | RSA-SHA256 and ECDSA-SHA256: the `SigAlg` values accepted. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `encode` | `static String encode(String xml, {required TomSamlMessageKind kind, String? relayState, pc.PrivateKey? signingKey})` | The query carrying `xml`, signed with `signingKey` when given. |
| `rawParameters` | `static Map<String, String> rawParameters(String rawQuery)` | The parameters with their values as sent, still URL-encoded. |
| `isSigned` | `static bool isSigned(String rawQuery)` | Whether the query carries a `Signature` or `SigAlg`. |
| `read` | `static XmlDocument read(String rawQuery, {required TomSamlMessageKind kind, Set<String> roots = const {}})` | The document the query's message holds, through `TomSamlXml.parse`. |
| `parameter` | `static String? parameter(String rawQuery, String name)` | A parameter, URL-decoded, or `null`. |
| `verifySignature` | `static void verifySignature(String rawQuery, List<pc.PublicKey> keys)` | Verifies the query signature against `keys`. |

| Key | Raised when |
| --- | --- |
| `saml.redirect.malformed` | A parameter twice, no message or both a request and a response, or a value that is not URL-encoded. |
| `saml.signature.missing` | No `Signature` or no `SigAlg`. |
| `saml.signature.unsupported_algorithm` | `SigAlg` is neither RSA-SHA256 nor ECDSA-SHA256. |
| `saml.signature.malformed` | The `Signature` is not base64. |
| `saml.signature.invalid` | The signature verifies against none of `keys`. |

### TomSamlNames

SAML 2.0 namespace and binding identifiers. `abstract final`, constants only.

#### Static Properties

| Property | Value |
| --- | --- |
| `assertion` | `urn:oasis:names:tc:SAML:2.0:assertion` |
| `protocol` | `urn:oasis:names:tc:SAML:2.0:protocol` |
| `metadata` | `urn:oasis:names:tc:SAML:2.0:metadata` |
| `redirectBinding` | `urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Redirect` |
| `postBinding` | `urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST` |
| `success` | `urn:oasis:names:tc:SAML:2.0:status:Success` |
| `bearer` | `urn:oasis:names:tc:SAML:2.0:cm:bearer` |

### TomSamlProviderConfig

One configured SAML 2.0 identity provider and this server's side of the trust.
Immutable.

- **Implements:** `TomExternalProvider`

#### Constructors

```dart
const TomSamlProviderConfig({
  required String id,
  required String issuer,
  required String ssoUrl,
  required List<pc.RSAPublicKey> idpSigningKeys,
  required String spEntityId,
  required String acsUrl,
  required String redirectUri,
  String? nameIdFormat,
  String? subjectAttribute,
  String? usernameAttribute,
  String? displayNameAttribute,
  bool requireSignedAssertion = false,
  pc.RSAPrivateKey? spSigningKey,
  String? spCertificate,
  TomOAuthProvisioning provisioning = TomOAuthProvisioning.autoProvision,
  TomExternalRoleMapping roleMapping = TomExternalRoleMapping.none,
  TomExternalTenancyMapping tenancyMapping = TomExternalTenancyMapping.none,
  Duration clockSkew = TomOAuthProviderConfig.defaultClockSkew,
  String displayNameKey = '',
  String iconKey = '',
})

factory TomSamlProviderConfig.fromMap(
  String id,
  Map<Object?, Object?> map, {
  TomSamlIdpMetadata? metadata,
})
```

`fromMap` takes the identity provider's side from `metadata` where the map does
not configure it; an explicit value wins. Configuration keys: `issuer`, `ssoUrl`,
`idpCertificates` (PEM or bare base64, one or a list), `idpCertificateFiles`,
`metadataUrl`, `spEntityId`, `acsUrl`, `redirectUri`, `nameIdFormat`,
`subjectAttribute`, `usernameAttribute`, `displayNameAttribute`,
`requireSignedAssertion`, `spSigningKeyFile`, `spCertificateFile`,
`provisioning`, `groupsClaim` / `defaultRoles` / `roleMapping`,
`clockSkewSeconds`, `displayNameKey`, `iconKey`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The provider key under `saml.providers`, and what a login names. |
| `issuer` | `String` | The identity provider's entity id. Every response and assertion must be issued by it; identity links are keyed by it. |
| `ssoUrl` | `String` | The identity provider's HTTP-Redirect single sign-on service. |
| `idpSigningKeys` | `List<pc.RSAPublicKey>` | Every key the identity provider signs with. |
| `spEntityId` | `String` | This server's entity id: the audience every assertion must name. |
| `acsUrl` | `String` | This server's assertion consumer service — the `Destination` and `Recipient` every response must name. |
| `redirectUri` | `String` | The application page the browser is sent to with the handoff code. |
| `nameIdFormat` | `String?` | The `NameIDPolicy` format requested, or `null` to leave it to the identity provider. A transient format changes on every login and cannot be linked. |
| `subjectAttribute` | `String?` | The attribute holding the stable subject, or `null` for the `NameID`. |
| `usernameAttribute` | `String?` | The attribute a local username is derived from, or `null` for the subject. |
| `displayNameAttribute` | `String?` | The attribute carrying a display name, or `null`. |
| `requireSignedAssertion` | `bool` | Whether the assertion itself must be signed. Off: a signed response covers the assertion inside it. |
| `spSigningKey` | `pc.RSAPrivateKey?` | The key `AuthnRequest`s are signed with, or `null` to send them unsigned. |
| `spCertificate` | `String?` | This server's signing certificate, base64 DER, published in its metadata; or `null`. |
| `provisioning` | `TomOAuthProvisioning` | `autoProvision` unless configured. |
| `roleMapping` | `TomExternalRoleMapping` | How the group attribute becomes Tom roles. |
| `tenancyMapping` | `TomExternalTenancyMapping` | Which attributes name the tenant and the sign-in organization; its `organizationParameter` has no SAML counterpart. |
| `clockSkew` | `Duration` | The tolerance on the assertion's validity windows. |
| `displayNameKey` | `String` | Resource key of the provider's label; `oauth.<id>.name` from configuration. |
| `iconKey` | `String` | Resource key of the provider's icon; `oauth.<id>.icon` from configuration. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toDto` | `TomOAuthProviderDto toDto()` | The client-facing descriptor, the same shape an OAuth provider answers. |
| `toString` | `String toString()` | `TomSamlProviderConfig(id -> issuer)`. |

### TomSamlCertificates

Reading the certificates and keys a SAML configuration names. `abstract final`,
statics only.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `publicKeyOf` | `static pc.RSAPublicKey publicKeyOf(String providerId, String certificate)` | The RSA public key of an X.509 certificate given as PEM or bare base64 DER. Throws `saml.config.unreadable_certificate`. |
| `verificationKeyOf` | `static pc.PublicKey verificationKeyOf(String peer, String certificate)` | The key a signature of the certificate's holder verifies with: RSA, or EC on P-256. Throws `saml.config.unreadable_certificate` for anything else. |
| `privateKeyOf` | `static pc.RSAPrivateKey privateKeyOf(String providerId, String pem)` | The RSA private key in a PEM (PKCS#8 or PKCS#1). Throws `saml.config.unreadable_key`. |
| `base64Of` | `static String base64Of(String certificate)` | The base64 DER body, without PEM armour or whitespace. |

### TomSamlIdpMetadata

What an identity provider's metadata document says about it.

#### Constructors

```dart
const TomSamlIdpMetadata({
  required String entityId,
  required String? ssoRedirectUrl,
  required List<String> signingCertificates,
})

factory TomSamlIdpMetadata.parse(String providerId, String xml)
```

`parse` reads an `EntityDescriptor` with an `IDPSSODescriptor` (or the first such
one in an `EntitiesDescriptor`) and throws `saml.config.malformed_metadata` for
anything else, including a document that declares a document type.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `entityId` | `String` | The identity provider's entity id. |
| `ssoRedirectUrl` | `String?` | Its HTTP-Redirect single sign-on service, or `null` when it offers none. |
| `signingCertificates` | `List<String>` | Its signing certificates, base64 DER. |

### TomSamlProviders

The configured SAML identity providers, read from `saml.providers`. Installed as
a bean at start-up, after `load` has fetched the metadata.

- **Constant:** `configurationKey = 'saml.providers'`
- **Constant:** `tenantsConfigurationKey = 'saml.tenants'`
- **Static:** `tenants` — `TomTenantProviderSets<TomSamlProviders>`, the provider sets installed per tenant.

#### Constructors

```dart
TomSamlProviders(Map<String, TomSamlProviderConfig> providers)
factory TomSamlProviders.fromConfiguration([TomServerConfigResourceProvider? config])
```

`fromConfiguration` fetches nothing, so a provider that relies on `metadataUrl`
for a value it does not configure is refused with
`saml.config.metadata_not_loaded`. An absent key is an empty set.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `providers` | `Map<String, TomSamlProviderConfig>` | The providers, keyed by id. |
| `isEmpty` *(getter)* | `bool` | Whether no provider is configured. |
| `descriptors` *(getter)* | `List<TomOAuthProviderDto>` | The providers as client-facing descriptors, in configuration order. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `resolve` | `static TomSamlProviders? resolve()` | The set of the tenant in context (`tenants`) or, for a tenant without one and outside every tenant, the installed bean — `null` when neither is there. |
| `loadTenants` | `static Future<void> loadTenants({TomServerConfigResourceProvider? config, TomOAuthTokenTransport? transport})` | Reads every tenant's `saml.tenants.<id>.providers`, fetching each `metadataUrl`, and installs each in `tenants`. Nothing when the key is absent; a malformed block throws `saml.config.tenants_not_a_map`. |
| `load` | `static Future<TomSamlProviders> load({TomServerConfigResourceProvider? config, TomOAuthTokenTransport? transport})` | The start-up call: reads `saml.providers`, fetching every provider's `metadataUrl`. |
| `discover` | `static Future<TomSamlProviders> discover(Object? raw, {TomOAuthTokenTransport? transport})` | The provider set `raw` configures, each `metadataUrl` fetched and parsed. A document that cannot be fetched fails with `saml.config.metadata_failed`. The metadata is trusted because of where it came from, so name an `https` address. |
| `lookup` | `TomSamlProviderConfig? lookup(String id)` | The provider under `id`, or `null`. |
| `operator []` | `TomSamlProviderConfig operator [](String id)` | The provider under `id`; throws `saml.config.unknown_provider`. |
| `toString` | `String toString()` | Names the configured ids. |

### TomSamlFlow

SAML 2.0 Web Browser SSO, service-provider initiated: the `AuthnRequest` out over
the HTTP-Redirect binding, the `Response` back over HTTP-POST, and a third leg
that hands the verified identity to the application's own call. It shares the
pending-authorization store with the OAuth flow, and `TomOAuthFlow` dispatches to
it by provider id.

#### Constructors

```dart
TomSamlFlow({
  required TomSamlProviders providers,
  required TomOAuthStateStore stateStore,
  DateTime Function()? clock,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `providers` | `TomSamlProviders` | The configured identity providers. |
| `stateStore` | `TomOAuthStateStore` | Where pending authorizations are kept. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `beginAuthorization` | `Future<TomOAuthAuthorizationDto> beginAuthorization(TomOAuthAuthorizationRequest request)` | Stores a pending record whose `nonce` is the `AuthnRequest`'s `ID`, and answers the identity provider's address carrying the deflated request, the `RelayState` and, with a signing key — the tenant's service-provider key (`TomSamlTenantKeys`), else the provider's — the redirect-binding signature. |
| `acceptResponse` | `Future<String> acceptResponse({required String samlResponse, required String relayState})` | The assertion consumer service: spends the pending record, verifies the response (decrypting an encrypted assertion with `decryptionKeysFor`), stores the verified identity under the same handle with the digest of a one-time code, and answers the application's `redirectUri` with `code` and `state`. A refused response answers the same page with `error=access_denied`, `error_description=<key>` and `state`, and is logged. Throws `saml.acs.unknown_state` when `relayState` names no pending SAML flow. |
| `completeAuthorization` | `Future<TomOAuthExchange> completeAuthorization(TomOAuthAuthorizationState pending, String code)` | Hands the verified identity to the login. Throws `saml.flow.not_asserted` and `saml.flow.handoff_mismatch`. |
| `metadataFor` | `Future<String> metadataFor(String providerId)` | This server's service-provider metadata: entity id, certificates, `NameIDFormat` and the HTTP-POST assertion consumer service. With the tenant's service-provider keys, every published one for signing and for encryption — both during a roll-over; otherwise the configured `spCertificateFile` for signing. |
| `decryptionKeysFor` | `static Future<List<pc.RSAPrivateKey>> decryptionKeysFor(TomSamlProviderConfig provider)` | The keys an encrypted assertion is decrypted with: the tenant's service-provider keys (next, active, retired within their window), else the provider's `spSigningKeyFile` key, else none. |
| `authnRequestXml` | `static String authnRequestXml(TomSamlProviderConfig provider, String requestId, DateTime instant)` | The `AuthnRequest`. |
| `redirectUrlFor` | `static String redirectUrlFor(TomSamlProviderConfig provider, String requestXml, String relayState, {pc.RSAPrivateKey? signingKey})` | The single sign-on address carrying the request over the HTTP-Redirect binding, signed over the query string exactly as sent with `signingKey`, else with the provider's signing key when it has one. |

### TomSamlResponseValidator

Verifies a SAML `Response` for one provider and answers the identity it asserts.
The assertion read is always the one verified — a child of the verified response,
or itself verified — never one found by searching the document.

#### Constructors

```dart
const TomSamlResponseValidator(TomSamlProviderConfig provider, {List<pc.RSAPrivateKey> decryptionKeys = const []})
```

#### Static Properties

| Property | Value | Description |
| --- | --- | --- |
| `maxResponseBytes` | `1024 * 1024` | The largest response accepted, decoded. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `provider` | `TomSamlProviderConfig` | The provider the response must come from. |
| `decryptionKeys` | `List<pc.RSAPrivateKey>` | The keys an `EncryptedAssertion` is decrypted with; none refuses one. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `validate` | `TomExternalIdentity validate(String samlResponse, {required String requestId, required DateTime now})` | Verifies the base64 `SAMLResponse` against the request this flow sent, answering the identity with its claims, groups and mapped roles. An attribute sent as several `Attribute` elements contributes every value. |

| Key | Refused because |
| --- | --- |
| `saml.response.malformed` | Not base64, not XML, too large, or not a `samlp:Response`. |
| `saml.response.doctype` | The document declares a document type. |
| `saml.response.wrong_destination` | `Destination` is not this server's assertion consumer service. |
| `saml.response.wrong_request` | `InResponseTo` does not name the request this flow sent. |
| `saml.response.wrong_issuer` | The response or assertion was issued by another entity. |
| `saml.response.status_not_success` | The identity provider reports a failure. |
| `saml.response.encrypted_unsupported` | The assertion is encrypted and no decryption key is given. |
| `saml.encryption.*` | The encrypted assertion cannot be decrypted — see `TomXmlEncryption`. |
| `saml.response.assertion_count` | Not exactly one assertion. |
| `saml.signature.*` | The signature is missing or does not verify. |
| `saml.assertion.unsigned` | The provider requires a signed assertion and only the response is signed. |
| `saml.assertion.missing_subject` | No subject to link the identity to. |
| `saml.assertion.no_bearer_confirmation` | No bearer confirmation for this recipient, this request and the present moment. |
| `saml.assertion.not_yet_valid` · `saml.assertion.expired` | Outside the assertion's `Conditions`, beyond the clock skew. |
| `saml.assertion.wrong_audience` | The assertion is not addressed to this service provider. |

### TomSamlService

The two SAML endpoints that cannot be the application's call. `@tomReflector
@tomService`; both `@TomPublicAccess` — the signed response *is* the credential,
and metadata is published by design.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `assertionConsumer` | `Future<Object> assertionConsumer(TomMultipartForm form)` | `POST /saml/acs`, form-urlencoded: accepts `SAMLResponse` and `RelayState` and answers `303` to the application's page. `400` when the post names no pending SAML login. |
| `metadata` | `Future<Response> metadata(String providerId)` | `GET /saml/metadata/<providerId>`, `logRequests: false`: this server's metadata as `application/samlmetadata+xml`; `404` for an unknown id. |

### TomSamlServer

The default `TomSamlService` (`@tomReflector @tomComponent`), answering from
`TomOAuthFlow.fromBeans().saml`.

- **Implements:** `TomSamlService`

#### Constructors

```dart
const TomSamlServer()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `assertionConsumer` | `Future<Object> assertionConsumer(TomMultipartForm form)` | *(override)* |
| `metadata` | `Future<Response> metadata(String providerId)` | *(override)* |

### TomJwtKeyException

A key or signing setting that cannot be used. Every case names this
deployment's configuration, so it is constructed with `clientThrow: false`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomJwtKeyException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
})
```

| Key | Raised when |
| --- | --- |
| `jwt.keys.unknown_algorithm` | `jwtAlgorithm` names no supported algorithm. `parameters`: `algorithm`. |
| `jwt.keys.unreadable_key_file` | A configured key file cannot be read or holds no key of the configured algorithm's kind. `parameters`: `source`, `algorithm`. |
| `jwt.keys.verify_only` | A token was to be issued by a server configured with verification keys only. |

### TomJwtAlgorithm

The token signing algorithms a deployment may configure.

| Value | Meaning |
| --- | --- |
| `rs256` | RSA PKCS#1 v1.5 with SHA-256 — the default, verified by every JWT library and gateway. |
| `es256` | ECDSA over P-256 with SHA-256 — smaller keys and signatures. |
| `eddsa` | EdDSA over Ed25519 (RFC 8037) — the smallest keys and signatures, deterministic; published as an `OKP` key. |
| `hs256` | HMAC with SHA-256 — one shared secret signs and verifies; for a single service, and never published. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `jwtName` | `String` | The name in a token's `alg` header: `RS256`, `ES256`, `EdDSA`, `HS256`. |
| `isAsymmetric` | `bool` | Whether signing and verifying use different keys. |
| `algorithm` | `jwt.JWTAlgorithm` | The `dart_jsonwebtoken` algorithm. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomJwtAlgorithm parse(String name)` | The algorithm named `name` (`RS256`, `ES256`, `EdDSA`, `HS256`; any case). Throws `jwt.keys.unknown_algorithm` for any other name. |

### TomJwtKey

One key a token can be verified with, under its id.

#### Constructors

```dart
factory TomJwtKey.publicPem(String pem, TomJwtAlgorithm algorithm, {String source = 'PEM'})
factory TomJwtKey.publicJwk(Map<String, Object?> jwk, TomJwtAlgorithm algorithm)
factory TomJwtKey.hmac(jwt.SecretKey secret)
```

`publicPem` reads an SPKI public key of the algorithm's kind and throws
`jwt.keys.unreadable_key_file`, naming `source`, when `pem` holds none.
`publicJwk` reads a published public JWK back (a private member `d` is
ignored), with the same refusal. `hmac`
wraps an HS256 secret, which has no id.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String?` | The `kid` a token signed with the key carries. For an asymmetric key, the RFC 7638 thumbprint of its public JWK, so every server derives the same id from the same key without being told it. `null` for an HMAC secret. |
| `algorithm` | `TomJwtAlgorithm` | The algorithm the key verifies. |
| `verificationKey` | `jwt.JWTKey` | The key `dart_jsonwebtoken` verifies with: the public key, or the secret. |
| `jwk` | `Map<String, Object?>?` | The public JWK as the JSON Web Key Set publishes it — the required members plus `kid`, `use: sig` and `alg`; `null` for an HMAC secret. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `thumbprint` | `static String thumbprint(Map<String, Object?> requiredMembers)` | The RFC 7638 thumbprint: the base64url SHA-256 of the members in lexicographic order, without whitespace or padding. |

### TomJwtSigningKey

A signing key and the public key it publishes.

#### Constructors

```dart
factory TomJwtSigningKey.privatePem(String pem, TomJwtAlgorithm algorithm, {String source = 'PEM'})
factory TomJwtSigningKey.rsa(jwt.RSAPrivateKey private)
factory TomJwtSigningKey.ec(jwt.ECPrivateKey private)
factory TomJwtSigningKey.ed25519(jwt.EdDSAPrivateKey private)
```

`privatePem` reads a PKCS#8 private key — RSA for RS256, EC on the named curve
P-256 for ES256, Ed25519 for EdDSA — derives its public half, and throws
`jwt.keys.unreadable_key_file`, naming `source`, when `pem` holds no key of the
algorithm's kind. `rsa` wraps an RSA private key already parsed, `ec` a P-256
one for ES256, `ed25519` an Ed25519 one.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `signingKey` | `jwt.JWTKey` | The key tokens are signed with. |
| `publicKey` | `TomJwtKey` | The public half, as it verifies and is published. |
| `keyId` | `String` | The id signed tokens carry — `publicKey.keyId`. |

### TomJwtSigning

How this process signs and verifies tokens: the algorithm, the key tokens are
signed with, every key a token may be verified with, and the issuer and
audience tokens carry. Installed by `installJwtSigning`; until then `current`
describes the process-wide `TomJwtConfiguration` default — HS256 with its
secret, issuer `tom`.

#### Constructors

```dart
TomJwtSigning({
  required TomJwtAlgorithm algorithm,
  required List<TomJwtKey> keys,
  String? signingKeyId,
  bool canSign = true,
  String issuer = defaultIssuer,
  String? audience,
})
```

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `defaultIssuer` | `static const String defaultIssuer = 'tom'` | The issuer a deployment that configures none writes and expects. |
| `current` | `static TomJwtSigning get current` | The installed description, or the one implied by the `TomJwtConfiguration` default. |
| `install` | `static void install(TomJwtSigning signing)` | Installs `signing` as `current`. |
| `isInstalled` | `static bool get isInstalled` | Whether `install` installed a description (`installJwtSigning` did); `TomServer.start` runs `selfTestJwtSigning` only then. |
| `reset` | `static void reset()` | Forgets the installed description. Test support. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `algorithm` | `TomJwtAlgorithm` | The algorithm every token is signed with and every token must name. |
| `keys` | `List<TomJwtKey>` | Every key a token may be verified with: the signing key's public half first, then the retired keys still verifying. |
| `signingKeyId` | `String?` | The `kid` tokens are signed under; `null` for HS256 and on a verify-only server. |
| `canSign` | `bool` | Whether this process can issue tokens, or only verify them. |
| `issuer` | `String` | The `iss` every token carries and must carry. |
| `audience` | `String?` | The `aud` every token carries and must carry, or `null` for none. |
| `jwks` | `Map<String, Object?>?` | The JSON Web Key Set publishing every verification key; `null` for HS256, whose secret is never published. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `keyFor` | `TomJwtKey? keyFor(String? keyId)` | The key a token with header `kid` `keyId` verifies against, or `null`. HS256 has one key and no ids, so its key answers for any token. |
| `requireSigning` | `void requireSigning()` | Throws `jwt.keys.verify_only` unless this process can issue tokens. `TomAuthenticationServer` calls it before minting. |

### TomTenantKeyException

A failure of the tenant key store; its key says which:
`tenant_keys.no_active_key`, `tenant_keys.compromised`,
`tenant_keys.unknown_key`, `tenant_keys.unreadable_key`,
`tenant_keys.unsupported_algorithm`. In `authentication/tenant_keys.dart`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomTenantKeyException(String key, String defaultUserMessage, {Map<String, Object?>? parameters, Object? rootException})
TomTenantKeyException.noActiveKey(TomTenantKeyPurpose purpose)
TomTenantKeyException.compromised(String keyId)
```

`noActiveKey` is `tenant_keys.no_active_key` naming the purpose; `compromised`
is `tenant_keys.compromised` naming the key id.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `isNoActiveKey` | `bool` | Whether this is `noActiveKey`'s refusal (getter). |

### TomTenantKeyPurpose

What a tenant key is for (enum): `tokenSigning` (`token-signing`),
`samlSigning` (`saml-signing`), `samlServiceProvider` (`saml-sp`) and
`encryption` (`encryption`). The SAML and JWE keys share the table with the
token signing keys.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `wireName` | `String` | The value stored in the `purpose` column. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomTenantKeyPurpose parse(String wireName)` | The purpose stored as `wireName`. |

### TomTenantKeyState

Where a tenant key is in its life (enum): `next` (published ahead, not yet
signing), `active` (the key that signs), `retired` (no longer signing; verifies
until its `notAfter`).

### TomTenantSigningKey

One tenant key as stored: a row of `tom_tenant_signing_key`, a tenant table
(`@TomTenantTable`), so it lives in the tenant's schema or database or in the
shared schema under its tenant id — and goes with the tenant's deletion, move
and export. `privateKeyJson` is `@TomEncrypted`: AES-256-GCM under the field
keyring's data key, which the installation's key-encryption key wraps.

#### Constructors

```dart
TomTenantSigningKey({int id = -1, String tenantId = '', String keyId = '', String purpose = '', String algorithm = '', String state = '', DateTime? notBefore, DateTime? notAfter, DateTime? createdAt, String publicJwk = '', String privateKeyJson = ''})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key (`id`), `-1` until persisted. |
| `tenantId` | `String` | The tenant (`tenant_id`), filled by the repository from the tenant in context. |
| `keyId` | `String` | The key id (`key_id`): the RFC 7638 JWK thumbprint of the public half. |
| `purpose` | `String` | The `TomTenantKeyPurpose.wireName` (`purpose`). |
| `algorithm` | `String` | `RS256`, `ES256` or `EdDSA` (`algorithm`). |
| `state` | `String` | The `TomTenantKeyState` name (`state`). |
| `notBefore` | `DateTime?` | From when the key signs (`not_before`). |
| `notAfter` | `DateTime?` | Until when a retired key verifies (`not_after`). |
| `createdAt` | `DateTime?` | When it was generated or imported (`created_at`). |
| `publicJwk` | `String` | The public JWK as JSON (`public_jwk`). |
| `privateKeyJson` | `String` | The private key material as JSON (`private_key`), `@TomEncrypted`. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `String` | The table's DDL; the reference migration `[5]-create_tom_tenant_signing_key.sql` of the authentication tenant tree reproduces it. |

### TomTenantSigningKeyRepository

`TomSqlDatasourceRepository<TomTenantSigningKey, int>` — an ordinary repository
with no added behaviour.

### TomTenantKeyInfo

A tenant key as `TomTenantKeys` answers it: everything but the private half.
`@immutable`.

#### Constructors

```dart
const TomTenantKeyInfo({required String keyId, required TomTenantKeyPurpose purpose, required TomJwtAlgorithm algorithm, required TomTenantKeyState state, required Map<String, Object?> publicJwk, DateTime? notBefore, DateTime? notAfter, DateTime? createdAt})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key id (JWK thumbprint). |
| `purpose` | `TomTenantKeyPurpose` | What the key is for. |
| `algorithm` | `TomJwtAlgorithm` | Its algorithm. |
| `state` | `TomTenantKeyState` | Where it is in its life. |
| `publicJwk` | `Map<String, Object?>` | The public JWK. |
| `notBefore` | `DateTime?` | From when it signs. |
| `notAfter` | `DateTime?` | Until when a retired key verifies. |
| `createdAt` | `DateTime?` | When it was made. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* Purpose, algorithm, state and key id. |

### TomTenantKeyCheck

What `TomTenantKeys.checkTenantKey` finds about one purpose of a tenant's keys.
`@immutable`.

#### Constructors

```dart
const TomTenantKeyCheck({required TomTenantKeyPurpose purpose, required TomTenantKeyInfo? active, required TomTenantKeyInfo? next, required List<TomTenantKeyInfo> retired, required List<String> compromised})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `purpose` | `TomTenantKeyPurpose` | The purpose checked. |
| `active` | `TomTenantKeyInfo?` | The active key, or `null`. |
| `next` | `TomTenantKeyInfo?` | The key published ahead, or `null`. |
| `retired` | `List<TomTenantKeyInfo>` | The retired keys still held. |
| `compromised` | `List<String>` | The ids of the tenant's keys of the purpose on the platform's compromised list. |
| `problems` | `List<String>` | `noActiveKey`, `activeCompromised`, `nextCompromised`; empty when the tenant can sign. |
| `ok` | `bool` | Whether the tenant can sign with a key that is not compromised. |

### TomTenantKeyMaterial

The private material of a tenant key: generated, imported from a PEM, or read
back from its stored JSON.

#### Constructors

```dart
factory TomTenantKeyMaterial.generate(TomJwtAlgorithm algorithm)
factory TomTenantKeyMaterial.fromPem(String pem, TomJwtAlgorithm algorithm)
factory TomTenantKeyMaterial.fromJson(String json)
```

`generate` makes RSA 2048 for RS256, P-256 for ES256, Ed25519 for EdDSA, from a
secure random source; HS256 has no key pair (`tenant_keys.unsupported_algorithm`).
`fromPem` reads a private key in PKCS 8, PKCS 1 or SEC 1 form; an unreadable one, and
`fromJson` of an unreadable value, throw `tenant_keys.unreadable_key`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `algorithm` | `TomJwtAlgorithm` | The algorithm the key signs with. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `String toJson()` | The material as the JSON stored, encrypted, in the key's row. |
| `toSigningKey` | `TomJwtSigningKey toSigningKey()` | The key, ready to sign with; its public half names it. |

### TomTenantKeys

A tenant's own keys: generated, imported, rotated and checked, kept in the
tenant's own data source with the private half encrypted under the field
keyring, refused once the platform lists them as compromised. Works on the
tenant in context. The names follow Tom UAM's IFM.

#### Constructors

```dart
TomTenantKeys(TomSqlDatasourceRepository<TomTenantSigningKey, int> repository, {required TomCompromisedKeys compromised, Duration retiredVerificationWindow = const Duration(days: 1), TomTenantKeyEncryption? tenantEncryption})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomSqlDatasourceRepository<TomTenantSigningKey, int>` | Where the keys are read and written. |
| `compromised` | `TomCompromisedKeys` | The platform's compromised-key list. |
| `retiredVerificationWindow` | `Duration` | How long a retired key still verifies (default a day). |
| `tenantEncryption` | `TomTenantKeyEncryption?` | The tenants' own key-encryption keys, or `null`: the private halves are wrapped by the installation's keyring alone. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `setTenantKey` | `Future<TomTenantKeyInfo> setTenantKey(String pem, {TomJwtAlgorithm algorithm = TomJwtAlgorithm.rs256, TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | Makes the key in `pem` the active key for `purpose`; the active one before it is retired. |
| `generateTenantKey` | `Future<TomTenantKeyInfo> generateTenantKey({TomJwtAlgorithm algorithm = TomJwtAlgorithm.rs256, TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning, bool activate = false})` | Generates a key, published ahead as `next` (replacing a `next` before it) or, with `activate`, made active. |
| `rotateTenantKey` | `Future<TomTenantKeyInfo> rotateTenantKey({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning, TomJwtAlgorithm? algorithm})` | The `next` key becomes active, or a new key of `algorithm` (the active key's, else RS256) does; the previous active key is retired and verifies for `retiredVerificationWindow`. |
| `checkTenantKey` | `Future<TomTenantKeyCheck> checkTenantKey({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | The active, next and retired keys of `purpose` and which are compromised. |
| `signingKey` | `Future<TomJwtSigningKey> signingKey({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | The active key, decrypted; `tenant_keys.no_active_key`, `tenant_keys.compromised`. |
| `verificationKey` | `Future<TomJwtKey> verificationKey(String keyId)` | The tenant's key `keyId` to verify with; `tenant_keys.unknown_key` for one not held or retired past its window, `tenant_keys.compromised` for a listed one. |
| `verificationKeys` | `Future<List<TomJwtKey>> verificationKeys({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | The active, next and in-window retired keys, none compromised — what the tenant's JWKS publishes. |
| `keyPairs` | `Future<List<(TomTenantKeyInfo, TomJwtSigningKey)>> keyPairs({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | The same keys with their private halves — what a roll-over publishes and what decrypts under either key. |
| `withdrawRetiredKeys` | `Future<List<String>> withdrawRetiredKeys({TomTenantKeyPurpose purpose = TomTenantKeyPurpose.tokenSigning})` | Ends the window of every retired key of `purpose` now — the end of a roll-over's overlap; answers the ids withdrawn. |
| `useTenantKeyEncryption` | `Future<void> useTenantKeyEncryption(TomTenantKekReference reference, {TomProtectedValue? credential, String? setBy})` | Wraps the tenant's keys a second time by its own key-encryption key: records the reference, wraps a data key of the tenant's by it and seals every private key under it, in one transaction. `credential`: the credential of an HSM key kind that takes one. |
| `useTemporaryKey` | `Future<TomTenantEmergencyKey> useTemporaryKey({TomProtectedValue? key, String? setBy})` | Lets the emergency temporary key (`key`, or one generated) stand in while the tenant's own key cannot be used; every purpose whose active key no longer opens gets a new active key of its algorithm, and the unreadable keys are withdrawn. |
| `stopTenantKeyEncryption` | `Future<void> stopTenantKeyEncryption()` | Opens every private key, stores it wrapped by the installation alone, removes the reference. |

### TomTenantEmergencyKey

What `TomTenantKeys.useTemporaryKey` did. In
`authentication/tenant_keys.dart`.

#### Constructors

```dart
const TomTenantEmergencyKey({required String fingerprint, required List<TomTenantKeyInfo> newKeys})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `fingerprint` | `String` | The SHA-256 of the emergency key, in hex (final). |
| `newKeys` | `List<TomTenantKeyInfo>` | The new active keys, one per purpose whose key could no longer be read (final). |

### TomTenantKekException

A failure of a tenant's key-encryption key: `tenant_kek.not_enabled`,
`tenant_kek.credential_in_reference`, `tenant_kek.unknown_kind`,
`tenant_kek.revoked`, `tenant_kek.unreachable`, `tenant_kek.unreadable`,
`tenant_kek.credential_not_accepted`, `tenant_kek.no_material_store`,
`tenant_kek.own_key_available`. In
`authentication/tenant_key_encryption.dart`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomTenantKekException(String key, String defaultUserMessage, {Map<String, Object?>? parameters, Object? rootException})
```

### TomTenantKekReference

Where a tenant's key-encryption key is — never a credential (immutable).

#### Constructors

```dart
TomTenantKekReference({required String kind, required String id, Map<String, Object?> settings = const {}})
```

Settings whose name looks like a credential (it contains `secret`,
`password`, `credential`, `accessKey`, `privateKey` or `apiKey`, or ends in
`token` or `pin`) are refused with `tenant_kek.credential_in_reference`; a
PKCS #11 `tokenLabel` is not one.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `kind` | `String` | The provider kind, registered with `TomKeyEncryptionKeyKinds` (final). |
| `id` | `String` | The tenant's name for the key (final). |
| `settings` | `Map<String, Object?>` | Where the key is, unmodifiable (final). |
| `credential` | `TomProtectedValue?` | The credential of an HSM key kind, carried only while the key is built (`withCredential`); never in `toJson` (final). |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `fromJson` | `static TomTenantKekReference fromJson(Map<String, Object?> json)` | The reference `json` stores. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | As stored. |
| `withCredential` | `TomTenantKekReference withCredential(TomProtectedValue credential)` | This reference carrying `credential` for the build of its key. |

### TomTenantKekRecord

What a tenant's key-encryption key holds (immutable).

#### Constructors

```dart
const TomTenantKekRecord({required TomTenantKekReference reference, required String dataKeyId, required List<int> wrappedDataKey, required DateTime createdAt, DateTime? rewrappedAt, TomTenantKekReference? standsInFor, DateTime? temporarySince, DateTime? ownKeyTriedAt, DateTime? ownKeyAnsweringSince})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `reference` | `TomTenantKekReference` | Where the key-encryption key is (final). |
| `dataKeyId` | `String` | The data key's id, bound into its wrapping and every sealed value (final). |
| `wrappedDataKey` | `List<int>` | The data key, wrapped by the key-encryption key (final). |
| `createdAt` | `DateTime` | When the tenant's keys were first wrapped (final). |
| `rewrappedAt` | `DateTime?` | When the data key was last re-wrapped (final). |
| `standsInFor` | `TomTenantKekReference?` | While the emergency key wraps the data key (`reference` of kind `TomTenantKeyEncryption.temporaryKind`): the own key it stands in for (final). |
| `temporarySince` | `DateTime?` | Since when the emergency key stands in (final). |
| `ownKeyTriedAt` | `DateTime?` | When the own key was last tried meanwhile (final). |
| `ownKeyAnsweringSince` | `DateTime?` | Since when the own key has answered without interruption meanwhile; `null` after a failed try (final). |
| `isTemporary` | `bool` | Whether the emergency key wraps the data key (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `tried` | `TomTenantKekRecord tried(DateTime triedAt, DateTime? answeringSince)` | This record with the own key's last try at `triedAt`, answering since `answeringSince` (`null`: it failed). |

### TomTenantKekStore

Where the tenants' records are kept (abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `Future<TomTenantKekRecord?> read(String tenant)` | The tenant's record, or `null`. |
| `write` | `Future<void> write(String tenant, TomTenantKekRecord record)` | Replaces the tenant's record. |
| `remove` | `Future<void> remove(String tenant)` | Removes it. |

### TomMemoryTenantKekStore

`TomTenantKekStore` in memory, for one process and tests.

- **Implements:** `TomTenantKekStore`

### TomTenantKekRow

A tenant's record as stored: a row of `tom_tenant_key_encryption_key`, a tenant
table (`@TomTenantTable`, `@TomPrimaryReads`).

#### Constructors

```dart
TomTenantKekRow({int id = -1, String tenantId = '', String reference = '', String dataKeyId = '', String wrappedDataKey = '', DateTime? createdAt, DateTime? rewrappedAt, String? standsInFor, DateTime? temporarySince, DateTime? ownKeyTriedAt, DateTime? ownKeyAnsweringSince})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key. |
| `tenantId` | `String` | The tenant. |
| `reference` | `String` | The reference, JSON; no credential. |
| `dataKeyId` | `String` | The data key's id. |
| `wrappedDataKey` | `String` | The wrapped data key, base64. |
| `createdAt` | `DateTime?` | When the tenant's keys were first wrapped. |
| `rewrappedAt` | `DateTime?` | When the data key was last re-wrapped. |
| `standsInFor` | `String?` | While the emergency key stands in: the own key's reference, JSON. |
| `temporarySince` | `DateTime?` | Since when the emergency key stands in. |
| `ownKeyTriedAt` | `DateTime?` | When the own key was last tried meanwhile. |
| `ownKeyAnsweringSince` | `DateTime?` | Since when the own key has answered without interruption meanwhile. |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `createTableSql` | `static const String createTableSql` | The table's DDL; the reference migration `[6]-create_tom_tenant_key_encryption_key.sql` reproduces it. |

### TomTenantKekRowRepository

The repository for `TomTenantKekRow`.

- **Extends:** `TomSqlDatasourceRepository<TomTenantKekRow, int>`

### TomSqlTenantKekStore

`TomTenantKekStore` over `tom_tenant_key_encryption_key`, read and written in
each tenant's own place.

- **Implements:** `TomTenantKekStore`

#### Constructors

```dart
TomSqlTenantKekStore([TomTenantKekRowRepository? repository])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomTenantKekRowRepository` | The repository (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `Future<TomTenantKekRecord?> read(String tenant)` | *(override)* Reads the tenant's row. |
| `write` | `Future<void> write(String tenant, TomTenantKekRecord record)` | *(override)* Saves the tenant's row. |
| `remove` | `Future<void> remove(String tenant)` | *(override)* Deletes the tenant's row. |

### TomTenantKekStatus

What a check found (enum): `notEnabled`, `available`, `revoked`,
`unreachable`.

### TomTenantKekUnavailable

A tenant key-encryption key found unusable, reported to the listeners of
`TomTenantKeyEncryption.onUnavailable` (immutable).

#### Constructors

```dart
const TomTenantKekUnavailable({required String tenant, required TomTenantKekStatus status, required String reason, required bool duringRenewal, required DateTime at})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tenant` | `String` | The tenant (final). |
| `status` | `TomTenantKekStatus` | `revoked` or `unreachable` (final). |
| `reason` | `String` | What the key service answered (final). |
| `duringRenewal` | `bool` | Whether a background renewal found it; the cached key still serves until its time ends (final). |
| `at` | `DateTime` | When (final). |

### TomTenantKekCheck

What `TomTenantKeyEncryption.check` answers (immutable).

#### Constructors

```dart
const TomTenantKekCheck({required String tenant, required TomTenantKekStatus status, TomTenantKekReference? reference, String? reason, TomTenantKekReference? standsInFor, DateTime? temporarySince})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tenant` | `String` | The tenant (final). |
| `status` | `TomTenantKekStatus` | What was found (final). |
| `reference` | `TomTenantKekReference?` | The key's reference, when the tenant holds one (final). |
| `reason` | `String?` | Why it is not available (final). |
| `standsInFor` | `TomTenantKekReference?` | While the emergency key stands in: the tenant's own key (final). |
| `temporarySince` | `DateTime?` | Since when the emergency key stands in (final). |
| `isTemporary` | `bool` | Whether the emergency key stands in (getter). |
| `ok` | `bool` | Whether the tenant's keys can be used (getter). |

### TomTenantKekReturn

What `TomTenantKeyEncryption.tryReturn` did (enum): `notTemporary` (no
emergency key stands in), `ownKeyFailing` (the own key failed; the stability
period starts again at its next answer), `waiting` (it answers, not yet for the
stability period), `returned` (the data key is wrapped by it again and the
emergency key deleted).

### TomTenantKeyEncryption

The tenants' own key-encryption keys ("bring your own key"). A tenant's data key
(AES-256) is wrapped by its key — built from the reference by the factory its
provider package registered, reaching the key service with the installation's
workload identity — and its private keys are sealed under the data key. The
unwrapped data key is cached for `cacheTime` and renewed in the background for a
tenant in use; once it cannot be unwrapped and the time has ended, the tenant's
keys are refused and the listeners are told.

#### Constructors

```dart
TomTenantKeyEncryption({required TomTenantKekStore store, TomTenantKekMaterialStore? materials, Duration cacheTime = const Duration(minutes: 15), Duration renewBefore = const Duration(minutes: 2), Duration renewalInterval = const Duration(seconds: 30), Future<TomKeyEncryptionKey> Function(TomTenantKekReference reference)? keyFor, DateTime Function()? clock})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `store` | `TomTenantKekStore` | Where the records are (final). |
| `materials` | `TomTenantKekMaterialStore?` | Where credentials and emergency keys are kept, or `null`: neither can be used (final). |
| `cacheTime` | `Duration` | How long an unwrapped data key is used (final). |
| `renewBefore` | `Duration` | How much of `cacheTime` may be left when a background renewal starts (final). |
| `renewalInterval` | `Duration` | How often `startRenewal` runs `renewDue` (final). |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static TomTenantKeyEncryption? get current` | The installed key encryption, or `null`. |
| `install` | `static void install(TomTenantKeyEncryption encryption)` | Installs it as `current`. |
| `reset` | `static void reset()` | Stops its renewal and forgets it. Test support. |
| `sealedPrefix` | `static const String sealedPrefix = 'tkek:v1:'` | The prefix of a sealed value. |
| `rewrapJobName` | `static const String rewrapJobName = 'authentication.tenant_kek_rewrap'` | The re-wrap job's default name. |
| `returnJobName` | `static const String returnJobName = 'authentication.tenant_kek_return'` | The default name of the job returning from emergency keys. |
| `temporaryKind` | `static const String temporaryKind = 'tom-temporary'` | The kind of the reference naming the emergency key; no package registers it. |
| `isSealed` | `static bool isSealed(String value)` | Whether `value` was sealed under a tenant's data key. |
| `classify` | `static TomTenantKekStatus classify(Object error)` | `unreachable` for a network failure or a status of 500 or more in the error's chain, else `revoked`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `onUnavailable` | `void Function() onUnavailable(void Function(TomTenantKekUnavailable report) listener)` | Calls `listener` for every key found revoked or unreachable; answers its removal. |
| `isEnabled` | `Future<bool> isEnabled(String tenant)` | Whether the tenant holds a key-encryption key. |
| `enable` | `Future<void> enable(String tenant, TomTenantKekReference reference, {TomProtectedValue? credential, String? setBy})` | A new data key, wrapped by the key and unwrapped again to prove it; recorded. `credential` (a kind that takes one) is kept in `materials` once the data key is wrapped; `tenant_kek.credential_not_accepted`, `.no_material_store`. |
| `disable` | `Future<void> disable(String tenant)` | Removes the record and the tenant's key material. |
| `seal` | `Future<String> seal(String tenant, String keyId, String plaintext)` | AES-256-GCM under the tenant's data key, the tenant, data key and `keyId` bound. |
| `open` | `Future<String> open(String tenant, String keyId, String sealed)` | The plaintext, with the cached data key or one unwrapped now; `tenant_kek.revoked` / `.unreachable` (reported), `.unreadable`, `.not_enabled`. |
| `check` | `Future<TomTenantKekCheck> check(String tenant)` | Asks the key service now. |
| `rewrap` | `Future<void> rewrap(String tenant, {TomTenantKekReference? to, TomProtectedValue? credential, String? setBy})` | Wraps the data key again by the same key (its current version) or by `to` (with `credential` for an HSM key); while the emergency key stands in, by `to` or the own key, and the emergency key is deleted. A credential kept before is deleted when the new key takes none. |
| `setTemporaryKey` | `Future<String> setTemporaryKey(String tenant, {TomProtectedValue? key, String? setBy})` | Lets an emergency key (`key`, 32 bytes, or one generated) stand in: kept in `materials`, wrapping a new data key (the same one when it replaces an emergency key); answers its fingerprint. `tenant_kek.not_enabled`, `.own_key_available`, `.no_material_store`. |
| `tryReturn` | `Future<TomTenantKekReturn> tryReturn(String tenant, {required Duration stability})` | Tries the own key while an emergency key stands in, records the try, and goes back to it once it has answered for `stability`. |
| `returnJob` | `TomJobDefinition returnJob({required TomSchedule schedule, required Duration Function(String tenant) stabilityFor, Future<void> Function(String tenant)? onReturned, String name = returnJobName, Duration timeout = const Duration(minutes: 10)})` | A job planned once per tenant running `tryReturn`; `onReturned` for each tenant that went back. |
| `rewrapJob` | `TomJobDefinition rewrapJob({required TomSchedule schedule, String name = rewrapJobName, Duration timeout = const Duration(minutes: 10)})` | A job planned once per tenant that re-wraps the tenant in context. |
| `renewDue` | `Future<void> renewDue()` | Unwraps again the cached data key of every tenant in use whose time ends within `renewBefore`; a failure keeps the key until its time ends and is reported. |
| `startRenewal` | `void startRenewal()` | Runs `renewDue` every `renewalInterval`. |
| `stopRenewal` | `void stopRenewal()` | Stops it. |
| `forget` | `void forget([String? tenant])` | Forgets the cached data key of `tenant`, or of every tenant. |

### TomTenantKekMaterialKind

What a tenant's key material is (enum), in
`authentication/tenant_kek_material.dart`: `temporaryKey` (the emergency key),
`hsmCredential` (an HSM's credential).

| Member | Signature | Description |
| --- | --- | --- |
| `wireName` | `final String wireName` | The value stored in the `kind` column. |
| `parse` | `static TomTenantKekMaterialKind parse(String wireName)` | The kind stored as `wireName`. |

### TomTenantKekMaterial

One piece of a tenant's key material, in memory only (immutable); `toString`
shows the mask.

#### Constructors

```dart
const TomTenantKekMaterial({required TomTenantKekMaterialKind kind, required TomProtectedValue value, required DateTime setAt, String? setBy})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `kind` | `TomTenantKekMaterialKind` | What it is (final). |
| `value` | `TomProtectedValue` | The secret; the reader disposes it (final). |
| `fingerprint` | `String` | The SHA-256 of `value`, hex (getter). |
| `setBy` | `String?` | Who set it (final). |
| `setAt` | `DateTime` | When (final). |

### TomTenantKekMaterialStore

Where a tenant's key material is kept, at most one of each kind (abstract
interface class).

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `Future<TomTenantKekMaterial?> read(String tenant, TomTenantKekMaterialKind kind)` | The tenant's material of `kind`, or `null`. |
| `write` | `Future<void> write(String tenant, TomTenantKekMaterialKind kind, TomProtectedValue value, {String? setBy})` | Sets it, replacing the one before; `value` stays the caller's. |
| `remove` | `Future<void> remove(String tenant, TomTenantKekMaterialKind kind)` | Deletes it. |

### TomMemoryTenantKekMaterialStore

`TomTenantKekMaterialStore` in memory, for one process and tests; removed values
are wiped.

- **Implements:** `TomTenantKekMaterialStore`

### TomTenantKekMaterialRow

A tenant's key material as stored: a row of `tom_tenant_key_material`, a tenant
table (`@TomTenantTable`, `@TomPrimaryReads`), its `material` an `@TomEncrypted`
column.

#### Constructors

```dart
TomTenantKekMaterialRow({int id = -1, String tenantId = '', String kind = '', String material = '', String fingerprint = '', String? setBy, DateTime? setAt})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate primary key. |
| `tenantId` | `String` | The tenant. |
| `kind` | `String` | `TomTenantKekMaterialKind.wireName`. |
| `material` | `String` | The material, base64, encrypted by the field keyring. |
| `fingerprint` | `String` | Its SHA-256, hex. |
| `setBy` | `String?` | Who set it. |
| `setAt` | `DateTime?` | When. |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `createTableSql` | `static const String createTableSql` | The table's DDL; the reference migration `[7]-create_tom_tenant_key_material.sql` reproduces it. |

### TomTenantKekMaterialRowRepository

The repository for `TomTenantKekMaterialRow`.

- **Extends:** `TomSqlDatasourceRepository<TomTenantKekMaterialRow, int>`

### TomSqlTenantKekMaterialStore

`TomTenantKekMaterialStore` over `tom_tenant_key_material`, read and written in
each tenant's own place.

- **Implements:** `TomTenantKekMaterialStore`

#### Constructors

```dart
TomSqlTenantKekMaterialStore([TomTenantKekMaterialRowRepository? repository])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomTenantKekMaterialRowRepository` | The repository (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `read` | `Future<TomTenantKekMaterial?> read(String tenant, TomTenantKekMaterialKind kind)` | *(override)* Reads and decrypts the tenant's row. |
| `write` | `Future<void> write(String tenant, TomTenantKekMaterialKind kind, TomProtectedValue value, {String? setBy})` | *(override)* Saves it encrypted. |
| `remove` | `Future<void> remove(String tenant, TomTenantKekMaterialKind kind)` | *(override)* Deletes it. |

### TomCompromisedKeys

Where the platform keeps the ids of compromised keys (abstract interface). A
listed key is refused for signing and verifying by `TomTenantKeys`, whichever
tenant holds it. In `authentication/compromised_keys.dart`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `mark` | `Future<void> mark(String keyId, {String reason = '', DateTime? at})` | Lists `keyId`; listing it again keeps the first entry. |
| `isCompromised` | `Future<bool> isCompromised(String keyId)` | Whether `keyId` is listed. |
| `all` | `Future<Set<String>> all()` | The listed key ids. |

### TomMemoryCompromisedKeys

`TomCompromisedKeys` in memory, for one process and tests.

- **Implements:** `TomCompromisedKeys`

### TomSqlCompromisedKeys

`TomCompromisedKeys` over `tom_compromised_key`, a system table every node
reads, never cached: a key marked on one node is refused on every node at its
next use, and no tenant's restore, import or move brings it back.

- **Implements:** `TomCompromisedKeys`

#### Constructors

```dart
TomSqlCompromisedKeys(TomDataSource datasource, {String table = defaultCompromisedKeyTable, bool createSchema = true})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the list lives in — the system one of a tenant pool (final). |
| `table` | `String` | The table (final). |
| `createSchema` | `bool` | Whether to create the table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table if it does not exist, never inside the caller's transaction. |
| `mark` | `Future<void> mark(String keyId, {String reason = '', DateTime? at})` | *(override)* Inserts the row unless listed. |
| `isCompromised` | `Future<bool> isCompromised(String keyId)` | *(override)* Reads the row. |
| `all` | `Future<Set<String>> all()` | *(override)* Reads every row. |

### TomCompromisedKeyRow

One row of the compromised-key table, as the SQL store reads it — a reflected
row class (`@tomReflector`, `@TomDbTable` with placeholder names).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The compromised key's id (`key_id`). |
| `reason` | `String` | Why it was listed (`reason`). |
| `compromisedAt` | `String` | When, as the stored `DATETIME(6)` text (`compromised_at`). |

### TomJwksService

The `GET /.well-known/jwks.json` endpoint (RFC 7517, at the path OpenID Connect
discovery points to). `@tomReflector @tomService`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `jwks` | `Future<Response> jwks()` | `@TomPublicAccess`, `GET /.well-known/jwks.json`, `logRequests: false`. The JSON Web Key Set as `application/jwk-set+json`, cacheable for five minutes; `404` under HS256. Public by design: the set holds public keys only. |

### TomJwksServer

The default `TomJwksService` (`@tomReflector @tomComponent`), mounted by the
endpoints pipeline like every component endpoint. Answers from
`TomJwtSigning.current`.

- **Implements:** `TomJwksService`

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `cacheFor` | `static const Duration cacheFor = Duration(minutes: 5)` | How long a verifier may cache the set, sent as `cache-control: public, max-age=300`. Short enough that a key added for a rotation is seen well before the old key stops verifying. |
| `responseFor` | `static Response responseFor(TomJwtSigning signing)` | The response publishing `signing`'s keys: `200` with the set, or `404` naming the algorithm when it publishes none. |
| `keySetResponse` | `static Response keySetResponse(Map<String, Object?> set)` | `set` as `application/jwk-set+json`, cacheable for `cacheFor`; the tenant key sets are answered with it too. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `jwks` | `Future<Response> jwks()` | *(override)* `responseFor(TomJwtSigning.current)`. |

### TomTenantTokenSigning

How one tenant signs, as `TomTenantIssuers.signingFor` answers it. In
`authentication/tenant_issuers.dart`.

#### Constructors

```dart
const TomTenantTokenSigning({required String tenant, required String issuer, required String? audience, required TomJwtConfiguration configuration})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `tenant` | `String` | The tenant whose tokens these are (final). |
| `issuer` | `String` | The `iss` its tokens carry (final). |
| `audience` | `String?` | The `aud` its tokens carry, or `null` for none (final). |
| `configuration` | `TomJwtConfiguration` | The tenant's active key, with the deployment's payload-encryption pair; a `TomServerJwtToken`'s `signingConfiguration` (final). |

### TomTenantIssuers

Token issuers per tenant over the tenants' own keys (`TomTenantKeys`). A
tenant's principal is issued tokens under the tenant's issuer and audience,
signed with its active key; a token whose `iss` is a tenant's issuer is
verified against that tenant's keys only and must name the tenant in its
`tenant` claim; each tenant's key set is published at
`/t/<segment>/.well-known/jwks.json`. Keys are read from the store and kept
for `refreshAfter`; a token naming a key the cache lacks reads the store again,
so a rotation is used everywhere without a restart. The compromised list is
asked on every use. In `authentication/tenant_issuers.dart`.

#### Constructors

```dart
TomTenantIssuers({required TomTenantKeys keys, required String? Function(String tenant) issuerOf, required String? Function(String issuer) tenantOfIssuer, required String? Function(String segment) tenantOfSegment, String? Function(String tenant)? audienceOf, Duration refreshAfter = const Duration(minutes: 1), Duration missRetryAfter = const Duration(seconds: 5), bool fallbackToDeployment = true})
factory TomTenantIssuers.template({required TomTenantKeys keys, required String issuerTemplate, String? audienceTemplate, Map<String, String> segments = const {}, Duration refreshAfter = const Duration(minutes: 1), Duration missRetryAfter = const Duration(seconds: 5), bool fallbackToDeployment = true})
```

`template` makes the issuer from `issuerTemplate` with `{tenant}` standing for
the tenant's path segment (`segments` maps a tenant id to its slug; a tenant it
does not list is its own segment) and the audience from `audienceTemplate`; an
issuer template without `{tenant}` is an `ArgumentError`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keys` | `TomTenantKeys` | The tenants' key store (final). |
| `refreshAfter` | `Duration` | How long a tenant's keys are used before they are read again (final). |
| `missRetryAfter` | `Duration` | How soon a token naming a key the cache lacks reads the store again (final). |
| `fallbackToDeployment` | `bool` | Whether a tenant without an active key is issued the deployment's tokens rather than refused (final). |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `placeholder` | `static const String placeholder = '{tenant}'` | What stands for the tenant's segment in a template. |
| `current` | `static TomTenantIssuers? get current` | The installed issuers, or `null`: every token is the deployment's. |
| `install` | `static void install(TomTenantIssuers issuers)` | Installs `issuers` as `current`. |
| `reset` | `static void reset()` | Forgets the installed issuers. Test support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `issuerFor` | `String? issuerFor(String tenant)` | The issuer `tenant`'s tokens carry, or `null` when it uses the deployment's. |
| `audienceFor` | `String? audienceFor(String tenant)` | The audience `tenant`'s tokens carry, or `null`. |
| `tenantOf` | `String? tenantOf(String issuer)` | The tenant whose issuer `issuer` is, or `null`. |
| `tenantOfSegment` | `String? tenantOfSegment(String segment)` | The tenant of the installed tenancy a JWKS path segment names, or `null`. |
| `signingFor` | `Future<TomTenantTokenSigning?> signingFor(String tenant)` | How `tenant` signs, or `null` when it is issued the deployment's tokens; `tenant_keys.no_active_key` without `fallbackToDeployment`, `tenant_keys.compromised` for a listed active key. |
| `prepare` | `Future<void> prepare(String token)` | Reads the keys of `token`'s tenant when stale or lacking its key, and drops a compromised key, so the synchronous `verifyBearerToken` can verify it. The authentication middleware calls it. |
| `cachedKey` | `TomJwtKey? cachedKey(String tenant, String keyId)` | The tenant's key `keyId` as last read, or `null`. |
| `jwksFor` | `Future<Map<String, Object?>> jwksFor(String tenant)` | The tenant's key set: next, active and in-window retired keys, none compromised. |
| `invalidate` | `void invalidate([String? tenant])` | Forgets the keys read for `tenant`, or for every tenant. |

### TomSessionSigningKey

A signing key made for one session alone. In
`authentication/tenant_issuers.dart`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `session` | `String` | The session it belongs to (final). |
| `key` | `TomJwtSigningKey` | The key; its public half verifies (final). |
| `expiresAt` | `DateTime` | When it stops verifying (final). |
| `keyId` | `String` | The id its tokens carry (getter). |
| `configuration` | `TomJwtConfiguration` | The configuration a `TomServerJwtToken` signs with, with the deployment's payload-encryption pair (getter). |

### TomSessionSigningKeys

The session-only signing keys of this process: a key signs its session's
tokens and `verifyBearerToken` verifies them under the issuer and audience of
the deployment or tenant whose tokens they are, but no JSON Web Key Set
publishes it. Process memory: the session is served by the node that made its
key.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static final TomSessionSigningKeys current` | The process's keys. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `create` | `TomSessionSigningKey create(String session, {TomJwtAlgorithm algorithm = TomJwtAlgorithm.eddsa, Duration lifetime = const Duration(minutes: 15)})` | Makes a key for `session`; a key the session held before ends. |
| `keyFor` | `TomJwtKey? keyFor(String keyId)` | The public half of the live session key `keyId`, or `null`. |
| `end` | `void end(String session)` | Ends `session`'s key: its tokens verify no more. |
| `clear` | `void clear()` | Ends every key. Test support. |

### TomTenantJwksService

The `GET /t/<segment>/.well-known/jwks.json` endpoint (`@tomReflector
@tomService`, `@TomPublicAccess`): the key set of the tenant whose path segment
`<segment>` is, as `TomTenantPathResolver` with its default prefix `t` reads
it. `404` for a segment naming no tenant, a tenant without an issuer of its
own, and without installed `TomTenantIssuers`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `jwks` | `Future<Response> jwks(String segment)` | The tenant's set as `application/jwk-set+json`, cacheable for five minutes. |

### TomTenantJwksServer

The default `TomTenantJwksService` (`@tomReflector @tomComponent`). Answers
from `TomTenantIssuers.current`.

- **Implements:** `TomTenantJwksService`

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `responseFor` | `static Future<Response> responseFor(TomTenantIssuers? issuers, String segment)` | The response publishing the keys of the tenant `segment` names, or `404`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `jwks` | `Future<Response> jwks(String segment)` | *(override)* `responseFor(TomTenantIssuers.current, segment)`. |

### TomSamlKeyPair

One SAML key of a tenant. In `authentication/saml_tenant_keys.dart`.

#### Constructors

```dart
const TomSamlKeyPair({required TomTenantKeyInfo info, required pc.RSAPrivateKey privateKey, required pc.RSAPublicKey publicKey, required String certificate})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `info` | `TomTenantKeyInfo` | The key as the tenant key store describes it (final). |
| `privateKey` | `pc.RSAPrivateKey` | What it signs and decrypts with (final). |
| `publicKey` | `pc.RSAPublicKey` | What a peer verifies and encrypts with (final). |
| `certificate` | `String` | Its self-signed certificate, base64 DER, as metadata publishes it (final). |

### TomSamlTenantKeys

A tenant's SAML keys in its tenant key store: the identity-provider signing key
(`saml-signing`), which signs what the tenant issues and is published in its
identity-provider metadata, and the service-provider key (`saml-sp`), which
signs its authentication requests and decrypts the assertions encrypted to it.
RSA keys, published as self-signed certificates derived from the key. The
roll-over: the next key is published beside the active one; after
`rotateTenantKey` the retired one stays published and usable until its window
ends or `withdrawRetiredKeys` withdraws it. Works on the tenant in context.

#### Constructors

```dart
TomSamlTenantKeys(TomTenantKeys keys, {Duration certificateValidity = const Duration(days: 3650)})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keys` | `TomTenantKeys` | The tenant key store (final). |
| `certificateValidity` | `Duration` | How long a published certificate is valid, from its key's creation (final). |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static TomSamlTenantKeys? get current` | The installed keys, or `null`: SAML uses the configured keys only. |
| `install` | `static void install(TomSamlTenantKeys keys)` | Installs `keys` as `current`. |
| `reset` | `static void reset()` | Forgets the installed keys. Test support. |
| `keyDescriptor` | `static String keyDescriptor(String use, String certificate)` | A metadata `KeyDescriptor` of `use` publishing `certificate`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `generateKey` | `Future<TomTenantKeyInfo> generateKey(TomTenantKeyPurpose purpose, {bool activate = false})` | Generates the next (or active) RS256 key of a SAML purpose. |
| `identityProviderKeys` | `Future<List<TomSamlKeyPair>> identityProviderKeys()` | Every published identity-provider signing key. |
| `serviceProviderKeys` | `Future<List<TomSamlKeyPair>> serviceProviderKeys()` | Every published service-provider key. |
| `identityProviderKey` | `Future<TomSamlKeyPair?> identityProviderKey()` | The active identity-provider signing key, or `null`. |
| `serviceProviderKey` | `Future<TomSamlKeyPair?> serviceProviderKey()` | The active service-provider key, or `null`. |
| `signAsIdentityProvider` | `Future<void> signAsIdentityProvider(XmlElement target)` | Signs `target` in place with the active identity-provider key, its certificate in `KeyInfo`; `tenant_keys.no_active_key` without one. |

### TomSelfSignedCertificate

A self-signed X.509 v3 certificate for an RSA key pair, signed SHA-256 with RSA
(abstract final class). Deterministic: the same inputs give the same bytes. In
`authentication/self_signed_certificate.dart`.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `build` | `static String build({required pc.RSAPrivateKey privateKey, required pc.RSAPublicKey publicKey, required String commonName, required DateTime notBefore, required DateTime notAfter, required BigInt serial, List<String> dnsNames = const [], List<String> ipAddresses = const []})` | The certificate, base64 DER. `dnsNames` and `ipAddresses` (IPv4), when given, become a subjectAltName extension — what a TLS client checks the host against (`TomDevelopmentTls` names `localhost` and `127.0.0.1`); without them the certificate has no extensions, as SAML metadata publishes it. |
| `pem` | `static String pem(String certificate)` | A base64 DER certificate as PEM. |

### TomXmlEncryption

XML Encryption of SAML assertions (abstract final class). Key transport
`rsa-oaep-mgf1p` or XML Encryption 1.1 `rsa-oaep` (digest SHA-1, SHA-256 or
SHA-512; MGF1 SHA-1, SHA-256 or SHA-512); content AES-128/256 in GCM or CBC
mode; `rsa-1_5` refused. In `authentication/xml_encryption.dart`.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `namespace` · `namespaceVersion11` | `static const String` | The XML Encryption and XML Encryption 1.1 namespaces. |
| `rsaOaepMgf1p` · `rsaOaep` | `static const String` | The key-transport algorithms. |
| `mgf1Sha1` · `mgf1Sha256` · `mgf1Sha512` | `static const String` | The MGF1 algorithms. |
| `sha1` | `static const String` | SHA-1, as XML Signature names it. |
| `aes128Cbc` · `aes256Cbc` · `aes128Gcm` · `aes256Gcm` | `static const String` | The content algorithms. |
| `elementType` | `static const String` | The `EncryptedData` type of an encrypted element. |
| `decryptAssertion` | `static XmlElement decryptAssertion(XmlElement encryptedAssertion, List<pc.RSAPrivateKey> keys)` | The assertion an `EncryptedAssertion` holds, decrypted with the first key that opens it, as the root of a document of its own. |
| `encryptAssertion` | `static XmlElement encryptAssertion(XmlElement assertion, pc.RSAPublicKey recipient)` | `assertion` encrypted to `recipient`: AES-256-GCM, RSA-OAEP (SHA-1, MGF1-SHA-1). |

| Key | Raised when |
| --- | --- |
| `saml.encryption.malformed` | No `EncryptedData` or `EncryptedKey`, a cipher value that is not base64, or a plaintext that is no SAML assertion. |
| `saml.encryption.unsupported_algorithm` | An algorithm outside the profile. |
| `saml.encryption.undecryptable` | No key opens the content key, or the content fails its integrity check. |

### TomSamlIdentityProvider

The SAML 2.0 identity provider as a protocol feature (`extends
TomProtocolFeature`), off until installed with `TomProtocolFeatures.install`.
Each tenant's issuer is its entity id; its endpoints are under
`<issuer>/saml/`. Mounts `GET /t/<segment>/saml/metadata`: the signed metadata,
`404` for an unknown segment or a switched-off tenant, `503` for a tenant
without an active signing key. In `authentication/saml_identity_provider.dart`.

#### Constructors

```dart
TomSamlIdentityProvider({
  TomOidcIssuerResolver issuers = const TomTenantOidcIssuerResolver(),
  TomSamlServiceProviderRegistry? serviceProviders,
  TomSamlIdentityProviderSwitch? protocolSwitch,
  TomSamlIdentityProviderSettings settings = const TomStaticSamlIdentityProviderSettings(),
  TomSamlIdentityProviderKeys keys = const TomTenantSamlIdentityProviderKeys(),
  TomSamlAuditSink audit = const TomAuditTrailSamlAuditSink(),
  TomSamlRateLimitClasses rateLimitClasses = const TomDefaultSamlRateLimitClasses(),
  TomSamlUserAuthentication? userAuthentication,
  TomSamlClaimsProvider claims = const TomMapSamlClaimsProvider({}),
  TomSamlParticipants? participants,
  Duration metadataValidity = const Duration(days: 7),
  TomSamlErrorPages errorPages = const TomPlainTextSamlErrorPages(),
  TomSamlNameIdSecrets? nameIdSecrets,
  TomProtocolStateStore? protocolState,
  Duration clockSkew = const Duration(seconds: 60),
  Duration requestLifetime = const Duration(minutes: 5),
  TomSessions? sessions,
  Duration logoutLifetime = const Duration(minutes: 10),
})
```

#### Static Properties

| Property | Value |
| --- | --- |
| `featureName` | `saml-identity-provider` |
| `paths` | `metadata` → `saml/metadata`, `sso` → `saml/sso`, `slo` → `saml/slo`, `start` → `saml/start`, `logout` → `saml/logout`: the endpoints under an issuer. |
| `metadataContentType` | `application/samlmetadata+xml` |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `issuers` | `TomOidcIssuerResolver` | Which issuer a request names — the authorization server's. |
| `serviceProviders` | `TomSamlServiceProviderRegistry` | The registered service providers; an empty memory registry by default. |
| `protocolSwitch` | `TomSamlIdentityProviderSwitch` | Whether a tenant's identity provider answers at all; on for all by default. |
| `settings` | `TomSamlIdentityProviderSettings` | Signed requests and the assertion lifetime per tenant. |
| `keys` | `TomSamlIdentityProviderKeys` | The tenants' signing keys; the tenant key store by default. |
| `audit` | `TomSamlAuditSink` | Where the SAML events go; the audit trail by default. |
| `rateLimitClasses` | `TomSamlRateLimitClasses` | The rate-limit class of each endpoint. |
| `userAuthentication` | `TomSamlUserAuthentication?` | Signs the user in for a sign-on. |
| `claims` | `TomSamlClaimsProvider` | The claims an assertion's attributes are mapped from. |
| `participants` | `TomSamlParticipants` | The sign-ons each session holds; a memory one by default. |
| `metadataValidity` | `Duration` | How long published metadata is valid (`validUntil`). |
| `errorPages` | `TomSamlErrorPages` | The pages a refused sign-on is answered with. |
| `nameIdSecrets` | `TomSamlNameIdSecrets?` | The secrets persistent NameIDs are derived under; `null` refuses the persistent format. |
| `protocolState` | `TomProtocolStateStore` | Where answered request ids are kept, each accepted once; memory by default. |
| `clockSkew` | `Duration` | The clock skew allowed (sixty seconds). |
| `requestLifetime` | `Duration` | How long after its `IssueInstant` a request is answered (five minutes). |
| `sessions` | `TomSessions?` | The sessions single logout ends: the given ones, else `TomSessions.current`. |
| `logoutLifetime` | `Duration` | How long single logout waits for each provider's answer (ten minutes). |
| `name` | `String` | `featureName`. |
| `openApiPaths` | `Map<String, Map<String, Object?>>` | The metadata, single sign-on, IdP-initiated, single logout and sign-out routes as OpenAPI path items. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `mountRoutes` | `void mountRoutes(Router router)` | Mounts the metadata route, `GET` and `POST <issuer>/saml/sso` and `GET <issuer>/saml/start/<provider>` (`TomSamlSingleSignOn`), `GET` and `POST <issuer>/saml/slo` and `GET <issuer>/saml/logout` (`TomSamlSingleLogout`). |
| `logout` | `Future<Response> logout(TomOidcIssuer issuer, String sessionId, {required String returnUrl})` | IdP-initiated single logout of a session, then to `returnUrl`; runs in the issuer's tenant. |
| `metadataResponse` | `Future<Response> metadataResponse(String segment)` | The metadata of the issuer `segment` names, as `application/samlmetadata+xml`. |
| `metadata` | `Future<XmlDocument?> metadata(TomOidcIssuer issuer)` | The issuer's metadata signed with its active key, or `null` without one. |
| `atIssuer` | `Future<Response> atIssuer(String segment, String operation, Future<Response> Function(TomOidcIssuer issuer) handler)` | One request at the issuer `segment` names: rate limit, `404` for no issuer or a switched-off tenant, the handler in the tenant's context. |
| `rateLimited` | `Future<Response?> rateLimited(String operation)` | The `429` refusal of the installed rate limits, or `null`. |

### TomSamlIdentityProviderMetadata

The identity-provider metadata of one issuer before its signature (abstract
final class).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `nameIdFormats` | `static final List<String> nameIdFormats` | The URIs of every `TomSamlNameIdFormat`. |
| `build` | `static XmlDocument build({required String entityId, required String singleSignOnUrl, required String singleLogoutUrl, required List<String> certificates, required bool wantAuthnRequestsSigned, required DateTime validUntil})` | An `EntityDescriptor` with a fresh `ID` and `validUntil`, one `IDPSSODescriptor`: a signing `KeyDescriptor` per certificate, `SingleLogoutService` and `SingleSignOnService` for the Redirect and the POST binding, the NameID formats, in schema order. |

### TomSamlNameIdFormat

The NameID formats the identity provider issues (enum): `persistent` (the
default, pairwise per provider), `transient`, `emailAddress`, `unspecified`
(from the provider's `nameIdAttribute`).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `uri` | `String` | The format's URI. |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomSamlNameIdFormat? parse(String uri)` | The format `uri` names, or `null`. |

### TomSamlEndpoint

One endpoint of a service provider: a binding at a location, with the index of
an assertion consumer service.

#### Constructors

```dart
const TomSamlEndpoint({required String binding, required String location, int? index, bool isDefault = false})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `binding` | `String` | The binding's URI. |
| `location` | `String` | Where it is. |
| `index` | `int?` | The `index` of an assertion consumer service. |
| `isDefault` | `bool` | Whether it is the default assertion consumer service. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | `TomSamlEndpoint(binding location)`. |

### TomSamlServiceProvider

A service provider registered with a tenant's identity provider — a client of
an application (BQ-511 (c)).

#### Constructors

```dart
const TomSamlServiceProvider({
  required String id,
  required String entityId,
  required String applicationId,
  required List<TomSamlEndpoint> assertionConsumerServices,
  List<String> signingCertificates = const [],
  List<String> encryptionCertificates = const [],
  TomSamlEndpoint? singleLogoutService,
  TomSamlNameIdFormat nameIdFormat = TomSamlNameIdFormat.persistent,
  String? nameIdAttribute,
  Map<String, String> attributeMapping = const {},
  bool wantAssertionsSigned = true,
  bool wantAssertionsEncrypted = false,
  bool requireSignedRequests = false,
  bool idpInitiated = false,
  bool active = true,
  bool wantResponsesSigned = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The registration's id, unique per tenant; a label without user input. |
| `entityId` | `String` | The provider's entity id. |
| `applicationId` | `String` | The application it is a client of. |
| `assertionConsumerServices` | `List<TomSamlEndpoint>` | Where an assertion may be posted. |
| `signingCertificates` | `List<String>` | What its signed requests verify against. |
| `encryptionCertificates` | `List<String>` | What its assertions are encrypted to. |
| `singleLogoutService` | `TomSamlEndpoint?` | Its single logout service. |
| `nameIdFormat` | `TomSamlNameIdFormat` | The NameID format its assertions carry. |
| `nameIdAttribute` | `String?` | With `unspecified`: the attribute whose value is the NameID. |
| `attributeMapping` | `Map<String, String>` | Claim name to SAML attribute name; only what it names is sent. |
| `wantAssertionsSigned` | `bool` | Whether its assertions are signed. |
| `wantAssertionsEncrypted` | `bool` | Whether its assertions are encrypted. |
| `requireSignedRequests` | `bool` | Whether its requests must be signed. |
| `idpInitiated` | `bool` | Whether an IdP-initiated sign-on may reach it (BQ-509 (a)). |
| `active` | `bool` | Whether it is active. |
| `wantResponsesSigned` | `bool` | Whether the `Response` is signed too; it always is when its assertion is not. |
| `signingKeys` | `List<pc.PublicKey>` | The keys of `signingCertificates`. |
| `defaultAssertionConsumerService` | `TomSamlEndpoint?` | The marked one, else the first POST-binding one, else the first. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `assertionConsumerService` | `TomSamlEndpoint? assertionConsumerService({String? location, int? index})` | The registered service `location` (and `index`) names, or `null`. |
| `toString` | `String toString()` | `TomSamlServiceProvider(id, entityId)`. |

### TomSamlServiceProviderRegistry

The service providers registered with each tenant's identity provider
(abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `byEntityId` | `Future<TomSamlServiceProvider?> byEntityId(TomOidcIssuer issuer, String entityId)` | The provider with `entityId`, or `null`. |
| `byId` | `Future<TomSamlServiceProvider?> byId(TomOidcIssuer issuer, String id)` | The provider registered under `id`, or `null`. |
| `providers` | `Future<List<TomSamlServiceProvider>> providers(TomOidcIssuer issuer)` | Every provider of the issuer. |
| `applicationEnabled` | `Future<bool> applicationEnabled(TomOidcIssuer issuer, String applicationId)` | Whether the application is enabled; a provider of a disabled one is refused. |

### TomMemorySamlServiceProviderRegistry

The reference registry: providers in memory, per tenant.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `void register(TomSamlServiceProvider provider, {String? tenant})` | Registers `provider`, replacing one of the same id. |
| `remove` | `void remove(String id, {String? tenant})` | Removes the provider `id`. |
| `disableApplication` | `void disableApplication(String applicationId, {String? tenant})` | Disables an application: its providers are refused. |
| `enableApplication` | `void enableApplication(String applicationId, {String? tenant})` | Enables it again. |
| `applicationEnabled` | `Future<bool> applicationEnabled(TomOidcIssuer issuer, String applicationId)` | As the interface. |
| `byEntityId` | `Future<TomSamlServiceProvider?> byEntityId(TomOidcIssuer issuer, String entityId)` | As the interface. |
| `byId` | `Future<TomSamlServiceProvider?> byId(TomOidcIssuer issuer, String id)` | As the interface. |
| `providers` | `Future<List<TomSamlServiceProvider>> providers(TomOidcIssuer issuer)` | As the interface. |

### TomSamlIdentityProviderSwitch

Whether a tenant's SAML identity provider answers at all; off, every endpoint
of the tenant answers `404` (abstract interface class). The emergency switch
turns it off (BQ-524 (a)).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isEnabled` | `Future<bool> isEnabled(TomOidcIssuer issuer)` | Whether the issuer's identity provider is on. |

### TomStaticSamlIdentityProviderSwitch

The reference switch: on for every tenant unless disabled.

#### Constructors

```dart
TomStaticSamlIdentityProviderSwitch({bool enabled = true, Set<String> disabledTenants = const {}})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `enabled` | `bool` | Off for every tenant when `false` — the emergency switch. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `disable` | `void disable(String tenant)` | Turns the tenant's identity provider off. |
| `enable` | `void enable(String tenant)` | Turns it on again. |
| `isEnabled` | `Future<bool> isEnabled(TomOidcIssuer issuer)` | As the interface. |

### TomSamlIdentityProviderSettings

A tenant's settings of its identity provider (abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `requireSignedRequests` | `Future<bool> requireSignedRequests(TomOidcIssuer issuer)` | Whether every request must be signed (`saml.requireSignedRequests`); the metadata's `WantAuthnRequestsSigned`. |
| `assertionLifetime` | `Future<Duration> assertionLifetime(TomOidcIssuer issuer)` | How long an assertion is valid (`saml.assertionLifetime`). |

### TomStaticSamlIdentityProviderSettings

The reference settings: the same for every tenant unless named.

#### Constructors

```dart
const TomStaticSamlIdentityProviderSettings({bool signedRequests = false, Duration lifetime = const Duration(minutes: 5), Map<String, bool> signedRequestsPerTenant = const {}})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `signedRequests` | `bool` | Whether requests must be signed. |
| `lifetime` | `Duration` | The assertion lifetime. |
| `signedRequestsPerTenant` | `Map<String, bool>` | Tenants whose setting differs. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `requireSignedRequests` | `Future<bool> requireSignedRequests(TomOidcIssuer issuer)` | As the interface. |
| `assertionLifetime` | `Future<Duration> assertionLifetime(TomOidcIssuer issuer)` | As the interface. |

### TomSamlSigningCredential

One signing key of a tenant's identity provider as its metadata publishes it.

#### Constructors

```dart
const TomSamlSigningCredential({required String keyId, required pc.PrivateKey privateKey, required String certificate, required bool isActive})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key's id. |
| `privateKey` | `pc.PrivateKey` | What signs: RSA, or EC on P-256. |
| `certificate` | `String` | The certificate the metadata lists, base64 DER. |
| `isActive` | `bool` | Whether it signs now. |

### TomSamlIdentityProviderKeys

The signing keys of each tenant's identity provider (abstract interface
class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `published` | `Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer)` | Every key the metadata publishes — next, active, retired within its window; never a compromised one. |

### TomTenantSamlIdentityProviderKeys

The reference keys: the tenant's identity-provider keys in its tenant key store
(`TomSamlTenantKeys`, the given one or `current`), read in the tenant's
context.

#### Constructors

```dart
const TomTenantSamlIdentityProviderKeys([TomSamlTenantKeys? keys])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keys` | `TomSamlTenantKeys?` | The tenant keys; `null` reads `TomSamlTenantKeys.current`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `published` | `Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer)` | As the interface; empty while no tenant keys are installed. |

### TomStaticSamlIdentityProviderKeys

Fixed keys per tenant, for tests and samples.

#### Constructors

```dart
TomStaticSamlIdentityProviderKeys(Map<String?, List<TomSamlSigningCredential>> keys)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keys` | `Map<String?, List<TomSamlSigningCredential>>` | The keys per tenant, changed freely. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `published` | `Future<List<TomSamlSigningCredential>> published(TomOidcIssuer issuer)` | As the interface. |

### TomSamlEvent

One SAML event: `saml.signOn`, `saml.signOnRefused`, `saml.logout`,
`saml.logoutRefused`, `saml.metadata`.

#### Constructors

```dart
TomSamlEvent({required String name, required String issuer, String? serviceProvider, String? subject, TomAuditOutcome outcome = TomAuditOutcome.succeeded, String? reason, String? detail, DateTime? at})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | What happened. |
| `issuer` | `String` | The issuer. |
| `serviceProvider` | `String?` | The provider's entity id. |
| `subject` | `String?` | The user. |
| `outcome` | `TomAuditOutcome` | Succeeded, failed or denied. |
| `reason` | `String?` | The key a refusal was raised with. |
| `detail` | `String?` | A short detail, never a secret or a message. |
| `at` | `DateTime` | When. |

### TomSamlAuditSink

Where the identity provider's events go (abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomSamlEvent event)` | Records `event`. |

### TomAuditTrailSamlAuditSink

The reference sink: each event an entry of the audit trail (action `execute`,
target the event's name, target key the service provider).

#### Constructors

```dart
const TomAuditTrailSamlAuditSink()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomSamlEvent event)` | Records it through `TomAuditTrail.recordAction`. |

### TomMemorySamlAuditSink

A sink keeping the events in memory, for tests.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `events` | `List<TomSamlEvent>` | The events recorded, oldest first. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomSamlEvent event)` | Adds `event`. |

### TomSamlOperations

The operation names the identity provider's endpoints count as (abstract final
class).

#### Static Properties

| Property | Value |
| --- | --- |
| `metadata` | `samlMetadata` |
| `singleSignOn` | `samlSingleSignOn` |
| `singleLogout` | `samlSingleLogout` |
| `all` | The three. |

### TomSamlRateLimitClasses

The rate-limit class each endpoint counts in (abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `classOf` | `String? classOf(String operation)` | The class, or `null` for none. |

### TomDefaultSamlRateLimitClasses

The reference classes: single sign-on and single logout in `authentication`,
the metadata in none.

#### Constructors

```dart
const TomDefaultSamlRateLimitClasses({String authenticationClass = 'authentication'})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `authenticationClass` | `String` | The class of the sign-in side. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `classOf` | `String? classOf(String operation)` | As the interface. |
| `operations` | `List<TomRateLimitOperation> operations()` | The operations in their classes, for `TomRateLimitOperations.register`. |

### TomSamlAuthenticationRequest

What a sign-on asks of the user's sign-in.

#### Constructors

```dart
const TomSamlAuthenticationRequest({required TomOidcIssuer issuer, required TomSamlServiceProvider serviceProvider, required Request request, bool forceAuthn = false, bool isPassive = false, List<String> requestedContexts = const []})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `issuer` | `TomOidcIssuer` | The issuer asked. |
| `serviceProvider` | `TomSamlServiceProvider` | The provider signed on to. |
| `request` | `Request` | The browser's request. |
| `forceAuthn` | `bool` | An existing session does not count. |
| `isPassive` | `bool` | No interaction allowed. |
| `requestedContexts` | `List<String>` | The authentication context classes asked for. |

### TomSamlUserAuthentication

Signs the user in for a sign-on and says whether they may reach the provider's
application (abstract interface class); the outcomes are
`TomOidcInteraction`'s.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomOidcInteraction> authenticate(TomSamlAuthenticationRequest request)` | The user, or what must happen first. |
| `mayAccess` | `Future<bool> mayAccess(TomOidcIssuer issuer, TomSamlServiceProvider serviceProvider, TomOidcAuthenticatedUser user)` | Whether the user has access to the provider's application. |
| `currentSession` | `Future<String?> currentSession(TomOidcIssuer issuer, Request request)` | The session the request's browser is signed in with, or `null` — what the sign-out page's single logout ends. |

### TomFixedSamlUserAuthentication

The reference that signs everyone in as one user, for tests and samples.

#### Constructors

```dart
const TomFixedSamlUserAuthentication(TomOidcAuthenticatedUser user, {Set<String>? applications})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `user` | `TomOidcAuthenticatedUser` | The user. |
| `applications` | `Set<String>?` | The applications the user may reach, or `null` for all. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomOidcInteraction> authenticate(TomSamlAuthenticationRequest request)` | Signed in as `user`. |
| `mayAccess` | `Future<bool> mayAccess(TomOidcIssuer issuer, TomSamlServiceProvider serviceProvider, TomOidcAuthenticatedUser user)` | Whether the provider's application is in `applications`. |
| `currentSession` | `Future<String?> currentSession(TomOidcIssuer issuer, Request request)` | `user`'s session. |

### TomSamlSignIn

The application's sign-in for a sign-on, as `TomCallbackSamlUserAuthentication`
calls it. In `authentication/saml_identity_provider_hooks.dart`.

```dart
typedef TomSamlSignIn =
    Future<TomOidcInteraction> Function(TomSamlAuthenticationRequest request);
```

### TomSamlAccessCheck

The application's access check for a sign-on, as
`TomCallbackSamlUserAuthentication` calls it. In
`authentication/saml_identity_provider_hooks.dart`.

```dart
typedef TomSamlAccessCheck =
    Future<bool> Function(
      TomOidcIssuer issuer,
      TomSamlServiceProvider serviceProvider,
      TomOidcAuthenticatedUser user,
    );
```

### TomCallbackSamlUserAuthentication

The reference answering through the application's own sign-in and access
check.

#### Constructors

```dart
const TomCallbackSamlUserAuthentication({required TomSamlSignIn signIn, required TomSamlAccessCheck access, TomSamlCurrentSession? session})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `signIn` | `TomSamlSignIn` | The application's sign-in. |
| `access` | `TomSamlAccessCheck` | The application's access check. |
| `session` | `TomSamlCurrentSession?` | The application's session lookup; `null`: no browser is signed in. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomOidcInteraction> authenticate(TomSamlAuthenticationRequest request)` | `signIn`. |
| `mayAccess` | `Future<bool> mayAccess(TomOidcIssuer issuer, TomSamlServiceProvider serviceProvider, TomOidcAuthenticatedUser user)` | `access`. |
| `currentSession` | `Future<String?> currentSession(TomOidcIssuer issuer, Request request)` | `session`, or `null`. |

### TomSamlSubjectClaims

What an assertion says of its user: the verified e-mail and the claims the
attribute mapping picks from.

#### Constructors

```dart
const TomSamlSubjectClaims({String? email, Map<String, Object?> claims = const {}})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `email` | `String?` | The verified e-mail address. |
| `claims` | `Map<String, Object?>` | Claim name to value (a string or a list). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `attributesFor` | `Map<String, List<String>> attributesFor(TomSamlServiceProvider serviceProvider)` | The SAML attributes the provider's mapping names, each with its values; nothing else. |

### TomSamlClaimsProvider

The claims of a signed-in user an assertion is built from (abstract interface
class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claimsFor` | `Future<TomSamlSubjectClaims> claimsFor(TomOidcIssuer issuer, TomSamlServiceProvider serviceProvider, TomOidcAuthenticatedUser user)` | The user's claims for the provider. |

### TomMapSamlClaimsProvider

The reference claims provider: each subject's claims from a map.

#### Constructors

```dart
const TomMapSamlClaimsProvider(Map<String, TomSamlSubjectClaims> subjects)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `subjects` | `Map<String, TomSamlSubjectClaims>` | Subject to claims. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `claimsFor` | `Future<TomSamlSubjectClaims> claimsFor(TomOidcIssuer issuer, TomSamlServiceProvider serviceProvider, TomOidcAuthenticatedUser user)` | The subject's claims, or none. |

### TomSamlParticipant

One sign-on to a service provider within a session — what single logout sends
its `LogoutRequest` about.

#### Constructors

```dart
const TomSamlParticipant({required String sessionId, required String serviceProvider, required String nameId, required TomSamlNameIdFormat nameIdFormat, required String sessionIndex, required String subject})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `sessionId` | `String` | The user's session. |
| `serviceProvider` | `String` | The provider's registration id. |
| `nameId` | `String` | The NameID its assertion carried. |
| `nameIdFormat` | `TomSamlNameIdFormat` | Its format. |
| `sessionIndex` | `String` | The `SessionIndex` its assertion carried. |
| `subject` | `String` | The user. |

### TomSamlParticipants

The sign-ons each session holds, per tenant (abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomOidcIssuer issuer, TomSamlParticipant participant)` | Records a sign-on, replacing the provider's earlier one in the session. |
| `ofSession` | `Future<List<TomSamlParticipant>> ofSession(TomOidcIssuer issuer, String sessionId)` | The sign-ons of a session. |
| `byNameId` | `Future<List<TomSamlParticipant>> byNameId(TomOidcIssuer issuer, String serviceProvider, String nameId)` | The sign-ons to a provider with a NameID, in every session — what its `LogoutRequest` names. |
| `remove` | `Future<void> remove(TomOidcIssuer issuer, String sessionId, {String? serviceProvider})` | Forgets one provider's sign-on, or every one. |

### TomMemorySamlParticipants

The reference sign-ons, in one process's memory.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomOidcIssuer issuer, TomSamlParticipant participant)` | As the interface. |
| `ofSession` | `Future<List<TomSamlParticipant>> ofSession(TomOidcIssuer issuer, String sessionId)` | As the interface. |
| `byNameId` | `Future<List<TomSamlParticipant>> byNameId(TomOidcIssuer issuer, String serviceProvider, String nameId)` | As the interface. |
| `remove` | `Future<void> remove(TomOidcIssuer issuer, String sessionId, {String? serviceProvider})` | As the interface. |

### TomSamlSingleSignOn

The identity provider's single sign-on service (SAML Profiles 2.0, section
4.1): SP-initiated over the HTTP-Redirect and the HTTP-POST binding,
IdP-initiated, answered by the HTTP-POST binding. In
`authentication/saml_single_sign_on.dart`.

#### Constructors

```dart
const TomSamlSingleSignOn(TomSamlIdentityProvider identityProvider)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `identityProvider` | `TomSamlIdentityProvider` | The identity provider it serves. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `handle` | `Future<Response> handle(Request request, String segment)` | `GET` (Redirect) or `POST` (POST binding) `/t/<segment>/saml/sso`: the request checked, the user signed in, the response posted — or the error page, or a status response. |
| `start` | `Future<Response> start(Request request, String segment, String providerId)` | `GET /t/<segment>/saml/start/<provider>`: an unsolicited response, where the provider's `idpInitiated` is on. |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `postForm` | `static Response postForm(String destination, String xml, {String? relayState, String parameter = 'SAMLResponse'})` | The HTTP-POST binding's page: the form posting `xml` (and `RelayState`) to `destination`, submitted by the one script its content security policy admits; never cached, framed or referred. |
| `readForm` | `static Future<Map<String, String>> readForm(Request request)` | A form-urlencoded body, each parameter once; `saml.request.malformed` otherwise. |

### TomSamlSignOnResponse

The `Response` documents of a sign-on before their signatures (abstract final
class).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `basicNameFormat` | `static const String basicNameFormat` | `urn:oasis:names:tc:SAML:2.0:attrname-format:basic`. |
| `uriNameFormat` | `static const String uriNameFormat` | `urn:oasis:names:tc:SAML:2.0:attrname-format:uri`, for a name holding `:`. |
| `build` | `static XmlDocument build({required String issuer, required String serviceProvider, required String destination, required String? inResponseTo, required String nameId, required TomSamlNameIdFormat nameIdFormat, required DateTime authnInstant, required String authnContextClass, required String sessionIndex, required Map<String, List<String>> attributes, required DateTime now, required Duration lifetime})` | A `Response` with exactly one `Assertion`: fresh ids, `InResponseTo` where given, the NameID, a bearer confirmation and `Conditions` for `lifetime` to the audience, an `AuthnStatement`, the attributes. |
| `buildStatus` | `static XmlDocument buildStatus({required String issuer, required String destination, required String? inResponseTo, required String status, String? secondStatus, required DateTime now})` | A `Response` carrying only a status. |

### TomSamlStatus

The SAML 2.0 status codes (abstract final class).

#### Static Properties

| Property | Value |
| --- | --- |
| `success` | `urn:oasis:names:tc:SAML:2.0:status:Success` |
| `requester` | `urn:oasis:names:tc:SAML:2.0:status:Requester` |
| `responder` | `urn:oasis:names:tc:SAML:2.0:status:Responder` |
| `authnFailed` | `urn:oasis:names:tc:SAML:2.0:status:AuthnFailed` |
| `requestDenied` | `urn:oasis:names:tc:SAML:2.0:status:RequestDenied` |
| `noPassive` | `urn:oasis:names:tc:SAML:2.0:status:NoPassive` |
| `invalidNameIdPolicy` | `urn:oasis:names:tc:SAML:2.0:status:InvalidNameIDPolicy` |

### TomSamlStatusRefusal

A sign-on refused with a SAML status (`extends TomSamlException`): a
`Response` carrying the status is posted instead of an assertion.

#### Constructors

```dart
TomSamlStatusRefusal(String key, String status, String? secondStatus, String message)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `status` | `String` | The top-level status code. |
| `secondStatus` | `String?` | The second-level status code. |

| Key | Raised when |
| --- | --- |
| `saml.sso.no_passive` | `IsPassive`, and the user must interact (`NoPassive`). |
| `saml.sso.authn_failed` | The sign-in was refused (`AuthnFailed`). |
| `saml.sso.access_denied` | The user has no access to the provider's application (`RequestDenied`). |
| `saml.sso.name_id_policy` | A `NameIDPolicy` format the provider is not registered for (`InvalidNameIDPolicy`). |
| `saml.sso.name_id_unavailable` | The user has no value for the provider's NameID (`InvalidNameIDPolicy`). |

### TomSamlAuthnContext

The authentication context classes the identity provider names (abstract
final class).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `passwordProtectedTransport` | `static const String passwordProtectedTransport` | A password over a protected transport. |
| `multiFactor` | `static const String multiFactor` | `https://refeds.org/profile/mfa`. |
| `unspecified` | `static const String unspecified` | Unspecified. |
| `secondFactors` | `static const Set<String> secondFactors` | The `amr` values that are a second factor. |
| `classOf` | `static String classOf(TomOidcAuthenticatedUser user)` | The `acr`, else multi-factor, else a protected password, else unspecified. |

### TomSamlNameIds

The NameIDs the identity provider issues (abstract final class).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `persistent` | `static String persistent(List<int> secret, String subject, String entityId)` | HMAC-SHA256 of subject and entity id under `secret`, base64url without padding. |
| `transient` | `static String transient()` | A fresh transient NameID. |
| `randomId` | `static String randomId()` | An `xs:ID`: `_` and 32 hexadecimal digits. |

### TomSamlSignOnRefusal

A sign-on refused with the error page.

#### Constructors

```dart
const TomSamlSignOnRefusal({required String key, required String message, TomOidcIssuer? issuer, String? serviceProvider})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `key` | `String` | The refusal's key. |
| `message` | `String` | What the page may show: the client message of the refusal. |
| `issuer` | `TomOidcIssuer?` | The issuer asked. |
| `serviceProvider` | `String?` | The provider's entity id, when known. |

### TomSamlErrorPages

The pages a refused sign-on is answered with, never a message to the provider
(abstract interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `refused` | `Future<Response> refused(TomSamlSignOnRefusal refusal)` | The page of `refusal`. |

### TomPlainTextSamlErrorPages

The reference pages: a plain-text `400` naming the key, never cached.

#### Constructors

```dart
const TomPlainTextSamlErrorPages()
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `refused` | `Future<Response> refused(TomSamlSignOnRefusal refusal)` | The page. |

### TomSamlNameIdSecrets

The secret a tenant's persistent NameIDs are derived under (abstract
interface class).

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `secretFor` | `Future<List<int>> secretFor(TomOidcIssuer issuer)` | The issuer's secret, at least 32 bytes. |

### TomDerivedSamlNameIdSecrets

The reference secrets: each tenant's HMAC-SHA256 of the tenant id under one
installation secret of at least 32 bytes.

#### Constructors

```dart
TomDerivedSamlNameIdSecrets(List<int> secret)
```

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `secretFor` | `Future<List<int>> secretFor(TomOidcIssuer issuer)` | The tenant's secret. |

### TomSamlSingleLogout

The identity provider's single logout service (SAML Profiles 2.0, section
4.4): front-channel, SP- and IdP-initiated, over the HTTP-Redirect and the
HTTP-POST binding. In `authentication/saml_single_logout.dart`.

#### Constructors

```dart
const TomSamlSingleLogout(TomSamlIdentityProvider identityProvider)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `identityProvider` | `TomSamlIdentityProvider` | The identity provider it serves. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `handle` | `Future<Response> handle(Request request, String segment)` | `GET` or `POST /t/<segment>/saml/slo`: a provider's `LogoutRequest` (the chain starts), or its `LogoutResponse` (the chain goes on). |
| `signOut` | `Future<Response> signOut(Request request, String segment)` | `GET /t/<segment>/saml/logout?return=<url>`: single logout of the browser's session, then the return URL (under the issuer's origin). |
| `logout` | `Future<Response> logout(TomOidcIssuer issuer, String sessionId, {required String returnUrl})` | IdP-initiated single logout of a session, in the tenant in context. |

| Key | Raised when |
| --- | --- |
| `saml.slo.missing_issuer` · `saml.slo.unknown_provider` | No `Issuer`, or no registered provider. |
| `saml.slo.no_endpoint` | The provider has no single logout service to answer at. |
| `saml.slo.wrong_destination` · `saml.slo.stale` · `saml.slo.missing_id` | Addressed elsewhere, issued outside the lifetime and skew or past `NotOnOrAfter`, no `ID`. |
| `saml.slo.replayed` | A `LogoutRequest` seen before, or a `LogoutResponse` no chain awaits. |
| `saml.slo.unexpected_response` | A `LogoutResponse` from another provider than the chain awaits. |
| `saml.slo.unknown_session` | An unsigned `LogoutRequest` naming no recorded sign-on. |
| `saml.slo.bad_return` | A return URL outside the issuer's origin. |
| `saml.slo.no_signing_key` | No active signing key. |

### TomSamlLogoutMessages

The `LogoutRequest` and `LogoutResponse` documents of single logout, before
their signatures (abstract final class).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `request` | `static XmlDocument request({required String id, required String issuer, required String destination, required String serviceProvider, required TomSamlParticipant participant, required DateTime now, required Duration lifetime})` | A `LogoutRequest` about a recorded sign-on: its NameID and SessionIndex, valid for `lifetime`. |
| `response` | `static XmlDocument response({required String issuer, required String destination, required String inResponseTo, required bool partial, required DateTime now})` | A `LogoutResponse`: `Success`, with `PartialLogout` under it when `partial`. |

### TomSamlCurrentSession

The application's lookup of the session a request's browser is signed in
with, as `TomCallbackSamlUserAuthentication` calls it. In
`authentication/saml_identity_provider_hooks.dart`.

```dart
typedef TomSamlCurrentSession =
    Future<String?> Function(TomOidcIssuer issuer, Request request);
```

### TomJweException

A JWE that cannot be made or opened: `jwe.unsupported_key`, `jwe.malformed`,
`jwe.unsupported_algorithm`, `jwe.undecryptable`. In `authentication/jwe.dart`.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomJweException(String key, String defaultUserMessage, {Object? rootException})
```

### TomJwe

JSON Web Encryption, compact serialization, `RSA-OAEP-256` key transport and
`A256GCM` content encryption (abstract final class). A token minted for an
application with an encryption key is a signed JWT nested in a JWE (`cty: JWT`).

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `algorithm` | `static const String algorithm = 'RSA-OAEP-256'` | The key-management algorithm. |
| `encryption` | `static const String encryption = 'A256GCM'` | The content-encryption algorithm. |
| `encrypt` | `static String encrypt(String plaintext, pc.RSAPublicKey recipient, {String? keyId, String? contentType})` | `plaintext` encrypted to `recipient`; `kid` and `cty` in the header. `jwe.unsupported_key` below 2048 bits. |
| `decrypt` | `static String decrypt(String compact, pc.RSAPrivateKey privateKey)` | The plaintext; `jwe.malformed`, `jwe.unsupported_algorithm`, `jwe.undecryptable`. |
| `publicKeyOfJwk` | `static pc.RSAPublicKey publicKeyOfJwk(Map<String, Object?> jwk)` | The RSA public key of a JWK; `jwe.unsupported_key` for another. |

### TomApplicationEncryptionKey

An application's registered encryption key. In
`authentication/application_encryption_keys.dart`.

#### Constructors

```dart
TomApplicationEncryptionKey(String application, Map<String, Object?> publicJwk)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `application` | `String` | The application, as a login names it (final). |
| `publicJwk` | `Map<String, Object?>` | The public key as a JWK, unmodifiable (final). |
| `publicKey` | `pc.RSAPublicKey` | The key, ready to encrypt to (final). |
| `keyId` | `String` | The RFC 7638 thumbprint; the JWE's `kid` (final). |

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `thumbprintOf` | `static String thumbprintOf(Map<String, Object?> jwk)` | The RFC 7638 thumbprint of an RSA JWK. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `encryptToken` | `String encryptToken(String token)` | `token` encrypted to this key, a JWE whose `cty` is `JWT`. |

### TomApplicationEncryptionKeys

Where the applications' encryption keys are kept (abstract interface class). An
application with a key has its authorization token encrypted to it when it is
minted; one without receives it as it is.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static TomApplicationEncryptionKeys? get current` | The installed store, or `null`: no token is encrypted. |
| `install` | `static void install(TomApplicationEncryptionKeys keys)` | Installs `keys` as `current`. |
| `reset` | `static void reset()` | Forgets the installed store. Test support. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `Future<TomApplicationEncryptionKey> register(String application, Map<String, Object?> publicJwk)` | Registers the key, replacing one the application had; `jwe.unsupported_key`. |
| `keyFor` | `Future<TomApplicationEncryptionKey?> keyFor(String application)` | The application's key, or `null`. |
| `remove` | `Future<void> remove(String application)` | Removes the application's key. |

### TomMemoryApplicationEncryptionKeys

`TomApplicationEncryptionKeys` in memory, for one process and tests.

- **Implements:** `TomApplicationEncryptionKeys`

### TomSqlApplicationEncryptionKeys

`TomApplicationEncryptionKeys` over `tom_application_encryption_key`, a system
table every node reads, never cached.

- **Implements:** `TomApplicationEncryptionKeys`

#### Constructors

```dart
TomSqlApplicationEncryptionKeys(TomDataSource datasource, {String table = defaultApplicationEncryptionKeyTable, bool createSchema = true})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source the keys live in — the system one of a tenant pool (final). |
| `table` | `String` | The table (final). |
| `createSchema` | `bool` | Whether to create the table on first use (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table if it does not exist, never inside the caller's transaction. |
| `register` | `Future<TomApplicationEncryptionKey> register(String application, Map<String, Object?> publicJwk)` | *(override)* Replaces the application's row in one transaction. |
| `keyFor` | `Future<TomApplicationEncryptionKey?> keyFor(String application)` | *(override)* Reads the row. |
| `remove` | `Future<void> remove(String application)` | *(override)* Deletes the row. |

### TomApplicationEncryptionKeyRow

One row of the application-key table, as the SQL store reads it (reflected).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `application` | `String` | The application. |
| `keyId` | `String` | The key's thumbprint. |
| `publicJwk` | `String` | The public key as a JWK, JSON. |
| `registeredAt` | `String` | When it was registered, as the stored `DATETIME(6)` text. |

### TomServerIdentity

The server's identity key, with the statements of the keys it replaced. In
`authentication/server_identity.dart`. The algorithm is the kernel's
`TomServerIdentityAlgorithm` (`TomServerIdentityAlgorithms.installed`, set by
`tom_core_pqc`'s `TomPqcServerIdentity.install()`); the labels a
`TomServerIdentityFormat`.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `current` | `static TomServerIdentity? current` | The installed identity; `/server-identity` answers `404` without one. |
| `configurationKey` | `static const String configurationKey = 'serverIdentity'` | The configuration key of `configure`. |
| `defaultFileName` | `static const String defaultFileName = 'server-identity.json'` | The key file's usual name. |
| `changesKept` | `static const int changesKept = 8` | Key-change statements kept and presented. |
| `defaultOneTimeKeyLifetime` | `static const Duration defaultOneTimeKeyLifetime` | Five minutes. |
| `oneTimeKeysHeld` | `static const int oneTimeKeysHeld = 1024` | At most this many one-time keys are held; the oldest goes first. |
| `generate` | `static Future<TomServerIdentity> generate({TomServerIdentityAlgorithm? algorithm, TomServerIdentityFormat format, Duration oneTimeKeyLifetime})` | A new key kept nowhere. |
| `fromSecretKey` | `static Future<TomServerIdentity> fromSecretKey(Uint8List secretKey, {TomServerIdentityAlgorithm? algorithm, TomServerIdentityFormat format, DateTime? created, Duration oneTimeKeyLifetime})` | A supplied key. |
| `loadOrCreate` | `static Future<TomServerIdentity> loadOrCreate(File file, {TomServerIdentityAlgorithm? algorithm, TomKeyEncryptionKey? keyEncryptionKey, TomServerIdentityFormat format, File? previous, Duration oneTimeKeyLifetime})` | The key in `file`, made (mode 0600) when there is none; wrapped by `keyEncryptionKey` when given (a clear file is rewritten wrapped); `previous` signs a new key when the file moves. An unreadable file is never replaced. The Tom Secrets Manager's service key files read as they are. |
| `configure` | `static Future<TomServerIdentity> configure(Object? settings)` | Installs `current` from the `serverIdentity` map: `file` or `secretKey`, `keyEncryptionKey`, `format`, `oneTimeKeySeconds`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `algorithm` | `TomServerIdentityAlgorithm` | The key's algorithm. |
| `format` | `TomServerIdentityFormat` | The labels. |
| `created` | `DateTime` | When the key was made. |
| `changes` | `List<TomServerIdentityChange>` | The statements of earlier keys, oldest first. |
| `file` | `File?` | The key file, or null. |
| `keyEncryptionKey` | `TomKeyEncryptionKey?` | What wraps the secret in the file. |
| `oneTimeKeyLifetime` | `Duration` | How long a one-time key is held. |
| `serverStart` | `int` | When this process started serving the key (ms since the epoch). |
| `publicKey` | `Uint8List` | The public key. |
| `fingerprint` | `String` | SHA-256, hex. |
| `words` | `String` | The eight words. |
| `oneTimeKeysHeldNow` | `int` | One-time keys held now. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `sign` | `Future<Uint8List> sign(Uint8List message, Uint8List context)` | A signature with the key. |
| `present` | `Future<Map<String, Object?>> present({required List<int> clientNonce, bool oneTimeKey = false, List<int>? serverNonce})` | The proof: `publicKey`, `serverNonce`, `serverStart`, `signature`, `changes`, and on request `oneTimeKey` / `oneTimeKeyId`. |
| `openSealed` | `Future<Uint8List> openSealed(Map<String, Object?> sealed)` | A value sealed to a one-time key of `present`, opened once; `server_identity.sealed_refused` otherwise. |
| `rotate` | `Future<TomServerIdentity> rotate()` | A new key signed by this one; the file is rewritten and `current` follows. |
| `deriveKey` | `Uint8List deriveKey(String label, {String salt = 'tom-server-identity-derive-v1'})` | A 32-byte HKDF-SHA-256 key of the secret for `label`. |
| `dispose` | `void dispose()` | Wipes the secret and the one-time keys. |

### TomServerIdentityKeyException

The server's identity key could not be made, read, kept or used (extends
`TomServerException`).

| Member | Signature | Description |
| --- | --- | --- |
| `noAlgorithmKey` | `static const String` | `server_identity.no_algorithm` |
| `unreadableKey` | `static const String` | `server_identity.unreadable` |
| `wrappedKey` | `static const String` | `server_identity.wrapped` |
| `configInvalidKey` | `static const String` | `server_identity.config.invalid` |
| `sealedRefusedKey` | `static const String` | `server_identity.sealed_refused` |
| `notPrivateKey` | `static const String` | `server_identity.not_private` |

### TomServerIdentityService

The `/server-identity` endpoints (`@tomReflector @tomService`), public. In
`authentication/server_identity_endpoints.dart`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `describe` | `Future<Response> describe()` | `GET /server-identity`: the key, algorithm, fingerprint, words, created, changes. |
| `prove` | `Future<Response> prove(Request request)` | `POST /server-identity` with `{nonce, oneTimeKey?}`: `TomServerIdentity.present`; `400` for a nonce that is not 32 bytes. |

### TomServerIdentityServer

The default `TomServerIdentityService` (`@tomReflector @tomComponent`), answering
from `TomServerIdentity.current`; `404` without one.

- **Implements:** `TomServerIdentityService`

### TomScimSchemas

The SCIM schema and message identifiers the service uses. `abstract final`,
constants only. In `authentication/scim_resource.dart`.

#### Static Properties

| Property | Value | Description |
| --- | --- | --- |
| `user` | `urn:ietf:params:scim:schemas:core:2.0:User` | The core User schema. |
| `group` | `urn:ietf:params:scim:schemas:core:2.0:Group` | The core Group schema. |
| `enterpriseUser` | `urn:ietf:params:scim:schemas:extension:enterprise:2.0:User` | The enterprise User extension. |
| `listResponse` | `urn:ietf:params:scim:api:messages:2.0:ListResponse` | A list response. |
| `patchOp` | `urn:ietf:params:scim:api:messages:2.0:PatchOp` | A PATCH request. |
| `error` | `urn:ietf:params:scim:api:messages:2.0:Error` | An error response. |
| `serviceProviderConfig` | `urn:ietf:params:scim:schemas:core:2.0:ServiceProviderConfig` | The service provider configuration. |
| `resourceType` | `urn:ietf:params:scim:schemas:core:2.0:ResourceType` | A resource type description. |
| `schema` | `urn:ietf:params:scim:schemas:core:2.0:Schema` | A schema description. |

### TomScimResourceType

The two resource types the service provisions.

| Value | Meaning |
| --- | --- |
| `user` | A user account — `User`, at `/Users`, named by `userName`. |
| `group` | A group of users — `Group`, at `/Groups`, named by `displayName`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `resourceName` | `String` | The resource type's name — `meta.resourceType`. |
| `endpoint` | `String` | The path segment under the SCIM base — `Users` or `Groups`. |
| `schema` | `String` | The core schema URN. |
| `nameAttribute` | `String` | The attribute that names a resource uniquely within its type, compared case-insensitively: `userName` for a user, `displayName` for a group. |

### TomScimException

A SCIM request that cannot be served, carrying the HTTP status and the SCIM
error type (RFC 7644, section 3.12) it is answered with. `clientThrow` is
`true`: the message describes the caller's own request, and the identity
provider shows it to the administrator who configured it.

- **Extends:** `TomServerException`

#### Constructors

```dart
TomScimException(
  String key,
  String defaultUserMessage, {
  required int status,
  String? scimType,
  Map<String, Object?>? parameters,
})
```

| Key | Status | `scimType` |
| --- | --- | --- |
| `scim.not_found` | 404 | — |
| `scim.uniqueness` | 409 | `uniqueness` |
| `scim.invalid_filter` | 400 | `invalidFilter` |
| `scim.invalid_path` | 400 | `invalidPath` |
| `scim.invalid_value` | 400 | `invalidValue` |
| `scim.invalid_syntax` | 400 | `invalidSyntax` |
| `scim.no_target` | 400 | `noTarget` |
| `scim.mutability` | 400 | `mutability` |
| `scim.unauthorized` | 401 | — |
| `scim.not_enabled` | 404 | — |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `status` | `int` | The HTTP status the request is answered with. |
| `scimType` | `String?` | The SCIM error type, or `null` for none. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toJson` | `Map<String, Object?> toJson()` | The SCIM error body: `schemas` (`TomScimSchemas.error`), `status` as a string, `scimType` when set, and `detail` — the client message. |

### TomScimResource

One stored resource: its id, the document, and its lifecycle instants. The
document is the JSON the identity provider sent minus the attributes the
service owns — `id`, `meta`, and a user's `groups`, which are derived from the
groups — so every attribute an identity provider maps survives a round trip.

#### Constructors

```dart
const TomScimResource({
  required String id,
  required TomScimResourceType type,
  required Map<String, Object?> document,
  required DateTime created,
  required DateTime lastModified,
  required int version,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The service provider's id for the resource — stable, never reused. |
| `type` | `TomScimResourceType` | Whether this is a user or a group. |
| `document` | `Map<String, Object?>` | The attributes the client manages, as JSON; never `id`, `meta`, or a user's `groups`. |
| `created` | `DateTime` | When the resource was created. |
| `lastModified` | `DateTime` | When it last changed. |
| `version` | `int` | Increments with every change; published as `meta.version`. |
| `name` | `String` | *(getter)* The resource's name attribute — `userName` or `displayName`. |
| `nameKey` | `String` | *(getter)* `name` as uniqueness compares it — lower-cased. |
| `externalId` | `String?` | *(getter)* The `externalId` the identity provider assigned, or `null`. |
| `active` | `bool` | *(getter)* Whether a user is active. A user with no `active` attribute is active; a group always is. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `attribute` | `Object? attribute(String name)` | The top-level attribute `name`, looked up case-insensitively, as SCIM attribute names are. |
| `toString` | `String toString()` | *(override)* `TomScimResource(<type> <id> <name>)`. |

### TomScimStore

Where provisioned resources are kept. Uniqueness of the name attribute is the
service's to check, through `findByName`, before it writes; a store may enforce
it as well.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `create` | `Future<TomScimResource> create(TomScimResourceType type, Map<String, Object?> document)` | Stores `document` as a new resource of `type` and answers it with its assigned id. |
| `read` | `Future<TomScimResource?> read(TomScimResourceType type, String id)` | The resource `id` of `type`, or `null`. |
| `findByName` | `Future<TomScimResource?> findByName(TomScimResourceType type, String name)` | The resource of `type` whose name attribute equals `name` case-insensitively, or `null`. |
| `list` | `Future<List<TomScimResource>> list(TomScimResourceType type)` | Every resource of `type`, in id order. |
| `replace` | `Future<TomScimResource?> replace(TomScimResourceType type, String id, Map<String, Object?> document)` | Replaces the document of resource `id` and answers the result, or `null` when there is no such resource. |
| `delete` | `Future<bool> delete(TomScimResourceType type, String id)` | Deletes resource `id`; answers whether it existed. |

### TomMemoryScimStore

A `TomScimStore` in one process's memory — for a single node, a test, or a
deployment that mirrors the resources into its own user table through the
service's `revoke` hook. Ids are a counter starting at `1`; everything is lost
on restart.

- **Implements:** `TomScimStore`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `create` | `Future<TomScimResource> create(TomScimResourceType type, Map<String, Object?> document)` | *(override)* |
| `read` | `Future<TomScimResource?> read(TomScimResourceType type, String id)` | *(override)* |
| `findByName` | `Future<TomScimResource?> findByName(TomScimResourceType type, String name)` | *(override)* |
| `list` | `Future<List<TomScimResource>> list(TomScimResourceType type)` | *(override)* |
| `replace` | `Future<TomScimResource?> replace(TomScimResourceType type, String id, Map<String, Object?> document)` | *(override)* |
| `delete` | `Future<bool> delete(TomScimResourceType type, String id)` | *(override)* |

### TomSqlScimStore

A `TomScimStore` whose resources are rows in a `TomDataSource` — the store for
a deployment with more than one node, or with provisioned users that must
outlive a restart. Every resource is one row of the table `scimResourceTable`
declares. Built over a data source name (`named`), the store is routed per
tenant: every call reaches the table in the data source the tenant in context
resolves to. Every row also names its tenant, and every statement reads and
writes only the rows of the tenant in context — the wall under `shared`
isolation, a second one under `schema` and `database`. The unique
`(tenant, resource_type, name_key)` key arbitrates the one race the store has: two identity-provider requests creating the same user at once
both pass the service's uniqueness check, and only one of them writes.

- **Implements:** `TomScimStore`

#### Constructors

```dart
TomSqlScimStore(
  TomDataSource datasource, {
  String table = defaultScimResourceTable,
  bool createSchema = true,
})

TomSqlScimStore.named(
  String name, {
  String table = defaultScimResourceTable,
  bool createSchema = true,
})
```

`named` resolves the registered data source `name` through tenancy's routing on
every call, and throws a `TomServerException` keyed
`scim.store.unknown_datasource` when none is registered under that name — at
construction, and at a call whose tenant resolves to none.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasourceName` | `String?` | The registered name the store routes, or `null` for a store built over one data source. |
| `datasource` *(getter)* | `TomDataSource` | The data source the table lives in for the tenant in context. |
| `table` | `String` | The SCIM resource table. |
| `createSchema` | `bool` | Whether to create the table on first use; `false` when the schema is owned by the migration module. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates the table in the data source of the tenant in context if it does not exist. Idempotent; called by every operation. |
| `create` | `Future<TomScimResource> create(TomScimResourceType type, Map<String, Object?> document)` | *(override)* One `INSERT … RETURNING`, stamped with the tenant in context. |
| `read` | `Future<TomScimResource?> read(TomScimResourceType type, String id)` | *(override)* `null` for an id that is not a number. |
| `findByName` | `Future<TomScimResource?> findByName(TomScimResourceType type, String name)` | *(override)* By the lower-cased `name_key`. |
| `list` | `Future<List<TomScimResource>> list(TomScimResourceType type)` | *(override)* |
| `replace` | `Future<TomScimResource?> replace(TomScimResourceType type, String id, Map<String, Object?> document)` | *(override)* Increments `version`. |
| `delete` | `Future<bool> delete(TomScimResourceType type, String id)` | *(override)* |
| `deleteAll` | `Future<void> deleteAll()` | Empties the table, every tenant's rows — for provisioning and tests. |

### TomScimResourceRow

One `tom_scim_resource` row, as `TomSqlScimStore` reads it back — reflected,
`@TomDbTable`-mapped, and internal to the store. The instants are `String`
fields because the driver reads a `DATETIME` as a local `DateTime`;
`parseSqlInstant` turns the text back into UTC exactly.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `id` | `int` | `id` | The resource's SCIM id. |
| `resourceType` | `String` | `resource_type` | `User` or `Group`. |
| `nameKey` | `String` | `name_key` | The lower-cased name attribute. |
| `externalId` | `String?` | `external_id` | The identity provider's `externalId`, or `null`. |
| `document` | `String` | `document` | The resource's JSON document. |
| `createdAt` | `String` | `created_at` | When the resource was created, as the stored text. |
| `lastModified` | `String` | `last_modified` | When it last changed, as the stored text. |
| `version` | `int` | `version` | The change counter. |
| `tenant` | `String` | `tenant` | The tenant the resource belongs to, or `''`. |

### TomScimPath

An attribute path: an optional schema URN, an attribute, an optional value
filter and an optional sub-attribute — the PATCH `path` grammar, as in
`emails[type eq "work"].value`. In `authentication/scim_filter.dart`.

#### Constructors

```dart
const TomScimPath(
  String attribute, {
  String? schema,
  TomScimFilter? filter,
  String? subAttribute,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `schema` | `String?` | The schema URN the path was qualified with, or `null`. |
| `attribute` | `String` | The attribute, as written. |
| `filter` | `TomScimFilter?` | The value filter in brackets, or `null`. |
| `subAttribute` | `String?` | The sub-attribute after the attribute (or after the filter), or `null`. |
| `inExtension` | `bool` | *(getter)* Whether this path names an attribute inside an extension schema. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomScimPath parse(String text, TomScimResourceType type)` | Parses `text` for a resource of `type`. Throws `scim.invalid_path`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | *(override)* The path as written. |

### TomScimFilter

A filter expression (RFC 7644, section 3.4.2.2), evaluated against a resource's
JSON representation. Sealed: an expression is a `TomScimAnd`, `TomScimOr`,
`TomScimNot`, `TomScimValuePath` or `TomScimComparison`.

| Part | Supported |
| --- | --- |
| Operators | `eq` `ne` `co` `sw` `ew` `gt` `ge` `lt` `le` `pr` |
| Logic | `and`, `or`, `not ( … )`, parentheses — `and` binds tighter |
| Paths | `attr`, `attr.sub`, a schema-URN prefix, `attr[filter]` |
| Values | strings, numbers, `true`, `false`, `null` |

Attribute names are case-insensitive. String comparison is too, except for the
attributes SCIM defines as case-exact — `id`, `externalId` and the `value` of a
member or group reference.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomScimFilter parse(String text, TomScimResourceType type)` | Parses `text` for a resource of `type`. Throws `scim.invalid_filter`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | Whether `json` — a resource, or one element of a multi-valued attribute inside a value filter — matches. |

### TomScimAnd

`a and b`.

- **Extends:** `TomScimFilter`

#### Constructors

```dart
const TomScimAnd(this.left, this.right)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `left` | `TomScimFilter` | The first operand. |
| `right` | `TomScimFilter` | The second operand. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | *(override)* Both operands match. |

### TomScimOr

`a or b`.

- **Extends:** `TomScimFilter`

#### Constructors

```dart
const TomScimOr(this.left, this.right)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `left` | `TomScimFilter` | The first operand. |
| `right` | `TomScimFilter` | The second operand. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | *(override)* Either operand matches. |

### TomScimNot

`not (a)`.

- **Extends:** `TomScimFilter`

#### Constructors

```dart
const TomScimNot(TomScimFilter operand)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `operand` | `TomScimFilter` | The negated expression. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | *(override)* The operand does not match. |

### TomScimValuePath

`attr[filter]` — some element of the multi-valued `attr` matches.

- **Extends:** `TomScimFilter`

#### Constructors

```dart
const TomScimValuePath(String attribute, TomScimFilter filter)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `attribute` | `String` | The multi-valued attribute. |
| `filter` | `TomScimFilter` | What an element must match. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | *(override)* Some element of `attribute` matches `filter`. |

### TomScimComparison

`attr op value`, or `attr pr`.

- **Extends:** `TomScimFilter`

#### Constructors

```dart
const TomScimComparison(
  String attribute,
  String operator,
  Object? value, {
  bool caseExact = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `attribute` | `String` | The attribute, dotted when it names a sub-attribute. |
| `operator` | `String` | The operator, lower case. |
| `value` | `Object?` | The literal compared with; `null` for `pr`, or the literal `null`. |
| `caseExact` | `bool` | Whether strings compare case-sensitively. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `matches` | `bool matches(Map<String, Object?> json)` | *(override)* Some value at `attribute` compares true; `ne` is true when none equals, `pr` when some value is present and not empty. |

### TomScimService

The SCIM 2.0 service provider (RFC 7643 and RFC 7644) over a `TomScimStore`,
independent of HTTP: users and groups created, read, queried, replaced, patched
and deleted by an identity provider, and the access consequences of each
change. In `authentication/scim_service.dart`.

A change that takes access away calls `revoke` for each affected username:

| Change | Revoked |
| --- | --- |
| a user is deactivated (`active` becomes `false`) | that user |
| a user is deleted | that user |
| a user's `userName` changes | the old name |
| a group's membership changes | every member added or removed |
| a group is renamed or deleted | every member |

Not supported, and said so in `serviceProviderConfig`: bulk operations,
sorting, `/Me`, `.search`, and changing passwords. A PUT, PATCH or DELETE with
a stale `If-Match` is refused `scim.precondition_failed` (412). Over a
`TomScimQueryStore` a query is pushed down to the store, a user's groups come
from `groupsOf`, and account matching from `findMatches`. Every write runs in
a `TomScimContext` and every change reaches `audit`.

#### Constructors

```dart
TomScimService(
  TomScimStore store, {
  Future<void> Function(String username)? revoke,
  TomScimUserDeletion userDeletion = TomScimUserDeletion.delete,
  bool matchExisting = false,
  String origin = 'scim',
  Future<void> Function(TomScimAuditEvent event)? audit,
})
```

`revoke` defaults to `TomCacheInvalidator.revokePrincipal`, `audit` to
`recordInAuditTrail`.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `defaultCount` | `int` | `100` — the page size when a query names none. |
| `maxCount` | `int` | `200` — the largest page served; published as `filter.maxResults`. |
| `recordInAuditTrail` | `Future<void> Function(TomScimAuditEvent)` | The default `audit`: writes the event to `TomAuditTrail` when one is installed (target `scim.User` / `scim.Group`, the id as `targetKey`), attributed to the event's actor. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `userDeletion` | `TomScimUserDeletion` | What a DELETE of a user does: delete, or freeze (`active: false`). |
| `matchExisting` | `bool` | Whether a created user is linked to the one existing account it matches (same `externalId` or primary e-mail); two or more candidates refuse it `scim.match_ambiguous`. Over a query store only. |
| `origin` | `String` | The origin the store records on what SCIM creates, read from `TomScimContext.current`. |
| `audit` | `Future<void> Function(TomScimAuditEvent event)` | Receives every change after it is made. |
| `store` | `TomScimStore` | Where the resources are kept. |
| `revoke` | `Future<void> Function(String username)` | What a deprovisioning change calls for each affected username. |

#### Methods

Every resource method takes `base`, the SCIM base address resources are
published under (`meta.location`, `$ref`).

| Method | Signature | Description |
| --- | --- | --- |
| `create` | `Future<Map<String, Object?>> create(TomScimResourceType type, Object? body, String base)` | Creates a resource of `type` from the request `body`; answers its representation. `scim.uniqueness` for a name in use, `scim.invalid_value` / `scim.invalid_syntax` for a body that is not a resource. |
| `get` | `Future<Map<String, Object?>> get(TomScimResourceType type, String id, String base, {String? attributes, String? excludedAttributes})` | The resource `id` of `type`; throws `scim.not_found`. |
| `list` | `Future<Map<String, Object?>> list(TomScimResourceType type, String base, {String? filter, int? startIndex, int? count, String? attributes, String? excludedAttributes})` | A page of the resources of `type` matching `filter`, as a list response. Over a `TomScimQueryStore` the parsed filter and the page go to `query`; otherwise `userName eq "…"` (or `displayName eq "…"`) is one lookup in the store and other filters are evaluated in memory. |
| `replace` | `Future<Map<String, Object?>> replace(TomScimResourceType type, String id, Object? body, String base, {String? ifMatch})` | Replaces the resource `id` of `type` with the request `body` (PUT); a stale `ifMatch` is `scim.precondition_failed`. |
| `patch` | `Future<Map<String, Object?>> patch(TomScimResourceType type, String id, Object? body, String base, {String? ifMatch})` | Applies the PATCH request `body` — operation names in any case, paths with value filters and sub-attributes, extension attributes, and the member forms Entra ID and Okta send. Applied to a copy and validated whole. |
| `delete` | `Future<void> delete(TomScimResourceType type, String id, {String? ifMatch})` | Deletes the resource `id` of `type`, and a deleted user from every group — or freezes a user under `TomScimUserDeletion.freeze`; throws `scim.not_found`, `scim.precondition_failed`. |
| `serviceProviderConfig` | `Map<String, Object?> serviceProviderConfig(String base)` | The service provider configuration (RFC 7643, section 5). |
| `resourceTypes` | `List<Map<String, Object?>> resourceTypes(String base)` | The resource type descriptions (RFC 7643, section 6). |
| `resourceType` | `Map<String, Object?> resourceType(TomScimResourceType type, String base)` | The description of `type`; `User` names the enterprise extension. |
| `schemas` | `List<Map<String, Object?>> schemas(String base)` | The schema descriptions (RFC 7643, section 7). |

### TomScimProvisioning

The installed SCIM service and the secrets that may call it. Nothing is served
until a deployment installs one; installing claims `pathPrefix` in
`TomEndpointCredentials`, so the framework's bearer middleware leaves the
identity provider's header to the SCIM endpoints. In
`authentication/scim_endpoints.dart`.

#### Constructors

```dart
TomScimProvisioning({
  required TomScimService service,
  List<String> bearerTokens = const [],
  Map<String, List<String>> tenantBearerTokens = const {},
  List<TomScimAuthenticator> authenticators = const [],
  String? baseUrl,
})

factory TomScimProvisioning.fromConfiguration(
  TomScimService service, [
  TomServerConfigResourceProvider? config,
])
```

The constructor holds `bearerTokens` and each tenant's `tenantBearerTokens` as
SHA-256 digests (a `TomScimSecretAuthenticator`), tries `authenticators`
after them, and throws `scim.not_enabled` when nobody is admitted — no secret
and no authenticator. Inside a tenant only that tenant's secrets admit a request; outside
every tenant only `bearerTokens` do. `fromConfiguration` reads
`scim.bearerTokens` (a list, or one string), each tenant's
`scim.tenants.<id>.bearerTokens`, `scim.serviceAccountRole` (a
`TomScimServiceAccountAuthenticator.withRole`) and `scim.baseUrl` from
`config`, or from the server configuration when none is given.

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `configurationKey` | `static const String configurationKey = 'scim'` | The configuration path of the SCIM settings. |
| `pathPrefix` | `static const String pathPrefix = '/scim/v2/'` | The path every SCIM endpoint lives under. |
| `current` | `static TomScimProvisioning? get current` | The installed configuration, or `null` when SCIM is not enabled. |
| `install` | `static void install(TomScimProvisioning provisioning)` | Enables SCIM with `provisioning` and claims `pathPrefix`. |
| `reset` | `static void reset()` | Disables SCIM and releases the claim. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `service` | `TomScimService` | The SCIM service. |
| `baseUrl` | `String?` | The published base address, or `null` for the address the request arrived at. |
| `authenticators` *(getter)* | `List<TomScimAuthenticator>` | Every authenticator, the secrets first. |
| `tenants` *(getter)* | `Set<String>` | The tenants that have secrets of their own. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `requireAuthorized` | `void requireAuthorized(String? header)` | Throws `scim.unauthorized` (401) unless `authorizes(header)`; what `TomScimServer` calls on every request. |
| `authorizes` | `bool authorizes(String? header)` | Whether the `Authorization` header `header` is `Bearer <secret>` with a secret of the tenant in context — outside every tenant, of the deployment — compared against every digest in constant time. |
| `authenticate` | `Future<TomScimActor> authenticate(String? header)` | The actor the first admitting authenticator answers — what `TomScimServer` calls on every request; `scim.unauthorized` (401) when none admits, `scim.forbidden` (403) for a service account without the right. |

### TomIdentityExport

The identity export of a Tom application into Tom UAM's JSON import format
(`tom-uam-identity-import`, version 1): the application's accounts from a
`TomIdentityExportAccounts` hook, tom_core's own rows from a
`TomIdentityExportSource`, one file per tenant. In
`authentication/identity_export.dart`.

#### Constructors

```dart
TomIdentityExport({
  required String application,
  required TomIdentityExportAccounts accounts,
  TomIdentityExportSource? source,
  TomApiKeyStore? apiKeys,
  TomIdentityExportManifest? manifest,
  int pageSize = 500,
  DateTime Function()? clock,
})
```

`source` defaults to a `TomSqlIdentityExportSource`; `clock` to `tomNow`.

#### Properties and Methods

| Member | Signature | Description |
| --- | --- | --- |
| `format` | `static const String format = 'tom-uam-identity-import'` | The format identifier every file carries. |
| `formatVersion` | `static const int formatVersion = 1` | The format version. |
| `application` | `final String application` | The first segment of every source key. |
| `accounts` | `final TomIdentityExportAccounts accounts` | The application's accounts. |
| `source` | `final TomIdentityExportSource source` | tom_core's own rows. |
| `apiKeys` | `final TomApiKeyStore? apiKeys` | The service accounts and API keys to list for recreation. |
| `manifest` | `final TomIdentityExportManifest? manifest` | The manifest role names are checked against. |
| `pageSize` | `final int pageSize` | Accounts asked for per page. |
| `sourceKey` | `String sourceKey(String? tenant, String principalId)` | `<application>/<tenant>/<principal id>` (`default` without a tenant). |
| `build` | `Future<Map<String, Object?>> build({String? tenant})` | The export of a tenant as a JSON object, keys in a stable order, the tenant in context. |
| `render` | `Future<TomIdentityExportResult> render({String? tenant})` | The file's text; two runs differ only in `exportedAt`. |
| `write` | `Future<TomIdentityExportResult> write(String path, {String? tenant, bool dryRun = false})` | Writes the file owner-only; a dry run builds the same text and writes nothing. |
| `writeTenants` | `Future<List<TomIdentityExportResult>> writeTenants(String directory, Iterable<String?> tenants, {bool dryRun = false})` | One `<application>.<tenant>.identity-export.json` per tenant. |

### TomIdentityExportAccounts

**Kind:** `abstract interface class` — the application's hook. In
`authentication/identity_export.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `accounts` | `Future<TomExportedAccountPage> accounts({required String? tenant, required int offset, required int limit})` | A page of the tenant's accounts in a stable order; the tenant is also in context. |

### TomExportedAccount

One account as the hook answers it. In `authentication/identity_export.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `principalId` | `final String principalId` | The id the application keys the user by. |
| `username` | `final String username` | The username. |
| `email` | `final String? email` | The e-mail address. |
| `displayName` | `final String? displayName` | The display name. |
| `status` | `final String status` | `active` by default; `frozen`, `locked` or the application's word. |
| `lastActivity` | `final DateTime? lastActivity` | When the user was last active. |
| `passwordHash` | `final String? passwordHash` | The stored hash, `<salt>$<key>`. |
| `passwordSpec` | `final String? passwordSpec` | The spec stored with it. |
| `roles` | `final List<TomExportedRole> roles` | The account's roles. |
| `organizations` | `final List<String> organizations` | Organization memberships. |
| `groups` | `final List<String> groups` | Groups. |
| `category` | `final String? category` | The user category. |

### TomExportedRole

One role of an account. In `authentication/identity_export.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `role` | `final String role` | The role's name. |
| `organization` | `final String? organization` | The organization it holds in. |
| `application` | `final String? application` | The application; `null` for the exporting one. |

### TomExportedAccountPage

A page of accounts. In `authentication/identity_export.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `accounts` | `final List<TomExportedAccount> accounts` | The page's accounts. |
| `hasMore` | `final bool hasMore` | Whether another page follows. |

### TomIdentityExportSource

**Kind:** `abstract interface class` — tom_core's own rows, for the tenant in
context. In `authentication/identity_export.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `resourceGrants` | `Future<List<TomPrincipalResourceGrant>> resourceGrants()` | `tom_principal_resource_grant`. |
| `delegations` | `Future<List<TomPrincipalDelegation>> delegations()` | `tom_principal_delegation`. |
| `externalIdentities` | `Future<List<TomExternalIdentityLink>> externalIdentities()` | `tom_external_identity`. |
| `twoFactorMechanisms` | `Future<List<({String principalId, String mechanism})>> twoFactorMechanisms()` | `tom_user_two_factor_enrolment`, principal and mechanism only. |
| `preferences` | `Future<List<TomUserPreference>> preferences()` | `tom_user_preference`. |

### TomSqlIdentityExportSource

Reads the tables directly: four through repositories (tenant-routed, row
scopes bypassed), the enrolments with a query selecting only `principal_id`
and `mechanism` of the tenant's rows. In `authentication/identity_export.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSqlIdentityExportSource` | `TomSqlIdentityExportSource({TomSqlDatasourceRepository<TomPrincipalResourceGrant, int>? grants, TomSqlDatasourceRepository<TomPrincipalDelegation, int>? delegations, TomSqlDatasourceRepository<TomExternalIdentityLink, int>? links, TomSqlDatasourceRepository<TomUserPreference, int>? preferences, String datasource = 'main'})` | The source; each repository defaults to one over the entity's data source. |
| `datasource` | `final String datasource` | The data source the enrolments are read from. |
| `resourceGrants` · `delegations` · `externalIdentities` · `twoFactorMechanisms` · `preferences` | see `TomIdentityExportSource` | The rows. |

### TomMemoryIdentityExportSource

A source over given rows, filtered by the tenant in context. In
`authentication/identity_export.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `grants` | `final List<TomPrincipalResourceGrant> grants` | The grant rows. |
| `shares` | `final List<TomPrincipalDelegation> shares` | The delegation rows. |
| `links` | `final List<TomExternalIdentityLink> links` | The external identity rows. |
| `enrolments` | `final List<TomUserTwoFactorEnrolment> enrolments` | The enrolment rows. |
| `userPreferences` | `final List<TomUserPreference> userPreferences` | The preference rows. |
| `resourceGrants` · `delegations` · `externalIdentities` · `twoFactorMechanisms` · `preferences` | see `TomIdentityExportSource` | The rows of the tenant in context. |

### TomIdentityExportManifest

The roles the application's Tom UAM manifest declares. In
`authentication/identity_export.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomIdentityExportManifest` | `TomIdentityExportManifest(Iterable<String> roles)` | The manifest of `roles`. |
| `fromFile` | `factory TomIdentityExportManifest.fromFile(String path)` | A JSON or YAML file with a top-level `roles` list of names or of maps with `name` / `key`. |
| `roles` | `final Set<String> roles` | The declared role names. |

### TomIdentityExportException

```dart
class TomIdentityExportException extends TomServerException
```

A refusal of the identity export. It is an operator's tool, so the
refusal never reaches a client (`clientThrow: false`).

```dart
TomIdentityExportException(String key, String defaultUserMessage, {Map<String, Object?>? parameters})
```

| Key | Raised when |
| --- | --- |
| `identity_export.source.unknown_datasource` | `TomSqlIdentityExportSource.twoFactorMechanisms` finds no registered SQL data source under its `datasource`. |
| `identity_export.manifest.without_roles` | `TomIdentityExportManifest.fromFile` reads a manifest with no top-level `roles` list. |

### TomIdentityExportResult

One tenant's export. In `authentication/identity_export.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `tenant` | `final String? tenant` | The tenant. |
| `json` | `final String json` | The file's text, the same for a dry run. |
| `summary` | `final Map<String, Object?> summary` | The file's `summary`. |
| `path` | `final String? path` | Where it was written; `null` for a dry run. |

### TomAuthorizationServer

```dart
class TomAuthorizationServer extends TomProtocolFeature
```

The OAuth 2.0 / OpenID Connect authorization server as a protocol feature, off until installed with `TomProtocolFeatures.install`: each issuer's discovery document at `/t/<segment>/.well-known/openid-configuration`, client authentication for the token-side endpoints, and the hooks the endpoints use. In `authentication/authorization_server.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomAuthorizationServer` | `TomAuthorizationServer({TomOidcIssuerResolver issuers = const TomTenantOidcIssuerResolver(), TomOidcClientRegistry? clients, TomOidcUserAuthentication? userAuthentication, TomOidcConsentStore? consents, TomOidcClaimsProvider? claims, TomOidcScopePolicy scopes = const TomDefaultOidcScopePolicy(), TomOidcGrantPolicy grants = const TomDefaultOidcGrantPolicy(), TomOidcAuditSink audit = const TomAuditTrailOidcAuditSink(), TomOidcRateLimitClasses rateLimitClasses = const TomDefaultOidcRateLimitClasses(), TomOidcConsentPrompt? consentPrompt, TomProtocolStateStore? protocolState, Duration codeLifetime = const Duration(seconds: 60), TomSessions? sessions, Duration accessTokenLifetime = const Duration(minutes: 5), Duration idTokenLifetime = const Duration(minutes: 5), Duration Function(TomOidcIssuer issuer) refreshReuseGrace = defaultRefreshReuseGrace})` | The server over its hooks, each defaulting to its reference implementation. |
| `featureName` | `static const String featureName` | `oidc-authorization-server`. |
| `paths` | `static const Map<String, String> paths` | The endpoint paths under an issuer: discovery, jwks, authorize, token, userinfo, introspect, revoke, logout. |
| `issuers` · `clients` · `userAuthentication` · `consents` · `claims` · `scopes` · `grants` · `audit` · `rateLimitClasses` | `final` | The hooks. |
| `consentPrompt` | `final TomOidcConsentPrompt? consentPrompt` | Asks the user's consent; `null`: a missing consent is `consent_required`. |
| `protocolState` | `final TomProtocolStateStore protocolState` | Where codes are kept once; memory unless a shared store is given. |
| `codeLifetime` | `final Duration codeLifetime` | How long a code can be exchanged (60 s). |
| `sessions` | `TomSessions? get sessions` | The sessions refresh tokens belong to: the given ones, else `TomSessions.current`; `null`: no refresh tokens. |
| `accessTokenLifetime` · `idTokenLifetime` | `final Duration` | The lifetimes of the access and ID tokens (5 min each). |
| `refreshReuseGrace` | `final Duration Function(TomOidcIssuer issuer) refreshReuseGrace` | The reuse grace of an issuer's refresh tokens, held between 0 and 60 s; zero turns it off. |
| `defaultRefreshReuseGrace` | `static Duration defaultRefreshReuseGrace(TomOidcIssuer issuer)` | 30 seconds. |
| `logoutPages` | `final TomOidcLogoutPages logoutPages` | The end-session endpoint's confirmation and signed-out pages (`TomDefaultOidcLogoutPages`). |
| `mountRoutes` | `void mountRoutes(Router router)` | Mounts under `/t/<segment>/`: `GET .well-known/openid-configuration`, `GET`/`POST authorize`, `POST token`, `GET`/`POST userinfo`, `POST introspect`, `POST revoke`, `GET`/`POST logout`. |
| `authenticators` | `List<TomRequestAuthenticator> get authenticators` | Claims the `Basic` scheme for the client credentials. |
| `discoveryResponse` | `Future<Response> discoveryResponse(String segment)` | The discovery response of the issuer `segment` names; `404` for none. |
| `keySetResponse` | `Future<Response> keySetResponse(String segment)` | The JSON Web Key Set of the issuer `segment` names — the issuer hook's `keySet`, what its `jwks_uri` names — as `application/jwk-set+json`; `404` for none. |
| `discovery` | `Future<Map<String, Object?>> discovery(TomOidcIssuer issuer)` | The issuer's discovery document. |
| `authenticateClient` | `Future<TomOidcClient> authenticateClient(TomOidcIssuer issuer, Request request, Map<String, String> form)` | The client a request authenticates as, by its registered method; throws `TomOidcError` `invalid_client` or `invalid_request`; audited. |
| `basicCredentials` | `static (String, String)? basicCredentials(String? header)` | The client id and secret of a Basic header (each form-decoded), or `null`. |
| `readForm` | `static Future<Map<String, String>> readForm(Request request)` | The form parameters, each once; `invalid_request` otherwise. |
| `rateLimited` | `Future<Response?> rateLimited(String operation)` | Counts an operation in its class; the `429` refusal, or `null`. |
| `atIssuer` | `Future<Response> atIssuer(String segment, String operation, Future<Response> Function(TomOidcIssuer issuer) handler, {Response Function()? notFound})` | Serves one request of an endpoint: the rate limit first, then `handler` with the issuer `segment` names, in its tenant's context; `notFound` (else a plain `404`) for no issuer. |

### TomOidcError

```dart
class TomOidcError extends TomServerException
```

An OAuth 2.0 error response (RFC 6749 § 5.2): keys `oidc.invalid_request`, `oidc.invalid_client` (401, `WWW-Authenticate: Basic`), `oidc.invalid_grant`, `oidc.unauthorized_client`, `oidc.unsupported_grant_type`, `oidc.invalid_scope`, `oidc.access_denied` (403), `oidc.unsupported_response_type`, `oidc.server_error` (500). Never sent as a framework error. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `invalidRequest` · `invalidClient` · `invalidGrant` · `unauthorizedClient` · `unsupportedGrantType` · `invalidScope` · `accessDenied` · `unsupportedResponseType` · `serverError` | `named constructors` | One per error; `invalidClient` takes the `realm`. |
| `error` | `final String error` | The RFC 6749 error code. |
| `description` | `final String description` | The `error_description` the client receives. |
| `status` | `final int status` | The HTTP status. |
| `headers` | `final Map<String, String> headers` | Headers it is answered with. |
| `toResponse` | `Response toResponse()` | JSON `{error, error_description}`, `Cache-Control: no-store`. |

### TomOidcIssuer

```dart
class TomOidcIssuer
```

One issuer: the tenant it serves, its path segment and its identifier. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcIssuer` | `const TomOidcIssuer({required String? tenant, required String segment, required String issuer})` | An issuer. |
| `tenant` · `segment` · `issuer` | `final` | The tenant (`null`: the deployment), the segment after `/t/`, the issuer URL. |
| `endpoint` | `String endpoint(String path)` | The URL of an endpoint under the issuer. |

### TomOidcIssuerResolver

```dart
abstract interface class TomOidcIssuerResolver
```

Which issuer a `/t/<segment>` path names, and its keys. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `resolve` | `Future<TomOidcIssuer?> resolve(String segment)` | The issuer, or `null` (answered `404`). |
| `keySet` | `Future<Map<String, Object?>> keySet(TomOidcIssuer issuer)` | Its JSON Web Key Set. |
| `signingFor` | `Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer)` | The key its tokens are signed with; `TomOidcError` `server_error` when it has none. |
| `verificationKeyFor` | `Future<jwt.JWTKey?> verificationKeyFor(TomOidcIssuer issuer, String token)` | The key of its own that verifies `token`, by the token's `kid`; `null` when none. |

### TomTenantOidcIssuerResolver

```dart
class TomTenantOidcIssuerResolver implements TomOidcIssuerResolver
```

The reference resolver: each tenant's issuer of `TomTenantIssuers` whose path is `/t/<segment>`, its keys the tenant's. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomTenantOidcIssuerResolver` | `const TomTenantOidcIssuerResolver([TomTenantIssuers? issuers])` | Over `issuers`, or the installed ones. |
| `issuers` | `final TomTenantIssuers? issuers` | The issuers used; `null` reads the installed ones at each call. |
| `signingFor` · `verificationKeyFor` | `Future<TomJwtConfiguration> signingFor(TomOidcIssuer issuer)` · `Future<jwt.JWTKey?> verificationKeyFor(TomOidcIssuer issuer, String token)` | The tenant's active signing key; the tenant's key the token's `kid` names, never another tenant's. |

### TomOidcClientAuthMethod

How a client authenticates at the token-side endpoints (RFC 7591
`token_endpoint_auth_method`). In `authentication/authorization_server_hooks.dart`.

| Value | Meaning |
| --- | --- |
| `clientSecretBasic` | HTTP Basic with the client id and secret (`client_secret_basic`). |
| `clientSecretPost` | The client id and secret in the form body (`client_secret_post`). |
| `none` | No authentication: a public client, which proves itself with PKCE (`none`). |

| Member | Signature | Description |
| --- | --- | --- |
| `wireName` | `final String wireName` | The name RFC 7591 and discovery use. |

### TomOidcGrantTypes

```dart
abstract final class TomOidcGrantTypes
```

The grant types: `authorizationCode`, `refreshToken`, `clientCredentials`, `tokenExchange`, and `all`. In `authentication/authorization_server_hooks.dart`.

### TomOidcClient

```dart
class TomOidcClient
```

A registered client; its secret kept only as a hash. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcClient` | `TomOidcClient({required String clientId, String? name, List<String> redirectUris = const [], List<String> postLogoutRedirectUris = const [], Set<String> grantTypes = const {TomOidcGrantTypes.authorizationCode}, Set<String> scopes = const {'openid'}, TomOidcClientAuthMethod authMethod = TomOidcClientAuthMethod.clientSecretBasic, String? secretHash, bool firstParty = false})` | A client. |
| `clientId` · `name` · `redirectUris` · `postLogoutRedirectUris` · `grantTypes` · `scopes` · `authMethod` · `secretHash` · `firstParty` | `final` | Its registration. |
| `isPublic` | `bool get isPublic` | Whether it has no secret. |
| `allowsRedirectUri` · `allowsPostLogoutRedirectUri` | `bool allowsRedirectUri(String uri)` | Exact matches. |
| `verifySecret` | `bool verifySecret(String secret)` | Constant-time comparison with the hash. |
| `hashSecret` | `static String hashSecret(String secret)` | `sha256:` and the base64url SHA-256. |
| `generateSecret` | `static String generateSecret()` | 32 random bytes, base64url. |

### TomOidcClientRegistry

```dart
abstract interface class TomOidcClientRegistry
```

The registered clients of each issuer. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `client` | `Future<TomOidcClient?> client(TomOidcIssuer issuer, String clientId)` | The client, or `null`. |

### TomMemoryOidcClientRegistry

```dart
class TomMemoryOidcClientRegistry implements TomOidcClientRegistry
```

The reference registry, in memory, per tenant. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `register` | `void register(TomOidcClient client, {String? tenant})` | Registers a client of a tenant. |
| `remove` | `void remove(String clientId, {String? tenant})` | Removes it. |

### TomOidcAuthenticationRequest

```dart
class TomOidcAuthenticationRequest
```

What an authorization request asks of the sign-in: `prompt`, `max_age`, `acr_values`, `login_hint`. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcAuthenticationRequest` | `const TomOidcAuthenticationRequest({required TomOidcIssuer issuer, required TomOidcClient client, required Request request, Set<String> prompt = const {}, Duration? maxAge, List<String> acrValues = const [], String? loginHint, bool forceSignIn = false})` | A request. |
| `forceSignIn` | `final bool forceSignIn` | Whether the user must sign in afresh: `prompt=login`, or a session older than `max_age` asked for again. |
| `issuer` · `client` · `request` · `prompt` · `maxAge` · `acrValues` · `loginHint` | `final` | Its parts. |

### TomOidcAuthenticatedUser

```dart
class TomOidcAuthenticatedUser
```

A signed-in user: `sub`, `auth_time`, `amr`, `acr`, the session id. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcAuthenticatedUser` | `const TomOidcAuthenticatedUser({required String subject, required DateTime authTime, List<String> amr = const [], String? acr, String? sessionId})` | A user. |
| `subject` · `authTime` · `amr` · `acr` · `sessionId` | `final` | Its claims. |

### TomOidcInteraction

```dart
sealed class TomOidcInteraction
```

The outcome of a `TomOidcUserAuthentication`. In `authentication/authorization_server_hooks.dart`.

### TomOidcSignedIn

```dart
final class TomOidcSignedIn extends TomOidcInteraction
```

The user is signed in. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `user` | `final TomOidcAuthenticatedUser user` | The user. |

### TomOidcInteractionRequired

```dart
final class TomOidcInteractionRequired extends TomOidcInteraction
```

The user must interact first: the page or redirect to answer. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `response` | `final Response response` | The page or redirect. |

### TomOidcInteractionRefused

```dart
final class TomOidcInteractionRefused extends TomOidcInteraction
```

Refused without interaction (`login_required`) or by the user (`access_denied`). In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `error` · `description` | `final` | The error code and its description. |

### TomOidcUserAuthentication

```dart
abstract interface class TomOidcUserAuthentication
```

Signs the user in, or up, for an authorization request. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomOidcInteraction> authenticate(TomOidcAuthenticationRequest request)` | The user, or what must happen first. |

### TomFixedOidcUserAuthentication

```dart
class TomFixedOidcUserAuthentication implements TomOidcUserAuthentication
```

A reference that signs every request in as one user, for tests and samples. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `user` | `final TomOidcAuthenticatedUser user` | The user. |

### TomOidcSignIn

The application's sign-in for an authorization request, as
`TomCallbackOidcUserAuthentication` calls it. In
`authentication/authorization_server_hooks.dart`.

```dart
typedef TomOidcSignIn =
    Future<TomOidcInteraction> Function(TomOidcAuthenticationRequest request);
```

### TomCallbackOidcUserAuthentication

```dart
class TomCallbackOidcUserAuthentication implements TomOidcUserAuthentication
```

A reference answering through the application's callback. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `callback` | `final TomOidcSignIn callback` | The application's sign-in. |

### TomOidcConsentStore

```dart
abstract interface class TomOidcConsentStore
```

The scopes each user consented to per client, each with when it was consented
to, and the tenant's consent period: a consent holds for the period from when
it was given, and past it the next authorization asks again. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `consents` | `Future<Map<String, DateTime>> consents(TomOidcIssuer issuer, String subject, String clientId)` | The consented scopes with when each was last consented to — also those past the period. |
| `grant` | `Future<void> grant(TomOidcIssuer issuer, String subject, String clientId, Set<String> scopes, {DateTime? at})` | Adds to them at `at` (default: the clock's time); a scope consented to again is renewed. |
| `revoke` | `Future<void> revoke(TomOidcIssuer issuer, String subject, String clientId)` | Withdraws the consent. |
| `consentPeriod` | `Future<Duration?> consentPeriod(TomOidcIssuer issuer)` | How long a consent holds at `issuer` — its tenant's setting — or `null` when consents do not expire. |

`TomOidcConsents`, an extension on it, adds
`Future<Set<String>> granted(TomOidcIssuer issuer, String subject, String clientId, {DateTime? now})`:
the scopes still inside the consent period, which the authorization endpoint
reads.

### TomMemoryOidcConsentStore

```dart
class TomMemoryOidcConsentStore implements TomOidcConsentStore
```

The reference consent store, in memory. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomMemoryOidcConsentStore` | `TomMemoryOidcConsentStore({Duration? Function(TomOidcIssuer issuer)? periodOf})` | A store whose consent periods `periodOf` answers per issuer; without it consents do not expire. |
| `periodOf` | `final Duration? Function(TomOidcIssuer issuer)? periodOf` | The consent period of an issuer's tenant. |

### TomOidcAuthorizationEndpoint

```dart
class TomOidcAuthorizationEndpoint
```

The authorization endpoint of a `TomAuthorizationServer`: the code flow
with PKCE (S256 only), the redirect URI matched exactly (an error page
otherwise, never a redirect), `prompt`, `max_age` and `acr_values` through
the user-authentication hook, consent per scope, the code kept once in the
protocol state; refusals back to the client with `state` and `iss`. In
`authentication/authorization_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcAuthorizationEndpoint` | `const TomOidcAuthorizationEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one authorization request. |
| `parameters` | `static Future<Map<String, String>> parameters(Request request)` | The query of a `GET` or the form of a `POST`, each parameter once; `invalid_request` otherwise. |
| `errorPage` | `static Response errorPage(int status, String description)` | The page for a request that cannot go back to the client. |
| `redirectWith` | `static Response redirectWith(String redirectUri, Map<String, String> parameters)` | A redirect to `redirectUri` with `parameters` added to its query, which it keeps; `Cache-Control: no-store`. |
| `newCode` | `static String newCode()` | A new code: 32 random bytes, base64url. |

### TomOidcTokenEndpoint

```dart
class TomOidcTokenEndpoint
```

The token endpoint of a `TomAuthorizationServer` (`POST <issuer>/token`):
the authorization code grant with the PKCE verifier, refresh tokens of an
application session for the client rotated with reuse detection and a reuse
grace, client credentials, and token exchange (RFC 8693) with `act`; every
answer `Cache-Control: no-store`, every refusal an RFC 6749 § 5.2 error.
Tokens are signed with the issuer's own key. In
`authentication/token_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcTokenEndpoint` | `const TomOidcTokenEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one token request. |
| `verify` | `Future<Map<String, Object?>?> verify(TomOidcIssuer issuer, String token, {bool allowExpired = false})` | The claims of a token the issuer signed, under its issuer and unexpired (or expired, with `allowExpired`); `null` otherwise. Revocation is not checked. |
| `activeAccessToken` | `Future<Map<String, Object?>?> activeAccessToken(TomOidcIssuer issuer, String token)` | The claims of a live access token of the issuer: verified, naming a `client_id` and `sub`, and not revoked (`TomAuthorizationCache.isRevoked`); `null` otherwise. |
| `scopesOf` | `static Set<String> scopesOf(Object? scope)` | The scopes of a space-separated `scope` value. |
| `s256Challenge` | `static String s256Challenge(String verifier)` | The S256 code challenge of a verifier (RFC 7636). |
| `accessTokenHash` | `static String accessTokenHash(String accessToken, jwt.JWTAlgorithm algorithm)` | The `at_hash` of an access token: the left half of its SHA-256 (SHA-512 for EdDSA), base64url. |

### TomOidcUserinfoEndpoint

```dart
class TomOidcUserinfoEndpoint
```

The userinfo endpoint (`GET`/`POST <issuer>/userinfo`): the claims the
claims provider gives a live access token's client for its granted scopes,
with `sub`; refusals are RFC 6750 bearer challenges (`401` without a token,
`401` `invalid_token`, `403` `insufficient_scope` without `openid`, `400`
`invalid_request` for two tokens). In
`authentication/token_status_endpoints.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcUserinfoEndpoint` | `const TomOidcUserinfoEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one userinfo request. |
| `bearerOf` | `static Future<String?> bearerOf(Request request)` | The `Authorization: Bearer` token, or the `access_token` of a form `POST`; `null` for none; `invalid_request` for both. |
| `challenge` | `static Response challenge(TomOidcIssuer issuer, int status, String? error, String? description, {String? scope})` | A bearer challenge with `WWW-Authenticate: Bearer realm="<issuer>"` and the error, if any. |

### TomOidcIntrospectionEndpoint

```dart
class TomOidcIntrospectionEndpoint
```

The introspection endpoint (`POST <issuer>/introspect`, RFC 7662), for a
confidential client: a live access token `active` with its claims (`act` for
an exchanged one); a live refresh token `active` to its own client; anything
else `{"active": false}`. In `authentication/token_status_endpoints.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcIntrospectionEndpoint` | `const TomOidcIntrospectionEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one introspection request. |
| `introspect` | `Future<Map<String, Object?>> introspect(TomOidcIssuer issuer, TomOidcClient client, String token, {String? hint})` | What `client` learns of `token`; `hint` says which kind to try first. |

### TomOidcRevocationEndpoint

```dart
class TomOidcRevocationEndpoint
```

The revocation endpoint (`POST <issuer>/revoke`, RFC 7009): a refresh token
ends the application session of its family; an access token is revoked by
its `jti` on every node; another client's token is `unauthorized_client`;
an unknown one `200`. In `authentication/token_status_endpoints.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcRevocationEndpoint` | `const TomOidcRevocationEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one revocation request. |
| `revoke` | `Future<void> revoke(TomOidcIssuer issuer, TomOidcClient client, String token, {String? hint})` | Revokes `token` for `client`; audit event `oidc.token.revoked`. |

### TomOidcLogoutRequest

```dart
class TomOidcLogoutRequest
```

One logout request, as the logout pages are asked about it. In
`authentication/logout_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcLogoutRequest` | `const TomOidcLogoutRequest({required TomOidcIssuer issuer, required Request request, TomOidcClient? client, String? postLogoutRedirectUri, String? state})` | A request. |
| `issuer` · `request` · `client` · `postLogoutRedirectUri` · `state` | `final` | Its parts: the client named, the registered URI to go back to, the client's `state`. |

### TomOidcLogoutPages

```dart
abstract interface class TomOidcLogoutPages
```

The end-session endpoint's pages. In `authentication/logout_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `confirm` | `Future<Response> confirm(TomOidcLogoutRequest request)` | The page asking to confirm a logout without `id_token_hint`; it posts back with the client, redirect URI and state. |
| `signedOut` | `Future<Response> signedOut(TomOidcLogoutRequest request)` | The page shown once signed out, without a redirect URI. |

### TomDefaultOidcLogoutPages

```dart
class TomDefaultOidcLogoutPages implements TomOidcLogoutPages
```

The reference logout pages: two plain HTML pages, every value
attribute-escaped. In `authentication/logout_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomDefaultOidcLogoutPages` | `const TomDefaultOidcLogoutPages()` | The pages. |

### TomOidcLogoutEndpoint

```dart
class TomOidcLogoutEndpoint
```

The end-session endpoint (`GET`/`POST <issuer>/logout`, OpenID Connect
RP-Initiated Logout 1.0): the `id_token_hint` (expired or not) names the
session and the client, `post_logout_redirect_uri` must be registered
exactly; the session ends through `TomSessions.end` (`signOut`) with its
application sessions, then the browser goes back with `state` or gets the
signed-out page. Without a hint a `GET` asks to confirm and a `POST` ends the
request's own session. An invalid request is an error page, `400`. In
`authentication/logout_endpoint.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcLogoutEndpoint` | `const TomOidcLogoutEndpoint(TomAuthorizationServer server)` | The endpoint of a server. |
| `server` | `final TomAuthorizationServer server` | The server whose hooks decide. |
| `handle` | `Future<Response> handle(Request request, String segment)` | The answer to one logout request. |
| `errorPage` | `static Response errorPage(int status, String description)` | The page for a logout request that cannot go back to a client. |

### TomOidcConsentRequest

```dart
class TomOidcConsentRequest
```

What a consent prompt is asked: the user's consent to scopes for a client,
with the scopes already consented to. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcConsentRequest` | `const TomOidcConsentRequest({required TomOidcIssuer issuer, required TomOidcClient client, required TomOidcAuthenticatedUser user, required Set<String> scopes, required Set<String> granted, required Request request})` | A request. |
| `issuer` · `client` · `user` · `scopes` · `granted` · `request` | `final` | Its parts. |

### TomOidcConsentAnswer

```dart
sealed class TomOidcConsentAnswer
```

The outcome of a `TomOidcConsentPrompt`. In
`authentication/authorization_server_hooks.dart`.

### TomOidcConsentGiven

```dart
final class TomOidcConsentGiven extends TomOidcConsentAnswer
```

The user consented to `scopes`. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `scopes` | `final Set<String> scopes` | The scopes consented to. |

### TomOidcConsentInteraction

```dart
final class TomOidcConsentInteraction extends TomOidcConsentAnswer
```

The user is asked first: the consent page is answered. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `response` | `final Response response` | The consent page or a redirect to it. |

### TomOidcConsentDenied

```dart
final class TomOidcConsentDenied extends TomOidcConsentAnswer
```

The user refused; the client receives `access_denied`. In
`authentication/authorization_server_hooks.dart`.

### TomOidcConsentPrompt

```dart
abstract interface class TomOidcConsentPrompt
```

Asks the user's consent for the scopes the consent store lacks. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `askConsent` | `Future<TomOidcConsentAnswer> askConsent(TomOidcConsentRequest request)` | The user's answer. |

### TomAutoOidcConsentPrompt

```dart
class TomAutoOidcConsentPrompt implements TomOidcConsentPrompt
```

A reference prompt consenting to every scope asked for, for tests and samples.
In `authentication/authorization_server_hooks.dart`.

### TomOidcAskConsent

The application's consent page, as `TomCallbackOidcConsentPrompt` calls it. In
`authentication/authorization_server_hooks.dart`.

```dart
typedef TomOidcAskConsent =
    Future<TomOidcConsentAnswer> Function(TomOidcConsentRequest request);
```

### TomCallbackOidcConsentPrompt

```dart
class TomCallbackOidcConsentPrompt implements TomOidcConsentPrompt
```

A reference prompt answering through the application's consent page. In
`authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomCallbackOidcConsentPrompt` | `const TomCallbackOidcConsentPrompt(TomOidcAskConsent callback)` | Asks `callback`. |
| `callback` | `final TomOidcAskConsent callback` | The application's consent page. |

### TomOidcClaimsRequest

```dart
class TomOidcClaimsRequest
```

The subject, client and granted scopes claims are asked for. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcClaimsRequest` | `const TomOidcClaimsRequest({required TomOidcIssuer issuer, required TomOidcClient client, required String subject, required Set<String> scopes})` | A request. |
| `issuer` · `client` · `subject` · `scopes` | `final` | Its parts. |

### TomOidcClaimsProvider

```dart
abstract interface class TomOidcClaimsProvider
```

The user claims of the ID token, the access token and userinfo; the protocol claims are the server's. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `supportedClaims` | `Set<String> get supportedClaims` | The claims discovery announces. |
| `idTokenClaims` · `accessTokenClaims` · `userinfoClaims` | `Future<Map<String, Object?>> idTokenClaims(TomOidcClaimsRequest request)` | The claims of each. |

### TomMapOidcClaimsProvider

```dart
class TomMapOidcClaimsProvider implements TomOidcClaimsProvider
```

The reference provider: each subject's claims from a map, released by the standard scopes. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomMapOidcClaimsProvider` | `TomMapOidcClaimsProvider(Map<String, Map<String, Object?>> claimsOf)` | Over the claims of each subject. |
| `claimsOf` | `final Map<String, Map<String, Object?>> claimsOf` | The claims. |
| `scopeClaims` | `static const Map<String, List<String>> scopeClaims` | The claims each standard scope releases. |

### TomOidcScopePolicy

```dart
abstract interface class TomOidcScopePolicy
```

The scopes a client is granted and its tokens' audience. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `supportedScopes` | `Set<String> get supportedScopes` | The scopes discovery announces. |
| `grantedScopes` | `Future<Set<String>> grantedScopes(TomOidcIssuer issuer, TomOidcClient client, Set<String> requested)` | The granted scopes; `invalid_scope` otherwise. |
| `audienceFor` | `Future<List<String>> audienceFor(TomOidcIssuer issuer, TomOidcClient client, Set<String> scopes, {String? resource})` | The access token's `aud`. |

### TomDefaultOidcScopePolicy

```dart
class TomDefaultOidcScopePolicy implements TomOidcScopePolicy
```

The reference policy: the standard scopes and extra ones; a client is granted its own; the audience is the client or the resource. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomDefaultOidcScopePolicy` | `const TomDefaultOidcScopePolicy({Set<String> extraScopes = const {}})` | The policy. |
| `standardScopes` | `static const Set<String> standardScopes` | `openid`, `profile`, `email`, `phone`, `address`, `offline_access`. |
| `extraScopes` | `final Set<String> extraScopes` | The installation's own scopes. |

### TomOidcTokenExchange

```dart
class TomOidcTokenExchange
```

A token exchange asked for (RFC 8693): subject, actor, audience, scopes. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcTokenExchange` | `const TomOidcTokenExchange({required String subject, String? actor, String? audience, Set<String> scopes = const {}})` | An exchange. |
| `subject` · `actor` · `audience` · `scopes` | `final` | Its parts. |

### TomOidcGrantPolicy

```dart
abstract interface class TomOidcGrantPolicy
```

Which grants a client may use, refresh tokens and token exchanges. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `mayUseGrant` | `Future<bool> mayUseGrant(TomOidcIssuer issuer, TomOidcClient client, String grantType)` | Whether the grant is the client's. |
| `mayIssueRefreshToken` | `Future<bool> mayIssueRefreshToken(TomOidcIssuer issuer, TomOidcClient client, Set<String> scopes)` | Whether it gets a refresh token. |
| `mayExchange` | `Future<bool> mayExchange(TomOidcIssuer issuer, TomOidcClient client, TomOidcTokenExchange exchange)` | Whether the exchange is allowed. |

### TomOidcExchangeDecision

Whether a client may make a token exchange, as
`TomDefaultOidcGrantPolicy.exchangeAllowed` decides it. In
`authentication/authorization_server_hooks.dart`.

```dart
typedef TomOidcExchangeDecision =
    Future<bool> Function(
      TomOidcIssuer issuer,
      TomOidcClient client,
      TomOidcTokenExchange exchange,
    );
```

### TomDefaultOidcGrantPolicy

```dart
class TomDefaultOidcGrantPolicy implements TomOidcGrantPolicy
```

The reference policy: registered grants; a refresh token with `offline_access` or for a first-party client; token exchange refused unless allowed. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomDefaultOidcGrantPolicy` | `const TomDefaultOidcGrantPolicy({TomOidcExchangeDecision? exchangeAllowed})` | The policy. |
| `exchangeAllowed` | `final TomOidcExchangeDecision? exchangeAllowed` | Decides an exchange; `null` refuses all. |

### TomOidcEvent

```dart
class TomOidcEvent
```

One protocol event: name, issuer, client, subject, outcome, detail, time. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomOidcEvent` | `TomOidcEvent({required String name, required String issuer, String? clientId, String? subject, TomAuditOutcome outcome = TomAuditOutcome.succeeded, String? detail, DateTime? at})` | An event. |
| `name` · `issuer` · `clientId` · `subject` · `outcome` · `detail` · `at` | `final` | Its parts; never a secret or token. |

### TomOidcAuditSink

```dart
abstract interface class TomOidcAuditSink
```

Where the protocol events go. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `record` | `Future<void> record(TomOidcEvent event)` | Records an event. |

### TomAuditTrailOidcAuditSink

```dart
class TomAuditTrailOidcAuditSink implements TomOidcAuditSink
```

The reference sink: each event an audit-trail entry (action `execute`, target the event's name, target key the client). In `authentication/authorization_server_hooks.dart`.

### TomMemoryOidcAuditSink

```dart
class TomMemoryOidcAuditSink implements TomOidcAuditSink
```

A sink keeping the events, for tests. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `events` | `final List<TomOidcEvent> events` | The events, oldest first. |

### TomOidcOperations

```dart
abstract final class TomOidcOperations
```

The operation names the endpoints count as: `discovery`, `authorize`, `token`, `userinfo`, `introspect`, `revoke`, `logout`, and `all`. In `authentication/authorization_server_hooks.dart`.

### TomOidcRateLimitClasses

```dart
abstract interface class TomOidcRateLimitClasses
```

The rate-limit class of each endpoint. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `classOf` | `String? classOf(String operation)` | The class, or `null` for none. |

### TomDefaultOidcRateLimitClasses

```dart
class TomDefaultOidcRateLimitClasses implements TomOidcRateLimitClasses
```

The reference classes: authorize, token and logout in `authentication`; userinfo, introspection and revocation in `authorization`; discovery in none. In `authentication/authorization_server_hooks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomDefaultOidcRateLimitClasses` | `const TomDefaultOidcRateLimitClasses({String authenticationClass = 'authentication', String authorizationClass = 'authorization'})` | The classes. |
| `authenticationClass` · `authorizationClass` | `final String` | The two classes. |
| `operations` | `List<TomRateLimitOperation> operations()` | The operations in their classes, for `TomRateLimitOperations`. |

### TomProtocolStateKind

What a one-time entry is, each kind with its own key space. In
`authentication/protocol_state.dart`.

| Value | Meaning |
| --- | --- |
| `authorizationCode` | An authorization code with what its exchange needs; taken once (`code`). |
| `parRequestUri` | A pushed authorization request's `request_uri` (`par`). |
| `deviceCode` | A device code of the device authorization grant (`device`). |
| `userCode` | A user code of the device authorization grant (`user_code`). |
| `domainHandOver` | A domain hand-over code (`handover`). |
| `dpopProof` | A DPoP proof's `jti`, accepted once (`dpop_jti`). |
| `dpopNonce` | A DPoP nonce the server issued (`dpop_nonce`). |
| `clientAssertion` | A client assertion's `jti` (`client_assertion`). |
| `workloadToken` | A workload token's id (`workload`). |
| `logoutToken` | An inbound logout token's `jti` (`logout_token`). |
| `samlLogoutRequest` | A received SAML logout request's id (`saml_logout`). |
| `samlLogoutChain` | An identity provider's single logout under the id of the `LogoutRequest` it awaits the answer to; taken once (`saml_logout_chain`). |
| `authenticationRequest` | A received authentication request's id (`authn_request`). |
| `securityEventToken` | A received Security Event Token's `jti` (`set`). |
| `refreshGrant` | What a refresh family was granted — client, subject, scope —, read at every refresh (`refresh_grant`). |
| `refreshGrace` | A rotated refresh token within its reuse grace, with its successor; taken once (`refresh_grace`). |

| Member | Signature | Description |
| --- | --- | --- |
| `wireName` | `final String wireName` | The name the kind is stored under. |

### TomProtocolStateException

```dart
class TomProtocolStateException extends TomServerException
```

A store could not be used: its data source is not registered
(`protocol_state.store.unknown_datasource`). Never sent to a client. In
`authentication/protocol_state.dart`.

### TomProtocolStateStore

```dart
abstract interface class TomProtocolStateStore
```

The one-time protocol state of the tenant in context: what one node puts, the
first take on any node answers and removes. Every entry expires after its
lifetime plus `skew`. In `authentication/protocol_state.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `skew` | `Duration get skew` | The clock skew added to every lifetime. |
| `put` | `Future<bool> put(TomProtocolStateKind kind, String key, Map<String, Object?> payload, {required Duration lifetime})` | Keeps the payload; `false` while the key is held and not expired. |
| `take` | `Future<Map<String, Object?>?> take(TomProtocolStateKind kind, String key)` | The payload, removed; `null` when none, expired or taken. |
| `read` | `Future<Map<String, Object?>?> read(TomProtocolStateKind kind, String key)` | The payload, kept; `null` when none or expired. |
| `acceptOnce` | `Future<bool> acceptOnce(TomProtocolStateKind kind, String id, {required Duration lifetime})` | `true` once, `false` for a replay. |
| `expire` | `Future<int> expire()` | Removes the tenant's expired entries; answers how many. |

### TomMemoryProtocolStateStore

```dart
class TomMemoryProtocolStateStore implements TomProtocolStateStore
```

The store of one process, in memory: for a single node and for tests; tenants'
entries never meet. In `authentication/protocol_state.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomMemoryProtocolStateStore` | `TomMemoryProtocolStateStore({Duration skew = const Duration(seconds: 60), DateTime Function()? clock})` | A store; the clock defaults to the framework's. |

### TomSqlProtocolStateStore

```dart
class TomSqlProtocolStateStore implements TomProtocolStateStore
```

The shared store: `tom_protocol_state` in the placement of the tenant in
context. A take is one conditional `DELETE`, so of two nodes taking one code
one answers it; a put is one insert, an expired row taken over by one
conditional update; every hundredth write sweeps the tenant's expired rows. In
`authentication/protocol_state.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSqlProtocolStateStore` | `TomSqlProtocolStateStore(String this.datasourceName, {String table = defaultProtocolStateTable, bool createSchema = true, Duration skew = const Duration(seconds: 60), DateTime Function()? clock})` | On a registered data source, placed per tenant at each call. |
| `over` | `TomSqlProtocolStateStore.over(TomDataSource datasource, {String table = defaultProtocolStateTable, bool createSchema = true, Duration skew = const Duration(seconds: 60), DateTime Function()? clock})` | Over a data source, placed per tenant at each call. |
| `datasourceName` | `final String? datasourceName` | The registered data source's name. |
| `table` | `final String table` | The table's name. |
| `createSchema` | `final bool createSchema` | Whether the table is created on first use in each placement. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every entry of the tenant. Test support. |

### TomUamGuestAuthenticationService

```dart
class TomUamGuestAuthenticationService implements TomAuthenticationService
```

The guest login of an application whose guests' rights Tom UAM keeps: the
rights of the guest preset a tenant chose, none without one or when Tom UAM
does not answer. Install it as
`TomAuthenticationServer.globalSettingGuestAuthenticationService`. Answers
are cached per tenant and application, tagged with the tenant's `rights`
epoch. In `authentication/uam_guest_authentication.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomUamGuestAuthenticationService` | `TomUamGuestAuthenticationService(TomGuestRightsAuthority authority, {Duration maximumAge = const Duration(minutes: 5)})` | The service over `authority`; registers `full`, `read` and `disabled` in `TomResourceRoleRegistry` where nothing else is. |
| `guestRole` | `static const String guestRole = 'guest'` | The role the guest principal holds and the definition defines. |
| `rightsEpochNamespace` | `static const String rightsEpochNamespace = 'rights'` | The epoch namespace whose raise, per tenant, drops the cached rights. |
| `authority` | `final TomGuestRightsAuthority authority` | The authority asked. |
| `maximumAge` | `final Duration maximumAge` | How long an answer is used before it is asked again. |
| `invalidate` | `void invalidate({String? tenant, String? application})` | Drops the cached rights of an application of a tenant, of every application of a tenant, or all. |
| `rightsOf` | `Future<List<TomGuestRight>> rightsOf(String application)` | The guest's rights in the tenant in context: cached while current, else the authority's; none when it cannot answer. |
| `authenticateUser` | `Future<TomAuthenticationInfo> authenticateUser(TomAuthenticationData authData)` | The guest principal (`GUEST`, not authenticated, role `guest`, narrower rights as resource roles) and the definition of `guest` with the `full` rights as resource keys. |

### TomGuestRightsAuthority

```dart
abstract interface class TomGuestRightsAuthority
```

Where the guest principal's rights come from. In
`authentication/uam_guest_authentication.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `guestRights` | `Future<List<TomGuestRight>> guestRights(String application)` | The rights of the application's guest preset in the tenant in context, empty without one; throws when it cannot answer. |

### TomHttpGuestRightsAuthority

```dart
class TomHttpGuestRightsAuthority implements TomGuestRightsAuthority
```

Tom UAM's `effectiveRights` with `{guest: true, applicationId}` at
`<baseUri>/api/v1/effectiveRights`, bearing the token of the tenant's
client-credentials grant (asked again once after a `401`); reads the result
envelope's `value.rights`. In `authentication/uam_guest_authentication.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomHttpGuestRightsAuthority` | `TomHttpGuestRightsAuthority({required TomGuestRightsConnection? Function(String? tenantId, String application) connectionFor, http.Client? client})` | An authority per tenant and application. |
| `single` | `TomHttpGuestRightsAuthority.single(TomGuestRightsConnection connection, {http.Client? client})` | One Tom UAM for every tenant and application. |
| `connectionFor` | `final TomGuestRightsConnection? Function(String?, String) connectionFor` | The connection of a tenant (`null` for the default tenant) and application. |
| `guestRights` | `Future<List<TomGuestRight>> guestRights(String application)` | Asks Tom UAM; throws `TomGuestRightsException`. |

### TomGuestRightsConnection

```dart
class TomGuestRightsConnection
```

Where a tenant's Tom UAM is and how the application signs in to it as its
service account. In `authentication/uam_guest_authentication.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomGuestRightsConnection` | `const TomGuestRightsConnection({required Uri baseUri, required Uri tokenUri, required String clientId, required String clientSecret, required String applicationId, String? scope})` | Creates the connection. |
| `baseUri` | `final Uri baseUri` | Tom UAM's root; `/api/v1` is appended. |
| `tokenUri` | `final Uri tokenUri` | The token endpoint of the client-credentials grant. |
| `clientId` · `clientSecret` | `final String` | The service account's credentials. |
| `applicationId` | `final String applicationId` | The application's id in Tom UAM. |
| `scope` | `final String? scope` | The scopes asked for. |

### TomGuestRight

```dart
class TomGuestRight
```

One right of the guest principal: an access level on a resource-key pattern.
In `authentication/uam_guest_authentication.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomGuestRight` | `const TomGuestRight(String resourceKeyPattern, String accessLevel)` | `accessLevel` on `resourceKeyPattern`. |
| `resourceKeyPattern` | `final String resourceKeyPattern` | The resource key or pattern. |
| `accessLevel` | `final String accessLevel` | A `TomAuthState` name; another level is left out. |

### TomGuestRightsException

```dart
class TomGuestRightsException extends TomServerException
```

A guest-rights call that could not be made or answered; the guest then holds
no right. Never sent to a client. In
`authentication/uam_guest_authentication.dart`.

| Key | Raised when |
| --- | --- |
| `authentication.guest_rights.no_connection` | `connectionFor` answers no connection for the tenant and application. |
| `authentication.guest_rights.unreachable` | Tom UAM could not be reached, answered a failed status, or an answer without an envelope or rights. |
| `authentication.guest_rights.refused` | Tom UAM answered its error arm; the code is in `parameters['code']`. |

### TomScimUserDeletion

**Kind:** `enum` — what a DELETE of a user does: `delete` (the default), or
`freeze` (`active` becomes `false`, the account stays). In
`authentication/scim_service.dart`.

### TomScimContext

The context every write of the SCIM service runs in, for the store. In
`authentication/scim_service.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `actor` | `final TomScimActor? actor` | The admitted caller, or `null` when the service is called directly. |
| `origin` | `final String origin` | The origin a store records on what SCIM creates. |
| `current` | `static TomScimContext? get current` | The context of the write in progress. |

### TomScimAuditEvent

One change, for `TomScimService.audit`. In `authentication/scim_service.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `operation` | `final String operation` | `create`, `link`, `replace`, `patch`, `delete` or `freeze`. |
| `type` | `final TomScimResourceType type` | The resource type. |
| `id` | `final String id` | The resource's id. |
| `name` | `final String name` | Its `userName` or `displayName`. |
| `actor` | `final TomScimActor? actor` | Who did it. |
| `before` | `final Map<String, Object?>? before` | The document before; `null` for a creation. |
| `after` | `final Map<String, Object?>? after` | The document after; `null` for a deletion. |

### TomScimQueryStore

**Kind:** `abstract interface class implements TomScimStore` — a store that
answers queries itself, the hooks of a domain user store. In
`authentication/scim_resource.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `query` | `Future<TomScimPage> query(TomScimResourceType type, TomScimQuery query)` | The page of resources matching the parsed filter, evaluated against a resource's representation (`groups` included). |
| `groupsOf` | `Future<List<TomScimResource>> groupsOf(String memberId)` | The groups a user or group is a direct member of. |
| `findMatches` | `Future<List<TomScimResource>> findMatches(Map<String, Object?> document)` | The existing users a new user is the same person as — the same `externalId` or primary e-mail. |

### TomScimQuery

What a `TomScimQueryStore` is asked. In `authentication/scim_resource.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `filter` | `final TomScimFilter? filter` | The parsed filter, or `null` for every resource. |
| `startIndex` | `final int startIndex` | The one-based index of the page's first resource. |
| `count` | `final int count` | The most resources the page holds; 0 asks for the total alone. |

### TomScimPage

What a `TomScimQueryStore` answers. In `authentication/scim_resource.dart`.

| Member | Declaration | Description |
| --- | --- | --- |
| `resources` | `final List<TomScimResource> resources` | The page's resources. |
| `totalResults` | `final int totalResults` | How many resources match the filter. |

### TomScimAuthenticator

**Kind:** `abstract interface class` — admits a SCIM client by its
`Authorization` header. In `authentication/scim_auth.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `authenticate` | `Future<TomScimActor?> authenticate(String? authorizationHeader)` | The actor the header admits in the tenant in context, or `null`; `scim.forbidden` for a caller recognised but refused. |

### TomScimSecretAuthenticator

Admits a static secret of the deployment (`bearerTokens`) outside every tenant,
or of a tenant (`tenantBearerTokens`) inside it; held as SHA-256 digests,
compared in constant time. The actor is `scim` or `scim:<tenant>`, kind
`secret`. In `authentication/scim_auth.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `admits` | `bool admits(String? header)` | Whether the header carries a secret of the tenant in context. |
| `authenticate` | `Future<TomScimActor?> authenticate(String? authorizationHeader)` | The secret's actor, or `null`. |
| `isEmpty` | `bool get isEmpty` | Whether no secret is configured. |
| `tenants` | `Set<String> get tenants` | The tenants with secrets of their own. |

### TomScimServiceAccountAuthenticator

Admits an OAuth access token this server issued to a service account: verified
with `verifyBearerToken`, turned into its principal, refused for another
tenant, admitted when `mayProvision` answers `true` (else `scim.forbidden`).
The actor is the service account, kind `serviceAccount`, with its principal.
In `authentication/scim_auth.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomScimServiceAccountAuthenticator` | `TomScimServiceAccountAuthenticator({required bool Function(TomPrincipal principal) mayProvision, TomPrincipal Function(TomClientJwtToken token)? principalOf})` | The authenticator; `principalOf` defaults to `TomBearerAuthentication.convertTokenPayloadToPrincipal`. |
| `withRole` | `factory TomScimServiceAccountAuthenticator.withRole(String role)` | A service account may provision when it holds `role`. |
| `mayProvision` | `final bool Function(TomPrincipal principal) mayProvision` | Whether a verified service account may provision. |
| `authenticate` | `Future<TomScimActor?> authenticate(String? authorizationHeader)` | The service account's actor, or `null`. |

### TomScimActor

The caller a SCIM request runs as. In `authentication/scim_auth.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `username` | `final String username` | `scim`, `scim:<tenant>`, or the service account's username. |
| `kind` | `final String kind` | `secret` or `serviceAccount`. |
| `principal` | `final TomPrincipal? principal` | The service account's principal. |
| `current` | `static TomScimActor? get current` | The actor of the request in progress. |
| `run` | `Future<T> run<T>(Future<T> Function() body)` | Runs `body` as this actor; a principal is the zone's `TomPrincipal`. |

### TomScimApi

The SCIM 2.0 endpoints (RFC 7644). `@tomReflector @tomService`; every endpoint
is `@TomPublicAccess` — the identity provider holds no token of this
deployment — and authenticated by `TomScimServer` against the installed
`TomScimProvisioning`.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `serviceProviderConfig` | `Future<Response> serviceProviderConfig(Request request)` | `GET /scim/v2/ServiceProviderConfig`. |
| `resourceTypes` | `Future<Response> resourceTypes(Request request)` | `GET /scim/v2/ResourceTypes`. |
| `resourceType` | `Future<Response> resourceType(Request request, String name)` | `GET /scim/v2/ResourceTypes/<name>`. |
| `schemas` | `Future<Response> schemas(Request request)` | `GET /scim/v2/Schemas`. |
| `schema` | `Future<Response> schema(Request request, String schemaId)` | `GET /scim/v2/Schemas/<schemaId>`. |
| `listUsers` | `Future<Response> listUsers(Request request)` | `GET /scim/v2/Users` — query. |
| `createUser` | `Future<Response> createUser(Request request)` | `POST /scim/v2/Users` — create. |
| `getUser` | `Future<Response> getUser(Request request, String id)` | `GET /scim/v2/Users/<id>`. |
| `replaceUser` | `Future<Response> replaceUser(Request request, String id)` | `PUT /scim/v2/Users/<id>` — replace. |
| `patchUser` | `Future<Response> patchUser(Request request, String id)` | `PATCH /scim/v2/Users/<id>`. |
| `deleteUser` | `Future<Response> deleteUser(Request request, String id)` | `DELETE /scim/v2/Users/<id>`. |
| `listGroups` | `Future<Response> listGroups(Request request)` | `GET /scim/v2/Groups` — query. |
| `createGroup` | `Future<Response> createGroup(Request request)` | `POST /scim/v2/Groups` — create. |
| `getGroup` | `Future<Response> getGroup(Request request, String id)` | `GET /scim/v2/Groups/<id>`. |
| `replaceGroup` | `Future<Response> replaceGroup(Request request, String id)` | `PUT /scim/v2/Groups/<id>` — replace. |
| `patchGroup` | `Future<Response> patchGroup(Request request, String id)` | `PATCH /scim/v2/Groups/<id>`. |
| `deleteGroup` | `Future<Response> deleteGroup(Request request, String id)` | `DELETE /scim/v2/Groups/<id>`. |

### TomScimServer

The default `TomScimApi` (`@tomReflector @tomComponent`): authenticates the
caller and answers from the installed `TomScimService`, in
`application/scim+json`. `404` (`scim.not_enabled`) when no
`TomScimProvisioning` is installed; `401` (`scim.unauthorized`) with
`WWW-Authenticate: Bearer realm="scim"` without a configured secret; `201` with
a `Location` header for a create, `204` for a delete; a `TomScimException` as
its status and SCIM error body.

- **Implements:** `TomScimApi`

#### Constructors

```dart
const TomScimServer()
```

#### Static Members

| Member | Signature | Description |
| --- | --- | --- |
| `mediaType` | `static const String mediaType = 'application/scim+json'` | The SCIM media type. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `serviceProviderConfig` | `Future<Response> serviceProviderConfig(Request request)` | *(override)* |
| `resourceTypes` | `Future<Response> resourceTypes(Request request)` | *(override)* |
| `resourceType` | `Future<Response> resourceType(Request request, String name)` | *(override)* |
| `schemas` | `Future<Response> schemas(Request request)` | *(override)* |
| `schema` | `Future<Response> schema(Request request, String schemaId)` | *(override)* |
| `listUsers` | `Future<Response> listUsers(Request request)` | *(override)* |
| `createUser` | `Future<Response> createUser(Request request)` | *(override)* |
| `getUser` | `Future<Response> getUser(Request request, String id)` | *(override)* |
| `replaceUser` | `Future<Response> replaceUser(Request request, String id)` | *(override)* |
| `patchUser` | `Future<Response> patchUser(Request request, String id)` | *(override)* |
| `deleteUser` | `Future<Response> deleteUser(Request request, String id)` | *(override)* |
| `listGroups` | `Future<Response> listGroups(Request request)` | *(override)* |
| `createGroup` | `Future<Response> createGroup(Request request)` | *(override)* |
| `getGroup` | `Future<Response> getGroup(Request request, String id)` | *(override)* |
| `replaceGroup` | `Future<Response> replaceGroup(Request request, String id)` | *(override)* |
| `patchGroup` | `Future<Response> patchGroup(Request request, String id)` | *(override)* |
| `deleteGroup` | `Future<Response> deleteGroup(Request request, String id)` | *(override)* |

### TomScimIdentityDirectory

A `TomExternalIdentityDirectory` over the SCIM-provisioned users, so single
sign-on and provisioning meet in one place. Used with the identity provider
configured `provisioning: linkExisting` — the login links to the provisioned
account and never creates one. In `authentication/scim_directory.dart`.

| Account | Answer |
| --- | --- |
| not provisioned | `null` — the login takes its provider's provisioning branch |
| provisioned and active | a principal whose roles come from its groups |
| provisioned and inactive | refused, `login.error.scim.inactive` (`TomLoginFailure.accountProblem`) |

- **Extends:** `TomExternalIdentityDirectory`

#### Constructors

```dart
TomScimIdentityDirectory(
  TomScimStore store, {
  TomExternalRoleMapping roleMapping = TomExternalRoleMapping.none,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `store` | `TomScimStore` | Where the provisioned users and groups are. |
| `roleMapping` | `TomExternalRoleMapping` | Group display name → Tom roles; its `groupsClaim` is not consulted. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `authenticatedPrincipalFor` | `Future<TomAuthenticationInfo?> authenticatedPrincipalFor(String username, TomAuthenticationData authData)` | *(override)* The provisioned user named `username`, as a principal carrying the user's name, given and family name, primary email, `scimId` and `externalId` attributes, its groups' display names in `aci.groups` and the roles `roleMapping` maps them to — derived on every login. |

### TomApiKeyException

A failure of the API-key subsystem, keyed `api_key.<area>.<condition>`. In
`authentication/api_keys.dart`.

| Key | Meaning |
| --- | --- |
| `api_key.issue.unknown_account` | `issue` names a service account that does not exist. |
| `api_key.issue.role_not_held` | `issue` asks for a role the account does not hold. |
| `api_key.rotate.unknown_key` | `rotate` names a key that does not exist. |
| `api_key.revoke.unknown_key` | `revoke` names a key that does not exist. |

- **Extends:** `TomServerException`

#### Constructors

```dart
TomApiKeyException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  bool clientThrow = false,
})
```

### TomServiceAccount

A non-human caller with its own roles.

- **Extends:** none

#### Constructors

```dart
const TomServiceAccount({
  required String id,
  required String name,
  List<String> roles = const [],
  String? tenant,
  String? organization,
  bool disabled = false,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The account's id — stable, and how keys refer to it (final). |
| `name` | `String` | A human-readable name (final). |
| `roles` | `List<String>` | The roles the account holds; every key's roles are bounded by them (final). |
| `tenant` | `String?` | The tenant the account belongs to, or `null` outside tenancy; carried onto its principal (final). |
| `organization` | `String?` | The organization the account acts in, or `null`; carried onto its principal (final). |
| `disabled` | `bool` | Whether the account is disabled: its keys authenticate nothing, without being revoked one by one (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `withDisabled` | `TomServiceAccount withDisabled(bool disabled)` | This account with `disabled` set. |
| `withRoles` | `TomServiceAccount withRoles(List<String> roles)` | This account with `roles` replaced. |

### TomApiKey

The stored record of one API key — everything but its secret.

- **Extends:** none

#### Constructors

```dart
const TomApiKey({
  required String id,
  required String accountId,
  required String secretHash,
  List<String> roles = const [],
  String label = '',
  required DateTime createdAt,
  DateTime? expiresAt,
  DateTime? revokedAt,
  DateTime? lastUsedAt,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The key's public id, the middle part of the presented key (final). |
| `accountId` | `String` | The account the key authenticates as (final). |
| `secretHash` | `String` | The SHA-256 hash of the secret, hex-encoded (final). |
| `roles` | `List<String>` | The roles the key is scoped to, or empty for the account's roles (final). |
| `label` | `String` | A label saying what the key is for (final). |
| `createdAt` | `DateTime` | When the key was issued (final). |
| `expiresAt` | `DateTime?` | When the key stops working by itself, or `null` for never (final). |
| `revokedAt` | `DateTime?` | When the key was revoked, or `null` (final). |
| `lastUsedAt` | `DateTime?` | When the key last authenticated a request, recorded at most once a minute, or `null` (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isLiveAt` | `bool isLiveAt(DateTime now)` | Whether the key authenticates at `now`: not revoked, and not expired. |
| `copyWith` | `TomApiKey copyWith({DateTime? expiresAt, DateTime? revokedAt, DateTime? lastUsedAt})` | This record with the given fields replaced; a field left `null` keeps its value. |

### TomIssuedApiKey

A key as issued: the record, and the one time the full key is visible.

- **Extends:** none

#### Constructors

```dart
const TomIssuedApiKey(TomApiKey record, String value)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `record` | `TomApiKey` | The stored record (final). |
| `value` | `String` | The key to hand over — `tomk.<keyId>.<secret>`. Stored nowhere (final). |

### TomApiKeyIdentity

The service account and key a request authenticated with, put in the request
zone by `tomDefaultAuthenticationMiddleware` — what a rate limit keyed per API
key reads.

- **Extends:** none

#### Constructors

```dart
const TomApiKeyIdentity(String keyId, String accountId)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `keyId` | `String` | The key's id (final). |
| `accountId` | `String` | The account's id (final). |

### TomApiKeyStore

Where service accounts and key records live.

- **Extends:** none (abstract)

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `saveAccount` | `Future<void> saveAccount(TomServiceAccount account)` | Stores `account`, replacing one with its id. |
| `findAccount` | `Future<TomServiceAccount?> findAccount(String id)` | The account `id`, or `null`. |
| `accounts` | `Future<List<TomServiceAccount>> accounts()` | Every account. |
| `saveKey` | `Future<void> saveKey(TomApiKey key)` | Stores `key`, replacing one with its id. |
| `findKey` | `Future<TomApiKey?> findKey(String id)` | The key `id`, or `null`. |
| `keysOf` | `Future<List<TomApiKey>> keysOf(String accountId)` | The keys of account `accountId`, live or not. |
| `touch` | `Future<void> touch(String keyId, DateTime at)` | Records that the key was used `at` — that field only, never a whole-record write, so a node's cached copy cannot restore a revocation another node made. |

### TomMemoryApiKeyStore

The default store: maps in this process. Right for a single node and for tests;
a cluster shares a store, or each node would know only the keys issued on it.

- **Implements:** `TomApiKeyStore`

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `saveAccount` | `Future<void> saveAccount(TomServiceAccount account)` | *(override)* |
| `findAccount` | `Future<TomServiceAccount?> findAccount(String id)` | *(override)* |
| `accounts` | `Future<List<TomServiceAccount>> accounts()` | *(override)* |
| `saveKey` | `Future<void> saveKey(TomApiKey key)` | *(override)* |
| `findKey` | `Future<TomApiKey?> findKey(String id)` | *(override)* |
| `keysOf` | `Future<List<TomApiKey>> keysOf(String accountId)` | *(override)* |
| `touch` | `Future<void> touch(String keyId, DateTime at)` | *(override)* |

### TomApiKeys

Issues, rotates, revokes and checks API keys.

- **Extends:** none

#### Constructors

```dart
TomApiKeys({required TomApiKeyStore store, DateTime Function()? clock, Random? random})
```

`clock` and `random` are injectable for tests; the defaults are `DateTime.now`
and `Random.secure()`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `header` | `static const String` | `'x-api-key'` — the request header a key is presented in. |
| `prefix` | `static const String` | `'tomk'` — the prefix of every key, which tells a key from any other secret. |
| `lookupCacheName` | `static const String` | `'tom.apiKeys'` — the cache the keys a node has looked up are held in. |
| `lookupCacheSeconds` | `static const int` | `60` — how long a looked-up key stays cached on a node at most. |
| `touchInterval` | `static const Duration` | One minute — how often a key's `lastUsedAt` is written, at most. |
| `current` | `static TomApiKeys?` | *(getter)* The installed service, or `null` — a server with none installed reads no `X-API-Key` header. |
| `store` | `TomApiKeyStore` | Where the accounts and keys live (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomApiKeys keys)` | Installs `keys` as the service the request pipeline authenticates with, and registers the node's lookup cache. |
| `reset` | `static void reset()` | Uninstalls the service and drops the lookup cache. Test-support, and a server's shutdown. |
| `hashSecret` | `static String hashSecret(String secret)` | The hex SHA-256 of `secret` — what a store keeps in place of it. |
| `saveAccount` | `Future<void> saveAccount(TomServiceAccount account)` | Stores `account`, replacing one with its id. A change to its roles or to `disabled` takes effect on the next request. |
| `issue` | `Future<TomIssuedApiKey> issue(String accountId, {List<String> roles = const [], String label = '', Duration? expiresIn})` | Issues a key for `accountId`, scoped to `roles` (empty for the account's), expiring after `expiresIn` (never when `null`). The key id is 8 random bytes in hex, the secret 32 random bytes base64url-encoded. Throws `api_key.issue.unknown_account` and `api_key.issue.role_not_held`. |
| `rotate` | `Future<TomIssuedApiKey> rotate(String keyId, {Duration overlap = Duration.zero, Duration? expiresIn})` | Issues a successor to `keyId` with the same account, roles and label, and ends the old key after `overlap` — at once by default, so a rotation revokes the old key. A non-zero overlap sets the old key's expiry to the earlier of its own and `now + overlap`. Drops the old key from the lookup cache. Throws `api_key.rotate.unknown_key`. |
| `revoke` | `Future<void> revoke(String keyId)` | Revokes `keyId` at once — a key already revoked keeps its first revocation time — and drops it from the lookup cache. Throws `api_key.revoke.unknown_key`. |
| `keysOf` | `Future<List<TomApiKey>> keysOf(String accountId)` | The keys of `accountId`, live or not — never their secrets. |
| `authenticate` | `Future<(TomPrincipal, TomApiKeyIdentity)?> authenticate(String presented)` | The principal `presented` authenticates as, with its key's identity, or `null`. `null` for every reason alike — malformed, unknown, wrong secret, revoked, expired, account disabled or gone — with the reason logged and never the key; the hash is compared in constant time. The principal is authenticated, named `service:<accountId>`, carries the key's roles intersected with the account's (the account's when the key has none), the account's tenant and organization, and `{serviceAccount, apiKey}` as its context. Records `lastUsedAt` at most once per `touchInterval`. |

The lookup cache is `TomCache`'s, registered by `install`: a key record read
from the store is kept there for at most `lookupCacheSeconds`, and `rotate` and
`revoke` drop it through `TomCacheInvalidator.invalidateCacheEntry`, which a
shared invalidation channel carries to every node.

### TomSqlApiKeyStore

A `TomApiKeyStore` whose accounts and keys are rows of two framework tables in a
`TomDataSource` every node shares. A write replaces the row whole
(`TomFrameworkTable.replaceRow`).
In `authentication/sql_api_key_store.dart`.

- **Implements:** `TomApiKeyStore`, `TomTenantData`

#### Constructors

```dart
TomSqlApiKeyStore(
  TomDataSource datasource, {
  String accountTable = defaultServiceAccountTable,
  String keyTable = defaultApiKeyTable,
  bool createSchema = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `datasource` | `TomDataSource` | The data source holding both tables (final). |
| `accountTable` | `String` | The service-account table's name (final). |
| `keyTable` | `String` | The API-key table's name (final). |
| `createSchema` | `bool` | Whether the store creates its tables on first use; `false` when a migration creates them (final). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `ensureSchema` | `Future<void> ensureSchema()` | Creates both tables when `createSchema` asks for it; once per store. Called by every operation. |
| `saveAccount` | `Future<void> saveAccount(TomServiceAccount account)` | *(override)* `REPLACE` of the account row; roles stored as a JSON array. |
| `findAccount` | `Future<TomServiceAccount?> findAccount(String id)` | *(override)* |
| `accounts` | `Future<List<TomServiceAccount>> accounts()` | *(override)* In id order. |
| `saveKey` | `Future<void> saveKey(TomApiKey key)` | *(override)* `REPLACE` of the key row. |
| `findKey` | `Future<TomApiKey?> findKey(String id)` | *(override)* |
| `keysOf` | `Future<List<TomApiKey>> keysOf(String accountId)` | *(override)* In issue order. |
| `touch` | `Future<void> touch(String keyId, DateTime at)` | *(override)* An `UPDATE` of `last_used_at` alone. |
| `deleteAll` | `Future<void> deleteAll()` | Deletes every account and key. Test-support. |
| `purgeTenant` | `Future<int> purgeTenant(String tenant)` | *(TomTenantData)* Deletes the keys of the tenant's service accounts, then the accounts — what `TomTenancy.purgeTenant` calls. Answers how many rows were deleted. |

### TomServiceAccountRow

One `tom_service_account` row, as `TomSqlApiKeyStore` reads it back —
reflected, `@TomDbTable`-mapped, and internal to the store.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `id` | `String` | `id` | The account's id. |
| `name` | `String` | `name` | Its name. |
| `roles` | `String` | `roles` | Its roles, a JSON array. |
| `tenant` | `String?` | `tenant` | Its tenant, or `null`. |
| `organization` | `String?` | `organization` | Its organization, or `null`. |
| `disabled` | `bool` | `disabled` | Whether it is disabled. |

### TomApiKeyRow

One `tom_api_key` row, as `TomSqlApiKeyStore` reads it back — reflected,
`@TomDbTable`-mapped, and internal to the store. The instants are `String`
fields read back through `parseSqlInstant`.

#### Properties

| Property | Type | Column | Description |
| --- | --- | --- | --- |
| `id` | `String` | `id` | The key's id. |
| `accountId` | `String` | `account_id` | The account it authenticates as. |
| `secretHash` | `String` | `secret_hash` | The hex SHA-256 of its secret. |
| `roles` | `String` | `roles` | Its roles, a JSON array. |
| `label` | `String` | `label` | Its label. |
| `createdAt` | `String` | `created_at` | When it was issued, as the stored text. |
| `expiresAt` | `String?` | `expires_at` | When it expires, or `null`. |
| `revokedAt` | `String?` | `revoked_at` | When it was revoked, or `null`. |
| `lastUsedAt` | `String?` | `last_used_at` | When it last authenticated a request, or `null`. |

### TomSessionCookie

The session cookies and their CSRF check. A cookie travels with every request
the browser sends to the server — including one a hostile page triggers — so a
request authenticated by the cookie is held to a CSRF check before it may
change anything. In `authentication/session_cookie.dart`.

| Cookie | Holds | Attributes |
| --- | --- | --- |
| `name` (`tom_session`) | the access token | `HttpOnly; Secure; SameSite=Strict; Path=/` |
| `csrfCookieName` (`tom_csrf`) | a random CSRF token | `Secure; SameSite=Strict; Path=/` — readable by the page, which copies it into `csrfHeader` |

`Secure`, `SameSite`, `Path` and `Domain` are configured once and apply to both.

- **Kind:** final class.
- **Extends:** none

#### Constructors

```dart
const TomSessionCookie({
  String name = 'tom_session',
  String csrfCookieName = 'tom_csrf',
  String csrfHeader = 'X-CSRF-Token',
  String path = '/',
  String? domain,
  TomSameSite sameSite = TomSameSite.strict,
  bool secure = true,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The cookie holding the access token (final). |
| `csrfCookieName` | `String` | The cookie holding the CSRF token (final). |
| `csrfHeader` | `String` | The request header the CSRF token is echoed in (final). |
| `path` | `String` | The `Path` of both cookies (final). |
| `domain` | `String?` | The `Domain` of both cookies, or `null` for the host alone (final). |
| `sameSite` | `TomSameSite` | The `SameSite` of both cookies (final). |
| `secure` | `bool` | Whether both cookies are `Secure`, sent over HTTPS only (final). |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `String` | `'sessionCookie'`, the configuration key `configure` reads (const). |
| `current` | `TomSessionCookie?` | The installed settings, or `null` when no request is authenticated by a cookie — the default; set by `configure`. |
| `sessionSecretCookieName` | `String` | `'tom_sid'` — the cookie holding a server-side session's secret (const). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `configure` | `static void configure(Object? config)` | Installs `current` from the `sessionCookie` map — `name`, `csrfCookieName`, `csrfHeader` (cookie or header tokens), `path` (starting with `/`), `domain` (a host name), `sameSite` (`Strict`, `Lax` or `None`, any case) and `secure`, each optional and defaulting as the constructor does. Throws `authentication.session_cookie.config.invalid` for a value that is not a map, an unknown key, a value of the wrong shape, or `SameSite=None` without `Secure`, before anything is applied. |
| `cookiesOf` | `static Map<String, String> cookiesOf(Request request)` | The cookies of `request`'s `Cookie` header, by name; empty without one. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `attach` | `Response attach(Response response, String accessToken, {Duration? maxAge})` | `response` setting the session cookie to `accessToken` and the CSRF cookie to a fresh random token (32 bytes, base64url), both expiring after `maxAge` — a browser session when `null`. Appends to the `Set-Cookie` headers the response carries. |
| `attachSession` | `Response attachSession(Response response, String secret, {Duration? maxAge})` | `response` setting the server-side session's cookie `tom_sid` to `secret` (`HttpOnly`), at sign-in and step-up. |
| `sessionSecretOf` | `String? sessionSecretOf(Request request)` | The session secret `request` carries, or `null`. |
| `clear` | `Response clear(Response response)` | `response` deleting the session's cookies (`Max-Age=0`) — a logout. |
| `tokenOf` | `String? tokenOf(Request request)` | The access token `request`'s session cookie holds, or `null`. |
| `checkCsrf` | `void checkCsrf(Request request)` | Throws `authentication.csrf.rejected` (`clientThrow: true`, its `reason` parameter `missing_token`, `token_mismatch` or `foreign_origin`) unless the cookie-authenticated `request` passes the double-submit check: the `csrfHeader` value equal to the CSRF cookie, compared in constant time, and an `Origin`, when present, that is the server's own or one `TomCors.current` admits. A safe method — `GET`, `HEAD`, `OPTIONS`, `TRACE` — always passes. |

### TomSameSite

The `SameSite` attribute of the session cookies.

| Value | Meaning |
| --- | --- |
| `strict` | Sent only on requests from the server's own site — the default. |
| `lax` | Also sent on top-level navigations from other sites. |
| `none` | Sent on every request; requires `Secure`. |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `attribute` | `String` | The attribute value as written in `Set-Cookie`: `Strict`, `Lax`, `None`. |

### TomSessionCookieException

Thrown when the session-cookie settings cannot be applied, and when a
cookie-authenticated request fails the CSRF check.

| Key | Meaning |
| --- | --- |
| `authentication.session_cookie.config.invalid` | The `sessionCookie` configuration has a value of the wrong shape; thrown by `TomSessionCookie.configure`. |
| `authentication.csrf.rejected` | A cookie-authenticated request with an unsafe method failed the CSRF check; thrown by `TomSessionCookie.checkCsrf` and answered `403` by the server's authentication middleware. |

- **Extends:** `TomServerException`

#### Constructors

```dart
TomSessionCookieException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  bool clientThrow = true,
})
```

### TomKeyRecoveryCodes

The key-recovery one-time passwords of a holder of the tenant's key right: a
set stored hashed like `TomRecoveryCodes`, under the enrolment type
`key_recovery_code`, each good for one use, the whole set revoked at once
when the holder loses the right. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | `'key_recovery_code'` — the enrolment type of the set. |
| `globalSettingCount` | `int` | How many codes a set holds. Defaults to `10`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `regenerate` | `static Future<List<String>> regenerate(Tom2FAContext context)` | A fresh set in place of any held before; the codes in plain text, this once. |
| `remaining` | `static Future<int> remaining(Tom2FAContext context)` | How many unused codes the principal holds. |
| `consume` | `static Future<bool> consume(Tom2FAContext context, String submitted)` | Whether `submitted` is one of the unused codes; a match is spent. |
| `revoke` | `static Future<void> revoke(Tom2FAContext context)` | Removes the whole set. |

### TomOneTimeCodeSet

A user's set of one-time codes, stored as their SHA-256 hashes in the
`Tom2FAEnrolmentStore` as the single enrolment of `mechanismType` — the
storage of `TomRecoveryCodes` and `TomKeyRecoveryCodes`.

#### Constructors

```dart
TomOneTimeCodeSet(String mechanismType, {int count = 10})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `mechanismType` | `String` | The enrolment type (and id) the set is stored under (final). |
| `count` | `int` | How many codes a set holds. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `codeHashesKey` | `String` | `'codeHashes'` — the hash list in `Tom2FAEnrolment.secretData`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `hash` | `static String hash(String code)` | SHA-256, hex, of `normalise(code)`. |
| `normalise` | `static String normalise(String code)` | Upper case, without spaces and hyphens. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `regenerate` | `Future<List<String>> regenerate(Tom2FAContext context)` | `count` fresh codes (`ABCD-EFGH-IJKL-MNOP`, 80 random bits) in place of the set; `login.error.2fa.no-enrolment-store` without a store. |
| `remaining` | `Future<int> remaining(Tom2FAContext context)` | How many unused codes the principal holds. |
| `revoke` | `Future<void> revoke(Tom2FAContext context)` | Removes the whole set. |
| `consume` | `Future<bool> consume(Tom2FAContext context, String submitted)` | Whether `submitted` is an unused code; a match is removed. Serialised per account and set in this process. |

### TomSessionEndCause

Why a session ended — the values Tom UAM's `SessionEndCause` carries.

| Value | Meaning |
| --- | --- |
| `signOut` | The user signed out, "sign out everywhere" included. |
| `idleTimeout` | The idle limit passed. |
| `absoluteTimeout` | The absolute limit passed. |
| `revoked` | Ended from the session list, by its user or an administrator. |
| `frozen` | The account was frozen. |
| `deleted` | The account was deleted. |
| `suspended` | The tenant or the account was suspended. |
| `restored` | The tenant or the account was restored. |
| `refreshReuse` | A used refresh token was presented again. |
| `signInPolicy` | A sign-in policy ended it. |
| `keyCompromised` | A key it depended on was reported compromised. |
| `tenantKeyChanged` | The tenant's own key was renewed, the emergency key set, or the tenant went back to its own key. |
| `providerLogout` | The external identity provider signed the user out. |
| `concurrentLimit` | The application's concurrent-session limit ended the oldest session. |
| `clientRemoved` | The application was disabled or removed. |
| `passwordChanged` | The password was changed. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `tryParse` | `static TomSessionEndCause? tryParse(String? name)` | The cause named `name`, or `null`. |

### TomSessionKind

What a session may do.

| Value | Meaning |
| --- | --- |
| `interactive` | An ordinary sign-in: every operation its grants allow. |
| `keyRecovery` | A key-recovery sign-in: only the operations `TomSessionKinds` allows it, signed by a key of its own, never renewed, never single sign-on. |
| `breakGlass` | Break-glass access the application opens: only the operations `TomSessionKinds` allows it, no sign-in callout. |
| `accountRecovery` | An account-recovery sign-in: only the operations `TomSessionKinds` allows it, no sign-in callout. |
| `setup` | An installation-setup sign-in: only the operations `TomSessionKinds` allows it, no sign-in callout. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `parse` | `static TomSessionKind parse(String? name)` | The kind named `name`, `interactive` when unknown. |

### TomSessionClaims

The claims a session puts into its tokens. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `sid` | `String` | `'sid'` — the session's opaque id. |
| `authTime` | `String` | `'auth_time'` — when the user last authenticated, seconds since the epoch. |
| `acr` | `String` | `'acr'` — the authentication context class. |
| `amr` | `String` | `'amr'` — the authentication methods references (RFC 8176). |
| `kind` | `String` | `'skind'` — the session kind, when not interactive. |
| `stepUpSession` | `String` | `'stepup_sid'` — the session an interim step-up token belongs to. |

### TomAcr

The authentication context classes the framework assigns. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `singleFactor` | `String` | `'urn:tom:acr:1fa'`. |
| `multiFactor` | `String` | `'urn:tom:acr:2fa'`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `rank` | `static int rank(String? acr)` | `2` for multi-factor, `1` for single-factor, `0` for a class the framework does not know. |

### TomAmr

The authentication methods references (RFC 8176) the framework writes. Not
constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `password` | `String` | `'pwd'`. |
| `oneTimePassword` | `String` | `'otp'`. |
| `hardwareKey` | `String` | `'hwk'` — a passkey, a security key, a device key. |
| `sms` | `String` | `'sms'`. |
| `federated` | `String` | `'fed'` — a sign-in from another identity provider. |
| `multiFactor` | `String` | `'mfa'`. |
| `phishingResistantMechanisms` | `Set<String>` | The second-factor mechanisms that are phishing-resistant (`webauthn`, `passkey`), whose reference is `hwk`; settable. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `forSecondFactor` | `static String forSecondFactor(String type)` | The reference of a second-factor mechanism: `hwk` for `webauthn` and `passkey`, `sms` for `sms`, `otp` otherwise. |

### TomSessionLimits

An idle and an absolute limit.

#### Constructors

```dart
const TomSessionLimits({required Duration idle, required Duration absolute})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `idle` | `Duration` | How long the session may go unused (final). |
| `absolute` | `Duration` | How long it may last at most (final). |

### TomSessionSettings

The limits of ordinary, administrator and stay-signed-in sessions.

#### Constructors

```dart
const TomSessionSettings({
  TomSessionLimits limits = const TomSessionLimits(idle: Duration(minutes: 30), absolute: Duration(hours: 12)),
  TomSessionLimits administratorLimits = const TomSessionLimits(idle: Duration(minutes: 15), absolute: Duration(hours: 8)),
  TomSessionLimits staySignedInLimits = const TomSessionLimits(idle: Duration(days: 14), absolute: Duration(days: 30)),
})
factory TomSessionSettings.fromConfiguration(Object? config)
```

`fromConfiguration` reads the `sessions` key's map: `idleMinutes`,
`absoluteHours`, `administratorIdleMinutes`, `administratorAbsoluteHours`,
`staySignedInIdleDays`, `staySignedInAbsoluteDays`; a value that is no
positive number is refused (`session.config.invalid`).

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `limits` | `TomSessionLimits` | An ordinary session's (final). |
| `administratorLimits` | `TomSessionLimits` | An administrator's session's, and every key-recovery session's (final). |
| `staySignedInLimits` | `TomSessionLimits` | A session the user asked to stay signed in (final). |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `configurationKey` | `String` | `'sessions'`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `limitsFor` | `TomSessionLimits limitsFor({required TomSessionKind kind, required bool administrator, required bool staySignedIn})` | The administrator limits for an administrator or a key-recovery session, else the stay-signed-in or the ordinary limits. |

### TomSessionException

A session failure: `session.unknown`, `session.ended`,
`session.refresh.invalid`, `session.refresh.reused`,
`session.refresh.key_mismatch`, `session.single_sign_on.refused`,
`session.config.invalid`.

#### Constructors

```dart
TomSessionException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
  bool clientThrow = true,
})
```

### TomSessionRecord

What the server knows of one sign-in. Mutable like a row; a store keeps its
own `copy`.

#### Constructors

```dart
TomSessionRecord({
  required String id,
  required String? tenant,
  required String username,
  required TomSessionKind kind,
  required List<String> methods,
  required String acr,
  required DateTime authTime,
  required Duration idleLimit,
  required Duration absoluteLimit,
  required DateTime createdAt,
  required DateTime lastSeenAt,
  bool administrator = false,
  bool staySignedIn = false,
  DateTime? secondFactorAt,
  String? stepUpMethod,
  String? client,
  String? device,
  String? actingFor,
  String? parent,
  String? application,
  String? samlSessionIndex,
  String? secretHash,
  String? refreshFamily,
  int refreshGeneration = 0,
  String? refreshHash,
  String? refreshKeyThumbprint,
  String? address,
  Map<String, Object?>? calloutClaims,
  DateTime? endedAt,
  TomSessionEndCause? endCause,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | The opaque session id: the `sid` of its tokens and of the ID and logout tokens (final). |
| `tenant` | `String?` | The tenant, `null` without tenancy (final). |
| `username` | `String` | The user (final). |
| `kind` | `TomSessionKind` | What the session may do (final). |
| `administrator` | `bool` | An administrator's session. |
| `staySignedIn` | `bool` | The user asked to stay signed in. |
| `methods` | `List<String>` | How the user authenticated (`amr`). |
| `acr` | `String` | The authentication context class. |
| `authTime` | `DateTime` | When the user last authenticated: sign-in and each step-up. |
| `secondFactorAt` | `DateTime?` | When a second factor was last proved. |
| `stepUpMethod` | `String?` | The method that met the last step-up. |
| `client` | `String?` | The client signed in from. |
| `device` | `String?` | The device signed in from. |
| `actingFor` | `String?` | The principal acted for. |
| `parent` | `String?` | For an application session: the session it runs under. |
| `application` | `String?` | For an application session: the application. |
| `samlSessionIndex` | `String?` | The SAML session index of a SAML sign-on. |
| `secretHash` | `String?` | The SHA-256 of the cookie secret, hex; `null` once ended. |
| `refreshFamily` | `String?` | The refresh-token family; `null` for a session not renewed. |
| `refreshGeneration` | `int` | The generation of the family's live token. |
| `refreshHash` | `String?` | The SHA-256 of the family's live token. |
| `refreshKeyThumbprint` | `String?` | The DPoP key thumbprint the family is bound to, kept across rotations. |
| `address` | `String?` | The client address the sign-in policies last decided for; `null` when unknown. |
| `calloutClaims` | `Map<String, Object?>?` | The claims of the last callout's answer, which a refreshed token carries without a new callout. |
| `idleLimit` | `Duration` | How long it may go unused. |
| `absoluteLimit` | `Duration` | How long it may last. |
| `createdAt` | `DateTime` | When it was opened (final). |
| `lastSeenAt` | `DateTime` | When it was last used. |
| `endedAt` | `DateTime?` | When it ended. |
| `endCause` | `TomSessionEndCause?` | Why it ended. |
| `isEnded` | `bool` | Whether it ended (getter). |
| `isApplicationSession` | `bool` | Whether it runs under a `parent` (getter). |
| `idleExpiresAt` | `DateTime` | `lastSeenAt` plus `idleLimit` (getter). |
| `absoluteExpiresAt` | `DateTime` | `createdAt` plus `absoluteLimit` (getter). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `limitPassedAt` | `TomSessionEndCause? limitPassedAt(DateTime now)` | `absoluteTimeout` or `idleTimeout` when that limit passed at `now`, else `null`. |
| `copy` | `TomSessionRecord copy()` | A copy. |
| `toString` | `String toString()` | The id, kind, user, tenant and end — never a secret. |

### TomSessionStore

Where session records live. Every call names the tenant; a store of tenant
tables reads and writes in that tenant's place.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `insert` | `Future<void> insert(TomSessionRecord record)` | Stores a new record. |
| `update` | `Future<void> update(TomSessionRecord record)` | Replaces the stored record of its id. |
| `rotateRefresh` | `Future<bool> rotateRefresh(TomSessionRecord record, int expectedGeneration)` | Replaces it only while its refresh generation is still `expectedGeneration`; whether it did. |
| `read` | `Future<TomSessionRecord?> read(String? tenant, String id)` | The record `id`, or `null`. |
| `readBySecretHash` | `Future<TomSessionRecord?> readBySecretHash(String? tenant, String secretHash)` | The record of a cookie secret's hash. |
| `readByRefreshFamily` | `Future<TomSessionRecord?> readByRefreshFamily(String? tenant, String family)` | The record holding a refresh family. |
| `list` | `Future<List<TomSessionRecord>> list(String? tenant, {String? username, String? parent, String? application, bool includeEnded = false})` | The live records, narrowed; with `includeEnded` the ended ones too; oldest first. |

### TomMemorySessionStore

`TomSessionStore` in memory: one process, and tests. Implements every method of
`TomSessionStore`: `insert`, `update`, `rotateRefresh`, `read`,
`readBySecretHash`, `readByRefreshFamily`, `list`.

### TomOpenedSession

A session just opened or stepped up, with the secrets that exist in plain text
only now.

#### Constructors

```dart
const TomOpenedSession(TomSessionRecord session, String secret, String? refreshToken)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `session` | `TomSessionRecord` | The record (final). |
| `secret` | `String` | The cookie secret (final). |
| `refreshToken` | `String?` | The refresh token; `null` for a session not renewed (final). |

### TomRefreshedSession

A refresh token rotated.

#### Constructors

```dart
const TomRefreshedSession(TomSessionRecord session, String refreshToken)
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `session` | `TomSessionRecord` | The record (final). |
| `refreshToken` | `String` | The family's next token; the one presented is spent (final). |

### TomRefreshReuseGrace

```dart
typedef TomRefreshReuseGrace = Future<String?> Function(TomSessionRecord record, String presented);
```

Asked by `TomSessions.refresh` for the token of the generation just before the
current one: the token it was rotated to, when that reuse is forgiven, or
`null` to end the family as a reuse. In `authentication/sessions.dart`.

### TomSessionEnded

A session that ended, handed to the `TomLogoutTokenDelivery`: the session and
exactly the application sessions that ended with it. An application session
that ended alone is its own `session` and its only application session.

#### Constructors

```dart
const TomSessionEnded({
  required TomSessionRecord session,
  required List<TomSessionRecord> applicationSessions,
  required TomSessionEndCause cause,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `session` | `TomSessionRecord` | The session that ended (final). |
| `applicationSessions` | `List<TomSessionRecord>` | The application sessions that ended with it (final). |
| `cause` | `TomSessionEndCause` | Why (final). |
| `applications` | `Set<String>` | The applications to tell (getter). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `logoutTokenClaims` | `static Map<String, Object?> logoutTokenClaims(TomSessionRecord applicationSession, {required String issuer, DateTime? now})` | The claims of an OpenID Connect back-channel logout token for one application session: `iss`, `aud` (the application), `iat`, `jti`, `sub`, the opaque `sid` and the logout event. The caller signs it. |

### TomLogoutTokenDelivery

Where the end of a session is handed on to the applications.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `deliver` | `Future<void> deliver(TomSessionEnded ended)` | Delivers it. A failure is logged; the session stays ended. |

### TomSessions

The installation's sessions: opens, renews, steps up, lists and ends them.
Installed once; `TomAuthenticationServer` then opens a session for every
completed sign-in.

#### Constructors

```dart
TomSessions({
  required TomSessionStore store,
  TomSessionSettings settings = const TomSessionSettings(),
  TomLogoutTokenDelivery? delivery,
  int? Function(String application)? applicationSessionLimit,
  DateTime Function()? clock,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `store` | `TomSessionStore` | The records (final). |
| `settings` | `TomSessionSettings` | The limits (final). |
| `delivery` | `TomLogoutTokenDelivery?` | Where ends are handed on (final). |
| `applicationSessionLimit` | `int? Function(String application)?` | An application's concurrent-session limit per user (final). |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `current` | `TomSessions?` | The installed sessions, or `null` when the server keeps none. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `install` | `static void install(TomSessions sessions)` | Installs them. |
| `reset` | `static void reset()` | Removes them. Test support. |
| `hashOf` | `static String hashOf(String secret)` | SHA-256, hex: how secrets and refresh tokens are kept. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `open` | `Future<TomOpenedSession> open({required String username, List<String> methods = const [TomAmr.password], String acr = TomAcr.singleFactor, bool secondFactor = false, TomSessionKind kind = TomSessionKind.interactive, bool administrator = false, bool staySignedIn = false, String? client, String? device, String? actingFor, bool refresh = true, String? refreshKeyThumbprint, String? address, Map<String, Object?>? calloutClaims})` | Opens a session in the tenant in context; a refresh family unless `refresh` is false or it is a key-recovery session, bound to `refreshKeyThumbprint` when given; `address` the client address the sign-in policies decided for, `calloutClaims` the sign-in callout's claims. |
| `openApplicationSession` | `Future<TomOpenedSession> openApplicationSession({required String parent, required String application, String? samlSessionIndex, String? refreshKeyThumbprint, Map<String, Object?>? calloutClaims})` | An application session under the live `parent`, with its own `sid` and family and the owner's address; `calloutClaims` the token-issuance callout's claims its refreshed tokens carry. Over the application's limit the user's oldest one ends (`concurrentLimit`). `session.single_sign_on.refused` under any but an interactive session. |
| `noteAddress` | `Future<void> noteAddress(String id, String? address)` | Records the address the sign-in policies last decided for on session `id`; nothing for an unknown session or an unchanged address. |
| `setCalloutClaims` | `Future<void> setCalloutClaims(String id, Map<String, Object?>? claims)` | Replaces the session's callout claims with the last callout's answer. |
| `requireLive` | `Future<TomSessionRecord> requireLive(String id)` | The live session; a session past a limit is ended with that cause. `session.unknown`, `session.ended`. |
| `bySecret` | `Future<TomSessionRecord> bySecret(String secret)` | The live session of a cookie secret, marked used. |
| `touch` | `Future<TomSessionRecord> touch(String id)` | Marks the live session used now. |
| `stepUp` | `Future<TomOpenedSession> stepUp(String id, {required String method, String acr = TomAcr.multiFactor})` | `auth_time` and the second factor become now, the class `acr`, `method` is recorded and added to `methods`, the cookie secret is replaced; the `sid` stays. |
| `liveByRefreshToken` | `Future<TomSessionRecord?> liveByRefreshToken(String refreshToken)` | The live session whose family's current token is `refreshToken`, or `null` (spent, unknown, ended, past a limit); reads only. |
| `endByRefreshToken` | `Future<bool> endByRefreshToken(String refreshToken, TomSessionEndCause cause)` | Ends the session holding the family of `refreshToken` (current or spent); whether a live session ended. |
| `refresh` | `Future<TomRefreshedSession> refresh(String refreshToken, {String? keyThumbprint, TomRefreshReuseGrace? reuseGrace})` | Rotates the family: the next token, the presented one spent. A reused token ends the session (`refreshReuse`) and throws `session.refresh.reused`, unless it is the generation just before the current one and `reuseGrace` answers its successor, which is answered instead; a bound family needs its thumbprint (`session.refresh.key_mismatch`); else `session.refresh.invalid` or `session.ended`. |
| `end` | `Future<void> end(String id, TomSessionEndCause cause)` | Ends it with its application sessions, records the cause, clears the secrets, ends its tokens on every node (`TomCacheInvalidator.endSession`) and its session key, and hands it to `delivery`. |
| `endAllFor` | `Future<int> endAllFor(String username, TomSessionEndCause cause)` | Ends every live session of the user in the tenant in context; how many. |
| `endAllForTenant` | `Future<int> endAllForTenant(String tenant, TomSessionEndCause cause)` | Ends every live session of the tenant and revokes every token of it issued until now on every node (`TomCacheInvalidator.revokeTenant`); how many sessions. |
| `endApplication` | `Future<int> endApplication(String application, {TomSessionEndCause cause = TomSessionEndCause.clientRemoved})` | Ends every application session of the application, each handed on alone; how many. |
| `listFor` | `Future<List<TomSessionRecord>> listFor(String username, {bool includeEnded = false})` | The user's sessions in the tenant in context, oldest first. |

### TomStepUpRequiredException

The step-up demand, keyed `authentication.step_up.required`, its parameters the
`acr` and the `maxAge` (seconds) asked for.

#### Constructors

```dart
TomStepUpRequiredException({String? acr, Duration? maxAge})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `clientDetails` | `Map<String, Object?>` | *(override)* `acr` and `maxAge`, sent in the error envelope as `details` for the kernel's `TomStepUpDemand`. |
| `httpStatus` | `int` | *(override)* `403` — not `401`, which a client reads as an expired token to renew. |

### TomStepUp

The step-up check an operation runs on the caller's token. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `requiredKey` | `String` | `'authentication.step_up.required'`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `require` | `static void require({TomClientJwtToken? token, String? acr, Duration? maxAge, DateTime? now})` | Throws `TomStepUpRequiredException` unless the token (the request's by default) shows a class of at least `acr` (`TomAcr.rank`) and an `auth_time` within `maxAge`. |

### TomSessionKinds

The allow-list of operations of each session kind other than interactive. An
interactive session may call every operation, a session of a kind with no
allow-list none. Not constructible.

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `allow` | `static void allow(TomSessionKind kind, Iterable<String> operations)` | Allows `METHOD /route` (the route pattern), `* /route` for every method, a route ending in `/*` for every route below it. |
| `reset` | `static void reset()` | Forgets every allow-list. Test support. |
| `kindOf` | `static TomSessionKind kindOf(TomClientJwtToken? token)` | The kind of the token's session (`skind`). |
| `allows` | `static bool allows(TomClientJwtToken? token, String method, String route)` | Whether the token's session may call it; the endpoint pipeline answers a refusal as a denied request. |

### TomSignInStage

Where in a sign-in the decision point is asked. In
`authentication/sign_in_decisions.dart`.

| Value | Meaning |
| --- | --- |
| `signIn` | After the credential check, before the second factor. |
| `refresh` | At the renewal of a session by its refresh token. |
| `singleSignOn` | At a single sign-on from another address than the session's. |

### TomSignInAttempt

What the decision point is asked about. In
`authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSignInAttempt` | `const TomSignInAttempt({required TomSignInStage stage, required String username, TomPrincipal? principal, String? address, Request? request, TomSessionRecord? session, TomSessionKind kind = TomSessionKind.interactive, String? client, String? application})` | An attempt. |
| `stage` · `username` · `principal` · `address` · `request` · `session` · `kind` · `client` · `application` | `final` | Where it is asked, the account, the principal when known, the client address, the request (the policy reads the device from it), the session at a refresh or a single sign-on, the session kind, the client and the application. |
| `addressSignals` | `Future<TomAddressSignals?> addressSignals()` | The risk signals of `address` — its location (`TomIpLocations`) and the anonymizing-network list it is on (`TomAnonymizingNetworks`) — or `null` without an address. |

### TomSignInDecision

```dart
sealed class TomSignInDecision
```

The decision point's answer: `TomSignInAllowed`, `TomSignInBlocked` or
`TomSignInSecondFactorRequired`. In `authentication/sign_in_decisions.dart`.

### TomSignInAllowed

```dart
final class TomSignInAllowed extends TomSignInDecision
```

The sign-in goes on. In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSignInAllowed` | `const TomSignInAllowed({bool rememberedDevice = false})` | An allow. |
| `rememberedDevice` | `final bool rememberedDevice` | The device is remembered: the second factor the settings require is left out. |

### TomSignInBlocked

```dart
final class TomSignInBlocked extends TomSignInDecision
```

The sign-in is refused, `login.error.signin.blocked`. In
`authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSignInBlocked` | `const TomSignInBlocked(String reason)` | A block. |
| `reason` | `final String reason` | Why, for the audit trail; never shown. |

### TomSignInSecondFactorRequired

```dart
final class TomSignInSecondFactorRequired extends TomSignInDecision
```

The sign-in needs a second factor whatever the settings say and whether or
not the device is remembered. In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomSignInSecondFactorRequired` | `const TomSignInSecondFactorRequired({bool phishingResistant = false})` | A requirement. |
| `phishingResistant` | `final bool phishingResistant` | Only a phishing-resistant factor counts (`TomAmr.phishingResistantMechanisms`); a recovery code does not. |

### TomSignInPolicy

```dart
abstract interface class TomSignInPolicy
```

The decision point: the application's sign-in policies, installed as a bean.
In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `decide` | `Future<TomSignInDecision> decide(TomSignInAttempt attempt)` | The decision on `attempt`. |
| `resolve` | `static TomSignInPolicy? resolve()` | The installed policy, or `null`. |

### TomSignInPolicies

```dart
abstract final class TomSignInPolicies
```

How the framework asks the decision point and applies its answer. In
`authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `blockedAuditTarget` | `static const String blockedAuditTarget` | `signin.blocked`, the audit target of a block. |
| `isPhishingResistant` | `static bool isPhishingResistant(String mechanism)` | Whether `mechanism` is one of `TomAmr.phishingResistantMechanisms`. |
| `addressOf` | `static String? addressOf([Request? request])` | The client address of `request` (the current one by default) as the rate limits read it, or `null`. |
| `satisfies` | `static bool satisfies(TomSessionRecord session, TomSignInSecondFactorRequired requirement)` | Whether the session proved a second factor meeting the requirement (`hwk` for a phishing-resistant one). |
| `decide` | `static Future<TomSignInDecision> decide(TomSignInAttempt attempt)` | The decision: allowed with no policy installed; a block audited. |
| `checkSession` | `static Future<TomSignInDecision> checkSession(TomSessionRecord session, TomSignInStage stage, {Request? request, TomPrincipal? principal, TomSessions? sessions})` | The decision at a refresh or a single sign-on: allowed (also when a required factor is met, the address recorded), blocked, or the requirement the session does not meet. |
| `checkSingleSignOn` | `static Future<TomSignInDecision> checkSingleSignOn(String? sessionId, {Request? request, TomSessions? sessions})` | The decision at a single sign-on, asked only from another address than the session's. |

### TomIpLocationException

```dart
class TomIpLocationException extends TomServerException
```

An IP location database could not be read, or an address could not be
parsed: `ip_location.mmdb.invalid` (not a MaxMind DB, with `reason`),
`ip_location.mmdb.missing` (no file at `path`), `ip_location.address.invalid`
(text that is no IP address). In `authentication/ip_location.dart`.

### TomIpLocation

```dart
class TomIpLocation
```

Where an address is, as the database answers it; every field it does not
carry is `null`. In `authentication/ip_location.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomIpLocation` | `const TomIpLocation({String? countryCode, String? countryName, String? continentCode, String? subdivision, String? city, double? latitude, double? longitude, int? accuracyRadiusKm, String? timeZone})` | A location. |
| `fromRecord` | `factory TomIpLocation.fromRecord(Map<String, Object?> record)` | A location from a record of the GeoIP2 / DB-IP City layout (`country` — else `registered_country` —, `continent`, `subdivisions`, `city`, `location`), the English names. |
| `countryCode` · `countryName` · `continentCode` · `subdivision` · `city` | `final String?` | The ISO 3166-1 alpha-2 code, the country's name, the continent's code, the first subdivision's name, the city's name. |
| `latitude` · `longitude` | `final double?` | The approximate coordinates. |
| `accuracyRadiusKm` | `final int?` | The radius around them the address is likely within, in kilometres. |
| `timeZone` | `final String?` | The IANA time zone. |

### TomMmdbMetadata

```dart
class TomMmdbMetadata
```

The metadata of a MaxMind DB file. In `authentication/ip_location.dart`.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `nodeCount` | `int` | The nodes of the search tree. |
| `recordSize` | `int` | 24, 28 or 32 bits. |
| `ipVersion` | `int` | 4 or 6. |
| `databaseType` | `String` | e.g. `DBIP-City-Lite`. |
| `buildEpoch` | `DateTime` | When the database was built. |
| `languages` | `List<String>` | The languages of its names. |
| `description` | `Map<String, String>` | Its descriptions by language. |

### TomMmdbReader

```dart
class TomMmdbReader
```

A MaxMind DB file (format 2.0) in memory: the search tree over the address
bits (24-, 28- and 32-bit records; IPv4 under `::/96` of an IPv6 tree) and the
data section with every data type and pointers. In
`authentication/ip_location.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `fromBytes` | `factory TomMmdbReader.fromBytes(Uint8List bytes)` | Reads a whole file; `ip_location.mmdb.invalid` when it is none. |
| `open` | `static Future<TomMmdbReader> open(String path)` | Reads the file at `path`. |
| `metadata` | `final TomMmdbMetadata metadata` | Its metadata. |
| `lookup` | `Object? lookup(String address)` | The record held for an IPv4 or IPv6 address, or `null`; `ip_location.address.invalid` for text that is no address. |

### TomIpLocations

```dart
abstract interface class TomIpLocations
```

Where IP addresses are, as the installation answers it; a bean. In
`authentication/ip_location.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `locate` | `Future<TomIpLocation?> locate(String address)` | Where `address` is, or `null`. |
| `resolve` | `static TomIpLocations? resolve()` | The installed service, or `null`. |

### TomMmdbIpLocations

```dart
class TomMmdbIpLocations implements TomIpLocations
```

The reference: the MaxMind DB file at `path` (DB-IP Lite, or a replacement of
the same format) read into memory, no network call per lookup. At most every
`checkInterval` a lookup compares the file's modification time and size and
reads it again when either changed, so a replaced file is used without a
restart; a file that cannot be read again keeps the copy in memory, logged. In
`authentication/ip_location.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomMmdbIpLocations` | `TomMmdbIpLocations(String path, {Duration checkInterval = const Duration(seconds: 30)})` | Locations from the file at `path`. |
| `path` · `checkInterval` | `final` | The file, and how often a lookup checks it. |
| `metadata` | `TomMmdbMetadata? get metadata` | The metadata of the file in memory. |
| `reload` | `Future<void> reload()` | Reads the file now; `ip_location.mmdb.missing` or `ip_location.mmdb.invalid`. |
| `locate` | `Future<TomIpLocation?> locate(String address)` | *(override)* The location, the file read first when due. |

### TomAnonymizingNetworkKind

What kind of anonymizing network a list names. In
`authentication/anonymizing_networks.dart`.

| Value | Meaning |
| --- | --- |
| `tor` | Tor exit nodes. |
| `vpn` | VPN endpoints. |
| `proxy` | Open or commercial proxies (also what an unknown name parses as). |
| `hosting` | Hosting and data-centre ranges. |

- `static TomAnonymizingNetworkKind parse(String? name)` — the kind named `name`, `proxy` for an unknown one.

### TomAnonymizingNetworkSource

```dart
class TomAnonymizingNetworkSource
```

One list to fetch: `name`, `kind`, and the `uri` answering it as text — one
address or CIDR range per line, `#` starting a comment (the shape of the Tor
Project's bulk exit list). In `authentication/anonymizing_networks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomAnonymizingNetworkSource` | `const TomAnonymizingNetworkSource({required String name, required TomAnonymizingNetworkKind kind, required Uri uri})` | A source. |
| `name` · `kind` · `uri` | `final` | The list's name, what it names, where it is fetched from. |

### TomAnonymizingNetworkHit

```dart
class TomAnonymizingNetworkHit
```

An address found on a list. In `authentication/anonymizing_networks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomAnonymizingNetworkHit` | `const TomAnonymizingNetworkHit(String list, TomAnonymizingNetworkKind kind)` | A hit. |
| `list` · `kind` | `final` | The list's name and what it names. |

### TomAnonymizingNetworkList

```dart
class TomAnonymizingNetworkList
```

A list in memory: its ranges per address family, sorted and merged, looked up
by binary search; an IPv4-mapped IPv6 address is looked up as IPv4. In
`authentication/anonymizing_networks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `parse` | `factory TomAnonymizingNetworkList.parse(String name, TomAnonymizingNetworkKind kind, String text, {DateTime? fetchedAt})` | Parses one address or CIDR range per line, `#` comments; other lines skipped. |
| `name` · `kind` · `fetchedAt` · `entryCount` | `final` | The list's name, kind, when it was fetched, how many entries it was read from. |
| `contains` | `bool contains(String address)` | Whether `address` is on it. |

### TomAnonymizingNetworks

```dart
class TomAnonymizingNetworks
```

The installation's anonymizing-network lists; a bean. `refresh` fetches every
source through the outbound HTTP client (`TomResilientClient`, with the
installed proxy and address guard) and writes it to `store` under
`<prefix><name>.txt` with an index `<prefix>index.json` — once for the cluster,
by `refreshJobDefinition`; `import` writes a list obtained otherwise. Each node
holds the lists in memory and reads the store again at most every
`reloadInterval`. In `authentication/anonymizing_networks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomAnonymizingNetworks` | `TomAnonymizingNetworks({required TomBlobStore store, List<TomAnonymizingNetworkSource> sources = const [], http.Client? client, String prefix = 'anonymizing-networks/', Duration reloadInterval = const Duration(minutes: 10)})` | The lists of `sources`, kept in `store`. |
| `store` · `sources` · `prefix` · `reloadInterval` | `final` | The shared store, the lists to fetch, the key prefix, how often a node reads the store again. |
| `resolve` | `static TomAnonymizingNetworks? resolve()` | The installed lists, or `null`. |
| `lists` | `List<TomAnonymizingNetworkList> get lists` | The lists in this node's memory. |
| `lookup` | `Future<TomAnonymizingNetworkHit?> lookup(String address)` | The first list `address` is on, or `null`; the store read again when due (a store that does not answer keeps the lists, logged). |
| `isAnonymizing` | `Future<bool> isAnonymizing(String address)` | Whether it is on any list. |
| `load` | `Future<void> load()` | Reads every list of the store's index into memory. |
| `refresh` | `Future<Map<String, int>> refresh()` | Fetches every source and writes it; answers the entries per list written. A source that fails keeps what the store held. |
| `import` | `Future<int> import(String name, TomAnonymizingNetworkKind kind, String text)` | Writes a list to the store and into memory; answers its entries. |
| `refreshJobDefinition` | `TomJobDefinition refreshJobDefinition({String name = 'tom.authentication.anonymizing_networks.refresh', TomSchedule? schedule})` | A job running `refresh` (default every six hours) for a `TomScheduler`. |

### TomAddressSignals

```dart
class TomAddressSignals
```

The risk signals of an address for a sign-in policy: its location (the
installed `TomIpLocations`) and the list it is on (the installed
`TomAnonymizingNetworks`). In `authentication/anonymizing_networks.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomAddressSignals` | `const TomAddressSignals(String address, TomIpLocation? location, TomAnonymizingNetworkHit? anonymizing)` | The signals. |
| `address` · `location` · `anonymizing` | `final` | The address, where it is, the list it is on — `null` when no service is installed or nothing is known. |
| `of` | `static Future<TomAddressSignals> of(String address)` | Reads them from the installed services. |

### TomCalloutStage

Where a callout is asked. In `authentication/sign_in_decisions.dart`.

| Value | Meaning |
| --- | --- |
| `signIn` | After the second factor, before the session opens. |
| `tokenIssuance` | Before an application's tokens after a sign-in or a token exchange. |
| `organizationSwitch` | At a switch of the sign-in organization. |

### TomCalloutRequest

What the callouts are asked about. In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomCalloutRequest` | `const TomCalloutRequest({required TomCalloutStage stage, required String username, TomPrincipal? principal, String? organization, String? client, String? application, Set<String> scopes = const {}, String? address, TomSessionRecord? session, TomSessionKind kind = TomSessionKind.interactive})` | A request. |
| `stage` · `username` · `principal` · `organization` · `client` · `application` · `scopes` · `address` · `session` · `kind` | `final` | Where it is asked, the account, the principal when known, the organization, client and application the tokens are for, the scopes granted, the client address, the session when it exists, the session kind. |

### TomCalloutAnswer

```dart
sealed class TomCalloutAnswer
```

A callout's answer: `TomCalloutAllowed` or `TomCalloutDenied`. In
`authentication/sign_in_decisions.dart`.

### TomCalloutAllowed

```dart
final class TomCalloutAllowed extends TomCalloutAnswer
```

It goes on, the tokens carrying the claims. In
`authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomCalloutAllowed` | `const TomCalloutAllowed([Map<String, Object?> claims = const {}])` | An allow. |
| `claims` | `final Map<String, Object?> claims` | The claims, under the callouts' own namespace; a claim the server sets is never replaced. |

### TomCalloutDenied

```dart
final class TomCalloutDenied extends TomCalloutAnswer
```

It is refused: `login.error.signin.callout-denied`, or `access_denied` at the
token endpoint. In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `TomCalloutDenied` | `const TomCalloutDenied(String reason)` | A denial. |
| `reason` | `final String reason` | Why, for the audit trail. |

### TomSignInCallouts

```dart
abstract interface class TomSignInCallouts
```

The sign-in and token-issuance callouts, all of an application asked by one
call, installed as a bean. In `authentication/sign_in_decisions.dart`.

| Member | Signature | Description |
| --- | --- | --- |
| `ask` | `Future<TomCalloutAnswer> ask(TomCalloutRequest request)` | The answer to `request`. |
| `resolve` | `static TomSignInCallouts? resolve()` | The installed callouts, or `null`. |
| `deniedAuditTarget` | `static const String deniedAuditTarget` | `signin.calloutDenied`, the audit target of a denial. |
| `asksFor` | `static bool asksFor(TomSessionKind kind)` | Whether a session of `kind` asks callouts: an interactive one only. |
| `consult` | `static Future<Map<String, Object?>?> consult(TomCalloutRequest request, {required Never Function(TomCalloutDenied denial) onDenied})` | The claims of the answer, `null` with none installed or for a kind that asks none; a denial is audited and handed to `onDenied`, which throws the caller's refusal. |
| `merge` | `static Map<String, Object?> merge(Map<String, Object?> claims, Map<String, Object?>? callout)` | `claims` with the callout's claims added — those it does not set already. |

### TomSessionRow

A session as stored: a row of `tom_session`, a tenant table (`@tomReflector`,
`@TomTenantTable`, `@TomPrimaryReads`). The secrets are hashes;
`version` makes two rotations of one refresh token conflict.

#### Constructors

```dart
TomSessionRow({
  int id = -1,
  String tenantId = '',
  int version = 0,
  String sid = '',
  String username = '',
  String kind = '',
  bool administrator = false,
  bool staySignedIn = false,
  String methods = '',
  String acr = '',
  DateTime? authTime,
  DateTime? secondFactorAt,
  String? stepUpMethod,
  String? client,
  String? device,
  String? actingFor,
  String? parentSid,
  String? application,
  String? samlSessionIndex,
  String? secretHash,
  String? refreshFamily,
  int refreshGeneration = 0,
  String? refreshHash,
  String? refreshKeyThumbprint,
  int idleSeconds = 0,
  int absoluteSeconds = 0,
  DateTime? createdAt,
  DateTime? lastSeenAt,
  DateTime? endedAt,
  String? endCause,
  String? address,
  String? calloutClaims,
})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `int` | Surrogate key (`id`). |
| `tenantId` | `String` | `tenant_id`, filled by the repository. |
| `version` | `int` | `version`, the optimistic-locking version (`@TomVersion`). |
| `sid` | `String` | `sid`. |
| `username` | `String` | `username`. |
| `kind` | `String` | `kind`, `TomSessionKind.name`. |
| `administrator` | `bool` | `administrator`. |
| `staySignedIn` | `bool` | `stay_signed_in`. |
| `methods` | `String` | `methods`, comma-separated. |
| `acr` | `String` | `acr`. |
| `authTime` | `DateTime?` | `auth_time`. |
| `secondFactorAt` | `DateTime?` | `second_factor_at`. |
| `stepUpMethod` | `String?` | `step_up_method`. |
| `client` | `String?` | `client`. |
| `device` | `String?` | `device`. |
| `actingFor` | `String?` | `acting_for`. |
| `parentSid` | `String?` | `parent_sid`. |
| `application` | `String?` | `application`. |
| `samlSessionIndex` | `String?` | `saml_session_index`. |
| `secretHash` | `String?` | `secret_hash`. |
| `refreshFamily` | `String?` | `refresh_family`. |
| `refreshGeneration` | `int` | `refresh_generation`. |
| `refreshHash` | `String?` | `refresh_hash`. |
| `refreshKeyThumbprint` | `String?` | `refresh_jkt`. |
| `idleSeconds` | `int` | `idle_seconds`. |
| `absoluteSeconds` | `int` | `absolute_seconds`. |
| `createdAt` | `DateTime?` | `created_at`. |
| `lastSeenAt` | `DateTime?` | `last_seen_at`. |
| `endedAt` | `DateTime?` | `ended_at`. |
| `endCause` | `String?` | `end_cause`, `TomSessionEndCause.name`. |
| `address` | `String?` | `address`, the address the sign-in policies last decided for. |
| `calloutClaims` | `String?` | `callout_claims`, the last callout's claims as a JSON object. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `createTableSql` | `String` | The DDL as first shipped; the reference migration `[8]-create_tom_session.sql` reproduces it. |
| `addSignInStateSql` | `String` | The columns added since (`address`, `callout_claims`); the reference migration `[10]-add_tom_session_sign_in_state.sql` reproduces it, and a table made by `createTableSql` needs it too. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toRecord` | `TomSessionRecord toRecord(String? tenant)` | The record the row holds. |
| `take` | `void take(TomSessionRecord record)` | Takes the record's values, all but the surrogate key and the version. |

### TomSessionRowRepository

The repository for `TomSessionRow` (`TomSqlDatasourceRepository<TomSessionRow, int>`).

### TomSqlSessionStore

`TomSessionStore` over `tom_session`, read and written in each tenant's place
under the installed `TomTenancy`; `rotateRefresh` saves under the row's
version, and a conflict answers `false`. Implements `insert`, `update`,
`rotateRefresh`, `read`, `readBySecretHash`, `readByRefreshFamily` and `list`.

#### Constructors

```dart
TomSqlSessionStore([TomSessionRowRepository? repository])
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `repository` | `TomSessionRowRepository` | The repository (final). |

### TomKeyRecoveryCredential

What a key-recovery sign-in presents.

#### Constructors

```dart
const TomKeyRecoveryCredential({required String password, required String code})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `password` | `String` | The account's password (final). |
| `code` | `String` | A key-recovery one-time password (final). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fromSubmission` | `static TomKeyRecoveryCredential? fromSubmission(String submission)` | The credential of the submission form, or `null` when malformed. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toSubmission` | `String toSubmission()` | JSON `{"password": ..., "code": ...}`, carried in `TomAuthenticationMessage.password`. |

### TomKeyRecoverySignIn

The hooks and checks of a key-recovery sign-in
(`TomAuthenticationServer.authenticateKeyRecovery`). The key right, the
lockout and the sign-in policies are the application's. Not constructible.

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `globalSettingHoldsKeyRight` | `Future<bool> Function(TomPrincipal principal)?` | Whether the principal holds the tenant's key right; `null`: nobody does. |
| `globalSettingWrongCode` | `Future<void> Function(TomPrincipal principal)?` | Counts a wrong code towards the lockout. |
| `globalSettingSignInPolicy` | `Future<String?> Function(TomPrincipal principal)?` | The tenant's sign-in policies: a block key or `null`; a factor requirement is met. |
| `globalSettingKeyUnusable` | `Future<bool> Function(String tenant)?` | Whether the tenant's own key cannot be used; `null`: `TomTenantKeyEncryption.current` decides. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `holdsKeyRight` | `static Future<bool> holdsKeyRight(TomPrincipal principal)` | The hook's answer, `false` without one. |
| `wrongCode` | `static Future<void> wrongCode(TomPrincipal principal)` | Counts a wrong code. |
| `signInPolicyBlock` | `static Future<String?> signInPolicyBlock(TomPrincipal principal)` | A sign-in policy's block key, or `null`. |
| `keyUnusable` | `static Future<bool> keyUnusable(String tenant)` | The hook's answer, else whether the tenant's key check fails or the emergency key stands in. |
| `revokeHolder` | `static Future<void> revokeHolder(Tom2FAContext context)` | The holder lost the right: its set of codes is revoked and its key-recovery sessions end (`revoked`). |
| `refused` | `static TomLoginException refused(String suffix, String message, {TomLoginFailure reason = TomLoginFailure.accountProblem})` | A refusal keyed `login.error.key_recovery.<suffix>`. |

## Global Functions and Constants

| Name | Type | Description |
| --- | --- | --- |
| `identityExportSchemaJson` | `String` | The JSON Schema (2020-12) of the identity export file, `tom-uam-identity-import/1`; also `schemas/tom-uam-identity-import-1.schema.json`. In `authentication/identity_export.dart`. |
| `tomOidcAccessTokenType` | `String` | `urn:ietf:params:oauth:token-type:access_token`, the access-token type of a token exchange. In `authentication/token_endpoint.dart`. |
| `tomOidcJwtTokenType` | `String` | `urn:ietf:params:oauth:token-type:jwt`, the JWT type of a token exchange. In `authentication/token_endpoint.dart`. |
| `tomScimBearerOf` | `String? tomScimBearerOf(String? header)` | The bearer token of an `Authorization` header, or `null`. In `authentication/scim_auth.dart`. |
| `tomSamlPartialLogout` | `String` | `urn:oasis:names:tc:SAML:2.0:status:PartialLogout`, the second-level status of a partial single logout. In `authentication/saml_single_logout.dart`. |
| `tomServerOwnerOnly` | `void tomServerOwnerOnly(String path)` | Makes a file its owner's alone (libc `chmod 600`; nothing on Windows); `server_identity.not_private` when it fails. In `authentication/server_identity.dart`. |
| `defaultOAuthStateTable` | `String` | `'tom_oauth_state'` — the pending-authorization table's default name |
| `defaultKeyChallengeTable` | `String` | `'tom_key_challenge'` — the device-key challenge table's default name |
| `defaultTotpStepTable` | `String` | `'tom_totp_step'` — the TOTP step table's default name |
| `defaultTwoFactorAttemptTable` | `String` | `'tom_two_factor_attempt'` — the attempt table's default name |
| `defaultTwoFactorSendTable` | `String` | `'tom_two_factor_send'` — the send table's default name |
| `defaultPendingSignInTable` | `String` | `'tom_pending_sign_in'` — the pending sign-in table's default name. In `authentication/pending_sign_in_sql.dart`. |
| `defaultWorkloadProofTable` | `String` | `'tom_workload_proof'` — the spent-proof table's default name |
| `defaultProtocolStateTable` | `String` | `'tom_protocol_state'` — the one-time protocol state table's default name. In `authentication/protocol_state.dart`. |
| `protocolStateTable(String table)` | `TomFrameworkTable` | The one-time protocol state table's declaration, a **tenant** table — `tenant` (`VARCHAR(32)`), `kind` (`VARCHAR(32)`), `state_key` (`VARCHAR(64)`), primary key the three; `payload` (`TEXT`), `not_after` (`DATETIME(6)`), keyed. Left out of tenant backups. |
| `protocolStateKeyHash(String key)` | `String` | The base64url SHA-256 a key is stored as, so a code never stands in clear. |
| `defaultCompromisedKeyTable` | `String` | `'tom_compromised_key'` — the compromised-key list's default name |
| `compromisedKeyTable(String table)` | `TomFrameworkTable` | The compromised-key list's declaration, a system table — `key_id` (`VARCHAR(64)`, primary key), `reason` (`VARCHAR(255)`), `compromised_at` (`DATETIME(6)`); listed by `frameworkOwnedTables` |
| `compromisedKeyTableDdl(String table)` | `String` | The `CREATE TABLE` of the list, for a deployment that applies DDL by hand |
| `defaultApplicationEncryptionKeyTable` | `String` | `'tom_application_encryption_key'` — the applications' encryption-key table's default name |
| `applicationEncryptionKeyTable(String table)` | `TomFrameworkTable` | The table's declaration, a system table — `application` (`VARCHAR(255)`, primary key), `key_id` (`VARCHAR(64)`), `public_jwk` (`TEXT`), `registered_at` (`DATETIME(6)`); listed by `frameworkOwnedTables` |
| `applicationEncryptionKeyTableDdl(String table)` | `String` | The `CREATE TABLE` of the table, for a deployment that applies DDL by hand |
| `keyChallengeTable(String table)` | `TomFrameworkTable` | The challenge table's declaration — `kind` (`VARCHAR(16)`), `key_id` and `token` (`VARCHAR(191)`), `not_after` (`DATETIME(6)`), primary key `(kind, key_id, token)` and a key on `not_after` |
| `totpStepTable(String table)` | `TomFrameworkTable` | The TOTP step table's declaration — `account` (`VARCHAR(191)`, primary key), `step` (`BIGINT`), `not_after` (`DATETIME(6)`) and a key on `not_after`; a system table |
| `twoFactorAttemptTable(String table)` | `TomFrameworkTable` | The attempt table's declaration — `fingerprint` (`VARCHAR(64)`, primary key), `not_after` (`DATETIME(6)`) and a key on `not_after`; a system table |
| `twoFactorSendTable(String table)` | `TomFrameworkTable` | The send table's declaration — `run_key` (`VARCHAR(64)`, primary key), `sends` (`INT`), `last_sent` and `not_after` (`DATETIME(6)`), `revision` (`BIGINT`) and a key on `not_after`; a system table |
| `pendingSignInTable(String table)` | `TomFrameworkTable` | The pending sign-in table's declaration, a system table — `id` (`VARCHAR(64)`, primary key), `tenant` (`VARCHAR(32)`), `username` (`VARCHAR(255)`), `step` (`VARCHAR(16)`), `attempts` (`INT`), `version` (`BIGINT`), `data` (`TEXT`), `created_at` and `expires_at` (`DATETIME(6)`) and a key on `expires_at` |
| `pendingSignInTableDdl(String table)` | `String` | The `CREATE TABLE` of the table, for a deployment that applies DDL by hand |
| `workloadProofTable(String table)` | `TomFrameworkTable` | The spent-proof table's declaration — `proof_id` (`VARCHAR(191)`, primary key), `not_after` (`DATETIME(6)`) and a key on `not_after`; a system table |
| `oauthStateTable(String table)` | `TomFrameworkTable` | The table's single column declaration; everything else — the DDL, the `SELECT` column lists, the `INSERT` — is derived from it |
| `oauthStateTableDdl(String table)` | `String` | That declaration rendered as `CREATE TABLE IF NOT EXISTS`, for a start-up sequence that provisions without the store |
| `defaultScimResourceTable` | `String` | `'tom_scim_resource'` — the SCIM resource table's default name |
| `scimResourceTable(String table)` | `TomFrameworkTable` | The SCIM resource table's single declaration — `id` (`BIGINT` auto-increment, primary key, the SCIM id), `resource_type`, `name_key` (unique per type), `external_id` (nullable, indexed), `document` (`LONGTEXT`), `created_at`, `last_modified`, `version` — from which the store's DDL and statements and the convergence guard's schema model all derive |
| `scimResourceTableDdl(String table)` | `String` | That declaration rendered as `CREATE TABLE IF NOT EXISTS`, for a deployment that applies DDL by hand |
| `defaultServiceAccountTable` | `String` | `'tom_service_account'` — the service-account table's default name |
| `defaultApiKeyTable` | `String` | `'tom_api_key'` — the API-key table's default name |
| `serviceAccountTable(String table)` | `TomFrameworkTable` | The service-account table's declaration — `id` (`VARCHAR(191)`, primary key), `name`, `roles` (`TEXT`, a JSON array), `tenant` and `organization` (nullable), `disabled` (`TINYINT(1)`, default `0`) |
| `apiKeyTable(String table)` | `TomFrameworkTable` | The API-key table's declaration — `id` (`VARCHAR(64)`, primary key), `account_id` (indexed), `secret_hash` (`CHAR(64)`), `roles`, `label`, `created_at`, and the nullable `expires_at`, `revoked_at` and `last_used_at` (`DATETIME(6)`) |
| `scimValues(Map<String, Object?> json, String path)` | `List<Object?>` | The values at `path` — `attr` or `attr.sub`, optionally prefixed with an extension schema URN and a colon — in `json`, flattening multi-valued attributes, with attribute names compared case-insensitively |
| `scimLookup(Map<String, Object?> json, String name)` | `Object?` | The value of `name` in `json`, matched case-insensitively |
| `scimKeyOf(Map<String, Object?> json, String name)` | `String?` | The key of `json` that equals `name` case-insensitively, or `null` |
| `applyExternalRoles(TomPrincipal principal, List<String> roles)` | `void` | Adds `roles` to `principal`'s access-control information for this session, keeping its own roles and adding none twice. Applied before the access-control definition completes the principal's rights, so a mapped role brings everything the definition derives from it. Lives in `authentication/external_provider.dart`. |
| `installJwtSigning(TomBaseServerConfiguration configuration)` | `TomJwtConfiguration` | Builds this process's token signing from the configuration and installs it — as `TomJwtSigning.current` and as `TomJwtConfiguration.defaultSignConfiguration` — returning the latter. Reads `jwtAlgorithm` (RS256 when unset), the signing key (`jwtSigningKeyFile` for RS256/ES256, `jwtSharedSecretKey` for HS256), the retired keys in `jwtVerificationKeyFiles`, `jwtIssuer` (`tom` when unset), `jwtAudience` (none when unset), and the payload-encryption pair `jwtRsaPrivKey` / `jwtRsaPubKey`. Verification key files without a signing key make a verify-only server. Key material left unset falls back to the development keys generated for this user and machine (tom_crypto's `TomDevelopmentKeys`, `~/.tom/dev_keys/`) — the RSA pair for RS256, the secret for HS256 — with a warning under a development or test environment or in development mode (`TOM_DEV_MODE=TRUE`, ignored under an environment that is neither development nor test), and is refused with `TomSigningKeyException` anywhere else, including a boot that never declared an environment. A refused boot reads or generates no development key. ES256 has no development key and is refused unconfigured in every environment. A boot calls it once, after the runtime environment is selected and before anything mints or verifies a token. |
| `selfTestJwtSigning()` | `String` | Signs a probe token with the installed signing key through the signer real tokens take (a native one when installed) and verifies it as `verifyBearerToken` verifies a presented token; answers the line `TomServer.start` logs (`Token signing self-test passed: RS256, native.`, or `Token signing self-test: verify only.` for a server that cannot sign). A signer that fails, or a signature the key's public half does not verify, throws `TomSigningSelfTestException` (`jwt.signing.self_test_failed`, `parameters`: `reason`, the signer's error as root), which stops the start. |
| `readPemFile(String path, TomJwtAlgorithm algorithm)` | `String` | Reads the PEM at `path`; a file that cannot be read raises `jwt.keys.unreadable_key_file` naming it. |
| `tom2FATokenFingerprint(String tokenString)` | `String` | The SHA-256 of an encoded interim token, which is what a `Tom2FAAttemptStore` keys on. The digest and not the token: a store is a thing a deployment points at shared infrastructure, and an attempt log holding usable bearer credentials would be a worse hazard than the one it closes. Two byte-identical tokens have one fingerprint, which is the right reading — they are the same token, and the second presentation is the replay this refuses. |
| `verifyBearerToken(String token, {bool decrypt = true})` | `TomClientJwtToken?` | Verifies `token` against `TomJwtSigning.current` and returns it decoded, or `null` when it is not a token this deployment issued. The `alg` header must be the configured algorithm — never taken from the token, so an RS256 public key cannot be presented as an HMAC secret; the `kid` must name a key this deployment holds (the signing key or a retired key still verifying; HS256 has one key and no ids); the signature must verify against that key — through tom_crypto's `TomJws.verifySignature` when a native signer is installed (tom_core_native_crypto: RS256 and ES256 through BoringSSL), else in Dart (ES256 by tom_crypto's `TomEcdsa.verifyRaw`, the signature exactly `r \| \| s`; RS256 by dart_jsonwebtoken); `iss` must be the configured issuer, and `aud` the configured audience when one is configured, checked as `JWT.verify` checks them on either path. Called from `extractAuthentication`, the single inbound path a client-supplied token enters by; unconditional, with no opt-out. Never throws — every rejection is `null` plus a warning naming the reason and never the token, so a forged token buys anonymous access rather than a distinguishable error. The validity window is deliberately **not** checked (`checkExpiresIn: false` / `checkNotBefore: false`): an expired token must still reach the request zone for a refresh endpoint to use, and expiry is answered by `tomDefaultAuthenticationMiddleware`, which drops the principal and keeps the credentials. |

`installJwtSigning` and `verifyBearerToken` live in
`authentication/jwt_signing.dart`, with `selfTestJwtSigning`, `TomSigningKeyException` and `TomSigningSelfTestException` beside them —
signing and verifying the same tokens with the same installed key, which is why
they share a file. The keys themselves, `readPemFile` and `TomJwtKeyException`
are `authentication/jwt_keys.dart`'s; the endpoint publishing them is
`authentication/jwks_endpoint.dart`'s.

The four service-account and API-key entries live in `sql_api_key_store.dart`,
beside the store that is their only reader.

The first three live in `oauth_state_sql.dart` rather than beside the store so
`db_migration/framework_convergence.dart` can name the table without importing
the store — the same split the scheduling module uses. The SCIM table's three
are in `scim_sql.dart` for the same reason, and the three `scim*` readers in
`scim_filter.dart`.

The one top-level type alias, `TomTotpSecretResolver`, is documented above with
the adaptor that reads it. The OAuth contract's ids (`tomOAuthApiId` and the
three endpoint ids) and `registerTomOAuthApi()` live in `tom_core_kernel`'s
security module, with the rest of the wire contract.
