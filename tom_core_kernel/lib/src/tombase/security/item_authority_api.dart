/// The item interface of an item-authorization authority — Tom UAM — as a
/// remote API, and a client of it that needs neither Flutter nor a server.
///
/// [tomItemAuthorityApi] declares the eleven operations an application calls:
/// one `POST` per operation at `/api/v1/<operationName>`, JSON in and out.
/// Every answer is the operation contract's result envelope inside a `2xx`:
///
/// ```json
/// {"ok": true,  "value": {...}}
/// {"ok": false, "error": {"code": "UAM-403-ACCESS-DENIED",
///                         "messageKey": "...", "params": {...},
///                         "requestId": "...", "retryAfter": 30}}
/// ```
///
/// A refusal is never an HTTP status: [TomItemAuthorityApiClient] reads the
/// envelope's error arm and throws by its `code` — `UAM-403-ACCESS-DENIED` a
/// [TomItemAuthorityRefusedException], `UAM-404-NOT-FOUND` a
/// [TomItemAuthorityNotFoundException], `UAM-409-CONFLICT` a
/// [TomItemAuthorityConflictException], any other a
/// [TomItemAuthorityException]. `UAM-429-RATE-LIMITED` is waited out for the
/// envelope's `retryAfter` while that stays within a bound, and thrown as a
/// [TomItemAuthorityRateLimitedException] past it. A non-`2xx` status is a
/// transport failure ([TomItemAuthorityTransportException]).
///
/// The client takes items as resource keys, `<type>:<id>`, and sends each as
/// the interface's `itemRef`, `{"itemType": ..., "externalId": ...}`
/// ([TomItemAuthorityApiClient.itemRefOf]); the change feed answers keys.
/// Levels are the level names of their type; the authority's `none` is
/// `null`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_basics/tom_basics.dart';

import '../http_connection/endpoints_apis.dart';
import '../http_connection/httpmethods.dart';
import '../http_connection/resilience.dart';
import '../little_things/exception_base.dart';

/// The id of the item-authority API in the remote-API registry.
const String tomItemAuthorityApiId = 'itemAuthority';

/// The operations of [tomItemAuthorityApi], each the endpoint id and the last
/// segment of its path.
abstract final class TomItemAuthorityOperations {
  /// The levels a principal holds on up to 100 items.
  static const String checkItemPermission = 'checkItemPermission';

  /// One page of the items of a type a principal reaches.
  static const String queryAccessibleItems = 'queryAccessibleItems';

  /// The authorization changes after a cursor.
  static const String readItemAuthorizationChanges =
      'readItemAuthorizationChanges';

  /// Registers an item of the application.
  static const String registerItem = 'registerItem';

  /// Removes an item of the application.
  static const String removeItem = 'removeItem';

  /// Shares an item, as the signed-in user.
  static const String shareItem = 'shareItem';

  /// Changes an authorization, as the signed-in user.
  static const String changeItemAuthorization = 'changeItemAuthorization';

  /// Revokes an authorization, as the signed-in user.
  static const String revokeItemAuthorization = 'revokeItemAuthorization';

  /// The authorizations shared with the signed-in user.
  static const String listItemsSharedWithMe = 'listItemsSharedWithMe';

  /// Who has access to an item, and the caller's own level on it.
  static const String listItemAuthorizations = 'listItemAuthorizations';

  /// The users and groups an item may be shared with.
  static const String searchShareSubjects = 'searchShareSubjects';

  /// Every operation, in declaration order.
  static const List<String> all = [
    checkItemPermission,
    queryAccessibleItems,
    readItemAuthorizationChanges,
    registerItem,
    removeItem,
    shareItem,
    changeItemAuthorization,
    revokeItemAuthorization,
    listItemsSharedWithMe,
    listItemAuthorizations,
    searchShareSubjects,
  ];
}

/// The error codes of the result envelope the client maps.
abstract final class TomItemAuthorityErrorCodes {
  /// The caller may not do it.
  static const String accessDenied = 'UAM-403-ACCESS-DENIED';

  /// What the request names does not exist.
  static const String notFound = 'UAM-404-NOT-FOUND';

  /// The request conflicts with the state — on the change feed, a cursor the
  /// feed no longer holds.
  static const String conflict = 'UAM-409-CONFLICT';

