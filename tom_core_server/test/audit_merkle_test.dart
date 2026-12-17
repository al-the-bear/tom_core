/// Key-signed audit anchors and the Merkle log backing the audit trail:
/// Ed25519 anchors signed and verified beside RSA, a Merkle log in memory and
/// in a file answering proofs a client verifies, signed tree heads, the audit
/// sink appending each entry as a leaf, the `/audit/log` endpoints, and a
/// client's book catching a rewritten log. ML-DSA-65 and the composite are
/// signed and verified in tom_core_pqc's suite, which installs them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/reflection_fixture.dart';
import 'fixtures/reflection_fixture.reflection.dart';

TomAuditRecord _record(String id, {String target = 'Order'}) => TomAuditRecord(
  id: id,
  timestamp: DateTime.utc(2030, 1, 1),
  actor: TomAuditActor(username: 'ada', userId: 'ada'),
  action: TomAuditAction.update,
  target: target,
  outcome: TomAuditOutcome.succeeded,
);

TomPrincipal _principal({List<String> roles = const []}) => TomPrincipal(
  user: TomUser(id: 'ada', username: 'ada'),
  authenticated: true,
  aci: TomAccessControlInformation(roles: roles),
);

List<Uint8List> _decodeAll(Object? list) => [
  for (final h in list! as List) base64.decode(h as String),
];

