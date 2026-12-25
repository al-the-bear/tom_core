# Cloud Credentials

What a request to a cloud provider is signed or authorized with, for the Tom
Framework: AWS Signature Version 4 from an access key pair, temporary AWS
credentials from STS, the Entra ID token of an Azure request, and a Google
OAuth 2.0 access token from a service-account key; and other parties' workload
identities — AWS, Google, Azure, Kubernetes — verified. The member-by-member reference is
the [API summary](api/api_summary_cloud_credentials.md). The environment variables each credential reads are
listed in [Configuration](configuration.md).

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomAwsV4Signer` | class | Signs an HTTP request with AWS Signature Version 4. |
| `TomAwsCredentials` | class | An access key pair, optionally with a session token. |
| `TomAwsCredentialsSource` | typedef | Supplies the credentials of each request: static keys, or a role's temporary credentials. |
| `TomGoogleServiceAccountCredential` | class | A Google API access token minted from a service-account key, for any scope. |
| `TomCloudCredentialException` | class | A credential could not be read or obtained; transient or permanent. |
| `TomAwsSts` · `TomAwsTemporaryCredentials` | class | STS: `AssumeRole`, `GetSessionToken`, `AssumeRoleWithWebIdentity`; the temporary credentials with their expiry. |
| `TomAwsAssumedRoleCredentials` · `TomAwsWebIdentityCredentials` | class | Renewing sources: a role assumed with another source's credentials; a role assumed with a web identity token (IRSA). |
| `TomAwsProfiles` · `TomAwsProfile` | class | The shared `~/.aws/credentials` and `~/.aws/config` files' profiles as sources. |
| `TomAzureCredential` | abstract class | The Entra ID bearer token of an Azure request. |
| `TomAzureClientSecretCredential` · `TomAzureWorkloadIdentityCredential` · `TomAzureManagedIdentityCredential` · `TomAzureStaticTokenCredential` | class | A service principal's, a pod's AKS workload identity's, the host's managed identity's, or a given token; `TomAzureCredential.fromEnvironment` is the default chain. |
| `TomWorkloadIdentity` | class | A workload's identity as verified: platform, account, principal, attributes, until when, single use. |
| `TomWorkloadIdentityVerifier` | abstract class | Verifies one platform's proofs into a `TomWorkloadIdentity`. |
| `TomAwsIdentityProof` · `TomAwsCallerIdentityVerifier` | abstract final class / class | A signed, unsent `sts:GetCallerIdentity` request as proof; checked and answered by STS. |
| `TomAwsInstanceIdentityVerifier` | class | An EC2 instance identity document, checked by its PKCS#7 signature. |
| `TomGcpIdentityTokenVerifier` | class | Google instance and workload identity tokens. |
| `TomAzureManagedIdentityVerifier` | class | Entra ID managed-identity tokens. |
| `TomKubernetesTokenVerifier` | class | Projected service-account tokens, by the cluster's issuer or the TokenReview API. |
| `TomJsonWebKeySet` · `TomJsonWebKey` · `TomIdentityTokenCheck` | class | The identity-token core: key sets, RS256 / ES256, issuer, audience and time checks. |
| `TomWorkloadReplayGuard` · `TomMemoryWorkloadReplayGuard` | abstract class / class | The single-use proofs already accepted. |
| `TomWorkloadIdentityException` | class | A proof refused, malformed, or not checkable now. |

The users are the S3 blob store and the push transport of `tom_core_server`
(which re-exports this package), `tom_core_message_bus_aws` (SNS and SQS),
`tom_core_message_bus_gcp` (Pub/Sub) and the AWS libraries of
`tom_core_secrets_providers`. None of them needs the server for what they sign or
authorize with: this package depends on `tom_core_kernel` (the exception base
and the resilient HTTP client), `http`, `crypto` and `dart_jsonwebtoken`.

## Signing an AWS request

`TomAwsV4Signer` is a pure function of a request and a key: the canonical
request, the string to sign and a signing key derived from the secret by
HMAC-ing the date, region, service and a terminator in turn, so a leaked
signing key is scoped to one day, region and service. Because it is pure, it is
verified against the test vectors AWS publishes rather than against a live
endpoint.

```dart
const signer = TomAwsV4Signer(
  credentials: TomAwsCredentials(
    accessKeyId: 'AKIAIOSFODNN7EXAMPLE',
    secretAccessKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
  ),
  region: 'us-east-1',
);
final headers = signer.signedHeaders(
  method: 'GET',
  uri: Uri.parse('https://examplebucket.s3.amazonaws.com/test.txt'),
  headers: const {'range': 'bytes=0-9'},
  payloadHash: TomAwsV4Signer.emptyPayloadHash,
);
// headers carries host, x-amz-date, x-amz-content-sha256 and authorization.
```

A client that runs for long takes a `TomAwsCredentialsSource` instead of a
fixed pair: a function called for every request, so it can hand out an
instance or task role's temporary credentials and refresh them before they
expire. The message-bus adapter and the secrets provider build a signer per
request from what the source answers. `TomAwsRoleCredentials` is such a
source for a process that runs in AWS: an ECS task's credentials from the
container endpoint (with an EKS Pod Identity's rotating token file,
`AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`, read at every fetch), or an EC2
instance's through IMDSv2, cached until five minutes before they expire:

```dart
final role = TomAwsRoleCredentials(environment: Platform.environment);
final credentials = await role.current(); // or role.source as a source
```

## Temporary AWS credentials

`TomAwsSts` calls the Security Token Service — the global endpoint for
`us-east-1`, the regional one otherwise, or an endpoint given:

| Call | Signed with | Answers |
| --- | --- | --- |
| `assumeRole` | the caller's credentials (SigV4, service `sts`) | the role session's credentials, `assumedRoleArn`, `assumedRoleId`; `externalId`, a session `policy`, a second factor (`serialNumber`, `tokenCode`) |
| `getSessionToken` | an IAM user's long-lived keys | the user's temporary credentials, optionally after a second factor |
| `assumeRoleWithWebIdentity` | nothing — the web identity token is the proof | the role session's credentials, the token's `subject` and `audience` |

Each answers `TomAwsTemporaryCredentials`: the `TomAwsCredentials` with the
session token, and their `expiration`; `toCredentialProcessJson` prints them
as AWS's `credential_process` expects. A duration outside 900–43200 seconds
or a session name STS refuses is refused before anything is sent;
`tomAwsSessionName` makes a valid one from any text.

Two renewing sources keep such credentials fresh — fetched again five
minutes before they expire, once for every caller that asks meanwhile:

```dart
// A role, assumed with the credentials another source supplies.
final admin = TomAwsAssumedRoleCredentials(
  baseCredentials: TomAwsRoleCredentials().source,
  roleArn: 'arn:aws:iam::123456789012:role/admin',
  sessionName: 'tom-admin',
  sts: TomAwsSts(region: 'eu-central-1'),
);

