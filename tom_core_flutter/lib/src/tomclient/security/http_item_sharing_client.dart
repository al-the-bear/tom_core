/// [TomItemSharingClient] over the item authority's item interface.
library;

import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'item_sharing_client.dart';

/// The [TomItemSharingClient] that calls the authority's item interface
/// ([tomItemAuthorityApi]) at [baseUri] as the signed-in user.
///
/// It owns the user's token source: [userToken] is asked for every request,
/// so a renewed token is used as soon as the application has it. An
/// application wires the share dialog with the authority's address and that
/// source alone:
///
/// ```dart
/// TomItemShareDialog.show(
///   context,
///   client: TomHttpItemSharingClient(
///     baseUri: Uri.parse('https://uam.example.com'),
///     userToken: () => TomBearerAuthentication.token,
///   ),
///   item: TomItemRef.of(documentType, document.id),
///   itemName: document.title,
///   levels: const ['view', 'comment', 'edit'],
/// );
/// ```
///
/// [ownLevel] is `listItemAuthorizations`' `callerLevel`; that operation's
/// `UAM-403-ACCESS-DENIED` — the user may not share the item — answers `null`.
/// Every other refusal is thrown as the kernel client maps it by the result
/// envelope's code ([TomItemAuthorityRefusedException],
/// [TomItemAuthorityNotFoundException], [TomItemAuthorityRateLimitedException]
/// past [maximumRateLimitWait]).
class TomHttpItemSharingClient implements TomItemSharingClient {
  /// A client of the authority at [baseUri] with the user's [userToken].
  TomHttpItemSharingClient({
    required Uri baseUri,
    required FutureOr<String?> Function() userToken,
    http.Client? client,
    Duration maximumRateLimitWait = const Duration(seconds: 10),
  }) : _api = TomItemAuthorityApiClient(
         baseUri: baseUri,
         token: userToken,
         client: client,
         maximumRateLimitWait: maximumRateLimitWait,
       );

  final TomItemAuthorityApiClient _api;

  @override
  Future<String?> ownLevel(TomItemRef item) async {
    try {
      return (await _api.listItemAuthorizations(item.key)).callerLevel;
    } on TomItemAuthorityRefusedException {
      return null;
    }
  }

  @override
  Future<List<TomPrincipalCandidate>> searchSubjects(
    String query, {
    required TomItemRef item,
  }) async => [
    for (final subject in await _api.searchShareSubjects(query, item: item.key))
      TomPrincipalCandidate(
        id: subject.id,
        displayName: subject.displayName,
        kind: _kindOf(subject.kind),
      ),
  ];

  @override
  Future<List<TomItemAccessEntry>> accessTo(TomItemRef item) async {
    final entries = <TomItemAccessEntry>[];
    String? page;
    do {
      final answer = await _api.listItemAuthorizations(item.key, page: page);
      entries.addAll(answer.items.map(_entryOf));
      page = answer.nextPage;
    } while (page != null);
    return entries;
  }

  @override
  Future<TomItemAccessEntry> share(
    TomItemRef item,
    TomPrincipalCandidate subject,
    String level, {
    bool? notify,
  }) async => _entryOf(
    await _api.shareItem(
      item.key,
      subjectKind: subject.kind.name,
      subjectId: subject.id,
      level: level,
      notify: notify,
    ),
    subject,
  );

  @override
  Future<TomItemAccessEntry> changeLevel(
    TomItemAccessEntry entry,
    String level,
  ) async => _entryOf(
    await _api.changeItemAuthorization(entry.id, level: level),
    entry.subject,
  );

  @override
  Future<void> revoke(TomItemAccessEntry entry) =>
      _api.revokeItemAuthorization(entry.id);

  /// Closes the HTTP client.
  void close() => _api.close();

  static TomItemAccessEntry _entryOf(
    TomRemoteItemAuthorization authorization, [
    TomPrincipalCandidate? known,
  ]) => TomItemAccessEntry(
    id: authorization.id,
    subject: TomPrincipalCandidate(
      id: authorization.subjectId,
      displayName:
          authorization.subjectName ??
          known?.displayName ??
          authorization.subjectId,
      kind: _kindOf(authorization.subjectKind),
    ),
    level: authorization.level,
    validTo: authorization.validTo,
  );

  static TomPrincipalKind _kindOf(String kind) =>
      kind == TomPrincipalKind.group.name
      ? TomPrincipalKind.group
      : TomPrincipalKind.user;
}
