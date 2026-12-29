/// The failure paths of action transactions: a throwing `execute` inside a
/// trigger is rolled back, a closed transaction refuses to run before the
/// action executes, a failed undo of a transaction that cannot be redone
/// leaves the history usable, and the history refuses an undone transaction.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_flutter_ui_forms/tom_flutter_ui_forms.dart';

/// The state the actions below change.
class _Tally extends TomActionContext {
  _Tally(this.values);

  final List<int> values;
}

class _Removed implements TomActionUndo {
  _Removed(this.value);

  final int value;
}

/// Appends a value; undoable, not redoable. [failUndo] makes its undo throw.
class _Append extends TomAction<_Tally, _Removed> {
  _Append({
    required super.controller,
    required super.actionId,
    required this.value,
    this.failUndo = false,
  });

  final int value;
  final bool failUndo;

  @override
  _Removed execute(_Tally context, TomActionTransaction tx) {
    context.values.add(value);
    return _Removed(value);
  }

  @override
  bool get isUndoable => true;

  @override
  void undo(_Removed undoState) {
    if (failUndo) throw StateError('undo of $actionId failed');
    _target!.values.remove(undoState.value);
  }

  /// Where [undo] removes from — set by the test, since the undo state holds
  /// only the value.
  _Tally? _target;
}

/// An action whose execute throws.
class _Explode extends TomSimpleAction<_Tally> {
  _Explode({required super.controller}) : super(actionId: 'explode');

  @override
  void executeSimple(_Tally context, TomActionTransaction tx) =>
      throw StateError('explode failed');
}

void main() {
  late TomActionController controller;
  late _Tally tally;

  setUp(() {
    controller = TomActionController(controllerId: 'f');
    tally = _Tally([]);
  });

  _Append append(String id, int value, {bool failUndo = false}) => _Append(
    controller: controller,
    actionId: id,
    value: value,
    failUndo: failUndo,
  ).._target = tally;

  test('a throwing execute inside a trigger rolls back the steps the '
      'transaction recorded, pushes nothing and reports nothing', () {
    final history = TomUndoHistory();
    var executed = 0;
    final composite = TomCompositeAction(
      actionId: 'both',
      controller: controller,
      steps: [
        TomCompositeStep<_Tally>(
          action: append('first', 1),
          contextBuilder: () => tally,
        ),
        TomCompositeStep<_Tally>(
          action: _Explode(controller: controller),
          contextBuilder: () => tally,
        ),
      ],
    );
    final trigger = TomActionTrigger<TomActionContext, TomActionUndo>(
      action: composite,
      contextBuilder: () => TomActionContext(),
      undoHistory: history,
      onExecuted: () => executed++,
    );

    expect(trigger.trigger, throwsStateError);
    expect(tally.values, isEmpty, reason: 'the first step was undone');
    expect(history.canUndo, isFalse);
    expect(executed, 0);
  });

  test('a committed or rolled-back transaction refuses to run before the '
      'action executes', () {
    final committed = TomActionTransaction(label: 'done')..commit();
    expect(() => committed.run(append('late', 7), tally), throwsStateError);
    expect(tally.values, isEmpty, reason: 'the action never ran');

    final rolledBack = TomActionTransaction(label: 'abandoned')..rollback();
    expect(() => rolledBack.run(append('later', 8), tally), throwsStateError);
    expect(tally.values, isEmpty);
  });

  test('a failed undo of a transaction that cannot be redone drops it, and '
      'the history goes on with the ones beneath it', () {
    final history = TomUndoHistory();
    var changes = 0;
    history.onChanged = () => changes++;

    final first = TomActionTransaction(label: 'first')
      ..run(append('a', 1), tally)
      ..commit();
    history.push(first);
    final broken = TomActionTransaction(label: 'broken')
      ..run(append('b', 2, failUndo: true), tally)
      ..run(append('c', 3), tally)
      ..commit();
    history.push(broken);
    expect(tally.values, [1, 2, 3]);

    final before = changes;
    expect(history.undo, throwsStateError);
    // 'c' was undone, 'b' threw: part undone, and never undone again.
    expect(tally.values, [1, 2]);
    expect(broken.isUndone, isTrue);
    expect(history.undoCount, 1, reason: 'the broken transaction was dropped');
    expect(history.undoLabel, 'first');
    expect(history.canRedo, isFalse);
    expect(changes, before + 1);

    history.undo();
    expect(tally.values, [2], reason: 'the transaction beneath still undoes');
    expect(history.canUndo, isFalse);
  });

  test('the history refuses an undone transaction', () {
    final history = TomUndoHistory();
    final tx = TomActionTransaction(label: 'undone')
      ..run(append('a', 1), tally)
      ..rollback()
      ..commit();
    expect(tx.isUndone, isTrue);
    expect(() => history.push(tx), throwsStateError);
    expect(history.canUndo, isFalse);
  });
}