// IRSA: AWS_ROLE_ARN and AWS_WEB_IDENTITY_TOKEN_FILE, the token read again
// at every renewal (a projected token rotates).
final pod = TomAwsWebIdentityCredentials.fromEnvironment(Platform.environment);
```

**The shared files.** `TomAwsProfiles.parse` reads `~/.aws/credentials` and
`~/.aws/config` (their texts; the credentials file wins) and answers a
profile as a source: static keys (with a session token), a role assumed with
its `source_profile`'s credentials (chains followed, a cycle refused;
`external_id`, `role_session_name`, `duration_seconds`, the profile's
`region`), or a role assumed with a `web_identity_token_file`.
`TomAwsProfiles.profileNameOf` reads `AWS_PROFILE`. **Not supported:** IAM
Identity Center (`sso_*`, `sso_session`), `credential_process` and
`credential_source` — a profile using them is refused by name
(`cloud_credentials.aws_profile.unsupported`); SSO needs the token cache and
the portal API, `credential_process` running a program.

## An Azure token

`TomAzureCredential` answers the Entra ID bearer token of an Azure request:

- `TomAzureClientSecretCredential` — a service principal's client id and
  secret, the client-credentials grant at
  `<authorityHost><tenantId>/oauth2/v2.0/token`, for `scope`
  (`tomAzureKeyVaultScope` by default; `https://storage.azure.com/.default`
  and the like for other APIs); `authorityHost` names a sovereign cloud;
- `TomAzureManagedIdentityCredential` — the host's identity for `resource`
  (`tomAzureKeyVaultResource` by default): App Service, Functions and
  Container Apps through `IDENTITY_ENDPOINT` and `IDENTITY_HEADER`, a VM
  through the instance metadata endpoint; `clientId` picks a user-assigned
  identity, and defaults to `AZURE_CLIENT_ID` in `environment`;
