/// The one-time protocol state of the authorization server and the identity
/// protocols: authorization codes, pushed-request URIs, device and user codes,
/// domain hand-over codes, and the ids a protocol accepts once (DPoP proofs
/// and nonces, client assertions, workload tokens, inbound logout tokens,
/// SAML logout requests, received authentication requests, received Security
/// Event Tokens).
///
/// One store ([TomProtocolStateStore]) with take-once semantics: what one node
/// [put], the first [take] on any node answers and removes, and every later
/// take answers nothing; [acceptOnce] answers `true` to the first presentation
/// of an id and `false` to every later one within its lifetime.
///
/// Every entry is the tenant's in context and expires on its own after its
/// lifetime plus [TomProtocolStateStore.skew]. The shared implementation
/// ([TomSqlProtocolStateStore]) keeps it in a **tenant table**
/// (`tom_protocol_state`, [protocolStateTable]) in the tenant's own
/// placement — never in a system table — keyed by the tenant, the kind and the
/// SHA-256 of the key, so a code never stands in the database in clear. The
/// table is left out of every tenant backup and restore
/// (`TomTenancy.leftOutOfBackups`): a restore can never bring back a code or
/// an id that was already used.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import '../datasources/framework_table.dart';
import '../datasources/sql_datasource.dart';
import '../datasources/sql_instant.dart';
import '../little_things/server_exception.dart';

/// What a one-time entry is, each with its own key space.
enum TomProtocolStateKind {
  /// An authorization code with what its exchange needs (PKCE challenge,
  /// nonce, redirect URI, client, subject, session, scopes, `auth_time`,
  /// `acr`, `amr`); taken once.
  authorizationCode('code'),

  /// A pushed authorization request's `request_uri` (RFC 9126, 60 s).
  parRequestUri('par'),

  /// A device code of the device authorization grant (RFC 8628).
  deviceCode('device'),

  /// A user code of the device authorization grant.
  userCode('user_code'),

  /// A domain hand-over code.
  domainHandOver('handover'),

  /// A DPoP proof's `jti` (RFC 9449), accepted once.
  dpopProof('dpop_jti'),

  /// A DPoP nonce the server issued.
  dpopNonce('dpop_nonce'),

  /// A client assertion's `jti` (RFC 7523), accepted once.
  clientAssertion('client_assertion'),

  /// A workload token's id, accepted once.
  workloadToken('workload'),

  /// An inbound logout token's `jti`, accepted once.
  logoutToken('logout_token'),

  /// A received SAML logout request's id, accepted once.
  samlLogoutRequest('saml_logout'),

  /// The progress of an identity provider's single logout, under the id of
  /// the `LogoutRequest` it awaits the answer to; taken once.
  samlLogoutChain('saml_logout_chain'),

  /// A received authentication request's id, accepted once.
  authenticationRequest('authn_request'),

  /// A received Security Event Token's `jti`, accepted once.
  securityEventToken('set'),

  /// What a refresh family was granted (client, subject, scope), read at
  /// every refresh for as long as its session lives.
  refreshGrant('refresh_grant'),

  /// A rotated refresh token within its reuse grace, with the token it was
  /// rotated to; taken once by a concurrent refresh.
  refreshGrace('refresh_grace');

  const TomProtocolStateKind(this.wireName);

  /// The name the kind is stored under.
  final String wireName;
}

/// A store could not be used: its data source is not registered
/// (`protocol_state.store.unknown_datasource`).
class TomProtocolStateException extends TomServerException {
  /// Creates the exception; parameters mirror [TomServerException].
  TomProtocolStateException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  }) : super(clientThrow: false);
}

/// The one-time protocol state of the tenant in context; see the library
/// documentation.
abstract interface class TomProtocolStateStore {
  /// The clock skew added to every lifetime.
  Duration get skew;

  /// Keeps [payload] under [key] of [kind] for [lifetime] (plus [skew]).
  /// Answers `false`, keeping nothing, while an entry under that key is held
  /// and not expired.
  Future<bool> put(
    TomProtocolStateKind kind,
    String key,
    Map<String, Object?> payload, {
    required Duration lifetime,
  });

  /// The payload of the entry under [key] of [kind], left in place; `null`
  /// when there is none or it expired.
  Future<Map<String, Object?>?> read(TomProtocolStateKind kind, String key);

  /// Takes the entry under [key] of [kind]: its payload, removed so that no
  /// other take — on this node or another — answers it; `null` when there is
  /// none, it expired or it was taken.
  Future<Map<String, Object?>?> take(TomProtocolStateKind kind, String key);

  /// Whether [id] of [kind] is presented for the first time within
  /// [lifetime] (plus [skew]): `true` once, `false` for a replay.
  Future<bool> acceptOnce(
    TomProtocolStateKind kind,
    String id, {
    required Duration lifetime,
  });

  /// Removes the expired entries of the tenant in context; answers how many.
  Future<int> expire();
}

/// The tenant column's value for the tenant in context: its id, or `''`
/// outside tenancy.
String _tenant() => TomTenantContext.currentId ?? '';

