// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// AWS workload identity, both sides of the two proofs AWS offers:
///
/// - **A signed `sts:GetCallerIdentity` request** ([TomAwsIdentityProof],
///   [TomAwsCallerIdentityVerifier]): the caller signs the request with its
///   own credentials — any IAM principal: a role of an instance, a task, a
///   Lambda function, an EKS pod — and sends it unsent; the verifier checks
///   it is that request, for this server, fresh and not seen before, and
///   forwards it to STS, which answers whose signature it is. The secret
///   never leaves the caller; a header naming the server is signed in, so a
///   request made for one server is refused by every other.
/// - **The EC2 instance identity document** ([TomAwsInstanceIdentityVerifier]):
///   the instance's metadata service hands out a document (account, region,
///   instance id) with AWS's PKCS#7 signature (`/dynamic/instance-identity/rsa2048`,
///   RSA-2048 over SHA-256), verified against AWS's published certificate
///   for the region, without calling AWS. The document is the same every time
///   it is fetched and is not bound to a server or a moment: whoever has seen
///   it can present it, so it suits deployments that trust their network
///   path; the signed request is the stronger proof.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'aws_v4_signer.dart';
import 'workload_identity.dart';

// =============================================================================
// THE SIGNED GetCallerIdentity REQUEST
// =============================================================================

/// The caller's side: a signed, unsent `sts:GetCallerIdentity` request as a
/// proof text.
///
/// The proof is base64url (no padding) of the JSON
/// `{"method", "url", "headers", "body"}` of the request.
abstract final class TomAwsIdentityProof {
  /// The header naming the server the proof is meant for; signed in.
  static const String serverIdHeader = 'x-tom-server-id';

  /// The header carrying a fresh random nonce (16 bytes, base64url); signed
  /// in. Signature Version 4 dates have one-second resolution, so without it
  /// two proofs signed in the same second with the same credentials would be
  /// the same request, and a verifier's replay guard would refuse the second.
  /// STS ignores a signed `x-` header it does not know; a verifier of a proof
  /// without the nonce still accepts it.
  static const String nonceHeader = 'x-tom-nonce';

  static final Random _random = Random.secure();

  /// The request's body.
  static const String body = 'Action=GetCallerIdentity&Version=2011-06-15';

  /// The request's content type.
  static const String contentType =
      'application/x-www-form-urlencoded; charset=utf-8';

  /// The STS endpoint of [region]: the global one for `us-east-1`, else the
  /// regional one.
  static Uri endpointOf(String region) => Uri.parse(
    region == 'us-east-1'
        ? 'https://sts.amazonaws.com/'
        : 'https://sts.$region.amazonaws.com/',
  );

  /// A proof for the server [serverId], signed with [credentials] for STS in
  /// [region] (at [endpoint], default [endpointOf] the region), at [now]
  /// (default the current time). Every proof carries a fresh [nonceHeader],
  /// so two made in the same second differ.
  static String create({
    required TomAwsCredentials credentials,
    required String serverId,
    String region = 'us-east-1',
    Uri? endpoint,
    DateTime? now,
  }) {
    final url = endpoint ?? endpointOf(region);
    final headers =
        TomAwsV4Signer(
          credentials: credentials,
          region: region,
          service: 'sts',
        ).signedHeaders(
          method: 'POST',
          uri: url,
          headers: {
            'content-type': contentType,
            serverIdHeader: serverId,
            nonceHeader: _nonce(),
          },
          payloadHash: TomAwsV4Signer.hashPayload(utf8.encode(body)),
          now: now ?? tomNow(),
        );
    final json = jsonEncode({
      'method': 'POST',
      'url': url.toString(),
      'headers': headers,
      'body': body,
    });
    return base64Url.encode(utf8.encode(json)).replaceAll('=', '');
  }

  /// 16 random bytes, base64url without padding.
  static String _nonce() => base64Url
      .encode(List<int>.generate(16, (_) => _random.nextInt(256)))
      .replaceAll('=', '');
}