  /// Too many requests; the envelope's `retryAfter` says when to come back.
  static const String rateLimited = 'UAM-429-RATE-LIMITED';
}

/// The item-authority API: every operation of [TomItemAuthorityOperations] as
/// `POST /api/v1/<operation>` with a JSON object in and the result envelope
/// out. The authority serves it; a Tom application calls it through
/// [TomItemAuthorityApiClient].
final TomApi tomItemAuthorityApi = TomApi(
  id: tomItemAuthorityApiId,
  name: 'Item authority API',
  description:
      'The item interface of an item-authorization authority (Tom UAM): '
      'registering items, checks, the accessible-item query, the change feed, '
      'and the signed-in user\'s shares.',
  uri: '/api/v1',
  endpoints: [
    for (final operation in TomItemAuthorityOperations.all)
      TomApiEndpoint<Map<String, Object?>, Map<String, Object?>>(
        id: operation,
        uri: '/$operation',
        method: TomHttpMethod.post,
        description: 'The authority\'s $operation operation.',
      ),
  ],
);

/// Registers [tomItemAuthorityApi] in the remote-API registry; idempotent.
void registerTomItemAuthorityApi() {
  tomRemoteApis.register(tomItemAuthorityApi);
}

/// The authority answered a request with the result envelope's error arm.
class TomItemAuthorityException extends TomException {
  /// An error of [code] for [operation].
  TomItemAuthorityException(
    this.operation,
    this.code, {
    this.messageKey,
    this.params = const {},
    this.requestId,
    String key = 'item_authority.error',
  }) : super(
         key,
         'The item authority refused $operation with $code'
         '${messageKey == null ? '' : ' ($messageKey)'}.',
         parameters: {
           'operation': operation,
           'code': code,
           'messageKey': ?messageKey,
           'requestId': ?requestId,
         },
       );

  /// The operation that was refused.
  final String operation;

  /// The envelope's error code, e.g. `UAM-403-ACCESS-DENIED`.
  final String code;

  /// The envelope's message key — the authority's error key.
  final String? messageKey;

  /// The envelope's message parameters.
  final Map<String, Object?> params;

  /// The authority's id of the request, for its logs.
  final String? requestId;
}

/// `UAM-403-ACCESS-DENIED`: the caller may not do what it asked.
class TomItemAuthorityRefusedException extends TomItemAuthorityException {
  /// The refusal of [operation].
  TomItemAuthorityRefusedException(
    String operation, {
    super.messageKey,
    super.params,
    super.requestId,
  }) : super(
         operation,
         TomItemAuthorityErrorCodes.accessDenied,
         key: 'item_authority.access_denied',
       );
}

/// `UAM-404-NOT-FOUND`: what the request names does not exist.
class TomItemAuthorityNotFoundException extends TomItemAuthorityException {
  /// The not-found answer to [operation].
  TomItemAuthorityNotFoundException(
    String operation, {
    super.messageKey,
    super.params,
    super.requestId,
  }) : super(
         operation,
         TomItemAuthorityErrorCodes.notFound,
         key: 'item_authority.not_found',
       );
}

/// `UAM-409-CONFLICT`: the request conflicts with the authority's state.
class TomItemAuthorityConflictException extends TomItemAuthorityException {
  /// The conflict answer to [operation].
  TomItemAuthorityConflictException(
    String operation, {
    super.messageKey,
    super.params,
    super.requestId,
  }) : super(
         operation,
         TomItemAuthorityErrorCodes.conflict,
         key: 'item_authority.conflict',
       );
}

/// `UAM-429-RATE-LIMITED` with a [retryAfter] beyond the client's bound.
class TomItemAuthorityRateLimitedException extends TomItemAuthorityException {
  /// The rate limit on [operation].
  TomItemAuthorityRateLimitedException(
    String operation, {
    this.retryAfter,
    super.messageKey,
    super.params,
    super.requestId,
  }) : super(
         operation,
         TomItemAuthorityErrorCodes.rateLimited,
         key: 'item_authority.rate_limited',
       );

  /// How long the authority asked to wait, or `null` when it did not say.
  final Duration? retryAfter;
}

