// The D4rt rule `tom-core.sample-account-rosters` (declared in the agent
// container's buildkit_master.yaml, scope tom_ai/core): the advanced sample
// has three account rosters, each read from its seed:
//
// - `auth-db`: every `INSERT INTO auth_users` row of the auth server's
//   migrations (`advanced_auth_server/database_migrations/system/auth_db`);
// - `app-offline`: the end-user app's `InMemoryAppBackend.demoAccounts`;
// - `admin-offline`: the `user(...)` calls of `InMemoryAdminBackend._seed`.
//
// A region of a sample document that lists one completely is wrapped in
// `<!-- account-roster: <roster> -->` ... `<!-- /account-roster -->` (inline
// or around a table), and is held to its roster: `.missing` (an account the
// roster seeds and the region never names), `.foreign` (a backticked account
// of another roster; `u-alice` reads as `alice`, a word of no roster is
// prose), `.vocab` (the phrase "seeded live account", reserved for the
// auth_db rows, inside an offline region or on a line beside an offline id
// `u-...`), `.source` (the auth server's `_demoPasswords` map and the
// migrations' rows disagree) and `.unread` (a seed read as empty, or a region
// naming no known roster). No region at all is `.no-regions`: a gate that
// stops finding its markers would report a clean sample.
import 'package:tom_aibuild_base/scripting.dart';

const code = 'tom-core.sample-account-rosters';
const samples = 'tom_core_samples';
const authMigrations =
    '$samples/advanced_auth_server/database_migrations/system/auth_db';
const authPasswords =
    '$samples/advanced_auth_server/bin/auth_server_start.dart';
const appBackend =
    '$samples/advanced_app_client/lib/backend/in_memory_app_backend.dart';
const adminBackend =
    '$samples/advanced_authadmin_client/lib/backend/in_memory_admin_backend.dart';

const offline = ['app-offline', 'admin-offline'];

final usersInsert = RegExp(
  r'INSERT\s+INTO\s+auth_users\b(.*?);',
  dotAll: true,
  caseSensitive: false,
);
final usersRow = RegExp(r"\(\s*\d+\s*,\s*'(\w+)'");
final demoAccounts = RegExp(r'demoAccounts\s*=\s*\{(.*?)\};', dotAll: true);
final demoPasswords = RegExp(r'_demoPasswords\s*=\s*\{(.*?)\};', dotAll: true);
final mapKey = RegExp(r"'(\w+)'\s*:");
final adminUser = RegExp(r"\buser\(\s*'[^']*'\s*,\s*'(\w+)'");
final region = RegExp(
  r'<!--\s*account-roster:\s*(\S+)\s*-->(.*?)<!--\s*/account-roster\s*-->',
  dotAll: true,
);
final named = RegExp(r'`(?:u-)?([a-z]+)`');
final reserved = RegExp(r'seeded\s+live\s+account', caseSensitive: false);
final offlineId = RegExp(r'`u-[a-z]+`');

Set<String> groups(RegExp pattern, String text) => {
  for (final m in pattern.allMatches(text)) m.group(1)!,
};

Set<String> mapKeys(CheckContext c, RegExp pattern, String path) {
  final m = pattern.firstMatch(c.text(path) ?? '');
  return m == null ? <String>{} : groups(mapKey, m.group(1)!);
}

/// Every roster this rule knows, read from its seed.
Map<String, Set<String>> rosters(CheckContext c) {
  final authDb = <String>{};
  for (final sql in c.files('$authMigrations/**.sql')) {
    for (final statement in usersInsert.allMatches(c.text(sql) ?? '')) {
      authDb.addAll(groups(usersRow, statement.group(1)!));
    }
  }
  return {
    'auth-db': authDb,
    'app-offline': mapKeys(c, demoAccounts, appBackend),
    'admin-offline': groups(adminUser, c.text(adminBackend) ?? ''),
  };
}

int lineAt(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

List<String> sorted(Iterable<String> names) => names.toList()..sort();

void check(CheckContext c) {
  final known = rosters(c);
  final every = <String>{};
  for (final roster in known.values) {
    every.addAll(roster);
  }

  for (final name in known.keys) {
    if (known[name]!.isEmpty) {
      c.finding(
        '$code.unread',
        'the `$name` roster read as empty from its seed',
        evidence: name,
      );
    }
  }
  final passwords = mapKeys(c, demoPasswords, authPasswords);
  final authDb = known['auth-db']!;
  if (passwords.isEmpty) {
    c.finding(
      '$code.unread',
      '`_demoPasswords` could not be read',
      file: authPasswords,
    );
  } else if (authDb.isNotEmpty) {
    for (final name in sorted(authDb.difference(passwords))) {
      c.finding(
        '$code.source',
        '`$name` is seeded in auth_db with no demo password',
        file: authPasswords,
        evidence: name,
      );
    }
    for (final name in sorted(passwords.difference(authDb))) {
      c.finding(
        '$code.source',
        '`$name` has a demo password and no auth_db row',
        file: authPasswords,
        line: c.lineOf(authPasswords, "'$name'"),
        evidence: name,
      );
    }
  }

  var regions = 0;
  for (final document in c.files('$samples/**.md')) {
    final text = c.text(document) ?? '';
    for (final m in region.allMatches(text)) {
      regions++;
      final line = lineAt(text, m.start);
      final roster = m.group(1)!;
      final body = m.group(2)!;
      final seeded = known[roster];
      if (seeded == null) {
        c.finding(
          '$code.unread',
          'the region names no known roster `$roster`',
          file: document,
          line: line,
          evidence: roster,
        );
        continue;
      }
      final listed = groups(named, body);
      for (final name in sorted(seeded.difference(listed))) {
        c.finding(
          '$code.missing',
          '($roster) does not name `$name`',
          file: document,
          line: line,
          evidence: name,
        );
      }
      final foreign = listed.intersection(every).difference(seeded);
      for (final name in sorted(foreign)) {
        c.finding(
          '$code.foreign',
          '($roster) names `$name`, which it does not seed',
          file: document,
          line: line,
          evidence: name,
        );
      }
      if (offline.contains(roster) && reserved.hasMatch(body)) {
        c.finding(
          '$code.vocab',
          '($roster) uses the phrase "seeded live account", reserved for '
              'the auth_db rows',
          file: document,
          line: line,
          evidence: roster,
        );
      }
    }
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (reserved.hasMatch(lines[i]) && offlineId.hasMatch(lines[i])) {
        c.finding(
          '$code.vocab',
          'the phrase "seeded live account", reserved for the auth_db rows, '
              'sits beside an offline id',
          file: document,
          line: i + 1,
        );
      }
    }
  }
  if (regions == 0) {
    c.finding(
      '$code.no-regions',
      'no account-roster regions found under $samples: wrong scope, or the '
          'markers are gone; refusing to report a clean sample',
    );
  }
}