/// Verifies signed `sts:GetCallerIdentity` requests ([TomAwsIdentityProof]).
///
/// Checked before anything is sent: the request is a `POST` of exactly
/// [TomAwsIdentityProof.body] to one of [endpoints]; its `Authorization` is
/// Signature Version 4 for service `sts` in one of [regions] and signs
/// `host`, `x-amz-date` and [TomAwsIdentityProof.serverIdHeader]; the server
/// id is [serverId]; `x-amz-date` lies within [window] of now; the signature
/// was not seen before ([replayGuard]). Then STS decides: the request is
/// sent to the endpoint, and its answer names the caller.
///
/// The [TomWorkloadIdentity] it answers:
///
/// - `account` — the AWS account id;
/// - `principal` — the caller's ARN as STS names it (an assumed role's
///   `arn:aws:sts::<account>:assumed-role/<role>/<session>`);
/// - attributes `arn`, `userId` and, for an assumed role, `roleArn`
///   (`arn:aws:iam::<account>:role/<role>`, without the role's path),
///   `roleName`, `sessionName`;
/// - `singleUse` true, `expiresAt` the end of the request's window.
class TomAwsCallerIdentityVerifier extends TomWorkloadIdentityVerifier {
  /// A verifier for the server [serverId]. [regions] are the STS regions
  /// accepted (default `us-east-1`, the global endpoint); [endpoints]
  /// default to theirs. [accounts], when not empty, are the only accepted
  /// accounts (reason `account`).
  TomAwsCallerIdentityVerifier({
    required this.serverId,
    Set<String> regions = const {'us-east-1'},
    Set<Uri>? endpoints,
    this.accounts = const {},
    this.window = const Duration(minutes: 5),
    TomWorkloadReplayGuard? replayGuard,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : regions = Set.unmodifiable(regions),
       endpoints = Set.unmodifiable(
         endpoints ??
             {for (final r in regions) TomAwsIdentityProof.endpointOf(r)},
       ),
       _clock = clock ?? tomNow,
       replayGuard = replayGuard ?? TomMemoryWorkloadReplayGuard(clock: clock),
       _http = httpClient ?? TomResilientClient();

  /// The server id a proof must name.
  final String serverId;

  /// The accepted STS regions.
  final Set<String> regions;

  /// The accepted STS endpoints: the only places a request is sent to.
  final Set<Uri> endpoints;

  /// The accepted accounts; empty accepts any.
  final Set<String> accounts;

  /// How far `x-amz-date` may lie from now, either way.
  final Duration window;

  /// The signatures already accepted.
  final TomWorkloadReplayGuard replayGuard;

  final DateTime Function() _clock;
  final http.Client _http;

  @override
  String get platform => TomWorkloadPlatform.aws;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    final request = _decode(proof);
    final endpoint = endpoints.firstWhere(
      (e) => e.toString() == request.url,
      orElse: () => throw _refused(
        'endpoint',
        'The request goes to ${request.url}, no accepted STS endpoint.',
      ),
    );
    if (request.method != 'POST' || request.body != TomAwsIdentityProof.body) {
      throw _refused('request', 'The request is no GetCallerIdentity call.');
    }
    final headers = request.headers;
    final authorization = _Authorization.parse(headers['authorization']);
    if (authorization == null ||
        authorization.service != 'sts' ||
        !regions.contains(authorization.region)) {
      throw _refused(
        'signature',
        'The request is not signed for STS in an accepted region.',
      );
    }
    for (final name in const ['host', 'x-amz-date']) {
      if (!authorization.signedHeaders.contains(name)) {
        throw _refused('signature', 'The request does not sign $name.');
      }
    }
    if (headers['host'] != _hostOf(endpoint)) {
      throw _refused('endpoint', 'The signed host is not the endpoint\'s.');
    }
    if (!authorization.signedHeaders.contains(
          TomAwsIdentityProof.serverIdHeader,
        ) ||
        headers[TomAwsIdentityProof.serverIdHeader] != serverId) {
      throw _refused(
        'server_id',
        'The request is meant for '
            '${headers[TomAwsIdentityProof.serverIdHeader]}, not for us.',
      );
    }
    final signedAt = _parseAmzDate(headers['x-amz-date']);
    if (signedAt == null) {
      throw _refused('signature', 'The request carries no valid x-amz-date.');
    }
    final now = _clock();
    if (now.difference(signedAt).abs() > window) {
      throw _refused(
        'expired',
        'The request was signed at $signedAt, outside the window of $window.',
      );
    }
    final notAfter = signedAt.add(window);
    if (!await replayGuard.claim(
      'aws:${authorization.signature}',
      notAfter.add(window),
    )) {
      throw _refused('replayed', 'The request was presented before.');
    }
    final answer = await _send(endpoint, headers);
    final arn = _xml(answer, 'Arn');
    final account = _xml(answer, 'Account');
    final userId = _xml(answer, 'UserId');
    if (arn == null || account == null || userId == null) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'STS answered no caller identity.',
      );
    }
    if (accounts.isNotEmpty && !accounts.contains(account)) {
      throw _refused('account', 'The account $account is not accepted.');
    }
    return TomWorkloadIdentity(
      platform: platform,
      account: account,
      principal: arn,
      expiresAt: notAfter,
      singleUse: true,
      attributes: {'arn': arn, 'userId': userId, ...assumedRoleOf(arn)},
    );
  }

  /// `roleArn`, `roleName` and `sessionName` of an assumed role's [arn]
  /// (`arn:<partition>:sts::<account>:assumed-role/<role>/<session>`); empty
  /// for any other ARN.
  static Map<String, String> assumedRoleOf(String arn) {
    final parts = arn.split(':');
    if (parts.length != 6 || parts[2] != 'sts') return const {};
    final resource = parts[5].split('/');
    if (resource.length != 3 || resource[0] != 'assumed-role') return const {};
    return {
      'roleArn': 'arn:${parts[1]}:iam::${parts[4]}:role/${resource[1]}',
      'roleName': resource[1],
      'sessionName': resource[2],
    };
  }

  Future<String> _send(Uri endpoint, Map<String, String> headers) async {
    final http.Response response;
    try {
      response = await _http
          .post(
            endpoint,
            headers: {
              for (final e in headers.entries)
                if (e.key != 'host' && e.key != 'content-length')
                  e.key: e.value,
            },
            body: TomAwsIdentityProof.body,
          )
          .timeout(const Duration(seconds: 10));
    } on Object catch (e) {
      throw TomWorkloadIdentityException.unavailable(
        platform,
        'STS at $endpoint cannot be reached.',
        rootException: e,
      );
    }
    if (response.statusCode == 200) return response.body;
    if (response.statusCode == 400 || response.statusCode == 403) {
      throw TomWorkloadIdentityException(
        'cloud_credentials.workload_identity.refused',
        'STS refused the request: ${_xml(response.body, 'Code') ?? ''} '
                '${_xml(response.body, 'Message') ?? ''}'
            .trim(),
        isTransient: false,
        statusCode: response.statusCode,
        parameters: {'platform': platform, 'reason': 'sts_refused'},
      );
    }
    throw TomWorkloadIdentityException.unavailable(
      platform,
      'STS answered ${response.statusCode}.',
      statusCode: response.statusCode,
    );
  }

  _ProofRequest _decode(String proof) {
    try {
      final json = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(proof.trim()))),
      );
      if (json is Map && json['headers'] is Map) {
        return _ProofRequest(
          method: '${json['method']}',
          url: '${json['url']}',
          body: '${json['body']}',
          headers: {
            for (final e in (json['headers'] as Map).entries)
              '${e.key}'.toLowerCase(): '${e.value}',
          },
        );
      }
    } on Object catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The proof is no signed request.',
        rootException: e,
      );
    }
    throw TomWorkloadIdentityException.malformed(
      platform,
      'The proof is no signed request.',
    );
  }

  static String _hostOf(Uri uri) {
    final defaultPort =
        (uri.scheme == 'https' && uri.port == 443) ||
        (uri.scheme == 'http' && uri.port == 80);
    return uri.hasPort && !defaultPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  static DateTime? _parseAmzDate(String? text) {
    final m = RegExp(
      r'^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$',
    ).firstMatch(text ?? '');
    if (m == null) return null;
    int g(int i) => int.parse(m.group(i)!);
    return DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6));
  }

  static String? _xml(String body, String element) =>
      RegExp('<$element>([^<]*)</$element>').firstMatch(body)?.group(1)?.trim();

  TomWorkloadIdentityException _refused(String reason, String message) =>
      TomWorkloadIdentityException.refused(platform, reason, message);
}

