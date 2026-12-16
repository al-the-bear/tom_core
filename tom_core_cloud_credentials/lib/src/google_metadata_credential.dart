// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The access token of the service account a process runs as in Google
/// Cloud — a Compute Engine instance's, a GKE workload identity's or a Cloud
/// Run service's — from the metadata server, with no key file anywhere.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'cloud_credential_exception.dart';
import 'google_service_account_credential.dart';

/// The access token of the service account this process runs as in Google
/// Cloud, from the metadata server.
///
/// The metadata server is `metadata.google.internal`, or the host the
/// standard `GCE_METADATA_HOST` variable names (an emulator, a test). Tokens
/// are cached until a minute before they expire, so a client asks [token]
/// before each request.
class TomGoogleMetadataCredential {
  /// The token of [serviceAccount] (`default`: the one the workload runs as),
  /// from the metadata server [environment] names, else
  /// [defaultMetadataHost].
  TomGoogleMetadataCredential({
    this.serviceAccount = 'default',
    Map<String, String> environment = const {},
    http.Client? httpClient,
    DateTime Function()? clock,
  }) : host = (environment['GCE_METADATA_HOST'] ?? '').isNotEmpty
           ? environment['GCE_METADATA_HOST']!
           : defaultMetadataHost,
       _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _clock = clock ?? DateTime.now;

  /// The metadata server's host.
  static const String defaultMetadataHost = 'metadata.google.internal';

  /// How long before its expiry a cached token is fetched again.
  static const Duration renewBefore = Duration(minutes: 1);

  /// The service account asked for.
  final String serviceAccount;

  /// The metadata server's host (with a port, when one is named).
  final String host;

  final http.Client _http;
  final bool _ownsClient;
  final DateTime Function() _clock;

  String? _token;
  DateTime? _expires;

  /// The current access token, fetched when none is cached or it is about
  /// to expire.
  ///
  /// Throws [TomCloudCredentialException]: transient under
  /// `cloud_credentials.gcp_metadata.unreachable` when the metadata server
  /// cannot be reached (not running in Google Cloud?); under
  /// `cloud_credentials.gcp_metadata.refused` when it answers with an error
  /// status; under `cloud_credentials.gcp_metadata.malformed` when its answer
  /// carries no token.
  Future<String> token() async {
    final held = _token;
    final expires = _expires;
    if (held != null &&
        expires != null &&
        _clock().isBefore(expires.subtract(renewBefore))) {
      return held;
    }
    final uri = Uri.parse(
      'http://$host/computeMetadata/v1/instance/service-accounts/'
      '$serviceAccount/token',
    );
    final http.Response response;
    try {
      response = await _http
          .get(uri, headers: const {'Metadata-Flavor': 'Google'})
          .timeout(const Duration(seconds: 5));
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.gcp_metadata.unreachable',
        'The metadata server at $host cannot be reached: not running in '
            'Google Cloud with a service account?',
        isTransient: true,
        parameters: {'host': host},
        rootException: e,
      );
    }
    if (response.statusCode != 200) {
      throw TomCloudCredentialException(
        'cloud_credentials.gcp_metadata.refused',
        'The metadata server answered ${response.statusCode} for a token.',
        isTransient: TomGoogleServiceAccountCredential.isTransientHttpStatus(
          response.statusCode,
        ),
        statusCode: response.statusCode,
        parameters: {'host': host},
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
        'cloud_credentials.gcp_metadata.malformed',
        'The metadata server answered no access token.',
        isTransient: false,
        parameters: {'host': host},
      );
    }
    final seconds = json is Map && json['expires_in'] is num
        ? (json['expires_in'] as num).toInt()
        : 300;
    _token = token;
    _expires = _clock().add(Duration(seconds: seconds));
    return token;
  }

  /// This as a token source (`Future<String> Function()`).
  Future<String> Function() get source => token;

  /// Releases the HTTP client this made.
  void close() {
    if (_ownsClient) _http.close();
  }
}
