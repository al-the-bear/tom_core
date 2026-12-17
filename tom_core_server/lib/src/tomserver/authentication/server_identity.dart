/// The server's identity key: a signing key pair of the server's own, made
/// at its first start and kept from then on, which its clients pin as SSH
/// pins a host key (the client side is the kernel's `TomServerIdentityTrust`).
///
/// The server proves it holds the key by signing a client's nonce with its
/// own nonce, its start time and, optionally, a one-time public key a client
/// seals a value to that only this server process opens
/// ([TomServerIdentity.present], [TomServerIdentity.openSealed]); it shows
/// the key's fingerprint as eight words people compare; and it replaces the
/// key with a statement the old key signs, which a client that pinned the
/// old key follows ([TomServerIdentity.rotate]).
///
/// The key algorithm and the one-time key are an application's choice behind
/// [TomServerIdentityAlgorithm]: `tom_core_pqc`'s `TomPqcServerIdentity`
/// installs the composite ML-DSA-65 + Ed25519 key and the ML-KEM-768 +
/// X25519 one-time key, so this package links no post-quantum code. The
/// formats are the Tom Secrets Manager's.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_secrets/tom_core_secrets.dart';

import '../little_things/server_exception.dart';
import '../object_persistence/field_encryption.dart'
    show tomKeyEncryptionKeyFromSettings;

/// The server's identity key could not be made, read, kept or used.
final class TomServerIdentityKeyException extends TomServerException {
  /// [key] with [message].
  TomServerIdentityKeyException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  });

  /// No [TomServerIdentityAlgorithm] is installed or named.
  static const String noAlgorithmKey = 'server_identity.no_algorithm';

  /// The key file cannot be read as a key; it is never replaced.
  static const String unreadableKey = 'server_identity.unreadable';

  /// The key file is wrapped by a key-encryption key this server was not
  /// given, or by another one.
  static const String wrappedKey = 'server_identity.wrapped';

  /// The `serverIdentity` configuration is malformed.
  static const String configInvalidKey = 'server_identity.config.invalid';

  /// A sealed value names no one-time key this server holds (unknown, used
  /// or expired), or does not open.
  static const String sealedRefusedKey = 'server_identity.sealed_refused';

  /// The key file could not be made its owner's alone.
  static const String notPrivateKey = 'server_identity.not_private';
}

/// A one-time key the server holds, with the exchange it was signed in.
final class _HeldOneTimeKey {
  _HeldOneTimeKey(this.key, this.transcript, this.expires);

  final TomServerOneTimeKey key;
  final Uint8List transcript;
  final DateTime expires;
}

/// The server's identity key, with the statements of the keys it replaced.
final class TomServerIdentity {
  TomServerIdentity._(
    this._key,
    this.algorithm,
    this.format,
    this.created,
    this.changes,
    this.file, {
    this.keyEncryptionKey,
    required this.oneTimeKeyLifetime,
  }) : serverStart = TomClock.current.now().millisecondsSinceEpoch;

  /// The server's identity, installed by [configure] or the application;
  /// the identity endpoint answers `404` without one.
  static TomServerIdentity? current;

  /// The configuration key of [configure].
  static const String configurationKey = 'serverIdentity';

  /// The key file's name when only a directory is given.
  static const String defaultFileName = 'server-identity.json';

  /// How many key-change statements the server keeps and presents: a pin of
  /// a key that many rotations back still follows to the current key.
  static const int changesKept = 8;

  /// How long a one-time key is held for the value sealed to it.
  static const Duration defaultOneTimeKeyLifetime = Duration(minutes: 5);

  /// At most this many one-time keys are held; the oldest goes first.
  static const int oneTimeKeysHeld = 1024;

  TomServerIdentitySigningKey _key;

  /// The key's algorithm.
  final TomServerIdentityAlgorithm algorithm;

  /// The labels of the exchange.
  final TomServerIdentityFormat format;

