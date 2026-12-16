/// M-of-N quorum approval: a request under a quorum held as a proposal and
/// answered 202; M-1 signatures do not run it, the M-th runs it as the
/// requester exactly once; a non-approver's, a duplicate or a signature over
/// another digest refused; expiry, withdrawal and rejection; the approver set
/// changed only by its own quorum; every step audited; the endpoint pipeline
/// holding a real endpoint; the endpoints and the configuration.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

TomPrincipal _user(String name, {String? tenant}) => TomPrincipal(
  user: TomUser(id: name, username: name),
  authenticated: true,
  tenant: tenant,
);

Future<T> _as<T>(TomPrincipal? principal, Future<T> Function() body) =>
    runZoned(body, zoneValues: {TomPrincipal: principal});

/// A key approver: its id and Ed25519 seed.
class _Key {
  _Key(this.id) : seed = TomEd25519Signature.generateSeed();

  final String id;
  final Uint8List seed;

  TomQuorumApprover get approver => TomQuorumApprover(
    id: id,
    publicKey: TomEd25519Signature.publicKeyOf(seed),
    algorithm: TomSignatures.ed25519,
  );

  String approve(TomQuorumProposal p) =>
      base64.encode(TomEd25519Signature.sign(seed, p.approvalMessage));

  String rejectSig(TomQuorumProposal p) =>
      base64.encode(TomEd25519Signature.sign(seed, p.rejectionMessage));
}

class _Clock {
  DateTime now = DateTime.utc(2030, 6, 1, 12);
  DateTime call() => now;
}

Matcher _refused(String key) =>
    throwsA(isA<TomQuorumException>().having((e) => e.key, 'key', key));

