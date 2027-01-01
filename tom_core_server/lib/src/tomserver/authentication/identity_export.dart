/// The identity export: a Tom application's users, their rights and their
/// links, written once into Tom UAM's JSON import format, when the application
/// moves its identities to Tom UAM.
///
/// tom_core has no user table — accounts and their roles belong to the
/// application's `TomAuthenticationService`. The export therefore reads two
/// kinds of source:
///
/// - **The application's accounts**, through [TomIdentityExportAccounts]: a
///   hook the application implements, paging over its accounts with principal
///   id, username, e-mail, display name, status, last activity, the stored
///   password hash and spec, roles, and optionally organization memberships,
///   groups and a user category.
/// - **tom_core's own tables**, through a [TomIdentityExportSource]
///   ([TomSqlIdentityExportSource] reads them directly):
///
/// | Table | Becomes |
/// | ----- | ------- |
/// | `tom_principal_resource_grant` | a resource grant at the level `TomResourceRoleRegistry` resolves for the role, the role kept as `sourceRole` |
/// | `tom_principal_delegation`, mode `share`, active | a resource grant of the delegate (`via: share`); absences and intentional delegations are listed in the summary only |
/// | `tom_external_identity` (by `local_username`) | an external identity link record (issuer, subject) |
/// | `tom_user_two_factor_enrolment` | the user's second-factor kinds — the mechanism only, never `secret_data` |
/// | `tom_user_preference` | a preference record |
///
/// An account's roles become role grants (organization, application, role);
/// an optional [TomIdentityExportManifest] reports role names it lacks.
///
/// ## The password hash
///
/// The stored hash (`<salt>$<key>`) is carried over unchanged, with its scheme
/// — the spec's first two segments, `Argon2;variant,version,iterations,
/// memoryKiB,lanes,keyLength` — and the password encoding: a spec without an
/// encoding segment was written before tom_crypto's encoding fix and is marked
/// `codeUnits8` (the low 8 bits of each UTF-16 code unit); one with it is
/// `utf8-nfkc`. A peppered hash names its pepper version; the pepper itself is
/// not exported, so Tom UAM cannot verify such a hash until it is given the
/// key — the summary counts them.
///
/// ## Not exported
///
/// `tom_resource_grant` (role definitions arrive through the manifest), second
/// factor secrets and passkeys, `tom_external_identity_token`,
/// `tom_oauth_state`, `tom_scim_resource`, service accounts and API keys
/// (issued anew by the tenant), absences and intentional delegations, and the
/// audit trail. The summary lists the service accounts, API keys and
/// delegations a person must recreate.
///
/// ## Running it
///
/// One file per tom_core tenant ([TomIdentityExport.writeTenants]); every
/// user's source key is `<application>/<tenant>/<principal id>`, which Tom
/// UAM's import report maps to the account it created or matched. A person
/// runs it on the application's server — it is never scheduled. A dry run
/// builds the same file and writes nothing. The file holds password hashes:
/// it is written owner-only, and the operator deletes it after the import.
/// Two runs over the same data give the same bytes apart from `exportedAt`.
///
/// ## Error keys
///
/// | Key | Raised when |
/// | --- | ----------- |
/// | `identity_export.source.unknown_datasource` | [TomSqlIdentityExportSource] names a data source that is not a registered SQL data source |
/// | `identity_export.manifest.without_roles` | a manifest file has no top-level `roles` list |
///
/// The file validates against the JSON Schema [identityExportSchemaJson]
/// (`tom-uam-identity-import/1`, also the package's
/// `schemas/tom-uam-identity-import-1.schema.json`), checked into tom_core
/// until Tom UAM publishes its import schema.
library;

import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:yaml/yaml.dart';

import '../authorization/principal_delegation.dart';
import '../authorization/principal_resource_grant.dart';
import '../datasources/datasource_initialization.dart';
import '../datasources/sql_datasource.dart';
import '../object_persistence/crud_repository.dart';
import '../object_persistence/data_scope.dart';
import '../preferences/user_preference.dart';
import '../little_things/server_exception.dart';
import 'api_keys.dart';
import 'oauth_identity.dart';
import 'server_identity.dart' show tomServerOwnerOnly;
import 'two_factor_enrolment.dart';

