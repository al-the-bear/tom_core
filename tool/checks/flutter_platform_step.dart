// The D4rt rule `tom-core.flutter-platform-step` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): a runnable Flutter
// sample whose README says `flutter run` but which commits no platform
// folder names the one-time step `flutter create --empty --platforms=<p> .`
// before its first fenced `flutter run`, and its .gitignore lists what that
// step writes (the six platform folders and .metadata).
//
// A package is held when its pubspec.yaml depends on the Flutter SDK, it has
// lib/main.dart, its README.md says `flutter run`, and it commits no platform
// folder. A rule script cannot ask git which files are tracked, so a
// package counts as committing its platform folders when one of them holds
// a file and its .gitignore ignores none of the six (the two harnesses commit theirs and ignore none; a
// sample that ran the step has them on disk, ignored).
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.flutter-platform-step';

const platforms = ['android', 'ios', 'linux', 'macos', 'web', 'windows'];

/// What the step writes, as .gitignore lines.
const generated = [
  '.metadata',
  'android/',
  'ios/',
  'linux/',
  'macos/',
  'web/',
  'windows/',
];

const skipDirs = {'node_modules', '__pycache__', 'ztmp', '.venv'};

final flutterSdk = RegExp(r'^\s*sdk:\s*flutter\s*$', multiLine: true);
final step = RegExp(r'flutter create --empty --platforms=\w+ \.');
final anyCreate = RegExp(r'flutter create\b');

bool skipped(String path) {
  for (final segment in path.split('/')) {
    if (skipDirs.contains(segment)) return true;
  }
  return false;
}

String dirOf(String path) {
  final i = path.lastIndexOf('/');
  return i < 0 ? '' : path.substring(0, i);
}

/// The stripped lines of [root]'s .gitignore.
Set<String> ignoreLines(CheckContext c, String root) {
  final text = c.text('$root/.gitignore');
  if (text == null) return <String>{};
  return {for (final l in text.split('\n')) l.trim()};
}

/// Whether [ignored] (a .gitignore's lines) ignores the folder [platform].
bool ignores(Set<String> ignored, String platform) =>
    ignored.contains('$platform/') ||
    ignored.contains('/$platform/') ||
    ignored.contains(platform) ||
    ignored.contains('/$platform');

/// Whether [root] commits its platform folders: one of them holds a file and
/// its .gitignore ignores none of the six. A package following the step's
/// convention ignores them, so dropping one entry from its .gitignore is an
/// `ignore` finding rather than a way out of the rule.
bool commitsPlatforms(CheckContext c, String root, Set<String> ignored) {
  if (platforms.any((p) => ignores(ignored, p))) return false;
  return platforms.any((p) => c.files('$root/$p/**').isNotEmpty);
}

/// Runnable Flutter packages that commit no platform folder.
List<String> packagesInScope(CheckContext c) {
  final found = <String>[];
  for (final pubspec in c.files('**/pubspec.yaml')) {
    if (skipped(pubspec)) continue;
    final root = dirOf(pubspec);
    if (!flutterSdk.hasMatch(c.text(pubspec) ?? '')) continue;
    if (!c.exists('$root/lib/main.dart')) continue;
    final readme = c.text('$root/README.md');
    if (readme == null || !readme.contains('flutter run')) continue;
    final ignored = ignoreLines(c, root);
    if (commitsPlatforms(c, root, ignored)) continue;
    found.add(root);
  }
  return found..sort();
}

void checkPackage(CheckContext c, String root) {
  final readme = '$root/README.md';
  final lines = c.lines(readme);
  final text = lines.join('\n');

  int? stepAt;
  for (var i = 0; i < lines.length; i++) {
    if (step.hasMatch(lines[i])) {
      stepAt = i + 1;
      break;
    }
  }
  if (stepAt == null) {
    final bare = anyCreate.hasMatch(text);
    c.finding(
      '$code.step',
      bare
          ? '$readme names `flutter create` without `--empty`, which writes a '
                'counter-app test this package cannot compile'
          : '$readme never names `flutter create --empty --platforms=<p> .`, '
                'so `flutter run` cannot start on a clean checkout',
      file: readme,
      line: bare ? c.lineOf(readme, 'flutter create') : null,
    );
  } else {
    // The first `flutter run` inside a fenced block: code blocks are what
    // gets copied; prose mentions are not held to the order.
    var inside = false;
    int? firstRun;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trimLeft().startsWith('```')) {
        inside = !inside;
        continue;
      }
      if (inside && line.contains('flutter run')) {
        firstRun = i + 1;
        break;
      }
    }
    if (firstRun != null && firstRun < stepAt) {
      c.finding(
        '$code.order',
        '$readme:$firstRun shows `flutter run` before the platform step at '
            'line $stepAt',
        file: readme,
        line: firstRun,
      );
    }
  }

  final ignored = ignoreLines(c, root);
  for (final entry in generated) {
    if (!ignored.contains(entry)) {
      c.finding(
        '$code.ignore',
        '$root/.gitignore does not list `$entry`, which the platform step '
            'writes',
        file: '$root/.gitignore',
        evidence: entry,
      );
    }
  }
}

void check(CheckContext c) {
  final packages = packagesInScope(c);
  // A walk that finds nothing reports a clean tree, which is how a gate
  // stops measuring without anyone noticing.
  if (packages.isEmpty) {
    c.finding(
      '$code.empty',
      'no runnable Flutter package without platform folders was found: '
          'wrong scope?',
    );
    return;
  }
  for (final root in packages) {
    checkPackage(c, root);
  }
}
