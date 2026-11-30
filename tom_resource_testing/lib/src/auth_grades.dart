/// Authorization grades for tests: fixed grades installed for a body
/// ([withAuthGrades]), and a package's authorization file read as Tom Core's
/// [TomCatalogueAuthorization] ([PackageAuth]).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'auth_coverage.dart';

/// A [TomAuthorizationAdapter] answering from a map: a path's grade is the
/// entry of the path itself, else of the longest `prefix.*` entry matching
/// it, else of `*`, else [otherwise].
class GradesAuthorizationAdapter implements TomAuthorizationAdapter {
  /// Creates the adapter over [grades].
  GradesAuthorizationAdapter(
    Map<String, TomAuthState> grades, {
    this.otherwise = TomAuthState.full,
  }) : grades = Map.unmodifiable(grades);

  /// The grades by path or pattern.
  final Map<String, TomAuthState> grades;

  /// The grade of a path no entry matches.
  final TomAuthState otherwise;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) {
    final exact = grades[resourceKeyPath];
    if (exact != null) return exact;
    var prefix = resourceKeyPath;
    while (true) {
      final grade = grades['$prefix.*'];
      if (grade != null) return grade;
      final dot = prefix.lastIndexOf('.');
      if (dot < 0) break;
      prefix = prefix.substring(0, dot);
    }
    return grades['*'] ?? otherwise;
  }
}

/// Runs [body] with [grades] installed as Tom Core's authorization
/// ([TomAuthorization.adapter], a [GradesAuthorizationAdapter]) and puts the
/// adapter that was installed before back afterwards — after a returned
/// future completes, when [body] returns one.
///
/// Paths are application paths, so a package's elements are written under
/// its scope: in a test, the package name
/// (`'tom_forge_shell.actions.deleteFileAction'`). A key may be a pattern
/// (`'tom_forge_shell.views.*'`, `'*'`); a path no entry matches gets
/// [otherwise].
///
/// ```dart
/// testWidgets('a viewer sees Rename greyed out', (tester) async {
///   await withAuthGrades({
///     'rename_demo.rename.renameButton': TomAuthState.disabled,
///   }, () async {
///     await tester.pumpWidget(app());
///     // ...
///   });
/// });
/// ```
T withAuthGrades<T>(
  Map<String, TomAuthState> grades,
  T Function() body, {
  TomAuthState otherwise = TomAuthState.full,
}) {
  final previous = TomAuthorization.adapter;
  TomAuthorization.adapter = GradesAuthorizationAdapter(
    grades,
    otherwise: otherwise,
  );
  void restore() => TomAuthorization.adapter = previous;
  final T result;
  try {
    result = body();
  } catch (_) {
    restore();
    rethrow;
  }
  if (result is Future) {
    return result.whenComplete(restore) as T;
  }
  restore();
  return result;
}

/// A package's authorization file (`lib/resources/<package>_auth.json`) read
/// as Tom Core's [TomCatalogueAuthorization], mounted under the package
/// name, the scope a package's tests construct its components in.
///
/// ```dart
/// final auth = PackageAuth.load('rename_demo');
/// expect(auth.authorization.packageDefault('rename_demo.rename.renameButton'),
///     TomAuthState.full);
/// TomAuthorization.adapter = auth.adapterFor(['viewer'], policy: {
///   'roles': {'viewer': {'fallback': 'default', 'tags': {'edit': 'read'}}},
/// });
/// ```
class PackageAuth {
  PackageAuth._(this.packageName, this.block);

  /// Reads [packageName]'s authorization file under [packageRoot] (default:
  /// the current directory, the package root in its tests). Throws a
  /// [FileSystemException] when it is missing and a [FormatException] when
  /// its top level is not the package's block.
  factory PackageAuth.load(String packageName, {String packageRoot = '.'}) {
    final path = '$packageRoot/${authResourcePath(packageName)}';
    final json = jsonDecode(File(path).readAsStringSync());
    if (json is! Map<String, dynamic> ||
        json.length != 1 ||
        json[packageName] is! Map<String, dynamic>) {
      throw FormatException(
        '$path: the top level must be the one key "$packageName"',
      );
    }
    return PackageAuth._(
      packageName,
      json[packageName] as Map<String, dynamic>,
    );
  }

  /// The package.
  final String packageName;

  /// The file's block under the package name.
  final Map<String, dynamic> block;

  /// The catalogue mounted under the package name, without a policy: every
  /// path gets its package default.
  TomCatalogueAuthorization get authorization => withPolicy(null);

  /// The catalogue mounted under the package name with [policy] (the
  /// `policy` part of an assembled file, as JSON).
  TomCatalogueAuthorization withPolicy(Map<String, dynamic>? policy) =>
      TomCatalogueAuthorization.fromJson({
        'catalogue': {packageName: block},
        'policy': ?policy,
      });

  /// An adapter for a principal holding [roles] under [policy], to install
  /// as [TomAuthorization.adapter].
  TomAuthorizationAdapter adapterFor(
    List<String> roles, {
    Map<String, dynamic>? policy,
  }) => _RolesAdapter(withPolicy(policy), List.unmodifiable(roles));
}

class _RolesAdapter implements TomAuthorizationAdapter {
  _RolesAdapter(this.authorization, this.roles);

  final TomCatalogueAuthorization authorization;
  final List<String> roles;

  @override
  TomAuthState resolveAuth(String resourceKeyPath) =>
      authorization.resolve(resourceKeyPath, roles);
}
