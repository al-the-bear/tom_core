/// The identity export into Tom UAM's JSON import format: a test application
/// with accounts (a hash written before tom_crypto's encoding fix and one
/// after it), resource grants, a share, an external identity, TOTP and
/// WebAuthn enrolments and preferences, in two tenants.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

/// Secret values seeded where the export must not look.
const _totpSecret = 'SECRET-TOTP-KEY-JBSWY3DPEHPK3PXP';
const _passkeySecret = 'PASSKEY-PRIVATE-MATERIAL';
const _apiKeySecret = 'HASHED-API-SECRET';

const _postFixSpec = 'Argon2;2id,13,2,65536,1,32;utf8-nfkc';
const _prePepperSpec = 'Argon2;2id,13,2,65536,1,32;utf8-nfkc;pepper=3';
const _preFixSpec = 'Argon2;2id,13,2,65536,1,32';

/// The test application's accounts hook: per tenant, paged.
class _Accounts implements TomIdentityExportAccounts {
  _Accounts(this.byTenant);

  final Map<String?, List<TomExportedAccount>> byTenant;
  final List<(String?, int, int)> calls = [];

  @override
  Future<TomExportedAccountPage> accounts({
    required String? tenant,
    required int offset,
    required int limit,
  }) async {
    calls.add((tenant, offset, limit));
    expect(TomTenantContext.currentId, tenant, reason: 'tenant in context');
    final all = byTenant[tenant] ?? const <TomExportedAccount>[];
    final page = all.skip(offset).take(limit).toList();
    return TomExportedAccountPage(page, hasMore: offset + limit < all.length);
  }
}

TomIdentityExport _export({DateTime? at, TomIdentityExportManifest? manifest}) {
  final accounts = _Accounts({
    null: [
      TomExportedAccount(
        principalId: 'u1',
        username: 'alice',
        email: 'alice@example.test',
        displayName: 'Alice',
        lastActivity: DateTime.utc(2026, 12, 1, 9),
        passwordHash: 'c2FsdDE\$0a1b2c',
        passwordSpec: _postFixSpec,
        roles: const [TomExportedRole('admin', organization: 'hq')],
        organizations: const ['hq'],
        groups: const ['staff'],
        category: 'employee',
      ),
      const TomExportedAccount(
        principalId: 'u2',
        username: 'bob',
        email: 'bob@example.test',
        passwordHash: 'c2FsdDI\$ffee',
        passwordSpec: _preFixSpec,
        roles: [TomExportedRole('member')],
      ),
      const TomExportedAccount(
        principalId: 'u3',
        username: 'carol',
        status: 'frozen',
        passwordHash: 'c2FsdDM\$aa',
        passwordSpec: _prePepperSpec,
        roles: [TomExportedRole('auditor')],
      ),
    ],
    'acme': [
      const TomExportedAccount(
        principalId: 'u1',
        username: 'dora',
        email: 'dora@acme.test',
        roles: [TomExportedRole('member')],
      ),
    ],
  });
  final now = DateTime.utc(2027, 1, 1, 12);
  final apiKeys = TomMemoryApiKeyStore();
  // The memory store writes synchronously; nothing to wait for.
  unawaited(
    apiKeys.saveAccount(
      const TomServiceAccount(id: 'sa-1', name: 'reporting', roles: ['api']),
    ),
  );
  unawaited(
    apiKeys.saveKey(
      TomApiKey(
        id: 'key-1',
        accountId: 'sa-1',
        secretHash: _apiKeySecret,
        label: 'nightly',
        createdAt: now,
      ),
    ),
  );
  return TomIdentityExport(
    application: 'todo',
    accounts: accounts,
    pageSize: 2,
    manifest: manifest,
    apiKeys: apiKeys,
    clock: () => at ?? now,
    source: TomMemoryIdentityExportSource(
      grants: [
        TomPrincipalResourceGrant(
          principalId: 'u1',
          resourceKey: 'todo.item.1',
          role: 'editor',
        ),
        TomPrincipalResourceGrant(
          principalId: 'u2',
          resourceKey: 'todo.item.2',
          role: 'viewer',
        ),
        TomPrincipalResourceGrant(
          tenantId: 'acme',
          principalId: 'u1',
          resourceKey: 'todo.item.9',
          role: 'editor',
        ),
      ],
      shares: [
        TomPrincipalDelegation(
          delegatorId: 'u1',
          delegateId: 'u2',
          mode: 'share',
          resourceKey: 'todo.project.7',
          role: 'viewer',
        ),
        TomPrincipalDelegation(
          delegatorId: 'u1',
          delegateId: 'u3',
          mode: 'share',
          resourceKey: 'todo.project.8',
          role: 'editor',
          revoked: true,
        ),
        TomPrincipalDelegation(
          delegatorId: 'u1',
          delegateId: 'u2',
          mode: 'absence',
          validTo: DateTime.utc(2027, 2, 1),
        ),
      ],
      links: [
        TomExternalIdentityLink(
          issuer: 'https://idp.example.test',
          subject: 'sub-bob',
          localUsername: 'bob',
          displayName: 'Bob B.',
          linkedAt: DateTime.utc(2026, 6, 1),
        ),
      ],
      enrolments: [
        TomUserTwoFactorEnrolment(
          principalId: 'u1',
          enrolmentId: 'e1',
          mechanism: 'totp',
          hint: 'phone',
          secretDataJson: jsonEncode({'secret': _totpSecret}),
        ),
        TomUserTwoFactorEnrolment(
          principalId: 'u1',
          enrolmentId: 'e2',
          mechanism: 'webauthn',
          hint: 'key',
          secretDataJson: jsonEncode({'credential': _passkeySecret}),
        ),
      ],
      userPreferences: [
        TomUserPreference(
          principalId: 'u1',
          preferenceKey: 'ui.theme',
          valueType: 'string',
          valueJson: '"dark"',
        ),
      ],
    ),
  );
}

