# transactions

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed and internal (`publish_to: none`).

Commit/rollback coordination across participants (datasources and other
resources). A `TomTransaction` collects `TomTransactionParticipant`s and
concludes them with a **two-phase commit**: `prepare` on every participant
first, and only if all of them promise does `commit` run on any of them. A
`false` from `prepare` is the veto, and it arrives while nothing is durable,
so the transaction aborts by rolling everyone back. The `TomTransactionManager`
binds a transaction to a `@TomTransactional` endpoint call and commits or rolls
it back when the call returns.

Two phases do not make a commit infallible. A participant that promises and then
fails leaves the transaction **partially committed** — its peers are durable and
cannot be rolled back — which the coordinator reports by name and no coordinator
can repair. Nor is a rollback infallible: a participant that cannot undo its
work leaves it **neither committed nor undone**. Both conclusions therefore
return a `TomTransactionResult` naming the `TomTransactionOutcome` and the
participants involved, rather than a boolean that merged the four states with a
fifth — whether every participant released its connection.

A process that dies between the two phases leaves its branches **prepared**,
holding their locks. The coordinator therefore records its decision — the
transaction id and its prepared branches — in a `TomTransactionDecisionLog`
before the commit phase and forgets it once every branch committed, and
`TomTransactionRecovery.recover` commits the prepared branches a recorded
decision names and rolls back the rest.

Work that spans services, whose data no one transaction reaches, is a **saga**:
`TomSagaOrchestrator` runs each step of a `TomSaga` as a local transaction and,
when a step fails for good, runs the compensations of the steps already done,
last first.

## Key types

| Type | Responsibility |
| --- | --- |
| `TomTransactionManager` | Zone-scoped coordinator; `runInTransaction(body)` opens a transaction, commits it on return and rolls it back on a throw. Also `startTransaction([isReadOnly])` returning `(transaction, isNew)`, `getCurrentTransaction()`, `transactional`, plus `runInTransactionScope(body)` / `hasTransactionScope` for isolating one flow of work from another, and `afterCommit(callback)` for work that waits for the current transaction's commit. Binds the transaction to a `@TomTransactional` endpoint call. |
| `TomTransaction` | The running transaction (created via the manager); `registerParticipant` (all or nothing — a participant whose `startTransaction` refuses or throws is not enlisted, and the failure is raised naming it), `commitTransaction()` (prepare-all then commit-all, rolling back on any veto), `rollbackTransaction()`, `afterCommit(callback)` (run once every participant committed, dropped otherwise); `participantIds` lists the enlisted participants in enlistment order. Both commit and rollback answer a `TomTransactionResult` naming what became of the work and which participants did not do what they said. |
| `TomTransactionParticipant` | Abstract resource that enlists in a transaction (`startTransaction`, `prepare`, `commit`, `rollback`, `endTransaction`, each handed the transaction it concerns — a data source serving several transactions at once holds a connection per transaction). `rollback` answers whether the work was undone; `false` is the outcome needing a human. The transaction is handed over on enlistment, which is how `isReadOnly` reaches the resource — `MariaDbDatasource` opens `START TRANSACTION READ ONLY` for one. Datasources implement this; `MariaDbXADatasource` maps `prepare` onto `XA END` + `XA PREPARE` and `commit` onto `XA COMMIT`. |
| `TomPreparedBranchHolder` · `TomTransactionDecisionLog` · `TomSqlDecisionLog` · `TomMemoryDecisionLog` · `TomDecisionRow` | The decision record: a participant holding a two-phase branch answers its id; `TomTransactionManager.decisionLog` records the transaction's branches under `TomTransaction.id` before the first commit — outside the transaction's scope, rolling back when it cannot — and forgets them after the last. `TomSqlDecisionLog` keeps them in `tom_transaction_decision` (`decisionTable`, `defaultDecisionTable`) of a one-phase data source. |
| `TomTransactionRecovery` · `TomTwoPhaseRecoverable` · `TomRecoveryReport` | `recover()` lists every two-phase data source's prepared branches, passes over those it does not own and those younger than `minimumAge`, commits the decided ones, rolls back the rest, forgets resolved decisions, and reports each branch. `configure` applies the `transactions` configuration (`decisionLog`, `recoverOnStart`, `recoveryMinimumAgeSeconds`), which the server reads at start. `TomTransactionRecoveryException` carries the `transactions.recovery.*` keys. |
| `TomSagaOrchestrator` | Runs sagas: `register(TomSaga)`, `begin(name, data:)`, `find(id)`, `start()` / `tick()` / `close()`, and `resume()`, which re-queues every unfinished saga whose run is gone — at start, every `sweepInterval`, and in every tenant of an installed `TomTenancy`. Each step and each compensation is a job run of its own inline scheduler, in a local transaction with the saga's move, which is written only over the version the run was queued for. |
| `TomSaga` / `TomSagaStep` / `TomSagaContext` | A saga's declaration — its steps in order, each an action and an optional compensation (`TomSagaWork`), and the retry policies of both — and what an action or a compensation is given: the attempt, why the saga compensates, and the saga's data, which a step may change. |
| `TomSagaStore` / `TomMemorySagaStore` / `TomSqlSagaStore` | Where saga states (`TomSagaState`, `TomSagaStatus`) are kept: in memory, or in `tom_saga` (`sagaTable`, `defaultSagaTable`) of a data source resolved by name per call, so a tenant's sagas live with its data. `TomSagaException` carries the `transactions.saga.*` keys. |

