/// Demonstrates UI authorization from an application's assembled
/// authorization file — [TomCatalogueAuthorization] and
/// [TomCatalogueAuthorizationAdapter].
///
/// Each package of an application declares its protectable UI elements (a
/// default grade, tags); the application's build assembles them, under the
/// scopes it mounts the packages with, into one file together with its
/// policy. This sample reads such a file and shows who gets which grade.
///
/// Key concepts covered:
/// - The catalogue: elements, inherited defaults and tags
/// - Without a policy: everybody gets the package defaults
/// - A role's rules: exact path, longer pattern, tag, fallback
/// - The owner narrows the elements below it
/// - Several roles widen; `global` is a ceiling; the role `*`
/// - The adapter reads the principal on every resolve; [TomAuthorization.refresh]
/// - [TomCatalogueAuthorizationAdapter.narrowedBy] with a data adapter
///
/// To run this file on its own:
/// ```bash
/// dart run --enable-asserts example/samples/security/13_catalogue_authorization_example.dart
/// ```
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../../sample_bootstrap.dart';

/// The file an application's build writes (`assets/resources/{app}_auth.json`).
const _file = '''
{
  "catalogue": {
    "files": {
      "actions": {
        "renameAction": { "tags": ["edit"] },
        "deleteAction": { "tags": ["destructive", "edit"] },
        "aboutAction": {}
      },
      "views": {
        "explorerView": {
          "newFileButton": { "tags": ["edit"] },
          "filterField": {}
        },
        "diagnosticsView": { "default": "none" }
      },
      "terminal": {
        "tags": ["external"],
        "openTerminalAction": {}
      }
    }
  },
  "policy": {
    "global": { "paths": { "files.terminal.*": "none" } },
    "roles": {
      "viewer": {
        "fallback": "default",
        "paths": { "files.views.explorerView": "read" },
        "tags": { "edit": "read", "destructive": "none" }
      },
      "editor": { "fallback": "default" },
      "*": {
        "fallback": "closed",
        "paths": { "files.actions.aboutAction": "full" }
      }
    }
  }
}
''';

TomPrincipal _signedIn(List<String> roles) => TomPrincipal(
  authenticated: true,
  user: TomUser(id: 'u1', username: 'ada'),
  aci: TomAccessControlInformation(roles: roles),
);

Future<void> run() async {
  print('=== 13: Catalogue Authorization Example ===\n');
  TomAuthorization.reset();
  TomResourceRoleRegistry.reset();

  // ---------------------------------------------------------------------------
  // Example 1: load the file. The reader is the target's own: rootBundle in a
  // Flutter app, File.readAsString on a server.
  // ---------------------------------------------------------------------------
  print('1. Loading the assembled file:');
  final auth = await TomCatalogueAuthorization.load(
    'assets/resources/files_app_auth.json',
    (path) async => _file,
  );
  print('   - elements: ${auth.elementPaths.join(', ')}');
  print(
    '   - tags of deleteAction: ${auth.tagsOf('files.actions.deleteAction')}',
  );
  assert(
    auth.packageDefault('files.views.diagnosticsView') == TomAuthState.none,
  );
  print('');

  // ---------------------------------------------------------------------------
  // Example 2: one role's rules, most specific first.
  // ---------------------------------------------------------------------------
  print('2. A viewer:');
  const viewer = ['viewer'];
  for (final path in [
    'files.actions.renameAction', // tag edit → read
    'files.actions.deleteAction', // tags edit, destructive → narrowest: none
    'files.actions.aboutAction', // fallback default → full
    'files.views.explorerView', // exact path → read
    'files.views.explorerView.filterField', // owner explorerView narrows → read
    'files.views.diagnosticsView', // package default → none
  ]) {
    print('   - $path: ${auth.resolve(path, viewer).name}');
  }
  assert(
    auth.resolve('files.actions.deleteAction', viewer) == TomAuthState.none,
  );
  assert(
    auth.resolve('files.views.explorerView.filterField', viewer) ==
        TomAuthState.read,
  );
  print('');

  // ---------------------------------------------------------------------------
  // Example 3: several roles widen; global is a ceiling; the role *.
  // ---------------------------------------------------------------------------
  print('3. Roles together, global and *:');
  final both = auth.resolve('files.actions.renameAction', ['viewer', 'editor']);
  print('   - viewer + editor, renameAction: ${both.name}');
  assert(both == TomAuthState.full);
  final terminal = auth.resolve('files.terminal.openTerminalAction', [
    'editor',
  ]);
  print('   - editor, openTerminalAction (global none): ${terminal.name}');
  assert(terminal == TomAuthState.none);
  print(
    '   - nobody signed in, aboutAction: '
    '${auth.resolve('files.actions.aboutAction', const []).name}, '
    'renameAction: ${auth.resolve('files.actions.renameAction', const []).name}',
  );
  print('');

  // ---------------------------------------------------------------------------
  // Example 4: the adapter reads the principal on every resolve; refresh tells
  // the UI to ask again.
  // ---------------------------------------------------------------------------
  print('4. The adapter and refresh:');
  TomPrincipal? principal;
  var refreshes = 0;
  void onRefresh() => refreshes++;
  TomAuthorization.addListener(onRefresh);
  TomAuthorization.adapter = TomCatalogueAuthorizationAdapter(
    auth,
    principal: () => principal,
  );
  print(
    '   - signed out, renameAction: '
    '${TomAuthorization.resolveAuth('files.actions.renameAction').name}',
  );
  principal = _signedIn(['editor']);
  TomAuthorization.refresh();
  print(
    '   - signed in as editor, renameAction: '
    '${TomAuthorization.resolveAuth('files.actions.renameAction').name}',
  );
  print('   - refreshes seen by the UI: $refreshes');
  assert(refreshes == 2, 'installing the adapter and the sign-in');
  print('');

  // ---------------------------------------------------------------------------
  // Example 5: narrowedBy — a data adapter narrows only the paths it owns.
  // ---------------------------------------------------------------------------
  print('5. Combined with per-resource roles:');
  TomResourceRoleRegistry.register('viewer', TomAuthState.read);
  final combined =
      (TomAuthorization.adapter! as TomCatalogueAuthorizationAdapter)
          .narrowedBy(
            const TomResourceRoleAdapter({'project.42': 'viewer'}),
            appliesTo: (path) => path.startsWith('project.'),
          );
  TomAuthorization.adapter = combined;
  print(
    '   - renameAction: '
    '${TomAuthorization.resolveAuth('files.actions.renameAction').name}, '
    'project.42: ${TomAuthorization.resolveAuth('project.42').name}, '
    'project.7: ${TomAuthorization.resolveAuth('project.7').name}',
  );
  assert(TomAuthorization.resolveAuth('project.42') == TomAuthState.read);
  print('');

  TomAuthorization.removeListener(onRefresh);
  TomAuthorization.reset();
  TomResourceRoleRegistry.reset();
  print('✓ All catalogue authorization examples passed!\n');
}

Future<void> main() async {
  bootstrapSamples();
  await run();
}
