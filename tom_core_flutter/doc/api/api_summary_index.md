# Tom Core Flutter API Reference: Index

Per-module API summaries for `tom_core_flutter` — the Flutter extension layer of
Tom Core. It re-exports all of `tom_core_kernel` (see that package's docs for
the kernel API) and adds the Flutter-specific surface documented here.

> `tom_core_flutter` also re-exports `tom_reflection` and its generated code.
> Those APIs are documented in the `tom_reflection` package.

## Quick Navigation

| Module | Summary | What it provides |
| --- | --- | --- |
| Configuration | [api_summary_configuration.md](api_summary_configuration.md) | Machine-scoped client settings (`TomBaseClientConfiguration`, `TomSetting`, stores) and their composition with the narrower preference scopes. |
| Little Things | [api_summary_little_things.md](api_summary_little_things.md) | Client-side exception types (`TomClientException`, `TomClientUIException`). |
| Preferences | [api_summary_preferences.md](api_summary_preferences.md) | Device-stored preferences (`TomDevicePreferences`, per-platform stores) and the account store's client (`TomUserPreferencesClient`). |
| Resources | [api_summary_resources.md](api_summary_resources.md) | Typed config properties (`TomProperty` and typed subclasses) and the asset source of the resource hierarchies. |
| Runtime | [api_summary_runtime.md](api_summary_runtime.md) | Compile-time platform selection (`clientPlatformUtils`). |
| Security | [api_summary_security.md](api_summary_security.md) | The client second-factor flow (`Tom2FAFlowPanel`, `Tom2FAFlowController`), its pluggable mechanism registry, the shipped TOTP mechanism, the code-scanner contract (`TomCodeScanner`) an application implements over its camera plugin, and the keychain token store (`TomSecureTokenStore`). |

## Modules

### Configuration (`lib/src/tomclient/configuration/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomBaseClientConfiguration` | abstract class | Abstract holder of one install's machine-scoped settings. |
| `TomSetting<T>` | class | One observable, addressable setting (`TomObject<T>` + key + baseline). |
| `TomClientEnvironment` | abstract class | Where a setting's `envAlias` is looked up; the reader is replaceable. Statics only. |
| `TomOverridableBy` | enum | Which narrower client scope, if any, may shadow a setting — `none` / `user` / `device`. |
| `TomEffectiveSettings` | class | Reads a setting together with the preference scopes it opens itself to. |
| `TomPreferenceLookup` | typedef | `Future<T?> Function<T extends Object>(String key)` — the one-key read both preference stores carry. |
| `TomClientConfigurationStore` | abstract class | Two-method (`read`/`update`) interface for persisting overrides. |
| `TomMemoryClientConfigurationStore` | class | Process-lifetime override store. |
| `TomFileClientConfigurationStore` | class | JSON file store (io variant; neutral variant throws). |
| `TomClientConfigurationException` | class | Module failures, keyed by stable dotted codes. |
| `coerceSettingValue` | function | Reads a loosely-typed external value as the declared type. |
| `readPlatformEnvironment` | function | The default environment reader — the process environment under `dart:io`, nothing elsewhere. |

### Little Things (`lib/src/tomclient/little_things/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomClientException` | class | Client-side subtype of the kernel `TomException`. |
| `TomClientUIException` | class | Client exception whose message is safe to show in the UI. |

### Preferences (`lib/src/tomclient/preferences/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomDevicePreferences` | class | The device-preferences interface; typed `get` / `set`, `getPreferred` precedence, bean-resolved. |
| `TomStoredDevicePreferences` | class | The shipped implementation — the typed API over a store. |
| `TomDevicePreferenceStore` | class | Two-method (`read`/`write`) backend interface; the only platform-specific part. |
| `TomMemoryDevicePreferenceStore` | class | Process-lifetime device store. |
| `TomPlatformDevicePreferenceStore` | class | Compile-time selected backend (file / `localStorage` / loud failure). |
| `TomDevicePreferenceStoreConflictDetection` | mixin | Detects a write over a document other than the one the store last saw; used by the three shipped backends. |
| `TomEncryptedDevicePreferenceStore` | class | Encrypts preference values through a `TomDevicePreferenceCipher` and delegates storage to another store. |
| `TomDevicePreferenceCipher` | abstract class | The encrypt/decrypt pair an application supplies to the encrypted store. |
| `TomDevicePreferenceJson` | class | The stored JSON document, written once for every persistent backend. |
| `TomDevicePreferenceException` | class | Module failures, keyed by stable dotted codes. |
| `TomUserPreferencesClient` | class | The account store: the same method set over the server's `/preferences/*` contract, addressed from the endpoint declarations. |
| `TomUserPreferencesClientException` | class | Client-side failures, keyed by stable dotted codes. |

