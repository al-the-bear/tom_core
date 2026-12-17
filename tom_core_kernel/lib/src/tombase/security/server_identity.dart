/// A server's identity key as its clients see it: every server has a signing
/// key pair of its own, and a client pins its public key as SSH pins a host
/// key. Before it sends anything that matters, the client sends a fresh
/// nonce; the server signs it with its own nonce, its start time and,
/// optionally, a one-time public key, and the client checks the signature
/// against the key it pinned. A value the client must give only to that
/// server process is sealed to the one-time key.
///
/// TLS certificates do not cover this: a server reached by an address,
/// through a relay or a tunnel, or before any certificate exists.
///
/// This library holds what needs no post-quantum code: the bytes that are
/// signed, the fingerprint and its words, the pins, the decision and the
/// sealing. The two primitives it needs — verifying a signature, and
/// encapsulating to the one-time key — come through
/// [TomServerIdentityCrypto] (`tom_core_pqc`'s `TomPqcServerIdentity` for
/// the composite ML-DSA-65 + Ed25519 key and the ML-KEM-768 + X25519
/// one-time key).
///
/// The formats are the Tom Secrets Manager's: with its labels
/// ([TomServerIdentityFormat]) its identity proofs, key-change statements,
/// pins and sealed claims read and verify byte for byte.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:tom_basics/tom_basics.dart' show TomClock;
import 'package:tom_crypto/tom_crypto.dart';

import '../little_things/exception_base.dart';

/// The length of the nonces of the identity exchange.
const int tomServerIdentityNonceLength = 32;

/// The labels a deployment's identity exchange is bound to: the context of
/// the signature over the exchange, the context of a key-change statement,
/// and the HKDF info of a value sealed to the one-time key. Signatures made
/// under one format never verify under another.
final class TomServerIdentityFormat {
  /// A format of its own (the Tom Secrets Manager's: `tsm-identity-v1`,
  /// `tsm-identity-change-v1`, `tsm-claim-v1`).
  const TomServerIdentityFormat({
    required this.identityContext,
    required this.changeContext,
    required this.sealInfo,
  });

  /// The framework's format.
  static const TomServerIdentityFormat tom = TomServerIdentityFormat(
    identityContext: 'tom-server-identity-v1',
    changeContext: 'tom-server-identity-change-v1',
    sealInfo: 'tom-server-seal-v1',
  );

  /// The context of the signature over the exchange.
  final String identityContext;

  /// The context of a key-change statement.
  final String changeContext;

  /// The HKDF info of a sealed value's key.
  final String sealInfo;

  /// [identityContext] as bytes.
  Uint8List get identityContextBytes =>
      Uint8List.fromList(ascii.encode(identityContext));

  /// [changeContext] as bytes.
  Uint8List get changeContextBytes =>
      Uint8List.fromList(ascii.encode(changeContext));
}

/// The two primitives of the identity exchange, for the key algorithm the
/// server uses.
abstract interface class TomServerIdentityCrypto {
  /// Whether [signature] is a signature of [message] under [publicKey] with
  /// the [context].
  Future<bool> verify({
    required Uint8List publicKey,
    required Uint8List message,
    required Uint8List signature,
    required Uint8List context,
  });

  /// A shared secret (32 bytes) and its ciphertext for the one-time
  /// [publicKey].
  Future<({Uint8List ciphertext, Uint8List sharedSecret})> encapsulate(
    Uint8List publicKey,
  );
}

/// A signing key of the server identity's algorithm, with its secret.
abstract interface class TomServerIdentitySigningKey {
  /// The public key.
  Uint8List get publicKey;

  /// A copy of the secret key, for the key file; the caller wipes it.
  Uint8List extractSecretKey();

  /// The signature of [message] with the [context].
  Future<Uint8List> sign(Uint8List message, Uint8List context);

  /// Wipes the secret key.
  void dispose();
}

/// A one-time key of one identity exchange: a value sealed to it opens only
/// in the process that made it.
abstract interface class TomServerOneTimeKey {
  /// The public key.
  Uint8List get publicKey;

  /// The shared secret (32 bytes) of [ciphertext].
  Future<Uint8List> decapsulate(Uint8List ciphertext);

  /// Wipes the secret key.
  void dispose();
}

