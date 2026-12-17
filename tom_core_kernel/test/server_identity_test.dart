/// A server's identity as its clients check it: the signed exchange, the
/// pins (trust on first use, compared words, a rotation followed, a changed
/// key refused), the pin file and a value sealed to the one-time key.
///
/// The primitives here are a test double ([_HmacCrypto]): what is checked is
/// the decision and the formats, not the algorithms. `tom_core_pqc`'s suite
/// runs the same exchange with the composite ML-DSA-65 + Ed25519 key, the
/// ML-KEM-768 + X25519 one-time key and the Tom Secrets Manager's vectors.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

/// A "signature" is HMAC-SHA-256 under the public key over the context and
/// the message: only whoever names that key produces it. A one-time key's
/// "shared secret" is the SHA-256 of the key and the ciphertext.
final class _HmacCrypto implements TomServerIdentityCrypto {
  const _HmacCrypto();

  static Uint8List sign(List<int> key, List<int> message, List<int> context) =>
      Uint8List.fromList(
        crypto.Hmac(crypto.sha256, key).convert([...context, ...message]).bytes,
      );

  static Uint8List shared(List<int> oneTimeKey, List<int> ciphertext) =>
      Uint8List.fromList(
        crypto.sha256.convert([...oneTimeKey, ...ciphertext]).bytes,
      );

  @override
  Future<bool> verify({
    required Uint8List publicKey,
    required Uint8List message,
    required Uint8List signature,
    required Uint8List context,
  }) async =>
      tomConstantTimeBytesEquals(sign(publicKey, message, context), signature);

  @override
  Future<({Uint8List ciphertext, Uint8List sharedSecret})> encapsulate(
    Uint8List publicKey,
  ) async {
    final ciphertext = tomServerIdentityNonce();
    return (
      ciphertext: ciphertext,
      sharedSecret: shared(publicKey, ciphertext),
    );
  }
}

const _crypto = _HmacCrypto();

Uint8List _key(int seed) =>
    Uint8List.fromList(List.generate(64, (i) => (seed * 31 + i) % 256));

/// What a server of key [key] answers [clientNonce] with.
Map<String, Object?> _answer(
  Uint8List key,
  List<int> clientNonce, {
  Uint8List? oneTimeKey,
  List<TomServerIdentityChange> changes = const [],
  TomServerIdentityFormat format = TomServerIdentityFormat.tom,
  int start = 1700000000000,
}) {
  final serverNonce = List.generate(32, (i) => 100 + i);
  final message = tomServerIdentityMessage(
    clientNonce: clientNonce,
    serverNonce: serverNonce,
    serverStart: start,
    oneTimeKey: oneTimeKey ?? const [],
  );
  return {
    'publicKey': base64.encode(key),
    'serverNonce': base64.encode(serverNonce),
    'serverStart': start,
    'oneTimeKey': ?(oneTimeKey == null ? null : base64.encode(oneTimeKey)),
    'oneTimeKeyId': ?(oneTimeKey == null ? null : 'otk-1'),
    'signature': base64.encode(
      _HmacCrypto.sign(key, message, format.identityContextBytes),
    ),
    if (changes.isNotEmpty) 'changes': [for (final c in changes) c.toJson()],
  };
}

TomServerIdentityChange _change(
  Uint8List from,
  Uint8List to, {
  Uint8List? signedBy,
}) => TomServerIdentityChange(
  from: from,
  to: to,
  signature: _HmacCrypto.sign(
    signedBy ?? from,
    to,
    TomServerIdentityFormat.tom.changeContextBytes,
  ),
);

