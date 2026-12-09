/// A Google OAuth 2.0 access token, minted from a service-account key.
///
/// The JWT-bearer grant (RFC 7523) that every Google API accepts from a
/// service account: an assertion signed with the account's RSA key is exchanged
/// at the token endpoint for an access token scoped to what was asked for —
/// Firebase Cloud Messaging, Pub/Sub, or the whole Cloud Platform.
library;

import 'dart:convert';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart' as jwt;
import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'cloud_credential_exception.dart';

/// An access token for a Google API, minted from a service-account key.
///
/// The token is cached until five minutes before the expiry the token endpoint
/// states, so a request never presents one in the last moments of its life;
/// [invalidate] discards it when a service rejects it.
class TomGoogleServiceAccountCredential {
  /// The scope of every Google Cloud API the account is granted.
  static const String cloudPlatformScope =
      'https://www.googleapis.com/auth/cloud-platform';

  /// Where Google exchanges assertions when the key file names no endpoint.
  static final Uri defaultTokenUri = Uri.parse(
    'https://oauth2.googleapis.com/token',
  );

  /// The service account's email — the assertion's issuer.
  final String clientEmail;

  /// Where the assertion is exchanged.
  final Uri tokenUri;

  /// The scope requested.
  final String scope;

  /// The project the account belongs to, when the key file named it.
  final String? projectId;

  /// The clock; injectable for tests.
  final DateTime Function() now;

  final http.Client _http;
  final jwt.RSAPrivateKey _key;

  String? _token;
  DateTime? _expiresAt;

  /// Creates the credential from its parts.
  ///
  /// [httpClient] sends the token request; a [TomResilientClient] by default,
  /// so the request runs under the framework's timeout, retry and circuit
  /// breaker policies. Throws [TomCloudCredentialException] under
  /// `cloud_credentials.service_account.bad_key` when [privateKeyPem] is not an
  /// RSA private key in PEM form.
  TomGoogleServiceAccountCredential({
    required this.clientEmail,
    required String privateKeyPem,
    required this.scope,
    Uri? tokenUri,
    this.projectId,
    http.Client? httpClient,
    DateTime Function()? now,
  }) : tokenUri = tokenUri ?? defaultTokenUri,
       now = now ?? DateTime.now,
       _http = httpClient ?? TomResilientClient(),
       _key = _parseKey(privateKeyPem);

  /// Creates the credential from the JSON key file Google issues, for [scope].
  ///
  /// Reads `client_email`, `private_key`, `token_uri` and `project_id`; a file
  /// missing either of the first two is refused under
  /// `cloud_credentials.service_account.bad_json`.
  factory TomGoogleServiceAccountCredential.fromJson(
    String serviceAccountJson, {
    required String scope,
    http.Client? httpClient,
    DateTime Function()? now,
  }) {
    Object? decoded;
    try {
      decoded = jsonDecode(serviceAccountJson);
    } on FormatException {
      decoded = null;
    }
    final email = decoded is Map ? decoded['client_email'] : null;
    final key = decoded is Map ? decoded['private_key'] : null;
    if (email is! String || key is! String) {
      throw TomCloudCredentialException(
        'cloud_credentials.service_account.bad_json',
        'The service-account key is not JSON with client_email and '
            'private_key.',
        isTransient: false,
      );
    }
    final uri = (decoded as Map)['token_uri'];
    final project = decoded['project_id'];
    return TomGoogleServiceAccountCredential(
      clientEmail: email,
      privateKeyPem: key,
      scope: scope,
      tokenUri: uri is String ? Uri.parse(uri) : null,
      projectId: project is String ? project : null,
      httpClient: httpClient,
      now: now,
    );
  }