/// The algorithms of a server identity: the signing key, the one-time key
/// and the primitives a client checks them with.
abstract interface class TomServerIdentityAlgorithm {
  /// Its name, recorded in the key file (`ml-dsa-65-ed25519`).
  String get name;

  /// A new signing key.
  Future<TomServerIdentitySigningKey> generate();

  /// The signing key of [secretKey]; throws for bytes that are no such key.
  Future<TomServerIdentitySigningKey> fromSecretKey(Uint8List secretKey);

  /// A new one-time key.
  Future<TomServerOneTimeKey> newOneTimeKey();

  /// Verifying and encapsulating, as a client does.
  TomServerIdentityCrypto get crypto;
}

/// The server identity algorithm installed for this process.
abstract final class TomServerIdentityAlgorithms {
  /// The algorithm a server identity uses unless one is named:
  /// `TomPqcServerIdentity.install()` of `tom_core_pqc` installs the
  /// composite ML-DSA-65 + Ed25519 key with ML-KEM-768 + X25519 one-time
  /// keys.
  static TomServerIdentityAlgorithm? installed;
}

/// A fresh nonce of [tomServerIdentityNonceLength] bytes.
Uint8List tomServerIdentityNonce() {
  final random = Random.secure();
  return Uint8List.fromList(
    List.generate(tomServerIdentityNonceLength, (_) => random.nextInt(256)),
  );
}

/// What the server signs in the identity exchange: the client's nonce, its
/// own nonce (32 bytes each), its start time (milliseconds since the epoch,
/// 8 bytes, unsigned, big-endian) and the one-time public key (none when it
/// offers none).
Uint8List tomServerIdentityMessage({
  required List<int> clientNonce,
  required List<int> serverNonce,
  required int serverStart,
  List<int> oneTimeKey = const [],
}) {
  if (clientNonce.length != tomServerIdentityNonceLength ||
      serverNonce.length != tomServerIdentityNonceLength) {
    throw ArgumentError('the nonces are 32 bytes');
  }
  final start = ByteData(8)..setUint64(0, serverStart);
  return Uint8List.fromList([
    ...clientNonce,
    ...serverNonce,
    ...start.buffer.asUint8List(),
    ...oneTimeKey,
  ]);
}

/// The fingerprint of a public identity key: its SHA-256, lower-case hex.
String tomServerIdentityFingerprint(List<int> publicKey) =>
    crypto.sha256.convert(publicKey).toString();

/// The fingerprint of [publicKey] as eight words people compare
/// ([tomKeyWords]).
String tomServerIdentityWords(List<int> publicKey) => tomKeyWords(publicKey);

bool _sameKey(List<int> a, List<int> b) => tomConstantTimeBytesEquals(a, b);

/// A statement of a server that replaced its identity key: the key [from]
/// signed the key [to] (the format's change context).
final class TomServerIdentityChange {
  /// [from] signed [to] with [signature].
  const TomServerIdentityChange({
    required this.from,
    required this.to,
    required this.signature,
  });

  /// From the wire; null when it cannot be read.
  static TomServerIdentityChange? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      return TomServerIdentityChange(
        from: base64.decode(json['from'] as String),
        to: base64.decode(json['to'] as String),
        signature: base64.decode(json['signature'] as String),
      );
    } on Object {
      return null;
    }
  }

  /// The key that signed.
  final Uint8List from;

  /// The key it was replaced by.
  final Uint8List to;

  /// The signature of [to] by [from].
  final Uint8List signature;

  /// For the wire and the server's key file.
  Map<String, Object?> toJson() => {
    'from': base64.encode(from),
    'to': base64.encode(to),
    'signature': base64.encode(signature),
  };
}

/// How a pin came to be.
enum TomServerPinSource {
  /// The process this client started said it on its standard output.
  start('start'),

  /// A pairing, or a device record.
  pairing('pairing'),

  /// The user compared the words, or gave the key.
  trust('trust'),

  /// The pinned key signed the one that replaced it.
  rotation('rotation'),

  /// The key was proven under an invitation's fingerprint.
  invitation('invitation'),

  /// The key the server presented the first time, nobody comparing (trust
  /// on first use).
  firstUse('first-use');

  const TomServerPinSource(this.wireName);

  /// As a pin file writes it.
  final String wireName;
}

/// One pinned server: the [host] (and, for a local service, the runtime
/// directory) it answers on, and its public identity [key].
final class TomServerIdentityPin {
  /// A pin of [key] for [host] and [runtime].
  TomServerIdentityPin({
    required this.host,
    required this.runtime,
    required this.key,
    required this.source,
    required this.at,
  });

