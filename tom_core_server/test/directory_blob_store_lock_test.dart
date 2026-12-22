/// The directory store's per-key lock: a lock another writer releases between
/// a failed create and the check for it is taken again (the race BSC-04 lost
/// under load), and a directory that cannot take a lock file at all fails the
/// write at once rather than waiting out the lock timeout.
@TestOn('mac-os || linux')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('tom_dir_lock_'));
  tearDown(() {
    Process.runSync('chmod', ['-R', 'u+w', root.path]);
    root.deleteSync(recursive: true);
  });

  test('DL-1: many writers racing on one key — exactly one wins, every other '
      'is told the precondition failed', () async {
    final store = TomDirectoryBlobStore(root);
    final outcomes = await Future.wait([
      for (var i = 0; i < 24; i++)
        store
            .putIfAbsent('shared/doc.json', [i])
            .then<String>((_) => 'won')
            .catchError((Object e) => e is TomStorageException ? e.key : '$e'),
    ]);
    expect(outcomes.where((o) => o == 'won'), hasLength(1));
    expect(outcomes.where((o) => o != 'won').toSet(), {
      TomBlobStore.preconditionFailedKey,
    });
  });

  test('DL-2: a directory that takes no lock file fails at once', () async {
    final store = TomDirectoryBlobStore(
      root,
      lockTimeout: const Duration(seconds: 30),
    );
    await store.putIfAbsent('locked/a.json', [1]);
    Process.runSync('chmod', ['a-w', '${root.path}/locked']);
    final watch = Stopwatch()..start();
    await expectLater(
      store.putIfAbsent('locked/b.json', [2]),
      throwsA(
        isA<TomStorageException>().having(
          (e) => e.key,
          'key',
          isNot(TomBlobStore.preconditionFailedKey),
        ),
      ),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
