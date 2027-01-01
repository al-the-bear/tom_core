/// The server-side sessions in a database: `tom_session`, a tenant table.
library;

import 'dart:convert';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/read_replicas.dart';
import '../object_persistence/crud_repository.dart';
import '../object_persistence/persistence_annotations.dart';
import '../tenancy/tenancy.dart';
import 'sessions.dart';

/// A session as stored: a row of `tom_session`, a tenant table — in the
/// tenant's own schema or database, or under its tenant id. Its cookie
/// secret and refresh token are kept as SHA-256 hashes only; [version]
/// makes two rotations of one refresh token conflict.
@tomReflector
@TomPrimaryReads()
@TomTenantTable()
@TomDbTable(datasource: 'main', table: 'tom_session', primaryKeyFields: ['id'])
class TomSessionRow {
  /// Surrogate primary key (`-1` until persisted).
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int id;

  /// The tenant (`@TomTenantTable`), filled by the repository.
  @TomDbColumn(columnName: 'tenant_id')
  String tenantId;

  /// The optimistic-locking version.
  @TomVersion()
  @TomDbColumn(columnName: 'version')
  int version;

  /// The opaque session id (`sid`).
  @TomDbColumn(columnName: 'sid')
  String sid;

  /// The user.
  @TomDbColumn(columnName: 'username')
  String username;

  /// [TomSessionKind.name].
  @TomDbColumn(columnName: 'kind')
  String kind;

  /// Whether it is an administrator's session.
  @TomDbColumn(columnName: 'administrator')
  bool administrator;

  /// Whether the user asked to stay signed in.
  @TomDbColumn(columnName: 'stay_signed_in')
  bool staySignedIn;

  /// The `amr` values, comma-separated.
  @TomDbColumn(columnName: 'methods')
  String methods;

  /// The `acr`.
  @TomDbColumn(columnName: 'acr')
  String acr;

  /// When the user last authenticated.
  @TomDbColumn(columnName: 'auth_time')
  DateTime? authTime;

  /// When a second factor was last proved.
  @TomDbColumn(columnName: 'second_factor_at')
  DateTime? secondFactorAt;

  /// The method that met the last step-up.
  @TomDbColumn(columnName: 'step_up_method')
  String? stepUpMethod;

  /// The client.
  @TomDbColumn(columnName: 'client')
  String? client;

  /// The device.
  @TomDbColumn(columnName: 'device')
  String? device;

  /// The principal acted for.
  @TomDbColumn(columnName: 'acting_for')
  String? actingFor;

  /// The session an application session runs under.
  @TomDbColumn(columnName: 'parent_sid')
  String? parentSid;

  /// The application of an application session.
  @TomDbColumn(columnName: 'application')
  String? application;

  /// The SAML session index.
  @TomDbColumn(columnName: 'saml_session_index')
  String? samlSessionIndex;

  /// The SHA-256 of the cookie secret.
  @TomDbColumn(columnName: 'secret_hash')
  String? secretHash;

  /// The refresh-token family.
  @TomDbColumn(columnName: 'refresh_family')
  String? refreshFamily;

  /// The generation of the family's live token.
  @TomDbColumn(columnName: 'refresh_generation')
  int refreshGeneration;

  /// The SHA-256 of the family's live token.
  @TomDbColumn(columnName: 'refresh_hash')
  String? refreshHash;

  /// The DPoP key thumbprint the family is bound to.
  @TomDbColumn(columnName: 'refresh_jkt')
  String? refreshKeyThumbprint;

  /// The idle limit, seconds.
  @TomDbColumn(columnName: 'idle_seconds')
  int idleSeconds;

  /// The absolute limit, seconds.
  @TomDbColumn(columnName: 'absolute_seconds')
  int absoluteSeconds;

  /// When it was opened.
  @TomDbColumn(columnName: 'created_at')
  DateTime? createdAt;

  /// When it was last used.
  @TomDbColumn(columnName: 'last_seen_at')
  DateTime? lastSeenAt;

  /// When it ended.
  @TomDbColumn(columnName: 'ended_at')
  DateTime? endedAt;

  /// [TomSessionEndCause.name].
  @TomDbColumn(columnName: 'end_cause')
  String? endCause;

  /// The address the sign-in policies last decided for.
  @TomDbColumn(columnName: 'address')
  String? address;

  /// The last callout's claims, a JSON object.
  @TomDbColumn(columnName: 'callout_claims')
  String? calloutClaims;

