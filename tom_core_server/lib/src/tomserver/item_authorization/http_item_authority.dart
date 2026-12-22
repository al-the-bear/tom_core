/// [TomItemAuthority] over the authority's item interface: the kernel's
/// [TomItemAuthorityApiClient] with each tenant's address and credentials.
library;

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../authentication/client_credentials.dart';
import '../cache/item_authorization_changes.dart';
import '../little_things/server_exception.dart';
import 'item_authority.dart';

/// Where a tenant's item authority is and how the application signs in to it:
/// the authority's root [baseUri], and the client-credentials grant at
/// [tokenUri] with [clientId] and [clientSecret] (and [scope]) that gives the
/// application its token.
class TomItemAuthorityConnection {
  /// Creates the connection.
  const TomItemAuthorityConnection({
    required this.baseUri,
    required this.tokenUri,
    required this.clientId,
    required this.clientSecret,
    this.scope,
  });

  /// The authority's root; the API's `/api/v1` is appended.
  final Uri baseUri;

  /// The token endpoint of the application's client-credentials grant.
  final Uri tokenUri;

  /// The application's client id.
  final String clientId;

  /// The application's client secret.
  final String clientSecret;

  /// The scopes the application asks for.
  final String? scope;

  @override
  bool operator ==(Object other) =>
      other is TomItemAuthorityConnection &&
      other.baseUri == baseUri &&
      other.tokenUri == tokenUri &&
      other.clientId == clientId &&
      other.clientSecret == clientSecret &&
      other.scope == scope;

  @override
  int get hashCode =>
      Object.hash(baseUri, tokenUri, clientId, clientSecret, scope);
}

/// A tenant without a [TomItemAuthorityConnection]
/// (`item_authorization.http.no_connection`), or an item key that is not
/// `<type>:<id>` (`item_authorization.http.item_key`).
class TomHttpItemAuthorityException extends TomServerException {
  /// Creates the exception; parameters mirror [TomServerException].
  TomHttpItemAuthorityException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
  });
}

/// The [TomItemAuthority] that calls the authority's item interface
/// ([tomItemAuthorityApi]) over HTTP.
///
/// Per tenant — `TomTenantContext.currentId` when a call is made —
/// [connectionFor] answers the authority's address and the application's
/// credentials. The application's own calls (registration, removal, checks,
/// the accessible-item query, the change feed) carry the token of that
/// tenant's client-credentials grant ([TomClientCredentialsGrant], cached per
/// tenant and asked again once after the authority answers `401`); the user's
/// acts carry the token the caller passes.
///
/// Refusals come back as the kernel client maps them, by the result
/// envelope's code: `UAM-403-ACCESS-DENIED` a
/// [TomItemAuthorityRefusedException], `UAM-404-NOT-FOUND` a
/// [TomItemAuthorityNotFoundException], `UAM-429-RATE-LIMITED` waited out
/// within [maximumRateLimitWait] and then a
/// [TomItemAuthorityRateLimitedException]; `UAM-409-CONFLICT` on the change
/// feed is a [TomItemAuthorizationFeedExpiredException].
class TomHttpItemAuthority implements TomItemAuthority {
  /// An authority per tenant, as [connectionFor] answers it (`null`: the
  /// tenant has none, and a call throws).
  TomHttpItemAuthority({
    required this.connectionFor,
    http.Client? client,
    this.maximumRateLimitWait = const Duration(seconds: 10),
    Future<void> Function(Duration wait)? delay,
  }) : _client = client ?? TomResilientClient(http.Client()),
       _delay = delay;

  /// One authority for every tenant.
  TomHttpItemAuthority.single(
    TomItemAuthorityConnection connection, {
    http.Client? client,
    Duration maximumRateLimitWait = const Duration(seconds: 10),
    Future<void> Function(Duration wait)? delay,
  }) : this(
         connectionFor: (_) => connection,
         client: client,
         maximumRateLimitWait: maximumRateLimitWait,
         delay: delay,
       );

  /// The connection of a tenant (`null` for the default tenant).
  final TomItemAuthorityConnection? Function(String? tenantId) connectionFor;

  /// The longest `retryAfter` a call waits out.
  final Duration maximumRateLimitWait;

  final http.Client _client;
  final Future<void> Function(Duration wait)? _delay;
  final Map<String?, _TenantAuthority> _tenants = {};

  _TenantAuthority _tenant() {
    final tenant = TomTenantContext.currentId;
    final connection = connectionFor(tenant);
    if (connection == null) {
      throw TomHttpItemAuthorityException(
        'item_authorization.http.no_connection',
        'No item authority is configured for tenant ${tenant ?? '(default)'}.',
        parameters: {'tenant': tenant},
      );
    }
    final known = _tenants[tenant];
    if (known != null && known.connection == connection) return known;
    final grant = TomClientCredentialsGrant(
      tokenUri: connection.tokenUri,
      clientId: connection.clientId,
      clientSecret: connection.clientSecret,
      scope: connection.scope,
      client: _client,
    );
    return _tenants[tenant] = _TenantAuthority(
      connection,
      grant,
      _api(connection, grant.token),
    );
  }

  TomItemAuthorityApiClient _api(
    TomItemAuthorityConnection connection,
    Future<String?> Function() token,
  ) => TomItemAuthorityApiClient(
    baseUri: connection.baseUri,
    token: token,
    client: _client,
    maximumRateLimitWait: maximumRateLimitWait,
    delay: _delay,
  );

