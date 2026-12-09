/// `TomGitHubStorage.commit` of a single-file container: one contents-API
/// request naming the blob it replaces, with GitHub's per-path
/// compare-and-swap in place of the git data path's.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_storage/github.dart';
import 'package:tom_core_storage/tom_core_storage.dart';
import 'package:tom_github_api/testing.dart';
import 'package:tom_github_api/tom_github_api.dart';

const _slug = 'al-the-bear/vaults';
const _locator = 'github:al-the-bear/vaults/fleet.kdbx';

TomGitHubStorage _storage(FakeGitHubServer server) {
  final s = TomGitHubStorage.withClient(
    GitHubApiClient(
      token: 'test-token',
      httpClient: server.client,
      baseUrl: FakeGitHubServer.baseUrl,
      retryPolicy: const GitHubRetryPolicy(maxAttempts: 1),
      minMutativeInterval: Duration.zero,
    ),
  );
  addTearDown(s.close);
  return s;
}

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

/// The requests that wrote: every one that is not a `GET`.
List<String> _writes(FakeGitHubServer server) => [
  for (final r in server.requestLog)
    if (!r.startsWith('GET ')) r,
];

void main() {
  late FakeGitHubServer server;
  late TomGitHubStorage storage;
  late String head;

  setUp(() async {
    server = FakeGitHubServer()..repo(_slug);
    server.commitFiles(_slug, {'README.md': '# vaults\n'});
    storage = _storage(server);
    head = await storage.commit(_locator, TomChangeset.singleFile(_bytes('a')));
    server.requestLog.clear();
  });

  test('STORAGE-ONEFILE-01: replacing a single-file container is one write '
      'request, and its head is the new blob', () async {
    final next = await storage.commit(
      _locator,
      TomChangeset.singleFile(_bytes('b')),
      expectedHead: head,
      message: 'tsm: fleet.kdbx from mbp',
    );

    expect(_writes(server), ['PUT /repos/$_slug/contents/fleet.kdbx']);
    expect(server.fileAt(_slug, 'fleet.kdbx'), 'b');
    expect(server.commits.values.last.message, 'tsm: fleet.kdbx from mbp');
    expect(next, isNot(head));
    // The head answered is the one the next read sees, so a save after it is
    // not a conflict.
    expect(utf8.decode(await storage.readBytes(_locator)), 'b');
    expect(await storage.headOf(_locator), next);
  });

  test(
    'STORAGE-ONEFILE-02: the document changed in between: the save is '
    'refused as a conflict naming the new head, and nothing is written',
    () async {
      server.beforeContentWrite = () =>
          server.commitFiles(_slug, {'fleet.kdbx': 'theirs'});

      await expectLater(
        storage.commit(
          _locator,
          TomChangeset.singleFile(_bytes('mine')),
          expectedHead: head,
        ),
        throwsA(
          isA<TomCasConflictException>()
              .having((e) => e.expectedHead, 'expected', head)
              .having((e) => e.actualHead, 'actual', isNot(head)),
        ),
      );
      expect(server.fileAt(_slug, 'fleet.kdbx'), 'theirs');

      // The caller merges and retries from the head the conflict named.
      final theirHead = await storage.headOf(_locator);
      expect(utf8.decode(await storage.readBytes(_locator)), 'theirs');
      await storage.commit(
        _locator,
        TomChangeset.singleFile(_bytes('merged')),
        expectedHead: theirHead,
      );
      expect(server.fileAt(_slug, 'fleet.kdbx'), 'merged');
    },
  );

  test('STORAGE-ONEFILE-03: another document moved the branch in between: '
      'the save lands on top of it and keeps it', () async {
    server.beforeContentWrite = () =>
        server.commitFiles(_slug, {'other.kdbx': 'other'});

    await storage.commit(
      _locator,
      TomChangeset.singleFile(_bytes('b')),
      expectedHead: head,
    );

    expect(server.fileAt(_slug, 'fleet.kdbx'), 'b');
    expect(server.fileAt(_slug, 'other.kdbx'), 'other');
  });

  test('STORAGE-ONEFILE-04: a save expecting no document finds one created '
      'in between: a conflict', () async {
    const fresh = 'github:al-the-bear/vaults/new.kdbx';
    server.beforeContentWrite = () =>
        server.commitFiles(_slug, {'new.kdbx': 'theirs'});

    await expectLater(
      storage.commit(fresh, TomChangeset.singleFile(_bytes('mine'))),
      throwsA(
        isA<TomCasConflictException>()
            .having((e) => e.expectedHead, 'expected', isNull)
            .having((e) => e.actualHead, 'actual', isNotNull),
      ),
    );
    expect(server.fileAt(_slug, 'new.kdbx'), 'theirs');
  });

  test('STORAGE-ONEFILE-05: a container above the limit goes through the git '
      'data path', () async {
    final large = Uint8List(TomGitHubStorage.singleFileCommitLimit + 1);
    final before = server.contentWrites;

    await storage.commit(
      _locator,
      TomChangeset.singleFile(large),
      expectedHead: head,
    );

    expect(server.contentWrites, before);
    expect(_writes(server), contains('POST /repos/$_slug/git/blobs'));
    expect(server.bytesAt(_slug, 'fleet.kdbx'), large);
  });

  test('STORAGE-ONEFILE-06: progress names the file before the request and '
      'reports it complete after', () async {
    final events = <TomCommitProgress>[];

    await storage.commit(
      _locator,
      TomChangeset.singleFile(_bytes('bcd')),
      expectedHead: head,
      onProgress: events.add,
    );

    expect(events.first.currentPath, TomChangeset.containerPath);
    expect(events.first.currentBytes, 3);
    expect(events.first.bytesCompleted, 0);
    expect(events.last.bytesCompleted, 3);
    expect(events.last.objectsCompleted, 1);
  });

  test('STORAGE-ONEFILE-07: a save onto a branch that does not exist yet '
      'creates it through the git data path', () async {
    const onBranch = 'github:al-the-bear/vaults@device/fleet.kdbx';

    final saved = await storage.commit(
      onBranch,
      TomChangeset.singleFile(_bytes('device')),
    );

    expect(server.fileAt(_slug, 'fleet.kdbx', branch: 'device'), 'device');
    expect(server.fileAt(_slug, 'fleet.kdbx'), 'a');
    expect(await storage.headOf(onBranch), saved);
  });

  test(
    'STORAGE-ONEFILE-08: with the branch\'s listing held, the write is '
    'the only request: the new tree is computed and matches GitHub\'s',
    () async {
      final next = await storage.commit(
        _locator,
        TomChangeset.singleFile(_bytes('b')),
        expectedHead: head,
      );

      expect(server.requestLog, ['PUT /repos/$_slug/contents/fleet.kdbx']);
      // The snapshot taken up is the branch as it is: a read answers from it.
      expect(await storage.headOf(_locator), next);
      expect(utf8.decode(await storage.readBytes(_locator)), 'b');
    },
  );

  test(
    'STORAGE-ONEFILE-09: another writer changed another document in '
    'between: the computed tree does not match and the tree is read',
    () async {
      server.beforeContentWrite = () =>
          server.commitFiles(_slug, {'other.kdbx': 'other'});

      final next = await storage.commit(
        _locator,
        TomChangeset.singleFile(_bytes('b')),
        expectedHead: head,
      );

      expect(
        server.requestLog.where((r) => r.contains('/git/trees/')),
        isNotEmpty,
      );
      expect(await storage.headOf(_locator), next);
      expect(
        utf8.decode(await storage.readBytes('github:$_slug/other.kdbx')),
        'other',
      );
    },
  );
}
