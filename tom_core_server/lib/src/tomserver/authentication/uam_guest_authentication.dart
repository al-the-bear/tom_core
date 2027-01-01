/// Guest logins whose rights Tom UAM keeps: the application's guest principal
/// holds the rights of the guest preset a tenant chose for the application,
/// and none without one.
///
/// [TomUamGuestAuthenticationService] is a [TomAuthenticationService] for
/// `TomAuthenticationServer.globalSettingGuestAuthenticationService`. For the
/// tenant and application of a guest login it asks a [TomGuestRightsAuthority]
/// for the guest principal's effective rights — [TomHttpGuestRightsAuthority]
/// asks Tom UAM's `effectiveRights` with `guest: true`, signed in as the
/// application's service account — and returns them as the guest principal's
/// access-control definition. The guest token then carries exactly those
/// rights.
///
/// It fails closed: Tom UAM unreachable, a refusal, an answer it cannot read,
/// or an application without a guest preset all give a guest token without
/// rights.
///
/// Answers are cached per tenant and application until the tenant's `rights`
/// epoch is raised ([TomCacheEpochs], read by every node), [invalidate] is
/// called — from the application's Tom UAM webhook handler when a preset
/// changes — or [TomUamGuestAuthenticationService.maximumAge] has passed.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../cache/cache_epochs.dart';
import '../little_things/server_exception.dart';
import 'authentication_server.dart';
import 'client_credentials.dart';

/// One right the guest principal holds: an access level on a resource-key
/// pattern, as Tom UAM's `Grant` carries it.
class TomGuestRight {
  /// [accessLevel] (`full`, `read`, `disabled`) on [resourceKeyPattern]
  /// (`todo.list`, `todo.*`, `*`).
  const TomGuestRight(this.resourceKeyPattern, this.accessLevel);

  /// The resource key or pattern the right covers.
  final String resourceKeyPattern;

  /// The access level: a [TomAuthState] name.
  final String accessLevel;

  @override
  bool operator ==(Object other) =>
      other is TomGuestRight &&
      other.resourceKeyPattern == resourceKeyPattern &&
      other.accessLevel == accessLevel;

  @override
  int get hashCode => Object.hash(resourceKeyPattern, accessLevel);

  @override
  String toString() => 'TomGuestRight($resourceKeyPattern: $accessLevel)';
}

/// Where the guest principal's rights come from: Tom UAM, or a double in a
/// test.
abstract interface class TomGuestRightsAuthority {
  /// The effective rights of [application]'s guest principal in the tenant in
  /// context (`TomTenantContext.currentId`): the rights of the application's
  /// guest preset there, empty without one.
  ///
  /// Throws when the authority cannot answer; the service then gives the
  /// guest no rights.
  Future<List<TomGuestRight>> guestRights(String application);
}

/// A guest-rights call that could not be made or answered: no connection for
/// the tenant (`authentication.guest_rights.no_connection`), Tom UAM not
/// reachable or answering outside its envelope
/// (`authentication.guest_rights.unreachable`), or its error arm
/// (`authentication.guest_rights.refused`, the code in `parameters`).
class TomGuestRightsException extends TomServerException {
  /// Creates the exception; parameters mirror [TomServerException].
  TomGuestRightsException(
    super.key,
    super.defaultUserMessage, {
    super.parameters,
    super.rootException,
  }) : super(clientThrow: false);
}

/// Where a tenant's Tom UAM is and how the application signs in to it as its
/// service account: Tom UAM's root [baseUri] (the API's `/api/v1` is
/// appended), the client-credentials grant at [tokenUri] with [clientId] and
/// [clientSecret] (and [scope]), and the application's id in Tom UAM,
/// [applicationId].
class TomGuestRightsConnection {
  /// Creates the connection.
  const TomGuestRightsConnection({
    required this.baseUri,
    required this.tokenUri,
    required this.clientId,
    required this.clientSecret,
    required this.applicationId,
    this.scope,
  });

  /// Tom UAM's root; the API's `/api/v1` is appended.
  final Uri baseUri;

  /// The token endpoint of the service account's client-credentials grant.
  final Uri tokenUri;

  /// The service account's client id.
  final String clientId;

  /// The service account's client secret.
  final String clientSecret;

  /// The application's id in Tom UAM, `effectiveRights`' `applicationId`.
  final String applicationId;

  /// The scopes the service account asks for.
  final String? scope;

  @override
  bool operator ==(Object other) =>
      other is TomGuestRightsConnection &&
      other.baseUri == baseUri &&
      other.tokenUri == tokenUri &&
      other.clientId == clientId &&
      other.clientSecret == clientSecret &&
      other.applicationId == applicationId &&
      other.scope == scope;

