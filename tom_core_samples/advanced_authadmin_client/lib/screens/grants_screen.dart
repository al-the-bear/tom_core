/// The Grants destination: the `projectRole` × field-resource-key grant matrix
/// editor.
///
/// Unlike the Users/Roles/Groups destinations this is not a list of rows but a
/// single editing surface — a grid whose cells are the four-state
/// [TomAuthState] for each `(role, resourceKey)` pair. Tapping a cell cycles it
/// `none → disabled → read → full` (and wraps), building up an edited
/// [GrantMatrixDto] locally; **Save** writes the whole matrix back through
/// `putGrants` (`PUT /admin/grants`) and then re-reads it, so what the grid shows
/// after a save is exactly what the backend persisted.
///
/// The console stays domain-agnostic: it renders whatever role keys and resource
/// keys the matrix reports, never the application's enums. Every backend call is
/// guarded by [AdminSession.guard], so a lost session clears the principal and
/// the shell rebuilds onto login uniformly with the other destinations.
library;

import 'package:advanced_todo_contracts/advanced_todo_contracts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../actions/admin_actions.dart';
import '../app/admin_session.dart';
import '../backend/backend.dart';

/// The grant-matrix editor, bound to [session].
class GrantsScreen extends StatefulWidget {
  /// Creates the Grants destination over [session].
  const GrantsScreen({super.key, required this.session});

  /// The session every backend call is guarded through.
  final AdminSession session;

  @override
  State<GrantsScreen> createState() => _GrantsScreenState();
}

class _GrantsScreenState extends State<GrantsScreen> {
  // The last-persisted matrix and the working (possibly edited) copy. Save is
  // offered only when they differ; after a successful save the working copy is
  // replaced by a fresh read so the grid reflects exactly what was stored.
  GrantMatrixDto _loaded = GrantMatrixDto();
  GrantMatrixDto _working = GrantMatrixDto();
  bool _loading = true;
  bool _saving = false;
  String? _error;

  AdminSession get _session => widget.session;

  bool get _dirty => !_sameGrades(_working, _loaded);

  /// Whether [a] and [b] grade every cell alike — compared by value, not by
  /// identity: `withAccess` answers a new matrix on every tap, so a cell cycled
  /// back to its loaded grade must read as unchanged. A cell one matrix lacks
  /// reads as `none`, as [GrantMatrixDto.accessFor] answers it.
  static bool _sameGrades(GrantMatrixDto a, GrantMatrixDto b) {
    for (final role in {...a.roles, ...b.roles}) {
      final keys = {...a.gradeMapFor(role).keys, ...b.gradeMapFor(role).keys};
      for (final key in keys) {
        if (a.accessFor(role, key) != b.accessFor(role, key)) return false;
      }
    }
    return true;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final matrix = await _session.guard((b) => b.getGrants());
      if (!mounted) return;
      setState(() {
        _loaded = matrix;
        _working = matrix;
        _loading = false;
      });
    } on AdminBackendException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    }
  }

  void _cycle(String role, String resourceKey) {
    final current = _working.accessFor(role, resourceKey);
    final values = TomAuthState.values;
    final next = values[(current.index + 1) % values.length];
    setState(() => _working = _working.withAccess(role, resourceKey, next));
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    // The write runs through the grant-matrix action (`admin.grants.save`).
    final error = await runAdminAction(
      adminActions.putGrants,
      PutGrantsContext(_session, _working),
    );
    if (!mounted) return;
    if (error != null) {
      setState(() => _saving = false);
      TomMessenger.showSnackBar(
        context,
        TomSnackBar(content: TomText(text: error)),
      );
      return;
    }
    try {
      // Re-read so the grid shows the persisted matrix, not just the local edit.
      final matrix = await _session.guard((b) => b.getGrants());
      if (!mounted) return;
      setState(() {
        _loaded = matrix;
        _working = matrix;
        _saving = false;
      });
    } on AdminBackendException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      TomMessenger.showSnackBar(
        context,
        TomSnackBar(content: TomText(text: e.message)),
      );
    }
  }

  /// The resource keys spanning every role, sorted for a stable column order.
  List<String> get _resourceKeys {
    final keys = <String>{};
    for (final role in _working.roles) {
      keys.addAll(_working.gradesFor(role).map((g) => g.resourceKey));
    }
    final sorted = keys.toList()..sort();
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const Key('grants-screen'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: TomText(
                  text: _dirty
                      ? TomCtr.text('grants.unsaved')
                      : TomCtr.text('grants.title'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              TomFilledButton(
                key: const Key('grants-save'),
                authorizer: adminActions.putGrants.authorizer,
                onPressed: (_dirty && !_saving) ? _save : null,
                icon: _saving
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: TomCircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_outlined),
                child: TomText(text: TomCtr.text('admin.save')),
              ),
            ],
          ),
        ),
        TomDivider(height: 1),
        Expanded(child: _buildBody()),
      ],
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(child: TomCircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: TomText(
          text: _error!,
          key: const Key('grants-error'),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      );
    }
    final roles = _working.roles.toList();
    final keys = _resourceKeys;
    if (roles.isEmpty || keys.isEmpty) {
      return Center(
        child: TomText(
          text: TomCtr.text('grants.empty'),
          key: Key('grants-empty'),
        ),
      );
    }
    return SingleChildScrollView(
      scrollDirection: Axis.vertical,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.all(12),
        child: TomDataTable(
          columnSpacing: 16,
          horizontalMargin: 12,
          columns: [
            DataColumn(label: TomText(text: TomCtr.text('grants.roleColumn'))),
            for (final key in keys)
              DataColumn(label: TomText(text: _shortKey(key))),
          ],
          rows: [
            for (final role in roles)
              DataRow(
                key: ValueKey('grants-row-$role'),
                cells: [
                  DataCell(TomText(text: role)),
                  for (final key in keys)
                    DataCell(
                      _GrantCell(
                        role: role,
                        resourceKey: key,
                        access: _working.accessFor(role, key),
                        onTap: () => _cycle(role, key),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// The trailing segment of a dotted resource key, for a compact column header
  /// (`todo.item.title` → `title`); the full key still keys each cell.
  static String _shortKey(String resourceKey) {
    final dot = resourceKey.lastIndexOf('.');
    return dot < 0 ? resourceKey : resourceKey.substring(dot + 1);
  }
}

/// One editable matrix cell: a button showing the current [access] for
/// `(role, resourceKey)`, cycling to the next state on tap.
class _GrantCell extends StatelessWidget {
  const _GrantCell({
    required this.role,
    required this.resourceKey,
    required this.access,
    required this.onTap,
  });

  final String role;
  final String resourceKey;
  final TomAuthState access;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _color(scheme);
    return TomInkWell(
      key: Key('grant-cell-$role-$resourceKey'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: TomTooltip(
        message: resourceKey,
        child: Container(
          width: 84,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: color.withValues(alpha: 0.5)),
          ),
          child: TomText(
            text: TomCtr.text('global.tomauthstate.${access.name}'),
            style: TextStyle(color: color, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  Color _color(ColorScheme scheme) {
    switch (access) {
      case TomAuthState.none:
        return scheme.outline;
      case TomAuthState.disabled:
        return scheme.error;
      case TomAuthState.read:
        return scheme.tertiary;
      case TomAuthState.full:
        return scheme.primary;
    }
  }
}
