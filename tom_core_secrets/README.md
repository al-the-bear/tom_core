# tom_core_secrets

Published on pub.dev as [`tom_core_secrets` 1.4.0](https://pub.dev/packages/tom_core_secrets).

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and published on pub.dev.
>
> **⚠️ Work in progress — unstable API.** The Tom Core packages are under active
> development and not yet stable. Their version numbers carry no promise about
> API maturity: they are publishing counters, not semver. The patch number is
> bumped on every change — **including breaking changes** — so a patch bump may
> break you. Expect the public surface to shift without notice. Not recommended
> for production use yet.

The secrets port of the Tom Framework: what a secret store implements and what
a server resolves its secret references through, without
[Tom Core Server](../tom_core_server/README.md).

## Overview

A configuration value may be written as a reference to a secret store,
`secret:<provider>:<path>[#<field>]`, and is resolved before the configuration
is built. A store's provider needs one thing from the framework for that: the
interface it implements. Taking it from `tom_core_server` brought the whole
server with it — its database drivers, PDF renderer, OpenTelemetry and shelf.
This package holds the interface and what goes with it, on
`tom_core_kernel_base` alone:

- **References** — `TomSecrets` loads every reference of a configuration
  tree, each provider path once, substitutes the secrets in place, and keeps
  them current: `watch` a reference, `refresh` or `startRefresh` re-read the
  stores fail-soft. `TomSecretReference` parses a reference,
  `TomSecretPayload` is what a provider read, and every failure is a
  `TomSecretsException`.
- **Providers** — `TomSecretsProvider` is what a store implements;
  `TomMapSecretsProvider` answers from a map, for tests and local development.
  A provider reads its own settings through `TomSecretsConfiguration`.
- **Writing** — `TomWritableSecretsProvider` is what a store that can be
  written implements, for synchronisation: `putSecret` (a new version, with
  labels; text, fields, or bytes — `List<int>`, `Map<String, List<int>>` —
  for a value that is no text), `deleteSecret`, `listSecrets` by labels and
  prefix; every write is labelled with its writer (`tom-writer`).
  `TomMapSecretsProvider` is one.
- **Key-encryption keys** — `TomKeyEncryptionKey` wraps the data keys of
  `tom_core_server`'s field encryption; `TomKeyEncryptionKeyKinds` holds the
  factory a key-management service's package registers for its kind.

`tom_core_server` depends on this package and re-exports it, and its
`TomServerConfigResourceProvider` is the configuration providers read. The
stores are `tom_core_secrets_providers` (HashiCorp Vault, AWS Secrets Manager
and Parameter Store, Azure Key Vault, Google Cloud Secret Manager, Kubernetes
Secrets, in `tom_core_extensions`) and the Tom Secrets Manager's
`tom_secrets_provider`.

## Installation

```yaml
dependencies:
  tom_core_secrets: ^1.4.0
```

```dart
import 'package:tom_core_secrets/tom_core_secrets.dart';
```

A server takes these types through `package:tom_core_server`'s own import.

## Usage

```dart
TomSecrets.register(
  TomMapSecretsProvider('vault', {
    'secret/data/billing': {'password': 'pw-1', 'user': 'billing'},
  }),
);
final values = {'dbPassword': 'secret:vault:secret/data/billing#password'};
await TomSecrets.load(values);
print((TomSecrets.substitute(values) as Map)['dbPassword']); // pw-1
```

The [guide](doc/secrets.md) covers references, rotation, writing a provider,
the provider's settings, key-encryption keys and the error keys; the
[API summary](doc/api/api_summary_secrets.md) lists every member.
`example/secrets_example.dart` runs every step with its results checked.

## Dependencies

| Package | For |
| --- | --- |
| `tom_core_kernel_base` | `TomException`, the base of `TomSecretsException`, and the logger |

## Documentation

| Document | What it covers |
| --- | --- |
| [doc/secrets.md](doc/secrets.md) | The guide |
| [doc/api/api_summary_index.md](doc/api/api_summary_index.md) | The API summaries |
| [CHANGELOG.md](CHANGELOG.md) | What changed, by version |

## Tests

```bash
cd tom_core_secrets
dart test
```

References, payloads, resolving, rotation, writing, the key kinds, the
configuration and the example, against an in-memory provider. No test reaches a secret store.

---

Part of [Tom Core](../README.md).
