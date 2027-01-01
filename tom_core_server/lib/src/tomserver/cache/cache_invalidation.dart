/// Carries cache invalidations — and principal revocations — to every node.
///
/// The server's caches live in each process: [TomCacheManager]'s named caches
/// and the [TomAuthorizationCache]. On one node, removing an entry or revoking
/// a principal there is the whole job. On a cluster it is not: the other
/// nodes keep serving what they cached, and for the authorization cache that
/// is a security problem rather than a performance one — a revoked grant
/// stays usable on every node but the one that revoked it.
///
/// [TomCacheInvalidator] is the cluster-wide entry point. Each call applies the
/// invalidation here and hands it to the installed [TomInvalidationChannel],
/// which delivers it to the other nodes, where the invalidator applies it in
/// turn. The channel decides how fast that is and says so in
/// [TomInvalidationChannel.stalenessBound]:
///
/// * [TomLocalInvalidationChannel], the default, reaches no other node — the
///   right channel for one process, and a bound of zero;
/// * `TomSqlInvalidationChannel` writes each invalidation to a table in a
///   database every node already has, and every node polls it; the poll
///   interval is the bound;
/// * `TomBusInvalidationChannel` publishes each invalidation on a message bus
///   every node subscribes to, and remembers the revocations in a log; the
///   bound is the broker's delivery time.
library;

import 'dart:async';
import 'dart:math';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../authorization/authorization_cache.dart';
import 'item_authorization_cache.dart';
import 'item_authorization_changes.dart';
import 'server_cache.dart';

/// What a [TomCacheInvalidation] invalidates.
enum TomInvalidationKind {
  /// Every token a user holds that was issued at or before the invalidation:
  /// [TomCacheInvalidation.target] is the username.
  principal,

  /// One entry of a named cache: [TomCacheInvalidation.target] is the cache
  /// name and [TomCacheInvalidation.key] the entry key.
  cacheEntry,

  /// Every entry of a named cache: [TomCacheInvalidation.target] is the cache
  /// name, and [TomCacheInvalidation.key] the tenant whose entries alone go,
  /// or `null` for every entry.
  cache,

  /// The cached item-authorization answers an item and a subject name:
  /// [TomCacheInvalidation.target] is the tenant-qualified item key, pattern
  /// `<type>:<prefix>*` or `*`, and [TomCacheInvalidation.key] the subject, or
  /// `null` for every subject.
  item,

  /// A server-side session ended: [TomCacheInvalidation.target] is its id
  /// (the `sid` claim); every token naming it is refused.
  session,

  /// Every token of a tenant issued at or before the invalidation:
  /// [TomCacheInvalidation.target] is the tenant id.
  tenant,

  /// One token revoked: [TomCacheInvalidation.target] is its `jti` claim;
  /// the token is refused from then on, whenever it was issued.
  token,
}

/// One invalidation, as it travels between nodes.
class TomCacheInvalidation {
  const TomCacheInvalidation._(
    this.kind,
    this.target,
    this.key,
    this.at,
    this.origin,
  );