  /// Creates a row; every field defaults for the repository.
  TomSessionRow({
    this.id = -1,
    this.tenantId = '',
    this.version = 0,
    this.sid = '',
    this.username = '',
    this.kind = '',
    this.administrator = false,
    this.staySignedIn = false,
    this.methods = '',
    this.acr = '',
    this.authTime,
    this.secondFactorAt,
    this.stepUpMethod,
    this.client,
    this.device,
    this.actingFor,
    this.parentSid,
    this.application,
    this.samlSessionIndex,
    this.secretHash,
    this.refreshFamily,
    this.refreshGeneration = 0,
    this.refreshHash,
    this.refreshKeyThumbprint,
    this.idleSeconds = 0,
    this.absoluteSeconds = 0,
    this.createdAt,
    this.lastSeenAt,
    this.endedAt,
    this.endCause,
    this.address,
    this.calloutClaims,
  });

  /// The table's DDL as it was first shipped; the reference migration
  /// `[8]-create_tom_session.sql` of the authentication module's tenant tree
  /// reproduces it, and [addSignInStateSql] completes it.
  static const String createTableSql = '''
CREATE TABLE IF NOT EXISTS tom_session (
  id BIGINT NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL DEFAULT 'default',
  version BIGINT NOT NULL DEFAULT 0,
  sid VARCHAR(64) NOT NULL,
  username VARCHAR(255) NOT NULL,
  kind VARCHAR(32) NOT NULL,
  administrator TINYINT(1) NOT NULL DEFAULT 0,
  stay_signed_in TINYINT(1) NOT NULL DEFAULT 0,
  methods VARCHAR(255) NOT NULL,
  acr VARCHAR(128) NOT NULL,
  auth_time DATETIME(6) NULL,
  second_factor_at DATETIME(6) NULL,
  step_up_method VARCHAR(64) NULL,
  client VARCHAR(255) NULL,
  device VARCHAR(255) NULL,
  acting_for VARCHAR(255) NULL,
  parent_sid VARCHAR(64) NULL,
  application VARCHAR(255) NULL,
  saml_session_index VARCHAR(255) NULL,
  secret_hash VARCHAR(64) NULL,
  refresh_family VARCHAR(64) NULL,
  refresh_generation BIGINT NOT NULL DEFAULT 0,
  refresh_hash VARCHAR(64) NULL,
  refresh_jkt VARCHAR(128) NULL,
  idle_seconds BIGINT NOT NULL,
  absolute_seconds BIGINT NOT NULL,
  created_at DATETIME(6) NULL,
  last_seen_at DATETIME(6) NULL,
  ended_at DATETIME(6) NULL,
  end_cause VARCHAR(32) NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_tom_session_sid (tenant_id, sid),
  KEY ix_tom_session_secret (tenant_id, secret_hash),
  KEY ix_tom_session_refresh (tenant_id, refresh_family),
  KEY ix_tom_session_user (tenant_id, username)
);''';

  /// The columns added since: the address the sign-in policies last decided
  /// for and the last callout's claims. The reference migration
  /// `[10]-add_tom_session_sign_in_state.sql` reproduces it; a table made by
  /// [createTableSql] needs it too.
  static const String addSignInStateSql = '''
ALTER TABLE tom_session ADD COLUMN address VARCHAR(64) NULL;
ALTER TABLE tom_session ADD COLUMN callout_claims TEXT NULL;''';

  /// The record this row holds.
  TomSessionRecord toRecord(String? tenant) => TomSessionRecord(
    id: sid,
    tenant: tenant,
    username: username,
    kind: TomSessionKind.parse(kind),
    methods: methods.isEmpty ? [] : methods.split(','),
    acr: acr,
    authTime: (authTime ?? createdAt!).toUtc(),
    secondFactorAt: secondFactorAt?.toUtc(),
    stepUpMethod: stepUpMethod,
    idleLimit: Duration(seconds: idleSeconds),
    absoluteLimit: Duration(seconds: absoluteSeconds),
    createdAt: createdAt!.toUtc(),
    lastSeenAt: (lastSeenAt ?? createdAt!).toUtc(),
    administrator: administrator,
    staySignedIn: staySignedIn,
    client: client,
    device: device,
    actingFor: actingFor,
    parent: parentSid,
    application: application,
    samlSessionIndex: samlSessionIndex,
    secretHash: secretHash,
    refreshFamily: refreshFamily,
    refreshGeneration: refreshGeneration,
    refreshHash: refreshHash,
    refreshKeyThumbprint: refreshKeyThumbprint,
    endedAt: endedAt?.toUtc(),
    endCause: TomSessionEndCause.tryParse(endCause),
    address: address,
    calloutClaims: calloutClaims == null
        ? null
        : (jsonDecode(calloutClaims!) as Map).cast<String, Object?>(),
  );