  /// When this key was made.
  final DateTime created;

  /// The statements of earlier keys, oldest first: each key signed the one
  /// that replaced it.
  final List<TomServerIdentityChange> changes;

  /// The key file, or null (a key supplied or made in memory).
  final File? file;

  /// What wraps the secret key in [file], or null (the file holds it, the
  /// owner's alone).
  final TomKeyEncryptionKey? keyEncryptionKey;

  /// How long a one-time key is held.
  final Duration oneTimeKeyLifetime;

  /// When this process started serving the key (milliseconds since the
  /// epoch): what [present] signs as the server's start.
  final int serverStart;

  final Map<String, _HeldOneTimeKey> _oneTime = {};

  /// The public key.
  Uint8List get publicKey => _key.publicKey;

  /// The key's fingerprint (SHA-256, hex).
  String get fingerprint => tomServerIdentityFingerprint(publicKey);

  /// The key's eight words.
  String get words => tomServerIdentityWords(publicKey);

  static TomServerIdentityAlgorithm _algorithm(
    TomServerIdentityAlgorithm? given,
  ) {
    final algorithm = given ?? TomServerIdentityAlgorithms.installed;
    if (algorithm == null) {
      throw TomServerIdentityKeyException(
        TomServerIdentityKeyException.noAlgorithmKey,
        'No server identity algorithm is installed: call '
        'TomPqcServerIdentity.install() (package tom_core_pqc), or name one.',
      );
    }
    return algorithm;
  }

  /// A new key, kept nowhere (a test, or a server without storage).
  static Future<TomServerIdentity> generate({
    TomServerIdentityAlgorithm? algorithm,
    TomServerIdentityFormat format = TomServerIdentityFormat.tom,
    Duration oneTimeKeyLifetime = defaultOneTimeKeyLifetime,
  }) async {
    final a = _algorithm(algorithm);
    return TomServerIdentity._(
      await a.generate(),
      a,
      format,
      TomClock.current.now().toUtc(),
      const [],
      null,
      oneTimeKeyLifetime: oneTimeKeyLifetime,
    );
  }

  /// The key of [secretKey], supplied by the deployment (a secret store).
  static Future<TomServerIdentity> fromSecretKey(
    Uint8List secretKey, {
    TomServerIdentityAlgorithm? algorithm,
    TomServerIdentityFormat format = TomServerIdentityFormat.tom,
    DateTime? created,
    Duration oneTimeKeyLifetime = defaultOneTimeKeyLifetime,
  }) async {
    final a = _algorithm(algorithm);
    final TomServerIdentitySigningKey key;
    try {
      key = await a.fromSecretKey(secretKey);
    } on Object catch (e) {
      throw TomServerIdentityKeyException(
        TomServerIdentityKeyException.unreadableKey,
        'The supplied server identity key is no ${a.name} secret key.',
        rootException: e,
      );
    }
    return TomServerIdentity._(
      key,
      a,
      format,
      (created ?? DateTime.fromMillisecondsSinceEpoch(0)).toUtc(),
      const [],
      null,
      oneTimeKeyLifetime: oneTimeKeyLifetime,
    );
  }

