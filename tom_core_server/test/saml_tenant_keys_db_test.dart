/// A tenant's SAML keys in its tenant key store — the identity-provider
/// signing key and the service-provider key — with the roll-over's overlap,
/// and the applications' encryption keys in their system table: against
/// MariaDB or PostgreSQL.
@Tags(['db'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart' as pc;
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:xml/xml.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/saml_metadata_schema.dart';
import 'fixtures/saml_test_idp.dart';
import 'fixtures/test_database.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

const _acsUrl = 'https://app.example.test/saml/acs';
const _spEntityId = 'https://app.example.test/saml';
final _now = DateTime.utc(2026, 10, 13, 9, 30);

TomSamlProviderConfig _provider() =>
    TomSamlProviderConfig.fromMap('corporate', {
      'issuer': 'https://idp.example.test/saml',
      'ssoUrl': 'https://idp.example.test/saml/sso',
      'idpCertificates': [samlFixture('idp_cert.pem')],
      'spEntityId': _spEntityId,
      'acsUrl': _acsUrl,
      'redirectUri': 'https://app.example.test/sso/callback',
    });

/// The certificates [metadata] publishes for [use].
List<String> _certificates(String metadata, String use) => [
  for (final descriptor in XmlDocument.parse(
    metadata,
  ).findAllElements('KeyDescriptor', namespaceUri: '*'))
    if (descriptor.getAttribute('use') == use)
      descriptor
          .findAllElements('X509Certificate', namespaceUri: '*')
          .single
          .innerText,
];

/// An assertion `_req1` as a document of its own.
XmlDocument _assertion() => XmlDocument.parse(
  TomExclusiveCanonicalizer.canonicalize(
    SamlTestIdp.assertionOf(
      SamlTestIdp().response(
        requestId: '_req1',
        acsUrl: _acsUrl,
        audience: _spEntityId,
        now: _now,
      ),
    ),
  ),
);

/// Whether [assertion] verifies against the certificates [metadata] lists —
/// what a service provider holding the tenant's metadata does.
bool _verifiesAgainst(XmlDocument assertion, String metadata) {
  try {
    TomXmlSignatureVerifier([
      for (final certificate in _certificates(metadata, 'signing'))
        TomSamlCertificates.publicKeyOf('tenant', certificate),
    ]).verify(assertion.rootElement, assertion);
    return true;
  } on TomSamlException {
    return false;
  }
}

/// An assertion encrypted to [certificate], as an identity provider holding
/// the tenant's service-provider metadata encrypts it.
XmlElement _encryptedTo(String certificate) =>
    TomXmlEncryption.encryptAssertion(
      _assertion().rootElement.copy(),
      TomSamlCertificates.publicKeyOf('idp', certificate),
    );

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  group('TomSamlTenantKeys (DB-backed)', () {
    late TomDataSourceInfo base;
    late TomTenancy tenancy;
    late Directory root;
    late TomTenantKeys keys;
    late TomSamlTenantKeys saml;
    final database = TestDatabase.databaseName;
    final schemas = ['${database}_skglobex', '${database}_skacme'];

    Future<T> inTenant<T>(String tenant, Future<T> Function() body) =>
        tenancy.runFor(tenant, body);

    final identityProvider = TomSamlIdentityProvider();
    TomOidcIssuer issuerOf(String tenant) => TomOidcIssuer(
      tenant: tenant,
      segment: tenant,
      issuer: 'https://id.example.test/t/$tenant',
    );

    Future<String> idpMetadata(String tenant) => inTenant(
      tenant,
      () async =>
          (await identityProvider.metadata(issuerOf(tenant)))!.toXmlString(),
    );

    Future<XmlDocument> signedBy(String tenant) => inTenant(tenant, () async {
      final assertion = _assertion();
      await saml.signAsIdentityProvider(assertion.rootElement);
      return assertion;
    });

    final flow = TomSamlFlow(
      providers: TomSamlProviders({'corporate': _provider()}),
      stateStore: TomOAuthMemoryStateStore(),
    );

    Future<String> spMetadata(String tenant) =>
        inTenant(tenant, () => flow.metadataFor('corporate'));

    Future<List<pc.RSAPrivateKey>> decryptionKeys(String tenant) =>
        inTenant(tenant, () => TomSamlFlow.decryptionKeysFor(_provider()));

    setUpAll(() async {
      if (!reachable) return;
      initializeReflection();
      base = await TestDatabase.register();
      for (final schema in schemas) {
        await TestDatabase.dropSchema(base.datasource, schema);
      }
      await TomDataSourceInfo.initializeDatasourceInfo(<String, dynamic>{
        'main': TestDatabase.datasourceConfig[TestDatabase.datasourceName],
      });
      final dialect = (base.datasource as TomSqlDatasource).sqlDialect;
      root = Directory.systemTemp.createTempSync('tom_saml_tenant_keys_');
      File(p.join(root.path, 'tenant', 'default', 'main', '[1]-keys.sql'))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '-- tom:expand\n'
          '${dialect.translateCanonicalScript(TomTenantSigningKey.createTableSql)};',
        );
      await TomFieldEncryption.install(
        TomFieldKeyring(
          store: TomMemoryDataKeyStore(),
          keys: [TomAesKeyEncryptionKey('kek-1', List.filled(32, 1))],
        ),
      );
      final compromised = TomSqlCompromisedKeys(base.datasource);
      await base.datasource.executeCommand(
        'DROP TABLE IF EXISTS $defaultCompromisedKeyTable',
      );
      tenancy = TomTenancy(
        types: [
          TomTenantType(
            'default',
            migrations: p.join(root.path, 'tenant', 'default'),
          ),
        ],
        tenants: [
          TomTenant('skacme'),
          TomTenant('skglobex', isolation: TomTenantIsolation.schema),
        ],
        datasources: {'main'},
        createSchemas: true,
        registry: TomMemoryTenantRegistry(),
      );
      await TomTenancy.install(tenancy);
      for (final tenant in ['skacme', 'skglobex']) {
        await tenancy.migrateTenant(tenant);
      }
      keys = TomTenantKeys(
        TomTenantSigningKeyRepository(),
        compromised: compromised,
      );
      saml = TomSamlTenantKeys(keys);
      TomSamlTenantKeys.install(saml);
      for (final tenant in ['skacme', 'skglobex']) {
        await inTenant(tenant, () async {
          await saml.generateKey(
            TomTenantKeyPurpose.samlSigning,
            activate: true,
          );
          await saml.generateKey(
            TomTenantKeyPurpose.samlServiceProvider,
            activate: true,
          );
        });
      }
      addTearDown(() async {
        TomSamlTenantKeys.reset();
        TomFieldEncryption.reset();
        await TomTenancy.reset();
        for (final schema in schemas) {
          await TestDatabase.dropSchema(base.datasource, schema);
        }
        root.deleteSync(recursive: true);
      });
    });

    tearDownAll(() async {
      if (reachable) await TestDatabase.reset();
    });

    test('SK-1: the identity-provider key signs from the store, and what it '
        'signs verifies against the tenant\'s metadata only', () async {
      final acme = await signedBy('skacme');
      final acmeMetadata = await idpMetadata('skacme');
      expect(_certificates(acmeMetadata, 'signing'), hasLength(1));
      expect(_verifiesAgainst(acme, acmeMetadata), isTrue);
      expect(_verifiesAgainst(acme, await idpMetadata('skglobex')), isFalse);
      final keyInfo = acme
          .findAllElements('X509Certificate', namespaceUri: '*')
          .single
          .innerText;
      expect(keyInfo, _certificates(acmeMetadata, 'signing').single);
      expect(
        TomSamlCertificates.publicKeyOf('acme', keyInfo).modulus,
        isNotNull,
        reason: 'the published certificate is a readable X.509 certificate',
      );
    });

    test('SK-2: the service-provider key signs the authentication request and '
        'decrypts an assertion encrypted to its certificate', () async {
      final metadata = await spMetadata('skacme');
      final certificate = _certificates(metadata, 'signing').single;
      expect(_certificates(metadata, 'encryption'), [certificate]);
      expect(metadata, contains('AuthnRequestsSigned="true"'));

      final begun = await inTenant(
        'skacme',
        () => flow.beginAuthorization(
          TomOAuthAuthorizationRequest(providerId: 'corporate'),
        ),
      );
      final query = Uri.parse(begun.authorizationUri).query;
      final at = query.indexOf('&Signature=');
      final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
        ..init(
          false,
          pc.PublicKeyParameter<pc.RSAPublicKey>(
            TomSamlCertificates.publicKeyOf('sp', certificate),
          ),
        );
      expect(
        signer.verifySignature(
          Uint8List.fromList(utf8.encode(query.substring(0, at))),
          pc.RSASignature(
            base64.decode(
              Uri.decodeQueryComponent(
                query.substring(at + '&Signature='.length),
              ),
            ),
          ),
        ),
        isTrue,
      );

      final decrypted = TomXmlEncryption.decryptAssertion(
        _encryptedTo(certificate),
        await decryptionKeys('skacme'),
      );
      expect(
        decrypted.findAllElements('NameID', namespaceUri: '*').single.innerText,
        'alice',
      );
      expect(
        () async => TomXmlEncryption.decryptAssertion(
          _encryptedTo(certificate),
          await decryptionKeys('skglobex'),
        ),
        _throwsKey('saml.encryption.undecryptable'),
        reason: 'another tenant\'s key does not open it',
      );
    });

    test(
      'SK-3b: the metadata is signed by the active key, valid against the '
      'SAML metadata schema, and a compromised key leaves it at once',
      () async {
        await inTenant(
          'skglobex',
          () => saml.generateKey(TomTenantKeyPurpose.samlSigning),
        );
        final metadata = await idpMetadata('skglobex');
        final document = XmlDocument.parse(metadata);
        final listed = _certificates(metadata, 'signing');
        expect(listed, hasLength(2));
        TomXmlSignatureVerifier([
          for (final certificate in listed)
            TomSamlCertificates.verificationKeyOf('tenant', certificate),
        ]).verifyMessage(document);
        final schemaReason = await xmlSchemaSkipReason();
        if (schemaReason == null) {
          expect(await validateMetadataSchema(metadata), isEmpty);
        } else {
          markTestSkipped(schemaReason);
        }

        final next = await inTenant('skglobex', () async {
          return (await saml.identityProviderKeys())
              .singleWhere((key) => key.info.state == TomTenantKeyState.next)
              .info
              .keyId;
        });
        await keys.compromised.mark(next, reason: 'SK-3b');
        final after = _certificates(await idpMetadata('skglobex'), 'signing');
        expect(after, hasLength(1));
        expect(listed, contains(after.single));
      },
    );

    test(
      'SK-3: an identity-provider roll-over publishes both certificates, '
      'an assertion under either verifies, then the old one is withdrawn',
      () async {
        final before = await signedBy('skacme');
        await inTenant(
          'skacme',
          () => saml.generateKey(TomTenantKeyPurpose.samlSigning),
        );
        var metadata = await idpMetadata('skacme');
        expect(_certificates(metadata, 'signing'), hasLength(2));
        expect(_verifiesAgainst(before, metadata), isTrue);

        await inTenant(
          'skacme',
          () => keys.rotateTenantKey(purpose: TomTenantKeyPurpose.samlSigning),
        );
        final after = await signedBy('skacme');
        metadata = await idpMetadata('skacme');
        expect(_certificates(metadata, 'signing'), hasLength(2));
        expect(_verifiesAgainst(before, metadata), isTrue);
        expect(_verifiesAgainst(after, metadata), isTrue);
        expect(
          after
              .findAllElements('X509Certificate', namespaceUri: '*')
              .single
              .innerText,
          isNot(
            before
                .findAllElements('X509Certificate', namespaceUri: '*')
                .single
                .innerText,
          ),
        );

        final withdrawn = await inTenant(
          'skacme',
          () => keys.withdrawRetiredKeys(
            purpose: TomTenantKeyPurpose.samlSigning,
          ),
        );
        expect(withdrawn, hasLength(1));
        metadata = await idpMetadata('skacme');
        expect(_certificates(metadata, 'signing'), hasLength(1));
        expect(_verifiesAgainst(after, metadata), isTrue);
        expect(_verifiesAgainst(before, metadata), isFalse);
      },
    );

    test('SK-4: a service-provider roll-over publishes both certificates, an '
        'assertion encrypted to either decrypts, then the old one is '
        'withdrawn', () async {
      final old = _certificates(
        await spMetadata('skglobex'),
        'encryption',
      ).single;
      await inTenant(
        'skglobex',
        () => saml.generateKey(TomTenantKeyPurpose.samlServiceProvider),
      );
      var metadata = await spMetadata('skglobex');
      final both = _certificates(metadata, 'encryption');
      expect(both, hasLength(2));
      expect(_certificates(metadata, 'signing'), unorderedEquals(both));
      final next = both.firstWhere((c) => c != old);
      for (final certificate in both) {
        TomXmlEncryption.decryptAssertion(
          _encryptedTo(certificate),
          await decryptionKeys('skglobex'),
        );
      }

      await inTenant(
        'skglobex',
        () => keys.rotateTenantKey(
          purpose: TomTenantKeyPurpose.samlServiceProvider,
        ),
      );
      final active = await inTenant(
        'skglobex',
        () => saml.serviceProviderKey(),
      );
      expect(active!.certificate, next);
      for (final certificate in [old, next]) {
        TomXmlEncryption.decryptAssertion(
          _encryptedTo(certificate),
          await decryptionKeys('skglobex'),
        );
      }

      await inTenant(
        'skglobex',
        () => keys.withdrawRetiredKeys(
          purpose: TomTenantKeyPurpose.samlServiceProvider,
        ),
      );
      metadata = await spMetadata('skglobex');
      expect(_certificates(metadata, 'encryption'), [next]);
      final remaining = await decryptionKeys('skglobex');
      expect(
        () => TomXmlEncryption.decryptAssertion(_encryptedTo(old), remaining),
        _throwsKey('saml.encryption.undecryptable'),
      );
    });

    test(
      'SK-5: the applications\' encryption keys in their system table',
      () async {
        final store = TomSqlApplicationEncryptionKeys(base.datasource);
        await base.datasource.executeCommand(
          'DROP TABLE IF EXISTS $defaultApplicationEncryptionKeyTable',
        );
        final key = TomJwtSigningKey.privatePem(
          File('test/fixtures/jwt/rsa_a_private.pem').readAsStringSync(),
          TomJwtAlgorithm.rs256,
        );
        await store.register('console', key.publicKey.jwk!);
        final read = await store.keyFor('console');
        expect(read!.keyId, key.keyId);
        expect(
          read.publicKey.modulus,
          TomJwe.publicKeyOfJwk(key.publicKey.jwk!).modulus,
        );
        final replacement = TomJwtSigningKey.privatePem(
          File('test/fixtures/jwt/rsa_b_private.pem').readAsStringSync(),
          TomJwtAlgorithm.rs256,
        );
        await store.register('console', replacement.publicKey.jwk!);
        expect((await store.keyFor('console'))!.keyId, replacement.keyId);
        expect(await store.keyFor('portal'), isNull);
        await store.remove('console');
        expect(await store.keyFor('console'), isNull);
      },
    );
  }, skip: skipReason);
}
