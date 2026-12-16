/// Sign-in with a device's own key: the server issues a single-use challenge,
/// the device signs it with its private key, and the server verifies the
/// signature with the public key the application's key directory holds for it.
///
/// No password, no username and no shared secret: what proves the device is
/// the key it never hands out. The application decides which keys exist — a
/// [TomDeviceKeyDirectory] it implements answers, for a key id, the public
/// key, its algorithm and the principal (with its tenant) the key signs in as.
///
/// ## The ceremony
///
/// 1. The device asks for a challenge for its key id:
///    `TomAuthenticationServer.beginKeyChallenge(keyId)`
///    ([TomKeyChallengeAuthentication.beginChallenge]). The challenge is
///    random, short-lived ([TomKeyChallengeAuthentication.globalSettingChallengeValidity])
///    and recorded in the [TomKeyChallengeStore] for that key id.
/// 2. The device signs [TomKeyChallengeAuthentication.messageOf] — a
///    domain-separated text naming the key id and the challenge — and sends
///    `{keyId, challenge, signature}` ([TomKeyChallengeCredential]) to
///    `TomAuthenticationServer.authenticateKeyChallenge`.
/// 3. The [TomKeyChallengeAuthenticationService] — installed as the user
///    authentication service, wrapping the deployment's own — spends the
///    challenge (once, for that key only), looks the key up, refuses an
///    unknown or revoked one, verifies the signature with the algorithm the
///    directory names ([TomSignatures]) and hands the key's principal to the
///    login, which issues the tokens with the key's tenant as their `tenant`
///    claim.
///
/// ## Algorithms
///
/// Whatever [TomSignatures] has registered: Ed25519 is built in; package
/// `tom_core_pqc` adds ML-DSA-65 and the composite ML-DSA-65 + Ed25519, whose
/// two halves must both verify. A key whose algorithm is not registered never
/// verifies.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../little_things/server_exception.dart';
import 'authentication_server.dart';

// =============================================================================
// THE KEY DIRECTORY
// =============================================================================

/// One device key, as the application's [TomDeviceKeyDirectory] answers it.
class TomDeviceKey {
  /// A key: [publicKey] in the encoding of [algorithm] (a name of
  /// [TomSignatures]), signing in as [principal] with [acd]; [tenant] is the
  /// tenant the principal belongs to, `null` outside tenancy or when the
  /// principal names it itself. A [revoked] key is refused.
  TomDeviceKey({
    required this.keyId,
    required this.publicKey,
    required this.algorithm,
    required this.principal,
    TomAccessControlDefinition? acd,
    this.tenant,
    this.revoked = false,
  }) : acd = acd ?? TomAccessControlDefinition();

  /// The key's id, as the device names it.
  final String keyId;

  /// The public key, raw, in the algorithm's encoding.
  final Uint8List publicKey;

  /// The algorithm's name, e.g. [TomSignatures.ed25519].
  final String algorithm;

  /// Who the key signs in as. An authenticated principal.
  final TomPrincipal principal;

  /// The principal's access-control definition.
  final TomAccessControlDefinition acd;

  /// The tenant the principal belongs to.
  final String? tenant;

  /// Whether the key is revoked: still known, never accepted.
  final bool revoked;

  /// [principal] with [tenant] set when it names none.
  TomPrincipal get tenantedPrincipal {
    if (tenant != null) principal.tenant ??= tenant;
    return principal;
  }

  @override
  String toString() =>
      'TomDeviceKey($keyId, $algorithm'
      '${revoked ? ', revoked' : ''})';
}

/// Which device keys exist: implemented by the application (the tsm server:
/// its realms' device lists).
abstract class TomDeviceKeyDirectory {
  /// The key with id [keyId], or `null` when there is none.
  Future<TomDeviceKey?> lookup(String keyId);
}

