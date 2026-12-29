import 'package:tom_undo/tom_undo.dart';

import 'tom_action.dart';
import 'tom_action_context.dart';

/// Groups sub-actions into an atomic unit for undo purposes.
///
/// When multiple actions execute as part of a single user gesture,
/// run them in one transaction so undo reverses all of them:
///
/// ```dart
/// final tx = TomActionTransaction(label: 'Move items');
/// for (final item in selectedItems) {
///   // run executes the action and records its undo state into tx.
///   tx.run(moveAction, MoveContext(item: item, target: folder));
/// }
/// tx.commit();             // seals tx against further recording
/// undoHistory.push(tx);    // one history entry, undoing every move
/// ```
///
/// Calling `execute` directly records nothing: [run] — or `recordInto` with an
/// undo state obtained elsewhere — is what adds an entry.
class TomActionTransaction {
  /// Human-readable label for the undo history.
  final String label;

  /// Whether this transaction has been committed.
  bool _committed = false;

  /// Whether this transaction has been rolled back.
  bool _rolledBack = false;

  /// Whether the transaction's effects are currently reversed.
  ///
  /// The one piece of state that says which way this transaction is applied.
  /// [undoAll] and [rollback] set it, because both run every entry's `undo`;
  /// [redoAll] clears it, because it runs every entry's `redo` and puts the
  /// effects back. It is therefore not a latch but a direction, and each of the
  /// two operations refuses when the transaction is already the way it would
  /// leave it.
  ///
  /// Separate from [_rolledBack], which answers a different question — *was
  /// this transaction abandoned before commit* — and is what [record] refuses
  /// on.
  bool _undone = false;

  /// Recorded undo entries from sub-actions.
  final List<_UndoEntry> _entries = [];

  TomActionTransaction({required this.label});

  /// Records the two calls that move one sub-action.
  ///
  /// Prefer [TomAction.recordInto], which builds both from an action and its
  /// undo state. Reach for this directly only when the reversal is not a call
  /// to `TomAction.undo` at all.
  ///
  /// Taking the **calls** rather than an `(action, undoState)` pair is what
  /// makes a mis-pairing impossible here: a closure body is checked against the
  /// receiver's own signature, so `() => increment.undo(someOtherUndoState)`
  /// does not compile. Passing the two as arguments cannot achieve that —
  /// Dart's class type parameters are covariant, so inference is free to widen
  /// the undo type to `TomActionUndo` and accept any state at all, leaving the
  /// mismatch to surface as a `TypeError` from inside the history when
  /// somebody presses undo.
  ///
  /// [actionId] appears in the diagnostic [redoAll] raises when an entry has no
  /// redo; [redo] is null when the action declares none.
  void record({
    required String actionId,
    required void Function() undo,
    void Function()? redo,
  }) {
    if (_committed) {
      throw StateError('Cannot record into a committed transaction');
    }
    if (_rolledBack) {
      throw StateError('Cannot record into a rolled-back transaction');
    }
    _entries.add(_UndoEntry(actionId: actionId, undo: undo, redo: redo));
  }

  /// Runs [action] against [context] inside this transaction, recording its
  /// undo state when there is one to record.
  ///
  /// This is the one place that pairs *executing* an action with *recording*
  /// it: an action contributes an undo entry only when it returned a state
  /// **and** declares itself [TomAction.isUndoable]. Every caller that runs a
  /// sub-action into a transaction — `TomActionTrigger` and
  /// `TomCompositeAction` — goes through here, so the rule cannot drift
  /// between them.
  ///
  /// Throws [StateError] if the transaction is already committed or rolled
  /// back — **before** [action] executes, so a closed transaction never runs a
  /// mutation it could not record an undo for.
  void run<TContext extends TomActionContext, TUndo extends TomActionUndo>(
    TomAction<TContext, TUndo> action,
    TContext context,
  ) {
    if (_committed || _rolledBack) {
      throw StateError(
        'Cannot run ${action.actionId} in transaction "$label": it is already '
        '${_committed ? 'committed' : 'rolled back'}, so the action\'s effect '
        'could not be undone.',
      );
    }
    final undoState = action.execute(context, this);
    if (undoState != null && action.isUndoable) {
      action.recordInto(this, undoState);
    }
  }

  /// Marks this transaction as committed.
  ///
  /// After commit, no more entries can be recorded.
  void commit() {
    _committed = true;
  }

  /// Rolls back all recorded sub-actions in reverse order.
  ///
  /// Leaves the transaction in the same state [undoAll] does — [isUndone] — so
  /// a rolled-back transaction is one [redoAll] would accept. In practice it
  /// never reaches one: a rolled-back transaction is abandoned before commit
  /// and so is never pushed onto a history.
  ///
  /// A second call is a silent no-op, unlike [undoAll]'s. The asymmetry is
  /// deliberate: rollback is the failure path — it runs from error handling
  /// that may itself be reached more than once — so arriving twice is an
  /// ordinary consequence of something else going wrong, and throwing there
  /// would replace the original failure with this one.
  void rollback() {
    if (_undone) return;
    _rolledBack = true;
    _undone = true;
    for (final entry in _entries.reversed) {
      entry.undo();
    }
  }

