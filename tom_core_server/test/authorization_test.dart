import 'dart:async';
import 'dart:convert';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:test/test.dart';
import 'fixtures/jwt_test_keys.dart';

/// Builds a client JWT token whose `exp` claim is [validFor] from now.
/// Pass a negative duration to obtain an already-expired token.
TomClientJwtToken _token(
  String userId, {
  Duration validFor = const Duration(hours: 2),
}) => TomClientJwtToken(
  TomServerJwtToken({'userId': userId}, expiresIn: validFor).getJWT('tom'),
);

/// Builds a client token carrying [payload] verbatim.
///
/// [TomServerJwtToken] always writes a well-formed `exp`, so it cannot
/// produce the tokens the guard exists for. A client can: `TomClientJwtToken`
/// decodes without verifying, which is what makes the payload untrusted input
/// in the first place, so a hand-assembled token is the honest fixture here —
/// the signature is never inspected on this path and a real forgery would be
/// rejected earlier, by bearer authentication.
TomClientJwtToken _tokenWithPayload(Map<String, Object?> payload) {
  String segment(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final header = segment({'alg': 'HS256', 'typ': 'JWT'});
  return TomClientJwtToken(
    '$header.${segment(payload)}.not-a-real-signature',
    decrypt: false,
  );
}

TomPrincipal _principal(String username) =>
    TomPrincipal(user: TomUser(username: username), authenticated: true);

/// Minimal context for a worker spawned by the round-trip group below.
class _CacheWorkerContext extends TomWorkerContext {
  _CacheWorkerContext()
    : super(
        const TomEnvironment('test', isTest: true),
        platformLinux,
        [],
        'AC',
      );
}

/// Runs inside a WORKER isolate and reports which of the cache's three answers
/// it received.
///
/// The outcomes are collapsed to a string on purpose. What the round trip has
/// to prove is that the worker can still *tell them apart* — an expiry that
/// arrives as a `null` is the defect this exists to catch, and returning the
/// principal itself would make the two look alike again at the far end.
class ProbeCacheCommand extends TomCommand {
  final TomClientJwtToken token;

  ProbeCacheCommand(this.token);

  @override
  Future<Object?> execute() async {
    // A worker that answered from a local map would prove nothing about the
    // forwarding path, so record that this really is the off-isolate branch.
    if (TomWorker.isMainIsolate) return 'not-a-worker';
    try {
      final principal = await TomAuthorizationCache.getPrincipal(token);
      return principal == null ? 'miss' : 'hit:${principal.username}';
    } on TomAuthorizationCacheException catch (e) {
      return 'expired:${e.key}';
    } catch (e) {
      return 'other:${e.runtimeType}';
    }
  }
}

/// Declines everything, recording what it was offered.
///
/// Registered behind [TomAuthorizationCacheExecutor] so a test can ask what the
/// cache executor left for the rest of the chain.
class _RecordingExecutor extends TomExecutor {
  final List<Object> seen = [];

  @override
  Object execute(Object command) {
    seen.add(command);
    return TomExecutor.noResult;
  }
}

/// Runs inside a WORKER isolate and forwards a command no executor claims, so
/// a test can see what the creator's executor chain does with one.
class ProbeChainCommand extends TomCommand {
  @override
  Future<Object?> execute() async {
    if (TomWorker.isMainIsolate) return 'not-a-worker';
    final answer = await TomWorker.executeInCreator('unclaimed-probe');
    return identical(answer, TomExecutor.notHandled) ? 'notHandled' : 'claimed';
  }
}

/// Runs inside a WORKER isolate and forwards a store to the creator.
class StoreThroughWorkerCommand extends TomCommand {
  final TomClientJwtToken token;
  final TomPrincipal principal;

  StoreThroughWorkerCommand(this.token, this.principal);

  @override
  Future<Object?> execute() async {
    if (TomWorker.isMainIsolate) return 'not-a-worker';
    try {
      await TomAuthorizationCache.storePrincipal(token, principal);
      return 'stored';
    } on TomAuthorizationCacheException catch (e) {
      return 'rejected:${e.key}';
    } catch (e) {
      return 'other:${e.runtimeType}';
    }
  }
}

void main() {
  // This suite issues tokens: it installs keys of its own (not tom_crypto's
  // published sample keys, which are refused outside development).
  setUpAll(installTestJwtConfiguration);

  // The cache runs in the main isolate by default; keep it that way for the
  // synchronous, single-isolate behaviour under test.
  setUp(() => TomWorker.resetIsMainIsolate());

  // The eviction sweep is process-lifetime state on a singleton, so a test that
  // left one running would decide what the next test sees. Stopping after each
  // one also keeps the suite honest about the thing this lifecycle exists for:
  // a sweep nobody stops is a sweep that holds the isolate open.
  tearDown(TomAuthorizationCache.stopEviction);

  // The entry has no default expiry, and that is the contract rather than an
  // omission: an entry's lifetime is the lifetime of the token its principal
  // was authorized under, so there is no instant this class could invent that
  // would be right. The compiler enforces the absence -- the constructor
  // requires the deletion time -- which is why the tests here can only pin what
  // the entry does with the one it is given, and the token-lifetime test in the
  // cache group below pins where that instant comes from.
  group('TomAuthorizationCacheEntry', () {
    test('carries the deletion time it was given', () {
      final when = DateTime(2030, 1, 1);
      final entry = TomAuthorizationCacheEntry(_principal('alice'), when);
      expect(entry.deletionTime, when);
    });

    test('carries the authorized principal', () {
      final entry = TomAuthorizationCacheEntry(
        _principal('bob'),
        DateTime(2030, 1, 1),
      );
      expect(entry.authorizedPrincipal.username, 'bob');
    });
  });

  group('TomAuthorizationCacheException', () {
    test('is a TomException carrying its key and message', () {
      final e = TomAuthorizationCacheException('a.key', 'a message');
      expect(e, isA<TomException>());
      expect(e.key, 'a.key');
    });
  });

  group('TomAuthorizationCache (main isolate)', () {
    test('stores a principal and reads it back by token', () async {
      final token = _token('alice');
      await TomAuthorizationCache.storePrincipal(token, _principal('alice'));

      final cached = await TomAuthorizationCache.getPrincipal(token);
      expect(cached, isNotNull);
      expect(cached!.username, 'alice');
    });

    test('returns null for an unknown token (cache miss)', () async {
      final cached = await TomAuthorizationCache.getPrincipal(_token('nobody'));
      expect(cached, isNull);
    });

    test(
      'throws TomAuthorizationCacheException for an expired entry',
      () async {
        final token = _token('bob', validFor: const Duration(hours: -1));
        await TomAuthorizationCache.storePrincipal(token, _principal('bob'));
        expect(
          () => TomAuthorizationCache.getPrincipal(token),
          throwsA(isA<TomAuthorizationCacheException>()),
        );
      },
    );

    test('a cached principal outlives its token by nothing', () async {
      // Where the entry's expiry comes from, asserted by watching it arrive:
      // the token says it is good for two seconds, so the principal is a hit
      // now and an expiry once that instant has passed -- with no interval of
      // its own in between. A default lifetime for callers who named no
      // instant would keep this principal past the token that authorized it,
      // which is why there is none.
      //
      // Seconds, not milliseconds. `exp` is epoch *seconds*, so a cache entry's
      // lifetime has one-second resolution and a sub-second token cannot be
      // expressed: `floor(now + 0.3s)` is usually the current second, and the
      // entry would read as expired the moment it was written.
      final token = _token('dana', validFor: const Duration(seconds: 2));
      await TomAuthorizationCache.storePrincipal(token, _principal('dana'));

      expect(
        (await TomAuthorizationCache.getPrincipal(token))!.username,
        'dana',
      );

      // The sweep would also remove it; stop it so that what expires the entry
      // is unambiguously the token's own instant.
      TomAuthorizationCache.stopEviction();
      await Future<void>.delayed(const Duration(milliseconds: 2500));

      await expectLater(
        () => TomAuthorizationCache.getPrincipal(token),
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.expired_principal',
          ),
        ),
      );
    });

    test('the read that rejects an expired entry also drops it', () async {
      final token = _token('carl', validFor: const Duration(hours: -1));
      await TomAuthorizationCache.storePrincipal(token, _principal('carl'));

      // The sweep would remove this row too, but only on its next pass -- an
      // hour away by default. Stopping it is what makes the second read below
      // an assertion about the first read rather than about a timer that
      // happened to fire in between.
      TomAuthorizationCache.stopEviction();

      await expectLater(
        () => TomAuthorizationCache.getPrincipal(token),
        throwsA(isA<TomAuthorizationCacheException>()),
      );

      // A miss, not a second expiry. The rejecting read had the map in hand and
      // the key in its own argument, and had just established the entry was
      // dead: keeping it only buys every later request on the dead token
      // another lookup, another throw and another stack, and leaves the map's
      // high-water mark at one entry per login per sweep interval instead of
      // one per live session.
      expect(await TomAuthorizationCache.getPrincipal(token), isNull);
    });
  });

  // The sweep is the cache's only background work, and until it was held in a
  // field it could not be observed or stopped: it kept the isolate alive (the
  // module's example had to end in `exit(0)`) and a second one could be started
  // with nothing referencing either. These tests pin the three properties that
  // removes -- one sweep at a time, stoppable, and only running when there is
  // something to sweep.
  group('TomAuthorizationCache (eviction lifecycle)', () {
    test('no sweep runs until there is something to evict', () async {
      expect(TomAuthorizationCache.isEvicting, isFalse);

      // A read cannot add an entry, so it cannot create work for the sweep.
      await TomAuthorizationCache.getPrincipal(_token('nobody-at-all'));
      expect(TomAuthorizationCache.isEvicting, isFalse);

      await TomAuthorizationCache.storePrincipal(
        _token('eve'),
        _principal('eve'),
      );
      expect(TomAuthorizationCache.isEvicting, isTrue);
    });

    test('stopEviction cancels the sweep and is idempotent', () {
      TomAuthorizationCache.startEviction();
      expect(TomAuthorizationCache.isEvicting, isTrue);

      TomAuthorizationCache.stopEviction();
      expect(TomAuthorizationCache.isEvicting, isFalse);

      // Shutdown paths run in whatever order the process is torn down in, so
      // stopping something already stopped has to be a no-op rather than a
      // failure.
      TomAuthorizationCache.stopEviction();
      expect(TomAuthorizationCache.isEvicting, isFalse);
    });

    test('the sweep drops expired entries and keeps live ones', () async {
      final expired = _token('mona', validFor: const Duration(hours: -1));
      final live = _token('nora');
      await TomAuthorizationCache.storePrincipal(expired, _principal('mona'));
      await TomAuthorizationCache.storePrincipal(live, _principal('nora'));

      // The store started the sweep at its default hourly interval, which no
      // test can wait out; an explicit start replaces it with one that can be.
      TomAuthorizationCache.startEviction(
        interval: const Duration(milliseconds: 20),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // A miss rather than a rejection: the sweep removes the row, so nothing
      // is left to recognise as expired.
      expect(await TomAuthorizationCache.getPrincipal(expired), isNull);
      expect(
        (await TomAuthorizationCache.getPrincipal(live))!.username,
        'nora',
      );
    });

    test(
      'starting again replaces the sweep rather than leaving an orphan',
      () async {
        // If the second start does not cancel the first, the first keeps running
        // with nothing referencing it -- the original defect, and invisible to
        // isEvicting, which can only see the timer the field holds.
        TomAuthorizationCache.startEviction(
          interval: const Duration(milliseconds: 20),
        );
        TomAuthorizationCache.startEviction(
          interval: const Duration(milliseconds: 25),
        );

        final token = _token('olga', validFor: const Duration(hours: -1));
        await TomAuthorizationCache.storePrincipal(token, _principal('olga'));
        TomAuthorizationCache.stopEviction();
        expect(TomAuthorizationCache.isEvicting, isFalse);

        await Future<void>.delayed(const Duration(milliseconds: 150));

        // A stopped cache does not sweep, so the expired entry is still there to
        // be rejected. An orphaned timer would have made this a miss.
        await expectLater(
          () => TomAuthorizationCache.getPrincipal(token),
          throwsA(isA<TomAuthorizationCacheException>()),
        );
      },
    );

    test('dispose stops the sweep and drops the cached principals', () async {
      final token = _token('petra');
      await TomAuthorizationCache.storePrincipal(token, _principal('petra'));
      expect(TomAuthorizationCache.isEvicting, isTrue);

      TomAuthorizationCache.instance.dispose();

      expect(TomAuthorizationCache.isEvicting, isFalse);
      expect(await TomAuthorizationCache.getPrincipal(token), isNull);
    });

    test('exposes one disposable instance for the shutdown path', () {
      // The instance is reachable so a server can register it with
      // tomShutdownCleanup; it is a getter onto the singleton rather than a
      // constructor so that registering it cannot conjure a second cache.
      expect(TomAuthorizationCache.instance, isA<TomDisposable>());
      expect(
        identical(
          TomAuthorizationCache.instance,
          TomAuthorizationCache.instance,
        ),
        isTrue,
      );
    });

    test(
      'the sweep belongs to the root zone, not to whoever started it',
      () async {
        // The scenario this pins: on a server the first principal is stored
        // from inside a request, and the pipeline runs each request in its own
        // zone to carry the principal. A sweep created with Zone.current would
        // therefore be parented to one request's zone -- process-lifetime work
        // answering to that request's error handling and teardown long after
        // the request is gone.
        //
        // The caller's zone is instrumented rather than inspected: a timer a
        // zone owns is one it was asked to create (createPeriodicTimer) and
        // whose callback it later runs (runUnary, with the Timer as argument).
        // Both counters staying at zero is what "not this zone's timer" means,
        // and either would rise again the moment Zone.current came back.
        var timersCreatedHere = 0;
        var callbacksRunHere = 0;
        final requestZoneSpec = ZoneSpecification(
          createPeriodicTimer: (self, parent, zone, period, f) {
            timersCreatedHere++;
            return parent.createPeriodicTimer(zone, period, f);
          },
          runUnary: <R, T>(self, parent, zone, f, arg) {
            if (arg is Timer) callbacksRunHere++;
            return parent.runUnary(zone, f, arg);
          },
        );

        final expiredToken = _token(
          'quentin',
          validFor: const Duration(hours: -1),
        );

        await runZoned(() async {
          // The automatic start: the first store is what creates the sweep.
          await TomAuthorizationCache.storePrincipal(
            expiredToken,
            _principal('quentin'),
          );
          expect(TomAuthorizationCache.isEvicting, isTrue);
          // ...and the deliberate start, which funnels through the same private
          // starter. Asked for here so the interval is short enough that the
          // callback actually fires before this test ends.
          TomAuthorizationCache.startEviction(
            interval: const Duration(milliseconds: 20),
          );
        }, zoneSpecification: requestZoneSpec);

        // Outside the zone now -- as a server is once the request has finished.
        await Future<void>.delayed(const Duration(milliseconds: 150));

        expect(timersCreatedHere, 0, reason: 'the sweep is not this zone\'s');
        expect(callbacksRunHere, 0, reason: 'nor does this zone run it');
        // And it is a working sweep, not merely one this zone never saw: the
        // entry stored above was already expired and has been evicted, so the
        // read is a plain miss rather than the rejection an unswept entry gives.
        expect(await TomAuthorizationCache.getPrincipal(expiredToken), isNull);
      },
    );
  });

  // The token is client-supplied, so `exp` is untrusted input and every shape
  // of it has to land somewhere deliberate. The entry's lifetime *is* the
  // token's, so there is no safe default to fall back on: a lifetime invented
  // here would keep a principal cached after the token authorizing it expired.
  group('TomAuthorizationCache.storePrincipal (malformed exp)', () {
    test('rejects a token that carries no exp claim', () async {
      final token = _tokenWithPayload({'userId': 'ivan'});

      await expectLater(
        () => TomAuthorizationCache.storePrincipal(token, _principal('ivan')),
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.missing_expiry',
          ),
        ),
      );
    });

    test('rejects an exp that is not an integer', () async {
      // A JSON payload can carry any type, so the claim being present says
      // nothing about it being readable. A string is the shape to pin: `exp`
      // is seconds, and the ISO spelling belongs to `validUntil`, which this
      // module deliberately does not read.
      final token = _tokenWithPayload({
        'userId': 'ivy',
        'exp': '2026-08-22T03:45:45',
      });

      await expectLater(
        () => TomAuthorizationCache.storePrincipal(token, _principal('ivy')),
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.missing_expiry',
          ),
        ),
      );
    });

    test('rejects an exp no clock can represent', () async {
      // An integer is always a number and not always an instant: past roughly
      // ±275 000 years there is no DateTime to build, and a client can put any
      // integer in a payload nobody verified.
      final token = _tokenWithPayload({'userId': 'igor', 'exp': 9223372036854});

      await expectLater(
        () => TomAuthorizationCache.storePrincipal(token, _principal('igor')),
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.invalid_expiry',
          ),
        ),
      );
    });

    test('a validUntil claim alone does not satisfy the guard', () async {
      // The claim this module used to read, on its own. Naming it is what
      // makes the switch to `exp` visible rather than incidental: a token
      // carrying only the Tom convenience is not cacheable, because nothing
      // the rest of the system enforces agrees with it.
      final token = _tokenWithPayload({
        'userId': 'iris',
        'validUntil': DateTime.now()
            .add(const Duration(hours: 2))
            .toIso8601String(),
      });

      await expectLater(
        () => TomAuthorizationCache.storePrincipal(token, _principal('iris')),
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.missing_expiry',
          ),
        ),
      );
    });

    test('names the claim and the token in the failure', () async {
      // The complaint this guard answers was diagnosability: a bare TypeError
      // named neither, so the message is part of the contract, not decoration.
      final token = _tokenWithPayload({
        'userId': 'irene',
        'exp': 'tomorrow-ish',
      });

      Object? caught;
      try {
        await TomAuthorizationCache.storePrincipal(token, _principal('irene'));
      } catch (e) {
        caught = e;
      }

      final message = (caught as TomAuthorizationCacheException).parameters;
      expect(message?['claim'], 'exp');
      expect(message?['value'], 'tomorrow-ish');
      expect(message?['token'], startsWith(token.tokenString.substring(0, 20)));
    });

    test('stores nothing when the claim is rejected', () async {
      // The guard has to run before the map is touched: a half-completed write
      // would leave an entry with a lifetime nobody chose, which is the outcome
      // refusing the write exists to avoid.
      final token = _tokenWithPayload({'userId': 'ida'});

      await expectLater(
        () => TomAuthorizationCache.storePrincipal(token, _principal('ida')),
        throwsA(isA<TomAuthorizationCacheException>()),
      );

      expect(await TomAuthorizationCache.getPrincipal(token), isNull);
    });

    test('accepts a well-formed exp supplied by a client', () async {
      // The companion case: the guard must not reject the tokens this server
      // actually issues, and the instant it reads must be the one in the claim.
      final expiry = DateTime.now().toUtc().add(const Duration(hours: 3));
      final token = _tokenWithPayload({
        'userId': 'isla',
        'exp': expiry.millisecondsSinceEpoch ~/ 1000,
      });

      await TomAuthorizationCache.storePrincipal(token, _principal('isla'));

      final cached = await TomAuthorizationCache.getPrincipal(token);
      expect(cached!.username, 'isla');
    });

    test('an exp is read as UTC whatever the reading zone is', () async {
      // The reason for preferring `exp` that a same-zone test cannot show. An
      // ISO string without an offset means whatever the reader's zone says, so
      // a token minted in one zone and cached by a server in another was off by
      // the difference. An epoch second has no zone to get wrong: the instant
      // built here is the instant the claim names, and the check below is that
      // the entry lives exactly as long as the claim says rather than as long
      // as this machine's offset would make it.
      final expiry = DateTime.now().toUtc().add(const Duration(hours: 3));
      final token = _tokenWithPayload({
        'userId': 'ivor',
        'exp': expiry.millisecondsSinceEpoch ~/ 1000,
        // A local ISO string naming a *different* instant, as a same-payload
        // decoy: reading it instead would put the entry three hours out
        // wherever this runs with a non-zero offset, and would expire it
        // outright anywhere east of UTC.
        'validUntil': DateTime.now()
            .subtract(const Duration(hours: 1))
            .toIso8601String(),
      });

      await TomAuthorizationCache.storePrincipal(token, _principal('ivor'));

      expect(
        (await TomAuthorizationCache.getPrincipal(token))!.username,
        'ivor',
      );
    });
  });

  group('Cross-isolate command objects', () {
    test('store message carries token and principal', () {
      final token = _token('alice');
      final principal = _principal('alice');
      final msg = TomAuthorizationCacheStoreMessage(token, principal);
      expect(msg.authenticationToken, same(token));
      expect(msg.authorizedPrincipal, same(principal));
    });

    test('retrieve message carries the token', () {
      final token = _token('alice');
      final msg = TomAuthorizationCacheRetrieveMessage(token);
      expect(msg.authenticationToken, same(token));
    });
  });

  // Worker-isolate forwarding decision (mirrors cache_test's forwarding group).
  // Off the main isolate, getPrincipal/storePrincipal forward to the creator
  // isolate via TomWorker.executeInCreator. In this single-isolate test process
  // there is no back channel, so the forwarding attempt throws
  // TomWorkerException — proof the off-isolate branch was taken rather than the
  // local map being touched.
  //
  // That is all this group establishes, and it is worth saying so: which branch
  // ran says nothing about what the branch returns. The round-trip group below
  // is what covers the answers.
  group('TomAuthorizationCache (worker isolate forwarding)', () {
    setUp(() => TomWorker.simulateWorkerIsolate());
    tearDown(() => TomWorker.resetIsMainIsolate());

    test('getPrincipal forwards the lookup to the creator isolate', () {
      expect(
        () => TomAuthorizationCache.getPrincipal(_token('alice')),
        throwsA(isA<TomWorkerException>()),
      );
    });

    test('storePrincipal forwards the write to the creator isolate', () {
      expect(
        () => TomAuthorizationCache.storePrincipal(
          _token('alice'),
          _principal('alice'),
        ),
        throwsA(isA<TomWorkerException>()),
      );
    });
  });

  // The branch-selection group above proves only which branch was taken. This
  // one runs the forwarding for real, in a spawned isolate with the creator-side
  // executor registered, because the defect it guards against lives in the
  // transport rather than in either branch: an expiry raised on the creator used
  // to arrive in the worker as an ordinary value, fail the `is TomPrincipal`
  // test, and leave `getPrincipal` returning `null`. Both signals then looked
  // like a miss exactly where the request pipeline runs.
  group('TomAuthorizationCache (worker isolate round trip)', () {
    final executor = TomAuthorizationCacheExecutor();
    // Registered after the cache executor so that it sees exactly the commands
    // the cache executor declined. See the last test in this group.
    final trailing = _RecordingExecutor();
    late TomWorker worker;

    setUp(() async {
      TomWorker.addExecutor(executor);
      TomWorker.addExecutor(trailing);
      trailing.seen.clear();
      worker = await TomWorker.spawn(
        TomWorker.startRemoteIsolate,
        _CacheWorkerContext(),
      );
    });

    tearDown(() {
      worker.close();
      // The registry is process-global, so withdraw exactly this registration;
      // clearExecutors would discard whatever else the process had installed.
      TomWorker.removeExecutor(executor);
      TomWorker.removeExecutor(trailing);
    });

    test('an expired entry reaches the worker as an expiry', () async {
      final token = _token('erin', validFor: const Duration(hours: -1));
      await TomAuthorizationCache.storePrincipal(token, _principal('erin'));

      final answer = await worker
          .executeCommand(ProbeCacheCommand(token))
          .timeout(const Duration(seconds: 10));

      expect(answer, 'expired:authorization.cache.expired_principal');
    });

    test('a miss becomes a hit once the creator stores the token', () async {
      // Asserting the miss on its own would be worthless: an unknown token
      // reads as a miss whether the creator answered or nothing did. Verified
      // by deleting the addExecutor above — the bare assertion stays green,
      // because an unserviced command once came back as the same value a miss
      // does, and `is TomPrincipal` rejected both alike.
      //
      // So the two probes share one token and one worker, and only the
      // creator's map changes between them. A transition from miss to hit can
      // only be that map being read, which pins the miss as an answer rather
      // than as silence.
      final token = _token('henry');

      final beforeStore = await worker
          .executeCommand(ProbeCacheCommand(token))
          .timeout(const Duration(seconds: 10));
      expect(beforeStore, 'miss');

      await TomAuthorizationCache.storePrincipal(token, _principal('henry'));

      final afterStore = await worker
          .executeCommand(ProbeCacheCommand(token))
          .timeout(const Duration(seconds: 10));
      expect(afterStore, 'hit:henry');
    });

    test('a live entry reaches the worker as the principal', () async {
      final token = _token('frank');
      await TomAuthorizationCache.storePrincipal(token, _principal('frank'));

      final answer = await worker
          .executeCommand(ProbeCacheCommand(token))
          .timeout(const Duration(seconds: 10));

      expect(answer, 'hit:frank');
    });

    test('a worker-side store lands in the creator cache', () async {
      // Closes the loop: the write forwards too, so the read above is not the
      // only half of the pair that crosses the boundary.
      final token = _token('grace');
      final stored = await worker
          .executeCommand(StoreThroughWorkerCommand(token, _principal('grace')))
          .timeout(const Duration(seconds: 10));
      expect(stored, 'stored');

      final cached = await TomAuthorizationCache.getPrincipal(token);
      expect(cached!.username, 'grace');
    });

    test(
      'a worker-stored entry expires for the worker that stored it',
      () async {
        // The whole loop in one test, with the main isolate touching neither
        // end: the worker writes, the creator keeps the entry, the worker reads
        // it back. Each test above crosses the boundary once and has the main
        // isolate supply the other half, so this is the only one that would
        // notice the two halves agreeing with the main isolate but not with each
        // other — and it lands on the expiry, the answer that goes missing when
        // they do.
        final token = _token('helen', validFor: const Duration(hours: -1));

        final stored = await worker
            .executeCommand(
              StoreThroughWorkerCommand(token, _principal('helen')),
            )
            .timeout(const Duration(seconds: 10));
        expect(stored, 'stored');

        final answer = await worker
            .executeCommand(ProbeCacheCommand(token))
            .timeout(const Duration(seconds: 10));

        expect(answer, 'expired:authorization.cache.expired_principal');
      },
    );

    test('a worker-side store of a malformed token is refused', () async {
      // The guard lives on the creator side, so a worker only learns that its
      // store was refused if the refusal travels back. Nothing else in this
      // group would notice it not travelling: a store that returns normally
      // and a store that never happened look identical from the worker, so
      // without the throw the worker reads the second as the first — the same
      // failure shape as the lost expiry above, one method along.
      final token = _tokenWithPayload({'userId': 'ivan'});

      final answer = await worker
          .executeCommand(StoreThroughWorkerCommand(token, _principal('ivan')))
          .timeout(const Duration(seconds: 10));

      expect(answer, 'rejected:authorization.cache.missing_expiry');
      expect(await TomAuthorizationCache.getPrincipal(token), isNull);
    });

    test('a forwarded store claims the command, ending the chain', () async {
      // A store settles to nothing, and the creator decides whether an
      // executor claimed a command by comparing what it settled to against
      // TomExecutor.noResult. `null` is not that sentinel, so the chain must
      // stop at the cache executor -- but the two are close enough that the
      // distinction is worth pinning rather than assuming. If a settled-to-
      // nothing store ever read as "not handled", every executor behind this
      // one would be offered a store it has no business seeing, and the worker
      // would be told its store was refused for want of an executor that was
      // in fact registered and had in fact run.
      //
      // The other tests in this group cannot see this: with one executor
      // registered, claiming the command and falling off the end of the chain
      // look the same.
      final token = _token('quinn');

      final stored = await worker
          .executeCommand(StoreThroughWorkerCommand(token, _principal('quinn')))
          .timeout(const Duration(seconds: 10));

      expect(stored, 'stored');
      expect(
        (await TomAuthorizationCache.getPrincipal(token))!.username,
        'quinn',
      );

      // A command nobody claims, to show the recorder is genuinely behind the
      // cache executor in the chain. Without this the assertion below would
      // hold just as well if the recorder were never consulted at all.
      final probe = await worker
          .executeCommand(ProbeChainCommand())
          .timeout(const Duration(seconds: 10));
      expect(probe, 'notHandled');
      expect(trailing.seen, contains('unclaimed-probe'));

      expect(
        trailing.seen.whereType<TomAuthorizationCacheStoreMessage>(),
        isEmpty,
      );
    });
  });

  // Everything above registers the cache executor on the creator. This group
  // is what happens when a deployment forgets to, which is the whole reason
  // the transport learned to say "nothing claimed this".
  //
  // Before it could, the answer was the same value a forwarded *miss* arrived
  // as, so a worker read every lookup as a miss and
  // every store as a success. Neither is visible from the worker, and both
  // survive a green suite: the "a miss becomes a hit" test above exists
  // because deleting the addExecutor from its setUp left the bare miss
  // assertion passing.
  group('TomAuthorizationCache (worker isolate, no executor registered)', () {
    late TomWorker worker;

    setUp(() async {
      // Deliberately no addExecutor. The creator's chain is whatever the
      // process already had, and none of it claims a cache message.
      worker = await TomWorker.spawn(
        TomWorker.startRemoteIsolate,
        _CacheWorkerContext(),
      );
    });

    tearDown(() => worker.close());

    test('a read is refused rather than reported as a miss', () async {
      final answer = await worker
          .executeCommand(ProbeCacheCommand(_token('nora')))
          .timeout(const Duration(seconds: 10));

      // Not 'miss'. A miss is an answer about the token; this is an answer
      // about the process, and every read in it would give the same one
      // for ever while every request silently re-resolved its principal.
      expect(answer, 'expired:authorization.cache.executor_not_registered');
    });

    test('a store is refused rather than reported as a success', () async {
      // The worse of the two: storePrincipal ignored the response entirely, so
      // a write into a process with no executor completed normally and the
      // caller was told it had happened.
      final token = _token('oscar');

      final answer = await worker
          .executeCommand(StoreThroughWorkerCommand(token, _principal('oscar')))
          .timeout(const Duration(seconds: 10));

      expect(answer, 'rejected:authorization.cache.executor_not_registered');
      // And it really did not land, which is what makes the refusal honest
      // rather than merely loud.
      expect(await TomAuthorizationCache.getPrincipal(token), isNull);
    });
  });

  group('TomAuthorizationCacheExecutor', () {
    final executor = TomAuthorizationCacheExecutor();

    test('handles a store message, returning the store to be awaited', () async {
      // The future is returned rather than discarded so that a refusal reaches
      // the worker that asked for the store. What it settles to is nothing:
      // there is no count or status a store could report, so the assertion is
      // that awaiting it completes and the principal is there afterwards.
      final token = _token('carol');
      final result = executor.execute(
        TomAuthorizationCacheStoreMessage(token, _principal('carol')),
      );
      expect(result, isA<Future<void>>());
      await (result as Future<void>);
      expect(
        (await TomAuthorizationCache.getPrincipal(token))!.username,
        'carol',
      );
    });

    test('surfaces a refused store as a throw the caller can await', () async {
      final result = executor.execute(
        TomAuthorizationCacheStoreMessage(
          _tokenWithPayload({'userId': 'jane'}),
          _principal('jane'),
        ),
      );
      await expectLater(
        result as Future<Object?>,
        throwsA(
          isA<TomAuthorizationCacheException>().having(
            (e) => e.key,
            'key',
            'authorization.cache.missing_expiry',
          ),
        ),
      );
    });

    test(
      'handles a retrieve message, resolving to the stored principal',
      () async {
        final token = _token('dave');
        await (executor.execute(
              TomAuthorizationCacheStoreMessage(token, _principal('dave')),
            )
            as Future<void>);
        final result = executor.execute(
          TomAuthorizationCacheRetrieveMessage(token),
        );
        final principal = await (result as Future<TomPrincipal?>);
        expect(principal!.username, 'dave');
      },
    );

    test('returns TomExecutor.noResult for an unrelated command', () {
      expect(
        identical(
          executor.execute('not a cache command'),
          TomExecutor.noResult,
        ),
        isTrue,
      );
    });
  });
}