  /// The server's name or address (`https://<host>[:<port>]`, a machine).
  final String host;

  /// Where on [host] it answers, or null: wherever it answers.
  final String? runtime;

  /// The public identity key.
  final Uint8List key;

  /// How it came to be.
  final TomServerPinSource source;

  /// When it was pinned.
  final DateTime at;

  /// The key's words.
  String get words => tomServerIdentityWords(key);

  /// As a pin file writes it.
  Map<String, Object?> toJson() => {
    'host': host,
    'runtime': ?runtime,
    'key': base64.encode(key),
    'source': source.wireName,
    'at': at.toUtc().toIso8601String(),
  };

  /// From a pin file; null when it cannot be read. An unknown source reads
  /// as [TomServerPinSource.trust].
  static TomServerIdentityPin? fromJson(Object? json) {
    if (json is! Map || json['host'] is! String || json['key'] is! String) {
      return null;
    }
    try {
      return TomServerIdentityPin(
        host: json['host'] as String,
        runtime: json['runtime'] as String?,
        key: base64.decode(json['key'] as String),
        source: TomServerPinSource.values.firstWhere(
          (s) => s.wireName == json['source'],
          orElse: () => TomServerPinSource.trust,
        ),
        at:
            DateTime.tryParse('${json['at']}') ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    } on FormatException {
      return null;
    }
  }
}

/// The servers a client pinned.
abstract interface class TomServerIdentityPins {
  /// Every pin.
  Future<List<TomServerIdentityPin>> all();

  /// Pins [key] for [host] and [runtime] (null: wherever the host's server
  /// answers), in place of what was pinned for the two.
  Future<void> pin(
    String host,
    String? runtime,
    List<int> key,
    TomServerPinSource source,
  );

  /// Removes the pins of [host] and [runtime] (null: every pin of the
  /// host); answers how many.
  Future<int> remove(String host, String? runtime);
}

/// Pins kept in memory (a test, one session, or a store of the
/// application's own behind it).
final class TomMemoryServerIdentityPins implements TomServerIdentityPins {
  final List<TomServerIdentityPin> _pins = [];

  @override
  Future<List<TomServerIdentityPin>> all() async => List.of(_pins);

  @override
  Future<void> pin(
    String host,
    String? runtime,
    List<int> key,
    TomServerPinSource source,
  ) async {
    _pins
      ..removeWhere((p) => p.host == host && p.runtime == runtime)
      ..add(
        TomServerIdentityPin(
          host: host,
          runtime: runtime,
          key: Uint8List.fromList(key),
          source: source,
          at: TomClock.current.now().toUtc(),
        ),
      );
  }

  @override
  Future<int> remove(String host, String? runtime) async {
    final before = _pins.length;
    _pins.removeWhere(
      (p) => p.host == host && (runtime == null || p.runtime == runtime),
    );
    return before - _pins.length;
  }
}

/// The pins of [pins] that hold for the server [host] answering in
/// [runtime]: those of the runtime itself, else those of the host wherever
/// it answers.
Future<List<TomServerIdentityPin>> tomServerIdentityPinsFor(
  TomServerIdentityPins pins,
  String host,
  String? runtime,
) async {
  final ofHost = [
    for (final p in await pins.all())
      if (p.host == host) p,
  ];
  final exact = [
    for (final p in ofHost)
      if (runtime != null && p.runtime == runtime) p,
  ];
  return exact.isNotEmpty
      ? exact
      : [
          for (final p in ofHost)
            if (p.runtime == null) p,
        ];
}

/// How a presented key stands against the pins.
enum TomServerPinVerdict {
  /// It is the key pinned.
  pinned,

  /// The pinned key signed its way to it: pin it in the old one's place.
  rotated,

  /// Nothing is pinned for this server.
  unpinned,