- `TomAzureWorkloadIdentityCredential` — a pod's own identity under AKS
  workload identity: the service account token the cluster projects into
  `tokenFile`, exchanged as a client assertion
  (`client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer`)
  at `<authorityHost><tenantId>/oauth2/v2.0/token` for a token of `scope`, as
  the application `clientId`. The file is read again for every exchange,
  because the kubelet rotates it; an unreadable or empty file is
  `cloud_credentials.azure.federated_token_unreadable`, permanent.
  `fromEnvironment` reads the variables AKS injects
  (`AZURE_FEDERATED_TOKEN_FILE`, `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`,
  optionally `AZURE_AUTHORITY_HOST`) and answers `null` without the first
  three;
- `TomAzureStaticTokenCredential` — a token obtained elsewhere.

`TomAzureCredential.fromEnvironment(environment, resource: ...)` is the default
chain: workload identity when its variables are set, else the managed identity
— the user-assigned one `AZURE_CLIENT_ID` names. On AKS this is the difference
between the pod's own identity and the node pool's, which every pod on the node
could use. `tomAzureScopeOf(resource)` turns a resource into its scope
(`<resource>/.default`).

A token is kept until five minutes before it expires (half its lifetime when
that is ten minutes or less); `invalidate` drops it after a `401`.
`tom_core_secrets_providers`' Azure Key Vault provider takes them from here.

## A Google access token

`TomGoogleServiceAccountCredential` performs the OAuth 2.0 JWT-bearer grant
(RFC 7523): an assertion signed with the service account's RSA key (RS256) is
exchanged at the token endpoint for an access token scoped to what was asked
for. The scope is the caller's: Pub/Sub's, FCM's, or
`cloudPlatformScope` for every Cloud API the account is granted.

```dart
final credential = TomGoogleServiceAccountCredential.fromJson(
  keyFileText, // the JSON key file Google issues
  scope: 'https://www.googleapis.com/auth/pubsub',
);
final token = await credential.token(); // cached until 5 minutes before expiry
```

A workload running in Google Cloud (a Compute Engine instance, a GKE
workload identity, Cloud Run) needs no key file:
`TomGoogleMetadataCredential` asks the metadata server for the token of the
service account it runs as, with the `Metadata-Flavor: Google` header, and
caches it until a minute before it expires. `GCE_METADATA_HOST` names
another metadata server (an emulator, a test).

```dart
final metadata = TomGoogleMetadataCredential(environment: Platform.environment);
final token = await metadata.token(); // or metadata.source as a token source
```

The token is cached until five minutes before the expiry the token endpoint
states, so a request never presents one in the last moments of its life.
`invalidate()` discards it when a service rejects it. The token request runs
over a `TomResilientClient` by default, under the framework's timeout, retry
and circuit-breaker policies; a test passes its own `httpClient`.

## Verifying a workload's identity

The other direction: a machine or service proves to a server the cloud identity
it runs as, and the server checks the proof — no password, no key handed out,
the platform vouches. Each platform's verifier answers the same
`TomWorkloadIdentity`:

| Platform | `account` | `principal` | Attributes |
| --- | --- | --- | --- |
| `aws` (signed request) | account id | the caller's ARN | `arn`, `userId`; an assumed role's `roleArn`, `roleName`, `sessionName` |
| `aws` (instance document) | `accountId` | `arn:aws:ec2:<region>:<account>:instance/<id>` | `instanceId`, `region`, `availabilityZone`, `imageId`, `instanceType`, `privateIp`, `pendingTime` |
| `gcp` | project id | the service account's e-mail (else `sub`) | `email`, `subject`, `authorizedParty`; an instance's `projectNumber`, `zone`, `instanceId`, `instanceName` |
| `azure` | tenant id | the object id (`oid`) | `subject`, `appId`, `resourceId` (`xms_mirid`), `subscription`, `resourceGroup`, `resourceName` |
| `kubernetes` | namespace | `system:serviceaccount:<ns>:<name>` | `serviceAccount`, `serviceAccountUid`, `pod`, `podUid`, `node` |

`expiresAt` is until when the verification counts: the token's expiry, the end
of a signed request's window, or a configured validity. `singleUse` marks a
proof its verification spends (the AWS signed request): a cache must verify it
again rather than answer from memory.

### AWS: the signed GetCallerIdentity request

