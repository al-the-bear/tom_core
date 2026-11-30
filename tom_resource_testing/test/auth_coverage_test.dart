import 'package:test/test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

const _msg = TextIdCarrier.call(r'\bMsg', includesKey: true);

AuthCoverageReport _broken() => checkAuthCoverage(
  'broken_auth_demo',
  packageRoot: 'test/fixtures/broken_auth_demo',
  carriers: const [_msg],
);

void main() {
  test('the worked example of the guideline is clean', () {
    final report = checkAuthCoverage(
      'rename_demo',
      packageRoot: 'test/fixtures/rename_demo',
    );
    expect(report.findings, isEmpty, reason: '$report');
    expect(
      () => expectAuthCoverage(
        'rename_demo',
        packageRoot: 'test/fixtures/rename_demo',
      ),
      returnsNormally,
    );
  });

  test('a package naming only texts needs no file', () {
    final report = checkAuthCoverage(
      'plain_demo',
      packageRoot: 'test/fixtures/plain_demo',
    );
    expect(report.isClean, isTrue, reason: '$report');
  });

  test('a package naming interactive elements needs the file', () {
    final report = checkAuthCoverage(
      'no_auth_demo',
      packageRoot: 'test/fixtures/no_auth_demo',
    );
    expect(report.ofKind(AuthCoverageKind.shape), hasLength(1));
    expect(report.findings, hasLength(1));
    expect(report.findings.single.file, 'lib/resources/no_auth_demo_auth.json');
  });

  group('a package breaking every rule', () {
    late AuthCoverageReport report;
    setUpAll(() => report = _broken());

    List<String?> idsOf(AuthCoverageKind kind) => [
      for (final f in report.ofKind(kind)) f.id,
    ];

    test('an interactive element the code names is declared', () {
      expect(
        idsOf(AuthCoverageKind.undeclared),
        unorderedEquals([
          'panel.saveButton',
          'actions.stopAction',
          'broken_auth_demo.panel.okButton',
        ]),
      );
      final save = report
          .ofKind(AuthCoverageKind.undeclared)
          .firstWhere((f) => f.id == 'panel.saveButton');
      expect(save.file, 'lib/broken_auth.dart');
      expect(save.line, 9);
    });

    test('a text needs no declaration, a comment is no use', () {
      final ids = [for (final f in report.findings) f.id];
      expect(ids, isNot(contains('panel.titleText')));
      expect(ids, isNot(contains('panel.commentedButton')));
    });

    test('a carrier with a key names the element without it', () {
      expect(
        idsOf(AuthCoverageKind.undeclared),
        isNot(contains('actions.runAction')),
      );
      expect(
        idsOf(AuthCoverageKind.unusedDeclaration),
        isNot(contains('actions.runAction')),
      );
    });

    test('a declared element no code names', () {
      expect(idsOf(AuthCoverageKind.unusedDeclaration), ['panel.oldButton']);
    });

    test('a leaf without a type suffix', () {
      expect(idsOf(AuthCoverageKind.noSuffix), ['panel.stuff']);
    });

    test('an unknown grade and an unknown tag', () {
      expect(idsOf(AuthCoverageKind.unknownGrade), ['panel.openButton']);
      expect(idsOf(AuthCoverageKind.unknownTag), ['panel.deleteButton']);
    });

    test('a node that is no object, tags that are no list, a dotted name', () {
      expect(
        idsOf(AuthCoverageKind.shape),
        unorderedEquals([
          'panel.copyButton',
          'panel.helpButton',
          'panel.a.bButton',
        ]),
      );
    });

    test('an interpolated id and an id naming the package', () {
      expect(idsOf(AuthCoverageKind.nonLiteralId), [r'panel.${}Button']);
      expect(idsOf(AuthCoverageKind.packageName), [
        'broken_auth_demo.panel.okButton',
      ]);
    });

    test('nothing else is reported', () {
      expect(report.findings, hasLength(12), reason: '$report');
    });

    test('expectAuthCoverage throws with every finding', () {
      expect(
        () => expectAuthCoverage(
          'broken_auth_demo',
          packageRoot: 'test/fixtures/broken_auth_demo',
          carriers: const [_msg],
        ),
        throwsA(
          isA<AuthCoverageFailure>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('panel.saveButton'), contains('12 finding(s)')),
          ),
        ),
      );
    });
  });

  test('the element names agree with the kernel', () {
    // TomUiElementNames (tom_core_kernel) decides what an element is at run
    // time; the kinds table decides it for the checks. They must agree.
    final kindSuffixes = {
      for (final kind in TextElementKinds.standard.kinds) ...kind.suffixes,
    };
    expect(kindSuffixes, unorderedEquals(TomUiElementNames.suffixes));
  });

  test('usedIds: ids the code builds from data count as uses', () {
    // A view's and an editor's element ids, as a package's test lists them.
    final report = checkAuthCoverage(
      'rename_demo',
      packageRoot: 'test/fixtures/rename_demo',
      usedIds: const ['views.outlineView', 'rename.renameDialog', 'x.infoText'],
    );
    expect(
      [for (final f in report.ofKind(AuthCoverageKind.undeclared)) f.id],
      ['views.outlineView'],
      reason: 'interactive and not declared; a text needs no declaration',
    );
    expect(report.findings.single.file, '(data)');
    expect(report.findings.single.line, isNull);

    // And a declaration only data names is not unused.
    final broken = checkAuthCoverage(
      'broken_auth_demo',
      packageRoot: 'test/fixtures/broken_auth_demo',
      carriers: const [_msg],
      usedIds: const ['panel.oldButton'],
    );
    expect(broken.ofKind(AuthCoverageKind.unusedDeclaration), isEmpty);
  });
}
