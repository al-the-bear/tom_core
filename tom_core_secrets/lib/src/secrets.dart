/// Secrets in configuration: a value written as a **reference** to a secret
/// store, resolved before the configuration is built and refreshed when the
/// store rotates it.
///
/// ## A reference takes the place of a value
///
/// Any configuration value — in a resource file, the environment, `.env` or
/// on the command line — may be written as
///
/// ```text
/// secret:<provider>:<path>[#<field>]
/// ```
///
/// for instance `jwtSharedSecretKey: "secret:vault:secret/data/billing#jwt"`.
/// [TomSecrets.load] fetches every reference the configuration sources hold,
/// and [TomSecrets.substitute] puts the secret where the reference was —
/// `tom_core_server`'s `TomBaseServerConfiguration.getDefaultValues` does so
/// for a server. A secret therefore takes the **precedence of the source the
/// reference was written in** — the existing order of resources, environment,
/// `.env` and arguments decides, unchanged; a secret is not a new layer with a
/// rank of its own. A reference that was never loaded is refused
/// (`secrets.reference.unresolved`) rather than passed on as its own text, so
/// a server cannot start with `secret:vault:…` as its database password.
///
/// `#<field>` picks one member of a secret that holds several — a Vault KV
/// entry, a JSON secret in AWS Secrets Manager, a field of a KDBX entry in the
/// Tom Secrets Manager. Without it the secret must be a single value, or the
/// store's default field.
///
/// ## Providers
///
/// A store is reached through a [TomSecretsProvider] registered under the name
/// the references use. [TomSecretsProvider.fetch] receives the whole
/// [TomSecretReference], path and field, so a store that reads one field at a
/// time fetches exactly the one named. The framework ships
/// [TomMapSecretsProvider] for tests and local development. The stores are
/// packages of their own, each depending on this one and not on the server:
/// `tom_core_secrets_providers` (`vault.dart`, `aws.dart`, `azure.dart`, one
/// library per store, so a deployment imports only the store it uses) and the
/// Tom Secrets Manager's `tom_secrets_provider`. A third party implements
/// [TomSecretsProvider] the same way.
///
/// ## Rotation
///
/// The configuration object is built once, so a rotated secret does not
/// change a field already read. Code holding a credential that rotates —
/// a connection pool, an outgoing API client — [TomSecrets.watch]es its
/// reference instead, and [TomSecrets.refresh] (on demand, or every
/// [TomSecrets.startRefresh] interval) fetches every reference again and calls
/// the watchers of the values that changed. A refresh that fails keeps the
/// values it had and says so; only the first [TomSecrets.load] is fatal,
/// because a server that cannot read its secrets at start must not start.
/// The version a store reports with a value ([TomSecretPayload.version]) is
/// kept beside it ([TomSecrets.versionOf]).
library;

import 'dart:async';
import 'dart:convert';

import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

import 'writable_secrets.dart';

/// A failure to read or resolve a secret, keyed `secrets.<area>.<condition>`.
///
/// Never names a secret's value — only its reference. Raised at a server's
/// start or by a refresh, never on behalf of a client request, so it carries
/// no client-facing message.
class TomSecretsException extends TomException {
  /// A failure with [key] and [defaultUserMessage].
  TomSecretsException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });
}

/// A parsed `secret:<provider>:<path>[#<field>]` reference.
class TomSecretReference {
  /// The prefix every reference starts with.
  static const String prefix = 'secret:';

  /// The provider's registered name.
  final String provider;

  /// Where the secret lives in the provider's own terms — a Vault API path, a
  /// secret id or ARN, a Key Vault secret name.
  final String path;

  /// The member of a multi-valued secret to take, or `null` for the whole.
  final String? field;

  /// A reference.
  const TomSecretReference(this.provider, this.path, [this.field]);

  /// Whether [value] is written as a reference.
  static bool isReference(Object? value) =>
      value is String && value.startsWith(prefix);

  /// Parses [text], refusing one that is not `secret:<provider>:<path>`.
  factory TomSecretReference.parse(String text) {
    if (!text.startsWith(prefix)) {
      throw TomSecretsException(
        'secrets.reference.malformed',
        'A secret reference starts with "$prefix".',
        parameters: {'reference': text},
      );
    }
    final rest = text.substring(prefix.length);
    final colon = rest.indexOf(':');
    if (colon <= 0 || colon == rest.length - 1) {
      throw TomSecretsException(
        'secrets.reference.malformed',
        'A secret reference is secret:<provider>:<path>[#<field>], not '
            '"$text".',
        parameters: {'reference': text},
      );
    }
    final provider = rest.substring(0, colon);
    var path = rest.substring(colon + 1);
    String? field;
    final hash = path.lastIndexOf('#');
    if (hash >= 0) {
      field = path.substring(hash + 1);
      path = path.substring(0, hash);
      if (field.isEmpty || path.isEmpty) {
        throw TomSecretsException(
          'secrets.reference.malformed',
          'A secret reference names an empty path or field: "$text".',
          parameters: {'reference': text},
        );
      }
    }
    return TomSecretReference(provider, path, field);
  }

