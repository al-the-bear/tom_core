// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// AWS Security Token Service: temporary credentials by `AssumeRole`,
/// `GetSessionToken` and `AssumeRoleWithWebIdentity`, and the credential
/// sources that keep them fresh.
///
/// - [TomAwsSts] calls STS: `AssumeRole` and `GetSessionToken` signed with
///   Signature Version 4 ([TomAwsV4Signer]) by the caller's credentials,
///   `AssumeRoleWithWebIdentity` unsigned — the web identity token (an EKS
///   service account's, a GitHub Actions OIDC token) is the proof.
/// - [TomAwsAssumedRoleCredentials] assumes a role with the credentials
///   another source supplies, [TomAwsWebIdentityCredentials] with a web
///   identity token (IRSA: `AWS_ROLE_ARN` and `AWS_WEB_IDENTITY_TOKEN_FILE`);
///   both renew five minutes before the credentials expire and are a
///   [TomAwsCredentialsSource].
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'aws_v4_signer.dart';
import 'cloud_credential_exception.dart';
import 'io_files.dart';

/// Temporary credentials STS answered: the [credentials] and when they
/// expire ([expiration]), with the assumed role's [assumedRoleArn] and
/// [assumedRoleId] when a role was assumed, and for a web identity the
/// token's [subject] and [audience].
class TomAwsTemporaryCredentials {
  /// Temporary credentials.
  const TomAwsTemporaryCredentials({
    required this.credentials,
    required this.expiration,
    this.assumedRoleArn,
    this.assumedRoleId,
    this.subject,
    this.audience,
  });

  /// The access key id, secret and session token.
  final TomAwsCredentials credentials;

  /// When they stop working (UTC).
  final DateTime expiration;

  /// The assumed role session's ARN
  /// (`arn:aws:sts::<account>:assumed-role/<role>/<session>`), or `null`.
  final String? assumedRoleArn;

  /// The assumed role session's id (`<role id>:<session>`), or `null`.
  final String? assumedRoleId;

  /// `SubjectFromWebIdentityToken` of `AssumeRoleWithWebIdentity`, or `null`.
  final String? subject;

  /// `Audience` of `AssumeRoleWithWebIdentity`, or `null`.
  final String? audience;

  /// AWS's `credential_process` output: `Version`, `AccessKeyId`,
  /// `SecretAccessKey`, `SessionToken`, `Expiration`.
  Map<String, Object?> toCredentialProcessJson() => {
    'Version': 1,
    'AccessKeyId': credentials.accessKeyId,
    'SecretAccessKey': credentials.secretAccessKey,
    'SessionToken': credentials.sessionToken,
    'Expiration': expiration.toUtc().toIso8601String(),
  };
}

/// The STS client.
///
/// Calls go to [endpoint] — the global `https://sts.amazonaws.com/` for
/// `us-east-1` (the default), else `https://sts.<region>.amazonaws.com/` —
/// signed for [region].
///
/// Failures are [TomCloudCredentialException]s:
///
/// - `cloud_credentials.aws_sts.invalid` — the request is wrong before it
///   is sent (a duration outside 900–43200 s, a session name STS refuses);
///   permanent.
/// - `cloud_credentials.aws_sts.refused` — STS refused it (`AccessDenied`,
///   `InvalidIdentityToken`, `ExpiredToken`, ...; the code in
///   `parameters['code']`); permanent, except `Throttling` and a 5xx.
/// - `cloud_credentials.aws_sts.unavailable` — STS could not be reached;
///   transient.
/// - `cloud_credentials.aws_sts.malformed` — STS answered without
///   credentials; permanent.
class TomAwsSts {
  /// A client for STS in [region], at [endpoint] when given (a test, a VPC
  /// endpoint), over [httpClient].
  TomAwsSts({
    this.region = 'us-east-1',
    Uri? endpoint,
    http.Client? httpClient,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
  }) : endpoint = endpoint ?? endpointOf(region),
       _http = httpClient ?? TomResilientClient(),
       _ownsClient = httpClient == null,
       _clock = clock ?? tomNow;

  /// STS's endpoint for [region]: the global one for `us-east-1`, else the
  /// regional one.
  static Uri endpointOf(String region) => Uri.parse(
    region == 'us-east-1'
        ? 'https://sts.amazonaws.com/'
        : 'https://sts.$region.amazonaws.com/',
  );