// =============================================================================
// The application's accounts
// =============================================================================

/// A refusal of the identity export: a manifest without a role list, a SQL
/// source over a data source that is not registered.
///
/// It is an operator's tool, so the refusal never reaches a client.
class TomIdentityExportException extends TomServerException {
  /// A refusal keyed [key], with its English [defaultUserMessage].
  TomIdentityExportException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  }) : super(clientThrow: false);
}

/// One role an account holds in the application.
class TomExportedRole {
  /// [role] of [application], in [organization] (`null`: every organization).
  const TomExportedRole(this.role, {this.organization, this.application});

  /// The role's name.
  final String role;

  /// The organization it holds in, or `null`.
  final String? organization;

  /// The application, or `null` for the exporting application.
  final String? application;
}

/// One account of the application, as the [TomIdentityExportAccounts] hook
/// answers it.
class TomExportedAccount {
  /// Creates the account.
  const TomExportedAccount({
    required this.principalId,
    required this.username,
    this.email,
    this.displayName,
    this.status = 'active',
    this.lastActivity,
    this.passwordHash,
    this.passwordSpec,
    this.roles = const [],
    this.organizations = const [],
    this.groups = const [],
    this.category,
  });

  /// The principal id the application's tables key the user by.
  final String principalId;

  /// The username.
  final String username;

  /// The e-mail address, or `null`.
  final String? email;

  /// The display name, or `null`.
  final String? displayName;

  /// `active`, `frozen`, `locked` or the application's own word.
  final String status;

  /// When the user was last active, or `null`.
  final DateTime? lastActivity;

  /// The stored password hash (`<salt>$<key>`), or `null` for none.
  final String? passwordHash;

  /// The hash spec stored with it (`Argon2;...[;encoding[;pepper=<n>]]`).
  final String? passwordSpec;

  /// The account's roles.
  final List<TomExportedRole> roles;

  /// The organizations the user is a member of.
  final List<String> organizations;

  /// The groups the user belongs to.
  final List<String> groups;

  /// The user category, or `null`.
  final String? category;
}

/// One page of accounts.
class TomExportedAccountPage {
  /// The [accounts] of the page; [hasMore] when another page follows.
  const TomExportedAccountPage(this.accounts, {required this.hasMore});

  /// The page's accounts.
  final List<TomExportedAccount> accounts;

  /// Whether another page follows.
  final bool hasMore;
}

/// The hook the application implements: its accounts, page by page, in the
/// tenant [tenant] (`null` without tenancy) — the tenant is also in context
/// ([TomTenantContext.currentId]) while it runs.
abstract interface class TomIdentityExportAccounts {
  /// The page of [limit] accounts starting at [offset], in a stable order.
  Future<TomExportedAccountPage> accounts({
    required String? tenant,
    required int offset,
    required int limit,
  });
}

// =============================================================================
// tom_core's own tables
// =============================================================================

/// The rows of tom_core's own tables the export reads, for the tenant in
/// context.
abstract interface class TomIdentityExportSource {
  /// `tom_principal_resource_grant`.
  Future<List<TomPrincipalResourceGrant>> resourceGrants();

  /// `tom_principal_delegation`.
  Future<List<TomPrincipalDelegation>> delegations();

  /// `tom_external_identity`.
  Future<List<TomExternalIdentityLink>> externalIdentities();

  /// `tom_user_two_factor_enrolment` — each row's principal and mechanism,
  /// and nothing else: `secret_data` is never read.
  Future<List<({String principalId, String mechanism})>> twoFactorMechanisms();

  /// `tom_user_preference`.
  Future<List<TomUserPreference>> preferences();
}

/// A [TomIdentityExportSource] over the rows it is given, filtered by the
/// tenant in context (a row of tenant `''` or `default` counts as no tenant).
class TomMemoryIdentityExportSource implements TomIdentityExportSource {
  /// Creates the source over the given rows.
  TomMemoryIdentityExportSource({
    this.grants = const [],
    this.shares = const [],
    this.links = const [],
    this.enrolments = const [],
    this.userPreferences = const [],
  });

