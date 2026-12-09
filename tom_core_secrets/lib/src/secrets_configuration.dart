/// The configuration a secrets provider reads its own settings from.
///
/// A provider package configures its store from a key of the server's
/// configuration (`secrets.vault`, `secrets.aws`, `secrets.azure`). It reads
/// that key through [TomSecretsConfiguration] rather than through the server's
/// configuration class, so it does not depend on the server: `tom_core_server`'s
/// `TomServerConfigResourceProvider` implements this interface and installs
/// itself as the [TomSecretsConfiguration.current] source.
library;

/// Configuration values by key, as a secrets provider reads them.
///
/// A key may be a dotted path into nested maps (`secrets.vault`) or a
/// top-level key.
abstract interface class TomSecretsConfiguration {
  /// A configuration answering from [values]; for tests, and for a provider
  /// configured outside a server.
  factory TomSecretsConfiguration.from(Map<String, Object?> values) =
      _MapSecretsConfiguration;

  /// Whether [key] is configured. A key configured as `null` exists.
  bool exists(String key);

  /// The value of [key]. Gate on [exists] first: what an unknown key answers
  /// is the implementation's (the server's answers the key itself).
  Object? get(String key);

  static TomSecretsConfiguration Function()? _source;

  static final TomSecretsConfiguration _empty = _MapSecretsConfiguration(
    const {},
  );

  /// Installs [source] as what [current] answers from; `null` removes it.
  ///
  /// `tom_core_server` installs its active configuration provider here as
  /// soon as one is supplied, so a provider built in a server's boot reads the
  /// server's configuration.
  static set source(TomSecretsConfiguration Function()? source) =>
      _source = source;

  /// The configuration a provider reads when it is given none: the installed
  /// [source], or an empty configuration when none is installed.
  static TomSecretsConfiguration get current => _source?.call() ?? _empty;
}

class _MapSecretsConfiguration implements TomSecretsConfiguration {
  _MapSecretsConfiguration(this._values);

  final Map<String, Object?> _values;

  @override
  bool exists(String key) => _lookup(key).$1;

  @override
  Object? get(String key) => _lookup(key).$2;

  /// Whether [key] is held, and its value: the dotted path first, then the
  /// literal top-level key.
  (bool, Object?) _lookup(String key) {
    Object? node = _values;
    var found = true;
    for (final segment in key.split('.')) {
      if (node is Map && node.containsKey(segment)) {
        node = node[segment];
      } else {
        found = false;
        break;
      }
    }
    if (found) return (true, node);
    if (_values.containsKey(key)) return (true, _values[key]);
    return (false, null);
  }
}