  @override
  String toString() =>
      '$prefix$provider:$path${field == null ? '' : '#$field'}';

  @override
  bool operator ==(Object other) =>
      other is TomSecretReference && other.toString() == toString();

  @override
  int get hashCode => toString().hashCode;
}

/// What a provider read for a reference: the whole secret at its path, or
/// ([TomSecretPayload.field]) the value of exactly the field it names.
class TomSecretPayload {
  /// The secret: a [String], or a `Map<String, Object?>` for a secret with
  /// several members.
  final Object data;

  /// The store's version of the secret, when it reports one.
  final String? version;

  /// Whether [data] is the value of the reference's field alone, not the
  /// whole secret at its path.
  final bool isField;

  /// The whole secret at a path; every field referenced at that path is read
  /// from it.
  const TomSecretPayload(this.data, {this.version}) : isField = false;

  /// The value of exactly the field the fetched reference names (its default
  /// field when it names none) — from a store that reads one field at a time.
  const TomSecretPayload.field(String this.data, {this.version})
    : isField = true;

  /// The member [field] of [data], or the whole when [field] is `null` —
  /// decoding a JSON object string the way a store that keeps one JSON string
  /// (AWS Secrets Manager) needs. A [TomSecretPayload.field] is its value.
  String valueOf(TomSecretReference reference) {
    final data = this.data;
    if (isField) return data as String;
    final field = reference.field;
    if (field == null) {
      if (data is String) return data;
      throw TomSecretsException(
        'secrets.field.required',
        'The secret ${reference.provider}:${reference.path} holds several '
            'values; name one with #<field>.',
        parameters: {'reference': '$reference'},
      );
    }
    Map<String, Object?>? members;
    if (data is Map) {
      members = data.cast<String, Object?>();
    } else if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) members = decoded.cast<String, Object?>();
      } on FormatException {
        members = null;
      }
    }
    final value = members?[field];
    if (value == null) {
      throw TomSecretsException(
        'secrets.field.missing',
        'The secret ${reference.provider}:${reference.path} has no field '
            '"$field".',
        parameters: {'reference': '$reference'},
      );
    }
    return value is String ? value : jsonEncode(value);
  }
}

/// A secret store.
///
/// Implemented once per store; registered with [TomSecrets.register] under
/// [name], the middle part of the references that address it.
abstract class TomSecretsProvider {
  /// The name references use for this store (`vault`, `aws`, `azure`).
  String get name;

  /// Reads the secret [reference] names: the whole secret at its
  /// [TomSecretReference.path] (a [TomSecretPayload], from which every field
  /// referenced at that path is taken), or the value of exactly its
  /// [TomSecretReference.field] (a [TomSecretPayload.field]; then each other
  /// field of the path is fetched on its own).
  ///
  /// Throws [TomSecretsException] — `secrets.fetch.not_found` for a secret the
  /// store does not hold, `secrets.fetch.failed` for anything else — and
  /// never puts the secret's value in a message.
  Future<TomSecretPayload> fetch(TomSecretReference reference);

  /// Releases anything the provider holds open. The default holds nothing.
  Future<void> close() async {}
}

/// A provider over a map — for tests, and for local development where a
/// deployment's secrets come from a file nobody commits. It can be written
/// too ([TomWritableSecretsProvider]), keeping labels per path and numbering
/// versions from 1.
class TomMapSecretsProvider implements TomWritableSecretsProvider {
  /// A provider named [name] answering from [secrets], by path, writing as
  /// [writer].
  TomMapSecretsProvider(
    this.name,
    Map<String, Object> secrets, {
    this.writer = 'tom',
  }) : secrets = Map.of(secrets);

  @override
  final String name;

  @override
  final String writer;

  /// The secrets, by path; change them to simulate a rotation.
  final Map<String, Object> secrets;

  /// The labels of each written path.
  final Map<String, Map<String, String>> labels = {};

  final Map<String, int> _versions = {};

  @override
  Future<TomSecretPayload> fetch(TomSecretReference reference) async {
    final path = reference.path;
    final data = secrets[path];
    if (data == null) {
      throw TomSecretsException(
        'secrets.fetch.not_found',
        'The "$name" secrets provider holds no secret at "$path".',
        parameters: {'provider': name, 'path': path},
      );
    }
    final version = _versions[path];
    return TomSecretPayload(
      _textOf(data, path),
      version: version == null ? null : '$version',
    );
  }

