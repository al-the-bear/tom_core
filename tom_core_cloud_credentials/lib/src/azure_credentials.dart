// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Microsoft Entra ID bearer tokens an Azure API request carries.
///
/// - [TomAzureClientSecretCredential] — a service principal's client id and
///   secret, exchanged at Entra ID's token endpoint (the client-credentials
///   grant) for a token of [TomAzureClientSecretCredential.scope];
/// - [TomAzureManagedIdentityCredential] — the identity of the VM,
///   container or App Service the process runs on, from the platform's local
///   endpoint, for [TomAzureManagedIdentityCredential.resource];
/// - [TomAzureStaticTokenCredential] — a token obtained elsewhere.
///
/// A token is reused until five minutes before it expires (half its
/// lifetime when that is ten minutes or less); a caller that is refused
/// with it calls [TomAzureCredential.invalidate] and asks again. Key Vault
/// is the default audience; any other Azure API names its own.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'cloud_credential_exception.dart';

/// The scope a Key Vault token is requested for (client credentials).
const String tomAzureKeyVaultScope = 'https://vault.azure.net/.default';

/// The resource a Key Vault token is requested for (managed identity).
const String tomAzureKeyVaultResource = 'https://vault.azure.net';

/// Obtains the bearer token Azure requests carry.
abstract class TomAzureCredential {
  /// A token, from cache while it is fresh, fetched over [client].
  ///
  /// Throws [TomCloudCredentialException]
  /// (`cloud_credentials.azure.token_failed`; transient when the endpoint
  /// could not be reached or answered 429 or 5xx).
  Future<String> token(http.Client client);

  /// Drops a cached token, so the next [token] fetches a new one.
  void invalidate();
}

/// A credential that fetches tokens and keeps them until shortly before
/// they expire.
abstract class _CachingCredential implements TomAzureCredential {
  _CachingCredential(DateTime Function()? clock) : _clock = clock ?? tomNow;

  final DateTime Function() _clock;
  String? _token;
  DateTime? _renewAt;

  /// Fetches a token's answer over [client].
  Future<http.Response> fetch(http.Client client);

  /// Who answers, for messages.
  String get where;

  @override
  Future<String> token(http.Client client) async {
    final held = _token;
    final renewAt = _renewAt;
    if (held != null && renewAt != null && _clock().isBefore(renewAt)) {
      return held;
    }
    final http.Response response;
    try {
      response = await fetch(client);
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.azure.token_failed',
        '$where cannot be reached for a token.',
        isTransient: true,
        rootException: e,
      );
    }
    final (token, lifetime) = _parse(response);
    _token = token;
    final early = lifetime > const Duration(minutes: 10)
        ? lifetime - const Duration(minutes: 5)
        : lifetime ~/ 2;
    _renewAt = _clock().add(early);
    return token;
  }

  @override
  void invalidate() {
    _token = null;
    _renewAt = null;
  }

  (String, Duration) _parse(http.Response response) {
    if (response.statusCode != 200) {
      throw TomCloudCredentialException(
        'cloud_credentials.azure.token_failed',
        '$where answered the token request with ${response.statusCode}.',
        isTransient: response.statusCode == 429 || response.statusCode >= 500,
        statusCode: response.statusCode,
        parameters: {'status': response.statusCode},
      );
    }
    Object? json;
    try {
      json = jsonDecode(response.body);
    } on FormatException {
      json = null;
    }
    final token = json is Map ? json['access_token'] : null;
    if (token is! String || token.isEmpty) {
      throw TomCloudCredentialException(
        'cloud_credentials.azure.token_failed',
        '$where answered the token request without an access token.',
        isTransient: false,
      );
    }
    final body = json! as Map;
    final expiresIn = int.tryParse('${body['expires_in'] ?? ''}');
    final expiresOn = int.tryParse('${body['expires_on'] ?? ''}');
    final lifetime = expiresIn != null
        ? Duration(seconds: expiresIn)
        : expiresOn != null
        ? DateTime.fromMillisecondsSinceEpoch(
            expiresOn * 1000,
            isUtc: true,
          ).difference(_clock().toUtc())
        : const Duration(minutes: 30);
    return (token, lifetime);
  }
}