  @override
  int get hashCode => Object.hash(
    baseUri,
    tokenUri,
    clientId,
    clientSecret,
    applicationId,
    scope,
  );
}

/// The [TomGuestRightsAuthority] that asks Tom UAM: `POST
/// <baseUri>/api/v1/effectiveRights` with `{guest: true, applicationId}`,
/// bearing the token of the tenant's client-credentials grant (cached per
/// tenant, asked again once after a `401`), and reads the result envelope's
/// `value.rights` — each `{resourceKeyPattern, accessLevel}`.
///
/// Per tenant — `TomTenantContext.currentId` when a call is made —
/// [connectionFor] answers the connection, the application name of the login
/// passed as the second argument.
class TomHttpGuestRightsAuthority implements TomGuestRightsAuthority {
  /// An authority per tenant and application, as [connectionFor] answers it
  /// (`null`: none, and a call throws).
  TomHttpGuestRightsAuthority({
    required this.connectionFor,
    http.Client? client,
  }) : _client = client ?? TomResilientClient();

  /// One Tom UAM for every tenant and application.
  TomHttpGuestRightsAuthority.single(
    TomGuestRightsConnection connection, {
    http.Client? client,
  }) : this(connectionFor: (_, _) => connection, client: client);

  /// The connection of a tenant (`null` for the default tenant) and
  /// application.
  final TomGuestRightsConnection? Function(String?, String) connectionFor;

  final http.Client _client;
  final Map<TomGuestRightsConnection, TomClientCredentialsGrant> _grants = {};

  @override
  Future<List<TomGuestRight>> guestRights(String application) async {
    final tenant = TomTenantContext.currentId;
    final connection = connectionFor(tenant, application);
    if (connection == null) {
      throw TomGuestRightsException(
        'authentication.guest_rights.no_connection',
        'No Tom UAM is configured for the guests of application '
            '$application in tenant ${tenant ?? '(default)'}.',
        parameters: {'tenant': tenant, 'application': application},
      );
    }
    final grant = _grants[connection] ??= TomClientCredentialsGrant(
      tokenUri: connection.tokenUri,
      clientId: connection.clientId,
      clientSecret: connection.clientSecret,
      scope: connection.scope,
      client: _client,
    );
    var response = await _post(connection, grant);
    if (response.statusCode == 401) {
      grant.invalidate();
      response = await _post(connection, grant);
    }
    return _rightsOf(response);
  }

  Future<http.Response> _post(
    TomGuestRightsConnection connection,
    TomClientCredentialsGrant grant,
  ) async {
    final base = connection.baseUri.toString();
    final uri = Uri.parse(
      '${base.endsWith('/') ? base : '$base/'}api/v1/effectiveRights',
    );
    try {
      final token = await grant.token();
      return await _client.post(
        uri,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'accept': 'application/json',
          'authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'guest': true,
          'applicationId': connection.applicationId,
        }),
      );
    } on Exception catch (error) {
      throw _unreachable('the call failed', error);
    }
  }

  List<TomGuestRight> _rightsOf(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _unreachable('it answered ${response.statusCode}');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException catch (error) {
      throw _unreachable('its answer is no JSON', error);
    }
    if (decoded is! Map || decoded['ok'] is! bool) {
      throw _unreachable('its answer is no result envelope');
    }
    if (decoded['ok'] != true) {
      final error = decoded['error'];
      final code = error is Map ? error['code'] as String? : null;
      throw TomGuestRightsException(
        'authentication.guest_rights.refused',
        'Tom UAM refused the guest rights: ${code ?? 'no code'}.',
        parameters: {'code': code},
      );
    }
    final value = decoded['value'];
    final rights = value is Map ? value['rights'] : null;
    if (rights is! List) {
      throw _unreachable('its answer carries no rights');
    }
    return [
      for (final right in rights)
        if (right is Map &&
            right['resourceKeyPattern'] is String &&
            right['accessLevel'] is String)
          TomGuestRight(
            right['resourceKeyPattern'] as String,
            right['accessLevel'] as String,
          ),
    ];
  }

  TomGuestRightsException _unreachable(String why, [Object? root]) =>
      TomGuestRightsException(
        'authentication.guest_rights.unreachable',
        'Tom UAM did not answer the guest rights: $why.',
        parameters: {'reason': why},
        rootException: root,
      );
}