void main() {
  final nonce = List.generate(32, (i) => i);

  group('the message', () {
    test('the client\'s nonce, the server\'s, the start (8 bytes, big-endian) '
        'and the one-time key', () {
      final m = tomServerIdentityMessage(
        clientNonce: nonce,
        serverNonce: List.filled(32, 7),
        serverStart: 0x0102030405060708,
        oneTimeKey: [9, 9],
      );
      expect(m, hasLength(32 + 32 + 8 + 2));
      expect(m.sublist(64, 72), [1, 2, 3, 4, 5, 6, 7, 8]);
      expect(m.sublist(72), [9, 9]);
      expect(
        () => tomServerIdentityMessage(
          clientNonce: [1],
          serverNonce: List.filled(32, 7),
          serverStart: 0,
        ),
        throwsArgumentError,
      );
    });

    test('the fingerprint and its eight words', () {
      final key = _key(1);
      expect(
        tomServerIdentityFingerprint(key),
        crypto.sha256.convert(key).toString(),
      );
      expect(tomServerIdentityWords(key), tomKeyWords(key));
      expect(tomServerIdentityWords(key).split('-'), hasLength(8));
    });
  });

  group('the proof', () {
    test('verifies under the key; not for another nonce, start, one-time key, '
        'key or format', () async {
      final key = _key(1);
      final otk = _key(9);
      final answer = _answer(key, nonce, oneTimeKey: otk);
      final proof = await TomServerIdentityProof.verify(
        answer,
        clientNonce: nonce,
        crypto: _crypto,
      );
      expect(proof.publicKey, key);
      expect(proof.oneTimeKey, otk);
      expect(proof.oneTimeKeyId, 'otk-1');
      expect(proof.serverStart, 1700000000000);
      expect(proof.words, tomKeyWords(key));

      Future<void> refused(Map<String, Object?> a, {List<int>? client}) =>
          expectLater(
            TomServerIdentityProof.verify(
              a,
              clientNonce: client ?? nonce,
              crypto: _crypto,
            ),
            throwsA(
              isA<TomServerIdentityException>().having(
                (e) => e.key,
                'key',
                TomServerIdentityException.proofInvalidKey,
              ),
            ),
          );
      await refused(answer, client: [...nonce]..[0] ^= 1);
      await refused({...answer, 'serverStart': 1700000000001});
      await refused({...answer, 'oneTimeKey': base64.encode(_key(10))});
      await refused({...answer, 'publicKey': base64.encode(_key(2))});
      await refused({'publicKey': 'not base64!'});
      // Signed under another format's context.
      await expectLater(
        TomServerIdentityProof.verify(
          answer,
          clientNonce: nonce,
          crypto: _crypto,
          format: const TomServerIdentityFormat(
            identityContext: 'tsm-identity-v1',
            changeContext: 'tsm-identity-change-v1',
            sealInfo: 'tsm-claim-v1',
          ),
        ),
        throwsA(isA<TomServerIdentityException>()),
      );
    });

    test('the server\'s nonce and start given from elsewhere', () async {
      final key = _key(1);
      final answer = _answer(key, nonce)
        ..remove('serverNonce')
        ..remove('serverStart');
      final proof = await TomServerIdentityProof.verify(
        answer,
        clientNonce: nonce,
        crypto: _crypto,
        serverNonce: List.generate(32, (i) => 100 + i),
        serverStart: 1700000000000,
      );
      expect(proof.oneTimeKey, isNull);
    });
  });

  group('the trust', () {
    test('unpinned: refused with its words; pinned once the words compared '
        'name it, or on first use; wrong words refused', () async {
      final key = _key(1);
      final pins = TomMemoryServerIdentityPins();
      final trust = TomServerIdentityTrust(pins: pins, crypto: _crypto);
      final answer = _answer(key, nonce);
      await expectLater(
        trust.check(answer, host: 'https://demo', clientNonce: nonce),
        throwsA(
          isA<TomServerIdentityException>()
              .having(
                (e) => e.key,
                'key',
                TomServerIdentityException.unpinnedKey,
              )
              .having((e) => e.proof?.words, 'words', tomKeyWords(key)),
        ),
      );
      expect(await pins.all(), isEmpty);
      await expectLater(
        trust.check(
          answer,
          host: 'https://demo',
          clientNonce: nonce,
          comparedWords: tomKeyWords(_key(2)),
        ),
        throwsA(
          isA<TomServerIdentityException>().having(
            (e) => e.key,
            'key',
            TomServerIdentityException.wordsMismatchKey,
          ),
        ),
      );
      await trust.check(
        answer,
        host: 'https://demo',
        clientNonce: nonce,
        comparedWords: tomKeyWords(key).toUpperCase().replaceAll('-', ' '),
      );
      final pinned = await pins.all();
      expect(pinned.single.key, key);
      expect(pinned.single.source, TomServerPinSource.trust);
      // Pinned: accepted with nothing compared.
      await trust.check(answer, host: 'https://demo', clientNonce: nonce);

      final tofu = TomMemoryServerIdentityPins();
      await TomServerIdentityTrust(
        pins: tofu,
        crypto: _crypto,
        pinOnFirstUse: true,
      ).check(answer, host: 'https://demo', clientNonce: nonce);
      expect((await tofu.all()).single.source, TomServerPinSource.firstUse);
    });

    test('a rotation the pinned key signed is followed and pinned; another key '
        'is refused, and so is a forged statement', () async {
      final first = _key(1);
      final second = _key(2);
      final third = _key(3);
      final stranger = _key(4);
      final pins = TomMemoryServerIdentityPins();
      await pins.pin('https://demo', null, first, TomServerPinSource.trust);
      final trust = TomServerIdentityTrust(pins: pins, crypto: _crypto);
      final changes = [_change(first, second), _change(second, third)];
      await trust.check(
        _answer(third, nonce, changes: changes),
        host: 'https://demo',
        clientNonce: nonce,
      );
      final pinned = (await pins.all()).single;
      expect(pinned.key, third);
      expect(pinned.source, TomServerPinSource.rotation);

      await expectLater(
        trust.check(
          _answer(stranger, nonce),
          host: 'https://demo',
          clientNonce: nonce,
        ),
        throwsA(
          isA<TomServerIdentityException>().having(
            (e) => e.key,
            'key',
            TomServerIdentityException.keyChangedKey,
          ),
        ),
      );
      final forged = [_change(third, stranger, signedBy: stranger)];
      expect(
        await tomJudgeServerIdentity(
          pinned: await pins.all(),
          presented: stranger,
          changes: forged,
          crypto: _crypto,
        ),
        TomServerPinVerdict.changed,
      );
      expect((await pins.all()).single.key, third, reason: 'left as it is');
    });

    test('a pin of the runtime wins over the host\'s; the host\'s holds '
        'wherever it answers', () async {
      final pins = TomMemoryServerIdentityPins();
      await pins.pin('m1', null, _key(1), TomServerPinSource.pairing);
      await pins.pin('m1', '/run/a', _key(2), TomServerPinSource.start);
      expect(
        (await tomServerIdentityPinsFor(pins, 'm1', '/run/a')).single.key,
        _key(2),
      );
      expect(
        (await tomServerIdentityPinsFor(pins, 'm1', '/run/b')).single.key,
        _key(1),
      );
      expect(await tomServerIdentityPinsFor(pins, 'm2', null), isEmpty);
      expect(await pins.remove('m1', null), 2);
    });
  });

  group('the pin file', () {
    test('written the user\'s alone, read back, replaced per host and runtime; '
        'an unreadable file is refused', () async {
      final dir = Directory.systemTemp.createTempSync('tompins');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/config/servers');
      final pins = TomServerIdentityPinFile(file);
      expect(await pins.all(), isEmpty);
      await pins.pin('https://a', null, _key(1), TomServerPinSource.trust);
      await pins.pin('https://a', null, _key(2), TomServerPinSource.rotation);
      await pins.pin('m1', '/run/x', _key(3), TomServerPinSource.firstUse);
      final read = await TomServerIdentityPinFile(file).all();
      expect(read, hasLength(2));
      expect(read.first.key, _key(2));
      expect(read.last.source, TomServerPinSource.firstUse);
      final json = jsonDecode(file.readAsStringSync()) as Map;
      expect(json['version'], 1);
      expect((json['services'] as List).first['source'], 'rotation');
      if (!Platform.isWindows) {
        expect(file.statSync().mode & 0x1FF, 0x180, reason: '0600');
      }
      expect(await pins.remove('m1', '/run/x'), 1);
      file.writeAsStringSync('not json');
      await expectLater(pins.all(), throwsA(isA<FileSystemException>()));
    });
  });

  group('the sealing', () {
    test('opens with the shared secret and the transcript it was made for; '
        'not with another', () async {
      final otk = _key(9);
      final answer = _answer(_key(1), nonce, oneTimeKey: otk);
      final proof = await TomServerIdentityProof.verify(
        answer,
        clientNonce: nonce,
        crypto: _crypto,
      );
      final sealed = await tomSealToServer(
        proof: proof,
        crypto: _crypto,
        plaintext: utf8.encode('demo-secret'),
      );
      expect(sealed['oneTimeKeyId'], 'otk-1');
      expect(jsonEncode(sealed), isNot(contains('demo-secret')));
      final shared = _HmacCrypto.shared(
        otk,
        base64.decode(sealed['kem']! as String),
      );
      expect(
        utf8.decode(
          tomServerIdentityOpen(
            sharedSecret: shared,
            transcript: proof.transcript,
            sealed: sealed,
          ),
        ),
        'demo-secret',
      );
      expect(
        () => tomServerIdentityOpen(
          sharedSecret: shared,
          transcript: [...proof.transcript]..[0] ^= 1,
          sealed: sealed,
        ),
        throwsFormatException,
      );
      expect(
        () => tomServerIdentityOpen(
          sharedSecret: shared,
          transcript: proof.transcript,
          sealed: sealed,
          info: 'tsm-claim-v1',
        ),
        throwsFormatException,
      );
      final noOneTimeKey = await TomServerIdentityProof.verify(
        _answer(_key(1), nonce),
        clientNonce: nonce,
        crypto: _crypto,
      );
      await expectLater(
        tomSealToServer(proof: noOneTimeKey, crypto: _crypto, plaintext: [1]),
        throwsStateError,
      );
    });
  });
}