### Resources (`lib/src/tomclient/resources/`)

| Type | Kind | Description |
| --- | --- | --- |
| `TomProperty<T>` | class | Typed config value resolved and cached at construction. |
| `TomStringProperty` | class | `String` config property. |
| `TomIntProperty` | class | `int` config property. |
| `TomDoubleProperty` | class | `double` config property. |
| `TomBoolProperty` | class | `bool` config property. |
| `TomPropertyException` | class | Both failures of a typed property, told apart by `key`. |
| `TomAssetResourceSource` | class | Resource files from a Flutter `AssetBundle`, the asset source of the kernel's resource hierarchies. |

### Runtime (`lib/src/tomclient/runtime/`)

| Type | Kind | Description |
| --- | --- | --- |
| `clientPlatformUtils` | getter | The `TomPlatformUtils` for the current Flutter target — one instance per process, built on first read. |
| `resetClientPlatformUtils` | function | *(`@visibleForTesting`)* Discards the built instance so the next read constructs again. |
| `TomBadCertificatePolicy` | final class | The hosts whose unverified TLS certificate the native client accepts — both loopback families by default; replaceable, and a replacement is logged. |
| `TomFlutterPlatformUtils` | class | *(**not exported** — import from `src/`)* Flutter platform utils (io / web / neutral compile-time variants). |

### Security (`lib/src/tomclient/security/`)

| Type | Kind | Description |
| --- | --- | --- |
| `Tom2FAFlowPanel` | class | Renders whichever stop of a second-factor login the controller reports — chooser, enrolment or challenge. |
| `Tom2FAFlowController` | abstract class | The seam an application implements over its own auth client: five moves, two pieces of read-only state. |
| `Tom2FAClientMechanism` | abstract class | One mechanism's client-side rendering, paired with its server adaptor by mechanism key alone. |
| `Tom2FAClientRegistry` | class | The process-wide mechanism catalog the flow dispatches through; entirely static. |
| `Tom2FAEnrolmentPanelContext` | class | What an enrolment panel is given to render itself. |
| `Tom2FAChallengePanelContext` | class | What a challenge panel is given to render itself. |
| `TomTotp2FAClientMechanism` | class | The shipped authenticator-app mechanism, registered under `'totp'`. |
| `TomWebAuthn2FAClientMechanism` | class | The shipped passkey mechanism, registered under `'webauthn'` where a platform authenticator exists. |
| `TomWebAuthnPlatform` | abstract class | The seam to whatever makes passkeys on this target — the browser on the web. |
| `TomUnavailableWebAuthnPlatform` | class | The binding for a target with no passkey support. |
| `TomWebAuthnPlatformException` | class | A passkey ceremony the platform could not complete. |
| `Tom2FATexts` | class | Every resource key the second-factor UI resolves, and the helpers that resolve them; entirely static. |
| `TomQrCodeView` | class | A QR code painted from the pure-Dart `qr` encoder, re-encoded only when its payload changes. |
| `TomCodeScanner` | abstract class | The contract for reading codes with the device camera; the application implements it over the plugin it chooses. |
| `TomFakeCodeScanner` | class | The scanner a test drives: it delivers the codes and failures the test tells it to. |
| `TomItemShareDialog` | class | The share dialog: find users and groups, give them a level, see who has access, change or revoke it. |
| `TomItemShareTexts` | class | The share dialog's texts: English defaults, or the `item_share.*` resources. |
| `TomItemSharingClient` | abstract interface class | What the share dialog asks the item authorization service, as the signed-in user. |
| `TomHttpItemSharingClient` | class | `TomItemSharingClient` over Tom UAM's item interface, with the user's token. |
| `TomItemRef` | class | An item of the application; `key` is the resource key `TomItemType.keyFor` spells. |
| `TomItemAccessEntry` | class | One subject's access to an item. |
| `TomScannedCode` | class | One decoded code: payload, format, raw bytes, time read. |
| `TomCodeFormat` | enum | The symbologies a scan can ask for — `qrCode`, `dataMatrix`, `aztec`, `pdf417`, `code128`, `code39`, `ean13`, `ean8`, `upcA`, `other`. |
| `TomCodeScannerAvailability` | enum | Whether a scanner can read codes here, and if not, why. |
| `TomCodeScannerException` | class | Why a scan could not start, keyed `code_scanner.*`. |
| `TomSecureTokenStore` | class | The session's refresh token kept in the operating system's keychain, or in memory only where none answers. |