  /// [data] as configuration reads it: bytes written by [putSecret] as UTF-8
  /// text, as a store that keeps bytes answers them.
  Object _textOf(Object data, String path) {
    String text(List<int> bytes) {
      try {
        return utf8.decode(bytes);
      } on FormatException {
        throw TomSecretsException(
          'secrets.fetch.binary_not_text',
          'The secret at "$path" is not UTF-8 text, so it cannot be a '
              'configuration value.',
          parameters: {'provider': name, 'path': path},
        );
      }
    }

    return switch (data) {
      List<int>() => text(data),
      Map<String, List<int>>() => {
        for (final e in data.entries) e.key: text(e.value),
      },
      _ => data,
    };
  }

  @override
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
  }) async {
    secrets[path] = switch (tomSecretValueForm(value)) {
      TomSecretValueForm.text => value,
      TomSecretValueForm.fields => Map<String, String>.of(
        value as Map<String, String>,
      ),
      TomSecretValueForm.bytes => List<int>.unmodifiable(value as List<int>),
      TomSecretValueForm.byteFields => {
        for (final e in (value as Map<String, List<int>>).entries)
          e.key: List<int>.unmodifiable(e.value),
      },
      null => throw tomSecretValueRefused(name, path, value),
    };
    this.labels[path] = tomWriterLabels(labels, writer);
    final version = _versions[path] = (_versions[path] ?? 0) + 1;
    return TomSecretWritten(path, version: '$version');
  }

  @override
  Future<bool> deleteSecret(String path) async {
    labels.remove(path);
    _versions.remove(path);
    return secrets.remove(path) != null;
  }

  @override
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  }) async => [
    for (final path in secrets.keys.toList()..sort())
      if (path.startsWith(prefix) &&
          tomLabelsMatch(this.labels[path] ?? const {}, labels))
        TomSecretListing(
          path: path,
          labels: this.labels[path] ?? const {},
          version: _versions[path] == null ? null : '${_versions[path]}',
        ),
  ];

  @override
  Future<void> close() async {}
}

/// A watcher's registration, ended by [cancel].
class TomSecretSubscription {
  TomSecretSubscription._(this._cancel);

  final void Function() _cancel;

  /// Stops the watcher being called.
  void cancel() => _cancel();
}

/// What one [TomSecrets.refresh] found.
class TomSecretsRefresh {
  /// The references whose value changed.
  final List<String> changed;

  /// The references that could not be fetched, kept at their last value.
  final List<String> failed;

  /// A refresh outcome.
  const TomSecretsRefresh({this.changed = const [], this.failed = const []});
}

/// The registered providers and the secrets resolved through them.
abstract final class TomSecrets {
  static final Map<String, TomSecretsProvider> _providers = {};
  static final Map<String, String> _values = {};
  static final Map<String, String?> _versions = {};
  static final Map<String, List<void Function(String)>> _watchers = {};
  static Timer? _timer;

  /// Registers [provider] under its name, replacing one of that name.
  static void register(TomSecretsProvider provider) =>
      _providers[provider.name] = provider;

  /// The registered providers, by name.
  static Map<String, TomSecretsProvider> get providers =>
      Map.unmodifiable(_providers);

  /// The references resolved so far.
  static Set<String> get references => Set.unmodifiable(_values.keys);

  /// Resolves every reference [values] holds — strings anywhere in the tree —
  /// and remembers them.
  ///
  /// Called by a boot before it builds its configuration, with the merged
  /// sources (a server's `TomBaseServerConfiguration.collectSources`). Throws
  /// [TomSecretsException] on the first reference it cannot resolve: a
  /// server must not start without its secrets.
  static Future<void> load(Object? values) async {
    final references = <TomSecretReference>{};
    _collect(values, references);
    await _resolveAll(references, failSoft: false);
  }

  /// Resolves [reference] now and returns its value.
  static Future<String> resolve(String reference) async {
    final parsed = TomSecretReference.parse(reference);
    await _resolveAll({parsed}, failSoft: false);
    return _values['$parsed']!;
  }

  /// The current value of [reference], which [load] or [resolve] must have
  /// resolved.
  static String current(String reference) {
    final value = _values['${TomSecretReference.parse(reference)}'];
    if (value == null) {
      throw TomSecretsException(
        'secrets.reference.unresolved',
        'The secret reference $reference was never loaded; call '
            'TomSecrets.load before the configuration is built.',
        parameters: {'reference': reference},
      );
    }
    return value;
  }

  /// [values] with every reference replaced by its resolved value.
  ///
  /// Throws `secrets.reference.unresolved` for a reference [load] did not
  /// resolve, rather than leaving its text in place.
  static Object? substitute(Object? values) {
    if (TomSecretReference.isReference(values)) {
      return current(values as String);
    }
    if (values is Map) {
      return {
        for (final entry in values.entries) entry.key: substitute(entry.value),
      };
    }
    if (values is List) return [for (final v in values) substitute(v)];
    return values;
  }

