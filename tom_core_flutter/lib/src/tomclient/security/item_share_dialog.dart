/// The share dialog: find users and groups, give them a level, see who has
/// access, change or revoke it — the same in every Tom application.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import 'item_sharing_client.dart';

/// The texts of a [TomItemShareDialog]. Every one has an English default; an
/// application passes its own, or reads them from its text resources with
/// [TomItemShareTexts.fromResources].
///
/// `{item}` in [title] is the item's name and `{subject}` in [remove] the
/// subject's, in a resource text as in a default.
@immutable
class TomItemShareTexts {
  /// Creates the texts.
  const TomItemShareTexts({
    this.title = 'Share {item}',
    this.levelLabel = 'Permission',
    this.share = 'Share',
    this.close = 'Close',
    this.whoHasAccess = 'Who has access',
    this.nobodyYet = 'Not shared with anyone yet',
    this.remove = 'Remove access for {subject}',
    this.cannotShare = 'You cannot share this item',
    this.loadFailed = 'Could not load who has access',
    this.actionFailed = 'The change was refused',
    this.retry = 'Try again',
  });

  /// The dialog's title and screen-reader label; `{item}` is the item's name.
  final String title;

  /// The label of the level choice.
  final String levelLabel;

  /// The share button.
  final String share;

  /// The close button.
  final String close;

  /// The heading of the access list.
  final String whoHasAccess;

  /// Shown when nobody has access yet.
  final String nobodyYet;

  /// The tooltip of a revoke button; `{subject}` is the subject's name.
  final String remove;

  /// Shown instead of the picker to a user who holds no level that shares.
  final String cannotShare;

  /// Shown when the access list could not be read.
  final String loadFailed;

  /// Shown when the item authorization service refused a share, change or
  /// revocation.
  final String actionFailed;

  /// The retry button.
  final String retry;

  /// The scope of the resource keys [fromResources] reads.
  static const String scope = 'item_share';

  /// The texts the installed [TomTextResourceProvider] holds under [scope] —
  /// `item_share.title`, `item_share.levelLabel`, `item_share.share`,
  /// `item_share.close`, `item_share.whoHasAccess`, `item_share.nobodyYet`,
  /// `item_share.remove`, `item_share.cannotShare`, `item_share.loadFailed`,
  /// `item_share.actionFailed`, `item_share.retry` — each falling back to the
  /// English default when the bundle has no text for it.
  factory TomItemShareTexts.fromResources() {
    const defaults = TomItemShareTexts();
    final provider = TomTextResourceProvider.getAppResources();
    String text(String name, String fallback) =>
        provider.getTextOrNull('$scope.$name') ?? fallback;
    return TomItemShareTexts(
      title: text('title', defaults.title),
      levelLabel: text('levelLabel', defaults.levelLabel),
      share: text('share', defaults.share),
      close: text('close', defaults.close),
      whoHasAccess: text('whoHasAccess', defaults.whoHasAccess),
      nobodyYet: text('nobodyYet', defaults.nobodyYet),
      remove: text('remove', defaults.remove),
      cannotShare: text('cannotShare', defaults.cannotShare),
      loadFailed: text('loadFailed', defaults.loadFailed),
      actionFailed: text('actionFailed', defaults.actionFailed),
      retry: text('retry', defaults.retry),
    );
  }
}

enum _Phase { loading, ready, failed }

/// Shares [item] with users and groups through [client], and shows, changes
/// and revokes who has access.
///
/// [levels] are the item type's levels, weakest first, as the application's
/// manifest declares them; [levelLabels] names them for the user. The dialog
/// offers no level above the user's own ([TomItemSharingClient.ownLevel]), and
/// shows a holder above it without letting the user change it. Every call is
/// the signed-in user's, and a refusal — a level too high, a subject outside
/// the allowed scope — is the item authorization service's, shown as
/// [TomItemShareTexts.actionFailed].
///
/// Open it with [show], which takes the full screen on a narrow window and a
/// dialog of medium width otherwise.
class TomItemShareDialog extends StatefulWidget {
  /// Creates the dialog's content.
  const TomItemShareDialog({
    super.key,
    required this.client,
    required this.item,
    required this.itemName,
    required this.levels,
    this.levelLabels = const {},
    this.texts = const TomItemShareTexts(),
    this.notify,
    this.onClose,
  });

  /// The window width below which [show] uses the full screen.
  static const double narrowWidth = 600;

  /// Opens the dialog for [item] and completes when it is closed.
  static Future<void> show(
    BuildContext context, {
    required TomItemSharingClient client,
    required TomItemRef item,
    required String itemName,
    required List<String> levels,
    Map<String, String> levelLabels = const {},
    TomItemShareTexts texts = const TomItemShareTexts(),
    bool? notify,
  }) {
    Widget content(BuildContext context) => TomItemShareDialog(
      client: client,
      item: item,
      itemName: itemName,
      levels: levels,
      levelLabels: levelLabels,
      texts: texts,
      notify: notify,
      onClose: () => Navigator.of(context).pop(),
    );
    if (MediaQuery.sizeOf(context).width < narrowWidth) {
      return showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (context) =>
            FractionallySizedBox(heightFactor: 1, child: content(context)),
      );
    }
    return showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
          child: content(context),
        ),
      ),
    );
  }

  /// The item authorization service, as the signed-in user.
  final TomItemSharingClient client;

  /// The item shared.
  final TomItemRef item;

  /// The item's name, shown in the title.
  final String itemName;

  /// The item type's levels, weakest first.
  final List<String> levels;

  /// A display name per level; a level without one shows its own name.
  final Map<String, String> levelLabels;

  /// The dialog's texts.
  final TomItemShareTexts texts;

  /// Whether the service notifies each subject shared with; `null` follows
  /// the tenant's setting. The notification's link to the item is the one the
  /// application gave when it registered the item.
  final bool? notify;

  /// Called by the close button; `null` shows none.
  final VoidCallback? onClose;

  @override
  State<TomItemShareDialog> createState() => _TomItemShareDialogState();
}