/// A [TomDeviceKeyDirectory] over a map, for tests and small deployments.
class TomMemoryDeviceKeyDirectory implements TomDeviceKeyDirectory {
  final Map<String, TomDeviceKey> _keys = {};

  /// Adds or replaces [key].
  void add(TomDeviceKey key) => _keys[key.keyId] = key;

  /// Removes the key with id [keyId].
  void remove(String keyId) => _keys.remove(keyId);

  @override
  Future<TomDeviceKey?> lookup(String keyId) async => _keys[keyId];
}

// =============================================================================
// CHALLENGES AND NONCES
// =============================================================================

/// The challenges issued and not yet spent, and the nonces of signed requests
/// already seen.
///
/// The default is per process ([TomMemoryKeyChallengeStore]); a cluster
/// installs `TomSqlKeyChallengeStore` as a bean
/// (`TomBean.withType<TomKeyChallengeStore>(...)`) so a challenge issued by
/// one node is spent on another, and a nonce seen by one is refused by all.
abstract class TomKeyChallengeStore {
  /// Records [challenge] as issued for [keyId], answerable until [notAfter].
  Future<void> issue(String challenge, String keyId, DateTime notAfter);

  /// Removes [challenge] and answers whether it was issued for [keyId] and is
  /// still answerable. One call, so two answers racing on one challenge cannot
  /// both be told they are first.
  Future<bool> spend(String challenge, String keyId);

  /// Records [nonce] as seen for [keyId] until [notAfter], and answers whether
  /// it was new — `false` for a nonce seen before and not yet lapsed.
  Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter);

  /// The installed store, or [TomMemoryKeyChallengeStore.shared].
  static TomKeyChallengeStore resolve() {
    final installed = TomBean.getBeanByType(TomKeyChallengeStore);
    return installed is TomKeyChallengeStore
        ? installed
        : TomMemoryKeyChallengeStore.shared;
  }
}

/// The default [TomKeyChallengeStore]: maps in this process.
///
/// **Per process**: on several nodes the answer has to reach the node that
/// issued its challenge, or a shared store is installed.
class TomMemoryKeyChallengeStore implements TomKeyChallengeStore {
  /// The process-wide instance [TomKeyChallengeStore.resolve] falls back to.
  static final TomMemoryKeyChallengeStore shared = TomMemoryKeyChallengeStore();

  final Map<String, ({String keyId, DateTime notAfter})> _challenges = {};
  final Map<String, DateTime> _nonces = {};

  /// How many challenges and nonces are held. Test support.
  int get size => _challenges.length + _nonces.length;

  @override
  Future<void> issue(String challenge, String keyId, DateTime notAfter) async {
    _pruneLapsed();
    _challenges[challenge] = (keyId: keyId, notAfter: notAfter.toUtc());
  }

  @override
  Future<bool> spend(String challenge, String keyId) async {
    _pruneLapsed();
    final issued = _challenges[challenge];
    if (issued == null || issued.keyId != keyId) return false;
    _challenges.remove(challenge);
    return true;
  }

  @override
  Future<bool> claimNonce(String nonce, String keyId, DateTime notAfter) async {
    _pruneLapsed();
    final key = '$keyId\u0000$nonce';
    if (_nonces.containsKey(key)) return false;
    _nonces[key] = notAfter.toUtc();
    return true;
  }

  /// Discards everything. Test support only.
  void clear() {
    _challenges.clear();
    _nonces.clear();
  }

  void _pruneLapsed() {
    final now = tomNow();
    _challenges.removeWhere((_, issued) => !now.isBefore(issued.notAfter));
    _nonces.removeWhere((_, notAfter) => !now.isBefore(notAfter));
  }
}

// =============================================================================
// THE CREDENTIAL AND THE CHALLENGE
// =============================================================================

