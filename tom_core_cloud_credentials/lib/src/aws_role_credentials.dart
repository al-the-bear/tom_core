// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The credentials of the role a process runs under in AWS: an ECS task's or
/// an EKS Pod Identity's (the container credential endpoint,
/// `AWS_CONTAINER_CREDENTIALS_RELATIVE_URI` or
/// `AWS_CONTAINER_CREDENTIALS_FULL_URI`, with the authorization token
/// `AWS_CONTAINER_AUTHORIZATION_TOKEN` or, Pod Identity's, the file
/// `AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE`) or an EC2 instance's (the
/// instance metadata service, IMDSv2 with its session token). Temporary
/// credentials, cached until five minutes before they expire, so a signer
/// asks [TomAwsRoleCredentials.current] before each request and the source
/// is asked again only when they run out.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'aws_v4_signer.dart';
import 'cloud_credential_exception.dart';
import 'io_files.dart';

/// The credentials of the AWS role this process runs under.
class TomAwsRoleCredentials {
  /// Credentials from the container endpoint when [environment] names one,
  /// else from the instance metadata service at [metadataEndpoint].
  TomAwsRoleCredentials({
    Map<String, String> environment = const {},
    http.Client? client,
    Uri? metadataEndpoint,
    Uri? containerEndpoint,
    DateTime Function()? clock,
    Future<String> Function(String path)? readFile,
  }) : _environment = environment,
       _readFile = readFile ?? tomReadTextFile,
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _metadata = metadataEndpoint ?? defaultMetadataEndpoint,
       _container = containerEndpoint ?? defaultContainerEndpoint,
       _clock = clock ?? DateTime.now;

  /// The instance metadata service.
  static final Uri defaultMetadataEndpoint = Uri.parse(
    'http://169.254.169.254',
  );

  /// The ECS container credential endpoint a relative URI is joined to.
  static final Uri defaultContainerEndpoint = Uri.parse('http://169.254.170.2');

  /// How long before their expiry cached credentials are renewed.
  static const Duration renewBefore = Duration(minutes: 5);

  final Map<String, String> _environment;
  final http.Client _client;
  final bool _ownsClient;
  final Uri _metadata;
  final Uri _container;
  final DateTime Function() _clock;
  final Future<String> Function(String path) _readFile;

  TomAwsCredentials? _held;
  DateTime? _expires;

  /// Whether [environment] names a container credential endpoint.
  static bool inContainer(Map<String, String> environment) =>
      (environment['AWS_CONTAINER_CREDENTIALS_RELATIVE_URI'] ?? '')
          .isNotEmpty ||
      (environment['AWS_CONTAINER_CREDENTIALS_FULL_URI'] ?? '').isNotEmpty;

  /// The credentials now: the cached ones until [renewBefore] their expiry,
  /// else fetched again. Throws [TomCloudCredentialException]
  /// (`cloud_credentials.aws_role.*`).
  Future<TomAwsCredentials> current() async {
    final held = _held;
    final expires = _expires;
    if (held != null &&
        (expires == null ||
            _clock().toUtc().isBefore(expires.subtract(renewBefore)))) {
      return held;
    }
    final json = inContainer(_environment)
        ? await _fromContainer()
        : await _fromInstance();
    final id = json['AccessKeyId'];
    final secret = json['SecretAccessKey'];
    final token = json['Token'];
    if (id is! String || secret is! String) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_role.malformed',
        'The role credentials carry no key.',
        isTransient: false,
      );
    }
    _held = TomAwsCredentials(
      accessKeyId: id,
      secretAccessKey: secret,
      sessionToken: token is String ? token : null,
    );
    _expires = DateTime.tryParse('${json['Expiration']}')?.toUtc();
    return _held!;
  }

  /// This as a [TomAwsCredentialsSource].
  TomAwsCredentialsSource get source => current;

  Future<Map<String, Object?>> _fromContainer() async {
    final full = _environment['AWS_CONTAINER_CREDENTIALS_FULL_URI'] ?? '';
    final uri = full.isNotEmpty
        ? Uri.parse(full)
        : _container.resolve(
            _environment['AWS_CONTAINER_CREDENTIALS_RELATIVE_URI']!,
          );
    // Pod Identity mounts a rotating token file; ECS may pass the token.
    final tokenFile =
        _environment['AWS_CONTAINER_AUTHORIZATION_TOKEN_FILE'] ?? '';
    String? token = _environment['AWS_CONTAINER_AUTHORIZATION_TOKEN'];
    if (tokenFile.isNotEmpty) {
      try {
        token = (await _readFile(tokenFile)).trim();
      } on Object catch (e) {
        throw TomCloudCredentialException(
          'cloud_credentials.aws_role.no_token',
          'The container authorization token file $tokenFile cannot be '
              'read.',
          isTransient: false,
          rootException: e,
        );
      }
    }
    final response = await _request(
      () => _client.get(
        uri,
        headers: {
          if (token != null && token.isNotEmpty) 'authorization': token,
        },
      ),
      'container',
    );
    return _json(response, 'container');
  }

  Future<Map<String, Object?>> _fromInstance() async {
    // IMDSv2: a session token first, then every read under it.
    final tokenResponse = await _request(
      () => _client.put(
        _metadata.replace(path: '/latest/api/token'),
        headers: {'x-aws-ec2-metadata-token-ttl-seconds': '21600'},
      ),
      'instance',
    );
    final headers = {'x-aws-ec2-metadata-token': tokenResponse.body.trim()};
    final roles = await _request(
      () => _client.get(
        _metadata.replace(path: '/latest/meta-data/iam/security-credentials/'),
        headers: headers,
      ),
      'instance',
    );
    final role = const LineSplitter()
        .convert(roles.body)
        .map((l) => l.trim())
        .firstWhere(
          (l) => l.isNotEmpty,
          orElse: () => throw TomCloudCredentialException(
            'cloud_credentials.aws_role.no_role',
            'The instance has no role attached.',
            isTransient: false,
          ),
        );
    final response = await _request(
      () => _client.get(
        _metadata.replace(
          path: '/latest/meta-data/iam/security-credentials/$role',
        ),
        headers: headers,
      ),
      'instance',
    );
    return _json(response, 'instance');
  }

  Future<http.Response> _request(
    Future<http.Response> Function() send,
    String where,
  ) async {
    final http.Response response;
    try {
      response = await send().timeout(const Duration(seconds: 5));
    } on Object catch (e) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_role.unreachable',
        'The $where credential endpoint cannot be reached: not running in '
            'AWS with a role?',
        isTransient: true,
        rootException: e,
      );
    }
    if (response.statusCode != 200) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_role.refused',
        'The $where credential endpoint answered ${response.statusCode}.',
        isTransient: response.statusCode >= 500,
        statusCode: response.statusCode,
      );
    }
    return response;
  }

  static Map<String, Object?> _json(http.Response response, String where) {
    try {
      return (jsonDecode(response.body) as Map).cast<String, Object?>();
    } on Object {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_role.malformed',
        'The $where credential endpoint answered no JSON.',
        isTransient: false,
      );
    }
  }

  /// Releases the HTTP client this made.
  void close() {
    if (_ownsClient) _client.close();
  }
}