class _TomItemShareDialogState extends State<TomItemShareDialog> {
  _Phase _phase = _Phase.loading;
  String? _ownLevel;
  List<TomItemAccessEntry> _access = const [];
  List<TomPrincipalCandidate> _picked = const [];
  String? _level;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  int _rank(String? level) => level == null ? -1 : widget.levels.indexOf(level);

  List<String> get _offered => [
    for (final level in widget.levels)
      if (_rank(level) <= _rank(_ownLevel)) level,
  ];

  String _label(String level) => widget.levelLabels[level] ?? level;

  Future<void> _load() async {
    setState(() {
      _phase = _Phase.loading;
      _message = null;
    });
    try {
      final own = await widget.client.ownLevel(widget.item);
      final access = await widget.client.accessTo(widget.item);
      if (!mounted) return;
      setState(() {
        _ownLevel = own;
        _access = access;
        _level ??= _offered.isEmpty ? null : _offered.first;
        _phase = _Phase.ready;
      });
    } on Object {
      // Shown with a retry: the dialog stays open and the user decides.
      if (!mounted) return;
      setState(() => _phase = _Phase.failed);
    }
  }

  /// Runs one act against the service, then reads the access list again. A
  /// refusal is shown, never thrown out of the dialog.
  Future<void> _act(Future<void> Function() act) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await act();
    } on Object {
      if (mounted) setState(() => _message = widget.texts.actionFailed);
    }
    try {
      final access = await widget.client.accessTo(widget.item);
      if (mounted) setState(() => _access = access);
    } on Object {
      if (mounted) setState(() => _message = widget.texts.loadFailed);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _share() => _act(() async {
    final level = _level!;
    for (final subject in _picked) {
      await widget.client.share(
        widget.item,
        subject,
        level,
        notify: widget.notify,
      );
    }
    if (mounted) setState(() => _picked = const []);
  });

  @override
  Widget build(BuildContext context) {
    final texts = widget.texts;
    final theme = Theme.of(context);
    final title = texts.title.replaceAll('{item}', widget.itemName);

    return Semantics(
      container: true,
      namesRoute: true,
      label: title,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: theme.textTheme.titleLarge)),
                if (widget.onClose != null)
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: texts.close,
                    onPressed: widget.onClose,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Flexible(child: _body(context)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final texts = widget.texts;
    switch (_phase) {
      case _Phase.loading:
        return const Center(child: CircularProgressIndicator());
      case _Phase.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(texts.loadFailed),
            TextButton(onPressed: _load, child: Text(texts.retry)),
          ],
        );
      case _Phase.ready:
        return ListView(
          shrinkWrap: true,
          children: [
            if (_offered.isEmpty)
              Text(texts.cannotShare)
            else
              ..._shareControls(context),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    _message!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Text(
              texts.whoHasAccess,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (_access.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(texts.nobodyYet),
              ),
            for (final entry in _access) _accessRow(entry),
          ],
        );
    }
  }

  List<Widget> _shareControls(BuildContext context) => [
    TomPrincipalPicker(
      search: (query) => widget.client.searchSubjects(query, item: widget.item),
      selected: _picked,
      onChanged: _busy ? null : (next) => setState(() => _picked = next),
    ),
    const SizedBox(height: 8),
    Row(
      children: [
        Expanded(
          child: DropdownButtonFormField<String>(
            initialValue: _level,
            decoration: InputDecoration(labelText: widget.texts.levelLabel),
            items: [
              for (final level in _offered)
                DropdownMenuItem(value: level, child: Text(_label(level))),
            ],
            onChanged: _busy ? null : (level) => setState(() => _level = level),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          onPressed: _busy || _picked.isEmpty || _level == null ? null : _share,
          child: Text(widget.texts.share),
        ),
      ],
    ),
  ];

  Widget _accessRow(TomItemAccessEntry entry) {
    final subject = entry.subject;
    final changeable = !_busy && _rank(entry.level) <= _rank(_ownLevel);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        subject.kind == TomPrincipalKind.user
            ? Icons.person_outline
            : Icons.group_outlined,
      ),
      title: Text(subject.displayName),
      subtitle: changeable && _offered.length > 1
          ? DropdownButton<String>(
              value: entry.level,
              isDense: true,
              underline: const SizedBox.shrink(),
              items: [
                for (final level in _offered)
                  DropdownMenuItem(value: level, child: Text(_label(level))),
              ],
              onChanged: (level) {
                if (level == null || level == entry.level) return;
                unawaited(_act(() => widget.client.changeLevel(entry, level)));
              },
            )
          : Text(_label(entry.level)),
      trailing: changeable
          ? IconButton(
              icon: const Icon(Icons.person_remove_outlined),
              tooltip: widget.texts.remove.replaceAll(
                '{subject}',
                subject.displayName,
              ),
              onPressed: () => _act(() => widget.client.revoke(entry)),
            )
          : null,
    );
  }
}