  /// Takes [record]'s values (all but the surrogate key and the version).
  void take(TomSessionRecord record) {
    sid = record.id;
    username = record.username;
    kind = record.kind.name;
    administrator = record.administrator;
    staySignedIn = record.staySignedIn;
    methods = record.methods.join(',');
    acr = record.acr;
    authTime = record.authTime;
    secondFactorAt = record.secondFactorAt;
    stepUpMethod = record.stepUpMethod;
    client = record.client;
    device = record.device;
    actingFor = record.actingFor;
    parentSid = record.parent;
    application = record.application;
    samlSessionIndex = record.samlSessionIndex;
    secretHash = record.secretHash;
    refreshFamily = record.refreshFamily;
    refreshGeneration = record.refreshGeneration;
    refreshHash = record.refreshHash;
    refreshKeyThumbprint = record.refreshKeyThumbprint;
    idleSeconds = record.idleLimit.inSeconds;
    absoluteSeconds = record.absoluteLimit.inSeconds;
    createdAt = record.createdAt;
    lastSeenAt = record.lastSeenAt;
    endedAt = record.endedAt;
    endCause = record.endCause?.name;
    address = record.address;
    final claims = record.calloutClaims;
    calloutClaims = claims == null ? null : jsonEncode(claims);
  }
}

/// The repository for [TomSessionRow].
class TomSessionRowRepository
    extends TomSqlDatasourceRepository<TomSessionRow, int> {}

/// [TomSessionStore] over `tom_session`, read and written in each tenant's
/// own place under the installed `TomTenancy`.
class TomSqlSessionStore implements TomSessionStore {
  /// The store over [repository].
  TomSqlSessionStore([TomSessionRowRepository? repository])
    : repository = repository ?? TomSessionRowRepository();

  /// The repository.
  final TomSessionRowRepository repository;

  Future<T> _in<T>(String? tenant, Future<T> Function() body) {
    final tenancy = TomTenancy.current;
    if (tenant == null ||
        tenancy == null ||
        TomTenantContext.currentId == tenant) {
      return body();
    }
    return tenancy.runFor(tenant, body);
  }

  Future<TomSessionRow?> _row(String column, String value) async =>
      (await repository.findByQuerySentence('FIND BY $column = :value', {
        'value': value,
      })).firstOrNull;

  @override
  Future<void> insert(TomSessionRecord record) => _in(record.tenant, () async {
    await repository.save(TomSessionRow()..take(record));
  });

  @override
  Future<void> update(TomSessionRecord record) => _in(record.tenant, () async {
    final row = await _row('sid', record.id);
    if (row == null) return;
    await repository.save(row..take(record));
  });

  @override
  Future<bool> rotateRefresh(TomSessionRecord record, int expectedGeneration) =>
      _in(record.tenant, () async {
        final row = await _row('sid', record.id);
        if (row == null || row.refreshGeneration != expectedGeneration) {
          return false;
        }
        try {
          await repository.save(row..take(record));
          return true;
        } on TomOptimisticLockException {
          return false;
        }
      });

  @override
  Future<TomSessionRecord?> read(String? tenant, String id) =>
      _in(tenant, () async => (await _row('sid', id))?.toRecord(tenant));

  @override
  Future<TomSessionRecord?> readBySecretHash(
    String? tenant,
    String secretHash,
  ) => _in(
    tenant,
    () async => (await _row('secret_hash', secretHash))?.toRecord(tenant),
  );

  @override
  Future<TomSessionRecord?> readByRefreshFamily(
    String? tenant,
    String family,
  ) => _in(
    tenant,
    () async => (await _row('refresh_family', family))?.toRecord(tenant),
  );

  @override
  Future<List<TomSessionRecord>> list(
    String? tenant, {
    String? username,
    String? parent,
    String? application,
    bool includeEnded = false,
  }) => _in(tenant, () async {
    final conditions = <String>[
      if (username != null) 'username = :username',
      if (parent != null) 'parent_sid = :parent',
      if (application != null) 'application = :application',
      if (!includeEnded) 'ended_at IS NULL',
    ];
    final rows = conditions.isEmpty
        ? await repository.findAll()
        : await repository.findByQuerySentence(
            'FIND BY ${conditions.join(' AND ')}',
            {
              'username': ?username,
              'parent': ?parent,
              'application': ?application,
            },
          );
    return [for (final row in rows) row.toRecord(tenant)]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  });
}