/// The authority could not be reached or answered outside the envelope: a
/// non-`2xx` status, or a body that is no result envelope.
class TomItemAuthorityTransportException extends TomException {
  /// A failure of [operation] with [status] (`null` when nothing answered).
  TomItemAuthorityTransportException(
    this.operation,
    this.status, {
    this.errorKey,
    Object? rootException,
  }) : super(
         'item_authority.transport',
         'The item authority answered $operation with '
             '${status ?? 'no response'}${errorKey == null ? '' : ' ($errorKey)'}.',
         parameters: {
           'operation': operation,
           'status': ?status,
           'errorKey': ?errorKey,
         },
         rootException: rootException,
       );

  /// The operation.
  final String operation;

  /// The HTTP status, or `null` when the body was the problem.
  final int? status;

  /// The error key of tom_core's error envelope, when the body carried one.
  final String? errorKey;
}

/// One item authorization as the authority answers it.
class TomRemoteItemAuthorization {
  /// Creates the authorization.
  const TomRemoteItemAuthorization({
    required this.id,
    required this.item,
    required this.subjectKind,
    required this.subjectId,
    required this.level,
    this.subjectName,
    this.validFrom,
    this.validTo,
  });

  /// Reads the authority's JSON form.
  factory TomRemoteItemAuthorization.fromJson(Map<String, Object?> json) =>
      TomRemoteItemAuthorization(
        id: json['id'] as String,
        item: json['item'] as String? ?? '',
        subjectKind: json['subjectKind'] as String? ?? 'user',
        subjectId: json['subjectId'] as String? ?? '',
        subjectName: json['subjectName'] as String?,
        level: json['level'] as String? ?? '',
        validFrom: _dateOf(json['validFrom']),
        validTo: _dateOf(json['validTo']),
      );

  /// The authorization's id at the authority.
  final String id;

  /// The item key, `<type>:<id>`.
  final String item;

  /// `user` or `group`.
  final String subjectKind;

  /// The user or group.
  final String subjectId;

  /// The subject's display name, when the authority gave it.
  final String? subjectName;

  /// The level, a level name of the item's type.
  final String level;

  /// When it starts, or `null` for at once.
  final DateTime? validFrom;

  /// When it ends, or `null` for never.
  final DateTime? validTo;
}

/// One page of item ids a principal reaches.
class TomRemoteItemPage {
  /// Creates the page.
  const TomRemoteItemPage(this.items, {this.nextPage});

  /// The application's ids of the items (the part after `<type>:`).
  final List<String> items;

  /// The next page's token, `null` on the last.
  final String? nextPage;
}

/// One page of authorizations, with the caller's own level on the item when
/// the operation answers it.
class TomRemoteItemAuthorizationPage {
  /// Creates the page.
  const TomRemoteItemAuthorizationPage(
    this.items, {
    this.callerLevel,
    this.nextPage,
  });

  /// The authorizations.
  final List<TomRemoteItemAuthorization> items;

  /// The caller's level on the item (`listItemAuthorizations`), else `null`.
  final String? callerLevel;

  /// The next page's token, `null` on the last.
  final String? nextPage;
}

/// One change of the authority's change feed: something about [item] — for
/// [subject] alone when it names one — changed.
class TomRemoteItemChange {
  /// Creates the change.
  const TomRemoteItemChange(this.item, {this.subject, this.subjectKind});

  /// The item key.
  final String item;

  /// The user or group the change is about, or `null` for everyone.
  final String? subject;

  /// `user` or `group`, when [subject] is set.
  final String? subjectKind;
}

/// One page of the change feed.
class TomRemoteItemChangePage {
  /// Creates the page.
  const TomRemoteItemChangePage(
    this.changes, {
    required this.nextCursor,
    this.hasMore = false,
  });

  /// The changes, oldest first.
  final List<TomRemoteItemChange> changes;

  /// The cursor to read on from.
  final String nextCursor;

  /// Whether more changes wait behind [nextCursor].
  final bool hasMore;
}

/// A user or group an item may be shared with.
class TomRemoteShareSubject {
  /// Creates the subject.
  const TomRemoteShareSubject({
    required this.id,
    required this.displayName,
    required this.kind,
  });

  /// The user's or group's id.
  final String id;

  /// What the share dialog shows.
  final String displayName;

  /// `user` or `group`.
  final String kind;
}

