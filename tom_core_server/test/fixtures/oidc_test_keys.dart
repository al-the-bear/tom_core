/// The signing side of a stub OpenID Connect provider: `id_token`s signed the
/// way a provider signs them, and the JSON Web Key Set it publishes.
///
/// The RSA keys are the suite's generated pairs in `test/fixtures/jwt/`
/// (`rsa_a` the provider's, `rsa_b` a key nobody published); the EC key is
/// generated once per run.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_server/tom_core_server.dart';

/// The `kid` of the provider's published RSA key.
const String oidcRsaKeyId = 'rsa-a';

/// The `kid` of the provider's published EC key.
const String oidcEcKeyId = 'ec-1';

/// The provider's RSA signing key.
final pc.RSAPrivateKey oidcRsaKey = RsaKeyHelper.parsePrivateKeyFromPem(
  File('test/fixtures/jwt/rsa_a_private.pem').readAsStringSync(),
);

/// An RSA key the provider never published.
final pc.RSAPrivateKey oidcForeignRsaKey = RsaKeyHelper.parsePrivateKeyFromPem(
  File('test/fixtures/jwt/rsa_b_private.pem').readAsStringSync(),
);

final pc.RSAPublicKey _rsaPublic = RsaKeyHelper.parsePublicKeyFromPem(
  File('test/fixtures/jwt/rsa_a_public.pem').readAsStringSync(),
);

/// The provider's P-256 key pair.
final pc.AsymmetricKeyPair<pc.ECPublicKey, pc.ECPrivateKey> oidcEcKeyPair = () {
  final random = pc.FortunaRandom()
    ..seed(
      pc.KeyParameter(
        Uint8List.fromList(
          List.generate(32, (_) => Random.secure().nextInt(256)),
        ),
      ),
    );
  final generator = pc.ECKeyGenerator()
    ..init(
      pc.ParametersWithRandom(
        pc.ECKeyGeneratorParameters(pc.ECDomainParameters('prime256v1')),
        random,
      ),
    );
  final pair = generator.generateKeyPair();
  return pc.AsymmetricKeyPair(pair.publicKey, pair.privateKey);
}();

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _segment(Map<String, Object?> value) =>
    _b64(utf8.encode(jsonEncode(value)));

List<int> _unsigned(BigInt value, [int? length]) {
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final bytes = [
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  if (length == null || bytes.length >= length) return bytes;
  return [...List.filled(length - bytes.length, 0), ...bytes];
}

/// The JSON Web Key Set the provider publishes: its RSA and its EC key.
Map<String, Object?> oidcJwks() {
  final ec = oidcEcKeyPair.publicKey.Q!;
  return {
    'keys': [
      {
        'kty': 'RSA',
        'kid': oidcRsaKeyId,
        'use': 'sig',
        'alg': 'RS256',
        'n': _b64(_unsigned(_rsaPublic.modulus!)),
        'e': _b64(_unsigned(_rsaPublic.exponent!)),
      },
      {
        'kty': 'EC',
        'kid': oidcEcKeyId,
        'use': 'sig',
        'crv': 'P-256',
        'x': _b64(_unsigned(ec.x!.toBigInteger()!, 32)),
        'y': _b64(_unsigned(ec.y!.toBigInteger()!, 32)),
      },
    ],
  };
}

/// [claims] as an `id_token` signed RS256 with [key] (the provider's unless
/// given) under [keyId]; [header] entries replace the header's.
String oidcIdToken(
  Map<String, Object?> claims, {
  pc.RSAPrivateKey? key,
  String? keyId = oidcRsaKeyId,
  Map<String, Object?> header = const {},
}) {
  final signingInput =
      '${_segment({'alg': 'RS256', 'typ': 'JWT', 'kid': ?keyId, ...header})}'
      '.${_segment(claims)}';
  final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
    ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(key ?? oidcRsaKey));
  final signature = signer.generateSignature(
    Uint8List.fromList(ascii.encode(signingInput)),
  );
  return '$signingInput.${_b64(signature.bytes)}';
}

/// [claims] as an `id_token` signed ES256 with the provider's EC key.
String oidcEcIdToken(Map<String, Object?> claims) {
  final signingInput =
      '${_segment({'alg': 'ES256', 'typ': 'JWT', 'kid': oidcEcKeyId})}'
      '.${_segment(claims)}';
  final random = pc.FortunaRandom()
    ..seed(
      pc.KeyParameter(
        Uint8List.fromList(
          List.generate(32, (_) => Random.secure().nextInt(256)),
        ),
      ),
    );
  final signer = pc.Signer('SHA-256/ECDSA')
    ..init(
      true,
      pc.ParametersWithRandom(
        pc.PrivateKeyParameter<pc.ECPrivateKey>(oidcEcKeyPair.privateKey),
        random,
      ),
    );
  final signature =
      signer.generateSignature(Uint8List.fromList(ascii.encode(signingInput)))
          as pc.ECSignature;
  return '$signingInput.${_b64([..._unsigned(signature.r, 32), ..._unsigned(signature.s, 32)])}';
}

/// [claims] as a token with the header [header] and the literal [signature]
/// segment — `alg: none`, an HMAC, a signature no key produced.
String oidcForgedToken(
  Map<String, Object?> claims, {
  required Map<String, Object?> header,
  String signature = '',
}) => '${_segment(header)}.${_segment(claims)}.$signature';
