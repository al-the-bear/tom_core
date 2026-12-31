# Secrets

The secrets port of the Tom Framework: configuration values written as
references to a secret store, the provider interface a store implements, the
key-encryption key that wraps field encryption's data keys, and the
configuration a provider reads its own settings from. The member-by-member
reference is the [API summary](api/api_summary_secrets.md); how a server's
configuration uses it — sources, precedence, boot order — is
`tom_core_server`'s [configuration guide](../../tom_core_server/doc/configuration.md#secret-references).

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomSecrets` | abstract final class | The registered providers and the secrets resolved through them: `load`, `resolve`, `current`, `substitute`; `refresh`, `watch` and `startRefresh` for rotation |
| `TomSecretsProvider` | abstract class | A secret store, registered under the name references use |
| `TomMapSecretsProvider` | class | A provider answering from a map — tests and local development; writable |
| `TomWritableSecretsProvider` | abstract class | A store that can also be written: `putSecret`, `deleteSecret`, `listSecrets`, every write labelled with its `writer` |
| `TomSecretWritten` · `TomSecretListing` | class | What a write did (path, version); a secret as a listing answers it (path, labels, annotations, version, updated, writer) |
| `tomWriterLabels` · `tomLabelsMatch` | function | A write's labels with the writer's set; whether labels hold every wanted entry |
| `TomSecretValueForm` | enum | The forms of a value `putSecret` takes: text, fields, bytes, byte fields |
| `tomSecretValueForm` · `tomSecretValueRefused` | function | A value's form, `null` for none; the `secrets.write.invalid` refusal of a form a store does not take |
| `TomSecretReference` | class | A parsed `secret:<provider>:<path>[#<field>]` reference |
| `TomSecretPayload` | class | What a provider read: the whole secret at a path, or one field's value |
| `TomSecretSubscription` | class | A watcher's registration, ended by `cancel` |
| `TomSecretsRefresh` | class | What one refresh found: the references that changed and the ones that failed |
| `TomSecretsException` | class | A secret that could not be read or resolved, keyed `secrets.*` |
| `TomKeyEncryptionKey` | abstract class | What wraps field encryption's data keys, and never touches the database |
| `TomKeyEncryptionKeyFactory` | typedef | Builds the key of a `fieldEncryption.keys` entry of a registered kind |
| `TomKeyEncryptionKeyKinds` | abstract final class | The kinds a key-management service's package registers, and their factories |
| `TomSecretsConfiguration` | abstract interface class | The configuration a provider reads its own settings from |

`tom_core_server` depends on this package and re-exports it. The stores are
`tom_core_secrets_providers` (HashiCorp Vault, AWS Secrets Manager and
Parameter Store, Azure Key Vault, Google Cloud Secret Manager, Kubernetes
Secrets, one library each) and the Tom Secrets Manager's `tom_secrets_provider`;
both depend on this package, not on the server. This package depends on
`tom_core_kernel_base` alone.

## References

```text
secret:<provider>:<path>[#<field>]
```

The provider runs to the first colon after the prefix, so a path may hold
colons (an ARN does); the field follows the last `#`. A value is a reference
only when it **starts** with `secret:`.

`TomSecrets.load(values)` finds every reference anywhere in a tree of maps and
lists, fetches **each provider path once** however many of its fields are
named, and remembers the values. It is fatal: the first reference that cannot
be resolved throws, because a server that cannot read its secrets at start must
not start. `substitute(values)` then answers the tree with every reference
replaced by its secret — in place, so a secret keeps the precedence of the
source it was written in — and refuses one `load` never resolved
(`secrets.reference.unresolved`) rather than passing its text on.

```dart
TomSecrets.register(
  TomMapSecretsProvider('vault', {
    'secret/data/billing': {'password': 'pw-1', 'user': 'billing'},
  }),
);
final values = {'dbPassword': 'secret:vault:secret/data/billing#password'};
await TomSecrets.load(values);
final resolved = TomSecrets.substitute(values) as Map;
print(resolved['dbPassword']); // pw-1
```

`resolve(reference)` resolves one reference on demand, `current(reference)`
answers a resolved value, and `versionOf(reference)` the version the store
reported with it.

## Rotation

A value already read does not change when the store rotates it. Code holding a
credential that rotates watches its reference instead:

```dart
final subscription = TomSecrets.watch(
  'secret:vault:secret/data/billing#password',
  (value) => print('rotated'),
);
await TomSecrets.refresh();
subscription.cancel();
```

`refresh()` fetches every resolved reference again and calls the watchers of
those whose value changed; `startRefresh(every)` does so on a timer until
`stopRefresh()`. A refresh is fail-soft where the load is fatal: a reference it
cannot fetch keeps its last value, is logged and is listed in
`TomSecretsRefresh.failed`. `reset()` stops the timer, closes every provider and
forgets every value and watcher.

## Writing a provider

A store is reached through a `TomSecretsProvider`:

```dart quote
abstract class TomSecretsProvider {
  String get name;
  Future<TomSecretPayload> fetch(TomSecretReference reference);
  Future<void> close() async {}
}
```

`fetch` receives the whole reference — provider, path and field — and answers a
`TomSecretPayload` in one of two shapes:

- **the whole secret at the path** (`TomSecretPayload(data, version: ...)`):
  the secret as a `String`, or a `Map<String, Object?>` for one with several
  members, and the store's version when it reports one. The payload, not the
  provider, picks the field: a map is read by key, and a string that holds a
  JSON object is decoded for a field, the shape a store that keeps one JSON
  string needs; a member that is not a string is handed on JSON-encoded.
  `TomSecrets` fetches such a path once however many of its fields are named,
  so they come from one version of the secret.
- **the value of exactly the field named** (`TomSecretPayload.field(value,
  version: ...)`), from a store that reads one field at a time (the Tom Secrets
  Manager's `local` provider); each reference is then fetched on its own.

`fetch` throws `TomSecretsException` — `secrets.fetch.not_found` for a secret
the store does not hold, `secrets.fetch.failed` for anything else — and never
puts a secret's value in a message. `TomSecrets.register` installs a provider
under its `name`, replacing one of that name. A complete provider of one's own,
step 1 of the example:

```dart
class PrefixProvider implements TomSecretsProvider {
  @override
  String get name => 'prefix';

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async =>
      TomSecretPayload('hello ${reference.path}', version: '1');

  @override
  Future<void> close() async {}
}
```

`TomMapSecretsProvider(name, secrets)` answers from a map — for tests, and for
local development where a deployment's secrets come from a file nobody commits.
Changing its `secrets` map simulates a rotation.

### The provider's own settings

A provider configures its store from a key of the server's configuration
(`secrets.vault`, `secrets.aws`, `secrets.azure`). It reads that key through a
`TomSecretsConfiguration` — `exists(key)` first, then `get(key)`, a key being a
dotted path into nested maps or a top-level key — so it does not depend on the
server. A provider given none reads `TomSecretsConfiguration.current`: the
installed `source`, asked on every read, or an empty configuration.
`tom_core_server`'s `TomServerConfigResourceProvider` implements the interface
and installs itself as the source as soon as a configuration is supplied.
Outside a server, or in a test, `TomSecretsConfiguration.from(map)` answers
from a map:

```dart
final config = TomSecretsConfiguration.from({
  'secrets': {
    'vault': {'address': 'https://vault.internal:8200'},
  },
});
print(config.get('secrets.vault.address')); // https://vault.internal:8200
```

## Writing to a store

A store that can be written implements `TomWritableSecretsProvider` beside
`fetch` — for synchronisation: a secrets manager keeping chosen secrets in step
with a cloud's store or a cluster's Secrets.

```dart
// Any writable store; the providers package's AWS, Azure, Google Cloud and
// Kubernetes providers implement the same interface.
final TomWritableSecretsProvider store =
    TomMapSecretsProvider('memory', {}, writer: 'sync-node-a');
final written = await store.putSecret('prod/db', {'user': 'billing', 'password': pw},
    labels: {'app': 'billing'});
final mine = await store.listSecrets(
    labels: {TomWritableSecretsProvider.writerLabel: 'sync-node-a'});
await store.deleteSecret('prod/old');
```

| Member | What it does |
| --- | --- |
| `writer` | Who the provider writes as: every secret it writes carries the label `tom-writer` (`TomWritableSecretsProvider.writerLabel`) with it, whatever the labels given say. |
| `putSecret(path, value, {labels})` | Stores `value` — a `String`, or a `Map<String, String>` of fields, kept as fields where the store has them and as JSON otherwise; or bytes, a `List<int>` or a `Map<String, List<int>>` ([Values that are bytes](#values-that-are-bytes)) — as the new current version, creating the secret; its labels are set to `labels` plus the writer's. Answers `TomSecretWritten` (path, version). |
| `deleteSecret(path)` | Deletes the secret with every version; answers whether there was one. |
| `listSecrets({labels, prefix})` | The secrets whose labels hold every entry of `labels` and whose path starts with `prefix` — `{writerLabel: writer}` lists this writer's own — as `TomSecretListing`s (path, labels, version and updated where the store says). |

A label the store's alphabet refuses (Google Cloud and Kubernetes have
narrow ones) is refused before anything is sent. `TomMapSecretsProvider` is
writable, numbering versions from 1 — the provider a test of a synchroniser
writes to.

### Values that are bytes

A value that is no UTF-8 text — a PKCS #12 file, a Java keystore, a DER
certificate — is written as bytes: a `List<int>`, or a `Map<String, List<int>>`
of fields, each byte 0 to 255. `tomSecretValueForm(value)` names a value's form
(`TomSecretValueForm`: `text`, `fields`, `bytes`, `byteFields`), `null` for a
value `putSecret` takes in no form. A store that cannot hold a form refuses it
before anything is sent, with `tomSecretValueRefused` — `secrets.write.invalid`
naming the forms it takes and, in the parameter `form`, the one given, never
the value:

```dart
await store.putSecret('tls/keystore', await File('server.p12').readAsBytes());
await store.putSecret('tls/pair', {
  'cert.der': certBytes,
  'password': utf8.encode(keystorePassword),
});
```

Reading stays text: a configuration value read from bytes is their UTF-8, and
bytes that are not are refused (`TomMapSecretsProvider`:
`secrets.fetch.binary_not_text`). `TomMapSecretsProvider` keeps a copy of the
bytes written.

## Key-encryption keys

`tom_core_server`'s field encryption keeps its data keys in the database, each
wrapped under a `TomKeyEncryptionKey` that never touches it. The server builds
an application-held AES key itself, the kind
`TomKeyEncryptionKeyKinds.applicationKeyKind` (`aes`). A key held by a
key-management service is built by the factory its provider package registered
for its kind, from the rest of the `fieldEncryption.keys` entry:

```dart quote
abstract class TomKeyEncryptionKey {
  String get id;
  Future<List<int>> wrap(List<int> dataKey, {required String keyId});
  Future<List<int>> unwrap(List<int> wrapped, {required String keyId});
}
```

`TomKeyEncryptionKeyKinds.register(kind, factory)` registers a kind, replacing
an earlier factory of it; `kinds` lists them and `factoryFor(kind)` answers one.
`tom_core_secrets_providers` registers `aws-kms`, `azure-keyvault`, `gcp-kms`
and `vault-transit`, `tom_core_pkcs11` registers `pkcs11`. Registering `aes` or
an empty kind throws `secrets.kek.kind_reserved`.

**A kind that takes a credential.** A key service is reached with the
installation's workload identity, and no credential is kept. A KMIP or PKCS #11
HSM that cannot trust one is the exception: its kind is registered with
`takesCredential: true`, and whoever keeps the credential —
`tom_core_server`'s tenant key-encryption key keeps an HSM's PIN in the
tenant's own data source — hands it to the factory, when the key is built,
under `TomKeyEncryptionKeyKinds.credentialSetting` as a `TomProtectedValue`.
`takesCredential(kind)` says whether a kind takes one.

## Error keys

Every failure is a `TomSecretsException`, a `TomException` of the kernel base.
It carries no client-facing message: secrets fail at a server's start or in a
refresh, never in a request. A message names the reference or the path, never a
secret's value.

| Key | Raised by | When |
| --- | --- | --- |
| `secrets.reference.malformed` | `TomSecretReference.parse` | A reference without the `secret:` prefix, without a provider or path, or with an empty path or field. |
| `secrets.reference.unresolved` | `TomSecrets.current`, `TomSecrets.substitute` | A reference that `load` or `resolve` never resolved. |
| `secrets.provider.unknown` | `load`, `resolve` | No provider is registered under the reference's provider name. |
| `secrets.field.required` | `load`, `resolve` | The secret holds several values and the reference names no field. |
| `secrets.field.missing` | `load`, `resolve` | The secret has no member of the field's name. |
| `secrets.fetch.not_found` | a provider's `fetch` | The store holds nothing at the path. |
| `secrets.fetch.binary_not_text` | `TomMapSecretsProvider.fetch` | The secret was written as bytes that are not UTF-8 text, so it is no configuration value. |
| `secrets.fetch.failed` | a provider's `fetch`; `load`, `resolve` | Anything else a fetch fails with — a provider exception that is not a `TomSecretsException` is wrapped in this key, with the original as `rootException`. |
| `secrets.write.invalid` | a writable provider's `putSecret` | A path, label or value the store does not take. |
| `secrets.write.denied` | a writable provider | The store refused for want of permission. |
| `secrets.write.unsupported` | a writable provider | This instance cannot write (a store read from mounted files). |
| `secrets.write.not_found` | a writable provider | The secret vanished between two steps of a write. |
| `secrets.write.conflict` | a writable provider | Another writer changed it at the same time, still after a retry. |
| `secrets.write.failed` | a writable provider | Anything else: the store unreachable, an unexpected answer. |
| `secrets.kek.kind_reserved` | `TomKeyEncryptionKeyKinds.register` | The kind is `aes` or empty. |

A provider package adds its own `secrets.<store>.*` keys for its configuration
and login failures, and `secrets.kek.config.invalid` for a key entry it cannot
build.

## Verification

`test/secrets_test.dart` covers parsing references, reading a payload's fields,
resolving and substituting references (one fetch per path, unknown providers and
paths, a provider's own exception wrapped, unloaded references refused) and
rotation (watchers, versions, fail-soft refresh, `startRefresh`).
`test/writable_secrets_test.dart` covers the write side on the map provider
(versions, the writer label, listing by labels and prefix, delete, an invalid
value, the value forms, bytes kept and read back as text, a form refused). `test/key_encryption_key_test.dart` covers the kind registry and
`test/secrets_configuration_test.dart` the configuration interface.
`example/secrets_example.dart` walks references, rotation, a provider of one's
own, the configuration and a key kind in five checked steps;
`test/example_test.dart` runs it. Nothing needs an external store.

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | `secrets.dart` | `Timer`, for `startRefresh` |
| `dart:convert` | dart | `secrets.dart` | `jsonDecode` / `jsonEncode`, for a field of a JSON secret |
| `tom_core_kernel_base` | package | `secrets.dart` | `TomException`, the base of `TomSecretsException`; `tomLog` |