  /// Another key is pinned, and no statement leads from it to this one.
  changed,
}

/// How [presented] stands against [pinned], [changes] being the server's
/// key-change statements: followed from a pinned key, each checked with
/// [crypto] under [format]'s change context.
Future<TomServerPinVerdict> tomJudgeServerIdentity({
  required List<TomServerIdentityPin> pinned,
  required Uint8List presented,
  required List<TomServerIdentityChange> changes,
  required TomServerIdentityCrypto crypto,
  TomServerIdentityFormat format = TomServerIdentityFormat.tom,
}) async {
  if (pinned.isEmpty) return TomServerPinVerdict.unpinned;
  for (final pin in pinned) {
    if (_sameKey(pin.key, presented)) return TomServerPinVerdict.pinned;
  }
  final context = format.changeContextBytes;
  for (final pin in pinned) {
    var at = pin.key;
    // A chain is no longer than the statements there are.
    for (var step = 0; step < changes.length; step++) {
      final next = changes.where((c) => _sameKey(c.from, at)).firstOrNull;
      if (next == null) break;
      if (!await crypto.verify(
        publicKey: at,
        message: next.to,
        signature: next.signature,
        context: context,
      )) {
        break;
      }
      at = next.to;
      if (_sameKey(at, presented)) return TomServerPinVerdict.rotated;
    }
  }
  return TomServerPinVerdict.changed;
}

/// Why a server's identity was not accepted: nothing was sent to it.
final class TomServerIdentityException extends TomException {
  /// [key] with [defaultUserMessage]; [proof] is what the server
  /// presented, when its signature held (its words for the user to compare).
  TomServerIdentityException(
    super.key,
    super.defaultUserMessage, {
    this.proof,
    super.parameters,
  });

  /// The answer could not be read, or its signature does not hold.
  static const String proofInvalidKey = 'identity.server.proof_invalid';

  /// Nothing is pinned for the server, and no words were compared.
  static const String unpinnedKey = 'identity.server.unpinned';

  /// Another key is pinned, and no key-change statement leads to this one.
  static const String keyChangedKey = 'identity.server.key_changed';

  /// The words given do not name the key the server presented.
  static const String wordsMismatchKey = 'identity.server.words_mismatch';

  /// What the server presented, when its signature held.
  final TomServerIdentityProof? proof;
}

/// What the server presented in the identity exchange, its signature
/// checked.
final class TomServerIdentityProof {
  /// The server's key, nonce, start, one-time key and statements.
  const TomServerIdentityProof({
    required this.publicKey,
    required this.serverNonce,
    required this.serverStart,
    required this.oneTimeKey,
    required this.oneTimeKeyId,
    required this.changes,
    required this.transcript,
  });

  /// Its public identity key.
  final Uint8List publicKey;

  /// Its nonce.
  final Uint8List serverNonce;

  /// When it started (milliseconds since the epoch).
  final int serverStart;

  /// The one-time public key of this exchange, or null.
  final Uint8List? oneTimeKey;

  /// The id the server keeps the one-time key under, or null.
  final String? oneTimeKeyId;

  /// The statements of its earlier keys, oldest first.
  final List<TomServerIdentityChange> changes;

  /// The bytes it signed ([tomServerIdentityMessage]).
  final Uint8List transcript;

  /// The key's fingerprint.
  String get fingerprint => tomServerIdentityFingerprint(publicKey);

  /// The key's words.
  String get words => tomServerIdentityWords(publicKey);

