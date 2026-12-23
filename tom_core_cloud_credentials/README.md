# tom_core_cloud_credentials

Published on pub.dev as [`tom_core_cloud_credentials` 1.0.0](https://pub.dev/packages/tom_core_cloud_credentials).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.
>
> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

What a request to a cloud provider is signed or authorized with, for the Tom
Framework: AWS Signature Version 4, STS's temporary credentials, Azure's Entra
ID tokens and Google service-account access tokens —
and the other way round, other parties' workload identities on AWS, Google,
Azure and Kubernetes verified — without
[Tom Core Server](../tom_core_server/README.md).

## Overview

A message-bus adapter or a secrets provider talks to AWS or Google over HTTP
and needs one thing from the framework for it: a request signer, or an access
token. Taking them from `tom_core_server` brought the whole server with them —
its database drivers, PDF renderer, OpenTelemetry and shelf, some seventy
packages to resolve and audit for one HMAC. This package holds them, and
nothing else:

- **AWS** — `TomAwsV4Signer` signs a request with Signature Version 4 from
  `TomAwsCredentials`, which a `TomAwsCredentialsSource` supplies per request
  (static keys, or a role's refreshed temporary credentials:
  `TomAwsRoleCredentials`, an ECS task's or an EC2 instance's).
- **Google** — `TomGoogleServiceAccountCredential` mints an OAuth 2.0 access
  token from a service-account key (the JWT-bearer grant), for any API's scope,
  cached until five minutes before it expires; `TomGoogleMetadataCredential`
  takes the token of the service account the workload runs as from the
  metadata server, with no key file.
- **AWS STS** — `TomAwsSts` (`AssumeRole`, `GetSessionToken`,
  `AssumeRoleWithWebIdentity`); `TomAwsAssumedRoleCredentials` and
  `TomAwsWebIdentityCredentials` (IRSA) renew themselves; `TomAwsProfiles`
  reads the shared `~/.aws` files (keys, roles, web identity; not IAM
  Identity Center or `credential_process`); `TomAwsRoleCredentials` serves
  EKS Pod Identity too.
- **Azure** — `TomAzureClientSecretCredential`,
  `TomAzureWorkloadIdentityCredential` (AKS workload identity: the pod's own
  identity from its projected token), `TomAzureManagedIdentityCredential`
  (the user-assigned identity `AZURE_CLIENT_ID` names, or the host's) and
  `TomAzureStaticTokenCredential` answer the Entra ID token of a request, for
  Key Vault or any other API; `TomAzureCredential.fromEnvironment` picks
  workload identity when the pod carries its variables.
- `TomCloudCredentialException` — what a credential raises when it cannot
  supply one, transient or permanent.

And the verifying side: what another machine or service proves about the cloud
identity it runs as, checked into one `TomWorkloadIdentity` (platform, account,
principal, attributes):

- **AWS** — `TomAwsCallerIdentityVerifier` checks a caller's signed, unsent
  `sts:GetCallerIdentity` request (`TomAwsIdentityProof` builds it, with the
  server it is meant for signed in), refuses a replay and asks STS whose it is;
  `TomAwsInstanceIdentityVerifier` checks an EC2 instance identity document's
  PKCS#7 signature against AWS's regional certificate.
- **Google** — `TomGcpIdentityTokenVerifier`: instance and workload identity
  tokens against Google's key set.
- **Azure** — `TomAzureManagedIdentityVerifier`: managed-identity tokens
  against Entra ID's keys.
- **Kubernetes** — `TomKubernetesTokenVerifier`: projected service-account
  tokens by the cluster's issuer, or by the TokenReview API.

`tom_core_server`'s `TomWorkloadIdentityAuthentication` admits workloads by
these identities.

`tom_core_server` depends on this package and re-exports it from its barrel,
so a server names these types through its own import. `tom_core_message_bus_aws`,
`tom_core_message_bus_gcp` and `tom_core_secrets_providers` take them from here.

## Installation

```yaml
dependencies:
  tom_core_cloud_credentials: ^1.5.0
```

```dart
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
```

## Dependencies

`tom_core_kernel` (the exception base and the resilient HTTP client the token
request runs under), `http`, `crypto` (Signature Version 4's HMAC and SHA-256),
`dart:io` (a token file read),
`dart_jsonwebtoken` (the RS256 assertion of the Google grant) and
`pointycastle` (the RS256 and ES256 signatures of identity tokens, the RSA
signature of an instance identity document), and nothing else: no
`tom_core_server`.

## Documentation

- [doc/cloud_credentials.md](doc/cloud_credentials.md) — the guide: signing,
  tokens, verifying workload identities, failures.
- [doc/api/api_summary_index.md](doc/api/api_summary_index.md) — the API
  summary.

## Example

[`example/cloud_credentials_example.dart`](example/cloud_credentials_example.dart)
signs AWS's published example request and checks the signature, shows a
Google key file refused before it reaches the network, and a workload's AWS
identity proof refused by a server it was not made for:

```bash
dart run example/cloud_credentials_example.dart
```

## Tests

```bash
cd tom_core_cloud_credentials
dart test
```

The signer is held to AWS's published test vectors; the Google credential to a
scripted token endpoint, its assertion verified against the public half of a
throwaway key pair. The workload-identity verifiers run against a fake key-set
server, a fake STS that checks Signature Version 4 with the caller's secret, a
fake TokenReview API and recorded PKCS#7 signatures (`test/fixtures/aws_iid`);
STS against a fake that checks the signature with the caller's secret and
answers in the shape of AWS's documented responses; the Azure credentials
against scripted token endpoints.
No test reaches AWS, Google, Azure or a cluster.

---

Part of [Tom Core](../README.md).