The caller signs `POST Action=GetCallerIdentity&Version=2011-06-15` to STS
with its own credentials — any IAM principal — and sends the signed request
instead of sending it to STS (`TomAwsIdentityProof.create`, the proof
base64url of `{method, url, headers, body}`). The header `x-tom-server-id`,
naming the server, is signed in, and so is `x-tom-nonce`, 16 fresh random
bytes (base64url). Signature Version 4 dates have one-second resolution, so
without the nonce two proofs signed in the same second with the same
credentials would be the same request, and the replay guard below would refuse
the second. STS ignores a signed `x-` header it does not know, and the verifier
forwards every header, so a verifier accepts proofs with and without the nonce.
`TomAwsCallerIdentityVerifier` checks, before anything goes out:

- the URL is one of its accepted STS `endpoints` (the only place it ever
  sends a proof: no request goes where the caller says);
- the body is exactly that call, signed for service `sts` in an accepted
  region, with `host`, `x-amz-date` and `x-tom-server-id` signed;
- the server id is its own (`server_id`), and `x-amz-date` lies within
  `window` (five minutes) of now (`expired`);
- the signature was not accepted before (`replayed`, through the
  `TomWorkloadReplayGuard`; a cluster installs a shared one).

Then STS decides: the request is forwarded, a forged signature is refused by
STS (`sts_refused`), and the answer names account, ARN and user id; `accounts`
restricts the accepted accounts.

### AWS: the instance identity document

`TomAwsInstanceIdentityVerifier` reads the instance's
`/latest/dynamic/instance-identity/rsa2048` (base64, with or without PEM
armour): a PKCS#7 SignedData embedding the document, signed RSA-2048 over
SHA-256, with or without signed attributes. It is checked against the
`certificates` AWS publishes per region, without calling AWS; `accounts`,
`regions` and `maxInstanceAge` (by `pendingTime`) narrow what is accepted. The
document is the same at every fetch and names no server: whoever saw it can
present it, so the signed request is the stronger proof.

### Identity tokens: Google, Azure, Kubernetes

A token is a JWT the platform signs: `TomIdentityTokenCheck` verifies its
signature (RS256 or ES256) with the key its `kid` names in a
`TomJsonWebKeySet`, and its claims — `iss` one of the accepted issuers, `aud`
holding an accepted audience, `exp` not passed and `nbf` / `iat` not in the
future, each with `skew` (sixty seconds) forgiven. The key set is fetched from
its URL or found through the issuer's discovery document, cached for an hour,
and fetched again — at most every thirty seconds — when a token names a key it
does not hold, so a rotated key is picked up.

- **Google** — `TomGcpIdentityTokenVerifier`: the token a workload's metadata
  server issues for the verifier's audience (`.../identity?audience=...&format=full`),
  issuer `https://accounts.google.com`, Google's key set; `projects` and
  `requireInstance` narrow it, an unverified e-mail is refused.
- **Azure** — `TomAzureManagedIdentityVerifier`: the Entra ID access token a
  managed identity obtains for the verifier's application id URI, issuers
  `https://sts.windows.net/<tenant>/` and
  `https://login.microsoftonline.com/<tenant>/v2.0` of the accepted `tenants`,
  Entra ID's key set; a token without `xms_mirid` is no managed identity's and
  refused unless `requireManagedIdentity` is off.
- **Kubernetes** — `TomKubernetesTokenVerifier`: a projected
  service-account token for the verifier's audience, by the cluster's issuer
  and its discovered key set — or, with `.tokenReview`, by the API server's
  TokenReview API under the verifier's own service-account token, which also
  refuses a token whose pod was deleted. `namespaces`, `serviceAccounts` and
  `requirePod` narrow it; a legacy secret token carries no expiry and is
  refused.

Every refusal is a `TomWorkloadIdentityException` whose `reason` says which
check failed: `malformed`, `algorithm`, `key`, `signature`, `issuer`,
`audience`, `expired`, `not_yet_valid`, `issued_in_future`, `account`,
`namespace`, `service_account`, `pod`, `principal`, `instance`, `email`,
`not_managed_identity`, `not_authenticated`, `endpoint`, `request`,
`server_id`, `replayed`, `sts_refused`, `region`, `too_old`, `lifetime`.

## Failures

A credential that cannot supply what is asked raises a
`TomCloudCredentialException`. `isTransient` tells the caller what to do: try
again later, or report a configuration that will keep failing.