/// The key as stored: the base64url SHA-256 of [key], so a code or id never
/// stands in clear.
String protocolStateKeyHash(String key) => base64Url
    .encode(crypto.sha256.convert(utf8.encode(key)).bytes)
    .replaceAll('=', '');

/// The [TomProtocolStateStore] of one process, in memory: for a single node
/// and for tests. Entries of different tenants never meet.
class TomMemoryProtocolStateStore implements TomProtocolStateStore {
  /// A store; [clock] answers the time (the framework's clock by default).
  TomMemoryProtocolStateStore({
    this.skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _clock = clock ?? tomNow;

  @override
  final Duration skew;

  final DateTime Function() _clock;
  final Map<String, ({Map<String, Object?> payload, DateTime notAfter})>
  _entries = {};

  String _key(TomProtocolStateKind kind, String key) =>
      '${_tenant()}\u0000${kind.wireName}\u0000$key';

  @override
  Future<bool> put(
    TomProtocolStateKind kind,
    String key,
    Map<String, Object?> payload, {
    required Duration lifetime,
  }) async {
    final now = _clock();
    final id = _key(kind, key);
    final held = _entries[id];
    if (held != null && held.notAfter.isAfter(now)) return false;
    _entries[id] = (
      payload: Map.unmodifiable(payload),
      notAfter: now.add(lifetime + skew),
    );
    return true;
  }

  @override
  Future<Map<String, Object?>?> read(
    TomProtocolStateKind kind,
    String key,
  ) async {
    final held = _entries[_key(kind, key)];
    if (held == null || !held.notAfter.isAfter(_clock())) return null;
    return held.payload;
  }

  @override
  Future<Map<String, Object?>?> take(
    TomProtocolStateKind kind,
    String key,
  ) async {
    final held = _entries.remove(_key(kind, key));
    if (held == null || !held.notAfter.isAfter(_clock())) return null;
    return held.payload;
  }

  @override
  Future<bool> acceptOnce(
    TomProtocolStateKind kind,
    String id, {
    required Duration lifetime,
  }) => put(kind, id, const {}, lifetime: lifetime);

  @override
  Future<int> expire() async {
    final now = _clock();
    final prefix = '${_tenant()}\u0000';
    final before = _entries.length;
    _entries.removeWhere(
      (key, entry) => key.startsWith(prefix) && !entry.notAfter.isAfter(now),
    );
    return before - _entries.length;
  }
}

/// The default name of the one-time protocol state table.
const String defaultProtocolStateTable = 'tom_protocol_state';

/// The one-time protocol state table [table], declared once: a **tenant
/// table**, one row per entry, keyed by the tenant (`''` outside tenancy),
/// the kind and the key's SHA-256; `payload` is JSON, `not_after` when the
/// entry expires. Left out of tenant backups (`TomTenancy.leftOutOfBackups`).
TomFrameworkTable protocolStateTable(String table) => TomFrameworkTable(
  name: table,
  origin: 'protocolStateTable',
  kind: TomTableKind.tenant,
  columns: const [
    TomFrameworkColumn('tenant', 'VARCHAR(32)'),
    TomFrameworkColumn('kind', 'VARCHAR(32)'),
    TomFrameworkColumn('state_key', 'VARCHAR(64)'),
    TomFrameworkColumn('payload', 'TEXT'),
    TomFrameworkColumn('not_after', 'DATETIME(6)'),
  ],
  primaryKey: const ['tenant', 'kind', 'state_key'],
  keys: const [
    TomFrameworkKey('not_after', ['not_after']),
  ],
);

/// The shared [TomProtocolStateStore]: [protocolStateTable] in the placement
/// of the tenant in context, so every node of the cluster takes an entry once.
///
/// A [take] is one conditional `DELETE`: of two nodes taking one code, one
/// deletes the row and answers its payload, the other deletes nothing and
/// answers `null`. A [put] is one insert whose primary key is the entry's; a
/// row past its `not_after` is taken over by one conditional update. Every
/// hundredth write sweeps the expired rows of the tenant.
class TomSqlProtocolStateStore implements TomProtocolStateStore {
  /// The store on the data source registered as [datasourceName], placed per
  /// tenant at each call; creates its table on first use in each placement
  /// unless [createSchema] is false.
  TomSqlProtocolStateStore(
    String this.datasourceName, {
    this.table = defaultProtocolStateTable,
    this.createSchema = true,
    this.skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : _fixed = null,
       _clock = clock ?? tomNow;

  /// The store over [datasource], placed per tenant at each call.
  TomSqlProtocolStateStore.over(
    TomDataSource datasource, {
    this.table = defaultProtocolStateTable,
    this.createSchema = true,
    this.skew = const Duration(seconds: 60),
    DateTime Function()? clock,
  }) : datasourceName = null,
       _fixed = datasource,
       _clock = clock ?? tomNow;

  /// The registered data source's name, or `null` for [TomSqlProtocolStateStore.over].
  final String? datasourceName;

  /// The table's name.
  final String table;

  /// Whether the store creates its table on first use.
  final bool createSchema;

  @override
  final Duration skew;

  final TomDataSource? _fixed;
  final DateTime Function() _clock;
  late final TomFrameworkTable _rows = protocolStateTable(table);
  final Expando<TomSchemaProvisioning> _schemas = Expando();
  int _writes = 0;

  static const Map<String, String> _columns = {
    'tenant': ':tenant',
    'kind': ':kind',
    'state_key': ':stateKey',
    'payload': ':payload',
    'not_after': ':notAfter',
  };

  /// The tenant's placement of the data source, its table created.
  Future<TomDataSource> _datasource() async {
    final fixed = _fixed;
    final TomDataSource placed;
    if (fixed != null) {
      placed = _rows.placed(fixed);
    } else {
      final info = TomDataSourceInfo.getBaseDataSourceInfo(datasourceName!);
      if (info == null) {
        throw TomProtocolStateException(
          'protocol_state.store.unknown_datasource',
          "The protocol state store's data source '$datasourceName' is not "
              'registered.',
          parameters: {'datasource': datasourceName},
        );
      }
      placed = _rows.placedInfo(info).datasource;
    }
    if (createSchema) {
      await (_schemas[placed] ??= TomSchemaProvisioning()).ensure(
        () => _rows.create(placed),
      );
    }
    return placed;
  }

  Map<String, Object?> _keyOf(TomProtocolStateKind kind, String key) => {
    'tenant': _tenant(),
    'kind': kind.wireName,
    'stateKey': protocolStateKeyHash(key),
  };

  static const String _where =
      'tenant = :tenant AND kind = :kind AND state_key = :stateKey';

  @override
  Future<bool> put(
    TomProtocolStateKind kind,
    String key,
    Map<String, Object?> payload, {
    required Duration lifetime,
  }) async {
    final ds = await _datasource();
    await _sweepNow();
    final now = _clock();
    final row = {
      ..._keyOf(kind, key),
      'payload': jsonEncode(payload),
      'notAfter': sqlInstant(now.add(lifetime + skew)),
    };
    final inserted = await ds.executeCommand(
      _rows.insertRow(ds.sqlDialect, _columns, ignoreConflict: true),
      row,
    );
    if (inserted != BigInt.zero) return true;
    // Held before: only an expired entry is taken over, by one conditional
    // statement, so two writers cannot both win it.
    final taken = await ds.executeCommand(
      'UPDATE $table SET payload = :payload, not_after = :notAfter '
      'WHERE $_where AND not_after <= :now',
      {...row, 'now': sqlInstant(now)},
    );
    return taken != BigInt.zero;
  }

  @override
  Future<Map<String, Object?>?> read(
    TomProtocolStateKind kind,
    String key,
  ) async {
    final ds = await _datasource();
    final read = await (ds as TomSqlDatasource).executeResult(
      'SELECT payload FROM $table WHERE $_where AND not_after > :now',
      {..._keyOf(kind, key), 'now': sqlInstant(_clock())},
    );
    final payload = read.rows.isEmpty ? null : read.rows.first.text('payload');
    if (payload == null) return null;
    final decoded = jsonDecode(payload);
    return decoded is Map ? decoded.cast<String, Object?>() : const {};
  }

  @override
  Future<Map<String, Object?>?> take(
    TomProtocolStateKind kind,
    String key,
  ) async {
    final ds = await _datasource();
    final where = {..._keyOf(kind, key), 'now': sqlInstant(_clock())};
    // A row is read through the SQL data source's raw result: the payload is
    // free JSON, not an entity.
    final read = await (ds as TomSqlDatasource).executeResult(
      'SELECT payload FROM $table WHERE $_where AND not_after > :now',
      where,
    );
    if (read.rows.isEmpty) return null;
    final payload = read.rows.first.text('payload');
    // The delete decides: of two takers, one deletes the row.
    final deleted = await ds.executeCommand(
      'DELETE FROM $table WHERE $_where AND not_after > :now',
      where,
    );
    if (deleted == BigInt.zero || payload == null) return null;
    final decoded = jsonDecode(payload);
    return decoded is Map ? decoded.cast<String, Object?>() : const {};
  }

  @override
  Future<bool> acceptOnce(
    TomProtocolStateKind kind,
    String id, {
    required Duration lifetime,
  }) => put(kind, id, const {}, lifetime: lifetime);

  @override
  Future<int> expire() async {
    final ds = await _datasource();
    return (await ds.executeCommand(
      'DELETE FROM $table WHERE tenant = :tenant AND not_after <= :now',
      {'tenant': _tenant(), 'now': sqlInstant(_clock())},
    )).toInt();
  }

  /// Every hundredth write sweeps the expired entries.
  Future<void> _sweepNow() async {
    if (++_writes % 100 != 0) return;
    try {
      await expire();
    } on TomException catch (e) {
      // An expired entry answers nothing; the next sweep retries.
      tomLog.warn('Sweeping the protocol state failed: $e');
    }
  }

  /// Deletes every entry of the tenant in context. Test support.
  Future<void> deleteAll() async {
    final ds = await _datasource();
    await ds.executeCommand('DELETE FROM $table WHERE tenant = :tenant', {
      'tenant': _tenant(),
    });
  }
}