/// A device's answer to a challenge, as the credential of a login
/// ([TomAuthenticationData.key]).
class TomKeyChallengeCredential {
  /// The answer: [signature] (base64url) by key [keyId] over
  /// [TomKeyChallengeAuthentication.messageOf] its id and [challenge].
  const TomKeyChallengeCredential({
    required this.keyId,
    required this.challenge,
    required this.signature,
  });

  /// The key's id.
  final String keyId;

  /// The challenge the device answers.
  final String challenge;

  /// The signature, base64url.
  final String signature;

  /// The answer as one JSON text — what a client sends in
  /// `TomAuthenticationMessage.password`.
  String toSubmission() => jsonEncode({
    'keyId': keyId,
    'challenge': challenge,
    'signature': signature,
  });

  /// The answer in [submission], or `null` when it is not one.
  static TomKeyChallengeCredential? fromSubmission(String? submission) {
    if (submission == null) return null;
    try {
      final json = jsonDecode(submission);
      if (json is! Map) return null;
      final keyId = json['keyId'];
      final challenge = json['challenge'];
      final signature = json['signature'];
      if (keyId is! String ||
          challenge is! String ||
          signature is! String ||
          keyId.isEmpty ||
          challenge.isEmpty) {
        return null;
      }
      return TomKeyChallengeCredential(
        keyId: keyId,
        challenge: challenge,
        signature: signature,
      );
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'TomKeyChallengeCredential($keyId)';
}

/// A challenge issued for a key.
class TomKeyChallenge {
  /// [challenge] for key [keyId], answerable until [expiresAt].
  const TomKeyChallenge({
    required this.keyId,
    required this.challenge,
    required this.expiresAt,
  });

  /// The key the challenge is for.
  final String keyId;

  /// The challenge, base64url.
  final String challenge;

  /// When it stops being answerable.
  final DateTime expiresAt;

  /// The bytes the device signs.
  Uint8List get message =>
      TomKeyChallengeAuthentication.messageOf(keyId, challenge);

  /// The challenge as JSON, for a client.
  Map<String, Object?> toJson() => {
    'keyId': keyId,
    'challenge': challenge,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };
}

// =============================================================================
// ISSUING AND VERIFYING
// =============================================================================

/// Issues challenges and verifies the answers to them.
abstract final class TomKeyChallengeAuthentication {
  /// How long a challenge stays answerable.
  static Duration globalSettingChallengeValidity = const Duration(minutes: 2);

  /// The domain label of a challenge's signed text.
  static const String challengeLabel = 'tom-key-challenge-v1';

  /// The longest key id accepted.
  static const int maxKeyIdLength = 191;

  static final Random _random = Random.secure();

  /// A fresh challenge for key [keyId], recorded in the
  /// [TomKeyChallengeStore].
  ///
  /// Issued for any key id, known or not, so asking for one tells nobody
  /// which keys exist. Throws `login.error.device-key.invalid-key-id` for an
  /// empty or overlong key id.
  static Future<TomKeyChallenge> beginChallenge(String keyId) async {
    if (keyId.isEmpty || keyId.length > maxKeyIdLength) {
      throw TomLoginException(
        'login.error.device-key.invalid-key-id',
        'A key id has 1 to $maxKeyIdLength characters.',
        reason: TomLoginFailure.accountProblem,
      );
    }
    final challenge = base64Url
        .encode([for (var i = 0; i < 32; i++) _random.nextInt(256)])
        .replaceAll('=', '');
    final expiresAt = tomNow().add(globalSettingChallengeValidity);
    await TomKeyChallengeStore.resolve().issue(challenge, keyId, expiresAt);
    return TomKeyChallenge(
      keyId: keyId,
      challenge: challenge,
      expiresAt: expiresAt,
    );
  }

  /// The text a device signs to answer [challenge] with key [keyId]: the
  /// domain label, the key id and the challenge, one per line, UTF-8 — so a
  /// signature made for anything else, or for another key, never answers.
  static Uint8List messageOf(String keyId, String challenge) =>
      Uint8List.fromList(utf8.encode('$challengeLabel\n$keyId\n$challenge'));

  /// The key [credential] answers its challenge with, verified: the challenge
  /// spent, the key known and not revoked, the signature valid under the
  /// key's algorithm.
  ///
  /// Throws `login.error.device-key.invalid` for every refusal alike, so the
  /// answer does not tell which check failed; the reason goes to the log.
  static Future<TomDeviceKey> verify(
    TomKeyChallengeCredential credential,
    TomDeviceKeyDirectory directory,
  ) async {
    // Spent before anything else is looked at: an answer to an unknown, used,
    // lapsed or another key's challenge is refused without a lookup.
    if (!await TomKeyChallengeStore.resolve().spend(
      credential.challenge,
      credential.keyId,
    )) {
      throw refused(
        'the challenge is unknown, expired, used or another key\'s',
      );
    }
    final key = await directory.lookup(credential.keyId);
    if (key == null) throw refused('the key is unknown');
    if (key.revoked) throw refused('the key is revoked');
    final signature = decodeBase64Url(credential.signature);
    if (signature == null ||
        !await TomSignatures.verify(
          key.algorithm,
          key.publicKey,
          messageOf(credential.keyId, credential.challenge),
          signature,
        )) {
      throw refused(
        TomSignatures.lookup(key.algorithm) == null
            ? 'the key\'s algorithm ${key.algorithm} is not registered'
            : 'the signature does not verify',
      );
    }
    return key;
  }

  /// [text] decoded as base64url, padded or not; `null` when it is not.
  static Uint8List? decodeBase64Url(String text) {
    try {
      return base64Url.decode(base64Url.normalize(text));
    } on FormatException {
      return null;
    }
  }

  /// The one refusal of a device-key sign-in, with [why] for the log.
  static TomLoginException refused(String why) {
    tomLog.info('A device-key sign-in was refused: $why');
    return TomLoginException(
      'login.error.device-key.invalid',
      'The device key sign-in was refused: $why',
      reason: TomLoginFailure.accountProblem,
    );
  }
}

// =============================================================================
// THE AUTHENTICATION SERVICE
// =============================================================================

/// A [TomAuthenticationService] that signs in with a
/// [TomKeyChallengeCredential] and hands every other credential to
/// [delegate].
///
/// ```dart
/// TomAuthenticationServer.globalSettingUserAuthenticationService =
///     TomKeyChallengeAuthenticationService(
///       directory: myDeviceKeys,
///       delegate: myPasswordService,
///     );
/// ```
class TomKeyChallengeAuthenticationService implements TomAuthenticationService {
  /// The application's device keys.
  final TomDeviceKeyDirectory directory;

  /// The service that handles every other credential; `null` makes device
  /// keys the only way in.
  final TomAuthenticationService? delegate;

  /// Whether a verified device key also satisfies the second factor, so the
  /// login completes without a challenge. `false` by default: the 2FA policy
  /// decides, as for a password.
  final bool satisfiesSecondFactor;

  /// Creates the service.
  const TomKeyChallengeAuthenticationService({
    required this.directory,
    this.delegate,
    this.satisfiesSecondFactor = false,
  });

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    final credential = authData.key;
    if (credential is! TomKeyChallengeCredential) {
      final next = delegate;
      if (next == null) {
        throw TomLoginException(
          'login.error.device-key.credential-not-supported',
          'This deployment signs in with device keys only, and the login '
              'carried a ${credential.runtimeType}',
          reason: TomLoginFailure.providerError,
        );
      }
      return next.authenticateUser(authData);
    }
    final key = await TomKeyChallengeAuthentication.verify(
      credential,
      directory,
    );
    final principal = key.tenantedPrincipal;
    authData.username = principal.username;
    return TomAuthenticationInfo(
      principal,
      key.acd,
      secondFactorSatisfied: satisfiesSecondFactor,
    );
  }
}