/// Validates [documentJson] against the checked-in schema with Python's
/// `jsonschema` (on every fleet host); answers the errors.
Future<List<String>> _schemaErrors(String documentJson) async {
  final dir = Directory.systemTemp.createTempSync('tomidexp');
  addTearDown(() => dir.deleteSync(recursive: true));
  File('${dir.path}/schema.json').writeAsStringSync(identityExportSchemaJson);
  File('${dir.path}/doc.json').writeAsStringSync(documentJson);
  final result = await Process.run('python3', [
    '-I',
    '-c',
    '''
import json, sys, jsonschema
schema = json.load(open(sys.argv[1]))
doc = json.load(open(sys.argv[2]))
jsonschema.Draft202012Validator.check_schema(schema)
v = jsonschema.Draft202012Validator(schema, format_checker=jsonschema.FormatChecker())
for e in v.iter_errors(doc):
    print("/".join(str(p) for p in e.path), e.message)
''',
    '${dir.path}/schema.json',
    '${dir.path}/doc.json',
  ]);
  if (result.exitCode != 0) {
    fail('jsonschema could not run: ${result.stderr}');
  }
  return [
    for (final line in '${result.stdout}'.split('\n'))
      if (line.trim().isNotEmpty) line,
  ];
}

void main() {
  setUp(() {
    TomResourceRoleRegistry.registerAll({
      'editor': TomAuthState.full,
      'viewer': TomAuthState.read,
    });
  });

  test('IDX-01: the export validates against the published schema', () async {
    final result = await _export().render();
    expect(await _schemaErrors(result.json), isEmpty);
    final doc = jsonDecode(result.json) as Map;
    expect(doc['format'], 'tom-uam-identity-import');
    expect((doc['users'] as List), hasLength(3));
  });

  test(
    'IDX-02: a repeated export is byte-identical apart from exportedAt',
    () async {
      final first = await _export(at: DateTime.utc(2027, 1, 1, 12)).render();
      final second = await _export(at: DateTime.utc(2027, 1, 1, 13)).render();
      String withoutTime(String json) =>
          json.replaceAll(RegExp(r'"exportedAt": "[^"]*"'), '"exportedAt": ""');
      expect(first.json, isNot(second.json));
      expect(withoutTime(first.json), withoutTime(second.json));
    },
  );

  test(
    'IDX-03: no second-factor secret, API key or token is in the file',
    () async {
      final json = (await _export().render()).json;
      for (final secret in [_totpSecret, _passkeySecret, _apiKeySecret]) {
        expect(json, isNot(contains(secret)));
      }
      expect(json, isNot(contains('secret_data')));
      expect(json, isNot(contains('secretData')));
      expect(json, isNot(contains('secretHash')));
      expect(json.toLowerCase(), isNot(contains('"token')));
      final doc = jsonDecode(json) as Map;
      final alice = (doc['users'] as List).first as Map;
      expect(alice['secondFactorKinds'], ['totp', 'webauthn']);
    },
  );

  test('IDX-04: the hash is carried over with its scheme and encoding; '
      'an unstamped hash is marked codeUnits8', () async {
    final doc = jsonDecode((await _export().render()).json) as Map;
    final users = {
      for (final u in doc['users'] as List) (u as Map)['username']: u,
    };
    final alice = users['alice']!['password'] as Map;
    expect(alice['hash'], 'c2FsdDE\$0a1b2c');
    expect(alice['scheme'], 'Argon2;2id,13,2,65536,1,32');
    expect(alice['encoding'], 'utf8-nfkc');
    final bob = users['bob']!['password'] as Map;
    expect(bob['encoding'], 'codeUnits8', reason: 'written before the fix');
    final carol = users['carol']!['password'] as Map;
    expect(carol['pepperVersion'], 3);
    expect(users['carol']!['status'], 'frozen');
    expect((doc['summary'] as Map)['pepperedHashes'], 1);
  });

  test('IDX-05: grants — roles, resource grants at their level, the active '
      'share — and the rest of the records', () async {
    final doc = jsonDecode((await _export().render()).json) as Map;
    final grants = [for (final g in doc['grants'] as List) g as Map];
    expect(
      grants,
      containsAll([
        {
          'user': 'todo/default/u1',
          'kind': 'role',
          'organization': 'hq',
          'application': 'todo',
          'role': 'admin',
        },
        {
          'user': 'todo/default/u1',
          'kind': 'resource',
          'resourceKey': 'todo.item.1',
          'level': 'full',
          'sourceRole': 'editor',
        },
        {
          'user': 'todo/default/u2',
          'kind': 'resource',
          'resourceKey': 'todo.project.7',
          'level': 'read',
          'sourceRole': 'viewer',
          'via': 'share',
          'sharedBy': 'todo/default/u1',
        },
      ]),
    );
    expect(
      grants.where((g) => g['resourceKey'] == 'todo.project.8'),
      isEmpty,
      reason: 'a revoked share is not exported',
    );
    expect(doc['externalIdentities'], [
      {
        'user': 'todo/default/u2',
        'issuer': 'https://idp.example.test',
        'subject': 'sub-bob',
        'displayName': 'Bob B.',
        'linkedAt': '2026-06-01T00:00:00.000Z',
      },
    ]);
    expect(doc['preferences'], [
      {
        'user': 'todo/default/u1',
        'application': 'todo',
        'key': 'ui.theme',
        'valueType': 'string',
        'value': 'dark',
      },
    ]);
    final recreate = (doc['summary'] as Map)['toRecreate'] as Map;
    expect((recreate['serviceAccounts'] as List).single['name'], 'reporting');
    expect((recreate['apiKeys'] as List).single['label'], 'nightly');
    expect((recreate['delegations'] as List).single['mode'], 'absence');
  });

  test('IDX-06: the manifest reports role names it lacks', () async {
    final doc =
        jsonDecode(
              (await _export(
                manifest: TomIdentityExportManifest([
                  'admin',
                  'member',
                  'editor',
                ]),
              ).render()).json,
            )
            as Map;
    expect((doc['summary'] as Map)['unknownRoles'], ['auditor', 'viewer']);
  });

  test('IDX-07: two tenants give two owner-only files with distinct source '
      'keys; a dry run writes nothing and builds the same text', () async {
    final dir = Directory.systemTemp.createTempSync('tomidexp');
    addTearDown(() => dir.deleteSync(recursive: true));
    final export = _export();
    final dry = await export.writeTenants(dir.path, [
      null,
      'acme',
    ], dryRun: true);
    expect(dir.listSync(), isEmpty);
    final real = await export.writeTenants(dir.path, [null, 'acme']);
    expect(real.map((r) => r.json), dry.map((r) => r.json));
    expect(real.map((r) => r.path!.split('/').last), [
      'todo.default.identity-export.json',
      'todo.acme.identity-export.json',
    ]);
    Set<String> keysOf(String json) => {
      for (final u in (jsonDecode(json) as Map)['users'] as List)
        (u as Map)['sourceKey'] as String,
    };
    final first = keysOf(File(real[0].path!).readAsStringSync());
    final second = keysOf(File(real[1].path!).readAsStringSync());
    expect(second, {'todo/acme/u1'});
    expect(first.intersection(second), isEmpty);
    final acme = jsonDecode(real[1].json) as Map;
    expect((acme['grants'] as List).where((g) => g['kind'] == 'resource'), [
      {
        'user': 'todo/acme/u1',
        'kind': 'resource',
        'resourceKey': 'todo.item.9',
        'level': 'full',
        'sourceRole': 'editor',
      },
    ]);
    expect(await _schemaErrors(real[1].json), isEmpty);
    if (!Platform.isWindows) {
      final mode = File(real[0].path!).statSync().mode & 0x1ff;
      expect(mode, 0x180, reason: 'owner read/write only (0600)');
    }
  });

  test('IDX-08: the accounts are read page by page, in the tenant', () async {
    final accounts = _Accounts({
      null: [
        for (var i = 0; i < 5; i++)
          TomExportedAccount(principalId: 'p$i', username: 'user$i'),
      ],
    });
    final doc = await TomIdentityExport(
      application: 'todo',
      accounts: accounts,
      pageSize: 2,
      source: TomMemoryIdentityExportSource(),
    ).build();
    expect((doc['users'] as List), hasLength(5));
    expect(accounts.calls.map((c) => c.$2), [0, 2, 4]);
  });

  test('IDX-09: the checked-in schema file is the one the library carries', () {
    expect(
      File('schemas/tom-uam-identity-import-1.schema.json').readAsStringSync(),
      identityExportSchemaJson,
    );
  });

  test('IDX-10: a manifest without a role list is refused', () {
    final dir = Directory.systemTemp.createTempSync('tomidexp');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/manifest.yaml')
      ..writeAsStringSync('app: x\n');
    expect(
      () => TomIdentityExportManifest.fromFile(file.path),
      throwsA(
        isA<TomIdentityExportException>().having(
          (e) => e.key,
          'key',
          'identity_export.manifest.without_roles',
        ),
      ),
    );
    File(
      '${dir.path}/roles.yaml',
    ).writeAsStringSync('roles:\n  - admin\n  - name: member\n');
    expect(TomIdentityExportManifest.fromFile('${dir.path}/roles.yaml').roles, {
      'admin',
      'member',
    });
  });
}
