/// Self-signed X.509 certificates for RSA keys a deployment holds — what SAML
/// metadata publishes a key as.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

import 'saml_xml_signature.dart';

/// A self-signed X.509 v3 certificate (RFC 5280) for an RSA key pair, signed
/// SHA-256 with RSA.
///
/// The certificate is a function of its inputs alone — PKCS #1 v1.5
/// signatures are deterministic — so the same key, name, validity and serial
/// always give the same bytes. A key kept in a store therefore needs no
/// certificate stored beside it: every node derives the one an identity
/// provider or service provider pinned.
abstract final class TomSelfSignedCertificate {
  /// The certificate of [publicKey], signed by [privateKey], for
  /// [commonName], valid from [notBefore] to [notAfter], with [serial]
  /// (positive), as base64 DER — the form SAML metadata's
  /// `X509Certificate` holds.
  ///
  /// [dnsNames] and [ipAddresses] (IPv4, dotted), when given, become a
  /// subjectAltName extension (RFC 5280 §4.2.1.6) — what a TLS client checks
  /// the host name against; without them the certificate has no extensions.
  static String build({
    required pc.RSAPrivateKey privateKey,
    required pc.RSAPublicKey publicKey,
    required String commonName,
    required DateTime notBefore,
    required DateTime notAfter,
    required BigInt serial,
    List<String> dnsNames = const [],
    List<String> ipAddresses = const [],
  }) {
    final algorithm = _sequence([_oid(_sha256WithRsa), _null]);
    final name = _sequence([
      _set([
        _sequence([_oid(_commonName), _utf8(commonName)]),
      ]),
    ]);
    final tbs = _sequence([
      _tagged(0, _integer(BigInt.two)),
      _integer(serial),
      algorithm,
      name,
      _sequence([_time(notBefore), _time(notAfter)]),
      name,
      _sequence([
        _sequence([_oid(_rsaEncryption), _null]),
        _bitString(
          _sequence([
            _integer(publicKey.modulus!),
            _integer(publicKey.publicExponent!),
          ]),
        ),
      ]),
      if (dnsNames.isNotEmpty || ipAddresses.isNotEmpty)
        _tagged(3, _sequence([_subjectAltName(dnsNames, ipAddresses)])),
    ]);
    final signature = TomXmlSignatureVerifier.signRsa(
      TomXmlDsig.rsaSha256,
      privateKey,
      tbs,
    );
    return base64.encode(_sequence([tbs, algorithm, _bitString(signature)]));
  }

  /// [certificate] (base64 DER) as PEM.
  static String pem(String certificate) {
    final lines = [
      for (var i = 0; i < certificate.length; i += 64)
        certificate.substring(
          i,
          i + 64 > certificate.length ? certificate.length : i + 64,
        ),
    ];
    return '-----BEGIN CERTIFICATE-----\n${lines.join('\n')}\n'
        '-----END CERTIFICATE-----\n';
  }

  /// The subjectAltName extension: dNSName [2] and iPAddress [7] entries.
  static Uint8List _subjectAltName(
    List<String> dnsNames,
    List<String> ipAddresses,
  ) => _sequence([
    _oid(_subjectAltNameOid),
    _tlv(
      0x04,
      _sequence([
        for (final name in dnsNames) _tlv(0x82, ascii.encode(name)),
        for (final address in ipAddresses)
          _tlv(0x87, address.split('.').map(int.parse).toList()),
      ]),
    ),
  ]);

  static const String _subjectAltNameOid = '2.5.29.17';
  static const String _sha256WithRsa = '1.2.840.113549.1.1.11';
  static const String _rsaEncryption = '1.2.840.113549.1.1.1';
  static const String _commonName = '2.5.4.3';

  static final Uint8List _null = Uint8List.fromList(const [0x05, 0x00]);

  static Uint8List _tlv(int tag, List<int> value) {
    final length = value.length;
    final List<int> encodedLength;
    if (length < 0x80) {
      encodedLength = [length];
    } else {
      final bytes = <int>[];
      for (var n = length; n > 0; n >>= 8) {
        bytes.insert(0, n & 0xff);
      }
      encodedLength = [0x80 | bytes.length, ...bytes];
    }
    return Uint8List.fromList([tag, ...encodedLength, ...value]);
  }

  static Uint8List _sequence(List<List<int>> items) =>
      _tlv(0x30, [for (final item in items) ...item]);

  static Uint8List _set(List<List<int>> items) =>
      _tlv(0x31, [for (final item in items) ...item]);

  static Uint8List _tagged(int number, List<int> inner) =>
      _tlv(0xa0 | number, inner);

  static Uint8List _integer(BigInt value) {
    var hex = value.toRadixString(16);
    if (hex.length.isOdd) hex = '0$hex';
    final bytes = [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    // A positive integer whose first byte has its high bit set needs a
    // leading zero, or it reads as negative.
    if (bytes.isEmpty || bytes.first & 0x80 != 0) bytes.insert(0, 0);
    return _tlv(0x02, bytes);
  }

  static Uint8List _bitString(List<int> bytes) => _tlv(0x03, [0, ...bytes]);

  static Uint8List _utf8(String text) => _tlv(0x0c, utf8.encode(text));

  static Uint8List _oid(String dotted) {
    final arcs = dotted.split('.').map(int.parse).toList();
    final bytes = <int>[40 * arcs[0] + arcs[1]];
    for (final arc in arcs.skip(2)) {
      final chunk = <int>[arc & 0x7f];
      for (var n = arc >> 7; n > 0; n >>= 7) {
        chunk.insert(0, 0x80 | (n & 0x7f));
      }
      bytes.addAll(chunk);
    }
    return _tlv(0x06, bytes);
  }

  /// UTCTime through 2049, GeneralizedTime from 2050 (RFC 5280 §4.1.2.5).
  static Uint8List _time(DateTime instant) {
    final utc = instant.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final rest =
        '${two(utc.month)}${two(utc.day)}${two(utc.hour)}'
        '${two(utc.minute)}${two(utc.second)}Z';
    if (utc.year < 2050) {
      return _tlv(0x17, ascii.encode('${two(utc.year % 100)}$rest'));
    }
    return _tlv(0x18, ascii.encode('${utc.year}$rest'));
  }
}