/// The guest login of an application whose guests' rights Tom UAM keeps.
///
/// Install it as
/// `TomAuthenticationServer.globalSettingGuestAuthenticationService`. A guest
/// login answers a principal that is not authenticated, named
/// `TomUser.guestUsername`, of the login's tenant and application, holding
/// the role [guestRole]. The access-control definition defines that role with
/// the `full` rights as resource keys; every narrower right is a resource
/// role (`resourceKeyPattern → accessLevel`), its level registered in
/// [TomResourceRoleRegistry] under its [TomAuthState] name when nothing else
/// is. A right of another level is left out: closed.
class TomUamGuestAuthenticationService implements TomAuthenticationService {
  /// The service over [authority].
  TomUamGuestAuthenticationService(
    this.authority, {
    this.maximumAge = const Duration(minutes: 5),
  }) {
    for (final state in TomAuthState.values) {
      if (state == TomAuthState.none) continue;
      if (TomResourceRoleRegistry.stateFor(state.name) == null) {
        TomResourceRoleRegistry.register(state.name, state);
      }
    }
  }

  /// The role the guest principal holds and the definition defines.
  static const String guestRole = 'guest';

  /// The epoch namespace whose raise, per tenant, drops the cached rights.
  static const String rightsEpochNamespace = 'rights';

  /// The authority asked.
  final TomGuestRightsAuthority authority;

  /// How long an answer is used before it is asked again.
  final Duration maximumAge;

  final Map<String, _CachedRights> _cache = {};

  static String _epochKey(String? tenant) => tenant ?? 'default';

  static String _cacheKey(String? tenant, String application) =>
      '${_epochKey(tenant)}/$application';

  /// Drops the cached rights of [application] in [tenant], of every
  /// application of [tenant] without [application], or every answer without
  /// either — call it when Tom UAM reports a preset change.
  void invalidate({String? tenant, String? application}) {
    if (tenant == null && application == null) {
      _cache.clear();
      return;
    }
    _cache.removeWhere((key, _) {
      final slash = key.indexOf('/');
      return (tenant == null || key.substring(0, slash) == tenant) &&
          (application == null || key.substring(slash + 1) == application);
    });
  }

  /// The rights of [application]'s guest principal in the tenant in context:
  /// the cached answer while it is current, else the authority's; none when
  /// the authority cannot answer.
  Future<List<TomGuestRight>> rightsOf(String application) async {
    final tenant = TomTenantContext.currentId;
    final epochs = TomCacheEpochs.installed..use(rightsEpochNamespace);
    final key = _cacheKey(tenant, application);
    final cached = _cache[key];
    if (cached != null &&
        epochs.isCurrent(cached.epoch) &&
        tomNow().isBefore(cached.expiresAt)) {
      return cached.rights;
    }
    final epoch = epochs.tag(rightsEpochNamespace, _epochKey(tenant));
    try {
      final rights = List<TomGuestRight>.unmodifiable(
        await authority.guestRights(application),
      );
      _cache[key] = _CachedRights(rights, epoch, tomNow().add(maximumAge));
      return rights;
    } on Object catch (error) {
      _cache.remove(key);
      tomLog.warn(
        'The guests of $application in tenant ${tenant ?? '(default)'} hold '
        'no rights: Tom UAM did not answer ($error).',
      );
      return const [];
    }
  }

  @override
  Future<TomAuthenticationInfo> authenticateUser(
    TomAuthenticationData authData,
  ) async {
    final rights = await rightsOf(authData.application);
    final full = <String>[];
    final roles = <String, String>{};
    for (final right in rights) {
      final state = TomAuthState.values
          .where((s) => s.name == right.accessLevel)
          .firstOrNull;
      if (state == null || state == TomAuthState.none) continue;
      if (state == TomAuthState.full) {
        full.add(right.resourceKeyPattern);
      } else {
        roles[right.resourceKeyPattern] = right.accessLevel;
      }
    }
    final principal = TomPrincipal(
      tenant: TomTenantContext.currentId,
      organization: authData.organization,
      application: authData.application,
      process: authData.process,
      language: authData.language,
      country: authData.country,
      clientCountry: authData.country,
      clientLanguage: authData.language,
      clientTimezone: authData.timezone,
      user: TomUser(username: TomUser.guestUsername, timezone: 'utc'),
      aci: TomAccessControlInformation(
        roles: rights.isEmpty ? const [] : const [guestRole],
        resourceRoles: roles,
      ),
    );
    return TomAuthenticationInfo(
      principal,
      TomAccessControlDefinition(
        roles: [TomRole(name: guestRole, resourceKeys: full)],
      ),
    );
  }
}

class _CachedRights {
  _CachedRights(this.rights, this.epoch, this.expiresAt);

  final List<TomGuestRight> rights;
  final TomCacheEpochTag epoch;
  final DateTime expiresAt;
}