  /// The server's answer [answer] to the client's [clientNonce], checked:
  /// `{publicKey, serverNonce, serverStart, oneTimeKey?, oneTimeKeyId?,
  /// signature, changes?}` (keys and bytes in base64). [serverNonce] and
  /// [serverStart] are given instead when the exchange carried them
  /// elsewhere (the Tom Secrets Manager's challenge). Throws
  /// [TomServerIdentityException] ([TomServerIdentityException.proofInvalidKey])
  /// when it cannot be read or its signature does not hold.
  static Future<TomServerIdentityProof> verify(
    Map<String, Object?> answer, {
    required List<int> clientNonce,
    required TomServerIdentityCrypto crypto,
    TomServerIdentityFormat format = TomServerIdentityFormat.tom,
    List<int>? serverNonce,
    int? serverStart,
  }) async {
    TomServerIdentityException invalid(String why) =>
        TomServerIdentityException(
          TomServerIdentityException.proofInvalidKey,
          'The server\'s identity proof does not hold: $why.',
          parameters: {'reason': why},
        );
    final Uint8List publicKey;
    final Uint8List nonce;
    final int start;
    final Uint8List? oneTimeKey;
    final Uint8List signature;
    try {
      publicKey = base64.decode(answer['publicKey']! as String);
      nonce = serverNonce == null
          ? base64.decode(answer['serverNonce']! as String)
          : Uint8List.fromList(serverNonce);
      start = serverStart ?? (answer['serverStart']! as num).toInt();
      final otk = answer['oneTimeKey'];
      oneTimeKey = otk is String ? base64.decode(otk) : null;
      signature = base64.decode(answer['signature']! as String);
    } on Object {
      throw invalid('the answer cannot be read');
    }
    final Uint8List transcript;
    try {
      transcript = tomServerIdentityMessage(
        clientNonce: clientNonce,
        serverNonce: nonce,
        serverStart: start,
        oneTimeKey: oneTimeKey ?? const [],
      );
    } on ArgumentError {
      throw invalid('a nonce is not 32 bytes');
    }
    final bool valid;
    try {
      valid = await crypto.verify(
        publicKey: publicKey,
        message: transcript,
        signature: signature,
        context: format.identityContextBytes,
      );
    } on Object {
      throw invalid('the signature cannot be checked');
    }
    if (!valid) throw invalid('the signature is not the key\'s');
    final id = answer['oneTimeKeyId'];
    return TomServerIdentityProof(
      publicKey: publicKey,
      serverNonce: nonce,
      serverStart: start,
      oneTimeKey: oneTimeKey,
      oneTimeKeyId: id is String ? id : null,
      changes: [
        for (final c in answer['changes'] as List? ?? const [])
          ?TomServerIdentityChange.fromJson(c),
      ],
      transcript: transcript,
    );
  }
}

/// What a client checks a server's identity with: its pins, the
/// primitives and the format.
final class TomServerIdentityTrust {
  /// The pins in [pins], checked with [crypto] under [format].
  TomServerIdentityTrust({
    required this.pins,
    required this.crypto,
    this.format = TomServerIdentityFormat.tom,
    this.pinOnFirstUse = false,
  });

  /// The pins.
  final TomServerIdentityPins pins;

  /// The primitives.
  final TomServerIdentityCrypto crypto;

  /// The labels of the exchange.
  final TomServerIdentityFormat format;

  /// Whether a server that is not pinned yet is pinned as it presents
  /// itself, nobody comparing (trust on first use): for a client that
  /// knows by other means whom it talks to, or accepts the first answer.
  final bool pinOnFirstUse;

