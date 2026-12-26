/// The development TLS pair of this user and machine: a self-signed
/// `localhost` certificate and its key, generated on first use beside
/// tom_crypto's development keys.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:pointycastle/asn1.dart' as asn1;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../authentication/self_signed_certificate.dart';

/// The TLS pair a development server binds with when `certificateChain` /
/// `privateKey` are not configured.
///
/// Nothing is committed: the first time a development server of this user
/// needs it ([current]) a 2048-bit RSA key and a self-signed certificate for
/// `localhost` and `127.0.0.1` (valid ten years) are generated and written to
/// [fileName] in tom_crypto's development keys folder
/// (`TomDevelopmentKeys.directory`, `~/.tom/dev_keys/` by default: owner-only,
/// with a `.gitignore` ignoring everything); every later server of the user
/// reads that file. A client trusts it only by being told to — it is signed
/// by nobody.
///
/// `TomServer.start` uses it only under a development or test runtime, or in
/// development mode; anywhere else an unconfigured pair, or this one
/// configured by hand, is refused (`TomDevelopmentTlsException`).
final class TomDevelopmentTls {
  TomDevelopmentTls._(this.certificateChain, this.privateKey);

  /// The PEM certificate (self-signed, `CN=localhost`).
  final String certificateChain;

  /// The PEM private key of [certificateChain] (PKCS #1, `RSA PRIVATE KEY`).
  final String privateKey;

  /// The file of the pair in the development keys folder.
  static const String fileName = 'tls.json';

  static TomDevelopmentTls? _current;

  /// This user's development TLS pair, read from the file or generated into
  /// it on first use. Throws `TomDevelopmentKeysException` when there is
  /// nowhere to keep it or the file is not one this version reads.
  static TomDevelopmentTls get current =>
      _current ??= _parse(TomDevelopmentKeys.readOrCreate(fileName, _generate));

  /// This user's development TLS pair when it was generated already, else
  /// null — never generates.
  static TomDevelopmentTls? get existing {
    final cached = _current;
    if (cached != null) return cached;
    final dir = TomDevelopmentKeys.directory;
    if (dir == null) return null;
    final file = File('$dir${Platform.pathSeparator}$fileName');
    if (!file.existsSync()) return null;
    try {
      return _current = _parse(file.readAsStringSync());
    } on TomDevelopmentKeysException {
      return null;
    }
  }

  /// Whether [pem] is either half of this user's development pair (compared
  /// with surrounding white space ignored); false when none was generated.
  static bool isDevelopmentMaterial(String pem) {
    final pair = existing;
    if (pair == null) return false;
    final text = pem.trim();
    return text.isNotEmpty &&
        (text == pair.certificateChain.trim() ||
            text == pair.privateKey.trim());
  }

  /// Forgets the pair read in this process (a test that moved the folder).
  static void reset() => _current = null;

  static String _generate() {
    final pair = getRsaKeyPair(RsaKeyHelper.getSecureRandom());
    final private = pair.privateKey as RSAPrivateKey;
    final public = pair.publicKey as RSAPublicKey;
    final random = Random.secure();
    final serial = BigInt.parse(
      List.generate(
        16,
        (_) => random.nextInt(256),
      ).map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
      radix: 16,
    );
    final now = TomClock.current.now().toUtc();
    final certificate = TomSelfSignedCertificate.build(
      privateKey: private,
      publicKey: public,
      commonName: 'localhost',
      notBefore: now.subtract(const Duration(days: 1)),
      notAfter: now.add(const Duration(days: 3650)),
      serial: serial == BigInt.zero ? BigInt.one : serial,
      dnsNames: const ['localhost'],
      ipAddresses: const ['127.0.0.1'],
    );
    return const JsonEncoder.withIndent('  ').convert({
      'format': 1,
      'generator': 'tom_core_server TomDevelopmentTls',
      'certificateChain': TomSelfSignedCertificate.pem(certificate),
      'privateKey': _rsaPrivateKeyPem(private, public),
    });
  }

  /// [key] (with its [public] exponent) as a PKCS #1 PEM (`RSA PRIVATE KEY`,
  /// 64-character lines), the form BoringSSL reads. Encoded here rather than
  /// with `RsaKeyHelper.encodePrivateKeyToPemPKCS1`, which writes the private
  /// exponent where PKCS #1 has the public one and labels the result PKCS #8:
  /// tom_crypto reads its own output back, a TLS library refuses it.
  static String _rsaPrivateKeyPem(RSAPrivateKey key, RSAPublicKey public) {
    final p = key.p!, q = key.q!, d = key.privateExponent!;
    final der = asn1.ASN1Sequence(
      elements: [
        asn1.ASN1Integer(BigInt.zero),
        asn1.ASN1Integer(key.modulus),
        asn1.ASN1Integer(public.publicExponent),
        asn1.ASN1Integer(d),
        asn1.ASN1Integer(p),
        asn1.ASN1Integer(q),
        asn1.ASN1Integer(d % (p - BigInt.one)),
        asn1.ASN1Integer(d % (q - BigInt.one)),
        asn1.ASN1Integer(q.modInverse(p)),
      ],
    ).encode();
    final body = base64.encode(der);
    final lines = [
      for (var i = 0; i < body.length; i += 64)
        body.substring(i, min(i + 64, body.length)),
    ];
    return '-----BEGIN RSA PRIVATE KEY-----\n${lines.join('\n')}\n'
        '-----END RSA PRIVATE KEY-----\n';
  }

  static TomDevelopmentTls _parse(String content) {
    try {
      final json = jsonDecode(content) as Map<String, dynamic>;
      // throws-outside-family: parse contract — caught right below and
      // reported as the development keys' own unreadable-file exception.
      if (json['format'] != 1) throw const FormatException('format');
      return TomDevelopmentTls._(
        json['certificateChain'] as String,
        json['privateKey'] as String,
      );
    } on Object catch (e) {
      // throws-outside-family: kernel protocol — the pair lives in
      // tom_crypto's development keys store (re-exported by the kernel), and
      // an unreadable file fails as that store's files do.
      throw TomDevelopmentKeysException(
        TomDevelopmentKeysException.unreadable,
        'The development TLS file $fileName is not one this version reads. '
        'Delete it to generate a new pair.',
        rootException: e,
      );
    }
  }
}