  /// The API version every call names.
  static const String apiVersion = '2011-06-15';

  /// The shortest lifetime STS gives, in seconds.
  static const int minDurationSeconds = 900;

  /// The longest lifetime STS gives, in seconds (a role's maximum session
  /// duration may be lower).
  static const int maxDurationSeconds = 43200;

  /// The region calls are signed for.
  final String region;

  /// Where calls go.
  final Uri endpoint;

  /// How long one call may take.
  final Duration timeout;

  final http.Client _http;
  final bool _ownsClient;
  final DateTime Function() _clock;

  /// `AssumeRole`: temporary credentials of [roleArn] for the session
  /// [sessionName], signed with [credentials]. [externalId] is the one the
  /// role's trust policy asks for; [policy] a session policy (JSON);
  /// [serialNumber] and [tokenCode] a second factor.
  Future<TomAwsTemporaryCredentials> assumeRole({
    required TomAwsCredentials credentials,
    required String roleArn,
    required String sessionName,
    String? externalId,
    int durationSeconds = 3600,
    String? policy,
    String? serialNumber,
    String? tokenCode,
  }) async {
    _checkDuration(durationSeconds);
    _checkSessionName(sessionName);
    return _call('AssumeRole', {
      'RoleArn': roleArn,
      'RoleSessionName': sessionName,
      'DurationSeconds': '$durationSeconds',
      'ExternalId': ?externalId,
      'Policy': ?policy,
      'SerialNumber': ?serialNumber,
      'TokenCode': ?tokenCode,
    }, signWith: credentials);
  }

  /// `GetSessionToken`: temporary credentials of the caller [credentials]
  /// (an IAM user's long-lived keys), optionally after a second factor
  /// ([serialNumber], [tokenCode]).
  Future<TomAwsTemporaryCredentials> getSessionToken({
    required TomAwsCredentials credentials,
    int durationSeconds = 3600,
    String? serialNumber,
    String? tokenCode,
  }) async {
    _checkDuration(durationSeconds);
    return _call('GetSessionToken', {
      'DurationSeconds': '$durationSeconds',
      'SerialNumber': ?serialNumber,
      'TokenCode': ?tokenCode,
    }, signWith: credentials);
  }

  /// `AssumeRoleWithWebIdentity`: temporary credentials of [roleArn] for
  /// the holder of [webIdentityToken] (an OIDC token the role's trust policy
  /// accepts). Unsigned: the token is the proof.
  Future<TomAwsTemporaryCredentials> assumeRoleWithWebIdentity({
    required String webIdentityToken,
    required String roleArn,
    required String sessionName,
    int durationSeconds = 3600,
    String? policy,
  }) async {
    _checkDuration(durationSeconds);
    _checkSessionName(sessionName);
    return _call('AssumeRoleWithWebIdentity', {
      'RoleArn': roleArn,
      'RoleSessionName': sessionName,
      'WebIdentityToken': webIdentityToken,
      'DurationSeconds': '$durationSeconds',
      'Policy': ?policy,
    });
  }

