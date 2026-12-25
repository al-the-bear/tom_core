# configuration

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Typed access to server configuration. A `TomBaseServerConfiguration` loads
property sources (YAML via `TomYaml`, env, args) into the active
`TomServerConfigResourceProvider`; `TomConfig<T>` and its typed subclasses then
resolve individual keys — obligatory (throws when absent) or with a default.
A value in any source may be a secret reference, `secret:<provider>:<path>[#<field>]`,
which `TomSecrets` resolves from a secret store before the configuration is
built. The secret types are the secrets port `tom_core_secrets`, which the
server depends on and re-exports. The `featureFlags` key holds the deployment's feature flags, installed at
start and served to clients by `TomFeatureFlagsServer`.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomBaseServerConfiguration` | Abstract configuration root: assembles the property sources, refuses to build when a field marked `@TomRequiredField` was supplied by no source or when the configuration file or the command line holds a key that names no field and no declared section (`frameworkSections`, `declareSections`, `configurationSections`), warns about `@TomRecommendedField` settings no source supplied, and installs the active config provider. |
| `TomServerConfigResourceProvider` | Holds the merged config map; `exists(key)` / `get(key)` back every `TomConfig` lookup. `get` is total — an unknown key resolves to the key string, a cleared one to `null` — so **gate on `exists`**: that is what tells "never mentioned" from "configured as nothing". |
| `TomConfig<T>` | Resolves one key to `T`; `TomConfig(key)` is obligatory, `TomConfig.withDefault(key, value)` falls back. `get()` / `~config` read the value. The read is **eager**, so build one only after a provider is installed — building one before any exists is refused, naming the ordering rather than answering from an empty placeholder. |
| `TomBaseServerConfiguration` JWT fields | `jwtAlgorithm` (`JWT_ALGORITHM`), `jwtSigningKeyFile` (`JWT_SIGNING_KEY_FILE`), `jwtVerificationKeyFiles` (`JWT_VERIFICATION_KEY_FILES`), `jwtIssuer` (`JWT_ISSUER`), `jwtAudience` (`JWT_AUDIENCE`), `jwtSharedSecretKey` (`JWT_SHARED_SECRET_KEY`, the HS256 secret) and the payload-encryption pair `jwtRsaPrivKey` / `jwtRsaPubKey` — the token signing configuration `installJwtSigning` reads at boot. |
| `TomBaseServerConfiguration.usesDevelopmentTlsMaterial()` | Whether either half of the TLS material is still the pair committed to this repository. Outside a development or test runtime `TomServer.start` refuses to serve TLS when it holds; inside one it warns. |
| `TomConfigurationException` | Every way resolution fails, as one `TomServerException` subtype told apart by `key`: absent-and-undefaulted, bad cast, no provider yet. `clientThrow` is `false` — a configuration message names internal keys and, for a mismatch, the offending value. |
| `TomStringConfig` · `TomIntConfig` · `TomDoubleConfig` · `TomBoolConfig` | Typed specialisations of `TomConfig<T>`. |
| `TomConfigurationException` | Raised when a value fails the cast to `T`. Chains the `TypeError` as `rootException` — read it for a generic mismatch, where the message alone names a value that looks valid. |
| `TomYaml` | Parses YAML configuration resources, expanding `${VAR:default}` from `Platform.environment` or from an `environment:` map you pass (`TomEnvFile.resolveEnvironment()` to include a `.env`). `loadTextBundle` reads a file of texts as written, with no substitution, since a text's `${…}` are the text language's parameters. `loadYamlFile` reads one file and throws `PathNotFoundException` when it does not exist — unlike `TomEnvFile.read`, which returns `{}`. `loadHierarchy(stems)` reads a base and its overlays as a resource hierarchy without a locale chain: a later stem wins per leaf, an overlay without a file is skipped, a missing base throws `configuration.yaml.base_missing`, `@ref:` / `@tree:` / `...` / `@remove` and context stems apply, and a `commandLine` map is the last layer. |
| `TomBaseServerConfiguration.collectSources` / `getDefaultValues` | What a boot hands to `TomSecrets.load` (`tom_core_secrets`) before the configuration is built, with the references still in it, and the merge with each reference substituted in place — so a secret has its source's precedence. A reference `load` did not resolve is refused (`secrets.reference.unresolved`). |
| `TomServerConfigResourceProvider` as `TomSecretsConfiguration` | The configuration a secrets provider reads its own settings from (`secrets.vault`, `secrets.aws`, `secrets.azure`): `setServerConfigProvider`, setting `loader`, or the first `getServerConfig` installs `getServerConfig` as the port's `TomSecretsConfiguration.source`. The providers are `tom_core_secrets_providers` (`vault.dart`, `aws.dart`, `azure.dart`) and the Tom Secrets Manager's `tom_secrets_provider`. |
| `TomFeatureFlagsServer` | The server half of feature flags: `configure` installs the flags of the `featureFlags` key (`configurationKey`) as a `TomRuleFlagProvider` in `TomFeatureFlags.provider` — a value of the wrong shape throws `TomConfigurationException` keyed `configuration.feature_flags.invalid` — and `evaluateFlags` serves `GET /feature-flags`, the flags marked `exposed` evaluated for the caller. `TomServer.start` calls `configure` through `TomServer.configureFeatureFlags`. |
| `selectedRuntimeEnvironmentName` | Which runtime environment the deployment selected (`env`), read from the command line, then the `.env`, then the OS environment. The selection has to happen *before* the configuration exists — it is what picks the overlay — so it reads those sources itself rather than coming out of the merge. |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  // The provider first. A TomConfig reads its value once, at construction, so
  // one built before any provider exists is refused rather than answered from
  // an empty default. A server gets this from TomBaseServerConfiguration.
  TomServerConfigResourceProvider.setServerConfigProvider(
    TomServerConfigResourceProvider.from({
      'server': {'host': 'localhost'},
    }),
  );

  final port = TomIntConfig.withDefault('server.port', 8080);
  final host = TomStringConfig.withDefault('server.host', 'localhost');

  print(~port); // 8080  (the default, since the tree has no server.port)
  print(~host); // localhost  (from the tree)
}
```