  /// The grant rows.
  final List<TomPrincipalResourceGrant> grants;

  /// The delegation rows.
  final List<TomPrincipalDelegation> shares;

  /// The external identity rows.
  final List<TomExternalIdentityLink> links;

  /// The second-factor enrolment rows.
  final List<TomUserTwoFactorEnrolment> enrolments;

  /// The preference rows.
  final List<TomUserPreference> userPreferences;

  static bool _inTenant(String rowTenant) {
    final tenant = TomTenantContext.currentId;
    final row = rowTenant.isEmpty || rowTenant == 'default' ? null : rowTenant;
    return row == tenant;
  }

  @override
  Future<List<TomPrincipalResourceGrant>> resourceGrants() async => [
    for (final g in grants)
      if (_inTenant(g.tenantId)) g,
  ];

  @override
  Future<List<TomPrincipalDelegation>> delegations() async => [
    for (final d in shares)
      if (_inTenant(d.tenantId)) d,
  ];

  @override
  Future<List<TomExternalIdentityLink>> externalIdentities() async => [
    for (final l in links)
      if (_inTenant(l.tenantId)) l,
  ];

  @override
  Future<List<({String principalId, String mechanism})>>
  twoFactorMechanisms() async => [
    for (final e in enrolments)
      if (_inTenant(e.tenantId))
        (principalId: e.principalId, mechanism: e.mechanism),
  ];

  @override
  Future<List<TomUserPreference>> preferences() async => [
    for (final p in userPreferences)
      if (_inTenant(p.tenantId)) p,
  ];
}

/// A [TomIdentityExportSource] reading tom_core's tables directly: four of
/// them through repositories of their entities (tenant tables routed and
/// filtered to the tenant in context, as every repository read is; row scopes
/// bypassed with `TomDataScope.runUnscoped`, since the export reads every
/// user's rows), and the
/// second-factor enrolments with a query that selects only `principal_id` and
/// `mechanism` of the tenant's rows — the encrypted `secret_data` is never
/// read, so no key is needed and none is touched.
class TomSqlIdentityExportSource implements TomIdentityExportSource {
  /// Creates the source; each repository defaults to one over the entity's
  /// declared data source, the enrolments are read from [datasource]
  /// (`main`, the framework entities' data source).
  TomSqlIdentityExportSource({
    TomSqlDatasourceRepository<TomPrincipalResourceGrant, int>? grants,
    TomSqlDatasourceRepository<TomPrincipalDelegation, int>? delegations,
    TomSqlDatasourceRepository<TomExternalIdentityLink, int>? links,
    TomSqlDatasourceRepository<TomUserPreference, int>? preferences,
    this.datasource = 'main',
  }) : _grants = grants ?? _GrantRows(),
       _delegations = delegations ?? _DelegationRows(),
       _links = links ?? TomExternalIdentityLinkRepository(),
       _preferences = preferences ?? TomUserPreferenceRepository();

  /// The data source the enrolments are read from.
  final String datasource;

  final TomSqlDatasourceRepository<TomPrincipalResourceGrant, int> _grants;
  final TomSqlDatasourceRepository<TomPrincipalDelegation, int> _delegations;
  final TomSqlDatasourceRepository<TomExternalIdentityLink, int> _links;
  final TomSqlDatasourceRepository<TomUserPreference, int> _preferences;

  // Every user's rows: an owner scope (`tom_user_preference`) would answer
  // only the principal in the zone, so the reads run past row scopes.
  @override
  Future<List<TomPrincipalResourceGrant>> resourceGrants() =>
      TomDataScope.runUnscoped(_grants.findAll);

  @override
  Future<List<TomPrincipalDelegation>> delegations() =>
      TomDataScope.runUnscoped(_delegations.findAll);

  @override
  Future<List<TomExternalIdentityLink>> externalIdentities() =>
      TomDataScope.runUnscoped(_links.findAll);

