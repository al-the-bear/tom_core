/// Server-side sessions without a database: opening, the secrets kept as
/// hashes, refresh-token rotation and reuse, DPoP binding, the limits,
/// ending one, a principal's or a tenant's sessions, application sessions
/// with the logout-token hand-over, step-up, the step-up demand and the
/// allow-list of a restricted session kind.
library;

import 'dart:convert';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

Matcher _throwsKey(String key) =>
    throwsA(isA<TomServerException>().having((e) => e.key, 'key', key));

/// A token carrying [claims], unsigned: what the revocation check reads.
TomClientJwtToken _token(Map<String, Object?> claims) {
  String segment(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return TomClientJwtToken(
    '${segment({'alg': 'HS256', 'typ': 'JWT'})}.${segment(claims)}.sig',
    decrypt: false,
  );
}

class _Delivery implements TomLogoutTokenDelivery {
  final List<TomSessionEnded> delivered = [];

  @override
  Future<void> deliver(TomSessionEnded ended) async => delivered.add(ended);
}

void main() {
  late DateTime now;
  late TomMemorySessionStore store;
  late _Delivery delivery;
  late TomSessions sessions;

  TomSessions make({int? limit}) => TomSessions(
    store: store,
    delivery: delivery,
    clock: () => now,
    applicationSessionLimit: limit == null ? null : (_) => limit,
    settings: const TomSessionSettings(
      limits: TomSessionLimits(
        idle: Duration(minutes: 30),
        absolute: Duration(hours: 8),
      ),
    ),
  );

  int seconds(DateTime at) => at.millisecondsSinceEpoch ~/ 1000;

  setUp(() async {
    now = DateTime.utc(2026, 12, 22, 9);
    store = TomMemorySessionStore();
    delivery = _Delivery();
    sessions = make();
    TomAuthorizationCache.instance.dispose();
    await TomCacheInvalidator.reset();
  });

  tearDown(() => TomAuthorizationCache.instance.dispose());

  test('SE-1: a session keeps its cookie secret and refresh token only as '
      'hashes; the sid is opaque and differs from both', () async {
    final opened = await sessions.open(
      username: 'alice',
      client: 'web',
      device: 'laptop',
      actingFor: 'bob',
    );
    final stored = (await store.read(null, opened.session.id))!;
    expect(stored.secretHash, TomSessions.hashOf(opened.secret));
    expect(stored.refreshHash, TomSessions.hashOf(opened.refreshToken!));
    expect(stored.id, isNot(contains(opened.secret)));
    expect(stored.toString(), isNot(contains(opened.secret)));
    expect(
      [stored.client, stored.device, stored.actingFor],
      ['web', 'laptop', 'bob'],
    );
    expect((await sessions.bySecret(opened.secret)).id, stored.id);
    await expectLater(
      sessions.bySecret('guessed'),
      _throwsKey('session.unknown'),
    );
  });

  test('SE-2: a refresh token is rotated on every use; a reused one revokes '
      'the family, ends the session and its tokens are refused', () async {
    final opened = await sessions.open(username: 'alice');
    final first = opened.refreshToken!;
    final second = await sessions.refresh(first);
    final third = await sessions.refresh(second.refreshToken);
    expect(third.session.refreshGeneration, 2);
    final token = _token({
      'username': 'alice',
      'sid': opened.session.id,
      'iat': seconds(now),
    });
    expect(TomAuthorizationCache.isRevoked(token), isFalse);

    await expectLater(
      sessions.refresh(first),
      _throwsKey('session.refresh.reused'),
    );
    final ended = (await store.read(null, opened.session.id))!;
    expect(ended.endCause, TomSessionEndCause.refreshReuse);
    // The next request with the session's token is refused...
    expect(TomAuthorizationCache.isRevoked(token), isTrue);
    // ...and the family's live token renews nothing any more.
    await expectLater(
      sessions.refresh(third.refreshToken),
      _throwsKey('session.ended'),
    );
    await expectLater(
      sessions.refresh('not.a.token'),
      _throwsKey('session.refresh.invalid'),
    );
  });

  test('SE-3: a DPoP-bound family keeps its key thumbprint across rotations '
      'and is renewed with that key only', () async {
    final opened = await sessions.open(
      username: 'alice',
      refreshKeyThumbprint: 'jkt-1',
    );
    await expectLater(
      sessions.refresh(opened.refreshToken!, keyThumbprint: 'jkt-2'),
      _throwsKey('session.refresh.key_mismatch'),
    );
    final next = await sessions.refresh(
      opened.refreshToken!,
      keyThumbprint: 'jkt-1',
    );
    expect(next.session.refreshKeyThumbprint, 'jkt-1');
    final after = await sessions.refresh(
      next.refreshToken,
      keyThumbprint: 'jkt-1',
    );
    expect(after.session.refreshKeyThumbprint, 'jkt-1');
  });

  test(
    'SE-4: the idle and absolute limits end a session with their cause',
    () async {
      final idle = await sessions.open(username: 'alice');
      now = now.add(const Duration(minutes: 31));
      await expectLater(
        sessions.requireLive(idle.session.id),
        _throwsKey('session.ended'),
      );
      expect(
        (await store.read(null, idle.session.id))!.endCause,
        TomSessionEndCause.idleTimeout,
      );

      final kept = await sessions.open(username: 'alice');
      for (var i = 0; i < 16; i++) {
        now = now.add(const Duration(minutes: 29));
        await sessions.touch(kept.session.id);
      }
      now = now.add(const Duration(minutes: 29));
      await expectLater(
        sessions.refresh(kept.refreshToken!),
        _throwsKey('session.ended'),
      );
      expect(
        (await store.read(null, kept.session.id))!.endCause,
        TomSessionEndCause.absoluteTimeout,
      );
    },
  );

  test('SE-5: the limits are settings; an administrator\'s and a '
      'stay-signed-in session get their own', () async {
    final settings = TomSessionSettings.fromConfiguration({
      'idleMinutes': 10,
      'absoluteHours': 2,
      'administratorIdleMinutes': 5,
      'administratorAbsoluteHours': 1,
      'staySignedInIdleDays': 7,
      'staySignedInAbsoluteDays': 14,
    });
    expect(settings.limits.idle, const Duration(minutes: 10));
    expect(
      settings
          .limitsFor(
            kind: TomSessionKind.interactive,
            administrator: true,
            staySignedIn: true,
          )
          .absolute,
      const Duration(hours: 1),
    );
    expect(
      settings
          .limitsFor(
            kind: TomSessionKind.keyRecovery,
            administrator: false,
            staySignedIn: false,
          )
          .idle,
      const Duration(minutes: 5),
    );
    expect(
      settings
          .limitsFor(
            kind: TomSessionKind.interactive,
            administrator: false,
            staySignedIn: true,
          )
          .idle,
      const Duration(days: 7),
    );
    expect(
      () => TomSessionSettings.fromConfiguration({'idleMinutes': 0}),
      _throwsKey('session.config.invalid'),
    );
  });

  test('SE-6: a principal\'s sessions are listed and ended together; every '
      'end is recorded with its cause', () async {
    final a = await sessions.open(username: 'alice', client: 'web');
    final b = await sessions.open(username: 'alice', client: 'phone');
    await sessions.open(username: 'bob');
    expect(
      [for (final s in await sessions.listFor('alice')) s.client],
      ['web', 'phone'],
    );
    expect(await sessions.endAllFor('alice', TomSessionEndCause.frozen), 2);
    expect(await sessions.listFor('alice'), isEmpty);
    final ended = await sessions.listFor('alice', includeEnded: true);
    expect({for (final s in ended) s.endCause}, {TomSessionEndCause.frozen});
    expect(ended.every((s) => s.secretHash == null), isTrue);
    for (final s in [a, b]) {
      expect(TomAuthorizationCache.isSessionEnded(s.session.id), isTrue);
    }
    expect(await sessions.listFor('bob'), hasLength(1));
  });

  test('SE-7: ending a tenant ends its sessions and revokes every token of '
      'the tenant issued until then, with the cause recorded', () async {
    final opened = await TomTenantContext.run(
      'acme',
      () => sessions.open(username: 'alice'),
    );
    await TomTenantContext.run('other', () => sessions.open(username: 'alice'));
    final earlier = _token({
      'username': 'carol',
      'tenant': 'acme',
      'iat': seconds(DateTime.now()) - 60,
    });
    expect(TomAuthorizationCache.isRevoked(earlier), isFalse);

    final count = await sessions.endAllForTenant(
      'acme',
      TomSessionEndCause.tenantKeyChanged,
    );
    expect(count, 1);
    final ended = (await store.read('acme', opened.session.id))!;
    expect(ended.endCause, TomSessionEndCause.tenantKeyChanged);
    expect(
      delivery.delivered.single.cause,
      TomSessionEndCause.tenantKeyChanged,
    );
    // A token naming no session is revoked too; another tenant's is not.
    expect(TomAuthorizationCache.isRevoked(earlier), isTrue);
    expect(
      TomAuthorizationCache.isRevoked(
        _token({'username': 'carol', 'tenant': 'other', 'iat': seconds(now)}),
      ),
      isFalse,
    );
    expect(await store.list('other'), hasLength(1));
  });

  test(
    'SE-8: an application session ends with its session; the delivery is '
    'handed exactly the clients that held one, each with an opaque sid',
    () async {
      final parent = await sessions.open(username: 'alice');
      final crm = await sessions.openApplicationSession(
        parent: parent.session.id,
        application: 'crm',
      );
      final wiki = await sessions.openApplicationSession(
        parent: parent.session.id,
        application: 'wiki',
        samlSessionIndex: '_idx-42',
      );
      expect(crm.session.id, isNot(parent.session.id));
      expect(crm.refreshToken, isNotNull);
      expect(wiki.session.samlSessionIndex, '_idx-42');

      await sessions.end(parent.session.id, TomSessionEndCause.signOut);
      final ended = delivery.delivered.single;
      expect(ended.session.id, parent.session.id);
      expect(ended.applications, {'crm', 'wiki'});
      expect(ended.cause, TomSessionEndCause.signOut);
      final claims = TomSessionEnded.logoutTokenClaims(
        ended.applicationSessions.firstWhere((s) => s.application == 'wiki'),
        issuer: 'https://id.example.test',
      );
      expect(claims['sid'], parent.session.id);
      expect(claims['aud'], 'wiki');
      expect(
        claims['events'],
        contains('http://schemas.openid.net/event/backchannel-logout'),
      );
      for (final s in [crm, wiki]) {
        expect(
          (await store.read(null, s.session.id))!.endCause,
          TomSessionEndCause.signOut,
        );
      }
    },
  );

  test('SE-9: an application session that ends alone — the concurrent '
      'limit, a disabled client — is handed on for that client only', () async {
    sessions = make(limit: 1);
    final first = await sessions.open(username: 'alice');
    final second = await sessions.open(username: 'alice');
    final older = await sessions.openApplicationSession(
      parent: first.session.id,
      application: 'crm',
    );
    final newer = await sessions.openApplicationSession(
      parent: second.session.id,
      application: 'crm',
    );
    final alone = delivery.delivered.single;
    expect(alone.session.id, older.session.id);
    expect(alone.applications, {'crm'});
    expect(alone.cause, TomSessionEndCause.concurrentLimit);
    expect((await store.read(null, first.session.id))!.isEnded, isFalse);

    expect(await sessions.endApplication('crm'), 1);
    final removed = delivery.delivered.last;
    expect(removed.session.id, newer.session.id);
    expect(removed.cause, TomSessionEndCause.clientRemoved);
    expect((await store.read(null, second.session.id))!.isEnded, isFalse);
  });

  test('SE-10: a step-up renews auth_time and the class, records the method '
      'and replaces the cookie secret; the sid stays', () async {
    final opened = await sessions.open(username: 'alice');
    now = now.add(const Duration(minutes: 10));
    final stepped = await sessions.stepUp(opened.session.id, method: 'totp');
    expect(stepped.session.id, opened.session.id);
    expect(stepped.secret, isNot(opened.secret));
    expect(stepped.session.authTime, now);
    expect(stepped.session.secondFactorAt, now);
    expect(stepped.session.acr, TomAcr.multiFactor);
    expect(stepped.session.stepUpMethod, 'totp');
    expect(stepped.session.methods, [TomAmr.password, TomAmr.oneTimePassword]);
    await expectLater(
      sessions.bySecret(opened.secret),
      _throwsKey('session.unknown'),
    );
    expect((await sessions.bySecret(stepped.secret)).id, opened.session.id);
  });

  test('SE-11: a key-recovery session is never renewed and opens no '
      'application session; it takes the administrator limits', () async {
    final opened = await sessions.open(
      username: 'alice',
      kind: TomSessionKind.keyRecovery,
      staySignedIn: true,
    );
    expect(opened.refreshToken, isNull);
    expect(opened.session.staySignedIn, isFalse);
    expect(opened.session.administrator, isTrue);
    expect(
      opened.session.absoluteLimit,
      const TomSessionSettings().administratorLimits.absolute,
    );
    await expectLater(
      sessions.openApplicationSession(
        parent: opened.session.id,
        application: 'crm',
      ),
      _throwsKey('session.single_sign_on.refused'),
    );
  });

  group('TomStepUp', () {
    test('SE-12: the demand is the typed key, with the class and age it '
        'asks for', () {
      final token = _token({
        'acr': TomAcr.singleFactor,
        'auth_time': seconds(now.subtract(const Duration(minutes: 20))),
      });
      expect(
        () => TomStepUp.require(token: token, acr: TomAcr.multiFactor),
        throwsA(
          isA<TomStepUpRequiredException>()
              .having((e) => e.key, 'key', TomStepUp.requiredKey)
              .having((e) => e.key, 'key', 'authentication.step_up.required')
              .having((e) => e.parameters?['acr'], 'acr', TomAcr.multiFactor),
        ),
      );
      expect(
        () => TomStepUp.require(
          token: token,
          maxAge: const Duration(minutes: 5),
          now: now,
        ),
        throwsA(
          isA<TomStepUpRequiredException>().having(
            (e) => e.parameters?['maxAge'],
            'maxAge',
            300,
          ),
        ),
      );
      TomStepUp.require(
        token: token,
        acr: TomAcr.singleFactor,
        maxAge: const Duration(hours: 1),
        now: now,
      );
    });
  });

  group('TomSessionKinds', () {
    tearDown(TomSessionKinds.reset);

    test('SE-13: a key-recovery token reaches only its allow-list; an '
        'interactive one everything', () {
      final recovery = _token({'skind': 'keyRecovery'});
      expect(TomSessionKinds.allows(recovery, 'GET', '/tenant-keys'), isFalse);
      TomSessionKinds.allow(TomSessionKind.keyRecovery, [
        'POST /tenant-keys/*',
        '* /tenant-keys',
      ]);
      expect(TomSessionKinds.allows(recovery, 'get', '/tenant-keys'), isTrue);
      expect(
        TomSessionKinds.allows(recovery, 'POST', '/tenant-keys/rotate'),
        isTrue,
      );
      expect(
        TomSessionKinds.allows(recovery, 'GET', '/tenant-keys/rotate'),
        isFalse,
      );
      expect(TomSessionKinds.allows(recovery, 'GET', '/users'), isFalse);
      expect(
        TomSessionKinds.allows(_token({'username': 'a'}), 'GET', '/users'),
        isTrue,
      );
    });
  });

  test('SE-14: a reuse grace may answer the successor of the token just '
      'rotated; without one, or for an older token, the family ends', () async {
    final opened = await sessions.open(username: 'alice');
    final first = opened.refreshToken!;
    final second = await sessions.refresh(first);
    final forgiven = await sessions.refresh(
      first,
      reuseGrace: (record, presented) async =>
          presented == first ? second.refreshToken : null,
    );
    expect(forgiven.refreshToken, second.refreshToken);
    expect(forgiven.session.id, opened.session.id);
    expect((await store.read(null, opened.session.id))!.endCause, isNull);

    final third = await sessions.refresh(second.refreshToken);
    // Two generations back is never forgiven, whatever the grace says.
    await expectLater(
      sessions.refresh(first, reuseGrace: (_, _) async => third.refreshToken),
      _throwsKey('session.refresh.reused'),
    );
    expect(
      (await store.read(null, opened.session.id))!.endCause,
      TomSessionEndCause.refreshReuse,
    );
  });

  test(
    'SE-15: a grace that answers nothing ends the family as a reuse',
    () async {
      final opened = await sessions.open(username: 'alice');
      final first = opened.refreshToken!;
      await sessions.refresh(first);
      await expectLater(
        sessions.refresh(first, reuseGrace: (_, _) async => null),
        _throwsKey('session.refresh.reused'),
      );
    },
  );

  test('SE-16: liveByRefreshToken reads the current token only, and changes '
      'nothing', () async {
    final opened = await sessions.open(username: 'alice');
    final first = opened.refreshToken!;
    expect((await sessions.liveByRefreshToken(first))?.id, opened.session.id);
    final second = await sessions.refresh(first);
    expect(await sessions.liveByRefreshToken(first), isNull, reason: 'spent');
    expect(
      (await sessions.liveByRefreshToken(second.refreshToken))?.id,
      opened.session.id,
    );
    expect(await sessions.liveByRefreshToken('x.1.y'), isNull);
    expect(await sessions.liveByRefreshToken('nonsense'), isNull);
    expect((await store.read(null, opened.session.id))!.isEnded, isFalse);
    now = now.add(const Duration(hours: 9));
    expect(
      await sessions.liveByRefreshToken(second.refreshToken),
      isNull,
      reason: 'past the absolute limit',
    );
  });

  test('SE-17: endByRefreshToken ends the session of the family, by any of '
      'its tokens', () async {
    final opened = await sessions.open(username: 'alice');
    final first = opened.refreshToken!;
    await sessions.refresh(first);
    expect(
      await sessions.endByRefreshToken(first, TomSessionEndCause.revoked),
      isTrue,
    );
    final ended = (await store.read(null, opened.session.id))!;
    expect(ended.endCause, TomSessionEndCause.revoked);
    expect(
      await sessions.endByRefreshToken(first, TomSessionEndCause.revoked),
      isFalse,
      reason: 'already ended',
    );
    expect(
      await sessions.endByRefreshToken('x.1.y', TomSessionEndCause.revoked),
      isFalse,
    );
  });
}