## Quick start

```dart
import 'package:tom_core_server/tom_core_server.dart';

Future<void> main() async {
  final committed = await TomTransactionManager.runInTransaction((tx) async {
    // A data source enlists itself on its first statement in here; any other
    // resource enlists explicitly:
    // await tx.registerParticipant(myResource);
    return true;
  });
  print(committed); // true  (the body returned, so the transaction committed)
}
```

`runInTransaction` opens the transaction, commits it when the body returns, and
**rolls it back when the body throws** — rethrowing the body's own exception.
Written by hand the last part is a `catch` that is easy to leave out, and the
version without it leaks: the participants that enlisted are never rolled back,
never ended, and their connections never return to the pool.

The current transaction is scoped to the flow of work that opened it, and
`runInTransaction` establishes that scope when the flow has none — so
*concurrent* flows are isolated for free, neither able to see, commit or roll
back the other's transaction (requests get the same from the server
automatically):

```dart
await Future.wait([
  TomTransactionManager.runInTransaction((tx) async => saveOrder(tx)),
  TomTransactionManager.runInTransaction((tx) async => saveInvoice(tx)),
]);
```

A caller that needs to decide commit-or-rollback on something other than a
throw drives the transaction itself, with `runInTransactionScope`,
`startTransaction` and its own `try`/`catch`; `doc/transactions.md` shows that
form beside this one.

A saga, on the memory stores:

```dart
final orchestrator = TomSagaOrchestrator()
  ..register(TomSaga(name: 'place_order', steps: [
    TomSagaStep('reserve', action: reserve, compensation: release),
    TomSagaStep('charge', action: charge, compensation: refund),
    TomSagaStep('ship', action: ship),
  ]));
final id = await orchestrator.begin('place_order', data: {'order': 42});
await orchestrator.tick(); // reserve — then charge and ship, one per tick
```

A deployment passes a `TomSqlSagaStore` and the durable job store the
application's scheduler uses, and calls `start()`.

See [`doc/transactions.md`](../../../../doc/transactions.md) for the
participant contract, what the prepare phase buys and what it cannot, and how a
request acquires its scope, and
`example/transactions/transactions_example.dart` for a walkthrough
that checks its own results against an in-memory participant, so it needs no
database; `example/transactions/transaction_recovery_example.dart` records
decisions and recovers an in-memory data source, and `doc/transactions.md`
§ Recovering Prepared Branches covers the decision record, where the log lives,
the recovery's rules and its configuration;
`example/transactions/saga_example.dart` does the same for sagas, and
`doc/transactions.md` § Sagas covers when to use one, compensation, what a
step's local transaction does and does not cover, and resumption.
`test/transaction_recovery_test.dart` and `test/transaction_recovery_db_test.dart`
cover the recovery, the latter killing a process mid-commit against MariaDB and
PostgreSQL. `test/saga_test.dart` and `test/saga_db_test.dart` cover the sagas. `test/transactions_test.dart` covers the module, runs the example, and
holds this readme, `doc/transactions.md` and the API summary to what
`TomTransactionParticipant` actually declares — so the prepare phase being
removed from the contract fails the suite rather than leaving four texts
describing yesterday's answer. `test/readme_quick_start_test.dart` runs the snippet above.

---

Part of [`tom_core_server`](../../../../README.md) — see the package README for
installation, the full module map, and ecosystem context.