class _ProofRequest {
  _ProofRequest({
    required this.method,
    required this.url,
    required this.body,
    required this.headers,
  });

  final String method;
  final String url;
  final String body;
  final Map<String, String> headers;
}

class _Authorization {
  _Authorization(this.region, this.service, this.signedHeaders, this.signature);

  final String region;
  final String service;
  final Set<String> signedHeaders;
  final String signature;

  static _Authorization? parse(String? header) {
    if (header == null || !header.startsWith('${TomAwsV4Signer.algorithm} ')) {
      return null;
    }
    final fields = <String, String>{};
    for (final part
        in header.substring(TomAwsV4Signer.algorithm.length).split(',')) {
      final eq = part.indexOf('=');
      if (eq > 0) {
        fields[part.substring(0, eq).trim()] = part.substring(eq + 1).trim();
      }
    }
    final scope = (fields['Credential'] ?? '').split('/');
    final signedHeaders = fields['SignedHeaders'];
    final signature = fields['Signature'];
    if (scope.length != 5 ||
        scope[4] != 'aws4_request' ||
        signedHeaders == null ||
        signature == null ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(signature)) {
      return null;
    }
    return _Authorization(
      scope[2],
      scope[3],
      signedHeaders.split(';').toSet(),
      signature,
    );
  }
}

