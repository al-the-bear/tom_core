/// The OAuth 2.0 client-credentials grant (RFC 6749 § 4.4): a server's own
/// access token for a service it calls as itself.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'oauth_provider.dart';

/// An access token of the client-credentials grant at [tokenUri], cached until
/// shortly before it expires.
///
/// The client authenticates with HTTP Basic (`client_secret_basic`) unless
/// [credentialsInBody] puts `client_id` and `client_secret` into the form
/// (`client_secret_post`). [scope] and [audience] are sent when given. A
/// token is reused until [renewBefore] ahead of its `expires_in`; concurrent
/// callers share one request. Every failure — the endpoint unreachable, a
/// non-`200`, an answer without `access_token` — throws a [TomOAuthException]
/// keyed `authentication.client_credentials.failed`, and the next call asks
/// again.
class TomClientCredentialsGrant {
  /// A grant for [clientId] at [tokenUri].
  TomClientCredentialsGrant({
    required this.tokenUri,
    required this.clientId,
    required this.clientSecret,
    this.scope,
    this.audience,
    this.credentialsInBody = false,
    this.renewBefore = const Duration(seconds: 60),
    http.Client? client,
  }) : _client = client ?? TomResilientClient(http.Client());

  /// The authorization server's token endpoint.
  final Uri tokenUri;

  /// The client id.
  final String clientId;

  /// The client secret.
  final String clientSecret;

  /// The scopes asked for, space separated.
  final String? scope;

  /// The audience asked for, for servers that issue per audience.
  final String? audience;

  /// Send the credentials in the form instead of HTTP Basic.
  final bool credentialsInBody;

  /// How long before its expiry a token is renewed.
  final Duration renewBefore;

  final http.Client _client;
  String? _token;
  DateTime? _renewAt;
  Future<String>? _pending;

  /// The current access token, asked for when none is cached or the cached
  /// one is due for renewal.
  Future<String> token() {
    final cached = _token;
    final renewAt = _renewAt;
    if (cached != null && (renewAt == null || tomNow().isBefore(renewAt))) {
      return Future.value(cached);
    }
    return _pending ??= _request().whenComplete(() => _pending = null);
  }

  /// Drops the cached token, so the next [token] asks again — after the
  /// called service refused it.
  void invalidate() {
    _token = null;
    _renewAt = null;
  }

  Future<String> _request() async {
    final form = {
      'grant_type': 'client_credentials',
      'scope': ?scope,
      'audience': ?audience,
      if (credentialsInBody) ...{
        'client_id': clientId,
        'client_secret': clientSecret,
      },
    };
    final headers = {
      'accept': 'application/json',
      if (!credentialsInBody)
        'authorization':
            'Basic ${base64Encode(utf8.encode('${Uri.encodeQueryComponent(clientId)}:'
            '${Uri.encodeQueryComponent(clientSecret)}'))}',
    };
    final http.Response response;
    try {
      response = await _client.post(tokenUri, body: form, headers: headers);
    } on Exception catch (error) {
      throw _failure('the token endpoint could not be reached', error);
    }
    if (response.statusCode != 200) {
      throw _failure('the token endpoint answered ${response.statusCode}');
    }
    final Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException catch (error) {
      throw _failure('the token endpoint answered no JSON', error);
    }
    final accessToken = body is Map ? body['access_token'] : null;
    if (accessToken is! String || accessToken.isEmpty) {
      throw _failure('the answer carries no access_token');
    }
    final expiresIn = body is Map ? body['expires_in'] : null;
    _token = accessToken;
    _renewAt = expiresIn is num
        ? tomNow()
              .add(Duration(milliseconds: (expiresIn * 1000).round()))
              .subtract(renewBefore)
        : null;
    return accessToken;
  }

  TomOAuthException _failure(String why, [Object? root]) => TomOAuthException(
    'authentication.client_credentials.failed',
    'The client-credentials grant at $tokenUri failed: $why.',
    parameters: {'tokenUri': tokenUri.toString(), 'clientId': clientId},
    rootException: root,
  );
}
