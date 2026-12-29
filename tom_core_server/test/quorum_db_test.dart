/// The shared quorum store against the database the DB suites run against: a
/// request held on one node is signed and run on another, exactly once, as
/// the requester resolved there; a lapsed proposal expires; an approver change
/// recorded by one node is the set every node judges by.
///
/// The whole file is `@Tags(['db'])` and skips itself when no database is
/// reachable; `testkit :test --profile db` starts one.
@Tags(['db'])
library;

import 'dart:async';
import 'dart:convert';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.reflection.dart';
import 'fixtures/test_database.dart';

TomPrincipal _user(String name) => TomPrincipal(
  user: TomUser(id: name, username: name),
  authenticated: true,
);

void main() async {
  final reachable = await TestDatabase.isReachable();
  final String? skipReason = reachable
      ? null
      : 'No ${TestDatabase.engine} server reachable on '
            '${TestDatabase.host}:${TestDatabase.port} — start one with '
            'testkit :test --profile db or --profile db-postgres';

  late TomDataSource datasource;

  setUpAll(() async {
    if (!reachable) return;
    initializeReflection();
    datasource = (await TestDatabase.register()).datasource;
    await datasource.executeCommand(
      'DROP TABLE IF EXISTS $defaultQuorumProposalTable',
    );
  });

  tearDownAll(() async {
    if (!reachable) return;
    TomBean.resetBeanContext();
    await TestDatabase.reset();
  });

  group('TomSqlQuorumStore', () {
    final seeds = [
      for (var i = 0; i < 3; i++) TomEd25519Signature.generateSeed(),
    ];
    TomQuorumApprover approver(int i) => TomQuorumApprover(
      id: 'k$i',
      publicKey: TomEd25519Signature.publicKeyOf(seeds[i]),
      algorithm: TomSignatures.ed25519,
    );
    String approve(int i, TomQuorumProposal p) =>
        base64.encode(TomEd25519Signature.sign(seeds[i], p.approvalMessage));

    late List<({String? user, String path})> runs;
    late DateTime now;

    TomQuorum node() => TomQuorum(
      policy: TomQuorumPolicy(
        rules: [TomQuorumRule(path: '/admin/*')],
        approvers: TomQuorumApproverSet([approver(0), approver(1)], 2),
        proposalLifetime: const Duration(hours: 1),
        resolveRequester: (username, tenant) async => _user(username),
      ),
      store: TomSqlQuorumStore(datasource),
      clock: () => now,
      executor: (request) async {
        runs.add((
          user: getFromCurrentZone<TomPrincipal>()?.username,
          path: request.requestedUri.path,
        ));
        return Response.ok('done');
      },
    );

    Future<TomQuorumProposal> hold(TomQuorum quorum) async {
      final response = await runZoned(
        () => quorum.holdIfRequired(
          Request(
            'POST',
            Uri.parse('http://localhost/admin/rotate'),
            body: '{"z":1,"a":2}',
            headers: {'content-type': 'application/json'},
          ),
          route: '/admin/rotate',
        ),
        zoneValues: {TomPrincipal: _user('alice')},
      );
      final id = jsonDecode(await response!.readAsString())['proposalId'];
      return quorum.proposal('$id');
    }

    setUp(() async {
      runs = [];
      now = DateTime.utc(2030, 6, 1, 12);
      await TomSqlQuorumStore(datasource).deleteAll();
    });

    test('QD-1: held on one node, signed on two, run once as the requester '
        'resolved there', () async {
      final nodeA = node();
      final nodeB = node();
      final p = await hold(nodeA);
      final read = await nodeB.proposal(p.id);
      expect(read.digest, p.digest);
      expect(utf8.decode(read.body), '{"a":2,"z":1}');
      expect(read.requesterPrincipal, isNull, reason: 'not stored');
      expect(
        await nodeB.proposals(status: TomQuorumStatus.pending),
        hasLength(1),
      );

      await nodeA.sign(p.id, 'k0', signature: approve(0, p));
      expect(runs, isEmpty);
      final results = await Future.wait([
        nodeB
            .sign(p.id, 'k1', signature: approve(1, p))
            .then<Object>((v) => v, onError: (Object e) => e),
        nodeA
            .sign(p.id, 'k1', signature: approve(1, p))
            .then<Object>((v) => v, onError: (Object e) => e),
      ]);
      expect(runs, [(user: 'alice', path: '/admin/rotate')]);
      expect(results.whereType<TomQuorumProposal>(), hasLength(1));
      expect(results.whereType<TomQuorumException>(), hasLength(1));
      final done = await nodeA.proposal(p.id);
      expect(done.status, TomQuorumStatus.executed);
      expect(done.resultBody, 'done');
    }, skip: skipReason);

    test('QD-2: a lapsed proposal expires on every node', () async {
      final nodeA = node();
      final p = await hold(nodeA);
      now = p.expiresAt;
      final nodeB = node();
      expect((await nodeB.proposal(p.id)).status, TomQuorumStatus.expired);
      await expectLater(
        nodeA.sign(p.id, 'k0', signature: approve(0, p)),
        throwsA(
          isA<TomQuorumException>().having(
            (e) => e.key,
            'key',
            'quorum.proposal.expired',
          ),
        ),
      );
    }, skip: skipReason);

    test(
      'QD-3: an approved approver change is the set every node judges by',
      () async {
        final nodeA = node();
        final nodeB = node();
        final change = await runZoned(
          () => nodeA.proposeApprovers(TomQuorumApproverSet([approver(2)], 1)),
          zoneValues: {TomPrincipal: _user('alice')},
        );
        await nodeA.sign(change.id, 'k0', signature: approve(0, change));
        await nodeB.sign(change.id, 'k1', signature: approve(1, change));
        final set = await nodeA.currentApprovers();
        expect([for (final a in set.approvers) a.id], ['k2']);
        expect(set.threshold, 1);
        expect((await nodeB.proposals()).map((p) => p.id), [
          change.id,
        ], reason: 'the approver-set row is no proposal');
        final p = await hold(nodeB);
        expect(
          (await nodeA.sign(p.id, 'k2', signature: approve(2, p))).status,
          TomQuorumStatus.executed,
        );
      },
      skip: skipReason,
    );
  });
}
