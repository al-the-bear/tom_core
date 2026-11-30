import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

void main() {
  tearDown(TomAuthorization.reset);

  group('withAuthGrades', () {
    test('installs the grades for the body and restores the adapter', () {
      final before = GradesAuthorizationAdapter(const {});
      TomAuthorization.adapter = before;
      final seen = withAuthGrades(
        {
          'demo.actions.deleteAction': TomAuthState.none,
          'demo.views.*': TomAuthState.read,
          '*': TomAuthState.disabled,
        },
        () => [
          TomAuthorization.resolveAuth('demo.actions.deleteAction'),
          TomAuthorization.resolveAuth('demo.views.explorerView.newButton'),
          TomAuthorization.resolveAuth('demo.views'),
          TomAuthorization.resolveAuth('other.thing'),
        ],
      );
      expect(seen, [
        TomAuthState.none,
        TomAuthState.read,
        TomAuthState.read,
        TomAuthState.disabled,
      ]);
      expect(TomAuthorization.adapter, same(before));
    });

    test('otherwise answers a path no entry matches', () {
      final grade = withAuthGrades(
        const {},
        () => TomAuthorization.resolveAuth('x.yButton'),
        otherwise: TomAuthState.none,
      );
      expect(grade, TomAuthState.none);
    });

    test('restores after a future completes, and after a throw', () async {
      final value = await withAuthGrades(
        {'a.bButton': TomAuthState.read},
        () async {
          await Future<void>.delayed(Duration.zero);
          return TomAuthorization.resolveAuth('a.bButton');
        },
      );
      expect(value, TomAuthState.read);
      expect(TomAuthorization.adapter, isNull);

      expect(
        () => withAuthGrades(const {}, () => throw StateError('body')),
        throwsStateError,
      );
      expect(TomAuthorization.adapter, isNull);
    });
  });

  group('PackageAuth', () {
    late PackageAuth auth;
    setUp(
      () => auth = PackageAuth.load(
        'rename_demo',
        packageRoot: 'test/fixtures/rename_demo',
      ),
    );

    test('mounts the file under the package name', () {
      expect(
        auth.authorization.elementPaths,
        containsAll([
          'rename_demo.rename.renameDialog',
          'rename_demo.rename.renameButton',
        ]),
      );
      expect(auth.authorization.tagsOf('rename_demo.rename.renameButton'), {
        'edit',
      });
      expect(
        auth.authorization.resolve('rename_demo.rename.renameButton', []),
        TomAuthState.full,
      );
    });

    test('answers a principal under a policy', () {
      TomAuthorization.adapter = auth.adapterFor(
        ['viewer'],
        policy: {
          'roles': {
            'viewer': {
              'fallback': 'default',
              'tags': {'edit': 'read'},
            },
          },
        },
      );
      expect(
        TomAuthorization.resolveAuth('rename_demo.rename.renameButton'),
        TomAuthState.read,
      );
      expect(
        TomAuthorization.resolveAuth('rename_demo.rename.cancelButton'),
        TomAuthState.full,
      );
    });

    test('a missing file or a wrong top level is refused', () {
      expect(
        () => PackageAuth.load(
          'plain_demo',
          packageRoot: 'test/fixtures/plain_demo',
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        () => PackageAuth.load(
          'other_name',
          packageRoot: 'test/fixtures/rename_demo',
        ),
        throwsA(isA<FileSystemException>()),
      );
    });
  });
}
