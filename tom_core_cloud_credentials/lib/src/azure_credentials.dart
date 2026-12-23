// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Microsoft Entra ID bearer tokens an Azure API request carries.
///
/// - [TomAzureClientSecretCredential] — a service principal's client id and
///   secret, exchanged at Entra ID's token endpoint (the client-credentials
///   grant) for a token of [TomAzureClientSecretCredential.scope];
/// - [TomAzureWorkloadIdentityCredential] — a pod's own identity under AKS
///   workload identity: the federated token the cluster projects into the
///   pod, exchanged at Entra ID for a token of
///   [TomAzureWorkloadIdentityCredential.scope];
/// - [TomAzureManagedIdentityCredential] — the identity of the VM,
///   container or App Service the process runs on, from the platform's local
///   endpoint, for [TomAzureManagedIdentityCredential.resource];
/// - [TomAzureStaticTokenCredential] — a token obtained elsewhere.
///
/// [TomAzureCredential.fromEnvironment] is the default chain: workload
/// identity when its variables are set, else the managed identity.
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
import 'io_files.dart';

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

  /// The credential of the workload the process runs as, from [environment]
  /// (the process's variables), for tokens of [resource] (default Key
  /// Vault's):
  ///
  /// 1. AKS workload identity when `AZURE_FEDERATED_TOKEN_FILE`,
  ///    `AZURE_CLIENT_ID` and `AZURE_TENANT_ID` are set
  ///    ([TomAzureWorkloadIdentityCredential.fromEnvironment]) — the pod's own
  ///    identity;
  /// 2. otherwise the host's managed identity
  ///    ([TomAzureManagedIdentityCredential]), the user-assigned one
  ///    `AZURE_CLIENT_ID` names when it is set.
  ///
  /// [readFile] reads the federated token (default from disk); [clock] answers
  /// the time.
  static TomAzureCredential fromEnvironment(
    Map<String, String> environment, {
    String resource = tomAzureKeyVaultResource,
    Future<String> Function(String path)? readFile,
    DateTime Function()? clock,
  }) =>
      TomAzureWorkloadIdentityCredential.fromEnvironment(
        environment,
        scope: tomAzureScopeOf(resource),
        readFile: readFile,
        clock: clock,
      ) ??
      TomAzureManagedIdentityCredential(
        resource: resource,
        environment: environment,
        clock: clock,
      );
}

