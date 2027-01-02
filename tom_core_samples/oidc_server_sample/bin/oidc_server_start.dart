/// Starts the OpenID Connect authorization server sample against the
/// database the environment names (`OIDC_DB_ENGINE` and friends, see
/// `OidcSampleDatabase`) on `OIDC_SAMPLE_PORT` (default 8095), its issuers
/// under `OIDC_SAMPLE_PUBLIC_URL` (default `http://localhost:<port>`), and
/// prints each tenant's issuer and the clients. Run it from the package root, the
/// database up:
///
/// ```sh
/// docker compose up -d --wait mariadb
/// dart run bin/oidc_server_start.dart
/// ```
///
/// This file is also the reflection root (`buildkit.yaml`); regenerate with
/// `buildkit :reflectiongenerator` after changing a reflected shape.
library;

import 'dart:async';
import 'dart:io';

import 'package:oidc_server_sample/oidc_server_sample.dart';

import 'oidc_server_start.reflection.dart';

Future<void> main() async {
  initializeReflection();
  final sample = OidcServerSample(OidcSampleDatabase.fromEnvironment());
  final port = int.parse(Platform.environment['OIDC_SAMPLE_PORT'] ?? '8095');
  await sample.start(
    host: '0.0.0.0',
    port: port,
    publicUrl: Platform.environment['OIDC_SAMPLE_PUBLIC_URL'],
  );
  stdout.writeln('OpenID Connect authorization server sample on port $port');
  for (final tenant in OidcSampleSettings.tenants) {
    final issuer = sample.issuerOf(tenant.id);
    stdout
      ..writeln('  tenant ${tenant.id}: issuer $issuer')
      ..writeln('    discovery $issuer/.well-known/openid-configuration');
  }
  stdout
    ..writeln(
      '  clients: ${OidcSampleSettings.confidentialClient} '
      '(secret ${OidcSampleSettings.confidentialSecret}), '
      '${OidcSampleSettings.publicClient} (public, PKCE)',
    )
    ..writeln('  user: ${OidcSampleSettings.user}, signed in at every request')
    ..writeln('Ctrl-C stops it.');
  final stopped = Completer<void>();
  ProcessSignal.sigint.watch().first.then((_) => stopped.complete());
  await stopped.future;
  await sample.stop();
  exit(0);
}
