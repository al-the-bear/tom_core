# Tom Core Secrets API Reference: Secrets

The secrets port of the Tom Framework: secret references in configuration and
the stores they are resolved from, the key-encryption key of field encryption
with the kinds a key-management service's package registers, and the
configuration a provider reads its own settings from. The guide is
[secrets.md](../secrets.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [TomSecretsException](#tomsecretsexception)
  - [TomSecretReference](#tomsecretreference)
  - [TomSecretPayload](#tomsecretpayload)
  - [TomSecretsProvider](#tomsecretsprovider)
  - [TomMapSecretsProvider](#tommapsecretsprovider)
  - [TomWritableSecretsProvider](#tomwritablesecretsprovider)
  - [TomSecretWritten](#tomsecretwritten)
  - [TomSecretListing](#tomsecretlisting)
  - [TomSecretSubscription](#tomsecretsubscription)
  - [TomSecretsRefresh](#tomsecretsrefresh)
  - [TomSecrets](#tomsecrets)
  - [TomKeyEncryptionKey](#tomkeyencryptionkey)
  - [TomKeyEncryptionKeyKinds](#tomkeyencryptionkeykinds)
  - [TomSecretsConfiguration](#tomsecretsconfiguration)
- [Enums](#enums)
- [Global Functions and Constants](#global-functions-and-constants)

## Overview

Source: `lib/src/secrets.dart`, `lib/src/key_encryption_key.dart`,
`lib/src/secrets_configuration.dart`, `lib/src/writable_secrets.dart`, exported
by `lib/tom_core_secrets.dart`.

`TomSecrets` resolves configuration values written as
`secret:<provider>:<path>[#<field>]` through the `TomSecretsProvider` registered
under the provider name. A boot calls `TomSecrets.load` with its merged
configuration sources before it builds its configuration, and `substitute`
puts each secret in place of its reference, so a secret has the precedence of
the source it was written in. `TomSecretReference` parses a reference,
`TomSecretPayload` is what a provider read, `TomMapSecretsProvider` answers
from a map (and can be written), `watch` / `refresh` / `startRefresh` carry
rotation
(`TomSecretSubscription`, `TomSecretsRefresh`), and every failure is a
`TomSecretsException`.

`TomKeyEncryptionKey` is what wraps field encryption's data keys;
`TomKeyEncryptionKeyKinds` holds the factory each key-management service's
package registers for its kind of `fieldEncryption.keys` entry.
`TomSecretsConfiguration` is the configuration a provider reads its settings
from; `tom_core_server`'s `TomServerConfigResourceProvider` implements it.

## Class Hierarchy

```text
TomException  (tom_core_kernel_base)
    └── TomSecretsException

TomSecrets  (abstract final)
TomSecretsProvider  (abstract)
    └── TomWritableSecretsProvider  (abstract, implements)
            └── TomMapSecretsProvider  (implements)
TomSecretWritten
TomSecretListing
TomSecretReference
TomSecretPayload
TomSecretSubscription
TomSecretsRefresh

TomKeyEncryptionKey  (abstract)
TomKeyEncryptionKeyKinds  (abstract final)
TomSecretsConfiguration  (abstract interface)
```

## Classes

### TomSecretsException

A failure to read or resolve a secret, keyed `secrets.<area>.<condition>`.
Never names a secret's value — only its reference or path.

- **Extends:** `TomException` (`tom_core_kernel_base`)

| `key` | Condition |
| --- | --- |
| `secrets.reference.malformed` | A reference that is not `secret:<provider>:<path>[#<field>]`, or names an empty path or field. |
| `secrets.reference.unresolved` | A reference `TomSecrets.load` or `resolve` never resolved, read through `current` or `substitute`. |
| `secrets.provider.unknown` | No provider is registered under the reference's provider name. |
| `secrets.field.required` | The secret holds several values and the reference names no field. |
| `secrets.field.missing` | The secret has no member of the field's name. |
| `secrets.fetch.not_found` | The provider's store holds nothing at the path. |
| `secrets.fetch.failed` | Any other fetch failure; a provider exception that is not a `TomSecretsException` is wrapped in it as `rootException`. |
| `secrets.kek.kind_reserved` | `TomKeyEncryptionKeyKinds.register` was given `applicationKeyKind` (`aes`) or an empty kind. |

`parameters` carries the `reference`, or the `provider` and `path`; a
`secrets.kek.kind_reserved` failure the `kind`. Raised at a server's start or
by a refresh, never on behalf of a client request, so it carries no
client-facing message.

#### Constructors

```dart
TomSecretsException(
  String key,
  String defaultUserMessage, {
  Map<String, Object?>? parameters,
  Object? rootException,
})
```

### TomSecretReference

A parsed `secret:<provider>:<path>[#<field>]` reference. The provider runs to
the first colon after the prefix, so a path may hold colons; the field follows
the last `#`. Two references are equal when their text is.

#### Constructors

```dart
const TomSecretReference(this.provider, this.path, [this.field])
```

#### Factory Constructors

```dart
factory TomSecretReference.parse(String text)
```

| Factory | Description |
| --- | --- |
| `parse` | Parses `text`. Throws `TomSecretsException` `secrets.reference.malformed` for text without the prefix, without a provider or path, or with an empty path or field. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `prefix` | `String` | The prefix every reference starts with, `secret:` (a `const`). |

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `provider` | `String` | The provider's registered name. |
| `path` | `String` | Where the secret lives in the provider's own terms — a Vault API path, a secret id or ARN, a Key Vault secret name. |
| `field` | `String?` | The member of a multi-valued secret to take, or `null` for the whole. |
| `hashCode` | `int` | *(getter)* *(override)* Derived from the reference's text, so equal references hash alike. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `isReference` | `static bool isReference(Object? value)` | Whether `value` is a `String` starting with `prefix`. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `toString` | `String toString()` | The reference as written: `secret:<provider>:<path>[#<field>]`. The key `TomSecrets` stores values and watchers under. |

#### Operators

| Operator | Signature | Description |
| --- | --- | --- |
| `==` | `bool operator ==(Object other)` | Equal when `other` is a `TomSecretReference` with the same text. |

### TomSecretPayload

What a provider read for a reference: the whole secret at its path, or the
value of exactly the field it names.

#### Constructors

```dart
const TomSecretPayload(this.data, {this.version})
const TomSecretPayload.field(String this.data, {this.version})
```

The first is the whole secret at a path, from which every field referenced at
that path is read; `.field` is the value of exactly the field the fetched
reference names (its default field when it names none), from a store that
reads one field at a time.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `data` | `Object` | The secret: a `String`, or a `Map<String, Object?>` for a secret with several members. |
| `version` | `String?` | The store's version of the secret, when it reports one. |
| `isField` | `bool` | Whether `data` is the value of the reference's field alone (`.field`). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `valueOf` | `String valueOf(TomSecretReference reference)` | The value `reference` names. A `.field` payload is its `data`. Without a field, `data` must be a `String` (`secrets.field.required` otherwise). With a field, the member of a map — or of the JSON object a string decodes to — is taken; a member that is not a string is JSON-encoded; an absent one is `secrets.field.missing`. |

### TomSecretsProvider

A secret store. Implemented once per store and registered with
`TomSecrets.register` under `name`, the middle part of the references that
address it.

```dart
abstract class TomSecretsProvider {
  String get name;
  Future<TomSecretPayload> fetch(TomSecretReference reference);
  Future<void> close() async {}
}
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | *(getter)* The name references use for this store (`vault`, `aws`, `azure`, `local`). |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | Reads the secret `reference` names: the whole secret at its path (`TomSecretPayload`, every field referenced at that path taken from it), or the value of exactly its field (`TomSecretPayload.field`; each other field of the path is then fetched on its own). Throws `TomSecretsException` — `secrets.fetch.not_found` for a secret the store does not hold, `secrets.fetch.failed` for anything else — and never puts the value in a message. |
| `close` | `Future<void> close()` | Releases anything the provider holds open; the default holds nothing. Called by `TomSecrets.reset`. |

### TomMapSecretsProvider

A provider over a map — for tests, and for local development where a
deployment's secrets come from a file nobody commits. Writable: it keeps
labels per path and numbers versions from 1.

- **Implements:** `TomWritableSecretsProvider`

#### Constructors

```dart
TomMapSecretsProvider(this.name, Map<String, Object> secrets, {this.writer = 'tom'})
```

`secrets` is copied.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `name` | `String` | The provider name references use. |
| `writer` | `String` | Who it writes as. |
| `secrets` | `Map<String, Object>` | The secrets, by path — a `String` or a map of members, or the bytes `putSecret` stored (a copy). Change them to simulate a rotation. |
| `labels` | `Map<String, Map<String, String>>` | The labels of each written path. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `fetch` | `Future<TomSecretPayload> fetch(TomSecretReference reference)` | The entry at the reference's path, with its version once written; `secrets.fetch.not_found` when there is none. Bytes are read as their UTF-8 text, `secrets.fetch.binary_not_text` when they are none. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | Stores a value of any `TomSecretValueForm` (bytes as a copy); the next version. |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Removes it; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | By labels and prefix, sorted by path. |
| `close` | `Future<void> close()` | Does nothing. |

### TomWritableSecretsProvider

A secret store that can be written — for synchronisation.

- **Implements:** `TomSecretsProvider`

| Member | Signature | Description |
| --- | --- | --- |
| `writerLabel` | `static const String writerLabel = 'tom-writer'` | The label every write carries. |
| `writer` | `String get writer` | Who this provider writes as. |
| `putSecret` | `Future<TomSecretWritten> putSecret(String path, Object value, {Map<String, String> labels = const {}})` | The new current version — a `String`, a `Map<String, String>`, or bytes: a `List<int>` or a `Map<String, List<int>>` (`TomSecretValueForm`) — the secret created when there is none, its labels `labels` plus the writer's. A form the store cannot hold is refused before anything is sent (`tomSecretValueRefused`). |
| `deleteSecret` | `Future<bool> deleteSecret(String path)` | Deletes it with every version; whether there was one. |
| `listSecrets` | `Future<List<TomSecretListing>> listSecrets({Map<String, String> labels = const {}, String prefix = ''})` | The secrets whose labels hold every entry of `labels` and whose path starts with `prefix`. |

Failures: `secrets.write.denied`, `.invalid`, `.unsupported`, `.not_found`,
`.conflict`, `.failed`.

### TomSecretWritten

`const TomSecretWritten(String path, {String? version})` — what a write did.

### TomSecretListing

`const TomSecretListing({required String path, Map<String, String> labels = const {}, Map<String, String> annotations = const {}, String? version, DateTime? updated})`
— a secret as a listing answers it; `annotations` where the store keeps them
(a Kubernetes Secret), else empty; `writer` is its `tom-writer` label.

### TomSecretSubscription

A watcher's registration, returned by `TomSecrets.watch`. It has no public
constructor.

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `cancel` | `void cancel()` | Stops the watcher being called. |

### TomSecretsRefresh

What one `TomSecrets.refresh` found.

#### Constructors

```dart
const TomSecretsRefresh({this.changed = const [], this.failed = const []})
```

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `changed` | `List<String>` | The references whose value changed. |
| `failed` | `List<String>` | The references that could not be fetched, kept at their last value. |

### TomSecrets

The registered providers and the secrets resolved through them. All members
are static. A boot registers its providers, calls `load` with its merged
configuration sources (`tom_core_server`'s
`TomBaseServerConfiguration.collectSources(args)`), and then builds its
configuration, whose values `substitute` resolves (`getDefaultValues` in a
server). The first load is
fatal on any failure; a `refresh` keeps the last value of a reference it
cannot fetch.

```dart
abstract final class TomSecrets {
  static void register(TomSecretsProvider provider);
  static Map<String, TomSecretsProvider> get providers;
  static Set<String> get references;
  static Future<void> load(Object? values);
  static Future<String> resolve(String reference);
  static String current(String reference);
  static String? versionOf(String reference);
  static Object? substitute(Object? values);
  static TomSecretSubscription watch(
    String reference,
    void Function(String value) onChange,
  );
  static Future<TomSecretsRefresh> refresh();
  static void startRefresh(Duration every);
  static void stopRefresh();
  static Future<void> reset();
}
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `providers` | `Map<String, TomSecretsProvider>` | *(getter)* The registered providers, by name (unmodifiable). |
| `references` | `Set<String>` | *(getter)* The references resolved so far (unmodifiable). |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register(TomSecretsProvider provider)` | Registers `provider` under its name, replacing one of that name. |
| `load` | `static Future<void> load(Object? values)` | Resolves every reference `values` holds — strings anywhere in the tree — fetching each provider path once however many fields of it are named, and remembers the values. Throws `TomSecretsException` on the first reference it cannot resolve. |
| `resolve` | `static Future<String> resolve(String reference)` | Resolves `reference` now and answers its value; fails as `load` does. |
| `current` | `static String current(String reference)` | The resolved value of `reference`; `secrets.reference.unresolved` when it was never loaded. |
| `versionOf` | `static String? versionOf(String reference)` | The version the store reported with the current value of `reference` (`TomSecretPayload.version`); `null` when it reports none or the reference was never resolved. |
| `substitute` | `static Object? substitute(Object? values)` | `values` with every reference replaced by its resolved value, maps and lists walked; `secrets.reference.unresolved` for a reference not loaded, never its text left in place. |
| `watch` | `static TomSecretSubscription watch(String reference, void Function(String value) onChange)` | Calls `onChange` with the new value whenever a `refresh` finds `reference` changed. |
| `refresh` | `static Future<TomSecretsRefresh> refresh()` | Fetches every resolved reference again and calls the watchers of those that changed; a watcher that throws is logged. A reference that cannot be fetched keeps its value and is listed in `failed`. |
| `startRefresh` | `static void startRefresh(Duration every)` | Refreshes every `every` until `stopRefresh`, replacing a running timer. |
| `stopRefresh` | `static void stopRefresh()` | Stops the periodic refresh. |
| `reset` | `static Future<void> reset()` | Stops the timer, closes every provider and forgets every provider, value and watcher — a server's shutdown, and test support. |

### TomKeyEncryptionKey

A key-encryption key: what wraps the data keys, and never touches the database.
`wrap` and `unwrap` are asynchronous, so an implementation may call out to a
key-management service. `tom_core_server` implements it for an
application-held AES key (`TomAesKeyEncryptionKey`);
`tom_core_secrets_providers` implements it for AWS KMS
(`TomAwsKmsKeyEncryptionKey`), Vault Transit
(`TomVaultTransitKeyEncryptionKey`) and Azure Key Vault
(`TomAzureKeyVaultKeyEncryptionKey`), each registered as a `fieldEncryption`
key kind.

#### Properties

| Property | Type | Description |
| --- | --- | --- |
| `id` | `String` | *(getter)* The key's id, recorded with every data key it wraps. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `wrap` | `Future<List<int>> wrap(List<int> dataKey, {required String keyId})` | `dataKey`, wrapped; `keyId` is the data key's id, bound into the wrapping so a wrapped key cannot be passed off as another. |
| `unwrap` | `Future<List<int>> unwrap(List<int> wrapped, {required String keyId})` | The data key `wrapped` holds; throws when it was not wrapped by this key for `keyId`. |

### TomKeyEncryptionKeyKinds

The kinds of key-encryption key provider packages registered, and the factory
of each. `tom_core_server`'s `TomFieldEncryption.configure` builds a
`fieldEncryption.keys` entry of a registered kind with its factory; the
application-held AES key (`applicationKeyKind`) it builds itself.

```dart
abstract final class TomKeyEncryptionKeyKinds {
  static const String applicationKeyKind = 'aes';
  static const String credentialSetting = 'credential';
  static void register(
    String kind,
    TomKeyEncryptionKeyFactory factory, {
    bool takesCredential = false,
  });
  static Iterable<String> get kinds;
  static TomKeyEncryptionKeyFactory? factoryFor(String kind);
  static bool takesCredential(String kind);
}
```

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `applicationKeyKind` | `String` | `'aes'` (a `const`): the kind of an application-held AES key, which the server builds itself and no package may register. |
| `credentialSetting` | `String` | `'credential'` (a `const`): the setting a factory of a kind that takes a credential finds it under — a `TomProtectedValue` (tom_crypto), handed over when the key is built and never stored with the settings. |
| `kinds` | `Iterable<String>` | *(getter)* The registered kinds, without `applicationKeyKind`. |

#### Static Methods

| Method | Signature | Description |
| --- | --- | --- |
| `register` | `static void register(String kind, TomKeyEncryptionKeyFactory factory, {bool takesCredential = false})` | Lets a `fieldEncryption.keys` entry of `kind` build its key with `factory` — how a provider package offers a key held by its key-management service. `takesCredential` marks a kind whose service cannot trust a workload identity (a KMIP or PKCS #11 HSM) and is reached with a credential, found under `credentialSetting`. Registering a kind again replaces its factory and its mark. Throws `TomSecretsException` `secrets.kek.kind_reserved` for `applicationKeyKind` or an empty kind. |
| `factoryFor` | `static TomKeyEncryptionKeyFactory? factoryFor(String kind)` | The factory registered for `kind`, or `null` when none is. |
| `takesCredential` | `static bool takesCredential(String kind)` | Whether `kind` was registered as taking a credential. |

### TomSecretsConfiguration

The configuration a secrets provider reads its own settings from (`secrets.vault`,
`secrets.aws`, `secrets.azure`). A key may be a dotted path into nested maps or
a top-level key. `tom_core_server`'s `TomServerConfigResourceProvider`
implements it and installs itself as the `current` source.

```dart
abstract interface class TomSecretsConfiguration {
  factory TomSecretsConfiguration.from(Map<String, Object?> values);
  bool exists(String key);
  Object? get(String key);
  static set source(TomSecretsConfiguration Function()? source);
  static TomSecretsConfiguration get current;
}
```

#### Factory Constructors

| Constructor | Signature | Description |
| --- | --- | --- |
| `from` | `factory TomSecretsConfiguration.from(Map<String, Object?> values)` | A configuration answering from `values`: the dotted path first, then the literal top-level key. For tests, and for a provider configured outside a server. |

#### Static Properties

| Property | Type | Description |
| --- | --- | --- |
| `source` | `TomSecretsConfiguration Function()?` | *(setter)* What `current` answers from; `null` removes it. `tom_core_server` installs its active configuration provider here as soon as one is supplied. |
| `current` | `TomSecretsConfiguration` | *(getter)* The configuration a provider reads when it is given none: the installed `source`, asked on every read, or an empty configuration when none is installed. |

#### Methods

| Method | Signature | Description |
| --- | --- | --- |
| `exists` | `bool exists(String key)` | Whether `key` is configured; a key configured as `null` exists. |
| `get` | `Object? get(String key)` | The value of `key`. Gate on `exists` first: what an unknown key answers is the implementation's (the server's answers the key itself, `from`'s `null`). |

## Enums

### TomSecretValueForm

The forms of a value `TomWritableSecretsProvider.putSecret` takes; `description`
is how a refusal names one.

| Value | Description |
| --- | --- |
| `text` | A `String`. |
| `fields` | A `Map<String, String>` of fields. |
| `bytes` | A `List<int>` of bytes (each 0 to 255): a value that is no text. |
| `byteFields` | A `Map<String, List<int>>` of fields whose values are bytes. |

## Global Functions and Constants

| Function | Signature | Description |
| --- | --- | --- |
| `tomWriterLabels` | `Map<String, String> tomWriterLabels(Map<String, String> labels, String writer)` | `labels` with the writer label set to `writer`. |
| `tomLabelsMatch` | `bool tomLabelsMatch(Map<String, String> labels, Map<String, String> wanted)` | Whether `labels` holds every entry of `wanted`. |
| `tomSecretValueForm` | `TomSecretValueForm? tomSecretValueForm(Object value)` | The form of `value` as `putSecret` takes it; `null` for none, bytes outside 0 to 255 included. |
| `tomSecretValueRefused` | `TomSecretsException tomSecretValueRefused(String provider, String path, Object value, {Set<TomSecretValueForm> accepted = const {TomSecretValueForm.text, TomSecretValueForm.fields}})` | The `secrets.write.invalid` refusal of a value whose form the store does not take: names the forms in `accepted` and, in the parameter `form`, the one given — never the value. |

| Typedef | Definition | Source |
| --- | --- | --- |
| `TomKeyEncryptionKeyFactory` | `Future<TomKeyEncryptionKey> Function(String id, Map<String, Object?> settings)` — builds the key-encryption key `id` of a `fieldEncryption.keys` entry from the entry, for a kind registered with `TomKeyEncryptionKeyKinds.register` | `key_encryption_key.dart` |