void main() {
  setUpAll(initializeReflection);

  final ed = TomEd25519Signer.generate();
  final signer = TomKeyAuditAnchorSigner(ed, keyId: 'ed-1');
  final verifier = TomKeyAuditAnchorVerifier({'ed-1': signer.publicKey});

  group('key-signed anchors', () {
    test('AM-01: an Ed25519 anchor signs and verifies; altered, '
        're-attributed or unknown it does not', () async {
      final sink = TomMemoryAuditSink();
      await sink.write(_record('r1'));
      final anchor = await TomAuditAnchor.of(
        sink,
        writer: 'node-a',
      ).signedWith(signer);
      expect(anchor.keyId, 'ed-1');
      expect(await verifier.verify(anchor), isTrue);
      final result = await verifyAgainstAnchor(
        sink.entries,
        anchor,
        writer: 'node-a',
        verifier: verifier,
      );
      expect(result.status, TomAuditAnchorStatus.matched);

      TomAuditAnchor variant({int? count, String? keyId, String? signature}) =>
          TomAuditAnchor(
            writer: anchor.writer,
            entryCount: count ?? anchor.entryCount,
            headHash: anchor.headHash,
            createdAt: anchor.createdAt,
            keyId: keyId ?? anchor.keyId,
            signature: signature ?? anchor.signature,
          );
      expect(await verifier.verify(variant(count: 2)), isFalse);
      expect(await verifier.verify(variant(keyId: 'ed-2')), isFalse);
      expect(await verifier.verify(variant(signature: '%%%')), isFalse);
      expect(
        await TomKeyAuditAnchorVerifier({
          'ed-1': TomAuditAnchorKey(
            algorithm: TomSignatures.ed25519,
            publicKey: TomEd25519Signer.generate().publicKey,
          ),
        }).verify(anchor),
        isFalse,
      );
      expect(
        await TomKeyAuditAnchorVerifier({
          'ed-1': TomAuditAnchorKey(
            algorithm: 'unregistered',
            publicKey: ed.publicKey,
          ),
        }).verify(anchor),
        isFalse,
      );
    });

    test('AM-02: the publisher signs with a key signer', () async {
      final sink = TomMemoryAuditSink();
      await sink.write(_record('r1'));
      final store = TomMemoryAuditAnchorStore();
      final publisher = TomAuditAnchorPublisher(
        sink: sink,
        writer: 'node-a',
        store: store,
        signer: signer,
      );
      final published = await publisher.publishNow();
      await publisher.close();
      expect(published.isSigned, isTrue);
      expect(await verifier.verify(published), isTrue);
    });
  });

  group('TomMerkleLog', () {
    test('AM-03: appends, heads and proofs a client verifies', () async {
      final log = TomMerkleLog(logId: 'audit');
      for (var i = 0; i < 37; i++) {
        final leaf = await log.append(utf8.encode('leaf $i'), key: 'k$i');
        expect(leaf.index, i);
      }
      final head = await log.head();
      expect(head.treeSize, 37);
      final reference = TomMerkleTree([
        for (var i = 0; i < 37; i++)
          TomMerkleTree.leafHash(utf8.encode('leaf $i')),
      ]);
      expect(head.rootHash, reference.rootHash());
      for (final i in [0, 1, 18, 36]) {
        expect(
          TomMerkleTree.verifyInclusion(
            leafHash: TomMerkleTree.leafHash(utf8.encode('leaf $i')),
            index: i,
            treeSize: 37,
            proof: await log.inclusionProof(i),
            rootHash: head.rootHash,
          ),
          isTrue,
        );
      }
      final at20 = await log.head(treeSize: 20);
      expect(
        TomMerkleTree.verifyConsistency(
          first: 20,
          second: 37,
          firstRoot: at20.rootHash,
          secondRoot: head.rootHash,
          proof: await log.consistencyProof(20),
        ),
        isTrue,
      );
      expect((await log.leafByKey('k18'))!.index, 18);
      expect(await log.leafByKey('nope'), isNull);
      await expectLater(
        log.inclusionProof(37),
        throwsA(
          isA<TomAuditException>().having(
            (e) => e.key,
            'key',
            'audit.merkle.index_out_of_range',
          ),
        ),
      );
      await expectLater(
        log.consistencyProof(5, second: 40),
        throwsA(
          isA<TomAuditException>().having(
            (e) => e.key,
            'key',
            'audit.merkle.size_out_of_range',
          ),
        ),
      );
    });

    test('AM-04: signed tree heads with a key signer and with RSA', () async {
      final log = TomMerkleLog(logId: 'audit');
      await log.append([1, 2, 3]);
      final sth = await log.signedHead(signer);
      expect(await TomMerkleLog.verifyTreeHead(sth, verifier), isTrue);
      expect(
        await sth.verifyWith(TomSignatures.ed25519, ed.publicKey),
        isTrue,
        reason: 'a client checks it with tom_crypto alone',
      );

      final pair = await RsaKeyHelper.computeRSAKeyPair(
        RsaKeyHelper.getSecureRandom(),
      );
      final rsa = TomRsaAuditAnchorSigner(
        privateKey: pair.privateKey as RSAPrivateKey,
        keyId: 'rsa-1',
      );
      final rsaSth = await log.signedHead(rsa);
      expect(
        await TomMerkleLog.verifyTreeHead(
          rsaSth,
          TomRsaAuditAnchorVerifier({'rsa-1': pair.publicKey as RSAPublicKey}),
        ),
        isTrue,
      );
      expect(await TomMerkleLog.verifyTreeHead(rsaSth, verifier), isFalse);
    });

    test('AM-05: two logs over one store see each other\'s leaves', () async {
      final store = TomMemoryMerkleLogStore();
      final a = TomMerkleLog(logId: 'audit', store: store);
      final b = TomMerkleLog(logId: 'audit', store: store);
      await a.append([1]);
      final leaf = await b.append([2]);
      expect(leaf.index, 1, reason: 'b read a\'s leaf before appending');
      expect(await a.size(), 2);
      expect((await a.head()).rootHash, (await b.head()).rootHash);
    });
  });

  group('the file store', () {
    late Directory dir;

    setUp(() => dir = Directory.systemTemp.createTempSync('tom_merkle_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('AM-06: leaves survive a reopen; a torn last line is dropped, a '
        'corrupt one refused', () async {
      final file = File('${dir.path}/audit.merkle');
      final log = TomMerkleLog(
        logId: 'audit',
        store: TomFileMerkleLogStore(file),
      );
      for (var i = 0; i < 10; i++) {
        await log.append([i], key: 'k$i');
      }
      final root = (await log.head()).rootHash;

      await file.writeAsString('{"i":10,"d":"AA', mode: FileMode.append);
      final reopened = TomMerkleLog(
        logId: 'audit',
        store: TomFileMerkleLogStore(file),
      );
      expect(await reopened.size(), 10);
      expect((await reopened.head()).rootHash, root);
      expect((await reopened.leafByKey('k7'))!.data, [7]);
      expect((await reopened.append([10])).index, 10);

      await file.writeAsString('{"i":3,"d":"AA=="}\n', mode: FileMode.append);
      await expectLater(
        TomMerkleLog(logId: 'audit', store: TomFileMerkleLogStore(file)).size(),
        throwsA(
          isA<TomAuditException>().having(
            (e) => e.key,
            'key',
            'audit.merkle.file_corrupt',
          ),
        ),
      );
    });
  });

  group('the audit trail backed by the log', () {
    late TomMemoryAuditSink inner;
    late TomMerkleLog log;
    late TomMerkleAuditSink sink;

    setUp(() {
      inner = TomMemoryAuditSink();
      log = TomMerkleLog(logId: 'audit');
      sink = TomMerkleAuditSink(inner, log, signer: signer);
      TomAuditTrail.install(sink);
    });

    tearDown(TomAuditTrail.uninstall);

    test(
      'AM-07: each entry is a leaf, in order, findable by its record',
      () async {
        await Future.wait([
          for (var i = 0; i < 25; i++) TomAuditTrail.record(_record('r$i')),
        ]);
        expect(inner.entries, hasLength(25));
        expect(await log.size(), 25);
        for (final entry in inner.entries) {
          final leaf = (await log.leafByKey(entry.record.id))!;
          expect(leaf.index, entry.index);
          expect(leaf.data, TomMerkleAuditSink.leafDataOf(entry));
        }
        expect(sink.headHash, inner.headHash);
        expect(sink.entryCount, 25);
      },
    );

    group('the endpoints', () {
      late Router router;

      setUp(() {
        TomBean.resetBeanContext();
        TomBean.withType<FixtureApiServer>(FixtureApiServer());
        TomBean.withType<TomHealthServer>(TomHealthServer());
        TomBean.withType<FixtureAccessApiService>(FixtureAccessApiService());
        registerFixtureAccessApi();
        router = TomEndpointRouting().initializeRouter();
      });

      tearDown(TomBean.resetBeanContext);

      Future<Map<String, Object?>> get(
        String path, {
        List<String> roles = const [tomAuditorRole],
        int status = 200,
      }) async {
        final response = await runZoned(
          () => router.call(
            Request(
              'GET',
              Uri.parse('http://localhost$path'),
              context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
            ),
          ),
          zoneValues: {TomPrincipal: _principal(roles: roles)},
        );
        expect(response.statusCode, status, reason: path);
        return status == 200
            ? jsonDecode(await response.readAsString()) as Map<String, Object?>
            : const {};
      }

      Future<(int, Object?)> getError(String path) async {
        final response = await runZoned(
          () => router.call(
            Request(
              'GET',
              Uri.parse('http://localhost$path'),
              context: {TomRequestLogInfo.contextName: TomRequestLogInfo()},
            ),
          ),
          zoneValues: {
            TomPrincipal: _principal(roles: const [tomAuditorRole]),
          },
        );
        final body = jsonDecode(await response.readAsString()) as Map;
        return (response.statusCode, body['error']);
      }

      test('AM-08: a client proves a record in the log and the log only '
          'growing, through the endpoints', () async {
        for (var i = 0; i < 10; i++) {
          await TomAuditTrail.record(_record('r$i'));
        }
        final book = TomTreeHeadBook();
        Future<bool> verifySignature(TomSignedTreeHead s) =>
            s.verifyWith(TomSignatures.ed25519, ed.publicKey);
        Future<List<List<int>>> consistency(int a, int b) async => _decodeAll(
          (await get('/audit/log/consistency?first=$a&second=$b'))['proof'],
        );

        final first = TomSignedTreeHead.fromJson(await get('/audit/log/head'));
        expect(first.head.treeSize, 10);
        expect(
          await book.take(
            first,
            verifySignature: verifySignature,
            consistencyProof: consistency,
          ),
          TomTreeHeadCheck.first,
        );

        final proved = await get('/audit/log/records/r4?treeSize=10');
        final leaf = base64.decode(proved['leaf']! as String);
        final entry = jsonDecode(utf8.decode(leaf)) as Map<String, Object?>;
        expect((entry['record']! as Map)['id'], 'r4');
        expect(
          book.includes(
            'audit',
            leafHash: TomMerkleTree.leafHash(leaf),
            index: proved['leafIndex']! as int,
            proof: _decodeAll(proved['proof']),
          ),
          isTrue,
        );
        final byIndex = await get('/audit/log/entries/4?treeSize=10');
        expect(byIndex['leaf'], proved['leaf']);

        for (var i = 10; i < 16; i++) {
          await TomAuditTrail.record(_record('r$i'));
        }
        final second = TomSignedTreeHead.fromJson(await get('/audit/log/head'));
        expect(
          await book.take(
            second,
            verifySignature: verifySignature,
            consistencyProof: consistency,
          ),
          TomTreeHeadCheck.extended,
        );
        expect(book.headOf('audit')!.head.treeSize, 16);
      });

      test('AM-09: refusals: not an auditor, unknown, malformed, beyond the '
          'log, not installed', () async {
        await TomAuditTrail.record(_record('r0'));
        await get('/audit/log/records/r0', roles: const [], status: 404);
        await get('/audit/log/head', roles: const []);
        expect(await getError('/audit/log/entries/x'), (
          400,
          'audit.merkle.malformed_request',
        ));
        expect(await getError('/audit/log/records/nope'), (
          404,
          'audit.merkle.unknown_leaf',
        ));
        await get('/audit/log/entries/0?treeSize=9', status: 400);
        await get('/audit/log/consistency?first=4', status: 400);
        TomAuditTrail.install(inner);
        expect(await getError('/audit/log/head'), (
          404,
          'audit.merkle.not_installed',
        ));
      });

      test(
        'AM-10: a rewritten log is caught by a client that verified it',
        () async {
          for (var i = 0; i < 8; i++) {
            await TomAuditTrail.record(_record('r$i'));
          }
          final book = TomTreeHeadBook();
          Future<bool> verifySignature(TomSignedTreeHead s) =>
              s.verifyWith(TomSignatures.ed25519, ed.publicKey);
          await book.take(
            TomSignedTreeHead.fromJson(await get('/audit/log/head')),
            verifySignature: verifySignature,
            consistencyProof: (a, b) async => const [],
          );

          // The operator rebuilds the log with entry 3 changed, then grows it.
          final forged = TomMerkleLog(logId: 'audit');
          for (var i = 0; i < 12; i++) {
            final original = await log.leaf(i);
            await forged.append(
              i == 3 ? utf8.encode('{"forged":true}') : original?.data ?? [i],
            );
          }
          TomAuditTrail.install(
            TomMerkleAuditSink(inner, forged, signer: signer),
          );
          await expectLater(
            book.take(
              TomSignedTreeHead.fromJson(await get('/audit/log/head')),
              verifySignature: verifySignature,
              consistencyProof: (a, b) async => _decodeAll(
                (await get(
                  '/audit/log/consistency?first=$a&second=$b',
                ))['proof'],
              ),
            ),
            throwsA(
              isA<TomSplitViewException>().having(
                (e) => e.reason,
                'reason',
                TomSplitViewReason.inconsistent,
              ),
            ),
          );
        },
      );
    });
  });
}