// =============================================================================
// THE EC2 INSTANCE IDENTITY DOCUMENT
// =============================================================================

/// Verifies EC2 instance identity documents by their RSA-2048 PKCS#7
/// signature (`/latest/dynamic/instance-identity/rsa2048`, which embeds the
/// document), against AWS's public certificates for the regions served.
///
/// The [TomWorkloadIdentity] it answers:
///
/// - `account` — the `accountId`;
/// - `principal` — the instance's ARN,
///   `arn:aws:ec2:<region>:<account>:instance/<instanceId>`;
/// - attributes `instanceId`, `region`, `availabilityZone`, `imageId`,
///   `instanceType`, `privateIp`, `pendingTime`;
/// - `expiresAt` now plus [validity]: the document itself never expires.
class TomAwsInstanceIdentityVerifier extends TomWorkloadIdentityVerifier {
  /// A verifier against [certificates] (PEM: AWS's `CERTIFICATE`s for the
  /// RSA-2048 signature of each region served, or `PUBLIC KEY`s). [accounts]
  /// and [regions], when not empty, are the only ones accepted (reasons
  /// `account`, `region`); [maxInstanceAge], when set, refuses an instance
  /// launched longer ago (`pendingTime`; reason `too_old`), which narrows
  /// the time a seen document can be replayed.
  TomAwsInstanceIdentityVerifier({
    required List<String> certificates,
    this.accounts = const {},
    this.regions = const {},
    this.maxInstanceAge,
    this.validity = const Duration(minutes: 5),
    DateTime Function()? clock,
  }) : _keys = [for (final pem in certificates) ..._rsaKeysOfPem(pem)],
       _clock = clock ?? tomNow {
    if (_keys.isEmpty) {
      throw ArgumentError.value(
        certificates,
        'certificates',
        'holds no RSA certificate or public key',
      );
    }
  }

  /// The accepted accounts; empty accepts any.
  final Set<String> accounts;

  /// The accepted regions; empty accepts any.
  final Set<String> regions;

  /// The oldest instance accepted, or `null`.
  final Duration? maxInstanceAge;

  /// How long a verification counts.
  final Duration validity;

  final List<pc.RSAPublicKey> _keys;
  final DateTime Function() _clock;

  @override
  String get platform => TomWorkloadPlatform.aws;