  /// The key kept in [file]: read, or made and written (its owner's alone)
  /// when there is none. It stays the same across restarts: every client
  /// pinned it, so a file that cannot be read is never replaced
  /// ([TomServerIdentityKeyException.unreadableKey]).
  ///
  /// With [keyEncryptionKey] the secret key is kept wrapped by it (a key-
  /// management service's key): a file holding the secret in the clear is
  /// rewritten wrapped. A file wrapped by a key this call is not given is
  /// refused ([TomServerIdentityKeyException.wrappedKey]).
  ///
  /// With [previous], a key file used before (another path): when [file] is
  /// not there yet, that key signs a new one kept in [file], so every client
  /// that pinned it follows, and the previous file is removed.
  ///
  /// The file is JSON: `version`, `publicKey`, the secret as `secretKey` or,
  /// wrapped, as `secret` (`{store: kek, kek: <id>, wrapped}`), `created`,
  /// `changes`; the Tom Secrets Manager's service key files read as they
  /// are.
  static Future<TomServerIdentity> loadOrCreate(
    File file, {
    TomServerIdentityAlgorithm? algorithm,
    TomKeyEncryptionKey? keyEncryptionKey,
    TomServerIdentityFormat format = TomServerIdentityFormat.tom,
    File? previous,
    Duration oneTimeKeyLifetime = defaultOneTimeKeyLifetime,
  }) async {
    final a = _algorithm(algorithm);
    if (file.existsSync()) {
      return _read(file, a, keyEncryptionKey, format, oneTimeKeyLifetime);
    }
    if (previous != null && previous.existsSync()) {
      final old = await _read(previous, a, null, format, oneTimeKeyLifetime);
      final moved = await old._rotateInto(file, keyEncryptionKey);
      previous.deleteSync();
      return moved;
    }
    final identity = TomServerIdentity._(
      await a.generate(),
      a,
      format,
      TomClock.current.now().toUtc(),
      const [],
      file,
      keyEncryptionKey: keyEncryptionKey,
      oneTimeKeyLifetime: oneTimeKeyLifetime,
    );
    await identity._save();
    return identity;
  }

  static String _wrapId(String publicKeyB64) =>
      'server-identity:${tomServerIdentityFingerprint(base64.decode(publicKeyB64))}';

