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
Framework: AWS Signature Version 4 and Google service-account access tokens,
without [Tom Core Server](../tom_core_server/README.md).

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
- `TomCloudCredentialException` — what a credential raises when it cannot
  supply one, transient or permanent.

`tom_core_server` depends on this package and re-exports it from its barrel,
so a server names these types through its own import. `tom_core_message_bus_aws`,
`tom_core_message_bus_gcp` and `tom_core_secrets_providers` take them from here.

## Installation

```yaml
dependencies:
  tom_core_cloud_credentials: ^1.0.0
```

```dart
import 'package:tom_core_cloud_credentials/tom_core_cloud_credentials.dart';
```

## Dependencies

`tom_core_kernel` (the exception base and the resilient HTTP client the token
request runs under), `http`, `crypto` (Signature Version 4's HMAC and SHA-256)
and `dart_jsonwebtoken` (the RS256 assertion of the Google grant), and nothing
else: no `tom_core_server`.

## Documentation

- [doc/cloud_credentials.md](doc/cloud_credentials.md) — the guide: signing,
  tokens, failures.
- [doc/api/api_summary_index.md](doc/api/api_summary_index.md) — the API
  summary.

## Example

[`example/cloud_credentials_example.dart`](example/cloud_credentials_example.dart)
signs AWS's published example request and checks the signature, and shows a
Google key file refused before it reaches the network:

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
throwaway key pair. No test reaches AWS or Google.

---

Part of [Tom Core](../README.md).
