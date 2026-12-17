/// The server's identity key: made at the first start and the same at every
/// later one, its owner's alone; never replaced when it cannot be read;
/// wrapped by a key-encryption key; supplied; the signed answer a client
/// checks (the kernel's `TomServerIdentityTrust`) and the endpoint that
/// gives it; a value sealed to a one-time key, opened once; a rotation a
/// client follows; and the `serverIdentity` configuration.
///
/// The algorithm here is a test double ([_TestAlgorithm]: Ed25519 over the
/// context and the message, and a one-time key whose shared secret is a
/// hash). `tom_core_pqc`'s suite runs the same with the composite
/// ML-DSA-65 + Ed25519 key and the Tom Secrets Manager's vectors.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

final class _TestKey implements TomServerIdentitySigningKey {
  _TestKey(this._seed) : publicKey = TomEd25519Signature.publicKeyOf(_seed);

  final Uint8List _seed;

  @override
  final Uint8List publicKey;

  @override
  Uint8List extractSecretKey() => Uint8List.fromList(_seed);

  @override
  Future<Uint8List> sign(Uint8List message, Uint8List context) async =>
      TomEd25519Signature.sign(
        _seed,
        Uint8List.fromList([...context, ...message]),
      );

  @override
  void dispose() => _seed.fillRange(0, _seed.length, 0);
}

Uint8List _shared(List<int> publicKey, List<int> ciphertext) =>
    Uint8List.fromList(
      crypto.sha256.convert([...publicKey, ...ciphertext]).bytes,
    );

final class _TestOneTimeKey implements TomServerOneTimeKey {
  @override
  final Uint8List publicKey = tomServerIdentityNonce();

  bool disposed = false;

  @override
  Future<Uint8List> decapsulate(Uint8List ciphertext) async =>
      _shared(publicKey, ciphertext);

  @override
  void dispose() => disposed = true;
}

final class _TestCrypto implements TomServerIdentityCrypto {
  const _TestCrypto();

  @override
  Future<bool> verify({
    required Uint8List publicKey,
    required Uint8List message,
    required Uint8List signature,
    required Uint8List context,
  }) => const TomEd25519Signature().verify(
    publicKey,
    Uint8List.fromList([...context, ...message]),
    signature,
  );

  @override
  Future<({Uint8List ciphertext, Uint8List sharedSecret})> encapsulate(
    Uint8List publicKey,
  ) async {
    final ciphertext = tomServerIdentityNonce();
    return (
      ciphertext: ciphertext,
      sharedSecret: _shared(publicKey, ciphertext),
    );
  }
}

final class _TestAlgorithm implements TomServerIdentityAlgorithm {
  @override
  String get name => 'test-ed25519';

  @override
  Future<TomServerIdentitySigningKey> generate() async =>
      _TestKey(TomEd25519Signature.generateSeed());

  @override
  Future<TomServerIdentitySigningKey> fromSecretKey(Uint8List secretKey) async {
    if (secretKey.length != TomEd25519Signature.seedLength) {
      throw const FormatException('not a seed');
    }
    return _TestKey(Uint8List.fromList(secretKey));
  }

  @override
  Future<TomServerOneTimeKey> newOneTimeKey() async => _TestOneTimeKey();

  @override
  TomServerIdentityCrypto get crypto => const _TestCrypto();
}

final _algorithm = _TestAlgorithm();

