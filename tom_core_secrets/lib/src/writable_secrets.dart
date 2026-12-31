/// Writing to a secret store — for synchronisation: a secrets manager that
/// keeps chosen secrets in step with a cloud's store or a cluster's Secrets
/// puts new versions there, deletes what it no longer holds, and lists what
/// it wrote by its labels.
///
/// A store that allows it implements [TomWritableSecretsProvider] beside
/// [TomSecretsProvider]; reading stays [TomSecretsProvider.fetch]. Every write
/// carries the writer's label ([TomWritableSecretsProvider.writerLabel]), so
/// a store shared with other writers shows who put a secret there, and a
/// synchroniser lists — and deletes — only its own.
library;

import 'secrets.dart';

/// A secret as a store's listing answers it: its [path] (as a reference
/// names it), its [labels] (tags), and, where the store says, its current
/// [version] and when it was last [updated].
class TomSecretListing {
  /// A listed secret.
  const TomSecretListing({
    required this.path,
    this.labels = const {},
    this.annotations = const {},
    this.version,
    this.updated,
  });

  /// The path a reference names it by.
  final String path;

  /// Its labels (tags).
  final Map<String, String> labels;

  /// Its annotations, where the store keeps them beside the labels (a
  /// Kubernetes Secret); empty for a store that has none. Unlike a label, an
  /// annotation holds any text (a reference, a version), so a reader sees it
  /// without reading the secret again.
  final Map<String, String> annotations;

  /// Its current version, when the listing says.
  final String? version;

  /// When it last changed, when the listing says.
  final DateTime? updated;

  /// Who wrote it: its [TomWritableSecretsProvider.writerLabel], or `null`.
  String? get writer => labels[TomWritableSecretsProvider.writerLabel];

  @override
  String toString() =>
      'TomSecretListing($path${version == null ? '' : ' @$version'}, $labels)';
}

/// What a write did: the [path] written and the [version] the store gave
/// the new value (`null` where it numbers none).
class TomSecretWritten {
  /// A write's outcome.
  const TomSecretWritten(this.path, {this.version});

  /// The path written.
  final String path;

  /// The new version, or `null`.
  final String? version;

  @override
  String toString() => 'TomSecretWritten($path @${version ?? '-'})';
}

/// A secret store that can be written.
///
/// Failures are [TomSecretsException]s, never naming a value:
///
/// - `secrets.write.denied` — the store refused for want of permission;
/// - `secrets.write.invalid` — a path, label or value the store does not
///   take (a label key or value outside its alphabet, a path it cannot
///   name), refused before anything is sent where the rules are known;
/// - `secrets.write.unsupported` — this instance cannot write (a store read
///   from mounted files);
/// - `secrets.write.not_found` — the secret vanished between two steps of a
///   write (another writer deleted it);
/// - `secrets.write.conflict` — another writer changed it at the same time,
///   still after a retry;
/// - `secrets.write.failed` — anything else: the store unreachable, an
///   unexpected answer.
abstract class TomWritableSecretsProvider implements TomSecretsProvider {
  /// The label every write carries, naming its writer.
  static const String writerLabel = 'tom-writer';

  /// Who this provider writes as: the value of [writerLabel] on every
  /// secret it writes (`tsm-<host>`, a deployment's name).
  String get writer;

  /// Stores [value] as the new current version of the secret at [path],
  /// creating the secret when there is none. [value] is one of the forms
  /// [TomSecretValueForm] names: a `String`, or a `Map<String, String>` of
  /// fields — kept as fields where the store has them (a Kubernetes Secret's
  /// keys), as JSON text otherwise, which a reference's `#<field>` reads
  /// back; or bytes, for a value that is no text (a PKCS #12 file, a
  /// keystore, a DER certificate): a `List<int>`, or a
  /// `Map<String, List<int>>` of fields. A store that cannot hold a form
  /// refuses it with `secrets.write.invalid`, before anything is sent
  /// ([tomSecretValueRefused]). [labels] replace the secret's labels,
  /// [writerLabel] set to [writer] whatever they say.
  Future<TomSecretWritten> putSecret(
    String path,
    Object value, {
    Map<String, String> labels = const {},
  });

  /// Deletes the secret at [path] with every version; answers whether there
  /// was one. A store that keeps deleted secrets recoverable for a while
  /// does so unless the provider is told otherwise.
  Future<bool> deleteSecret(String path);

  /// The secrets whose labels hold every entry of [labels] (and whose path
  /// starts with [prefix]); `{writerLabel: writer}` lists this writer's own.
  Future<List<TomSecretListing>> listSecrets({
    Map<String, String> labels = const {},
    String prefix = '',
  });
}

/// The labels a write sends: [labels] with [TomWritableSecretsProvider.writerLabel]
/// set to [writer].
Map<String, String> tomWriterLabels(
  Map<String, String> labels,
  String writer,
) => {...labels, TomWritableSecretsProvider.writerLabel: writer};

/// Whether [labels] holds every entry of [wanted].
bool tomLabelsMatch(Map<String, String> labels, Map<String, String> wanted) =>
    wanted.entries.every((e) => labels[e.key] == e.value);

/// The forms of a value [TomWritableSecretsProvider.putSecret] takes.
enum TomSecretValueForm {
  /// A `String`.
  text('a String'),

  /// A `Map<String, String>` of fields.
  fields('a Map<String, String>'),

  /// A `List<int>` of bytes (each 0 to 255): a value that is no text.
  bytes('a List<int> of bytes'),

  /// A `Map<String, List<int>>` of fields whose values are bytes.
  byteFields('a Map<String, List<int>> of bytes');

  const TomSecretValueForm(this.description);

  /// How a refusal names the form.
  final String description;
}

/// The form of [value] as [TomWritableSecretsProvider.putSecret] takes it,
/// or `null` for none of them — also bytes outside 0 to 255.
TomSecretValueForm? tomSecretValueForm(Object value) {
  bool isBytes(List<int> bytes) => bytes.every((b) => b >= 0 && b <= 255);
  return switch (value) {
    String() => TomSecretValueForm.text,
    List<int>() => isBytes(value) ? TomSecretValueForm.bytes : null,
    Map<String, String>() => TomSecretValueForm.fields,
    Map<String, List<int>>() =>
      value.values.every(isBytes) ? TomSecretValueForm.byteFields : null,
    _ => null,
  };
}

/// The `secrets.write.invalid` refusal of a value whose form the store
/// [provider] does not take: [accepted] are the forms it does. It names the
/// value's type, never the value.
TomSecretsException tomSecretValueRefused(
  String provider,
  String path,
  Object value, {
  Set<TomSecretValueForm> accepted = const {
    TomSecretValueForm.text,
    TomSecretValueForm.fields,
  },
}) {
  final form = tomSecretValueForm(value);
  final takes = [for (final f in accepted) f.description].join(', ');
  return TomSecretsException(
    'secrets.write.invalid',
    form == null
        ? 'A secret value is a String, a Map<String, String>, a List<int> of '
              'bytes (0 to 255) or a Map<String, List<int>>, not '
              '${value.runtimeType}.'
        : 'The "$provider" secrets provider takes a secret value as $takes, '
              'not as ${form.description}.',
    parameters: {'provider': provider, 'path': path, 'form': ?form?.name},
  );
}