| Key | Transient | When |
| --- | --- | --- |
| `cloud_credentials.service_account.bad_json` | no | The key file is not JSON with `client_email` and `private_key`. |
| `cloud_credentials.service_account.bad_key` | no | The private key is not an RSA private key in PEM form. |
| `cloud_credentials.service_account.unavailable` | yes | The token endpoint could not be reached, or answered 408, 425, 429 or 5xx. |
| `cloud_credentials.service_account.refused` | no | The token endpoint refused the assertion (a revoked key, a wrong account), or answered 200 without a token. |
| `cloud_credentials.aws_role.no_token` | no | The container authorization token file (Pod Identity) cannot be read. |
| `cloud_credentials.aws_sts.invalid` | no | A duration or session name STS would refuse, refused before sending. |
| `cloud_credentials.aws_sts.refused` | no (yes for `Throttling`, 429, 5xx) | STS refused the call; its error code in `parameters['code']` (`AccessDenied`, `InvalidIdentityToken`, `ExpiredToken`, `SignatureDoesNotMatch`, ...). |
| `cloud_credentials.aws_sts.unavailable` | yes | STS could not be reached. |
| `cloud_credentials.aws_sts.malformed` | no | STS answered without credentials. |
| `cloud_credentials.aws_sts.no_token` | no | The web identity token cannot be read. |
| `cloud_credentials.aws_profile.unknown` | no | The files hold no such profile. |
| `cloud_credentials.aws_profile.incomplete` | no | The profile holds neither keys nor a role it can assume. |
| `cloud_credentials.aws_profile.cycle` | no | `source_profile` leads back to the profile. |
| `cloud_credentials.aws_profile.unsupported` | no | The profile uses IAM Identity Center, `credential_process` or `credential_source`. |
| `cloud_credentials.azure.token_failed` | yes when unreachable, 429 or 5xx | Entra ID or the managed-identity endpoint refused, answered without a token, or could not be reached. |
| `cloud_credentials.workload_identity.malformed` | no | A workload's proof cannot be read. |
| `cloud_credentials.workload_identity.refused` | no | A workload's proof does not establish an accepted identity; `reason` names the check. |
| `cloud_credentials.workload_identity.unavailable` | yes | STS, a key set or the TokenReview API could not be reached or answered a transient status. |

A caller with its own failure vocabulary translates: `tom_core_server`'s
`TomFcmServiceAccountCredential` turns `unavailable` into a transient
`messaging.push.credential_unavailable` delivery failure and `refused` into a
permanent `messaging.push.credential_refused`, so the push transport retries
the one and not the other.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:convert` | dart | `aws_identity.dart`, `aws_role_credentials.dart`, `aws_sts.dart`, `aws_v4_signer.dart`, `azure_credentials.dart`, `google_metadata_credential.dart`, `google_service_account_credential.dart`, `identity_token.dart`, `kubernetes_identity.dart` | UTF-8 of the signed strings; key files, token answers, proofs, key sets and tokens as JSON; base64 |
| `dart:io` | dart | `io_files.dart` | `File`: a projected or authorization token file read (`tomReadTextFile`, the default of every `readFile`) |
| `dart:typed_data` | dart | `aws_identity.dart`, `identity_token.dart` | The bytes of signatures and DER |
| `crypto` | package | `aws_identity.dart`, `aws_v4_signer.dart` | HMAC-SHA256 and SHA-256 of Signature Version 4; the digest an instance document's signed attributes carry |
| `dart_jsonwebtoken` | package | `google_service_account_credential.dart` | The RS256 assertion and the RSA key it is signed with |
| `http` | package | `aws_identity.dart`, `aws_profiles.dart`, `aws_role_credentials.dart`, `aws_sts.dart`, `azure_credentials.dart`, `azure_identity.dart`, `gcp_identity.dart`, `google_metadata_credential.dart`, `google_service_account_credential.dart`, `identity_token.dart`, `kubernetes_identity.dart` | The token requests; STS, key sets and the TokenReview API |
| `pointycastle` | package | `aws_identity.dart`, `identity_token.dart` | RS256 and ES256 verification; the RSA signature of an instance identity document |
| `tom_core_kernel` | package | `aws_identity.dart`, `aws_sts.dart`, `azure_credentials.dart`, `cloud_credential_exception.dart`, `google_service_account_credential.dart`, `identity_token.dart`, `kubernetes_identity.dart`, `workload_identity.dart` | `TomException`, the base of `TomCloudCredentialException`; `TomResilientClient`, the default HTTP client; `tomNow`, the clock |