void main() {
  late Directory dir;
  setUpAll(() {
    initializeReflection();
    registerFixtureAccessApi();
  });
  setUp(() {
    dir = Directory.systemTemp.createTempSync('tomsid');
    TomServerIdentityAlgorithms.installed = _algorithm;
  });
  tearDown(() {
    TomServerIdentity.current?.dispose();
    TomServerIdentity.current = null;
    TomServerIdentityAlgorithms.installed = null;
    dir.deleteSync(recursive: true);
  });

  Matcher refusedWith(String key) => throwsA(
    isA<TomServerIdentityKeyException>().having((e) => e.key, 'key', key),
  );

  test('made at the first start, its owner\'s alone, the same at every later '
      'one; a file that cannot be read is never replaced', () async {
    final file = File('${dir.path}/keys/${TomServerIdentity.defaultFileName}');
    final first = await TomServerIdentity.loadOrCreate(file);
    addTearDown(first.dispose);
    expect(file.existsSync(), isTrue);
    if (!Platform.isWindows) {
      expect(file.statSync().mode & 0x1FF, 0x180, reason: '0600');
    }
    final json = jsonDecode(file.readAsStringSync()) as Map;
    expect(json['version'], 1);
    expect(json['algorithm'], 'test-ed25519');
    expect(json['secretKey'], isA<String>());
    final again = await TomServerIdentity.loadOrCreate(file);
    addTearDown(again.dispose);
    expect(again.publicKey, first.publicKey);
    expect(again.created, first.created);
    expect(again.words, tomKeyWords(first.publicKey));
    expect(
      again.fingerprint,
      crypto.sha256.convert(first.publicKey).toString(),
    );

    file.writeAsStringSync('{"version":1,"secretKey":"AAAA"}');
    await expectLater(
      TomServerIdentity.loadOrCreate(file),
      refusedWith(TomServerIdentityKeyException.unreadableKey),
    );
    expect(file.readAsStringSync(), contains('AAAA'), reason: 'left as it is');
  });

  test('no algorithm installed: refused, naming the package', () async {
    TomServerIdentityAlgorithms.installed = null;
    await expectLater(
      TomServerIdentity.generate(),
      refusedWith(TomServerIdentityKeyException.noAlgorithmKey),
    );
  });

  test(
    'wrapped by a key-encryption key: the file holds no secret; a key in '
    'the clear moves under it; without it, or with another, refused',
    () async {
      final file = File('${dir.path}/${TomServerIdentity.defaultFileName}');
      final clear = await TomServerIdentity.loadOrCreate(file);
      final secret = (jsonDecode(file.readAsStringSync()) as Map)['secretKey'];
      clear.dispose();
      final kek = TomAesKeyEncryptionKey('kek-1', List.filled(32, 7));
      final wrapped = await TomServerIdentity.loadOrCreate(
        file,
        keyEncryptionKey: kek,
      );
      addTearDown(wrapped.dispose);
      final text = file.readAsStringSync();
      expect(text, isNot(contains('$secret')));
      final sealed = (jsonDecode(text) as Map)['secret'] as Map;
      expect(sealed['store'], 'kek');
      expect(sealed['kek'], 'kek-1');
      final read = await TomServerIdentity.loadOrCreate(
        file,
        keyEncryptionKey: kek,
      );
      addTearDown(read.dispose);
      expect(read.publicKey, wrapped.publicKey);
      await expectLater(
        TomServerIdentity.loadOrCreate(file),
        refusedWith(TomServerIdentityKeyException.wrappedKey),
      );
      await expectLater(
        TomServerIdentity.loadOrCreate(
          file,
          keyEncryptionKey: TomAesKeyEncryptionKey('kek-2', List.filled(32, 8)),
        ),
        refusedWith(TomServerIdentityKeyException.wrappedKey),
      );
      // The same id over other key material: the wrapping does not open.
      await expectLater(
        TomServerIdentity.loadOrCreate(
          file,
          keyEncryptionKey: TomAesKeyEncryptionKey('kek-1', List.filled(32, 9)),
        ),
        refusedWith(TomServerIdentityKeyException.unreadableKey),
      );
    },
  );

  test('the proof: a client\'s check holds, with the server\'s start; a '
      'value sealed to the one-time key opens once, and only here', () async {
    final identity = await TomServerIdentity.generate();
    addTearDown(identity.dispose);
    final nonce = tomServerIdentityNonce();
    final answer = await identity.present(clientNonce: nonce, oneTimeKey: true);
    expect(answer['serverStart'], identity.serverStart);
    final pins = TomMemoryServerIdentityPins();
    final proof =
        await TomServerIdentityTrust(
          pins: pins,
          crypto: _algorithm.crypto,
        ).check(
          answer,
          host: 'https://demo',
          clientNonce: nonce,
          comparedWords: identity.words,
        );
    expect(proof.publicKey, identity.publicKey);
    expect(identity.oneTimeKeysHeldNow, 1);

    final sealed = await tomSealToServer(
      proof: proof,
      crypto: _algorithm.crypto,
      plaintext: utf8.encode('demo-secret'),
    );
    expect(utf8.decode(await identity.openSealed(sealed)), 'demo-secret');
    expect(identity.oneTimeKeysHeldNow, 0);
    await expectLater(
      identity.openSealed(sealed),
      refusedWith(TomServerIdentityKeyException.sealedRefusedKey),
      reason: 'used once',
    );

    // Another server's identity holds no such one-time key.
    final other = await TomServerIdentity.generate();
    addTearDown(other.dispose);
    await expectLater(
      other.openSealed(sealed),
      refusedWith(TomServerIdentityKeyException.sealedRefusedKey),
    );
    // A tampered value: refused, and its key is gone too.
    final second = await TomServerIdentityProof.verify(
      await identity.present(clientNonce: nonce, oneTimeKey: true),
      clientNonce: nonce,
      crypto: _algorithm.crypto,
    );
    final tampered = await tomSealToServer(
      proof: second,
      crypto: _algorithm.crypto,
      plaintext: [1, 2, 3],
    );
    final bytes = base64.decode(tampered['ciphertext']! as String)..[0] ^= 1;
    await expectLater(
      identity.openSealed({...tampered, 'ciphertext': base64.encode(bytes)}),
      refusedWith(TomServerIdentityKeyException.sealedRefusedKey),
    );
    expect(identity.oneTimeKeysHeldNow, 0);
  });

  test('a one-time key expires', () async {
    final clock = TomTestClock(DateTime.utc(2026, 12, 17)).install();
    addTearDown(TomClock.reset);
    final identity = await TomServerIdentity.generate(
      oneTimeKeyLifetime: const Duration(minutes: 1),
    );
    addTearDown(identity.dispose);
    final nonce = tomServerIdentityNonce();
    final proof = await TomServerIdentityProof.verify(
      await identity.present(clientNonce: nonce, oneTimeKey: true),
      clientNonce: nonce,
      crypto: _algorithm.crypto,
    );
    final sealed = await tomSealToServer(
      proof: proof,
      crypto: _algorithm.crypto,
      plaintext: [1],
    );
    clock.advance(const Duration(minutes: 2));
    await expectLater(
      identity.openSealed(sealed),
      refusedWith(TomServerIdentityKeyException.sealedRefusedKey),
    );
  });

  test('a rotation: the old key signs the new one, the file holds the '
      'statements, and a client that pinned any earlier key follows', () async {
    final file = File('${dir.path}/${TomServerIdentity.defaultFileName}');
    var identity = await TomServerIdentity.loadOrCreate(file);
    final first = Uint8List.fromList(identity.publicKey);
    TomServerIdentity.current = identity;
    identity = await identity.rotate();
    identity = await identity.rotate();
    expect(TomServerIdentity.current, same(identity));
    expect(identity.changes, hasLength(2));
    final read = await TomServerIdentity.loadOrCreate(file);
    addTearDown(read.dispose);
    expect(read.publicKey, identity.publicKey);
    expect(read.changes, hasLength(2));

    final pins = TomMemoryServerIdentityPins();
    await pins.pin('https://demo', null, first, TomServerPinSource.trust);
    final nonce = tomServerIdentityNonce();
    await TomServerIdentityTrust(pins: pins, crypto: _algorithm.crypto).check(
      await identity.present(clientNonce: nonce),
      host: 'https://demo',
      clientNonce: nonce,
    );
    expect((await pins.all()).single.key, identity.publicKey);
    expect((await pins.all()).single.source, TomServerPinSource.rotation);
  });

  test('moved from a previous file: the previous key signs the new one, and '
      'the previous file is removed', () async {
    final previous = File(
      '${dir.path}/old/${TomServerIdentity.defaultFileName}',
    );
    final old = await TomServerIdentity.loadOrCreate(previous);
    final oldKey = Uint8List.fromList(old.publicKey);
    old.dispose();
    final moved = await TomServerIdentity.loadOrCreate(
      File('${dir.path}/new/${TomServerIdentity.defaultFileName}'),
      previous: previous,
    );
    addTearDown(moved.dispose);
    expect(previous.existsSync(), isFalse);
    expect(moved.changes.single.from, oldKey);
  });

  test('supplied: the key of a secret key; something else refused', () async {
    final seed = TomEd25519Signature.generateSeed();
    final identity = await TomServerIdentity.fromSecretKey(seed);
    addTearDown(identity.dispose);
    expect(identity.publicKey, TomEd25519Signature.publicKeyOf(seed));
    await expectLater(
      TomServerIdentity.fromSecretKey(Uint8List(3)),
      refusedWith(TomServerIdentityKeyException.unreadableKey),
    );
    // The derived keys are the key's: another label, another key.
    expect(identity.deriveKey('a'), hasLength(32));
    expect(identity.deriveKey('a'), isNot(identity.deriveKey('b')));
  });

  group('the configuration', () {
    test('a file, wrapped by an `aes` key-encryption key; or a secret key; '
        'and the Tom Secrets Manager\'s format', () async {
      final path = '${dir.path}/id.json';
      final first = await TomServerIdentity.configure({
        'file': path,
        'keyEncryptionKey': {
          'id': 'k',
          'key': base64.encode(List.filled(32, 3)),
        },
        'oneTimeKeySeconds': 30,
      });
      expect(TomServerIdentity.current, same(first));
      expect(first.oneTimeKeyLifetime, const Duration(seconds: 30));
      expect(File(path).readAsStringSync(), contains('"store":"kek"'));
      final seed = TomEd25519Signature.generateSeed();
      final supplied = await TomServerIdentity.configure({
        'secretKey': base64.encode(seed),
        'format': {
          'identityContext': 'tsm-identity-v1',
          'changeContext': 'tsm-identity-change-v1',
          'sealInfo': 'tsm-claim-v1',
        },
      });
      expect(supplied.publicKey, TomEd25519Signature.publicKeyOf(seed));
      expect(supplied.format.identityContext, 'tsm-identity-v1');
    });

    test('malformed: refused', () async {
      for (final settings in <Object?>[
        'x',
        <String, Object?>{},
        {'file': 'a', 'secretKey': 'b'},
        {'secretKey': 'not base64!'},
        {'file': '${dir.path}/x', 'oneTimeKeySeconds': 0},
        {'file': '${dir.path}/x', 'format': 'other'},
        {
          'file': '${dir.path}/x',
          'keyEncryptionKey': {'kind': 'aes'},
        },
        {
          'file': '${dir.path}/x',
          'keyEncryptionKey': {'id': 'k', 'kind': 'no-such-kind'},
        },
      ]) {
        await expectLater(
          TomServerIdentity.configure(settings),
          refusedWith(TomServerIdentityKeyException.configInvalidKey),
          reason: '$settings',
        );
      }
    });
  });

  group('the endpoint', () {
    late Router router;

    setUp(() {
      TomBean.resetBeanContext();
      TomBean.withType<TomServerIdentityServer>(TomServerIdentityServer());
      router = TomEndpointRouting().initializeRouter();
    });
    tearDown(TomBean.resetBeanContext);

    Request post(Object? body) => Request(
      'POST',
      Uri.parse('http://localhost/server-identity'),
      body: jsonEncode(body),
      headers: {'content-type': 'application/json'},
      context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
    );

    Request get() => Request(
      'GET',
      Uri.parse('http://localhost/server-identity'),
      context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
    );

    test('404 without an identity; then the words, and a proof a client '
        'accepts, to an anonymous caller', () async {
      expect((await router.call(get())).statusCode, 404);
      final identity = await TomServerIdentity.generate();
      TomServerIdentity.current = identity;
      final described = await router.call(get());
      expect(described.statusCode, 200);
      final info = jsonDecode(await described.readAsString()) as Map;
      expect(info['words'], identity.words);
      expect(info['fingerprint'], identity.fingerprint);

      final nonce = tomServerIdentityNonce();
      final response = await router.call(
        post({'nonce': base64.encode(nonce), 'oneTimeKey': true}),
      );
      expect(response.statusCode, 200);
      expect(response.headers['cache-control'], 'no-store');
      final answer = (jsonDecode(await response.readAsString()) as Map)
          .cast<String, Object?>();
      final proof = await TomServerIdentityTrust(
        pins: TomMemoryServerIdentityPins(),
        crypto: _algorithm.crypto,
        pinOnFirstUse: true,
      ).check(answer, host: 'https://demo', clientNonce: nonce);
      expect(proof.oneTimeKey, isNotNull);
      expect(proof.oneTimeKeyId, isNotNull);

      expect((await router.call(post({'nonce': 'AAAA'}))).statusCode, 400);
      expect((await router.call(post('x'))).statusCode, 400);
    });
  });
}