  @override
  Future<List<({String principalId, String mechanism})>>
  twoFactorMechanisms() async {
    final info = TomDataSourceInfo.getDataSourceInfo(datasource);
    final source = info?.datasource;
    if (source is! TomSqlDatasource) {
      throw TomIdentityExportException(
        'identity_export.source.unknown_datasource',
        'The identity export reads second-factor enrolments from the SQL '
            'data source "$datasource", which is not registered.',
        parameters: {'datasource': datasource},
      );
    }
    final result = await source.executeResult(
      'SELECT principal_id, mechanism FROM tom_user_two_factor_enrolment '
      'WHERE tenant_id = :tenant ORDER BY principal_id, mechanism',
      {'tenant': TomTenantContext.currentId ?? 'default'},
    );
    return [
      for (final row in result.rows)
        (
          principalId: row.text('principal_id')!,
          mechanism: row.text('mechanism')!,
        ),
    ];
  }

  @override
  Future<List<TomUserPreference>> preferences() =>
      TomDataScope.runUnscoped(_preferences.findAll);
}

class _GrantRows
    extends TomSqlDatasourceRepository<TomPrincipalResourceGrant, int> {}

class _DelegationRows
    extends TomSqlDatasourceRepository<TomPrincipalDelegation, int> {}

// =============================================================================
// The manifest
// =============================================================================

/// The roles the application's Tom UAM manifest declares; the export reports
/// every role name it meets that the manifest lacks.
class TomIdentityExportManifest {
  /// The manifest of [roles].
  TomIdentityExportManifest(Iterable<String> roles) : roles = roles.toSet();

  /// Reads a manifest file (JSON or YAML): a top-level `roles` list of names,
  /// or of maps with a `name` (or `key`).
  factory TomIdentityExportManifest.fromFile(String path) {
    final parsed = loadYaml(File(path).readAsStringSync());
    final raw = parsed is Map ? parsed['roles'] : null;
    if (raw is! List) {
      throw TomIdentityExportException(
        'identity_export.manifest.without_roles',
        'The manifest $path has no "roles" list.',
        parameters: {'path': path},
      );
    }
    return TomIdentityExportManifest([
      for (final entry in raw)
        if (entry is Map) '${entry['name'] ?? entry['key']}' else '$entry',
    ]);
  }

  /// The declared role names.
  final Set<String> roles;
}

// =============================================================================
// The export
// =============================================================================

/// The result of one tenant's export.
class TomIdentityExportResult {
  /// Creates the result.
  const TomIdentityExportResult({
    required this.tenant,
    required this.json,
    required this.summary,
    this.path,
  });

  /// The tenant, or `null` without tenancy.
  final String? tenant;

  /// The file's text — the same for a dry run and a real one.
  final String json;

  /// The file's `summary` object.
  final Map<String, Object?> summary;

  /// Where it was written, or `null` for a dry run.
  final String? path;
}

/// The identity export — see the library documentation.
class TomIdentityExport {
  /// The export of [application]'s identities: accounts from [accounts],
  /// tom_core's rows from [source] (a [TomSqlIdentityExportSource] by
  /// default), the service accounts and API keys to list from [apiKeys], role
  /// names checked against [manifest].
  TomIdentityExport({
    required this.application,
    required this.accounts,
    TomIdentityExportSource? source,
    this.apiKeys,
    this.manifest,
    this.pageSize = 500,
    DateTime Function()? clock,
  }) : source = source ?? TomSqlIdentityExportSource(),
       _clock = clock ?? tomNow;

  /// The format identifier every file carries.
  static const String format = 'tom-uam-identity-import';

  /// The format version.
  static const int formatVersion = 1;

  /// The application's name — the first segment of every source key.
  final String application;

  /// The application's accounts.
  final TomIdentityExportAccounts accounts;

  /// tom_core's own rows.
  final TomIdentityExportSource source;

  /// The service accounts and API keys to list for recreation, or `null`.
  final TomApiKeyStore? apiKeys;

  /// The manifest role names are checked against, or `null`.
  final TomIdentityExportManifest? manifest;

