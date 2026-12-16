# Cloud Credentials

What a request to a cloud provider is signed or authorized with, for the Tom
Framework: AWS Signature Version 4 from an access key pair, and a Google OAuth
2.0 access token from a service-account key. The member-by-member reference is
the [API summary](api/api_summary_cloud_credentials.md).

## Overview

| Type | Kind | Purpose |
| ---- | ---- | ------- |
| `TomAwsV4Signer` | class | Signs an HTTP request with AWS Signature Version 4. |
| `TomAwsCredentials` | class | An access key pair, optionally with a session token. |
| `TomAwsCredentialsSource` | typedef | Supplies the credentials of each request: static keys, or a role's temporary credentials. |
| `TomGoogleServiceAccountCredential` | class | A Google API access token minted from a service-account key, for any scope. |
| `TomCloudCredentialException` | class | A credential could not be read or obtained; transient or permanent. |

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
container endpoint, or an EC2 instance's through IMDSv2, cached until five
minutes before they expire:

```dart
final role = TomAwsRoleCredentials(environment: Platform.environment);
final credentials = await role.current(); // or role.source as a source
```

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

## Failures

A credential that cannot supply what is asked raises a
`TomCloudCredentialException`. `isTransient` tells the caller what to do: try
again later, or report a configuration that will keep failing.

| Key | Transient | When |
| --- | --------- | ---- |
| `cloud_credentials.service_account.bad_json` | no | The key file is not JSON with `client_email` and `private_key`. |
| `cloud_credentials.service_account.bad_key` | no | The private key is not an RSA private key in PEM form. |
| `cloud_credentials.service_account.unavailable` | yes | The token endpoint could not be reached, or answered 408, 425, 429 or 5xx. |
| `cloud_credentials.service_account.refused` | no | The token endpoint refused the assertion (a revoked key, a wrong account), or answered 200 without a token. |

A caller with its own failure vocabulary translates: `tom_core_server`'s
`TomFcmServiceAccountCredential` turns `unavailable` into a transient
`messaging.push.credential_unavailable` delivery failure and `refused` into a
permanent `messaging.push.credential_refused`, so the push transport retries
the one and not the other.

## Dependencies

| Dependency | Kind | Imported by | For |
| ---------- | ---- | ----------- | --- |
| `dart:convert` | dart | `aws_v4_signer.dart`, `google_service_account_credential.dart` | UTF-8 of the signed strings; the key file and the token answer as JSON |
| `crypto` | package | `aws_v4_signer.dart` | HMAC-SHA256 and SHA-256 of Signature Version 4 |
| `dart_jsonwebtoken` | package | `google_service_account_credential.dart` | The RS256 assertion and the RSA key it is signed with |
| `http` | package | `google_service_account_credential.dart` | The token request |
| `tom_core_kernel` | package | `cloud_credential_exception.dart`, `google_service_account_credential.dart` | `TomException`, the base of `TomCloudCredentialException`; `TomResilientClient`, the default HTTP client |
