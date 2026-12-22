/// What a Tom application's client asks the item authorization service when
/// its signed-in user shares an item: who may be shared with, who has access,
/// and the share, change and revocation themselves.
///
/// [TomItemSharingClient] is an interface, so the share dialog
/// ([TomItemShareDialog]) and an application's own sharing screen talk to the
/// service the same way, and a test talks to a fake. Every call is the
/// signed-in user's act, made with the user's token: the implementation that
/// speaks the service's item interface owns the token source, and the service
/// decides — never a level above the user's own, never a subject outside the
/// tenant or the subject scope the tenant allows. Those rules are the
/// authority's, behind the interface; nothing here restates them.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'item_share_dialog.dart';

/// An item of the application: its [type] as the application's manifest
/// declares it (a [TomItemType]'s name), and the application's [id] of it.
///
/// Named one way everywhere: [key] is the item's resource key, the same
/// `<type>:<id>` [TomItemType.keyFor] spells.
@immutable
class TomItemRef {
  /// Creates the reference.
  const TomItemRef(this.type, this.id);

  /// The reference to item [id] of [type].
  TomItemRef.of(TomItemType type, String id) : this(type.name, id);

  /// The reference a resource [key] names, `<type>:<id>`; the id is everything
  /// after the first `:`, so an id may hold colons of its own.
  ///
  /// Throws [FormatException] for a key without a type or an id.
  factory TomItemRef.fromKey(String key) {
    final colon = key.indexOf(':');
    if (colon <= 0 || colon == key.length - 1) {
      throw FormatException('An item key is <type>:<id>', key);
    }
    return TomItemRef(key.substring(0, colon), key.substring(colon + 1));
  }

  /// The item type's name.
  final String type;

  /// The application's id of the item.
  final String id;

  /// The item's resource key, `<type>:<id>` — what [TomItemType.keyFor]
  /// answers for [id].
  String get key => '$type:$id';

  @override
  bool operator ==(Object other) =>
      other is TomItemRef && other.type == type && other.id == id;

  @override
  int get hashCode => Object.hash(type, id);

  @override
  String toString() => key;
}

/// One subject's access to an item: [subject] holds [level], until
/// [validTo] when given.
@immutable
class TomItemAccessEntry {
  /// Creates the entry.
  const TomItemAccessEntry({
    required this.id,
    required this.subject,
    required this.level,
    this.validTo,
  });

  /// The authorization's id at the item authorization service.
  final String id;

  /// The user or group.
  final TomPrincipalCandidate subject;

  /// The level, a level name of the item's type.
  final String level;

  /// When the access ends, or `null` for never.
  final DateTime? validTo;
}

/// The operations a share dialog — or an application's own sharing screen —
/// needs from the item authorization service, each made as the signed-in
/// user.
abstract interface class TomItemSharingClient {
  /// The level the signed-in user holds on [item], or `null` for none. The
  /// dialog offers no level above it, and none at all for `null`.
  ///
  /// Against Tom UAM's item interface this is `listItemAuthorizations`'
  /// `callerLevel`. That operation answers in the result envelope of the
  /// operation contract: a caller who may not share the item is refused in
  /// the envelope's error arm with the code `UAM-403-ACCESS-DENIED` — inside a
  /// `2xx` response, not as an HTTP `403` — and an implementation answers
  /// `null` for it, so the dialog tells the user the item cannot be shared.
  Future<String?> ownLevel(TomItemRef item);

  /// The users and groups the signed-in user may share [item] with whose name,
  /// username or e-mail starts with [query] — at most 20, display name and
  /// kind only.
  Future<List<TomPrincipalCandidate>> searchSubjects(
    String query, {
    required TomItemRef item,
  });

  /// Who has access to [item] and at which level.
  Future<List<TomItemAccessEntry>> accessTo(TomItemRef item);

  /// Shares [item] with [subject] at [level]. [notify] says whether the
  /// service notifies the subject — `null` follows the tenant's setting; the
  /// notification links to the item through the link the application gave
  /// when it registered the item.
  Future<TomItemAccessEntry> share(
    TomItemRef item,
    TomPrincipalCandidate subject,
    String level, {
    bool? notify,
  });

  /// Changes [entry]'s level to [level].
  Future<TomItemAccessEntry> changeLevel(
    TomItemAccessEntry entry,
    String level,
  );

  /// Revokes [entry].
  Future<void> revoke(TomItemAccessEntry entry);
}
