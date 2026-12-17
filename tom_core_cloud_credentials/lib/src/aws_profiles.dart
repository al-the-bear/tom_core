// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// AWS's shared configuration files — `~/.aws/credentials` and
/// `~/.aws/config` — read into credential sources.
///
/// What a profile can be:
///
/// - **static keys** — `aws_access_key_id`, `aws_secret_access_key`,
///   optionally `aws_session_token`;
/// - **an assumed role** — `role_arn` with `source_profile` (whose
///   credentials assume it; chains are followed, a cycle refused),
///   `external_id`, `role_session_name`, `duration_seconds`;
/// - **a web identity** — `role_arn` with `web_identity_token_file`.
///
/// Not supported, and refused by name (`cloud_credentials.aws_profile.unsupported`):
/// IAM Identity Center (`sso_*`, `sso_session`), `credential_process` and
/// `credential_source`. Those profiles need the SSO token cache and portal
/// API, or running a program; a deployment that uses them resolves the
/// credentials elsewhere and hands them in as static keys.
library;

import 'package:http/http.dart' as http;

import 'aws_sts.dart';
import 'aws_v4_signer.dart';
import 'cloud_credential_exception.dart';
import 'io_files.dart';

/// One profile's settings, the credentials file's and the config file's
/// merged (the credentials file wins).
class TomAwsProfile {
  /// The profile [name] with [settings].
  const TomAwsProfile(this.name, this.settings);

  /// The profile's name.
  final String name;

  /// Its settings, keys in lower case.
  final Map<String, String> settings;

  /// The setting [key], or `null` when absent or empty.
  String? operator [](String key) {
    final value = settings[key];
    return value == null || value.isEmpty ? null : value;
  }

  /// The region, or `null`.
  String? get region => this['region'];
}

/// The profiles of AWS's shared files.
///
/// Failures are [TomCloudCredentialException]s, permanent:
/// `cloud_credentials.aws_profile.unknown` (no such profile),
/// `.incomplete` (neither keys nor a role), `.cycle` (`source_profile`
/// leads back), `.unsupported` (SSO, `credential_process`,
/// `credential_source`).
class TomAwsProfiles {
  /// The profiles in [credentialsFile] and [configFile] (their texts; either
  /// may be empty).
  factory TomAwsProfiles.parse({
    String credentialsFile = '',
    String configFile = '',
  }) {
    final profiles = <String, Map<String, String>>{};
    void merge(String text, {required bool config}) {
      for (final MapEntry(key: section, value: settings) in _ini(
        text,
      ).entries) {
        var name = section;
        if (config) {
          if (name.startsWith('profile ')) {
            name = name.substring('profile '.length).trim();
          } else if (name != 'default') {
            continue; // sso-session and services sections
          }
        }
        final into = profiles.putIfAbsent(name, () => {});
        for (final e in settings.entries) {
          // The credentials file wins: it is merged last.
          into[e.key] = e.value;
        }
      }
    }

    merge(configFile, config: true);
    merge(credentialsFile, config: false);
    return TomAwsProfiles._({
      for (final e in profiles.entries) e.key: TomAwsProfile(e.key, e.value),
    });
  }

  TomAwsProfiles._(this.profiles);

  /// The profiles by name.
  final Map<String, TomAwsProfile> profiles;

  /// The profile named in [environment]: `AWS_PROFILE`, else `default`.
  static String profileNameOf(Map<String, String> environment) {
    final name = environment['AWS_PROFILE'] ?? '';
    return name.isEmpty ? 'default' : name;
  }

  /// The credentials of profile [name] as a source.
  ///
  /// Static keys are answered as they are; an assumed role or a web
  /// identity is a [TomAwsAssumedRoleCredentials] or
  /// [TomAwsWebIdentityCredentials], renewed five minutes before expiry, its
  /// STS client in the profile's region. [readFile] reads a web identity
  /// token file (default: from disk).
  TomAwsCredentialsSource source(
    String name, {
    http.Client? httpClient,
    Future<String> Function(String path)? readFile,
    DateTime Function()? clock,
  }) => _source(name, {}, httpClient, readFile ?? tomReadTextFile, clock);