  /// The current access token, minting one when there is none or it is about
  /// to expire.
  ///
  /// Throws [TomCloudCredentialException]: transient under
  /// `cloud_credentials.service_account.unavailable` when the token endpoint
  /// cannot be reached or answers with a status that may pass (408, 425, 429,
  /// 5xx); permanent under `cloud_credentials.service_account.refused` when it
  /// refuses the assertion.
  Future<String> token() async {
    final expires = _expiresAt;
    if (_token != null && expires != null && now().isBefore(expires)) {
      return _token!;
    }
    final issued = now();
    final assertion = jwt
        .JWT({
          'iss': clientEmail,
          'scope': scope,
          'aud': tokenUri.toString(),
          'iat': _epochSeconds(issued),
          'exp': _epochSeconds(issued.add(const Duration(hours: 1))),
        })
        .sign(_key, algorithm: jwt.JWTAlgorithm.RS256, noIssueAt: true);

    final http.Response response;
    try {
      response = await _http.post(
        tokenUri,
        headers: const {'Content-Type': 'application/x-www-form-urlencoded'},
        body: Uri(
          queryParameters: {
            'grant_type': 'urn:ietf:params:oauth:grant-type:jwt-bearer',
            'assertion': assertion,
          },
        ).query,
      );
    } catch (error, stack) {
      throw TomCloudCredentialException(
        'cloud_credentials.service_account.unavailable',
        'Could not reach the token endpoint at ${tokenUri.host}.',
        isTransient: true,
        parameters: {'host': tokenUri.host},
        rootException: error,
        stack: stack,
      );
    }

    final json = _decodeOrNull(response.body);
    final token = _valueAt(json, 'access_token');
    if (response.statusCode != 200 || token == null) {
      final parameters = <String, Object?>{
        'host': tokenUri.host,
        'httpStatus': response.statusCode,
        if (_valueAt(json, 'error') case final code?) 'providerCode': code,
      };
      // A refused grant — a revoked key, a wrong account — will be refused
      // again; an outage at the token endpoint will not.
      if (isTransientHttpStatus(response.statusCode)) {
        throw TomCloudCredentialException(
          'cloud_credentials.service_account.unavailable',
          'The token endpoint answered ${response.statusCode}.',
          isTransient: true,
          statusCode: response.statusCode,
          parameters: parameters,
        );
      }
      throw TomCloudCredentialException(
        'cloud_credentials.service_account.refused',
        'The token endpoint refused the service-account assertion '
            '(${response.statusCode}).',
        isTransient: false,
        statusCode: response.statusCode,
        parameters: parameters,
      );
    }
    final lifetime = int.tryParse(_valueAt(json, 'expires_in') ?? '') ?? 3600;
    // Five minutes early, so a token is never presented in the last moments
    // of its life and expires on the way to the service.
    _expiresAt = issued.add(Duration(seconds: lifetime - 300));
    return _token = token;
  }

  /// Discards the cached token, so the next [token] mints a fresh one — for a
  /// service that rejected it.
  void invalidate() {
    _token = null;
    _expiresAt = null;
  }

  /// Whether an HTTP [status] from the token endpoint may pass on its own:
  /// a timeout (408), too early (425), a rate limit (429) or a server error.
  static bool isTransientHttpStatus(int status) =>
      status == 408 || status == 425 || status == 429 || status >= 500;

  @override
  String toString() => 'TomGoogleServiceAccountCredential($clientEmail)';
}

jwt.RSAPrivateKey _parseKey(String pem) {
  try {
    return jwt.RSAPrivateKey(pem);
  } catch (error, stack) {
    throw TomCloudCredentialException(
      'cloud_credentials.service_account.bad_key',
      'The service-account key is not an RSA private key in PEM form.',
      isTransient: false,
      rootException: error,
      stack: stack,
    );
  }
}

int _epochSeconds(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;

Object? _decodeOrNull(String body) {
  if (body.trim().isEmpty) return null;
  try {
    return jsonDecode(body);
  } on FormatException {
    // A proxy's HTML error page is an answer the status rule can still
    // classify, not a parse failure worth raising.
    return null;
  }
}

/// The value at the top-level [field] of [json], as text, or null.
String? _valueAt(Object? json, String field) =>
    json is Map ? json[field]?.toString() : null;