  /// Accounts asked for per page.
  final int pageSize;

  final DateTime Function() _clock;

  /// The source key of [principalId] in [tenant].
  String sourceKey(String? tenant, String principalId) =>
      '$application/${tenant ?? 'default'}/$principalId';

  /// The export of [tenant] as a JSON object (keys in a stable order).
  Future<Map<String, Object?>> build({String? tenant}) =>
      TomTenantContext.run(tenant, () => _build(tenant));

  /// The export of [tenant] as the file's text; two runs over the same data
  /// differ only in `exportedAt`.
  Future<TomIdentityExportResult> render({String? tenant}) async {
    final document = await build(tenant: tenant);
    return TomIdentityExportResult(
      tenant: tenant,
      json: '${const JsonEncoder.withIndent('  ').convert(document)}\n',
      summary: (document['summary']! as Map).cast<String, Object?>(),
    );
  }

  /// Writes [tenant]'s export to [path], owner-only; with [dryRun] builds the
  /// same text and writes nothing.
  Future<TomIdentityExportResult> write(
    String path, {
    String? tenant,
    bool dryRun = false,
  }) async {
    final result = await render(tenant: tenant);
    if (dryRun) return result;
    final file = File(path);
    file.parent.createSync(recursive: true);
    // Created empty and made owner-only before the secrets go in.
    file.writeAsStringSync('');
    tomServerOwnerOnly(file.path);
    file.writeAsStringSync(result.json, flush: true);
    return TomIdentityExportResult(
      tenant: tenant,
      json: result.json,
      summary: result.summary,
      path: file.path,
    );
  }

  /// One file per tenant in [directory], named
  /// `<application>.<tenant>.identity-export.json`; [dryRun] as for [write].
  Future<List<TomIdentityExportResult>> writeTenants(
    String directory,
    Iterable<String?> tenants, {
    bool dryRun = false,
  }) async => [
    for (final tenant in tenants)
      await write(
        '$directory/$application.${tenant ?? 'default'}.identity-export.json',
        tenant: tenant,
        dryRun: dryRun,
      ),
  ];

