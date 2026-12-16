# Tom Core Cloud Credentials API Reference: Cloud Credentials

What a request to a cloud provider is signed or authorized with: AWS Signature
Version 4 and Google service-account access tokens. The guide is
[cloud_credentials.md](../cloud_credentials.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomAwsCredentials](#tomawscredentials)
  - [TomAwsCredentialsSource](#tomawscredentialssource)
  - [TomAwsRoleCredentials](#tomawsrolecredentials)
  - [TomAwsV4Signer](#tomawsv4signer)
  - [TomGoogleMetadataCredential](#tomgooglemetadatacredential)
  - [TomGoogleServiceAccountCredential](#tomgoogleserviceaccountcredential)
  - [TomCloudCredentialException](#tomcloudcredentialexception)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/aws_v4_signer.dart`,
`lib/src/google_service_account_credential.dart`,
`lib/src/cloud_credential_exception.dart`, exported by
`lib/tom_core_cloud_credentials.dart`.

`TomAwsV4Signer` signs a request with Signature Version 4 from a
`TomAwsCredentials` pair; signing is a pure function of a request and a key, so
it is verified against AWS's published test vectors. `TomAwsCredentialsSource`
is the function a signing client calls for each request's credentials.
`TomGoogleServiceAccountCredential` mints an OAuth 2.0 access token from a
Google service-account key for any API's scope, cached until five minutes
before it expires. `TomCloudCredentialException` is what a credential raises
when it cannot supply one, transient or permanent.

## Class Hierarchy

```
TomAwsCredentials
TomAwsCredentialsSource  (typedef)
TomAwsV4Signer
TomGoogleMetadataCredential
TomGoogleServiceAccountCredential
TomException  (kernel)
    └── TomCloudCredentialException
```

## Classes

### TomAwsCredentials

The credentials a signer presents — a key pair, optionally with a session token
for temporary (STS / instance-role) credentials.

#### Constructors

```dart
const TomAwsCredentials({
  required String accessKeyId,
  required String secretAccessKey,
  String? sessionToken,
})
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `accessKeyId` | `String` | The public key id (final). |
| `secretAccessKey` | `String` | The secret used to derive the signing key; never transmitted (final). |
| `sessionToken` | `String?` | The session token accompanying temporary credentials, or `null` (final). |

### TomAwsCredentialsSource

Supplies the credentials an AWS request is signed with. Called for every
request, so a source can hand out refreshed temporary credentials — an instance
or task role's, cached by the source until shortly before they expire. Used by
`tom_core_secrets_providers`' `TomAwsSecretsProvider` and `tom_core_message_bus_aws`'
`TomAwsMessageBus`, and by `tom_core_server`'s `TomS3BlobStore` when given a
`credentialsSource`.

```dart
typedef TomAwsCredentialsSource = Future<TomAwsCredentials> Function();
```

### TomAwsRoleCredentials

The credentials of the AWS role the process runs under: an ECS task's (the
container credential endpoint named by `AWS_CONTAINER_CREDENTIALS_RELATIVE_URI`
or `AWS_CONTAINER_CREDENTIALS_FULL_URI`, with
`AWS_CONTAINER_AUTHORIZATION_TOKEN` when set) or an EC2 instance's (IMDSv2:
a session token, the role's name, its credentials). Cached until
`renewBefore` (five minutes) before they expire.

| Member | Description |
| --- | --- |
| `TomAwsRoleCredentials({environment, client, metadataEndpoint, containerEndpoint, clock})` | Credentials from the container endpoint when `environment` names one, else from the instance metadata service. |
| `current()` | `Future<TomAwsCredentials>`: the cached credentials, or fetched again; throws `TomCloudCredentialException` (`cloud_credentials.aws_role.unreachable`, `.refused`, `.no_role`, `.malformed`). |
| `source` | This as a `TomAwsCredentialsSource`. |
| `inContainer(environment)` | static: whether the environment names a container endpoint. |
| `defaultMetadataEndpoint`, `defaultContainerEndpoint`, `renewBefore` | static: `http://169.254.169.254`, `http://169.254.170.2`, five minutes. |
| `close()` | Releases the HTTP client it made. |

### TomAwsV4Signer

Signs HTTP requests with AWS Signature Version 4 — the request signing every
S3-compatible object store speaks. Kept apart from the store that uses it
because signing is a pure function of a request and a key, so it is verified
against the algorithm's published test vectors rather than against a live
bucket.

#### Constructors

```dart
const TomAwsV4Signer({
  required TomAwsCredentials credentials,
  required String region,
  String service = 's3',
})
```

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `algorithm` | `static const String` | The algorithm identifier that opens the string to sign: `AWS4-HMAC-SHA256`. |
| `unsignedPayload` | `static const String` | The payload hash to send when the body is not hashed in advance (`UNSIGNED-PAYLOAD`), permitted by S3 over TLS. |
| `emptyPayloadHash` | `static const String` | The SHA-256 of the empty string — the payload hash of every bodyless request, precomputed because it appears in most of them. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `canonicalPath` | `static String canonicalPath(Uri uri)` | The canonical (percent-encoded, slash-preserving) path; an empty path canonicalises to `/` and every segment is encoded with the unreserved-character set. |
| `canonicalQuery` | `static String canonicalQuery(Uri uri)` | The canonical query string: every parameter encoded and sorted, values included even when empty (`?uploads` signs as `uploads=`). A repeated name contributes all of its values, sorted among themselves (`?x=2&x=1` → `x=1&x=2`) — read from `queryParametersAll`, because `queryParameters` keeps only the last value of a repeated name and signing a subset of what is sent yields `SignatureDoesNotMatch`. Encoded before sorting, so the order is over the bytes the server re-derives. |
| `encodeRfc3986` | `static String encodeRfc3986(String value)` | Percent-encodes `value` leaving only the RFC 3986 unreserved characters — stricter than `Uri.encodeComponent`, which leaves `!`, `*`, `'`, `(` and `)` alone. |
| `hashPayload` | `static String hashPayload(List<int> payload)` | The hex SHA-256 of `payload` — the payload hash of a signed body. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `credentials` | `TomAwsCredentials` | The credentials to sign with (final). |
| `region` | `String` | The region the credential scope names, e.g. `eu-central-1` (final). |
| `service` | `String` | The service the credential scope names (final). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `signedHeaders` | `Map<String, String> signedHeaders({required String method, required Uri uri, required Map<String, String> headers, required String payloadHash, DateTime? now})` | The headers to send with a signed request: the caller's own headers plus `host`, `x-amz-date`, `x-amz-content-sha256`, the optional `x-amz-security-token`, and `authorization`. `now` is injectable so a test can assert against a published vector; it defaults to the current UTC time. |
| `signingKey` | `List<int> signingKey(String dateStamp)` | The date-scoped signing key for `dateStamp` (`YYYYMMDD`), derived by HMAC-ing date, region, service and terminator in turn so a leaked key is scoped to one day, region and service. |

### TomGoogleMetadataCredential

The access token of the service account the process runs as in Google
Cloud (a Compute Engine instance, a GKE workload identity, Cloud Run), from
the metadata server (`metadata.google.internal`, or the host
`GCE_METADATA_HOST` names), with the `Metadata-Flavor: Google` header and
no key file. Cached until `renewBefore` (one minute) before it expires.

| Member | Description |
| --- | --- |
| `TomGoogleMetadataCredential({serviceAccount, environment, httpClient, clock})` | The token of `serviceAccount` (default `default`) from the metadata server the environment names, else `defaultMetadataHost`. |
| `token()` | `Future<String>`: the cached token, or fetched again; throws `TomCloudCredentialException` (`cloud_credentials.gcp_metadata.unreachable`, `.refused`, `.malformed`). |
| `source` | This as a token source, `Future<String> Function()`. |
| `host` | The metadata server's host. |
| `defaultMetadataHost`, `renewBefore` | static: `metadata.google.internal`, one minute. |
| `close()` | Releases the HTTP client it made. |

### TomGoogleServiceAccountCredential

An access token for a Google API, minted from a service-account key with the
OAuth 2.0 JWT-bearer grant: an RS256 assertion signed with the account's key is
exchanged at the token endpoint for a token scoped to `scope`. The token is
cached until five minutes before the expiry the endpoint states. Used by
`tom_core_message_bus_gcp` (Pub/Sub) and by `tom_core_server`'s
`TomFcmServiceAccountCredential` (Firebase Cloud Messaging).

#### Constructors

```dart
TomGoogleServiceAccountCredential({
  required String clientEmail,
  required String privateKeyPem,
  required String scope,
  Uri? tokenUri,
  String? projectId,
  http.Client? httpClient,
  DateTime Function()? now,
})
```

`tokenUri` defaults to `defaultTokenUri`, `httpClient` to a
`TomResilientClient`, `now` to `DateTime.now`. A `privateKeyPem` that is not an
RSA private key is refused with `cloud_credentials.service_account.bad_key`.

#### Factory Constructors

| Constructor | Signature | Description |
| ----------- | --------- | ----------- |
| `fromJson` | `factory TomGoogleServiceAccountCredential.fromJson(String serviceAccountJson, {required String scope, http.Client? httpClient, DateTime Function()? now})` | Reads the JSON key file Google issues: `client_email`, `private_key`, `token_uri`, `project_id`. A file missing either of the first two, or not JSON, is refused with `cloud_credentials.service_account.bad_json`. |

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `cloudPlatformScope` | `static const String` | `https://www.googleapis.com/auth/cloud-platform`, the scope of every Google Cloud API the account is granted. |
| `defaultTokenUri` | `static final Uri` | `https://oauth2.googleapis.com/token`, used when the key file names no endpoint. |

#### Static Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `isTransientHttpStatus` | `static bool isTransientHttpStatus(int status)` | Whether a status from the token endpoint may pass on its own: 408, 425, 429 or 5xx. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `clientEmail` | `String` | The service account's email, the assertion's issuer (final). |
| `tokenUri` | `Uri` | Where the assertion is exchanged (final). |
| `scope` | `String` | The scope requested (final). |
| `projectId` | `String?` | The project the account belongs to, when the key file named it (final). |
| `now` | `DateTime Function()` | The clock (final). |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `token` | `Future<String> token()` | The current access token, minting one when there is none or it is about to expire. Throws `TomCloudCredentialException`: transient (`unavailable`) when the endpoint cannot be reached or answers a transient status, permanent (`refused`) when it refuses the assertion or answers 200 without a token. |
| `invalidate` | `void invalidate()` | Discards the cached token, so the next `token` mints a fresh one, for a service that rejected it. |

### TomCloudCredentialException

What a credential raises when it cannot supply what a request is signed or
authorized with; `isTransient` says whether trying again can succeed.

- **Extends:** `TomException`

| Key | Transient | Raised when |
| --- | --------- | ----------- |
| `cloud_credentials.service_account.bad_json` | no | The key file is not JSON with `client_email` and `private_key`. |
| `cloud_credentials.service_account.bad_key` | no | The private key is not an RSA private key in PEM form. |
| `cloud_credentials.service_account.unavailable` | yes | The token endpoint could not be reached, or answered 408, 425, 429 or 5xx. |
| `cloud_credentials.service_account.refused` | no | The token endpoint refused the assertion, or answered 200 without a token. |

#### Constructors

```dart
TomCloudCredentialException(
  String key,
  String defaultUserMessage, {
  required bool isTransient,
  int? statusCode,
  Map<String, Object?>? parameters,
  Object? rootException,
  StackTrace? stack,
})
```

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `isTransient` | `bool` | Whether trying again can succeed (final). |
| `statusCode` | `int?` | The HTTP status the token endpoint answered, when it answered (final). |

## Global Functions and Constants

None.