/// A client of [tomItemAuthorityApi] at [baseUri], free of Flutter and of the
/// server.
///
/// Every request carries `Authorization: Bearer <token>` with the token
/// [token] answers per request — the application's token for its own calls,
/// the signed-in user's for the user's — and goes through [client], by default
/// a [TomResilientClient]. Error arms are mapped by their code (see the
/// library comment); `UAM-429-RATE-LIMITED` is retried after its `retryAfter`
/// at most [maximumRateLimitRetries] times, and only while the wait is at
/// most [maximumRateLimitWait].
class TomItemAuthorityApiClient {
  /// A client of the authority at [baseUri].
  TomItemAuthorityApiClient({
    required this.baseUri,
    required this.token,
    http.Client? client,
    this.maximumRateLimitWait = const Duration(seconds: 10),
    this.maximumRateLimitRetries = 2,
    Future<void> Function(Duration wait)? delay,
  }) : _client = client ?? TomResilientClient(http.Client()),
       _delay = delay ?? Future<void>.delayed {
    registerTomItemAuthorityApi();
  }

  /// The authority's root; the API's `/api/v1` is appended.
  final Uri baseUri;

  /// The bearer token of a request, asked per request.
  final FutureOr<String?> Function() token;

  /// The longest `retryAfter` the client waits out.
  final Duration maximumRateLimitWait;

  /// How often one call is retried after a rate limit.
  final int maximumRateLimitRetries;

  final http.Client _client;
  final Future<void> Function(Duration wait) _delay;

  /// The levels [principalId] holds on each of [items] (keys, sent as
  /// `itemRef`s), in request order; `null` where it holds none (the
  /// authority's [noLevel]).
  Future<List<String?>> checkItemPermission(
    String principalId,
    List<String> items, {
    String? actingFor,
  }) async {
    final value = await call(TomItemAuthorityOperations.checkItemPermission, {
      'principalId': principalId,
      'itemRef': [for (final item in items) itemRefOf(item)],
      'actingFor': ?actingFor,
    });
    return [
      for (final level in value['levels'] as List? ?? const [])
        level == noLevel ? null : level as String?,
    ];
  }

  /// One page of the ids of the items of [itemType] [principalId] reaches at
  /// [minimumLevel] or above.
  Future<TomRemoteItemPage> queryAccessibleItems(
    String principalId,
    String itemType, {
    required String minimumLevel,
    String? actingFor,
    String? page,
  }) async {
    final value = await call(TomItemAuthorityOperations.queryAccessibleItems, {
      'principalId': principalId,
      'itemType': itemType,
      'minimumLevel': minimumLevel,
      'actingFor': ?actingFor,
      'page': ?page,
    });
    return TomRemoteItemPage([
      for (final id in value['items'] as List? ?? const []) '$id',
    ], nextPage: value['nextPage'] as String?);
  }

  /// The changes after [cursor] (`null`: from the current position).
  Future<TomRemoteItemChangePage> readItemAuthorizationChanges(
    String? cursor,
  ) async {
    final value = await call(
      TomItemAuthorityOperations.readItemAuthorizationChanges,
      {'cursor': cursor},
    );
    return TomRemoteItemChangePage(
      [
        for (final entry in value['changes'] as List? ?? const [])
          if (entry is Map)
            TomRemoteItemChange(
              entry['item'] as String,
              subject: entry['subject'] as String?,
              subjectKind: entry['subjectKind'] as String?,
            ),
      ],
      nextCursor: value['nextCursor'] as String? ?? cursor ?? '',
      hasMore: value['hasMore'] as bool? ?? false,
    );
  }

  /// Registers item [externalId] of [itemType] — updates it when registered.
  /// [parentExternalId] is the application's id of the parent item; [ownerId]
  /// the item's owner.
  Future<void> registerItem(
    String itemType,
    String externalId, {
    String? ownerId,
    String? parentExternalId,
    String? label,
    Uri? link,
    String? idempotencyKey,
  }) => call(TomItemAuthorityOperations.registerItem, {
    'itemType': itemType,
    'externalId': externalId,
    'ownerId': ?ownerId,
    'parentExternalId': ?parentExternalId,
    'label': ?label,
    'link': ?link?.toString(),
    'idempotencyKey': ?idempotencyKey,
  });

  /// Removes item [externalId] of [itemType] with its authorizations.
  Future<void> removeItem(String itemType, String externalId) => call(
    TomItemAuthorityOperations.removeItem,
    {'itemType': itemType, 'externalId': externalId},
  );