**Metrics.** `metricsEndpoint`, `metricsPath`, `metricsToken`, `otlpEndpoint`,
`otlpHeaders` and `otlpMetricsIntervalSeconds` decide whether the series leave
the process as a Prometheus scrape, an OTLP push, or both — see [`doc/metrics.md`](../../../../doc/metrics.md).
`tracing` and `tracingSamplePercent` switch on the OpenTelemetry tracer, whose
spans go to the same `otlpEndpoint` with the same `otlpHeaders` — see
[`doc/tracing.md`](../../../../doc/tracing.md).

**Feature flags.** The `featureFlags` key maps each flag to its `default`, its
`rules` (by `tenants`, `roles`, `percentage`) and whether it is `exposed` to
clients. Server code reads a flag for the request at hand with
`TomFeatureFlags.isEnabled` / `getInt` / …; a client fetches the exposed ones
from `GET /feature-flags` — see
[`doc/configuration.md`](../../../../doc/configuration.md#feature-flags).

**Graceful shutdown.** `shutdownGracePeriodSeconds` (20), `shutdownReadinessDelaySeconds`
(0) and `exitOnShutdownSignal` (on) decide how the server stops on SIGTERM or
SIGINT: how long the work in flight gets, how long requests are still taken
after readiness turned to `503`, and whether the process then exits — see
[`doc/server.md`](../../../../doc/server.md#graceful-shutdown).

See [`doc/configuration.md`](../../../../doc/configuration.md) for the source
precedence, the typed key wrappers and the loader hook, and
`example/configuration/configuration_example.dart` for a twelve-step walkthrough
that checks its own results — beginning with the loader hook, because a provider
installed after the first read is a provider that read did not see.
`example/configuration/secrets_example.dart` walks secret references in nine
checked steps — precedence, an unloaded reference refused, rotation, a
third-party provider — and `test/secrets_configuration_test.dart` covers what
the server adds to the port.
`test/feature_flags_server_test.dart` covers the feature flags' configuration
and endpoint.
`test/configuration_test.dart` covers the module and also runs the example,
`test/runtime_environment_test.dart` covers the environment selector, and
`test/readme_quick_start_test.dart` runs the snippet above, so none can drift
unnoticed.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