  Future<TomAwsTemporaryCredentials> _call(
    String action,
    Map<String, String> parameters, {
    TomAwsCredentials? signWith,
  }) async {
    final form = {'Action': action, 'Version': apiVersion, ...parameters};
    final body = [
      for (final e in form.entries)
        '${TomAwsV4Signer.encodeRfc3986(e.key)}='
            '${TomAwsV4Signer.encodeRfc3986(e.value)}',
    ].join('&');
    const contentType = 'application/x-www-form-urlencoded; charset=utf-8';
    final headers = signWith == null
        ? {'content-type': contentType}
        : TomAwsV4Signer(
            credentials: signWith,
            region: region,
            service: 'sts',
          ).signedHeaders(
            method: 'POST',
            uri: endpoint,
            headers: const {'content-type': contentType},
            payloadHash: TomAwsV4Signer.hashPayload(utf8.encode(body)),
            now: _clock(),
          );
    final http.Response response;
    try {
      response = await _http
          .post(
            endpoint,
            headers: {
              for (final e in headers.entries)
                if (e.key != 'host') e.key: e.value,
            },
            body: body,
          )
          .timeout(timeout);
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.unavailable',
        'STS at $endpoint cannot be reached for $action.',
        isTransient: true,
        parameters: {'action': action},
        rootException: e,
      );
    }
    if (response.statusCode != 200) {
      final code = xmlElement(response.body, 'Code') ?? '';
      final message = xmlElement(response.body, 'Message') ?? '';
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.refused',
        'STS refused $action: ${code.isEmpty ? response.statusCode : code}'
            '${message.isEmpty ? '' : ' — $message'}',
        isTransient:
            response.statusCode >= 500 ||
            response.statusCode == 429 ||
            code == 'Throttling',
        statusCode: response.statusCode,
        parameters: {'action': action, 'code': code},
      );
    }
    final text = response.body;
    final id = xmlElement(text, 'AccessKeyId');
    final secret = xmlElement(text, 'SecretAccessKey');
    final token = xmlElement(text, 'SessionToken');
    final expiration = DateTime.tryParse(xmlElement(text, 'Expiration') ?? '');
    if (id == null || secret == null || token == null || expiration == null) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.malformed',
        'STS answered $action without credentials.',
        isTransient: false,
        parameters: {'action': action},
      );
    }
    return TomAwsTemporaryCredentials(
      credentials: TomAwsCredentials(
        accessKeyId: id,
        secretAccessKey: secret,
        sessionToken: token,
      ),
      expiration: expiration.toUtc(),
      assumedRoleArn: xmlElement(text, 'Arn'),
      assumedRoleId: xmlElement(text, 'AssumedRoleId'),
      subject: xmlElement(text, 'SubjectFromWebIdentityToken'),
      audience: xmlElement(text, 'Audience'),
    );
  }

  static void _checkDuration(int seconds) {
    if (seconds < minDurationSeconds || seconds > maxDurationSeconds) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.invalid',
        'A duration is $minDurationSeconds to $maxDurationSeconds seconds, '
            'not $seconds.',
        isTransient: false,
        parameters: {'reason': 'duration'},
      );
    }
  }

  static void _checkSessionName(String name) {
    if (!RegExp(r'^[\w+=,.@-]{2,64}$').hasMatch(name)) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.invalid',
        'A role session name is 2 to 64 of letters, digits and +=,.@_-, not '
            '"$name" (tomAwsSessionName makes one).',
        isTransient: false,
        parameters: {'reason': 'session_name'},
      );
    }
  }

  /// The text of the first [element] of the XML [text], unescaped, or
  /// `null`.
  static String? xmlElement(String text, String element) {
    final match = RegExp('<$element>([^<]*)</$element>').firstMatch(text);
    if (match == null) return null;
    return match
        .group(1)!
        .trim()
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&amp;', '&');
  }

  /// Releases the HTTP client this made.
  void close() {
    if (_ownsClient) _http.close();
  }
}

/// [text] as a role session name STS accepts: every character outside
/// `[\w+=,.@-]` replaced by `-`, cut to 64 characters, padded to 2.
String tomAwsSessionName(String text) {
  var name = text.replaceAll(RegExp(r'[^\w+=,.@-]'), '-');
  if (name.length > 64) name = name.substring(0, 64);
  return name.length < 2 ? name.padRight(2, '-') : name;
}

/// Temporary credentials kept until [renewBefore] their expiry, fetched
/// again by [_fetch] after.
abstract class _RenewingCredentials {
  _RenewingCredentials(DateTime Function()? clock) : _clock = clock ?? tomNow;

  /// How long before their expiry credentials are fetched again.
  static const Duration renewBefore = Duration(minutes: 5);

  final DateTime Function() _clock;
  TomAwsTemporaryCredentials? _held;
  Future<TomAwsTemporaryCredentials>? _pending;

  Future<TomAwsTemporaryCredentials> _fetch();

  /// The temporary credentials now, with their expiry.
  Future<TomAwsTemporaryCredentials> temporary() async {
    final held = _held;
    if (held != null &&
        _clock().isBefore(held.expiration.subtract(renewBefore))) {
      return held;
    }
    // One fetch for every caller that asks while it runs.
    final pending = _pending ??= _fetch();
    try {
      return _held = await pending;
    } finally {
      _pending = null;
    }
  }

  /// The credentials now.
  Future<TomAwsCredentials> current() async => (await temporary()).credentials;

  /// This as a [TomAwsCredentialsSource].
  TomAwsCredentialsSource get source => current;