  /// Shares [item] (a key, sent as its `itemRef`) with [subjectKind]
  /// [subjectId] at [level].
  Future<TomRemoteItemAuthorization> shareItem(
    String item, {
    required String subjectKind,
    required String subjectId,
    required String level,
    DateTime? validFrom,
    DateTime? validTo,
    bool? notify,
    String? idempotencyKey,
  }) async {
    final value = await call(TomItemAuthorityOperations.shareItem, {
      'itemRef': itemRefOf(item),
      'subjectKind': subjectKind,
      'subjectId': subjectId,
      'level': level,
      'validFrom': ?validFrom?.toUtc().toIso8601String(),
      'validTo': ?validTo?.toUtc().toIso8601String(),
      'notify': ?notify,
      'idempotencyKey': ?idempotencyKey,
    });
    return _authorizationOf(value);
  }

  /// Changes the level or the end of authorization [authorizationId].
  Future<TomRemoteItemAuthorization> changeItemAuthorization(
    String authorizationId, {
    String? level,
    DateTime? validTo,
  }) async {
    final value =
        await call(TomItemAuthorityOperations.changeItemAuthorization, {
          'itemAuthorizationId': authorizationId,
          'level': ?level,
          'validTo': ?validTo?.toUtc().toIso8601String(),
        });
    return _authorizationOf(value);
  }

  /// Revokes authorization [authorizationId]; answers its state.
  Future<String?> revokeItemAuthorization(String authorizationId) async {
    final value = await call(
      TomItemAuthorityOperations.revokeItemAuthorization,
      {'itemAuthorizationId': authorizationId},
    );
    return value['state'] as String?;
  }

  /// One page of the authorizations shared with the caller.
  Future<TomRemoteItemAuthorizationPage> listItemsSharedWithMe({
    String? itemType,
    String? page,
  }) async {
    final value = await call(TomItemAuthorityOperations.listItemsSharedWithMe, {
      'itemType': ?itemType,
      'page': ?page,
    });
    return _authorizationPageOf(value);
  }

  /// One page of who has access to [item], with the caller's own level.
  Future<TomRemoteItemAuthorizationPage> listItemAuthorizations(
    String item, {
    String? page,
  }) async {
    final value = await call(
      TomItemAuthorityOperations.listItemAuthorizations,
      {'itemRef': itemRefOf(item), 'page': ?page},
    );
    return _authorizationPageOf(value);
  }

  /// The users and groups [item] may be shared with whose name starts with
  /// [query]; [kinds] narrows them to `user` or `group`.
  Future<List<TomRemoteShareSubject>> searchShareSubjects(
    String query, {
    required String item,
    List<String>? kinds,
  }) async {
    final value = await call(TomItemAuthorityOperations.searchShareSubjects, {
      'query': query,
      'itemRef': itemRefOf(item),
      'kinds': ?kinds,
    });
    return [
      for (final entry in value['subjects'] as List? ?? const [])
        if (entry is Map)
          TomRemoteShareSubject(
            id: entry['id'] as String,
            displayName:
                entry['displayName'] as String? ?? entry['id'] as String,
            kind: entry['kind'] as String? ?? 'user',
          ),
    ];
  }

  /// The level the authority answers for "no level".
  static const String noLevel = 'none';

  /// The `itemRef` of item [key] (`<type>:<id>`): its item type and the
  /// application's id of it, `{"itemType": ..., "externalId": ...}`. The id is
  /// everything after the first `:`.
  ///
  /// Throws [FormatException] for a key without a type or an id.
  static Map<String, String> itemRefOf(String key) {
    final colon = key.indexOf(':');
    if (colon <= 0 || colon == key.length - 1) {
      throw FormatException('An item key is <type>:<id>', key);
    }
    return {
      'itemType': key.substring(0, colon),
      'externalId': key.substring(colon + 1),
    };
  }