  Future<Map<String, Object?>> _build(String? tenant) async {
    final now = _clock().toUtc();
    final exported = <TomExportedAccount>[];
    for (var offset = 0; ; offset += pageSize) {
      final page = await accounts.accounts(
        tenant: tenant,
        offset: offset,
        limit: pageSize,
      );
      exported.addAll(page.accounts);
      if (!page.hasMore || page.accounts.isEmpty) break;
    }
    exported.sort((a, b) => a.principalId.compareTo(b.principalId));
    final byPrincipal = {for (final a in exported) a.principalId: a};
    final byUsername = {for (final a in exported) a.username: a};

    String? keyOfPrincipal(String principalId) =>
        byPrincipal.containsKey(principalId)
        ? sourceKey(tenant, principalId)
        : null;

    final unknownRoles = <String>{};
    final unknownPrincipals = <String>{};
    void checkRole(String role) {
      final m = manifest;
      if (m != null && !m.roles.contains(role)) unknownRoles.add(role);
    }

    // Second factors: the mechanism of each enrolment, nothing else.
    final factors = <String, Set<String>>{};
    for (final e in await source.twoFactorMechanisms()) {
      (factors[e.principalId] ??= {}).add(e.mechanism);
    }

    final users = <Map<String, Object?>>[];
    var peppered = 0;
    for (final a in exported) {
      final password = _password(a);
      if (password?['pepperVersion'] != null) peppered++;
      users.add({
        'sourceKey': sourceKey(tenant, a.principalId),
        'principalId': a.principalId,
        'username': a.username,
        'email': ?a.email,
        'displayName': ?a.displayName,
        'status': a.status,
        'category': ?a.category,
        if (a.lastActivity != null)
          'lastActivity': a.lastActivity!.toUtc().toIso8601String(),
        'password': ?password,
        'secondFactorKinds':
            (factors[a.principalId] ?? const <String>{}).toList()..sort(),
        'organizations': [...a.organizations]..sort(),
        'groups': [...a.groups]..sort(),
      });
    }

    final grants = <Map<String, Object?>>[];
    for (final a in exported) {
      for (final r in a.roles) {
        checkRole(r.role);
        grants.add({
          'user': sourceKey(tenant, a.principalId),
          'kind': 'role',
          'organization': ?r.organization,
          'application': r.application ?? application,
          'role': r.role,
        });
      }
    }
    for (final g in await source.resourceGrants()) {
      final user = keyOfPrincipal(g.principalId);
      if (user == null) {
        unknownPrincipals.add(g.principalId);
        continue;
      }
      checkRole(g.role);
      grants.add(_resourceGrant(user, g.resourceKey, g.role));
    }
    final toRecreateDelegations = <Map<String, Object?>>[];
    for (final d in await source.delegations()) {
      final mode = d.delegationMode;
      final active = d.isActiveAt(now);
      if (mode == TomDelegationMode.share &&
          active &&
          d.resourceKey != null &&
          d.role != null) {
        final user = keyOfPrincipal(d.delegateId);
        if (user == null) {
          unknownPrincipals.add(d.delegateId);
          continue;
        }
        checkRole(d.role!);
        grants.add({
          ..._resourceGrant(user, d.resourceKey!, d.role!),
          'via': 'share',
          'sharedBy': ?keyOfPrincipal(d.delegatorId),
        });
        continue;
      }
      if (!active) continue;
      toRecreateDelegations.add({
        'mode': d.mode,
        'delegator': keyOfPrincipal(d.delegatorId) ?? d.delegatorId,
        'delegate': keyOfPrincipal(d.delegateId) ?? d.delegateId,
        'resourceKey': ?d.resourceKey,
        'role': ?d.role,
        if (d.validTo != null) 'validTo': d.validTo!.toUtc().toIso8601String(),
      });
    }
    grants.sort((a, b) => _canonical(a).compareTo(_canonical(b)));
    toRecreateDelegations.sort(
      (a, b) => _canonical(a).compareTo(_canonical(b)),
    );

    final externalIdentities = <Map<String, Object?>>[];
    for (final l in await source.externalIdentities()) {
      final account = byUsername[l.localUsername];
      if (account == null) {
        unknownPrincipals.add(l.localUsername);
        continue;
      }
      externalIdentities.add({
        'user': sourceKey(tenant, account.principalId),
        'issuer': l.issuer,
        'subject': l.subject,
        if (l.displayName.isNotEmpty) 'displayName': l.displayName,
        if (l.linkedAt != null)
          'linkedAt': l.linkedAt!.toUtc().toIso8601String(),
      });
    }
    externalIdentities.sort((a, b) => _canonical(a).compareTo(_canonical(b)));

    final preferences = <Map<String, Object?>>[];
    for (final p in await source.preferences()) {
      final user = keyOfPrincipal(p.principalId);
      if (user == null) {
        unknownPrincipals.add(p.principalId);
        continue;
      }
      Object? value;
      try {
        value = jsonDecode(p.valueJson);
      } on FormatException {
        value = p.valueJson;
      }
      preferences.add({
        'user': user,
        'application': application,
        'key': p.preferenceKey,
        'valueType': p.valueType,
        'value': value,
      });
    }
    preferences.sort((a, b) => _canonical(a).compareTo(_canonical(b)));

    final serviceAccounts = <Map<String, Object?>>[];
    final apiKeyList = <Map<String, Object?>>[];
    final keyStore = apiKeys;
    if (keyStore != null) {
      for (final account in await keyStore.accounts()) {
        final accountTenant =
            account.tenant == null || account.tenant == 'default'
            ? null
            : account.tenant;
        if (accountTenant != tenant) continue;
        serviceAccounts.add({
          'id': account.id,
          'name': account.name,
          'roles': [...account.roles]..sort(),
          if (account.disabled) 'disabled': true,
        });
        for (final key in await keyStore.keysOf(account.id)) {
          if (key.revokedAt != null) continue;
          apiKeyList.add({
            'id': key.id,
            'account': account.id,
            'label': key.label,
            'roles': [...key.roles]..sort(),
            if (key.expiresAt != null)
              'expiresAt': key.expiresAt!.toUtc().toIso8601String(),
          });
        }
      }
    }
    serviceAccounts.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));
    apiKeyList.sort((a, b) => '${a['id']}'.compareTo('${b['id']}'));

    return {
      'format': format,
      'formatVersion': formatVersion,
      'source': {
        'system': 'tom_core',
        'application': application,
        'tenant': tenant ?? 'default',
      },
      'exportedAt': now.toIso8601String(),
      'users': users,
      'grants': grants,
      'externalIdentities': externalIdentities,
      'preferences': preferences,
      'summary': {
        'users': users.length,
        'grants': grants.length,
        'externalIdentities': externalIdentities.length,
        'preferences': preferences.length,
        'pepperedHashes': peppered,
        'unknownRoles': unknownRoles.toList()..sort(),
        'unknownPrincipals': unknownPrincipals.toList()..sort(),
        'toRecreate': {
          'serviceAccounts': serviceAccounts,
          'apiKeys': apiKeyList,
          'delegations': toRecreateDelegations,
        },
      },
    };
  }

  /// A resource grant of [user] on [resourceKey] at [role]'s level.
  static Map<String, Object?> _resourceGrant(
    String user,
    String resourceKey,
    String role,
  ) => {
    'user': user,
    'kind': 'resource',
    'resourceKey': resourceKey,
    'level':
        (TomResourceRoleRegistry.stateOn(resourceKey, role) ??
                TomAuthState.none)
            .name,
    'sourceRole': role,
  };

  /// The password record of [account]: the hash unchanged, its scheme and
  /// encoding, and a pepper version; `null` without a hash.
  static Map<String, Object?>? _password(TomExportedAccount account) {
    final hash = account.passwordHash;
    final spec = account.passwordSpec;
    if (hash == null || hash.isEmpty || spec == null || spec.isEmpty) {
      return null;
    }
    final parts = spec.trim().split(';');
    final scheme = parts.take(2).join(';');
    final encoding = parts.length < 3 ? 'codeUnits8' : parts[2].trim();
    final pepper = TomPasswordHasher.pepperVersionOf(spec);
    return {
      'hash': hash,
      'scheme': scheme,
      'encoding': encoding,
      'pepperVersion': ?pepper,
    };
  }

  static String _canonical(Map<String, Object?> record) => jsonEncode(record);
}