  /// Forgets the held credentials, so the next call fetches new ones.
  void invalidate() => _held = null;
}

/// The credentials of [roleArn], assumed with the credentials [source]
/// supplies (static keys, an instance role, a profile's), renewed five
/// minutes before they expire.
class TomAwsAssumedRoleCredentials extends _RenewingCredentials {
  /// Assumes [roleArn] as [sessionName] through [sts].
  TomAwsAssumedRoleCredentials({
    required this.baseCredentials,
    required this.roleArn,
    required this.sessionName,
    required this.sts,
    this.externalId,
    this.durationSeconds = 3600,
    DateTime Function()? clock,
  }) : super(clock);

  /// The credentials the role is assumed with.
  final TomAwsCredentialsSource baseCredentials;

  /// The role.
  final String roleArn;

  /// The role session's name.
  final String sessionName;

  /// The external id, or `null`.
  final String? externalId;

  /// The lifetime asked for.
  final int durationSeconds;

  /// The STS client.
  final TomAwsSts sts;

  @override
  Future<TomAwsTemporaryCredentials> _fetch() async => sts.assumeRole(
    credentials: await baseCredentials(),
    roleArn: roleArn,
    sessionName: sessionName,
    externalId: externalId,
    durationSeconds: durationSeconds,
  );
}

/// The credentials of [roleArn] for a web identity: the token [token]
/// answers (read again at every renewal — a projected token rotates),
/// exchanged by `AssumeRoleWithWebIdentity`.
///
/// [TomAwsWebIdentityCredentials.fromEnvironment] reads what EKS's IAM Roles
/// for Service Accounts (IRSA) mounts into a pod.
class TomAwsWebIdentityCredentials extends _RenewingCredentials {
  /// Assumes [roleArn] as [sessionName] with the token [token] answers.
  TomAwsWebIdentityCredentials({
    required this.token,
    required this.roleArn,
    required this.sessionName,
    required this.sts,
    this.durationSeconds = 3600,
    DateTime Function()? clock,
  }) : super(clock);

  /// IRSA: the role `AWS_ROLE_ARN`, the token in the file
  /// `AWS_WEB_IDENTITY_TOKEN_FILE` (read by [readFile], default from disk), the session name
  /// `AWS_ROLE_SESSION_NAME` (default `tom-web-identity`), STS in
  /// `AWS_REGION` / `AWS_DEFAULT_REGION` (default the global endpoint).
  /// `null` when [environment] names no role or no token file.
  static TomAwsWebIdentityCredentials? fromEnvironment(
    Map<String, String> environment, {
    Future<String> Function(String path)? readFile,
    http.Client? httpClient,
    DateTime Function()? clock,
  }) {
    final role = environment['AWS_ROLE_ARN'] ?? '';
    final file = environment['AWS_WEB_IDENTITY_TOKEN_FILE'] ?? '';
    if (role.isEmpty || file.isEmpty) return null;
    final region =
        environment['AWS_REGION'] ?? environment['AWS_DEFAULT_REGION'] ?? '';
    final session = environment['AWS_ROLE_SESSION_NAME'] ?? '';
    return TomAwsWebIdentityCredentials(
      token: () async => (await (readFile ?? tomReadTextFile)(file)).trim(),
      roleArn: role,
      sessionName: session.isEmpty
          ? 'tom-web-identity'
          : tomAwsSessionName(session),
      sts: TomAwsSts(
        region: region.isEmpty ? 'us-east-1' : region,
        httpClient: httpClient,
        clock: clock,
      ),
      clock: clock,
    );
  }

  /// The web identity token, read at every renewal.
  final Future<String> Function() token;

  /// The role.
  final String roleArn;

  /// The role session's name.
  final String sessionName;

  /// The lifetime asked for.
  final int durationSeconds;

  /// The STS client.
  final TomAwsSts sts;

  @override
  Future<TomAwsTemporaryCredentials> _fetch() async {
    final String webToken;
    try {
      webToken = await token();
    } on TomCloudCredentialException {
      rethrow;
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_sts.no_token',
        'The web identity token cannot be read.',
        isTransient: false,
        rootException: e,
      );
    }
    return sts.assumeRoleWithWebIdentity(
      webIdentityToken: webToken,
      roleArn: roleArn,
      sessionName: sessionName,
      durationSeconds: durationSeconds,
    );
  }
}