  /// Runs an application call, asking for a new token once when the
  /// authority refuses the cached one with `401`.
  Future<T> _asApplication<T>(
    Future<T> Function(TomItemAuthorityApiClient api) call,
  ) async {
    final tenant = _tenant();
    try {
      return await call(tenant.api);
    } on TomItemAuthorityTransportException catch (error) {
      if (error.status != 401) rethrow;
      tenant.grant.invalidate();
      return call(tenant.api);
    }
  }

  TomItemAuthorityApiClient _asUser(String userToken) =>
      _api(_tenant().connection, () async => userToken);

  @override
  Future<void> registerItem(
    String itemKey,
    String ownerId, {
    String? parentKey,
    String? label,
    Uri? link,
    String? idempotencyKey,
  }) {
    final (type, id) = _split(itemKey);
    return _asApplication(
      (api) => api.registerItem(
        type,
        id,
        ownerId: ownerId,
        parentExternalId: parentKey == null ? null : _split(parentKey).$2,
        label: label,
        link: link,
        idempotencyKey: idempotencyKey,
      ),
    );
  }

  @override
  Future<void> removeItem(String itemKey) {
    final (type, id) = _split(itemKey);
    return _asApplication((api) => api.removeItem(type, id));
  }

  @override
  Future<List<String?>> checkItemPermission(
    String principalId,
    List<String> items, {
    String? actingFor,
  }) => _asApplication(
    (api) => api.checkItemPermission(principalId, items, actingFor: actingFor),
  );

  @override
  Future<TomAccessibleItemsPage> queryAccessibleItems(
    String principalId,
    String itemType, {
    required String minimumLevel,
    String? actingFor,
    String? page,
  }) async {
    final answer = await _asApplication(
      (api) => api.queryAccessibleItems(
        principalId,
        itemType,
        minimumLevel: minimumLevel,
        actingFor: actingFor,
        page: page,
      ),
    );
    return TomAccessibleItemsPage(
      itemIds: answer.items,
      nextPage: answer.nextPage,
    );
  }

  @override
  Future<TomItemAuthorizationChangePage> readItemAuthorizationChanges(
    String? cursor,
  ) async {
    final TomRemoteItemChangePage answer;
    try {
      answer = await _asApplication(
        (api) => api.readItemAuthorizationChanges(cursor),
      );
    } on TomItemAuthorityConflictException {
      throw TomItemAuthorizationFeedExpiredException(cursor ?? '');
    }
    return TomItemAuthorizationChangePage(
      changes: [
        for (final change in answer.changes)
          TomItemAuthorizationChange.fromJson({
            'item': change.item,
            'subject': change.subject,
            'subjectKind': change.subjectKind,
          }),
      ],
      nextCursor: answer.nextCursor,
      hasMore: answer.hasMore,
    );
  }

  @override
  Future<TomItemAuthorizationRecord> shareItem(
    String userToken,
    TomItemShareRequest request,
  ) async => _record(
    await _asUser(userToken).shareItem(
      request.item,
      subjectKind: request.subjectKind.name,
      subjectId: request.subjectId,
      level: request.level,
      validFrom: request.validFrom,
      validTo: request.validTo,
      notify: request.notify,
      idempotencyKey: request.idempotencyKey,
    ),
  );

  @override
  Future<TomItemAuthorizationRecord> changeItemAuthorization(
    String userToken,
    String authorizationId, {
    String? level,
    DateTime? validTo,
  }) async => _record(
    await _asUser(
      userToken,
    ).changeItemAuthorization(authorizationId, level: level, validTo: validTo),
  );

  @override
  Future<void> revokeItemAuthorization(
    String userToken,
    String authorizationId,
  ) => _asUser(userToken).revokeItemAuthorization(authorizationId);

  @override
  Future<TomSharedItemsPage> listItemsSharedWithMe(
    String userToken, {
    String? itemType,
    String? page,
  }) async {
    final answer = await _asUser(
      userToken,
    ).listItemsSharedWithMe(itemType: itemType, page: page);
    return TomSharedItemsPage(
      authorizations: [for (final entry in answer.items) _record(entry)],
      nextPage: answer.nextPage,
    );
  }
}

TomItemAuthorizationRecord _record(TomRemoteItemAuthorization entry) =>
    TomItemAuthorizationRecord(
      id: entry.id,
      item: entry.item,
      subjectKind: entry.subjectKind == TomShareSubjectKind.group.name
          ? TomShareSubjectKind.group
          : TomShareSubjectKind.user,
      subjectId: entry.subjectId,
      level: entry.level,
      validFrom: entry.validFrom,
      validTo: entry.validTo,
    );

(String, String) _split(String itemKey) {
  final colon = itemKey.indexOf(':');
  if (colon <= 0 || colon == itemKey.length - 1) {
    throw TomHttpItemAuthorityException(
      'item_authorization.http.item_key',
      'An item key is <type>:<id>, not $itemKey.',
      parameters: {'item': itemKey},
    );
  }
  return (itemKey.substring(0, colon), itemKey.substring(colon + 1));
}

class _TenantAuthority {
  _TenantAuthority(this.connection, this.grant, this.api);

  final TomItemAuthorityConnection connection;
  final TomClientCredentialsGrant grant;
  final TomItemAuthorityApiClient api;
}
