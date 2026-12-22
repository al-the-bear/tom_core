/// Executable example for the share dialog of `tom_core_flutter`'s security
/// module: a small Tom application that shares its documents through
/// [TomItemShareDialog].
///
/// Its item authorization service is [InMemoryItemSharing]: a directory of
/// users and groups, the signed-in user's own level on each document, and who
/// has access — and it refuses what the service refuses, a level above the
/// user's own. A deployment replaces it with the client that speaks its
/// service's item interface with the user's token.
///
/// Run it with `flutter test test/item_share_dialog_test.dart`, which calls
/// [run] — Alice shares a document with a user and with a group through the
/// client — and drives [DocumentsApp], the same sharing through the dialog.
library;

import 'package:flutter/material.dart';
import 'package:tom_core_flutter/tom_core_flutter.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

/// The levels of the `document` item type, weakest first.
const documentLevels = TomItemType.standardLevels;

/// The `document` item type as the application's manifest declares it: the
/// standard levels.
final documentType = TomItemType.standard('document');

/// How the application names them.
const documentLevelLabels = {
  'view': 'Can view',
  'comment': 'Can comment',
  'edit': 'Can edit',
  'manage': 'Can manage',
};

/// An in-memory item authorization service, for the signed-in user.
class InMemoryItemSharing implements TomItemSharingClient {
  /// Creates it with the signed-in user's [ownLevels] per item key.
  InMemoryItemSharing({required this.ownLevels});

  /// The users and groups of the tenant.
  final List<TomPrincipalCandidate> directory = const [
    TomPrincipalCandidate(id: 'u-bob', displayName: 'Bob Baker'),
    TomPrincipalCandidate(id: 'u-bea', displayName: 'Beatrice Brown'),
    TomPrincipalCandidate(id: 'u-carl', displayName: 'Carl Cooper'),
    TomPrincipalCandidate(
      id: 'g-board',
      displayName: 'Board',
      kind: TomPrincipalKind.group,
    ),
    TomPrincipalCandidate(
      id: 'g-sales',
      displayName: 'Sales',
      kind: TomPrincipalKind.group,
    ),
  ];

  /// The signed-in user's level per item key.
  final Map<String, String> ownLevels;

  /// The link the last share of each item sent, per item key.
  final Map<String, Uri> links = {};

  /// Who has access, per item key.
  final Map<String, List<TomItemAccessEntry>> access = {};

  var _ids = 0;

  @override
  Future<String?> ownLevel(TomItemRef item) async => ownLevels[item.key];

  @override
  Future<List<TomPrincipalCandidate>> searchSubjects(
    String query, {
    required TomItemRef item,
  }) async {
    final q = query.toLowerCase();
    return [
      for (final subject in directory)
        if (subject.displayName.toLowerCase().startsWith(q)) subject,
    ].take(20).toList();
  }

  @override
  Future<List<TomItemAccessEntry>> accessTo(TomItemRef item) async =>
      List.unmodifiable(access[item.key] ?? const []);

  @override
  Future<TomItemAccessEntry> share(
    TomItemRef item,
    TomPrincipalCandidate subject,
    String level, {
    Uri? link,
  }) async {
    _refuseAboveOwn(item, level);
    if (link != null) links[item.key] = link;
    final entries = access.putIfAbsent(item.key, () => []);
    entries.removeWhere((e) => e.subject == subject);
    final entry = TomItemAccessEntry(
      id: 'auth-${++_ids}',
      subject: subject,
      level: level,
    );
    entries.add(entry);
    return entry;
  }

  @override
  Future<TomItemAccessEntry> changeLevel(
    TomItemAccessEntry entry,
    String level,
  ) async {
    final key = access.keys.firstWhere(
      (k) => access[k]!.any((e) => e.id == entry.id),
    );
    _refuseAboveOwn(TomItemRef.fromKey(key), level);
    final changed = TomItemAccessEntry(
      id: entry.id,
      subject: entry.subject,
      level: level,
    );
    final entries = access[key]!;
    entries[entries.indexWhere((e) => e.id == entry.id)] = changed;
    return changed;
  }

  @override
  Future<void> revoke(TomItemAccessEntry entry) async {
    for (final entries in access.values) {
      entries.removeWhere((e) => e.id == entry.id);
    }
  }

  void _refuseAboveOwn(TomItemRef item, String level) {
    final own = ownLevels[item.key];
    if (own == null ||
        documentLevels.indexOf(level) > documentLevels.indexOf(own)) {
      throw StateError('UAM-403-ACCESS-DENIED');
    }
  }
}

/// The application: Alice's documents, each with a share button.
class DocumentsApp extends StatelessWidget {
  /// Creates the application over [sharing].
  const DocumentsApp({super.key, required this.sharing});

  /// The item authorization service, as Alice.
  final TomItemSharingClient sharing;

  /// Alice's documents, by id.
  static const documents = {'plan': 'Quarterly plan', 'notes': 'Board notes'};

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text("Alice's documents")),
      body: Builder(
        builder: (context) => ListView(
          children: [
            for (final MapEntry(key: id, value: name) in documents.entries)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(name),
                trailing: IconButton(
                  icon: const Icon(Icons.share_outlined),
                  tooltip: 'Share $name',
                  onPressed: () => TomItemShareDialog.show(
                    context,
                    client: sharing,
                    item: TomItemRef.of(documentType, id),
                    itemName: name,
                    levels: documentLevels,
                    levelLabels: documentLevelLabels,
                    itemLink: (item) => Uri.parse(
                      'https://docs.example/${item.type}/${item.id}',
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

/// The walk the suite runs: Alice, who manages the plan, shares it with Bob to
/// edit and with the board to view — the calls the dialog makes when she picks
/// them — and reads who has access.
Future<void> run() async {
  final sharing = InMemoryItemSharing(ownLevels: {'document:plan': 'manage'});
  final plan = TomItemRef.of(documentType, 'plan');
  assert(plan.key == documentType.keyFor('plan'));

  // Example 1: the level Alice holds caps what she can give.
  print('own level: ${await sharing.ownLevel(plan)}');

  // Example 2: find the subjects, as the picker does while she types.
  final bob = (await sharing.searchSubjects('bob', item: plan)).single;
  final board = (await sharing.searchSubjects('boa', item: plan)).single;
  assert(board.kind == TomPrincipalKind.group);

  // Example 3: share with a user and with a group.
  await sharing.share(
    plan,
    bob,
    'edit',
    link: Uri.parse('https://docs.example/document/plan'),
  );
  await sharing.share(plan, board, 'view');
  final access = await sharing.accessTo(plan);
  for (final entry in access) {
    print('${entry.subject.displayName}: ${entry.level}');
  }
  assert(access.length == 2);

  // Example 4: a level above her own is refused by the service, not by the
  // dialog's good manners alone.
  sharing.ownLevels['document:plan'] = 'comment';
  var refused = false;
  try {
    await sharing.changeLevel(access.last, 'manage');
  } on StateError {
    refused = true;
  }
  print('raised above her own level: ${refused ? 'refused' : 'allowed'}');
  assert(refused);
}

/// Shows the application; `flutter run -t example/security/item_sharing_example.dart`.
void main() => runApp(
  DocumentsApp(
    sharing: InMemoryItemSharing(
      ownLevels: {'document:plan': 'manage', 'document:notes': 'comment'},
    ),
  ),
);
