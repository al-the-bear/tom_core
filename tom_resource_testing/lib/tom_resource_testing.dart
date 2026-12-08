/// Test support for a Tom package's resource files, as the workspace
/// guidelines `_agent_guidelines/i18n.md` and `ui_authorization.md` set them
/// out:
///
/// - **texts**: a package's `lib/resources/<package-name>_<language>.json`
///   installed as Tom Core's text resources under the package's scope or any
///   scope an application mounts it under ([PackageTexts],
///   [withPackageTexts]), and the coverage check that holds the resource
///   files and the code to each other ([checkTextCoverage],
///   [expectTextCoverage]);
/// - **authorization**: the coverage check of the package's
///   `lib/resources/<package-name>_auth.json` ([checkAuthCoverage],
///   [expectAuthCoverage]), fixed grades installed for a test
///   ([withAuthGrades]) and the file read as Tom Core's catalogue
///   ([PackageAuth]).
///
/// Pure Dart on `tom_core_kernel`: Flutter and pure-Dart packages take it as
/// a dev dependency alike.
library;

export 'src/auth_coverage.dart'
    show
        AuthCoverageFailure,
        AuthCoverageFinding,
        AuthCoverageKind,
        AuthCoverageReport,
        authResourcePath,
        checkAuthCoverage,
        expectAuthCoverage;
export 'src/auth_grades.dart'
    show GradesAuthorizationAdapter, PackageAuth, withAuthGrades;
export 'src/dart_source.dart' show DartSource, DartStringLiteral;
export 'src/element_kinds.dart' show TextElementKind, TextElementKinds;
export 'src/text_key_catalogue.dart'
    show
        CatalogueKey,
        CatalogueKeyKind,
        CatalogueKeyPresence,
        TextKeyCatalogue,
        TextKeyCatalogueException;
export 'src/package_texts.dart'
    show
        PackageTexts,
        TextMergeConflict,
        TextResourceFileException,
        clearTexts,
        installTexts,
        mergeTexts,
        mountTexts,
        runInScopePath,
        textResourcePath,
        withPackageTexts;
export 'src/text_coverage.dart'
    show
        AllowedLiteral,
        TextCoverageFailure,
        TextCoverageFinding,
        TextCoverageKind,
        TextCoverageReport,
        TextIdCarrier,
        checkTextCoverage,
        defaultNonUserCalls,
        expectTextCoverage;