void main() {
  setUpAll(initializeReflection);

  late _Key k1, k2, k3;
  late _Clock clock;
  late TomMemoryAuditSink audit;
  late List<({Request request, TomPrincipal? principal, String body})> runs;
  late TomQuorum quorum;

  TomQuorum build({int threshold = 2, Duration? lifetime}) => TomQuorum(
    policy: TomQuorumPolicy(
      rules: [
        TomQuorumRule(methods: {'DELETE'}, path: '/admin/users/<id>'),
        TomQuorumRule(permission: 'admin.keys'),
        TomQuorumRule(path: '/admin/danger/*'),
      ],
      approvers: TomQuorumApproverSet([
        k1.approver,
        k2.approver,
        k3.approver,
        TomQuorumApprover(id: 'carol', username: 'carol'),
      ], threshold),
      proposalLifetime: lifetime ?? const Duration(days: 7),
    ),
    clock: clock.call,
    executor: (request) async {
      runs.add((
        request: request,
        principal: getFromCurrentZone<TomPrincipal>(),
        body: await request.readAsString(),
      ));
      return Response.ok('deleted');
    },
  );

  setUp(() {
    k1 = _Key('k1');
    k2 = _Key('k2');
    k3 = _Key('k3');
    clock = _Clock();
    audit = TomMemoryAuditSink();
    TomAuditTrail.install(audit);
    runs = [];
    quorum = build();
    TomQuorum.install(quorum);
  });

  tearDown(() {
    TomQuorum.reset();
    TomAuditTrail.uninstall();
  });

  Request request(
    String method,
    String path, {
    String body = '',
    String contentType = 'application/json',
  }) => Request(
    method,
    Uri.parse('http://localhost$path'),
    body: body,
    headers: {'content-type': contentType},
  );

  /// alice's `DELETE /admin/users/7`, held: the proposal.
  Future<TomQuorumProposal> held({String body = '{"b":2,"a":1}'}) async {
    final response = await _as(
      _user('alice', tenant: 'acme'),
      () => quorum.holdIfRequired(
        request('DELETE', '/admin/users/7?hard=true', body: body),
        route: '/admin/users/<id>',
      ),
    );
    expect(response!.statusCode, 202);
    final json = jsonDecode(await response.readAsString()) as Map;
    expect(
      response.headers['location'],
      '/quorum/proposals/${json['proposalId']}',
    );
    return quorum.proposal('${json['proposalId']}');
  }

  group('holding', () {
    test('Q-01: a request under a rule is held and answered 202 with its id, '
        'digest, threshold and approvers', () async {
      final response = await _as(
        _user('alice'),
        () => quorum.holdIfRequired(
          request('DELETE', '/admin/users/7'),
          route: '/admin/users/<id>',
        ),
      );
      final json = jsonDecode(await response!.readAsString()) as Map;
      expect(json['status'], 'pending');
      expect(json['threshold'], 2);
      expect(json['approvers'], ['k1', 'k2', 'k3', 'carol']);
      final proposal = await quorum.proposal('${json['proposalId']}');
      expect(json['digest'], proposal.digest);
      expect(proposal.requester, 'alice');
      expect(proposal.expiresAt, clock.now.add(const Duration(days: 7)));
      expect(runs, isEmpty);
    });

    test('Q-02: a request no rule names, of another method, or the run of an '
        'approved proposal is not held', () async {
      Future<Response?> hold(Request r, String route, [List<String>? perms]) =>
          _as(
            _user('alice'),
            () => quorum.holdIfRequired(
              r,
              route: route,
              permissions: perms ?? const [],
            ),
          );
      expect(
        await hold(request('GET', '/admin/users/7'), '/admin/users/<id>'),
        isNull,
      );
      expect(await hold(request('POST', '/orders'), '/orders'), isNull);
      expect(
        await hold(
          request(
            'DELETE',
            '/admin/users/7',
          ).change(context: {TomQuorum.approvedContextKey: 'qp_x'}),
          '/admin/users/<id>',
        ),
        isNull,
      );
      expect(
        (await hold(request('POST', '/keys'), '/keys', [
          'admin.keys',
        ]))!.statusCode,
        202,
        reason: 'a permission rule',
      );
      expect(
        (await hold(
          request('POST', '/admin/danger/x'),
          '/admin/danger/x',
        ))!.statusCode,
        202,
        reason: 'a route prefix',
      );
    });

    test('Q-03: the body is kept canonical, so key order does not change the '
        'digest of the same request', () async {
      final a = await held(body: '{"b":2,"a":1}');
      final b = await held(body: '{ "a": 1, "b": 2 }');
      expect(utf8.decode(a.body), '{"a":1,"b":2}');
      expect(utf8.decode(b.body), '{"a":1,"b":2}');
      expect(a.digest, isNot(b.digest), reason: 'each proposal is its own');
      expect(
        TomQuorumProposal.digestOf(
          id: a.id,
          kind: a.kind,
          method: a.method,
          uri: a.uri,
          contentType: a.contentType,
          body: b.body,
          requester: a.requester,
          expiresAt: a.expiresAt,
        ),
        a.digest,
      );
    });
  });

  group('signing', () {
    test('Q-04: M-1 signatures do not run it, the M-th runs it once, as the '
        'requester, in its tenant', () async {
      final p = await held();
      final first = await quorum.sign(p.id, 'k1', signature: k1.approve(p));
      expect(first.status, TomQuorumStatus.pending);
      expect(runs, isEmpty);
      final done = await quorum.sign(p.id, 'k2', signature: k2.approve(p));
      expect(done.status, TomQuorumStatus.executed);
      expect(done.resultStatus, 200);
      expect(done.resultBody, 'deleted');
      expect(runs, hasLength(1));
      final run = runs.single;
      expect(run.request.method, 'DELETE');
      expect(run.request.requestedUri.path, '/admin/users/7');
      expect(run.request.requestedUri.query, 'hard=true');
      expect(run.body, '{"a":1,"b":2}');
      expect(run.principal?.username, 'alice');
      expect(run.request.context[TomQuorum.approvedContextKey], p.id);

      await expectLater(
        quorum.sign(p.id, 'k3', signature: k3.approve(p)),
        _refused('quorum.proposal.not_pending'),
      );
      expect(runs, hasLength(1), reason: 'exactly once');
    });

    test(
      'Q-05: two signatures racing to meet the threshold run it once',
      () async {
        final p = await held();
        await quorum.sign(p.id, 'k1', signature: k1.approve(p));
        final results = await Future.wait([
          quorum
              .sign(p.id, 'k2', signature: k2.approve(p))
              .then<Object>((v) => v, onError: (Object e) => e),
          quorum
              .sign(p.id, 'k3', signature: k3.approve(p))
              .then<Object>((v) => v, onError: (Object e) => e),
        ]);
        expect(runs, hasLength(1));
        expect(results.whereType<TomQuorumProposal>(), hasLength(1));
        expect(
          results.whereType<TomQuorumException>().single.key,
          'quorum.proposal.not_pending',
        );
      },
    );

    test('Q-06: a non-approver, a duplicate, a signature over another digest '
        'and a rejection signature used as approval are refused', () async {
      final p = await held();
      final other = await held();
      final stranger = _Key('k9');
      await expectLater(
        quorum.sign(p.id, 'k9', signature: stranger.approve(p)),
        _refused('quorum.signature.not_an_approver'),
      );
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k1.approve(other)),
        _refused('quorum.signature.invalid'),
      );
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k1.rejectSig(p)),
        _refused('quorum.signature.invalid'),
      );
      await expectLater(
        quorum.sign(p.id, 'k1', signature: '%%%'),
        _refused('quorum.signature.invalid'),
      );
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k2.approve(p)),
        _refused('quorum.signature.invalid'),
        reason: "k2's signature under k1's id",
      );
      await quorum.sign(p.id, 'k1', signature: k1.approve(p));
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k1.approve(p)),
        _refused('quorum.signature.duplicate'),
      );
      expect(runs, isEmpty);
      await expectLater(
        quorum.sign('qp_none', 'k1', signature: k1.approve(p)),
        _refused('quorum.proposal.unknown'),
      );
    });

    test('Q-07: a username approver approves by signing in, and nobody else '
        'in its name', () async {
      final p = await held();
      await expectLater(
        _as(_user('mallory'), () => quorum.sign(p.id, 'carol')),
        _refused('quorum.signature.invalid'),
      );
      await expectLater(
        quorum.sign(p.id, 'carol'),
        _refused('quorum.signature.invalid'),
        reason: 'nobody signed in',
      );
      await expectLater(
        _as(_user('carol'), () => quorum.sign(p.id, 'k1')),
        _refused('quorum.signature.invalid'),
        reason: 'a key approver needs its signature',
      );
      await _as(_user('carol'), () => quorum.sign(p.id, 'carol'));
      final done = await quorum.sign(p.id, 'k1', signature: k1.approve(p));
      expect(done.status, TomQuorumStatus.executed);
    });
  });

  group('ending without a run', () {
    test('Q-08: an expired proposal cannot be signed', () async {
      final p = await held();
      await quorum.sign(p.id, 'k1', signature: k1.approve(p));
      clock.now = p.expiresAt;
      expect((await quorum.proposal(p.id)).status, TomQuorumStatus.expired);
      await expectLater(
        quorum.sign(p.id, 'k2', signature: k2.approve(p)),
        _refused('quorum.proposal.expired'),
      );
      expect(runs, isEmpty);
      expect(
        await quorum.proposals(status: TomQuorumStatus.expired),
        hasLength(1),
      );
    });

    test('Q-09: the requester withdraws, nobody else does', () async {
      final p = await held();
      await expectLater(
        _as(_user('mallory'), () => quorum.withdraw(p.id)),
        _refused('quorum.withdraw.not_requester'),
      );
      final withdrawn = await _as(_user('alice'), () => quorum.withdraw(p.id));
      expect(withdrawn.status, TomQuorumStatus.withdrawn);
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k1.approve(p)),
        _refused('quorum.proposal.not_pending'),
      );
    });

    test('Q-10: rejected once the threshold can no longer be met', () async {
      quorum = build(threshold: 3);
      TomQuorum.install(quorum);
      final p = await held();
      final once = await quorum.reject(p.id, 'k1', signature: k1.rejectSig(p));
      expect(once.status, TomQuorumStatus.pending, reason: '3 of 3 still');
      await expectLater(
        quorum.reject(p.id, 'k2', signature: k2.approve(p)),
        _refused('quorum.signature.invalid'),
        reason: 'an approval signature does not reject',
      );
      final twice = await quorum.reject(p.id, 'k2', signature: k2.rejectSig(p));
      expect(twice.status, TomQuorumStatus.rejected);
      expect(runs, isEmpty);
    });
  });

  group('the approver set', () {
    test('Q-11: a change takes effect only when the current set approves it, '
        'and then counts the new approvers only', () async {
      final k4 = _Key('k4');
      final change = await _as(
        _user('alice'),
        () => quorum.proposeApprovers(
          TomQuorumApproverSet([k2.approver, k4.approver], 1),
        ),
      );
      expect(change.kind, TomQuorumProposalKind.approvers);
      await quorum.sign(change.id, 'k1', signature: k1.approve(change));
      expect(
        (await quorum.currentApprovers()).threshold,
        2,
        reason: 'unchanged',
      );
      await expectLater(
        quorum.sign(change.id, 'k4', signature: k4.approve(change)),
        _refused('quorum.signature.not_an_approver'),
        reason: 'the new set approves nothing yet',
      );
      final done = await quorum.sign(
        change.id,
        'k3',
        signature: k3.approve(change),
      );
      expect(done.status, TomQuorumStatus.executed);
      final now = await quorum.currentApprovers();
      expect(now.threshold, 1);
      expect([for (final a in now.approvers) a.id], ['k2', 'k4']);

      final p = await held();
      await expectLater(
        quorum.sign(p.id, 'k1', signature: k1.approve(p)),
        _refused('quorum.signature.not_an_approver'),
      );
      expect(
        (await quorum.sign(p.id, 'k4', signature: k4.approve(p))).status,
        TomQuorumStatus.executed,
      );
    });

    test('Q-12: an approver set that cannot be is refused', () {
      for (final build in <void Function()>[
        () => TomQuorumApproverSet([k1.approver], 0),
        () => TomQuorumApproverSet([k1.approver], 2),
        () => TomQuorumApproverSet([k1.approver, k1.approver], 1),
        () => TomQuorumApprover(id: 'x'),
        () => TomQuorumApprover(id: 'x', publicKey: Uint8List(32)),
      ]) {
        expect(build, _refused('quorum.approvers.invalid'));
      }
    });
  });

  test('Q-13: every step is audited', () async {
    final p = await held();
    await expectLater(
      quorum.sign(p.id, 'k9', signature: k1.approve(p)),
      throwsA(isA<TomQuorumException>()),
    );
    await quorum.sign(p.id, 'k1', signature: k1.approve(p));
    await quorum.sign(p.id, 'k2', signature: k2.approve(p));
    final records = [
      for (final r in audit.records)
        if (r.target == TomQuorum.auditTarget && r.targetKey == p.id) r,
    ];
    expect(
      [for (final r in records) '${r.action.name}/${r.outcome.name}'],
      [
        'create/succeeded',
        'update/denied',
        'update/succeeded',
        'update/succeeded',
        'execute/succeeded',
      ],
    );
    expect(records.first.detail, contains(p.digest));
    expect(records.first.actor.username, 'alice');
    expect(records[1].detail, contains('not an approver'));
    expect(
      records.last.actor.username,
      'alice',
      reason: 'run as the requester',
    );
  });

  group('through the endpoint pipeline', () {
    late Router router;

    setUp(() {
      TomBean.resetBeanContext();
      TomBean.withType<FixtureApiServer>(FixtureApiServer());
      TomBean.withType<TomHealthServer>(TomHealthServer());
      TomBean.withType<FixtureAccessApiService>(FixtureAccessApiService());
      registerFixtureAccessApi();
      router = TomEndpointRouting().initializeRouter();
      FixtureApiServer.ordersPlaced = 0;
      quorum = TomQuorum(
        policy: TomQuorumPolicy(
          rules: [
            TomQuorumRule(methods: {'POST'}, path: '/fixture/orders'),
          ],
          approvers: TomQuorumApproverSet([k1.approver, k2.approver], 2),
        ),
        executor: (request) async => router.call(
          request.change(
            context: {
              ...request.context,
              TomRequestLogInfo.contextName: TomRequestLogInfo(),
            },
          ),
        ),
      );
      TomQuorum.install(quorum);
    });

    tearDown(TomBean.resetBeanContext);

    Request post(
      String path, {
      String body = '{}',
      Map<String, String>? json,
    }) => Request(
      'POST',
      Uri.parse('http://localhost$path'),
      body: json == null ? body : jsonEncode(json),
      headers: {'content-type': 'application/json'},
      context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
    );

    test(
      'Q-14: the endpoint is held, and runs once after its quorum',
      () async {
        final response = await _as(
          _user('alice'),
          () => router.call(post('/fixture/orders')),
        );
        expect(response.statusCode, 202);
        expect(FixtureApiServer.ordersPlaced, 0);
        final id = jsonDecode(await response.readAsString())['proposalId'];
        final p = await quorum.proposal('$id');

        Future<Response> sign(_Key key) => router.call(
          post(
            '/quorum/proposals/$id/sign',
            json: {'approverId': key.id, 'signature': key.approve(p)},
          ),
        );
        final first = await sign(k1);
        expect(first.statusCode, 200);
        expect(FixtureApiServer.ordersPlaced, 0);
        final second = await sign(k2);
        expect(second.statusCode, 200);
        final done = jsonDecode(await second.readAsString()) as Map;
        expect(done['status'], 'executed');
        expect(done['resultStatus'], 200);
        expect(jsonDecode('${done['resultBody']}')['order'], 1);
        expect(FixtureApiServer.ordersPlaced, 1);

        final again = await sign(k1);
        expect(again.statusCode, 409);
        expect(
          jsonDecode(await again.readAsString())['error'],
          'quorum.proposal.not_pending',
        );
        expect(FixtureApiServer.ordersPlaced, 1);
      },
    );

    test('Q-15: the endpoints read, upload offline signatures, refuse and '
        'answer 404 without a quorum', () async {
      final held = await _as(
        _user('alice'),
        () => router.call(post('/fixture/orders')),
      );
      final id = jsonDecode(await held.readAsString())['proposalId'];
      final p = await quorum.proposal('$id');

      final read = await _as(
        _user('bob'),
        () => router.call(
          Request(
            'GET',
            Uri.parse('http://localhost/quorum/proposals/$id'),
            context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
          ),
        ),
      );
      expect(read.statusCode, 200);
      expect(jsonDecode(await read.readAsString())['digest'], p.digest);

      final bad = await router.call(
        post(
          '/quorum/proposals/$id/sign',
          json: {'approverId': 'k1', 'signature': k2.approve(p)},
        ),
      );
      expect(bad.statusCode, 403);
      expect(
        jsonDecode(await bad.readAsString())['error'],
        'quorum.signature.invalid',
      );
      final malformed = await router.call(
        post('/quorum/proposals/$id/sign', body: 'x'),
      );
      expect(malformed.statusCode, 400);
      expect(
        jsonDecode(await malformed.readAsString())['error'],
        'quorum.request.malformed',
      );

      final upload = await router.call(
        post(
          '/quorum/proposals/$id/signatures',
          body: jsonEncode({
            'signatures': [
              {'approverId': 'k1', 'signature': k1.approve(p)},
              {'approverId': 'k2', 'signature': k2.approve(p)},
            ],
          }),
        ),
      );
      expect(upload.statusCode, 200);
      expect(jsonDecode(await upload.readAsString())['status'], 'executed');
      expect(FixtureApiServer.ordersPlaced, 1);

      TomQuorum.reset();
      expect(
        (await router.call(post('/quorum/proposals/$id/sign'))).statusCode,
        404,
      );
    });
  });

  test('Q-17: a run without an executor, or without its requester, fails '
      'and records why', () async {
    final noExecutor = TomQuorum(
      policy: TomQuorumPolicy(
        rules: [TomQuorumRule(path: '/admin/*')],
        approvers: TomQuorumApproverSet([k1.approver], 1),
      ),
      clock: clock.call,
    );
    final held = await _as(
      _user('alice'),
      () => noExecutor.propose(
        kind: TomQuorumProposalKind.request,
        method: 'POST',
        uri: '/admin/x',
        contentType: '',
        body: const [],
      ),
    );
    final failed = await noExecutor.sign(
      held.id,
      'k1',
      signature: k1.approve(held),
    );
    expect(failed.status, TomQuorumStatus.failed);
    expect(failed.resultStatus, 500);
    expect(jsonDecode(failed.resultBody!)['error'], 'quorum.executor.missing');

    final anonymous = await quorum.propose(
      kind: TomQuorumProposalKind.request,
      method: 'POST',
      uri: '/admin/x',
      contentType: '',
      body: const [],
    );
    await quorum.sign(anonymous.id, 'k1', signature: k1.approve(anonymous));
    final unresolved = await quorum.sign(
      anonymous.id,
      'k2',
      signature: k2.approve(anonymous),
    );
    expect(unresolved.status, TomQuorumStatus.failed);
    expect(
      jsonDecode(unresolved.resultBody!)['error'],
      'quorum.requester.unresolved',
    );
    expect(runs, isEmpty);
  });

  group('configuration', () {
    test(
      'Q-16: the quorum key builds the policy; a wrong shape is refused',
      () {
        final configured = TomQuorumConfiguration.fromConfiguration(
          TomServerConfigResourceProvider.from({
            'quorum': {
              'threshold': 2,
              'approvers': [
                k1.approver.toJson(),
                k2.approver.toJson(),
                {'id': 'carol', 'username': 'carol'},
              ],
              'rules': [
                {
                  'methods': ['delete'],
                  'path': '/admin/users/<id>',
                },
                {'permission': 'admin.keys'},
              ],
              'lifetimeHours': 48,
            },
          }),
        )!;
        expect(configured.policy.approvers.threshold, 2);
        expect(configured.policy.approvers.approvers, hasLength(3));
        expect(
          configured.policy.approvers.byId('k1')!.publicKey,
          k1.approver.publicKey,
        );
        expect(configured.policy.proposalLifetime, const Duration(hours: 48));
        expect(
          configured.policy.ruleFor('DELETE', '/admin/users/<id>', const []),
          isNotNull,
        );
        expect(configured.store, isA<TomMemoryQuorumStore>());
        expect(
          TomQuorumConfiguration.fromConfiguration(
            TomServerConfigResourceProvider.from({}),
          ),
          isNull,
        );
        for (final (raw, key) in <(Object, String)>[
          ('yes', 'quorum.config.invalid'),
          ({'threshold': 1, 'approvers': []}, 'quorum.approvers.invalid'),
          (
            {
              'threshold': 1,
              'approvers': [
                {'id': 'carol', 'username': 'carol'},
              ],
              'rules': [<String, Object>{}],
            },
            'quorum.config.invalid_rule',
          ),
          (
            {
              'threshold': 1,
              'approvers': [
                {'id': 'carol', 'username': 'carol'},
              ],
              'store': 'sql',
            },
            'quorum.config.invalid',
          ),
        ]) {
          expect(
            () => TomQuorumConfiguration.fromConfiguration(
              TomServerConfigResourceProvider.from({'quorum': raw}),
            ),
            _refused(key),
            reason: '$raw',
          );
        }
      },
    );
  });
}