  /// Calls [operation] with [request] and answers the envelope's `value`
  /// (`{}` when it has none), mapping the error arm as the library comment
  /// says.
  Future<Map<String, Object?>> call(
    String operation,
    Map<String, Object?> request,
  ) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _callOnce(operation, request);
      } on TomItemAuthorityRateLimitedException catch (limited) {
        final wait = limited.retryAfter;
        if (wait == null ||
            wait > maximumRateLimitWait ||
            attempt >= maximumRateLimitRetries) {
          rethrow;
        }
        await _delay(wait);
      }
    }
  }

  Future<Map<String, Object?>> _callOnce(
    String operation,
    Map<String, Object?> request,
  ) async {
    final uri = tomItemAuthorityApi[operation].resolveUri(baseUri);
    final bearer = await token();
    final http.Response response;
    try {
      response = await _client.post(
        uri,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'accept': 'application/json',
          'authorization': ?(bearer == null ? null : 'Bearer $bearer'),
        },
        body: jsonEncode(request),
      );
    } on Exception catch (error) {
      throw TomItemAuthorityTransportException(
        operation,
        null,
        rootException: error,
      );
    }
    final text = utf8.decode(response.bodyBytes);
    final Object? decoded;
    try {
      decoded = text.isEmpty ? null : jsonDecode(text);
    } on FormatException catch (error) {
      throw TomItemAuthorityTransportException(
        operation,
        response.statusCode,
        rootException: error,
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TomItemAuthorityTransportException(
        operation,
        response.statusCode,
        errorKey: decoded is Map ? decoded['errorKey'] as String? : null,
      );
    }
    if (decoded is! Map || decoded['ok'] is! bool) {
      throw TomItemAuthorityTransportException(operation, response.statusCode);
    }
    if (decoded['ok'] == true) {
      final value = decoded['value'];
      return value is Map ? value.cast<String, Object?>() : const {};
    }
    final error = decoded['error'];
    throw _errorOf(
      operation,
      error is Map ? error.cast<String, Object?>() : const {},
    );
  }

  TomItemAuthorityException _errorOf(
    String operation,
    Map<String, Object?> error,
  ) {
    final code = error['code'] as String? ?? 'UAM-000-UNKNOWN';
    final messageKey = error['messageKey'] as String?;
    final rawParams = error['params'];
    final params = rawParams is Map
        ? rawParams.cast<String, Object?>()
        : const <String, Object?>{};
    final requestId = error['requestId'] as String?;
    return switch (code) {
      TomItemAuthorityErrorCodes.accessDenied =>
        TomItemAuthorityRefusedException(
          operation,
          messageKey: messageKey,
          params: params,
          requestId: requestId,
        ),
      TomItemAuthorityErrorCodes.notFound => TomItemAuthorityNotFoundException(
        operation,
        messageKey: messageKey,
        params: params,
        requestId: requestId,
      ),
      TomItemAuthorityErrorCodes.conflict => TomItemAuthorityConflictException(
        operation,
        messageKey: messageKey,
        params: params,
        requestId: requestId,
      ),
      TomItemAuthorityErrorCodes.rateLimited =>
        TomItemAuthorityRateLimitedException(
          operation,
          retryAfter: retryAfterOf(error['retryAfter']),
          messageKey: messageKey,
          params: params,
          requestId: requestId,
        ),
      _ => TomItemAuthorityException(
        operation,
        code,
        messageKey: messageKey,
        params: params,
        requestId: requestId,
      ),
    };
  }

  /// Reads an envelope's `retryAfter`: seconds as a number or numeric text,
  /// or an ISO 8601 instant measured from now; `null` when it says neither.
  static Duration? retryAfterOf(Object? value) {
    if (value is num) return Duration(milliseconds: (value * 1000).round());
    if (value is! String) return null;
    final seconds = num.tryParse(value);
    if (seconds != null) {
      return Duration(milliseconds: (seconds * 1000).round());
    }
    final instant = DateTime.tryParse(value);
    if (instant == null) return null;
    final wait = instant.difference(tomNow());
    return wait.isNegative ? Duration.zero : wait;
  }

  /// Closes the HTTP client.
  void close() => _client.close();
}

TomRemoteItemAuthorization _authorizationOf(Map<String, Object?> value) {
  final entry = value['itemAuthorization'];
  return TomRemoteItemAuthorization.fromJson(
    entry is Map ? entry.cast<String, Object?>() : value,
  );
}

TomRemoteItemAuthorizationPage _authorizationPageOf(
  Map<String, Object?> value,
) => TomRemoteItemAuthorizationPage(
  [
    for (final entry in value['items'] as List? ?? const [])
      if (entry is Map)
        TomRemoteItemAuthorization.fromJson(entry.cast<String, Object?>()),
  ],
  callerLevel: value['callerLevel'] as String?,
  nextPage: value['nextPage'] as String?,
);

DateTime? _dateOf(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;
