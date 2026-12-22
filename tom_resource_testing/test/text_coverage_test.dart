import 'package:test/test.dart';
import 'package:tom_resource_testing/tom_resource_testing.dart';

const _msg = TextIdCarrier.call(
  r'\bMsg',
  includesKey: true,
  paramsArgument: 'params',
);

TextCoverageReport _broken() => checkTextCoverage(
  'broken_demo',
  packageRoot: 'test/fixtures/broken_demo',
  carriers: const [_msg],
  allowedLiterals: const [
    AllowedLiteral(
      file: 'lib/broken.dart',
      text: 'Allowed words',
      reason: 'a fixture of an allowed literal',
    ),
    AllowedLiteral(
      file: 'lib/broken.dart',
      text: 'Gone text',
      reason: 'a fixture of an allowance nothing matches',
    ),
  ],
);

void main() {
  test('the worked example of the guideline is clean', () {
    final report = checkTextCoverage(
      'rename_demo',
      packageRoot: 'test/fixtures/rename_demo',
    );
    expect(report.findings, isEmpty, reason: '$report');
    expect(
      () => expectTextCoverage(
        'rename_demo',
        packageRoot: 'test/fixtures/rename_demo',
      ),
      returnsNormally,
    );
  });

  test('a user-visible literal with letters beyond ASCII is reported: single '
      'words with accents and umlauts, and a sentence', () {
    final report = checkTextCoverage(
      'unicode_demo',
      packageRoot: 'test/fixtures/unicode_demo',
    );
    expect(
      [
        for (final f in report.ofKind(TextCoverageKind.literal))
          f.message.split('"')[1],
      ],
      ['Deutsch', 'Français', 'Español', 'Türkçe', 'Größe', 'Größe ändern'],
      reason: 'lower case, an id and a key are not reported',
    );
  });

  test('key directives are left out, as the built tree leaves them out', () {
    final report = checkTextCoverage(
      'directive_demo',
      packageRoot: 'test/fixtures/directive_demo',
    );
    expect(report.findings, isEmpty, reason: '$report');
  });

  test('an element another used text imports is used; one only an unused '
      'text imports is not', () {
    final report = checkTextCoverage(
      'import_demo',
      packageRoot: 'test/fixtures/import_demo',
      carriers: const [_msg],
    );
    expect(
      [
        for (final finding in report.findings)
          '${finding.kind.name} ${finding.id}',
      ],
      [
        'unusedEntry results.orphanPartText',
        'unusedEntry results.orphanMessage',
      ],
      reason: '$report',
    );
  });

  test('a raw text (@raw:) holds no markers: no placeholder findings, and '
      'the element it names is not used; @@raw: is a normal text', () {
    final report = checkTextCoverage(
      'raw_demo',
      packageRoot: 'test/fixtures/raw_demo',
      carriers: const [_msg],
    );
    expect(
      [
        for (final finding in report.findings)
          '${finding.kind.name} ${finding.id}',
      ],
      ['placeholders help.escapedText', 'unusedEntry help.otherText'],
      reason: '$report',
    );
  });

  test('a text\'s loop variables are no parameters, a count call passes '
      '`count` itself, and a wrapper that reads no text needs no entry', () {
    final report = checkTextCoverage(
      'params_demo',
      packageRoot: 'test/fixtures/params_demo',
      carriers: const [
        TextIdCarrier.call(
          r'\bMsg',
          includesKey: true,
          paramsArgument: 'params',
        ),
        TextIdCarrier.call(
          r'\bCount',
          paramsArgument: 'params',
          implicitParams: {'count'},
        ),
      ],
    );
    expect(report.findings, isEmpty, reason: '$report');
  });

  test('without its implicit parameter a count call misses `count`', () {
    final report = checkTextCoverage(
      'params_demo',
      packageRoot: 'test/fixtures/params_demo',
      carriers: const [
        TextIdCarrier.call(
          r'\bMsg',
          includesKey: true,
          paramsArgument: 'params',
        ),
        TextIdCarrier.call(r'\bCount', paramsArgument: 'params'),
      ],
    );
    expect(
      [
        for (final finding in report.findings)
          '${finding.kind.name} ${finding.id}',
      ],
      ['placeholders people.countMessage'],
      reason: '$report',
    );
  });

  group('a package breaking every rule', () {
    late TextCoverageReport report;
    setUpAll(() => report = _broken());

    List<String> idsOf(TextCoverageKind kind) => [
      for (final f in report.ofKind(kind))
        '${f.id}${f.key == null ? '' : '/${f.key}'}',
    ];

    test('(1) an id the code uses that the file lacks', () {
      expect(idsOf(TextCoverageKind.missingId), [
        'files.missingText',
        'broken_demo.files.openButton',
      ]);
      final finding = report.ofKind(TextCoverageKind.missingId).first;
      expect(finding.file, 'lib/broken.dart');
      expect(finding.line, 13);
      expect(idsOf(TextCoverageKind.missingKey), ['save.failedMessage/title']);
    });

    test('(2) an element no code uses', () {
      expect(idsOf(TextCoverageKind.unusedEntry), ['files.orphanButton']);
      expect(
        report.ofKind(TextCoverageKind.unusedEntry).single.file,
        'lib/resources/broken_demo_en.json',
      );
    });

    test('(3) suffixes, allowed and required keys', () {
      expect(idsOf(TextCoverageKind.noSuffix), ['files.caption']);
      expect(idsOf(TextCoverageKind.disallowedKey), [
        'files.nameField/color',
        'files.dottedButton/x.y',
      ]);
      expect(idsOf(TextCoverageKind.missingRequiredKey), [
        'files.titleText/label',
        'files.nullButton/label',
        'files.listButton/label',
      ]);
    });

    test('(4) parameters against placeholders', () {
      final finding = report.ofKind(TextCoverageKind.placeholders).single;
      expect(finding.id, 'save.failedMessage');
      expect(finding.key, 'text');
      expect(finding.message, contains('{reason}'));
    });

    test('(5) user-visible literals, with the allow-list', () {
      expect(
        [
          for (final f in report.ofKind(TextCoverageKind.literal))
            f.message.split('"')[1],
        ],
        ['Hello world', 'Yes'],
        reason:
            'debugPrint and StateError texts, ids, keys, comments and the '
            'allowed literal are not reported',
      );
      expect(
        report.ofKind(TextCoverageKind.unusedAllowance).single.message,
        contains('Gone text'),
      );
    });

    test('(6) another language differs', () {
      final findings = report.ofKind(TextCoverageKind.language);
      expect(
        [
          for (final f in findings)
            if (f.file == 'lib/resources/broken_demo_de.json') f.id,
        ],
        ['save.failedMessage.text', 'files.extraButton.label'],
        reason: 'the extra plural form "few" is allowed',
      );
    });

    test('the shape of the file', () {
      expect(
        [
          for (final f in report.ofKind(TextCoverageKind.shape))
            if (f.file.endsWith('_en.json')) f.id,
        ],
        [
          'files.dottedButton.x.y',
          'files.nullButton.label',
          'files.listButton.label',
        ],
      );
    });

    test('ids that cannot be checked or name the package', () {
      expect(
        report.ofKind(TextCoverageKind.nonLiteralId).single.id,
        r'files.${}',
      );
      expect(idsOf(TextCoverageKind.packageName), [
        'broken_demo.files.openButton',
      ]);
    });

    test('expectTextCoverage fails naming id, key and file', () {
      expect(
        () => expectTextCoverage(
          'broken_demo',
          packageRoot: 'test/fixtures/broken_demo',
          carriers: const [_msg],
        ),
        throwsA(
          isA<TextCoverageFailure>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('lib/broken.dart:13 files.missingText'),
              contains('files.nameField / color'),
              contains('lib/resources/broken_demo_en.json'),
            ),
          ),
        ),
      );
    });

    test('literals can be left unchecked for a package not migrated yet', () {
      final unchecked = checkTextCoverage(
        'broken_demo',
        packageRoot: 'test/fixtures/broken_demo',
        carriers: const [_msg],
        checkLiterals: false,
      );
      expect(unchecked.ofKind(TextCoverageKind.literal), isEmpty);
      expect(unchecked.ofKind(TextCoverageKind.unusedAllowance), isEmpty);
    });
  });

  // Form fields take their id positionally under the form's `formId`; the
  // check finds them by constructor and checks their entries by class
  // against tom_flutter_ui's form-field catalogue, not by name suffix.
  group('form fields', () {
    TextCoverageReport form() =>
        checkTextCoverage('form_demo', packageRoot: 'test/fixtures/form_demo');

    test('a field is found by its constructor under the form\'s id, and its '
        'entry needs no type suffix', () {
      final report = form();
      expect(report.ofKind(TextCoverageKind.missingId), isEmpty);
      expect(report.ofKind(TextCoverageKind.noSuffix), isEmpty);
      final unused = report.ofKind(TextCoverageKind.unusedEntry);
      expect(unused.map((f) => f.id), isEmpty, reason: '$report');
    });

    test('an entry has only the keys its class reads, the shared captions '
        'and validation messages', () {
      final disallowed = form().ofKind(TextCoverageKind.disallowedKey);
      expect(
        [for (final f in disallowed) '${f.id} / ${f.key}'],
        ['customer.name / tooltip', 'customer.email / placeholder'],
      );
      expect(disallowed.first.message, contains('TomFormStringInput'));
    });

    test('a list toolbar named by tomId is checked by its class too', () {
      final report = form();
      expect([
        for (final f in report.findings)
          if (f.id == 'addressesList') f,
      ], isEmpty);
    });

    test('the field\'s params are held to its texts', () {
      expect(form().ofKind(TextCoverageKind.placeholders), isEmpty);
    });

    test('a setting is not translated: another language need not carry it, '
        'and should not', () {
      final language = form().ofKind(TextCoverageKind.language);
      expect(
        [for (final f in language) f.id],
        ['customer.birthday.dateFormat'],
      );
      expect(language.single.message, contains('setting'));
    });

    test('a field whose form has no literal formId cannot be placed', () {
      final nonLiteral = form().ofKind(TextCoverageKind.nonLiteralId);
      expect(nonLiteral.single.id, 'note');
      expect(nonLiteral.single.message, contains('formId'));
    });

    test('a field built by a TomFormFieldFamily method is found, and checked '
        'against the classes the method builds', () {
      final report = form();
      final email = [
        for (final f in report.findings)
          if (f.id == 'customer.email') f,
      ];
      expect([for (final f in email) f.kind], [TextCoverageKind.disallowedKey]);
      expect(
        email.single.message,
        allOf(
          contains('TomCupertinoFormStringInput'),
          contains('TomFormStringInput'),
        ),
      );
    });

    test('a call named like a family method that builds no field is no '
        'field', () {
      final report = form();
      expect([for (final f in report.findings) f.id], isNot(contains('city')));
    });
  });
}