  /// Undoes all sub-actions in reverse order.
  ///
  /// Called by the undo history when undoing a transaction.
  ///
  /// Reverse order because the entries are recorded in execution order and a
  /// later step may depend on an earlier one; [redoAll] goes forward for the
  /// same reason.
  ///
  /// Throws [StateError] when the transaction is already undone — applying the
  /// same undos a second time would repeat them, which is invisible for an undo
  /// that assigns a previous value and a duplicated row for one that restores a
  /// deleted record. The check runs before any entry is touched, so a refused
  /// call changes nothing. [redoAll] is what makes a transaction undoable
  /// again, by putting its effects back first.
  ///
  /// When every entry can be redone ([isRedoable]) the pass is atomic: an undo
  /// that throws has the entries already undone in this pass put back, newest
  /// first, the error is rethrown, and the transaction is still applied. An
  /// entry without a redo cannot be put back, so a transaction holding one is
  /// undone entry by entry and a throw leaves it part undone — and marked
  /// [isUndone], so its entries are never undone a second time;
  /// [TomUndoHistory.undo] then drops it from the history.
  void undoAll() {
    if (_undone) {
      throw StateError(
        'Transaction "$label" is already undone; undoing it again would '
        'apply the same undos a second time. Only redoAll() — which puts the '
        'effects back — makes it undoable again.',
      );
    }
    if (isRedoable) {
      // Every entry can be put back, so a step that throws leaves the
      // transaction exactly as it was, still applied and still undoable.
      tomApplyAll<_UndoEntry>(
        _entries.reversed,
        (e) => e.undo(),
        (e) => e.redo!(),
      );
      _undone = true;
      return;
    }
    _undone = true;
    for (final entry in _entries.reversed) {
      entry.undo();
    }
  }

  /// Re-applies all sub-actions in the order they were originally executed.
  ///
  /// Called by the undo history when redoing a transaction. The forward
  /// counterpart of [undoAll]: it runs each entry's [TomAction.redo] with the
  /// undo state that entry recorded, and marks the transaction applied again,
  /// so it can be undone once more.
  ///
  /// Forward order, because that is the order the steps ran in and a later step
  /// may depend on an earlier one. [undoAll] reverses for the same reason.
  ///
  /// Throws [StateError] when the transaction is not undone — there is nothing
  /// to put back, and clearing the flag would make an already-applied
  /// transaction look freshly applied. Throws too when [isRedoable] is false,
  /// naming the action that does not implement redo: silently running no-op
  /// redos would report a re-application that did not happen and would leave
  /// the transaction undoable again, which is exactly the corruption the two
  /// methods exist to prevent. The check runs before any entry is touched.
  ///
  /// The pass is atomic: a redo that throws has the entries already redone in
  /// this pass undone again, newest first, the error is rethrown, and the
  /// transaction is still undone.
  void redoAll() {
    if (!_undone) {
      throw StateError(
        'Transaction "$label" is not undone; there is nothing to re-apply.',
      );
    }
    final missing = _entries
        .where((e) => e.redo == null)
        .map((e) => e.actionId)
        .toSet();
    if (missing.isNotEmpty) {
      throw StateError(
        'Transaction "$label" cannot be redone: '
        '${missing.join(', ')} ${missing.length == 1 ? 'does' : 'do'} not '
        'declare isRedoable. Override TomAction.redo and isRedoable to make '
        'the action re-applicable. TomUndoHistory.canRedo reports false for '
        'this transaction, so a button bound to TomRedoAction stays disabled.',
      );
    }
    // A step that throws puts back what the pass had re-applied, so the
    // transaction stays undone and can be redone again as a whole.
    tomApplyAll<_UndoEntry>(_entries, (e) => e.redo!(), (e) => e.undo());
    _undone = false;
  }

  /// Whether this transaction has any recorded entries.
  bool get hasEntries => _entries.isNotEmpty;

  /// Whether this transaction has been committed.
  bool get isCommitted => _committed;

  /// Whether this transaction's effects are currently reversed.
  ///
  /// True between an [undoAll] (or a [rollback]) and the [redoAll] that puts
  /// the effects back. A transaction in this state cannot be undone again, and
  /// is the only state [redoAll] accepts.
  bool get isUndone => _undone;

  /// Whether every recorded action can re-apply itself.
  ///
  /// False for an empty transaction, and false as soon as one entry was
  /// recorded from an action that leaves [TomAction.isRedoable] at its default
  /// — such an entry carries no redo call at all. This is what
  /// [TomUndoHistory.canRedo] consults, so a Redo button is enabled only when
  /// pressing it would do something.
  bool get isRedoable =>
      _entries.isNotEmpty && _entries.every((e) => e.redo != null);

  /// Number of recorded sub-actions.
  int get entryCount => _entries.length;

  @override
  String toString() =>
      'TomActionTransaction($label, entries: ${_entries.length})';
}

/// One recorded sub-action, as the two calls that move it rather than the
/// parts they would be assembled from.
///
/// Closures because a list cannot hold `TomAction<TContext, TUndo>` values with
/// differing type arguments: keeping the action and its state as a pair forces
/// the state to an untyped field and the reversal to an unchecked dispatch. A
/// closure built where both values are still statically typed carries the same
/// behaviour with the types intact and nothing left to re-assemble.
class _UndoEntry {
  /// Reverses the sub-action.
  final void Function() undo;

  /// Re-applies it, or **null** when the action declares no redo.
  ///
  /// Null rather than a no-op closure, so "this cannot be redone" is a state
  /// the transaction can read rather than a call that quietly does nothing —
  /// see [TomActionTransaction.isRedoable].
  final void Function()? redo;

  /// The action's id, kept for the diagnostic [TomActionTransaction.redoAll]
  /// raises when an entry has no redo. It is the only thing either reversal
  /// path needed the action itself for.
  final String actionId;

  _UndoEntry({required this.actionId, required this.undo, this.redo});
}