  @override
  Future<TomWorkloadIdentity> verify(String proof) async {
    final Uint8List der;
    try {
      der = _pemBody(proof);
    } on FormatException catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The proof is no base64 PKCS#7 signature.',
        rootException: e,
      );
    }
    final Uint8List content;
    try {
      content = _verifySignedData(der, _keys);
    } on _SignatureRefused catch (e) {
      throw TomWorkloadIdentityException.refused(
        platform,
        'signature',
        'The instance identity signature does not verify: ${e.why}.',
      );
    } on Object catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The proof is no PKCS#7 signed document.',
        rootException: e,
      );
    }
    final Map<String, Object?> document;
    try {
      document = (jsonDecode(utf8.decode(content)) as Map)
          .cast<String, Object?>();
    } on Object catch (e) {
      throw TomWorkloadIdentityException.malformed(
        platform,
        'The signed content is no instance identity document.',
        rootException: e,
      );
    }
    String field(String name) => document[name] is String
        ? document[name] as String
        : throw TomWorkloadIdentityException.malformed(
            platform,
            'The instance identity document has no $name.',
          );
    final account = field('accountId');
    final region = field('region');
    final instanceId = field('instanceId');
    if (accounts.isNotEmpty && !accounts.contains(account)) {
      throw _refused('account', 'The account $account is not accepted.');
    }
    if (regions.isNotEmpty && !regions.contains(region)) {
      throw _refused('region', 'The region $region is not accepted.');
    }
    final now = _clock();
    final pending = document['pendingTime'] is String
        ? DateTime.tryParse(document['pendingTime'] as String)
        : null;
    final maxAge = maxInstanceAge;
    if (maxAge != null &&
        (pending == null || now.difference(pending) > maxAge)) {
      throw _refused('too_old', 'The instance was launched before $maxAge.');
    }
    return TomWorkloadIdentity(
      platform: platform,
      account: account,
      principal: 'arn:aws:ec2:$region:$account:instance/$instanceId',
      expiresAt: now.add(validity),
      attributes: {
        'instanceId': instanceId,
        'region': region,
        for (final name in const [
          'availabilityZone',
          'imageId',
          'instanceType',
          'privateIp',
          'pendingTime',
        ])
          if (document[name] is String) name: document[name] as String,
      },
    );
  }

  TomWorkloadIdentityException _refused(String reason, String message) =>
      TomWorkloadIdentityException.refused(platform, reason, message);
}

// -----------------------------------------------------------------------------
// DER, certificates and CMS SignedData — just what the signature needs.
// -----------------------------------------------------------------------------

class _SignatureRefused implements Exception {
  _SignatureRefused(this.why);
  final String why;
}

/// One DER (or BER: indefinite lengths, constructed strings) element.
class _Der {
  _Der(
    this.bytes,
    this.tag,
    this.start,
    this.contentStart,
    this.contentEnd,
    this.end,
  );

  final Uint8List bytes;
  final int tag;
  final int start;
  final int contentStart;
  final int contentEnd;
  final int end;

  bool get constructed => tag & 0x20 != 0;

  /// The element's own encoding.
  Uint8List get encoded => Uint8List.sublistView(bytes, start, end);

  Uint8List get content =>
      Uint8List.sublistView(bytes, contentStart, contentEnd);

  List<_Der> get children {
    final result = <_Der>[];
    var at = contentStart;
    while (at < contentEnd) {
      final child = _Der.read(bytes, at);
      result.add(child);
      at = child.end;
    }
    return result;
  }

  /// The value of a string type, a constructed (BER) one joined.
  Uint8List get stringValue {
    if (!constructed) return content;
    final all = BytesBuilder(copy: false);
    for (final c in children) {
      all.add(c.stringValue);
    }
    return all.takeBytes();
  }

  static _Der read(Uint8List bytes, int at) {
    final start = at;
    final tag = bytes[at++];
    if (tag & 0x1f == 0x1f) throw const FormatException('high tag number');
    final first = bytes[at++];
    if (first == 0x80) {
      // Indefinite length: children up to the end-of-contents octets.
      if (tag & 0x20 == 0) throw const FormatException('primitive indefinite');
      final contentStart = at;
      while (!(bytes[at] == 0 && bytes[at + 1] == 0)) {
        at = _Der.read(bytes, at).end;
      }
      return _Der(bytes, tag, start, contentStart, at, at + 2);
    }
    var length = first;
    if (first & 0x80 != 0) {
      final count = first & 0x7f;
      if (count > 4) throw const FormatException('length too long');
      length = 0;
      for (var i = 0; i < count; i++) {
        length = (length << 8) | bytes[at++];
      }
    }
    if (at + length > bytes.length) throw const FormatException('truncated');
    return _Der(bytes, tag, start, at, at + length, at + length);
  }
}

const _oidSignedData = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x07, 0x02];
const _oidMessageDigest = [
  0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x09, 0x04, //
];
const _oidSha256 = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01];
const _oidRsaEncryption = [
  0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, //
];
const _oidSha256WithRsa = [
  0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B, //
];

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