  /// The version the store reported with the current value of [reference]
  /// ([TomSecretPayload.version]), or `null` when it reports none or the
  /// reference was never resolved.
  static String? versionOf(String reference) =>
      _versions['${TomSecretReference.parse(reference)}'];

  /// Calls [onChange] with the new value whenever a [refresh] finds
  /// [reference] changed.
  static TomSecretSubscription watch(
    String reference,
    void Function(String value) onChange,
  ) {
    final key = '${TomSecretReference.parse(reference)}';
    final list = _watchers.putIfAbsent(key, () => []);
    list.add(onChange);
    return TomSecretSubscription._(() => list.remove(onChange));
  }

  /// Fetches every resolved reference again and calls the watchers of those
  /// that changed. A reference that cannot be fetched keeps its value and is
  /// reported in [TomSecretsRefresh.failed].
  static Future<TomSecretsRefresh> refresh() async {
    final before = Map.of(_values);
    final failed = await _resolveAll({
      for (final reference in before.keys) TomSecretReference.parse(reference),
    }, failSoft: true);
    final changed = [
      for (final entry in _values.entries)
        if (before[entry.key] != entry.value) entry.key,
    ];
    for (final reference in changed) {
      for (final watcher in List.of(_watchers[reference] ?? const [])) {
        try {
          watcher(_values[reference]!);
        } on Object catch (e) {
          tomLog.warn('A watcher of $reference failed: $e');
        }
      }
    }
    if (changed.isNotEmpty) {
      tomLog.info('Secrets refreshed; changed: ${changed.join(', ')}.');
    }
    return TomSecretsRefresh(changed: changed, failed: failed);
  }

  /// Refreshes every [every] until [stopRefresh].
  static void startRefresh(Duration every) {
    stopRefresh();
    _timer = Timer.periodic(every, (_) => refresh());
  }

  /// Stops the periodic refresh.
  static void stopRefresh() {
    _timer?.cancel();
    _timer = null;
  }

  /// Forgets every provider, value and watcher, closing the providers.
  /// Test-support, and a server's shutdown.
  static Future<void> reset() async {
    stopRefresh();
    for (final provider in _providers.values) {
      await provider.close();
    }
    _providers.clear();
    _values.clear();
    _versions.clear();
    _watchers.clear();
  }

  static void _collect(Object? node, Set<TomSecretReference> into) {
    if (TomSecretReference.isReference(node)) {
      into.add(TomSecretReference.parse(node as String));
    } else if (node is Map) {
      for (final value in node.values) {
        _collect(value, into);
      }
    } else if (node is List) {
      for (final value in node) {
        _collect(value, into);
      }
    }
  }

  /// Fetches each path once, however many fields of it are referenced — or,
  /// from a provider that answers one field ([TomSecretPayload.field]), each
  /// reference once — and stores the values and their versions. With
  /// [failSoft], answers the references that failed instead of throwing.
  static Future<List<String>> _resolveAll(
    Set<TomSecretReference> references, {
    required bool failSoft,
  }) async {
    final byPath = <String, List<TomSecretReference>>{};
    for (final reference in references) {
      byPath
          .putIfAbsent('${reference.provider}:${reference.path}', () => [])
          .add(reference);
    }
    final failed = <String>[];
    for (final group in byPath.values) {
      final first = group.first;
      final provider = _providers[first.provider];
      try {
        if (provider == null) {
          throw TomSecretsException(
            'secrets.provider.unknown',
            'No secrets provider is registered as "${first.provider}", which '
                '${group.map((r) => '$r').join(', ')} names.',
            parameters: {'provider': first.provider},
          );
        }
        final payload = await provider.fetch(first);
        if (payload.isField) {
          // Fetched before any value is stored, so a failure leaves the whole
          // path at its last values.
          final fetched = {first: payload};
          for (final reference in group.skip(1)) {
            fetched[reference] = await provider.fetch(reference);
          }
          for (final MapEntry(key: reference, value: p) in fetched.entries) {
            _values['$reference'] = p.valueOf(reference);
            _versions['$reference'] = p.version;
          }
        } else {
          for (final reference in group) {
            _values['$reference'] = payload.valueOf(reference);
            _versions['$reference'] = payload.version;
          }
        }
      } on Object catch (e) {
        if (!failSoft) {
          if (e is TomSecretsException) rethrow;
          throw TomSecretsException(
            'secrets.fetch.failed',
            'Reading ${first.provider}:${first.path} failed: $e',
            parameters: {'provider': first.provider, 'path': first.path},
            rootException: e,
          );
        }
        tomLog.warn(
          'Refreshing ${first.provider}:${first.path} failed; keeping the '
          'last value: $e',
        );
        failed.addAll(group.map((r) => '$r'));
      }
    }
    return failed;
  }
}