  static Future<TomServerIdentity> _read(
    File file,
    TomServerIdentityAlgorithm algorithm,
    TomKeyEncryptionKey? kek,
    TomServerIdentityFormat format,
    Duration oneTimeKeyLifetime,
  ) async {
    TomServerIdentityKeyException unreadable(String why, [Object? cause]) =>
        TomServerIdentityKeyException(
          TomServerIdentityKeyException.unreadableKey,
          'The server identity key in ${file.path} cannot be read ($why); '
          'it is left as it is.',
          parameters: {'file': file.path, 'reason': why},
          rootException: cause,
        );
    final Map json;
    try {
      json = jsonDecode(file.readAsStringSync()) as Map;
    } on Object catch (e) {
      throw unreadable('no key file', e);
    }
    final publicKey = json['publicKey'];
    if (publicKey is! String) throw unreadable('no public key');
    final sealed = json['secret'];
    Uint8List secret;
    if (sealed is Map) {
      if (sealed['store'] != 'kek') {
        throw TomServerIdentityKeyException(
          TomServerIdentityKeyException.wrappedKey,
          'The server identity key in ${file.path} is kept in the '
          '${sealed['store']} store, which this server does not open.',
          parameters: {'file': file.path, 'store': '${sealed['store']}'},
        );
      }
      if (kek == null || kek.id != sealed['kek']) {
        throw TomServerIdentityKeyException(
          TomServerIdentityKeyException.wrappedKey,
          'The server identity key in ${file.path} is wrapped by the key '
          "'${sealed['kek']}'; name it in the configuration "
          '(${TomServerIdentity.configurationKey}.keyEncryptionKey).',
          parameters: {'file': file.path, 'kek': '${sealed['kek']}'},
        );
      }
      try {
        secret = Uint8List.fromList(
          await kek.unwrap(
            base64.decode(sealed['wrapped'] as String),
            keyId: _wrapId(publicKey),
          ),
        );
      } on Object catch (e) {
        throw unreadable('the key-encryption key does not unwrap it', e);
      }
    } else if (json['secretKey'] is String) {
      try {
        secret = base64.decode(json['secretKey'] as String);
      } on FormatException catch (e) {
        throw unreadable('the secret key is no base64', e);
      }
    } else {
      throw unreadable('no secret key');
    }
    final TomServerIdentitySigningKey key;
    try {
      key = await algorithm.fromSecretKey(secret);
    } on Object catch (e) {
      throw unreadable('no ${algorithm.name} secret key', e);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
    if (base64.encode(key.publicKey) != publicKey) {
      key.dispose();
      throw unreadable('the public key does not match the secret');
    }
    final identity = TomServerIdentity._(
      key,
      algorithm,
      format,
      DateTime.tryParse('${json['created']}')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      [
        for (final c in json['changes'] as List? ?? const [])
          ?TomServerIdentityChange.fromJson(c),
      ],
      file,
      keyEncryptionKey: kek,
      oneTimeKeyLifetime: oneTimeKeyLifetime,
    );
    // A secret in the clear moves under the key-encryption key now given.
    if (sealed is! Map && kek != null) await identity._save();
    return identity;
  }

  Future<void> _save() async {
    final target = file;
    if (target == null) return;
    target.parent.createSync(recursive: true);
    final publicKeyB64 = base64.encode(publicKey);
    final secret = _key.extractSecretKey();
    final Map<String, Object?> json;
    try {
      final kek = keyEncryptionKey;
      json = {
        'version': 1,
        if (kek == null)
          'secretKey': base64.encode(secret)
        else
          'secret': {
            'store': 'kek',
            'kek': kek.id,
            'wrapped': base64.encode(
              await kek.wrap(secret, keyId: _wrapId(publicKeyB64)),
            ),
          },
        'publicKey': publicKeyB64,
        'algorithm': algorithm.name,
        'created': created.toIso8601String(),
        'changes': [for (final c in changes) c.toJson()],
      };
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
    final temp = File('${target.path}.tmp');
    temp.writeAsStringSync('${jsonEncode(json)}\n', flush: true);
    tomServerOwnerOnly(temp.path);
    temp.renameSync(target.path);
  }

  /// The signature of [message] with [context].
  Future<Uint8List> sign(Uint8List message, Uint8List context) =>
      _key.sign(message, context);

  /// What the server answers a client's [clientNonce] with: its key, its own
  /// nonce ([serverNonce], a fresh one unless given) and start, the
  /// signature over them ([tomServerIdentityMessage], the format's identity
  /// context), the statements of its earlier keys, and with [oneTimeKey] a
  /// new one-time key and the id it is held under for [openSealed].
  Future<Map<String, Object?>> present({
    required List<int> clientNonce,
    bool oneTimeKey = false,
    List<int>? serverNonce,
  }) async {
    final nonce = serverNonce ?? tomServerIdentityNonce();
    final otk = oneTimeKey ? await algorithm.newOneTimeKey() : null;
    final message = tomServerIdentityMessage(
      clientNonce: clientNonce,
      serverNonce: nonce,
      serverStart: serverStart,
      oneTimeKey: otk?.publicKey ?? const [],
    );
    String? id;
    if (otk != null) {
      id = base64Url.encode(tomServerIdentityNonce()).replaceAll('=', '');
      _hold(
        id,
        _HeldOneTimeKey(
          otk,
          message,
          TomClock.current.now().add(oneTimeKeyLifetime),
        ),
      );
    }
    return {
      'publicKey': base64.encode(publicKey),
      'serverNonce': base64.encode(nonce),
      'serverStart': serverStart,
      if (otk != null) 'oneTimeKey': base64.encode(otk.publicKey),
      'oneTimeKeyId': ?id,
      'signature': base64.encode(
        await sign(message, format.identityContextBytes),
      ),
      if (changes.isNotEmpty) 'changes': [for (final c in changes) c.toJson()],
    };
  }

  void _hold(String id, _HeldOneTimeKey held) {
    _dropExpired();
    while (_oneTime.length >= oneTimeKeysHeld) {
      _oneTime.remove(_oneTime.keys.first)?.key.dispose();
    }
    _oneTime[id] = held;
  }

  void _dropExpired() {
    final now = TomClock.current.now();
    _oneTime.removeWhere((_, held) {
      final expired = !now.isBefore(held.expires);
      if (expired) held.key.dispose();
      return expired;
    });
  }

  /// How many one-time keys are held now.
  int get oneTimeKeysHeldNow {
    _dropExpired();
    return _oneTime.length;
  }

  /// The plaintext of a value a client sealed to a one-time key of
  /// [present] (`{kem, nonce, ciphertext, oneTimeKeyId}`, as the kernel's
  /// `tomSealToServer` writes it). The one-time key is used once: it is
  /// gone afterwards, opened or not. Throws
  /// [TomServerIdentityKeyException.sealedRefusedKey] for an unknown, used
  /// or expired key, or a value that does not open.
  Future<Uint8List> openSealed(Map<String, Object?> sealed) async {
    TomServerIdentityKeyException refused(String why) =>
        TomServerIdentityKeyException(
          TomServerIdentityKeyException.sealedRefusedKey,
          'The sealed value is refused: $why.',
          parameters: {'reason': why},
        );
    _dropExpired();
    final id = sealed['oneTimeKeyId'];
    final held = id is String ? _oneTime.remove(id) : null;
    if (held == null) throw refused('no one-time key of this server');
    try {
      final shared = await held.key.decapsulate(
        base64.decode(sealed['kem']! as String),
      );
      try {
        return tomServerIdentityOpen(
          sharedSecret: shared,
          transcript: held.transcript,
          sealed: sealed,
          info: format.sealInfo,
        );
      } finally {
        shared.fillRange(0, shared.length, 0);
      }
    } on Object {
      throw refused('it does not open');
    } finally {
      held.key.dispose();
    }
  }

  /// A new key in this one's place: this key signs it (the statement a
  /// client that pinned this key follows), the file is rewritten, and this
  /// key's secret is gone. Answers the new identity.
  Future<TomServerIdentity> rotate() => _rotateInto(file, keyEncryptionKey);

  Future<TomServerIdentity> _rotateInto(
    File? target,
    TomKeyEncryptionKey? kek,
  ) async {
    final next = await algorithm.generate();
    final statement = TomServerIdentityChange(
      from: publicKey,
      to: next.publicKey,
      signature: await sign(next.publicKey, format.changeContextBytes),
    );
    final all = [...changes, statement];
    final rotated = TomServerIdentity._(
      next,
      algorithm,
      format,
      TomClock.current.now().toUtc(),
      all.length > changesKept ? all.sublist(all.length - changesKept) : all,
      target,
      keyEncryptionKey: kek,
      oneTimeKeyLifetime: oneTimeKeyLifetime,
    );
    await rotated._save();
    if (identical(current, this)) current = rotated;
    dispose();
    return rotated;
  }

  /// A 32-byte key derived from the secret key for [label] (HKDF-SHA-256,
  /// salted with [salt]): what the server seals its own files under that
  /// must open behind the same boundary as this key. A rotated key derives
  /// another.
  Uint8List deriveKey(
    String label, {
    String salt = 'tom-server-identity-derive-v1',
  }) {
    final secret = _key.extractSecretKey();
    try {
      return TomHkdf.sha256.derive(
        secret,
        salt: utf8.encode(salt),
        info: utf8.encode(label),
        length: 32,
      );
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Wipes the secret key and the one-time keys held.
  void dispose() {
    _key.dispose();
    for (final held in _oneTime.values) {
      held.key.dispose();
    }
    _oneTime.clear();
  }

  /// Installs [current] from [settings], the `serverIdentity` configuration
  /// map:
  ///
  /// | Key | Meaning |
  /// | --- | ------- |
  /// | `file` | the key file (made at the first start) |
  /// | `secretKey` | instead of `file`: the secret key, base64, or a `secret:` reference to it |
  /// | `keyEncryptionKey` | with `file`: the key-encryption key wrapping the secret, an entry as `fieldEncryption.keys` takes one (`{id, kind, ...}`) |
  /// | `format` | `tom` (default) or `{identityContext, changeContext, sealInfo}` |
  /// | `oneTimeKeySeconds` | how long a one-time key is held; default 300 |
  ///
  /// The algorithm is [TomServerIdentityAlgorithms.installed]. Throws
  /// [TomServerIdentityKeyException.configInvalidKey] for a value of the
  /// wrong shape.
  static Future<TomServerIdentity> configure(Object? settings) async {
    Never invalid(String why) => throw TomServerIdentityKeyException(
      TomServerIdentityKeyException.configInvalidKey,
      'The $configurationKey configuration is invalid: $why.',
      parameters: {'reason': why},
    );
    if (settings is! Map) invalid('it is not a map');
    final seconds = settings['oneTimeKeySeconds'] ?? 300;
    if (seconds is! int || seconds < 1) {
      invalid('`oneTimeKeySeconds` is not a positive whole number');
    }
    final format = _formatOf(settings['format'], invalid);
    final path = settings['file'];
    final secretKey = settings['secretKey'];
    if ((path == null) == (secretKey == null)) {
      invalid('name either `file` or `secretKey`');
    }
    final lifetime = Duration(seconds: seconds);
    final TomServerIdentity identity;
    if (secretKey != null) {
      if (secretKey is! String) invalid('`secretKey` is not a string');
      final text = TomSecretReference.isReference(secretKey)
          ? await TomSecrets.resolve(secretKey)
          : secretKey;
      final Uint8List bytes;
      try {
        bytes = base64.decode(text);
      } on FormatException {
        invalid('`secretKey` is no base64');
      }
      identity = await fromSecretKey(
        bytes,
        format: format,
        oneTimeKeyLifetime: lifetime,
      );
      bytes.fillRange(0, bytes.length, 0);
    } else {
      if (path is! String || path.isEmpty) invalid('`file` is not a path');
      final entry = settings['keyEncryptionKey'];
      TomKeyEncryptionKey? kek;
      if (entry != null) {
        if (entry is! Map) invalid('`keyEncryptionKey` is not a map');
        kek = await tomKeyEncryptionKeyFromSettings(
          entry.cast<String, Object?>(),
          invalid,
        );
      }
      identity = await loadOrCreate(
        File(path),
        keyEncryptionKey: kek,
        format: format,
        oneTimeKeyLifetime: lifetime,
      );
    }
    current?.dispose();
    return current = identity;
  }

  static TomServerIdentityFormat _formatOf(
    Object? value,
    Never Function(String) invalid,
  ) {
    if (value == null || value == 'tom') return TomServerIdentityFormat.tom;
    if (value is! Map) invalid('`format` is neither `tom` nor a map');
    String label(String name) {
      final v = value[name];
      if (v is! String || v.isEmpty) invalid('`format.$name` is not a label');
      return v;
    }

    return TomServerIdentityFormat(
      identityContext: label('identityContext'),
      changeContext: label('changeContext'),
      sealInfo: label('sealInfo'),
    );
  }
}

/// Makes [path] readable and writable by its owner alone (POSIX, through
/// libc's `chmod`: a server image on `scratch` has no chmod program; on
/// Windows the folder's own permissions apply). Throws
/// [TomServerIdentityKeyException.notPrivateKey] when it fails: a key file
/// others could read is not written.
void tomServerOwnerOnly(String path) {
  if (Platform.isWindows) return;
  final native = path.toNativeUtf8();
  try {
    final chmod = DynamicLibrary.process()
        .lookupFunction<
          Int32 Function(Pointer<Utf8>, Uint32),
          int Function(Pointer<Utf8>, int)
        >('chmod');
    if (chmod(native, 384) != 0) {
      throw TomServerIdentityKeyException(
        TomServerIdentityKeyException.notPrivateKey,
        'The file $path could not be made its owner\'s alone (chmod 600).',
        parameters: {'file': path},
      );
    }
  } finally {
    malloc.free(native);
  }
}