  TomAwsCredentialsSource _source(
    String name,
    Set<String> seen,
    http.Client? httpClient,
    Future<String> Function(String path) readFile,
    DateTime Function()? clock,
  ) {
    if (!seen.add(name)) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_profile.cycle',
        'The profile $name is its own source_profile, through '
            '${seen.join(' → ')}.',
        isTransient: false,
        parameters: {'profile': name},
      );
    }
    final profile = profiles[name];
    if (profile == null) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_profile.unknown',
        'The AWS files hold no profile $name.',
        isTransient: false,
        parameters: {'profile': name},
      );
    }
    final unsupported = [
      for (final key in profile.settings.keys)
        if (key.startsWith('sso_') ||
            key == 'credential_process' ||
            key == 'credential_source')
          key,
    ];
    if (unsupported.isNotEmpty) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_profile.unsupported',
        'The profile $name uses ${unsupported.join(', ')}, which this '
            'package does not read (IAM Identity Center and '
            'credential_process are not supported).',
        isTransient: false,
        parameters: {'profile': name, 'settings': unsupported.join(',')},
      );
    }
    final role = profile['role_arn'];
    final region = profile.region ?? 'us-east-1';
    final duration = int.tryParse(profile['duration_seconds'] ?? '') ?? 3600;
    final session = tomAwsSessionName(
      profile['role_session_name'] ?? 'tom-profile-$name',
    );
    if (role != null) {
      final sts = TomAwsSts(
        region: region,
        httpClient: httpClient,
        clock: clock,
      );
      final tokenFile = profile['web_identity_token_file'];
      if (tokenFile != null) {
        return TomAwsWebIdentityCredentials(
          token: () async => (await readFile(tokenFile)).trim(),
          roleArn: role,
          sessionName: session,
          sts: sts,
          durationSeconds: duration,
          clock: clock,
        ).source;
      }
      final sourceProfile = profile['source_profile'];
      if (sourceProfile == null) {
        throw TomCloudCredentialException(
          'cloud_credentials.aws_profile.incomplete',
          'The profile $name names role_arn but neither source_profile nor '
              'web_identity_token_file.',
          isTransient: false,
          parameters: {'profile': name},
        );
      }
      return TomAwsAssumedRoleCredentials(
        baseCredentials: _source(
          sourceProfile,
          seen,
          httpClient,
          readFile,
          clock,
        ),
        roleArn: role,
        sessionName: session,
        externalId: profile['external_id'],
        durationSeconds: duration,
        sts: sts,
        clock: clock,
      ).source;
    }
    final id = profile['aws_access_key_id'];
    final secret = profile['aws_secret_access_key'];
    if (id == null || secret == null) {
      throw TomCloudCredentialException(
        'cloud_credentials.aws_profile.incomplete',
        'The profile $name holds neither keys nor a role.',
        isTransient: false,
        parameters: {'profile': name},
      );
    }
    final credentials = TomAwsCredentials(
      accessKeyId: id,
      secretAccessKey: secret,
      sessionToken: profile['aws_session_token'],
    );
    return () async => credentials;
  }

  /// The sections of the INI [text]: name → key (lower case) → value.
  static Map<String, Map<String, String>> _ini(String text) {
    final sections = <String, Map<String, String>>{};
    Map<String, String>? current;
    String? lastKey;
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trimRight();
      final trimmed = line.trim();
      if (trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          trimmed.startsWith(';')) {
        continue;
      }
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        final name = trimmed.substring(1, trimmed.length - 1).trim();
        current = sections.putIfAbsent(name, () => {});
        lastKey = null;
        continue;
      }
      if (current == null) continue;
      // An indented line continues a nested block (`s3 =` + `  key = v`):
      // kept out of the profile's own settings.
      if (line.startsWith(' ') || line.startsWith('\t')) {
        if (lastKey != null) current[lastKey] = '';
        continue;
      }
      final eq = trimmed.indexOf('=');
      if (eq <= 0) continue;
      lastKey = trimmed.substring(0, eq).trim().toLowerCase();
      current[lastKey] = trimmed.substring(eq + 1).trim();
    }
    return sections;
  }
}