Uint8List _pemBody(String text) {
  final body = text
      .split('\n')
      .where((l) => !l.startsWith('-----'))
      .join()
      .replaceAll(RegExp(r'\s'), '');
  return base64.decode(base64.normalize(body));
}

List<pc.RSAPublicKey> _rsaKeysOfPem(String pem) {
  final blocks = RegExp(
    r'-----BEGIN ([A-Z ]+)-----([\s\S]*?)-----END \1-----',
  ).allMatches(pem);
  return [
    for (final b in blocks)
      if (b.group(1) == 'CERTIFICATE' || b.group(1) == 'PUBLIC KEY')
        _rsaKeyOf(
          _pemBody(b.group(2)!),
          certificate: b.group(1) == 'CERTIFICATE',
        ),
  ];
}

pc.RSAPublicKey _rsaKeyOf(Uint8List der, {required bool certificate}) {
  var spki = _Der.read(der, 0);
  if (certificate) {
    final tbs = spki.children.first.children;
    final fields = tbs.first.tag == 0xA0 ? tbs.sublist(1) : tbs;
    spki = fields[5];
  }
  final parts = spki.children;
  final algorithm = parts[0].children.first.content;
  if (!_sameBytes(algorithm, _oidRsaEncryption)) {
    throw ArgumentError('The certificate\'s key is no RSA key.');
  }
  final bits = parts[1].content;
  final rsa = _Der.read(Uint8List.sublistView(bits, 1), 0).children;
  return pc.RSAPublicKey(_integer(rsa[0].content), _integer(rsa[1].content));
}

BigInt _integer(List<int> bytes) {
  var result = BigInt.zero;
  for (final b in bytes) {
    result = (result << 8) | BigInt.from(b);
  }
  return result;
}

/// The content of the CMS SignedData [der], verified under one of [keys]
/// (RSASSA-PKCS1-v1_5 with SHA-256, with or without signed attributes).
Uint8List _verifySignedData(Uint8List der, List<pc.RSAPublicKey> keys) {
  final contentInfo = _Der.read(der, 0).children;
  if (!_sameBytes(contentInfo[0].content, _oidSignedData)) {
    throw const FormatException('no SignedData');
  }
  final signedData = contentInfo[1].children.first.children;
  final encapsulated = signedData[2].children;
  if (encapsulated.length < 2) throw _SignatureRefused('no content embedded');
  final content = encapsulated[1].children.first.stringValue;
  final signerInfos = signedData.last.children;
  for (final signer in signerInfos) {
    final fields = signer.children;
    final digestAlgorithm = fields[2].children.first.content;
    if (!_sameBytes(digestAlgorithm, _oidSha256)) {
      throw _SignatureRefused('the digest is not SHA-256');
    }
    var i = 3;
    Uint8List signedBytes = content;
    if (fields[i].tag == 0xA0) {
      final attributes = fields[i++];
      Uint8List? messageDigest;
      for (final attribute in attributes.children) {
        final parts = attribute.children;
        if (_sameBytes(parts[0].content, _oidMessageDigest)) {
          messageDigest = parts[1].children.first.content;
        }
      }
      if (messageDigest == null ||
          !_sameBytes(messageDigest, sha256.convert(content).bytes)) {
        throw _SignatureRefused('the content does not match its digest');
      }
      // The signature covers the attributes' DER as a SET (tag 0x31).
      signedBytes = Uint8List.fromList(attributes.encoded)..[0] = 0x31;
    }
    final signatureAlgorithm = fields[i++].children.first.content;
    if (!_sameBytes(signatureAlgorithm, _oidRsaEncryption) &&
        !_sameBytes(signatureAlgorithm, _oidSha256WithRsa)) {
      throw _SignatureRefused('the signature is not RSA');
    }
    final signature = fields[i].content;
    for (final key in keys) {
      try {
        final verifier = pc.RSASigner(
          pc.SHA256Digest(),
          '0609608648016503040201',
        )..init(false, pc.PublicKeyParameter<pc.RSAPublicKey>(key));
        if (verifier.verifySignature(signedBytes, pc.RSASignature(signature))) {
          return content;
        }
      } on ArgumentError {
        // Another key's size; try the next.
      }
    }
  }
  throw _SignatureRefused('no accepted key signed it');
}