/// The JSON Schema (draft 2020-12) of the file [TomIdentityExport] writes —
/// `tom-uam-identity-import/1` — checked into tom_core until Tom UAM publishes
/// its import schema.
const String identityExportSchemaJson = r'''
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "$id": "https://tom.kyaw.net/schemas/tom-uam-identity-import/1.json",
  "title": "Tom UAM identity import (from a Tom application)",
  "type": "object",
  "additionalProperties": false,
  "required": ["format", "formatVersion", "source", "exportedAt", "users", "grants", "externalIdentities", "preferences", "summary"],
  "properties": {
    "format": {"const": "tom-uam-identity-import"},
    "formatVersion": {"const": 1},
    "source": {
      "type": "object",
      "additionalProperties": false,
      "required": ["system", "application", "tenant"],
      "properties": {
        "system": {"const": "tom_core"},
        "application": {"type": "string", "minLength": 1},
        "tenant": {"type": "string", "minLength": 1}
      }
    },
    "exportedAt": {"type": "string", "format": "date-time"},
    "users": {"type": "array", "items": {"$ref": "#/$defs/user"}},
    "grants": {"type": "array", "items": {"$ref": "#/$defs/grant"}},
    "externalIdentities": {"type": "array", "items": {"$ref": "#/$defs/externalIdentity"}},
    "preferences": {"type": "array", "items": {"$ref": "#/$defs/preference"}},
    "summary": {"$ref": "#/$defs/summary"}
  },
  "$defs": {
    "sourceKey": {"type": "string", "pattern": "^[^/]+/[^/]+/.+$"},
    "user": {
      "type": "object",
      "additionalProperties": false,
      "required": ["sourceKey", "principalId", "username", "status", "secondFactorKinds", "organizations", "groups"],
      "properties": {
        "sourceKey": {"$ref": "#/$defs/sourceKey"},
        "principalId": {"type": "string", "minLength": 1},
        "username": {"type": "string", "minLength": 1},
        "email": {"type": "string"},
        "displayName": {"type": "string"},
        "status": {"type": "string", "minLength": 1},
        "category": {"type": "string"},
        "lastActivity": {"type": "string", "format": "date-time"},
        "password": {
          "type": "object",
          "additionalProperties": false,
          "required": ["hash", "scheme", "encoding"],
          "properties": {
            "hash": {"type": "string", "pattern": "^[^$]+\\$[^$]+$"},
            "scheme": {"type": "string", "pattern": "^Argon2;"},
            "encoding": {"enum": ["codeUnits8", "utf8-nfkc"]},
            "pepperVersion": {"type": "integer"}
          }
        },
        "secondFactorKinds": {"type": "array", "items": {"type": "string"}, "uniqueItems": true},
        "organizations": {"type": "array", "items": {"type": "string"}},
        "groups": {"type": "array", "items": {"type": "string"}}
      }
    },
    "grant": {
      "oneOf": [
        {
          "type": "object",
          "additionalProperties": false,
          "required": ["user", "kind", "application", "role"],
          "properties": {
            "user": {"$ref": "#/$defs/sourceKey"},
            "kind": {"const": "role"},
            "organization": {"type": "string"},
            "application": {"type": "string"},
            "role": {"type": "string", "minLength": 1}
          }
        },
        {
          "type": "object",
          "additionalProperties": false,
          "required": ["user", "kind", "resourceKey", "level", "sourceRole"],
          "properties": {
            "user": {"$ref": "#/$defs/sourceKey"},
            "kind": {"const": "resource"},
            "resourceKey": {"type": "string", "minLength": 1},
            "level": {"enum": ["none", "disabled", "read", "full"]},
            "sourceRole": {"type": "string", "minLength": 1},
            "via": {"const": "share"},
            "sharedBy": {"$ref": "#/$defs/sourceKey"}
          }
        }
      ]
    },
    "externalIdentity": {
      "type": "object",
      "additionalProperties": false,
      "required": ["user", "issuer", "subject"],
      "properties": {
        "user": {"$ref": "#/$defs/sourceKey"},
        "issuer": {"type": "string", "minLength": 1},
        "subject": {"type": "string", "minLength": 1},
        "displayName": {"type": "string"},
        "linkedAt": {"type": "string", "format": "date-time"}
      }
    },
    "preference": {
      "type": "object",
      "additionalProperties": false,
      "required": ["user", "application", "key", "valueType", "value"],
      "properties": {
        "user": {"$ref": "#/$defs/sourceKey"},
        "application": {"type": "string"},
        "key": {"type": "string", "minLength": 1},
        "valueType": {"type": "string"},
        "value": {}
      }
    },
    "summary": {
      "type": "object",
      "additionalProperties": false,
      "required": ["users", "grants", "externalIdentities", "preferences", "pepperedHashes", "unknownRoles", "unknownPrincipals", "toRecreate"],
      "properties": {
        "users": {"type": "integer", "minimum": 0},
        "grants": {"type": "integer", "minimum": 0},
        "externalIdentities": {"type": "integer", "minimum": 0},
        "preferences": {"type": "integer", "minimum": 0},
        "pepperedHashes": {"type": "integer", "minimum": 0},
        "unknownRoles": {"type": "array", "items": {"type": "string"}},
        "unknownPrincipals": {"type": "array", "items": {"type": "string"}},
        "toRecreate": {
          "type": "object",
          "additionalProperties": false,
          "required": ["serviceAccounts", "apiKeys", "delegations"],
          "properties": {
            "serviceAccounts": {"type": "array", "items": {"type": "object"}},
            "apiKeys": {"type": "array", "items": {"type": "object"}},
            "delegations": {"type": "array", "items": {"type": "object"}}
          }
        }
      }
    }
  }
}
''';