  /// Revokes [username]'s tokens issued at or before [at] (now by default).
  factory TomCacheInvalidation.principal(
    String username, {
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.principal,
    username,
    null,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Ends the server-side session [sessionId] (at [at], now by default).
  factory TomCacheInvalidation.session(
    String sessionId, {
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.session,
    sessionId,
    null,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Revokes the one token whose `jti` claim is [tokenId] (at [at], now by
  /// default).
  factory TomCacheInvalidation.token(
    String tokenId, {
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.token,
    tokenId,
    null,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Revokes [tenant]'s tokens issued at or before [at] (now by default).
  factory TomCacheInvalidation.tenant(
    String tenant, {
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.tenant,
    tenant,
    null,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Removes [key] from the cache named [cacheName].
  factory TomCacheInvalidation.cacheEntry(
    String cacheName,
    String key, {
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.cacheEntry,
    cacheName,
    key,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Empties the cache named [cacheName] — only [tenant]'s entries, the keys
  /// `TomCache` qualified with it, when one is given.
  factory TomCacheInvalidation.cache(
    String cacheName, {
    String? tenant,
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.cache,
    cacheName,
    tenant,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Drops the cached item-authorization answers on [item] — an item key, a
  /// pattern `<type>:<prefix>*`, or `*` for every item — for [subject], or for
  /// every subject when it is `null`. [item] is taken as given: the invalidator
  /// qualifies it by the tenant in context.
  factory TomCacheInvalidation.item(
    String item, {
    String? subject,
    DateTime? at,
    String? origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.item,
    item,
    subject,
    (at ?? tomNow()).toUtc(),
    origin ?? TomCacheInvalidator.nodeId,
  );

  /// Rebuilds an invalidation from its stored parts; throws [ArgumentError]
  /// for a [kind] name no [TomInvalidationKind] carries.
  factory TomCacheInvalidation.fromParts({
    required String kind,
    required String target,
    String? key,
    required DateTime at,
    required String origin,
  }) => TomCacheInvalidation._(
    TomInvalidationKind.values.byName(kind),
    target,
    key,
    at.toUtc(),
    origin,
  );

  /// What is invalidated.
  final TomInvalidationKind kind;

  /// The username, the cache name, or the item.
  final String target;

  /// The entry key of a [TomInvalidationKind.cacheEntry], the subject of a
  /// [TomInvalidationKind.item]; `null` otherwise.
  final String? key;

  /// When the invalidation was raised, in UTC. For a principal, tokens issued
  /// at or before it are revoked.
  final DateTime at;

  /// The node that raised it ([TomCacheInvalidator.nodeId] there).
  final String origin;

  /// Whether this is a revocation a joining node must still apply — a
  /// principal's, a session's, a tenant's or a token's — rather than a cache
  /// eviction.
  bool get isRevocation => revocationKinds.contains(kind);

  /// The kinds that revoke tokens, which a joining node must still apply
  /// within the revocation retention; the others evict caches.
  static const Set<TomInvalidationKind> revocationKinds = {
    TomInvalidationKind.principal,
    TomInvalidationKind.session,
    TomInvalidationKind.tenant,
    TomInvalidationKind.token,
  };

  @override
  String toString() =>
      'TomCacheInvalidation(${kind.name} $target${key == null ? '' : '/$key'} '
      'at $at from $origin)';
}

/// How invalidations reach the other nodes of a cluster.
///
/// Implementations deliver what other nodes [publish]ed to the callback given
/// to [start], and must not deliver a node's own invalidations back to it.
abstract interface class TomInvalidationChannel {
  /// The longest time from [publish] on one node to delivery on another.
  Duration get stalenessBound;

  /// Starts delivering other nodes' invalidations to [deliver]. Completes once
  /// the channel is ready — including, for a channel that keeps history, after
  /// delivering the revocations still in force, so a node joining a cluster
  /// does not serve a token another node has revoked.
  Future<void> start(
    Future<void> Function(TomCacheInvalidation invalidation) deliver,
  );

  /// Sends [invalidation] to every other node. Throws when it could not be
  /// sent, so a caller revoking a grant learns that the revocation did not
  /// leave this node.
  Future<void> publish(TomCacheInvalidation invalidation);

  /// Stops delivering. Idempotent.
  Future<void> stop();
}

/// The single-process channel: nothing to send, nothing to receive.
///
/// The default, and the right channel for a deployment of one node — an
/// invalidation applied here is applied everywhere there is.
class TomLocalInvalidationChannel implements TomInvalidationChannel {
  /// Creates the channel.
  const TomLocalInvalidationChannel();

  @override
  Duration get stalenessBound => Duration.zero;

  @override
  Future<void> start(
    Future<void> Function(TomCacheInvalidation invalidation) deliver,
  ) async {}

  @override
  Future<void> publish(TomCacheInvalidation invalidation) async {}

  @override
  Future<void> stop() async {}
}

/// The cluster-wide entry point for invalidating caches and revoking
/// principals.
///
/// Call [revokePrincipal] whenever a user's grants change — a role removed, a
/// resource grant withdrawn, an account disabled. It revokes every token the
/// user holds on every node within the installed channel's
/// [TomInvalidationChannel.stalenessBound]; the client re-authorizes and
/// receives a token carrying the current grants.
///
/// Callable from any isolate: a worker forwards the call to the main isolate,
/// where the caches and the channel live.
abstract final class TomCacheInvalidator {
  /// Identifies this process to the other nodes, so a channel can skip the
  /// invalidations it published itself. Random per process.
  static final String nodeId = [
    for (var i = 0; i < 4; i++)
      Random.secure().nextInt(1 << 16).toRadixString(16).padLeft(4, '0'),
  ].join();

  static TomInvalidationChannel _channel = const TomLocalInvalidationChannel();

  /// The installed channel; [TomLocalInvalidationChannel] until [install].
  static TomInvalidationChannel get channel => _channel;

  /// Installs [channel], stopping the one it replaces, and starts it.
  ///
  /// Call it once at start-up, before serving requests, so the revocations
  /// still in force reach this node before it answers anyone.
  static Future<void> install(TomInvalidationChannel channel) async {
    final previous = _channel;
    _channel = channel;
    await previous.stop();
    await channel.start(apply);
  }

  /// Revokes, on every node, the tokens [username] holds that were issued now
  /// or earlier, and drops the principals cached for them.
  ///
  /// In a tenant's context, revokes that tenant's [username] only: another
  /// tenant's account of the same name is a different person.
  static Future<void> revokePrincipal(String username) => _raise(
    TomCacheInvalidation.principal(
      TomTenantContext.qualify(username, TomTenantContext.currentId),
    ),
  );

  /// Ends the server-side session [sessionId] on every node: every token
  /// naming it in its `sid` claim is refused from then on.
  static Future<void> endSession(String sessionId) =>
      _raise(TomCacheInvalidation.session(sessionId));

  /// Revokes, on every node, every token of [tenant] issued now or earlier.
  static Future<void> revokeTenant(String tenant) =>
      _raise(TomCacheInvalidation.tenant(tenant));

  /// Revokes, on every node, the one token whose `jti` claim is [tokenId]:
  /// refused from then on, whoever presents it (an access token revoked at
  /// the authorization server's revocation endpoint).
  static Future<void> revokeToken(String tokenId) =>
      _raise(TomCacheInvalidation.token(tokenId));

  /// Removes [key] from the cache named [cacheName] on every node — the
  /// current tenant's entry, in a tenant's context, as `TomCache` keys it.
  static Future<void> invalidateCacheEntry(String cacheName, String key) =>
      _raise(
        TomCacheInvalidation.cacheEntry(
          cacheName,
          TomTenantContext.qualify(key, TomTenantContext.currentId),
        ),
      );

  /// Empties the cache named [cacheName] on every node — in a tenant's
  /// context only that tenant's entries, so one tenant's invalidation does not
  /// empty another's.
  static Future<void> invalidateCache(String cacheName) => _raise(
    TomCacheInvalidation.cache(cacheName, tenant: TomTenantContext.currentId),
  );

  /// Drops, on every node, the cached item-authorization answers
  /// ([TomItemAuthorizationCache]) on [item] for [subject] — the current
  /// tenant's, in a tenant's context.
  ///
  /// [item] is an item key `<type>:<id>`, a pattern `<type>:<prefix>*`
  /// covering every item whose id starts with the prefix, or `*` for every
  /// item; a `null` [subject] is every subject. Raised when the authority
  /// reports a change — by [TomItemAuthorizationWebhook] and
  /// [TomItemAuthorizationFeedFollower].
  static Future<void> invalidateItemAuthorization(
    String item, {
    String? subject,
  }) => _raise(
    TomCacheInvalidation.item(
      TomTenantContext.qualify(item, TomTenantContext.currentId),
      subject: subject,
    ),
  );

  /// Applies [invalidation] here, then publishes it — on the main isolate; a
  /// worker forwards it there.
  static Future<void> raise(TomCacheInvalidation invalidation) =>
      _raise(invalidation);

  static Future<void> _raise(TomCacheInvalidation invalidation) async {
    if (!TomWorker.isMainIsolate) {
      await TomWorker.executeInCreator(TomCacheInvalidateMessage(invalidation));
      return;
    }
    // Applied here first, so this node is consistent even when publishing
    // fails — and the failure still propagates, so the caller knows the other
    // nodes did not hear of it.
    await apply(invalidation);
    await _channel.publish(invalidation);
  }

  /// Applies [invalidation] to this process's caches, whichever node raised
  /// it. A cache name nothing registered here is nothing to invalidate.
  static Future<void> apply(TomCacheInvalidation invalidation) async {
    switch (invalidation.kind) {
      case TomInvalidationKind.principal:
        TomAuthorizationCache.revokeLocally(
          invalidation.target,
          invalidation.at,
        );
      case TomInvalidationKind.cacheEntry:
        TomCacheManager.getCache(
          invalidation.target,
        )?.removeEntry(invalidation.key!);
      case TomInvalidationKind.cache:
        final cache = TomCacheManager.getCache(invalidation.target);
        final tenant = invalidation.key;
        if (tenant == null) {
          cache?.clear();
        } else {
          final prefix = TomTenantContext.qualify('', tenant);
          cache?.removeWhere((key) => key.startsWith(prefix));
        }
      case TomInvalidationKind.item:
        TomItemAuthorizationCache.invalidateLocally(
          invalidation.target,
          invalidation.key,
        );
      case TomInvalidationKind.session:
        TomAuthorizationCache.endSessionLocally(
          invalidation.target,
          invalidation.at,
        );
      case TomInvalidationKind.tenant:
        TomAuthorizationCache.revokeTenantLocally(
          invalidation.target,
          invalidation.at,
        );
      case TomInvalidationKind.token:
        TomAuthorizationCache.revokeTokenLocally(
          invalidation.target,
          invalidation.at,
        );
    }
  }

  /// Puts back the local channel, stopping the installed one. Test support.
  static Future<void> reset() => install(const TomLocalInvalidationChannel());
}

/// Cross-isolate command raising [invalidation] on the main isolate, where the
/// caches and the channel live.
class TomCacheInvalidateMessage extends TomCommand {
  /// The invalidation to raise.
  final TomCacheInvalidation invalidation;

  /// Creates the command for [invalidation].
  TomCacheInvalidateMessage(this.invalidation);

  @override
  Future<bool> execute() async {
    await TomCacheInvalidator.raise(invalidation);
    return true;
  }
}