  /// Checks the server [host] (in [runtime]) by its [answer] to
  /// [clientNonce], and answers the proof:
  ///
  /// - its signature must hold;
  /// - the key pinned: accepted;
  /// - a key the pinned one signed its way to: accepted, and pinned in its
  ///   place;
  /// - nothing pinned: pinned when [comparedWords] (what the user read on
  ///   the server, or its hex fingerprint) name it, or on first use with
  ///   [pinOnFirstUse]; otherwise refused;
  /// - another key: refused, until the pin is removed.
  ///
  /// A refusal is a [TomServerIdentityException] carrying the proof when
  /// its signature held (so the user can be shown its words).
  Future<TomServerIdentityProof> check(
    Map<String, Object?> answer, {
    required String host,
    String? runtime,
    required List<int> clientNonce,
    String? comparedWords,
    List<int>? serverNonce,
    int? serverStart,
  }) async {
    final proof = await TomServerIdentityProof.verify(
      answer,
      clientNonce: clientNonce,
      crypto: crypto,
      format: format,
      serverNonce: serverNonce,
      serverStart: serverStart,
    );
    final pinned = await tomServerIdentityPinsFor(pins, host, runtime);
    final verdict = await tomJudgeServerIdentity(
      pinned: pinned,
      presented: proof.publicKey,
      changes: proof.changes,
      crypto: crypto,
      format: format,
    );
    switch (verdict) {
      case TomServerPinVerdict.pinned:
        return proof;
      case TomServerPinVerdict.rotated:
        final where = pinned.first.runtime;
        await pins.pin(
          host,
          where,
          proof.publicKey,
          TomServerPinSource.rotation,
        );
        return proof;
      case TomServerPinVerdict.unpinned:
        if (comparedWords != null) {
          if (!tomKeyNamedBy(comparedWords, proof.publicKey)) {
            throw TomServerIdentityException(
              TomServerIdentityException.wordsMismatchKey,
              'The words given are not those of the key the server presents.',
              proof: proof,
              parameters: {'host': host, 'words': proof.words},
            );
          }
          await pins.pin(
            host,
            runtime,
            proof.publicKey,
            TomServerPinSource.trust,
          );
          return proof;
        }
        if (pinOnFirstUse) {
          await pins.pin(
            host,
            runtime,
            proof.publicKey,
            TomServerPinSource.firstUse,
          );
          return proof;
        }
        throw TomServerIdentityException(
          TomServerIdentityException.unpinnedKey,
          'The server is not pinned yet: compare its words '
          '(${proof.words}) with those it shows.',
          proof: proof,
          parameters: {'host': host, 'words': proof.words},
        );
      case TomServerPinVerdict.changed:
        throw TomServerIdentityException(
          TomServerIdentityException.keyChangedKey,
          'The server presents another identity key than the one pinned, '
          'and no statement of the pinned key leads to it.',
          proof: proof,
          parameters: {'host': host, 'words': proof.words},
        );
    }
  }
}

Uint8List _sealKey(List<int> sharedSecret, List<int> transcript, String info) =>
    TomHkdf.sha256.derive(
      sharedSecret,
      // Bound to this exchange: the nonces, the start and the one-time key.
      salt: crypto.sha256.convert(transcript).bytes,
      info: ascii.encode(info),
      length: 32,
    );

/// [plaintext] sealed for the holder of the one-time key whose
/// [sharedSecret] has the ciphertext [kemCiphertext]: `{kem, nonce,
/// ciphertext}` in base64. The key is HKDF-SHA-256 of the shared secret,
/// salted with the SHA-256 of the [transcript] the server signed, info
/// [info]; the cipher AES-256-GCM, `ciphertext` the encrypted bytes with
/// the 16-byte tag after them.
Map<String, Object?> tomServerIdentitySeal({
  required List<int> sharedSecret,
  required List<int> kemCiphertext,
  required List<int> transcript,
  required List<int> plaintext,
  String info = 'tom-server-seal-v1',
}) {
  final key = _sealKey(sharedSecret, transcript, info);
  try {
    final box = TomAead.aes256Gcm.seal(key, plaintext);
    return {
      'kem': base64.encode(kemCiphertext),
      'nonce': base64.encode(box.nonce),
      'ciphertext': base64.encode([...box.ciphertext, ...box.tag]),
    };
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// The plaintext of [sealed], opened with the [sharedSecret] the one-time
/// key's holder decapsulated from `sealed['kem']`. Throws
/// [FormatException] for a value that cannot be read or does not open.
Uint8List tomServerIdentityOpen({
  required List<int> sharedSecret,
  required List<int> transcript,
  required Map<String, Object?> sealed,
  String info = 'tom-server-seal-v1',
}) {
  final key = _sealKey(sharedSecret, transcript, info);
  try {
    final nonce = base64.decode(sealed['nonce']! as String);
    final bytes = base64.decode(sealed['ciphertext']! as String);
    if (bytes.length < 16) throw const FormatException('no tag');
    return TomAead.aes256Gcm.open(
      key,
      bytes.sublist(0, bytes.length - 16),
      nonce: nonce,
      tag: bytes.sublist(bytes.length - 16),
    );
  } on Object {
    throw const FormatException('the sealed value does not open');
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// [plaintext] sealed to the one-time key of [proof] (encapsulated with
/// [crypto]), bound to the exchange it came from and labelled with
/// [format]'s seal info. Throws [StateError] when the server offered no
/// one-time key.
Future<Map<String, Object?>> tomSealToServer({
  required TomServerIdentityProof proof,
  required TomServerIdentityCrypto crypto,
  required List<int> plaintext,
  TomServerIdentityFormat format = TomServerIdentityFormat.tom,
}) async {
  final oneTimeKey = proof.oneTimeKey;
  if (oneTimeKey == null) {
    throw StateError('the server offered no one-time key');
  }
  final sealedTo = await crypto.encapsulate(oneTimeKey);
  try {
    return {
      ...tomServerIdentitySeal(
        sharedSecret: sealedTo.sharedSecret,
        kemCiphertext: sealedTo.ciphertext,
        transcript: proof.transcript,
        plaintext: plaintext,
        info: format.sealInfo,
      ),
      'oneTimeKeyId': ?proof.oneTimeKeyId,
    };
  } finally {
    sealedTo.sharedSecret.fillRange(0, sealedTo.sharedSecret.length, 0);
  }
}