/// The scope of [resource]'s tokens for Entra ID's token endpoint:
/// `<resource>/.default` (`https://vault.azure.net` →
/// `https://vault.azure.net/.default`).
String tomAzureScopeOf(String resource) =>
    '${resource.endsWith('/') ? resource.substring(0, resource.length - 1) : resource}/.default';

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
    } on TomCloudCredentialException {
      // Already says what failed and whether it is transient (an unreadable
      // federated token is not), so it is not re-labelled as unreachable.
      rethrow;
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

/// A pod's own identity under AKS workload identity: the service account
/// token the cluster projects into [tokenFile], exchanged at [authorityHost]
/// for an Entra ID token of [scope] as the application [clientId] in
/// [tenantId] (the client-credentials grant with a JWT-bearer client
/// assertion).
///
/// The projected token is rotated by the kubelet, so it is read again for
/// every exchange; the Entra ID token is reused until shortly before it
/// expires.
class TomAzureWorkloadIdentityCredential extends _CachingCredential {
  /// Requests tokens of [scope] (default Key Vault's) for [clientId] in
  /// [tenantId] with the federated token in [tokenFile], read by [readFile]
  /// (default from disk), from [authorityHost] (Entra ID's public cloud
  /// unless given).
  TomAzureWorkloadIdentityCredential({
    required this.tenantId,
    required this.clientId,
    required this.tokenFile,
    this.scope = tomAzureKeyVaultScope,
    Uri? authorityHost,
    Future<String> Function(String path)? readFile,
    DateTime Function()? clock,
  }) : authorityHost = _withTrailingSlash(
         authorityHost ?? Uri.parse('https://login.microsoftonline.com/'),
       ),
       _readFile = readFile ?? tomReadTextFile,
       super(clock);

  /// The credential AKS workload identity configures through the variables
  /// it injects into the pod: `AZURE_FEDERATED_TOKEN_FILE`,
  /// `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and, optionally,
  /// `AZURE_AUTHORITY_HOST`. `null` when one of the first three is missing.
  static TomAzureWorkloadIdentityCredential? fromEnvironment(
    Map<String, String> environment, {
    String scope = tomAzureKeyVaultScope,
    Future<String> Function(String path)? readFile,
    DateTime Function()? clock,
  }) {
    final file = _nonEmpty(environment['AZURE_FEDERATED_TOKEN_FILE']);
    final client = _nonEmpty(environment['AZURE_CLIENT_ID']);
    final tenant = _nonEmpty(environment['AZURE_TENANT_ID']);
    if (file == null || client == null || tenant == null) return null;
    final authority = _nonEmpty(environment['AZURE_AUTHORITY_HOST']);
    return TomAzureWorkloadIdentityCredential(
      tenantId: tenant,
      clientId: client,
      tokenFile: file,
      scope: scope,
      authorityHost: authority == null ? null : Uri.parse(authority),
      readFile: readFile,
      clock: clock,
    );
  }

  /// The directory (tenant) id.
  final String tenantId;

  /// The application (client) id the cluster's service account is federated
  /// with.
  final String clientId;

  /// The file the projected service account token is in.
  final String tokenFile;

  /// The scope tokens are requested for (`<resource>/.default`).
  final String scope;

  /// Where tokens are requested.
  final Uri authorityHost;

  final Future<String> Function(String path) _readFile;

  @override
  String get where => 'Entra ID';

  @override
  Future<http.Response> fetch(http.Client client) async {
    final assertion = await _assertion();
    return client.post(
      authorityHost.resolve('$tenantId/oauth2/v2.0/token'),
      body: {
        'grant_type': 'client_credentials',
        'client_id': clientId,
        'client_assertion_type':
            'urn:ietf:params:oauth:client-assertion-type:jwt-bearer',
        'client_assertion': assertion,
        'scope': scope,
      },
    );
  }

  /// The projected token, read now: the kubelet replaces it before it
  /// expires.
  Future<String> _assertion() async {
    final String text;
    try {
      text = (await _readFile(tokenFile)).trim();
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.azure.federated_token_unreadable',
        'The federated token file $tokenFile cannot be read.',
        isTransient: false,
        parameters: {'file': tokenFile},
        rootException: e,
      );
    }
    if (text.isEmpty) {
      throw TomCloudCredentialException(
        'cloud_credentials.azure.federated_token_unreadable',
        'The federated token file $tokenFile is empty.',
        isTransient: false,
        parameters: {'file': tokenFile},
      );
    }
    return text;
  }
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
  /// [clientId] defaults to `AZURE_CLIENT_ID` in [environment]: on AKS the
  /// user-assigned identity it names, rather than the node pool's identity
  /// every pod on the node could use. [endpoint] and [identityHeader] default
  /// to the App Service variables when they are set, and to the instance
  /// metadata endpoint otherwise.
  TomAzureManagedIdentityCredential({
    String? clientId,
    this.resource = tomAzureKeyVaultResource,
    Uri? endpoint,
    String? identityHeader,
    Map<String, String> environment = const {},
    DateTime Function()? clock,
  }) : clientId = clientId ?? _nonEmpty(environment['AZURE_CLIENT_ID']),
       identityHeader = identityHeader ?? environment['IDENTITY_HEADER'],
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

/// [value], or `null` when it is missing or empty.
String? _nonEmpty(String? value) =>
    value == null || value.isEmpty ? null : value;

/// [uri] with a trailing slash, so a tenant path resolves below it.
Uri _withTrailingSlash(Uri uri) =>
    uri.path.endsWith('/') ? uri : uri.replace(path: '${uri.path}/');