/// A service principal: [clientId] and [clientSecret] in [tenantId], for
/// tokens of [scope].
class TomAzureClientSecretCredential extends _CachingCredential {
  /// Requests tokens of [scope] (default Key Vault's) from [authorityHost]
  /// (Entra ID's public cloud unless given — a sovereign cloud has its own).
  TomAzureClientSecretCredential({
    required this.tenantId,
    required this.clientId,
    required this.clientSecret,
    this.scope = tomAzureKeyVaultScope,
    Uri? authorityHost,
    DateTime Function()? clock,
  }) : authorityHost =
           authorityHost ?? Uri.parse('https://login.microsoftonline.com/'),
       super(clock);

  /// The directory (tenant) id.
  final String tenantId;

  /// The application (client) id.
  final String clientId;

  /// The client secret.
  final String clientSecret;

  /// The scope tokens are requested for (`<resource>/.default`).
  final String scope;

  /// Where tokens are requested.
  final Uri authorityHost;

  @override
  String get where => 'Entra ID';

  @override
  Future<http.Response> fetch(http.Client client) => client.post(
    authorityHost.resolve('$tenantId/oauth2/v2.0/token'),
    body: {
      'grant_type': 'client_credentials',
      'client_id': clientId,
      'client_secret': clientSecret,
      'scope': scope,
    },
  );
}

/// The managed identity of the host the process runs on, for tokens of
/// [resource].
///
/// App Service and Container Apps expose it through `IDENTITY_ENDPOINT` and
/// `IDENTITY_HEADER`; a VM through the instance metadata endpoint. The
/// constructor reads which one is there.
class TomAzureManagedIdentityCredential extends _CachingCredential {
  /// The identity [clientId] when the host has several, else the system
  /// one, for [resource] (default Key Vault).
  ///
  /// [endpoint] and [identityHeader] default to the App Service variables
  /// when they are set, and to the instance metadata endpoint otherwise.
  TomAzureManagedIdentityCredential({
    this.clientId,
    this.resource = tomAzureKeyVaultResource,
    Uri? endpoint,
    String? identityHeader,
    Map<String, String> environment = const {},
    DateTime Function()? clock,
  }) : identityHeader = identityHeader ?? environment['IDENTITY_HEADER'],
       endpoint =
           endpoint ??
           (environment['IDENTITY_ENDPOINT'] != null
               ? Uri.parse(environment['IDENTITY_ENDPOINT']!)
               : Uri.parse(
                   'http://169.254.169.254/metadata/identity/oauth2/token',
                 )),
       super(clock);

  /// The user-assigned identity's client id, or `null` for the system one.
  final String? clientId;

  /// The resource tokens are requested for.
  final String resource;

  /// Where tokens are requested.
  final Uri endpoint;

  /// The App Service identity header, or `null` on a VM.
  final String? identityHeader;

  @override
  String get where => 'The managed identity endpoint';

  @override
  Future<http.Response> fetch(http.Client client) {
    final appService = identityHeader != null;
    final uri = endpoint.replace(
      queryParameters: {
        ...endpoint.queryParameters,
        'api-version': appService ? '2019-08-01' : '2018-02-01',
        'resource': resource,
        'client_id': ?clientId,
      },
    );
    return client.get(
      uri,
      headers: appService
          ? {'X-IDENTITY-HEADER': identityHeader!}
          : {'Metadata': 'true'},
    );
  }
}

/// A token obtained elsewhere — a developer's `az account get-access-token`,
/// or a test.
class TomAzureStaticTokenCredential implements TomAzureCredential {
  /// Always answers [value].
  TomAzureStaticTokenCredential(this.value);

  /// The token.
  final String value;

  @override
  Future<String> token(http.Client client) async => value;

  @override
  void invalidate() {}
}