## Alphabetical Type Index

| Type | Module |
| --- | --- |
| `clientPlatformUtils` | Runtime |
| `coerceSettingValue` | Configuration |
| `readPlatformEnvironment` | Configuration |
| `resetClientPlatformUtils` | Runtime |
| `Tom2FAChallengePanelContext` | Security |
| `Tom2FAClientMechanism` | Security |
| `Tom2FAClientRegistry` | Security |
| `Tom2FAEnrolmentPanelContext` | Security |
| `Tom2FAFlowController` | Security |
| `Tom2FAFlowPanel` | Security |
| `Tom2FATexts` | Security |
| `TomAssetResourceSource` | Resources |
| `TomBadCertificatePolicy` | Runtime |
| `TomBaseClientConfiguration` | Configuration |
| `TomBoolProperty` | Resources |
| `TomClientConfigurationException` | Configuration |
| `TomClientConfigurationStore` | Configuration |
| `TomClientEnvironment` | Configuration |
| `TomClientException` | Little Things |
| `TomClientUIException` | Little Things |
| `TomCodeFormat` | Security |
| `TomCodeScanner` | Security |
| `TomCodeScannerAvailability` | Security |
| `TomCodeScannerException` | Security |
| `TomDevicePreferenceCipher` | Preferences |
| `TomDevicePreferenceException` | Preferences |
| `TomDevicePreferenceJson` | Preferences |
| `TomDevicePreferences` | Preferences |
| `TomDevicePreferenceStore` | Preferences |
| `TomDevicePreferenceStoreConflictDetection` | Preferences |
| `TomDoubleProperty` | Resources |
| `TomEffectiveSettings` | Configuration |
| `TomEncryptedDevicePreferenceStore` | Preferences |
| `TomFakeCodeScanner` | Security |
| `TomFileClientConfigurationStore` | Configuration |
| `TomFlutterPlatformUtils` | Runtime (internal — not exported) |
| `TomIntProperty` | Resources |
| `TomHttpItemSharingClient` | Security |
| `TomItemAccessEntry` | Security |
| `TomItemRef` | Security |
| `TomItemShareDialog` | Security |
| `TomItemShareTexts` | Security |
| `TomItemSharingClient` | Security |
| `TomMemoryClientConfigurationStore` | Configuration |
| `TomMemoryDevicePreferenceStore` | Preferences |
| `TomOverridableBy` | Configuration |
| `TomPlatformDevicePreferenceStore` | Preferences |
| `TomPreferenceLookup` | Configuration |
| `TomProperty<T>` | Resources |
| `TomPropertyException` | Resources |
| `TomQrCodeView` | Security |
| `TomScannedCode` | Security |
| `TomSecureTokenStore` | Security |
| `TomSetting<T>` | Configuration |
| `TomStoredDevicePreferences` | Preferences |
| `TomStringProperty` | Resources |
| `TomTotp2FAClientMechanism` | Security |
| `TomUnavailableWebAuthnPlatform` | Security |
| `TomUserPreferencesClient` | Preferences |
| `TomUserPreferencesClientException` | Preferences |
| `TomWebAuthn2FAClientMechanism` | Security |
| `TomWebAuthnPlatform` | Security |
| `TomWebAuthnPlatformException` | Security |
