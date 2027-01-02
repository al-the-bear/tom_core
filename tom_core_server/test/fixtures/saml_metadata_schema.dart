/// Validates SAML metadata against the OASIS SAML 2.0 metadata schema with
/// `xmllint --schema --nonet`, over the schemas in `test/fixtures/saml_schema/`
/// (their `README.md` names the sources).
library;

import 'dart:convert';
import 'dart:io';

/// The metadata schema, with its imports beside it.
const String samlMetadataSchema =
    'test/fixtures/saml_schema/saml-schema-metadata-2.0.xsd';

/// Why schema validation cannot run here — `xmllint` is not on the path — or
/// `null` when it can.
Future<String?> xmlSchemaSkipReason() async {
  try {
    final result = await Process.run('xmllint', ['--version']);
    return result.exitCode == 0
        ? null
        : 'xmllint --version exited ${result.exitCode}';
  } on ProcessException {
    return 'xmllint is not installed (libxml2); the metadata schema check '
        'needs it';
  }
}

/// The schema errors of [xml] as xmllint reports them, or `''` when it
/// validates.
Future<String> validateMetadataSchema(String xml) async {
  final process = await Process.start('xmllint', [
    '--noout',
    '--nonet',
    '--schema',
    samlMetadataSchema,
    '-',
  ]);
  process.stdin.add(utf8.encode(xml));
  await process.stdin.close();
  final errors = await process.stderr.transform(utf8.decoder).join();
  await process.stdout.drain<void>();
  final code = await process.exitCode;
  return code == 0 ? '' : errors;
}
