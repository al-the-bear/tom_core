# Datasources Module

The data-access foundation of the server: **SQL-typed values**
(`TomDbType<T>`), a typed **operator tree** (`TomOperator<R>`), a **SQL dialect**
that renders that tree to SQL fragments (`TomStandardSqlDialect`), reusable
**query objects** (`TomSelect`, `TomCount`, `TomDelete`, `TomUpdate`,
`TomLiteralSelect`), and the **data-source / driver** abstraction (`TomDataSource`,
`TomDatasourceDriver`, `TomDataSourceInfo`) with two **SQL drivers** —
MariaDB and PostgreSQL 15+ — built on one driver-neutral base
(`TomSqlDatasource`) that runs over a bounded **connection pool**
(`TomConnectionPool`) and can let **read replicas** serve the repository reads
of read-only work (`TomReplicaRouting`). The object-persistence module builds
its query DSL and repositories on top of this layer.

Three smaller things live here for the same reason — they are decisions every
table has to make the same way, so they cannot belong to any one caller: how an
instant is written to a column, how a `:name` placeholder is found in text that
also contains string literals, and how a table the **framework itself** owns is
declared.

## Table of Contents

- [Overview](#overview)
- [SQL-Typed Values](#sql-typed-values)
- [Instants Are UTC](#instants-are-utc)
  - [The two halves an instant splits into](#the-two-halves-an-instant-splits-into)
- [The Operator Tree](#the-operator-tree)
- [The SQL Dialect](#the-sql-dialect)
  - [A `LIKE` pattern is a language, not a value](#a-like-pattern-is-a-language-not-a-value)
  - [Subqueries](#subqueries)
  - [Upserting in one statement](#upserting-in-one-statement)
- [Classifying Column Types](#classifying-column-types)
- [Aggregate Fragments](#aggregate-fragments)
- [Query Objects](#query-objects)
  - [What a statement reports about itself](#what-a-statement-reports-about-itself)
  - [Ordering and the row window](#ordering-and-the-row-window)
    - [Sort terms name columns, not Dart fields](#sort-terms-name-columns-not-dart-fields)
- [Finding Placeholders in Quoted SQL](#finding-placeholders-in-quoted-sql)
- [Data Sources and Drivers](#data-sources-and-drivers)
  - [Every settings key has to bind](#every-settings-key-has-to-bind)
  - [Routing per tenant](#routing-per-tenant)
  - [Reaching another schema of the same server](#reaching-another-schema-of-the-same-server)
  - [What one execution reports](#what-one-execution-reports)
- [When a Write Fails](#when-a-write-fails)
  - [Why the test recognises the *definite* side](#why-the-test-recognises-the-definite-side)
  - [Walking the chain](#walking-the-chain)
  - [Deciding whether to retry](#deciding-whether-to-retry)
- [The Connection Pool](#the-connection-pool)
  - [Connection budgets](#connection-budgets)
  - [Tracing](#tracing)
- [The SQL Drivers](#the-sql-drivers)
  - [Settings](#settings)
  - [Connections](#connections)
  - [The connection lifecycle](#the-connection-lifecycle)
  - [One statement per call](#one-statement-per-call)
  - [Reading rows](#reading-rows)
  - [Transactions](#transactions)
  - [Recovering prepared branches](#recovering-prepared-branches)
  - [Session locks](#session-locks)
  - [The MariaDB driver](#the-mariadb-driver)
  - [The PostgreSQL driver](#the-postgresql-driver)
  - [SQLite](#sqlite)
- [Read Replicas](#read-replicas)
  - [Configuring replicas](#configuring-replicas)
  - [Which statements a replica serves](#which-statements-a-replica-serves)
  - [Read-your-writes, and its limit](#read-your-writes-and-its-limit)
  - [Choosing a replica, and when one fails](#choosing-a-replica-and-when-one-fails)
  - [Reads pinned to the primary: `@TomPrimaryReads`](#reads-pinned-to-the-primary-tomprimaryreads)
  - [`TomReplicaRouting`](#tomreplicarouting)
  - [Two-phase primaries](#two-phase-primaries)
- [Framework-Owned Tables](#framework-owned-tables)
  - [System tables and tenant tables](#system-tables-and-tenant-tables)
  - [One declaration, every database](#one-declaration-every-database)
  - [Creating a store's tables once](#creating-a-stores-tables-once)
- [Verification](#verification)
- [Core Components](#core-components)
- [Not Yet Implemented](#not-yet-implemented)
- [Dependencies](#dependencies)

---

## Overview

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomDbType<T>` (+ `TomDbInt`/`TomDbDouble`/`TomDbString`/`TomDbDateTime`/`TomDbDate`/`TomDbTime`/`TomDbBool`) | abstract class / classes | A boxed, SQL-typed value with a parsing `of(String?)` factory |
| `TomOperator<R>` | abstract class | A node in a SQL expression tree, typed by its SQL return type `R` |
| `SqlString` | typedef | A `String` that documents "this is a SQL fragment" |
| `sqlInstant` / `parseSqlInstant` / `parseOptionalSqlInstant` | function | The one encoding of an instant in a `DATETIME(6)` column — always UTC, six fractional digits |
| `sqlDate` / `sqlTimeOfDay` | function | The two halves an instant splits into: the `YYYY-MM-DD` a `DATE` column takes and the `HH:MM:SS` a `TIME` column takes, components as labelled |
| `parseSqlDate` / `parseSqlTimeOfDay` | function | The reading halves of those two: a `DATE` back to a `TomZonedDate`, a `TIME` back to a `TomZonedTime` |
| `TomStandardSqlDialect` | class | Renders operator nodes to standard-SQL fragments |
| `TomAggregateFunction` | enum | The aggregate vocabulary a dialect must render (`count`/`sum`/`avg`/`min`/`max`) |
| `TomSqlTypeFamily` | enum | The coarse type classes a stored column can belong to — what a dialect reduces a SQL type name *to* |
| `TomSqlFailureMode` | enum | Whether a failed write is known not to have happened (`definite`) or unknown (`ambiguous`) |
| `classifySqlFailure` / `sqlFailureCauses` | function | Classifies a write failure, and walks the `rootException` chain it reads |
| `isLostConnectionFailure` | function | Whether a failure left no live link to have run on, so one retry on another connection is worth it |
| `TomQuery` / `TomGeneratedQuery` | abstract class | A query over a set of entity types |
| `TomSelect` / `TomCount` / `TomDelete` / `TomUpdate` / `TomLiteralSelect` | class | Concrete statements |
| `TomTypePersistenceInfo` | class | Per-type persistence metadata (table + columns) |
| `TomTypedPersistenceBase` | abstract class | Base for anything scoped to a set of entity types; analyses their annotations once and exposes the flattened column information |
| `SqlPlaceholderScan` | class | Finds `:name` placeholders in generated SQL without mistaking one inside a quoted literal for a bind |
| `TomSqlLexer` | class | The package's one quote/comment scanner and statement splitter — shared by this driver's one-statement check and by `db_migration`'s applier and DDL reader |
| `TomSqlTableQualification` | abstract final class | Qualifies the table positions of the statements rendered in its zone (`run`, `table`) — how a system table's statements name the system schema on a tenant's connection; see [object_persistence.md](object_persistence.md#one-transaction-two-kinds) |
| `TomDataSource` | abstract class | One configured data source (lifecycle + execution) |
| `TomSqlDatasource` | abstract class | Everything a SQL driver does that does not depend on the database: the pool, a connection per transaction, the statement paths, the row mapping, the settings binding |
| `TomSqlPreparedStatement<T>` | class | A prepared statement of a `TomSqlDatasource`, prepared on each pooled connection that runs it and retried once on another when its connection was lost |
| `TomSqlRow` / `TomSqlResult` | abstract interface class | What a driver hands the mapper: a row whose every column reads as text in one convention, and a statement's rows, affected-row count and generated key |
| `TomSqlResultValues` | class | A `TomSqlResult` holding its values, optionally matching column names without regard to case |
| `TomSqlLink` / `TomSqlBranch` | abstract class / class | One pooled connection of a SQL data source; one transaction's share of it — the pinned connection and any two-phase branch |
| `tomSqlBindValue` / `tomSqlBindParams` / `tomSqlBranchId` | function | The one marshalling of a bind value every SQL driver uses; a bounded, process-unique two-phase branch id |
| `tomSqlOwnsBranch` / `tomSqlBranchOpenedAt` | function | Whether a branch id is one `tomSqlBranchId` built for a data source's coordinates, and when it was opened — how a recovery tells its own branches and their age |
| `TomSqlTwoPhaseRecovery` | mixin | What a two-phase SQL data source needs for recovery: the branch it prepared for a transaction, and its database's prepared branches listed and resolved; a driver supplies the four statements |
| `TomPreparedStatement<T>` | abstract class | A reusable compiled statement, run any number of times — concurrently — through `execute` (rows) or `run` (rows, affected-row count, generated key) |
| `TomStatementOutcome<T>` | class | What one execution of a prepared statement reported: its `rows`, its `affectedRows` and its `generatedId` |
| `TomDatasourceDriver` | class | Marks a `TomDataSource` as the driver for a named type |
| `TomDataSourceInfo` | class | The process-wide registry of named, configured data sources |
| `TomDatasourceInitException` | class | A data source could not be discovered, instantiated or initialised |
| `MariaDbDatasource` / `MariaDbXADatasource` / `MariadbSqlDialect` | class | The MariaDB implementation (plain + XA transactions) |
| `MariadbPreparedStatement<T>` | class | The MariaDB driver's `TomSqlPreparedStatement` |
| `PostgresDatasource` / `PostgresXADatasource` / `PostgresSqlDialect` | class | The PostgreSQL 15+ implementation (plain + two-phase transactions) |
| `SqliteSqlDialect` | class | The SQLite dialect; its driver, `SqliteDatasource` (`sqlite`), is the package `tom_core_datasource_sqlite`'s, which bundles the native library this package does not carry |
| `TomCanonicalDdl` | abstract final class | The reading of the canonical DDL the PostgreSQL and SQLite translations share |
| `TomConnectionPool<C>` | class | A bounded pool of connections of any driver's type: lends them, takes them back, retires idle and old ones |
| `TomConnectionPoolSettings` | class | How a pool sizes itself and when it retires a connection, with the common JDBC-pool defaults |
| `TomConnectionBudget` | class | A cap on the connections of several pools together, checked whenever a member opens one: past it a member evicts another's longest-idle connection, else waits |
| `TomConnectionFactory<C>` | abstract interface class | What a driver tells the pool about its connection type: open, close, check, validate |
| `TomConnectionPoolException` | class | The pool cannot hand out a connection: closed, timed out waiting, or misconfigured |
| `TomReplicaRouting` | abstract final class | The read-replica routing rules: which work is read-only, which statements only read, which reads a replica may serve, and the blocks that mark or override them. Statics only |
| `TomPrimaryReads` | class | Marks an entity whose reads are always served by the primary, never by a read replica |
| `TomSqlDatasourceException` / `MariadbDatasourceException` / `PostgresDatasourceException` | class | A SQL connect, execute or result-mapping failure, and its per-driver subtypes |
| `TomSqlConnectionLostException` / `MariadbPreparedStatementException` / `PostgresConnectionLostException` | class | A statement failed with no live link to have run on — raising it *is* the decision to retry once — and its per-driver subtypes |
| `TomFrameworkTable` / `TomFrameworkColumn` / `TomFrameworkKey` | class | The single declaration of a table the framework itself owns, from which its DDL, column lists and row writes are derived — in each database's own words |
| `TomTableKind` | enum | Whether a framework table is a `system` table, kept once in the system data source, or a `tenant` table, kept where each tenant's data lives |
| `TomSchemaProvisioning` | class | Creates a store's tables at most once, however many first calls arrive together |
| `unknownFrameworkColumns` | function | Audits a hand-written statement for column references no framework table declares |
| `tomDbStatementDurationMetric` / `tomDbStatementErrorsMetric` / `tomDbPoolConnectionsMetric` / `tomDbPoolAcquireDurationMetric` / `tomDbPoolAcquireFailuresMetric` | const String | The names of the statement and pool series every `TomSqlDatasource` records, labelled with its `registeredName` — see [metrics.md](metrics.md#data-sources) |
| `tomDbPoolBudgetConnectionsMetric` / `tomDbPoolBudgetEvictionsMetric` | const String | The names of the series a registered `TomConnectionBudget` reports, labelled `budget` — see [Connection budgets](#connection-budgets) |

## SQL-Typed Values

`TomDbType<T>` boxes a nullable Dart value together with the SQL column type it
maps to. Each concrete type exposes a static `of(String?)` that parses a string
(as read from a driver result set) into the boxed type; a `null` string always
yields a box holding `null`:

```dart
TomDbInt.of('42').get();        // 42
TomDbBool.of('true').get();     // true
TomDbDouble.of(null).get();     // null
TomDbString.of('hello').get();  // 'hello'   (wrapped verbatim)
```

These types parameterise the operator tree, keeping operands type-safe.

## Instants Are UTC

A MariaDB `DATETIME` carries no zone — nor does the PostgreSQL `TIMESTAMP` the
canonical `DATETIME(6)` becomes — and a client materialises one with
`DateTime.parse` on the column's text — which yields a **local** `DateTime`.
`DateTime.==` compares `isUtc` as well as the moment, so a value written as UTC
does not compare equal to the value read back, even though both denote the same
instant. Left alone, two nodes of one cluster write different characters into
the same column for the same moment, and each reads the other's rows off by the
difference in their offsets.

`sqlInstant` and `parseSqlInstant` settle it once, and settle it the same way
for both ways this server writes SQL:

- **Hand-written SQL** — the scheduling, OAuth-state, audit and file-storage
  stores build their own statements and call the pair at each seam explicitly.
- **Reflected entity columns** — a `@TomDbColumn` on a `DateTime?` field
  names no conversion at all, so this module applies one on its behalf:
  the bind boundary every SQL driver shares (`tomSqlBindValue`) renders every
  bound `DateTime` through `sqlInstant`,
  `TomDbDateTime.of` reads a column back through `parseOptionalSqlInstant`, and
  `dateTimeOp` inlines the same text as a literal. An entity therefore stores
  UTC and reads UTC without saying so.

  A repository reads through a prepared statement, so its rows arrive over
  MySQL's binary protocol — and there the driver renders the microsecond field
  of a `DATETIME` as a bare integer: 91 371 µs becomes `.91371`, which any
  parser reads as 0.91371 s. The data source marks every row a prepared
  statement returns and restores the six-digit fraction before the reader sees
  it. Over the text protocol (`executeQuery`) the server formats the value
  itself, with the column's own precision, so those rows are left alone: the
  same `.5` is 5 µs from one protocol and 500 ms from a `DATETIME(1)` over the
  other, which is why the repair is decided per result set and never from the
  text. The PostgreSQL driver runs every session in UTC and renders the typed
  instant its protocol delivers through `sqlInstant`, so the reader sees the same
  text. `test/temporal_columns_db_test.dart` holds both halves, on both
  databases.
- **Aggregate results** — `TomGroupedRow.dateTimeValue` (and `typed<DateTime>`
  through it) reads the same way, whether the driver filled the row or a caller
  built one by hand. A value that is already a `DateTime` is relabelled with
  `toUtc` rather than reparsed: the same moment, in the frame every other read
  path answers in.

**There is one convention, and it is enforced rather than described.** A test
reads the data source module and the grouped-row accessors off disk and requires
that no file but `sql_instant.dart` names `DateTime.parse` — a column value
parsed anywhere else is read as *this node's* local time, which is a second
convention arrived at silently. The query-sentence compiler is outside that
population on purpose: it parses literals a caller wrote on the way *into* SQL,
and its datetime literal must carry a zone suffix, which a second test holds it
to.

The second case is why the convention is stated here rather than left to each
entity. A validity window, an expiry, a lease deadline — the instants that
*decide* something are exactly the ones an entity is most likely to carry, and
the wall-clock reading of whichever node happened to write the row is not an
answer to "when". Nodes may disagree about the zone; they may not disagree
about the moment.

```dart
sqlInstant(DateTime.utc(2026, 3, 1, 12, 30, 45, 123, 456));
// 2026-03-01 12:30:45.123456

parseSqlInstant('2026-03-01 12:30:45.123456').isUtc;  // true
parseOptionalSqlInstant('');                          // null
```

A local `DateTime` handed to `sqlInstant` comes back as a UTC one: the same
instant, differently labelled, which is the right answer for a cluster whose
nodes must never compare wall clocks.

The corollary for DDL: **a column holding an instant is `DATETIME(6)`.** A plain
`DATETIME` rounds the microseconds this convention always writes, which moves
the stored moment by up to half a second — tolerable for a "when was this
touched" field, not for a boundary something is compared against.

### The two halves an instant splits into

A `DATE` column names a day and no time; a `TIME` column names a position within
a day and no day. `sqlDate` and `sqlTimeOfDay` render them, and take the
components **as labelled** — the opposite of `sqlInstant`, and the right answer
for the same reason it is the wrong one for an instant. An instant is a moment,
so it is normalised to the frame every node shares. A date is a day *in the
calendar it was written in*: converting `2026-03-01` to UTC moves it to February
28th for half the world's zones, and the row then falls in the wrong month.

```dart
sqlDate(DateTime(2026, 3, 1, 23, 30));       // 2026-03-01
sqlTimeOfDay(DateTime(1970, 1, 1, 9, 5, 3)); // 09:05:03

parseSqlDate('2026-03-01').day;        // 1
parseSqlTimeOfDay('09:05:03').hour;    // 9
```

Sub-second digits are dropped from a time: a `TIME` with no declared precision
keeps whole seconds, so text carrying more than the column can hold compares
unequal to the value stored from it.

Both functions live here rather than in the dialect because **two routes reach
the same column** and must spell a value identically — `dateOp` / `timeOp`
inline a literal into generated SQL, while the MariaDB bind boundary renders a
bound value. Each quotes these renderers instead of restating the format, so the
two cannot drift apart.

`parseSqlDate` and `parseSqlTimeOfDay` are the reading halves, and they live
beside the renderers for the same reason: a writer and a reader are only correct
as a pair. Each takes the components as labelled, which is what makes the round
trip return the day and the reading that were written — and each also accepts
Tom's own `@D@…` / `@T@…` serialization, for a value that reached a text column
through `toString()` rather than through this module. What a `DATE` or `TIME`
column cannot carry is the **zone**, so a value read back from one is anchored
in UTC; see [Not Yet Implemented](#not-yet-implemented).

Two things about reading are properties of the driver rather than of the format.
A `DATE` column arrives as `2026-03-01 00:00:00.0` — materialised into the shape
a `DATETIME` gets — so the trailing midnight is accepted and discarded, while a
trailing clock reading that is not zero is refused: that value came from a
timestamp column being read by the wrong reader. And a `TIME` column may hold up
to 838 hours, because MariaDB's `TIME` doubles as a duration type; a value past
23 hours is not a clock reading and is refused rather than wrapped into the next
day.

Which reader runs is decided by the entity's declared type — a `TomZonedDate`
or `TomZonedTime` field, or a `TomDbDate` / `TomDbTime` box. A box the driver
has no reader for raises
`error.result_processing.unknown_type_dbtype_conversion`, naming the box and the
column, rather than being read as text.

Which half a value means is decided by its **type**. `TomZonedDate` and
`TomZonedTime` both extend `DateTime`, so every dispatch that recognises them
must test them *before* the general `DateTime` arm; otherwise a whole instant is
bound into a column that holds half of one — a `DATE` silently gaining a time
the caller never named, and a `TIME` receiving a datetime-shaped string MariaDB
rejects outright.

## The Operator Tree

`TomOperator<R>` is one node of a SQL expression, typed by its SQL return type
`R` (`TomOperator<TomDbBool>` is a predicate, `TomOperator<TomDbString>` a text
expression, …). A node knows how to:

- `generate(dialect)` — render its SQL fragment;
- `getFields(dialect)` — report the columns it references;
- `getParameters(dialect)` — report the positional parameters it contributes;
- `children` — yield its direct sub-expressions, left to right.

The object-persistence query builder provides the concrete factories (literals,
field references, comparisons, `AND`/`OR`, …); this module supplies the base
contract and the dialect they render against.

`children` is the single traversal every structural walk goes through. A leaf —
a literal, a parameter, a column reference — has none, and a container yields
its operands, flattening one that is itself a list, as `AND`, `OR`, `IN` and
`BETWEEN` carry. A container builds its own `children` by passing each
constructor operand through the static `TomOperator.operandChildren`, which is
the other half of the pair and reads no tree: a nested operator yields itself, a
`List<TomOperator>` its elements, and a leaf value — a column *name*, a Dart
literal — nothing. That last case is why a column reference is a leaf: its
operand is the name, not a node.

`getFields` and `getParameters` are themselves defined in terms of it, and the
reason it is exposed is the walk neither of them can express. A walk may **stop**
at a node — `TomGroupedSelect` checks a `HAVING` predicate by descending here
while treating an aggregate as opaque, because an aggregate collapses the rows
its operand references and so imposes no grouping obligation on it. And a walk
may ask for what a rendered fragment cannot carry: `getFields` answers with the
SQL text `demo_task.priority`, which is what a statement needs, while a layer
deciding whether a query touches a column the principal may not read needs the
column's *declaration* — its resource key, its declared type — and only the
`DbCol` node holds that. Step 10 of the module example walks a nested predicate
for exactly that.

## The SQL Dialect

`TomStandardSqlDialect` turns operator nodes into SQL fragments — one method per
construct:

```dart
final d = TomStandardSqlDialect();
d.text('abc');                 // 'abc'            (single-quoted literal)
d.text("it's");                // 'it''s'          (embedded quote doubled)
d.intOp(42);                   // 42
d.p('userId');                 // :userId          (bound parameter placeholder)
d.objectOp(['a', 1, true]);    // 'a',1,true       (comma-joined list)
d.nullOp();                    // NULL
```

Literal renderers (`text`, `intOp`, `objectOp`, …) interpolate the value
directly into the SQL string. `text` escapes what it interpolates — an embedded
single quote is doubled and a backslash is escaped — so a value cannot
terminate its own literal and have the remainder read as SQL. `objectOp` routes
strings, and anything it does not otherwise recognise, through `text`, so the
escaping covers the values the expression tree reaches on its own.

That does not change the advice: for untrusted input prefer the parameterised
form `p(name)`. It binds out-of-band, so the value never becomes part of the
SQL text and nothing has to escape correctly for it to be safe. The escaping is
what stands behind the literal path `objectOp` takes anyway.

A driver supplies its own dialect by subclassing and returning it from
`TomDataSource.sqlDialect`; `MariadbSqlDialect` inherits the standard generation
unchanged — its one override is on the *reading* side, below.
`PostgresSqlDialect` overrides the fragments PostgreSQL spells differently: a
string literal whose backslash stays single (`standard_conforming_strings`), a
truth value as `1`/`0` but a constant predicate as `TRUE`/`FALSE`
(`truthPredicate`), a regular-expression match as `~`, and the DDL and
conflicting writes described under
[One declaration, every database](#one-declaration-every-database).

There is no dialect registry to register it in, and deliberately so. Reflection
resolves one thing by data-source type name: the *driver*
([`@TomDatasourceDriver`](#data-sources-and-drivers)). A driver arrives knowing
its dialect, so a second lookup keyed by the same string could only restate — or
contradict — what `sqlDialect` already returns. Everything that renders SQL
therefore asks the data source, and a dialect for another database ships as part
of that database's driver.

### A `LIKE` pattern is a language, not a value

Every other predicate compares its right-hand operand as a value. `LIKE` reads
it as a *pattern*: `%` matches any run of characters and `_` any single one,
wherever they appear — including inside a value the caller bound. So a search
box wired straight through binds the user's typing as a pattern, and
`note LIKE :p` with `p` bound to `%50%%` returns every note containing `50`
followed by anything rather than the ones mentioning `50%`.

Binding does not prevent that and is not meant to. `p(name)` makes the value
*safe* — it never becomes part of the SQL text — and a wildcard inside a pattern
is not unsafe; it is the pattern working as specified. The two questions are
different, and only the caller knows the answer to the second: is this text a
pattern, or something to be matched literally?

So the wildcards stay the caller's to place, and `escapeLikePattern` escapes
what goes between them:

```dart
params['p'] = '%${dialect.escapeLikePattern(searchBox.text)}%';
```

It escapes `%`, `_` and `likeEscapeCharacter` itself — that one first, or a
pattern already containing an escape would consume the one being added. `like`
and `notLike` render an explicit `ESCAPE` clause naming the same character, read
from the same property, so a dialect that needs a different one overrides
`likeEscapeCharacter` alone and the two stay consistent by construction.

The clause is written **always**, not only when something was escaped. Standard
SQL defines no default escape character for `LIKE`, so without it whether
`escapeLikePattern`'s output works would be a property of the driver rather than
of this rendering — and it does work on MariaDB, whose default escape is a
backslash. That is exactly the shape in which a dependency on one driver's
undocumented default survives being noticed, so the rendering states it.

### Subqueries

Three members render a subquery and the two predicates that test one. Each takes
fragments already rendered, so the operator nodes decide what goes in and the
dialect only how it is spelled:

| Member | Renders |
| --- | --- |
| `subquery(projection, tables, conditions)` | `SELECT <projection> FROM <tables, comma-joined> WHERE (<c1>) AND (<c2>) …` — no `WHERE` when `conditions` is empty |
| `exists(subquery)` | `EXISTS (<subquery>)` |
| `inSubquery(operand, subquery)` | `<operand> IN (<subquery>)` |

Every condition is parenthesised on its own, so an `OR` inside one cannot bind
across the `AND` that joins it to the next — a subquery's own predicate and the
live-row test a soft-deleted entity adds stay two conditions. The forms are
standard SQL, and `MariadbSqlDialect` and `PostgresSqlDialect` inherit them
unchanged. The nodes that call them, `TomSubquery`, `TomExists` and
`TomInSubquery`, are object persistence's: see
[object_persistence.md](object_persistence.md#subqueries).

### Upserting in one statement

`upsert(table, values, {conflictKey, updateColumns, keyColumn})` renders one
statement that inserts a row into `table` or, when a row with the same
`conflictKey` values exists, overwrites that row's `updateColumns` with the
values `values` supplies — an insert-or-update with no read before it, so two
writers racing for the same key cannot both insert. `values` maps each column to
its rendered value, usually a placeholder:

```dart
dialect.upsert(
  'tom_user_preference',
  {'principal_id': ':principalId', 'preference_key': ':key', 'value_json': ':value'},
  conflictKey: ['principal_id', 'preference_key'],
  updateColumns: ['value_json'],
  keyColumn: 'id',
);
```

| Dialect | Renders |
| --- | --- |
| `TomStandardSqlDialect` (MariaDB) | `INSERT INTO t (…) VALUES (…) ON DUPLICATE KEY UPDATE c = VALUES(c), …, id = LAST_INSERT_ID(id)` |
| `PostgresSqlDialect` | `INSERT INTO t (…) VALUES (…) ON CONFLICT (<conflictKey>) DO UPDATE SET c = EXCLUDED.c, … RETURNING id` — `DO NOTHING` when `updateColumns` is empty |

With `keyColumn` the statement reports that column of the row it wrote —
inserted or updated — as its generated id: MariaDB through
`<key> = LAST_INSERT_ID(<key>)` in the update, PostgreSQL through `RETURNING`.

MariaDB's `ON DUPLICATE KEY UPDATE` reacts to a collision on *any* unique key of
the table, where PostgreSQL's `ON CONFLICT` names `conflictKey`; a table whose
only unique keys are its primary key and `conflictKey` — the shape a
surrogate-keyed row with one business key has — behaves the same on both. The
repository's `upsert` and `saveByKey` are built on it
([object_persistence.md](object_persistence.md#upserting-by-a-unique-key)).

## Classifying Column Types

The dialect has a second job that renders no SQL at all: reading a column type
*in*. `typeFamily(String sqlType)` reduces DDL text — `VARCHAR(255)`, `BIGINT
UNSIGNED`, `DECIMAL(10,2)` — to one of the coarse `TomSqlTypeFamily` values
(`integer`, `decimal`, `text`, `boolean`, `dateTime`, `date`, `time`, `binary`,
`unknown`).

It lives on the dialect because type *names* are dialect-specific in the same
way SQL fragments are, and it exists because a Dart type and a SQL type name
cannot be compared directly. [Schema
Convergence](db_migration.md#schema-convergence) tells the other half of this
story: the schema-convergence checks build a dialect-neutral `TomSchemaModel`
from each side — the reflected `@TomDbColumn` declarations, and the DDL replayed
out of the migration chain — and the only way those two meet is by reducing both
to a family. Every type comparison in that check is a `typeFamily` call.

```dart
final d = MariadbSqlDialect();
d.typeFamily('VARCHAR(255)');      // text
d.typeFamily('DECIMAL(10,2)');     // decimal
d.typeFamily('TINYINT(1)');        // boolean   ← the MariaDB override
d.typeFamily('TINYINT');           // integer
d.typeFamily('GEOGRAPHY');         // unknown  ← no opinion, not a guess
```

Two deliberate limits:

- **The base word decides.** Parenthesised arguments and trailing attributes are
  ignored, because no width, precision, signedness or default is expressible on
  the Dart side, so there is nothing to compare them against. Representing them
  would produce divergences no entity declaration could ever resolve.
- **An unrecognised type yields `unknown`, never a guess.** The convergence
  check reads `unknown` as "no opinion" and stays silent. A guess would report a
  divergence it could not justify, and a false alarm in a check that gates
  startup is worse than a gap in it.

A dialect whose database spells types differently overrides `typeFamily`,
recognises only its own special cases, and delegates the rest:

```dart
@override
TomSqlTypeFamily typeFamily(String sqlType) {
  if (baseTypeName(sqlType) == 'TINYINT') {
    final arguments = typeArguments(sqlType);
    if (arguments.length == 1 && arguments.first == '1') {
      return TomSqlTypeFamily.boolean;
    }
  }
  return super.typeFamily(sqlType);
}
```

That is `MariadbSqlDialect` in full. MariaDB has no distinct boolean storage —
`BOOLEAN` is a synonym for `TINYINT(1)`, and that is how a `bool` entity field
reaches DDL — so calling it an integer would report every boolean column of
every migration as a divergence. Only the exact `(1)` display width is boolean;
a plain `TINYINT` or a `TINYINT(4)` really is a small integer.
`PostgresSqlDialect` adds PostgreSQL's own names the same way — the sized `INT`
aliases and the serials as integers, the sized `FLOAT` aliases as decimals, `BYTEA` as
binary, `TIMESTAMPTZ` and `TIMETZ` as a date-time and a time, `JSONB`/`CITEXT`/
`BPCHAR` as text — and leaves `SMALLINT`, the type a canonical `TINYINT(1)`
becomes there, an integer, which the convergence check's `integer` ↔ `boolean`
tolerance accepts.

`baseTypeName` and `typeArguments` are public for exactly this: the override
needs the same tokenisation the base class uses, and restating it would let the
two drift. Delegating the rest to `super` matters for the same reason — a type
name added to the standard list must reach every subclass without being copied
into it.

## Aggregate Fragments

Grouped queries are assembled in the object-persistence module, but every SQL
character they emit comes from four dialect methods and one enum here — so a
database that spells any of it differently overrides a method rather than
forking the query builder:

| Member | Renders |
| --- | --- |
| `TomAggregateFunction` | the vocabulary: `count`, `sum`, `avg`, `min`, `max`; `sqlName` is the upper-cased member name |
| `aggregate(fn, operand, {distinct})` | `COUNT(*)` when `operand` is `null`, else `SUM(t.c)` / `COUNT(DISTINCT t.c)` |
| `aliased(expression, alias)` | `<expression> AS <alias>` — the projection form that names a result column |
| `groupByClause(columnExprs)` | ` GROUP BY a, b`, or `""` for an empty list (an aggregate over the whole result set groups by nothing) |
| `havingClause(predicate)` | ` HAVING <predicate>`, or `""` when there is none |

```dart
final d = TomStandardSqlDialect();
d.aggregate(TomAggregateFunction.count, null);                    // COUNT(*)
d.aggregate(TomAggregateFunction.count, 't.c', distinct: true);   // COUNT(DISTINCT t.c)
d.aliased('COUNT(*)', 'n');                                       // COUNT(*) AS n
d.groupByClause(['t.status']);                                    // ' GROUP BY t.status'
d.havingClause('COUNT(*) > 2');                                   // ' HAVING COUNT(*) > 2'
```

The enum exists so the set of functions a dialect must handle is declared in one
place: an override switches on it and the compiler reports every site when a
member is added. `distinct` is meaningless for `COUNT(*)` — there is no
expression to de-duplicate — and is ignored there.

`groupByClause` and `havingClause` stay separate methods, and the `WHERE` and
`HAVING` predicates travel separately all the way down to them, because the two
filter different things: `WHERE` removes rows before aggregation, `HAVING`
removes groups after it. ANDing them upstream would change the meaning of both.

## Query Objects

A query is built over a set of entity `types` and renders to SQL via
`generateQuery(dialect)`. The generated forms wrap a `TomOperator<TomDbBool>`
predicate with shaping options (`distinct`, `sort`, `top`, `offset`):

| Class | Renders |
| --- | --- |
| `TomSelect` | `SELECT … FROM … WHERE <predicate> [ORDER BY …] [LIMIT n [OFFSET m]]` |
| `TomCount` | `SELECT COUNT(*) AS count FROM … WHERE <predicate>` |
| `TomDelete` | `DELETE FROM <first table> WHERE <predicate> [ORDER BY …] [LIMIT n]` |
| `TomUpdate` | `UPDATE <first table> SET <column> = <operand>, … WHERE <predicate>` — what a repository renders a soft delete and a restore as ([Soft delete](object_persistence.md#soft-delete)) |
| `TomLiteralSelect` | a raw, hand-written SQL string with explicit parameters |

### What a statement reports about itself

Besides rendering, a query answers two questions about its own text:
`getParameters(dialect)` names the values it binds, and `getFields(dialect)` the
columns it references. The generated forms answer both by walking their
predicate — the operator tree *is* the statement, so reading it off is exact.

`TomLiteralSelect` cannot. Its SQL is a string nothing here parses, so the
caller declares the parameters and there is nothing to declare the fields from:

| Form | `getParameters` | `getFields` |
| --- | --- | --- |
| `TomSelect` / `TomCount` / `TomDelete` | from the predicate | from the predicate |
| `TomLiteralSelect` | the declared list | always empty — *unknown* |

The empty set is the honest answer, but it is not the same answer the base class
gives. A statement referencing no columns reports empty because that is true; a
literal select reports empty because it *cannot say*, and its text may well
reference several columns. Anything that acts on `getFields` — choosing a
projection, auditing a statement, gating access — has to decide which of the two
it is looking at, and must not read an empty set from a literal query as
permission. The access gate over grouped queries deliberately reads
`TomGroupedSelect.referencedColumns` instead, a member no statement can answer
vacuously.

### Ordering and the row window

`sort` is an *ordered list* of `TomSortField` — a field name and its own
`TomSortDirection` — rather than a field list plus one shared flag, because
`ORDER BY priority DESC, due_date ASC` cannot be expressed by a direction that
every column has to agree on. The older two-argument form is still accepted at
the constructor (`orderBy:` + `ascending:`) by every form that sorts at all, and
maps onto the list, so existing call sites and generated reflection code keep
working; internally there is only `sort`.

`top` caps the rows and `offset` skips them, rendering as `LIMIT n` or
`LIMIT n OFFSET m`. Two windows are rejected at construction rather than
rendered:

- a negative bound has no meaning; and
- an `offset` without a `top` is *unrepresentable* — the MariaDB grammar is
  `LIMIT n [OFFSET m]`, so there is no bare `OFFSET`, and emitting the statement
  anyway would silently ignore the skip.

Which of the options a form takes is decided by its result, not by the SQL
grammar, and each form takes only the ones that mean something:

| Form | `distinct` | `sort` | `top` | `offset` |
| --- | --- | --- | --- | --- |
| `TomSelect` / `TomGroupedSelect` | ✓ | ✓ | ✓ | ✓ |
| `TomDelete` | ✓ | ✓ | ✓ | — |
| `TomCount` | ✓ | — | — | — |

`TomDelete` has no `offset` because MariaDB's single-table `DELETE … LIMIT n`
has no `OFFSET` form at all; it keeps `sort` and `top` because
`DELETE … ORDER BY x LIMIT n` picks *which* rows go.

`TomCount` takes none of the three. Its statement returns exactly one row, so a
`LIMIT` would cap what is *returned* rather than what is counted — `top: 5`
would count the whole filtered set and then cap nothing — and an `ORDER BY`
would have a single row to order. The total of a filtered set likewise does not
depend on which page of it the caller is reading. The parameters are absent from
the constructor rather than accepted and ignored, and the query-sentence grammar
matches: `count first 5 …` and `count … order by x` are rejected, not silently
counted whole.

#### Sort terms name columns, not Dart fields

A sort term may be *written* with either name — the column lookup matches the
column name and the declared Dart field name alike — but only the column name is
valid SQL. Every form that renders an `ORDER BY` therefore puts its terms
through `TomGeneratedQuery.resolveSortColumns` first, which substitutes the
column and carries each term's direction over unchanged. Without it, an entity
whose two spellings differ (`DateTime? createdAt` mapped to `created_at`) would
render a column that does not exist.

The lookup is also the guard on the statement text. Sort names routinely arrive
from outside — an HTTP `sort=` parameter, a query sentence — and an `ORDER BY`
cannot bind them as parameters, so resolving them is what makes an unknown name
throw instead of being interpolated verbatim.

The rendering differs by form, the lookup does not:

| Form | Renders terms as | Because |
| --- | --- | --- |
| `TomSelect` | `table.column` | may span tables, so it qualifies |
| `TomDelete` | `column` | MariaDB's `DELETE` is single-table |
| `TomGroupedSelect` | the projection alias, *unresolved* | see below |

`TomGroupedSelect` is the deliberate exception. A grouped result orders over
what it *projects*: an aggregate alias (`AS total`) has no column, and a group
column is projected `AS <declaredName>`, so the alias is the name in scope.
Resolving those to column names would break both. Its guard is a different one —
a term the query does not project is refused
(`grouped_query.select.order_by_not_projected`) rather than interpolated.

`TomLiteralSelect` renders its own text and so resolves nothing; a caller
appending an `ORDER BY` to one must call `resolveSortColumns` itself, as
`CrudRepository.findAll` does for its windowed `SELECT *`.

`TomLiteralSelect` is the escape hatch for statements the generated queries
cannot express; its `types` still drive result-row mapping.

A fifth generated form, `TomGroupedSelect`, is declared in the
object-persistence module because it is built from that module's aggregate
nodes; it renders `SELECT <group columns + aggregates> FROM … WHERE …
GROUP BY … [HAVING …]` out of the [aggregate fragments](#aggregate-fragments)
above. It is the one query whose rows are not entities, so a driver treats it
specially — see [Reading rows](#reading-rows).

## Finding Placeholders in Quoted SQL

The dialect renders a bound parameter as `:name` (`TomStandardSqlDialect.p`) and
inlines a string literal with its own escaping (`text` doubles single quotes,
and backslashes too in MariaDB's dialect). Two consumers then have to find those
placeholders again in the finished text: a SQL driver rewrites each one to a
positional slot — `?` for MariaDB, `$1`, `$2`, … for PostgreSQL — and the CRUD
repository extracts their names to bind a raw statement.

Finding them by regular expression looks obvious and is wrong, because a regex
has no notion of string-literal context. In

```sql
WHERE a = 'x:y' AND b = :p
```

`:y` is four characters inside a value, not a bind — but `:([A-Za-z_]\w*)` sees
two placeholders. The datasource then emits two `?` and reports two names, so
every positional slot from that point on is bound to the wrong value. That was a
real defect, and it was two defects, because both consumers carried their
own copy of the same regex.

`SqlPlaceholderScan` is the one implementation they now share. It walks the SQL
a character at a time, copies the contents of a quoted span verbatim, and
recognises `:name` only in ordinary text:

```dart
SqlPlaceholderScan.toPositional("WHERE a = 'x:y' AND b = :p");
// ("WHERE a = 'x:y' AND b = ?", ['p'])

SqlPlaceholderScan.extractNames('WHERE a = :first OR b = :second');
// ['first', 'second']
```

`toPositional` returns the rewritten SQL together with the names in the exact
left-to-right order the slots appear — repeats included, because a repeated
name is a repeated slot and the driver binds by position. `extractNames` is the
same walk with the rewrite discarded. A `::` is copied as it stands and never
read as a placeholder, because in PostgreSQL it is a cast (`created::date`).

Two named arguments adapt the walk to a driver. `slot` renders the placeholder
for the slot at a 0-based index — `?` when it is omitted; the PostgreSQL driver
passes `(i) => '\$${i + 1}'`. `backslashEscapes` (default `true`) says whether a
backslash escapes the next character inside a string literal:

```dart
SqlPlaceholderScan.toPositional(
  r"WHERE path = 'C:\' AND id = :id",
  slot: (i) => '\$${i + 1}',
  backslashEscapes: false,
);
// (r"WHERE path = 'C:\' AND id = $1", ['id'])
```

Comments are skipped too: a `-- …` line comment to the end of its line, and a
`/* … */` block comment, are copied as they stand, so a migration's kind
declaration `-- tom:expand` (or any `:word` in a comment) is never read as a
placeholder — PostgreSQL would otherwise ask for a parameter whose type it
cannot determine.

Three quoting forms are skipped, each with the escape rule its delimiter
actually uses:

| Span | Escapes |
| --- | --- |
| `'…'` and `"…"` (string literals) | a doubled delimiter (`''`, `""`) is an escaped delimiter that keeps the scan inside the literal; a backslash escapes the next character too when `backslashEscapes` is set (MariaDB's default mode) — PostgreSQL reads `'\'` as a literal backslash, and the quote after it closes the literal |
| `` `…` `` (identifiers) | a doubled backtick only — MySQL/MariaDB identifiers have **no** backslash escaping, so a backslash there is an ordinary character |

Getting the backtick rule wrong would not break generated SQL: a generated
identifier is a Dart field name and never contains a colon. It is a robustness
guard for hand-written and future statements, and it is cheap precisely
because the walk already exists.

## Data Sources and Drivers

`TomDataSource` is the abstract contract a database driver implements: its
`sqlDialect`, lifecycle (`initialize` / `close` / `isOperational`), and
execution surface (`prepareStatement`, `executeCommand` for writes returning an
affected-row count, `executeQuery` for reads). It is a
`TomTransactionParticipant`, and a SQL data source (`TomSqlDatasource`) enlists
itself in the running transaction on the first statement it issues inside one (see
[transactions](transactions.md)).

A driver registers by annotating its class with `@TomDatasourceDriver("<type>")`
and `@tomReflector`. `TomDataSource.createDatasourceOf(type)` discovers drivers
by scanning reflection metadata on first use and returns a fresh instance.
Both steps refuse a registry they cannot trust, with a
`TomDatasourceInitException`:

| Key | Raised when |
| --- | --- |
| `tom_datasource.initialize_datasource_types.duplicate_driver` | two driver classes claim the same `<type>` |
| `tom_datasource.initialize_datasource_types.driver_instantiation_failed` | the scan cannot construct an annotated driver class |
| `tom_datasource.initialize_datasource_types.invalid_driver_not_implementing_datasource` | an annotated class is not a `TomDataSource` |
| `tom_datasource.create_datasource_of.no_driver_found` | `createDatasourceOf` is asked for a type no driver registered |
| `tom_datasource.create_datasource_of.driver_instantiation_failed` | the registered driver class fails to construct |
| `tom_datasource.create_datasource_of.invalid_driver_not_implementing_datasource` | what it constructed is not a `TomDataSource` |

`TomDataSourceInfo` is the process-wide registry of *named, configured* data
sources. `initializeDatasourceInfo(config)` builds an entry per map-valued
configuration key and opens each data source; `getDataSourceInfo(name)` looks one
up; `closeAll()` shuts them down. A `delegateTo` setting aliases one name onto
another already-registered data source instead of opening a second one, so the
two names share its pool:

```dart
await TomDataSourceInfo.initializeDatasourceInfo({
  'main': {'type': 'mariadb', 'host': 'db', 'port': 3306, 'username': 'app', 'password': '…', 'databaseName': 'app'},
  'reporting': {'delegateTo': 'main'},
});
final ds = TomDataSourceInfo.getDataSourceInfo('main')!.datasource;
```

A block names either a `type` or a `delegateTo`; one with neither is
`tom_datasource_info.initialize.no_type_specified`. A delegate is resolved
against the entries already registered, so it must come after the block it
names — otherwise it is `tom_datasource_info.initialize.delegate_not_found`.
Reading `datasource` from an entry that was never initialised throws
`tom_datasource_info.get_datasource.datasource_is_null` rather than answering
`null`, and `isOperational` answers `false`.

### Every settings key has to bind

`type` and `delegateTo` are the registry's own — `type` selects the driver,
`delegateTo` makes the entry an alias — and neither is a field of any driver.
They are **removed** from the block before it reaches the driver, so a driver is
handed only what is addressed to it.

Everything that remains has to name a field the configured driver declares. A
key that names none fails the start-up with a `TomDatasourceInitException`
carrying `tom_datasource_info.initialize.unknown_setting`, whose `parameters`
give the data source under `datasource` and the offending keys under `keys`:

```text
Datasource 'app_db' (type 'mariadb') is configured with a setting 'database'
that names no field of MariaDbDatasource. Check the spelling in the datasource
configuration for 'app_db'.
```

Both halves of that message are load-bearing: the key is what to fix, and the
data-source name is which block to open. Every offending key is listed, so a
block with two typos in it takes one restart to correct rather than two.

The check is the registry's rather than each driver's, which is what puts the
data-source name in the message — a driver never learns the name it was
configured under — and what makes the guarantee hold for a driver the framework
never saw. The field set is read off *that* driver through reflection, so a
deployment's own driver is checked against its own settings, not against
MariaDB's.

Bind-time tolerance is right on the wire, where the sender may be newer than the
receiver, and the shared `tomReflectionInfo` still provides it. It is wrong for
a file the operator wrote against a driver whose field set is fixed and shipped:
absorbed, a misspelling surfaces much later as a connection error that names
neither the schema nor the credentials the driver was never given, and never
mentions the key that caused it.

### Routing per tenant

The registry answers by name, and in a multi-tenant deployment the answer
depends on the tenant in context. `TomDataSourceInfo.router` is the seam: a
function from a registered data source to the one the current tenant's data
lives in. The `tenancy` module installs it (`TomTenancy.install`); this module
declares it, so it does not depend on tenancy.

| Lookup | Answer |
| --- | --- |
| `TomDataSourceInfo.getDataSourceInfo(name)` | The registered data source **as the current tenant reaches it** — its schema or its database under schema or database isolation, the registered one otherwise. `null` when nothing is registered under `name`. |
| `TomDataSourceInfo.route(info)` | `info` as the current tenant reaches it — `router(info)`, or `info` itself when no router is installed. |
| `TomDataSourceInfo.getBaseDataSourceInfo(name)` | The registered data source itself, unrouted, whatever tenant is in context. |

A repository resolves its data source through `route` on every call, so one
repository serves every tenant. A framework store — the job queue, the leases,
the invalidation log — is built once over a data source and keeps it, which is
what keeps the framework's tables deployment-wide. The job queue's write inside
a transaction is the one place a framework store uses the tenant's connection:
it addresses its own table there by a schema-qualified name (see
[Reaching another schema of the same server](#reaching-another-schema-of-the-same-server)). With no router installed,
`getDataSourceInfo` and `getBaseDataSourceInfo` answer the same. See
[tenancy.md](tenancy.md#how-a-data-source-is-routed) for the routing rules.

### Reaching another schema of the same server

Under schema isolation the data source a tenant is routed to and the registered
one it was derived from are two data sources on one server. A statement on
either's connection can reach the other's tables by naming them with the
schema they live in. `TomSqlDatasource` answers both questions that takes:

| Member | Answer |
| --- | --- |
| `schemaName` | The schema this data source's unqualified table names resolve in: `databaseName` on MariaDB (`MariaDbDatasource`), the `schema` setting on PostgreSQL (`PostgresDatasource`), or `public` when that is empty. |
| `canQualify(other)` | Whether a statement on one of this data source's connections can reach a table of `other` by its qualified name: the same driver, `host`, `port` and `username` — on PostgreSQL also the same `databaseName`, because a PostgreSQL connection reaches another schema of its database, never another database. |
| `qualify(table)` | `table` qualified with this data source's `schemaName`, the schema quoted by the dialect (`sqlDialect.quoteIdentifier`): `` `tenant_base`.tom_job_run `` on MariaDB, `"public".tom_job_run` on PostgreSQL. |

`TomSqlJobStore` is the caller: inside a transaction of a tenant routed to a
data source that `canQualify` the store's own, it writes and reads the queue on
the tenant's data source as `store.qualify(table)`, so the row joins the
tenant's transaction branch and still lands in the base table — see
[scheduling.md](scheduling.md#queueing-in-a-transaction). Database isolation on
another server fails `canQualify`, and the store keeps its own connection.

### What one execution reports

A `TomPreparedStatement` is run two ways. `execute(params)` returns the mapped
rows and nothing else. `run(params)` returns a `TomStatementOutcome` carrying
everything that one execution reported:

| Member | Type | What it is |
| --- | --- | --- |
| `rows` | `List<T>` | The mapped result rows; empty for a statement that returns none. |
| `affectedRows` | `int` | The rows the execution changed — the count an `UPDATE` or `DELETE` reports, `0` for one that changed nothing. MariaDB counts rows *changed*, not matched, so an `UPDATE` writing the values already present reports `0`. |
| `generatedId` | `int?` | The auto-increment / identity key the execution produced, or `null` when it produced none. On PostgreSQL, the single integer an `INSERT … RETURNING` answered (see below). |

The outcome is returned **by the execution it describes** rather than kept on
the statement, because a statement is shared. A repository prepares each of its
statements once for the life of the process and runs it from every request at
once, so state on the handle would belong to whichever execution finished last:
two saves overlapping on one handle would each read the other's count or key.
For a versioned update that is not a cosmetic slip — a refused save that read
"one row changed" from somebody else's update would report success (see
[Optimistic Locking](object_persistence.md#optimistic-locking)).

The layers above act on each member. `TomSqlDatasourceRepository.save` takes a
freshly inserted row's surrogate key from `generatedId`, and refuses the insert
by name (`crud_repository.save.no_generated_key`) when there is none rather than
store a row under a key that is not its own; the delete methods return
`affectedRows` as *the* number of rows removed; and a versioned update or
`delete(entity)` reads `0` there as a conflict.

`generatedId` has to come from the driver, read from the insert's own result. A
follow-up `SELECT LAST_INSERT_ID()` from any layer above reads the *session's*
last value and answers `0` on another connection, and only the driver knows which
connection the insert ran on. `TomSqlPreparedStatement.run` reads all three from
the one result its execution produced — including on the retry after a lost
connection. The MariaDB driver maps the client's `0` ("no generated key") to
`null`, since a real `AUTO_INCREMENT` value is never `0`
(`MariadbPreparedStatement.normalizeGeneratedId`). PostgreSQL has no last-insert
id, so the key is asked for in the statement itself: the dialect's
`returningKey(insert, keyColumn)` appends `RETURNING keyColumn` (and leaves the
insert unchanged on MariaDB), and the PostgreSQL driver reports the one integer
an `INSERT … RETURNING` of one row and one column answered as the generated id.
The repository's insert goes through `returningKey` for an entity with a single
surrogate key, so `save` reads the key the same way on both.

## When a Write Fails

A write that throws has two very different meanings, and the exception does not
say which one it is.

If the **server answered** — "duplicate key", "deadlock, transaction rolled
back", "syntax error" — the statement definitively did not take effect, and the
caller may treat the failure as a clean no-op. If the **connection** failed, the
caller learned nothing: the statement may have been received, executed and
committed, with only the acknowledgement lost. The write may well have happened.

For most statements the distinction does not matter, because the caller retries
or gives up either way. It matters wherever the affected-row count **is** the
answer to a question — an exclusive claim, a compare-and-set takeover — because
there "the write failed" and "I did not get it" become two different statements,
and conflating them hands ownership to a node that believes it owns nothing.

`classifySqlFailure(Object? error)` answers the question as a
`TomSqlFailureMode`:

| Value | Meaning | What a caller does with it |
| --- | --- | --- |
| `definite` | The server answered with an error; the statement did not take effect | Treat it as a clean no-op — rethrow, retry, or report, whichever the operation calls for |
| `ambiguous` | The failure was on the way to or from the server; the write may have been applied | Do not assume. Re-read the state and believe what it says |

### Why the test recognises the *definite* side

The obvious implementation is a list of transport failures — socket closed,
broken pipe, TLS reset, timeout — treated as ambiguous, everything else as
definite. That list is open-ended: it grows with every driver, proxy, container
runtime and platform, and each omission is a silent correctness bug that only
appears under a network fault.

The other side is closed and recognisable. "The server sent back an error" is
exactly one thing per driver — a `MySQLServerException` from MariaDB, a
`ServerException` from PostgreSQL, each carrying the server's own error code —
and it is the only case in which the outcome is known. So the test is
inverted: **definite when the server answered, ambiguous otherwise.** Every
unrecognised failure, including one from a driver that did not exist when this
was written, lands on the safe side by default rather than by enumeration.

The asymmetry of the costs is what makes that the right default. Deciding
`ambiguous` when the truth was `definite` costs one extra `SELECT` that finds
nothing changed. Deciding `definite` when the truth was `ambiguous` is the bug
the classifier exists to prevent.

### Walking the chain

`classifySqlFailure` does not inspect the exception it is handed — it walks the
`rootException` chain, because the data source wraps driver failures — a failed
`executeQuery` as `error.failed-to-execute.exception`, a failed
`executeCommand` as `error.result_processing.executecommand_failed` — and the
server's exception is typically a link or two down inside the driver's
`TomSqlDatasourceException` subtype. The walk is bounded (8 links) so a cyclic or
pathologically nested chain cannot spin; wrapping is two links deep in practice.

`sqlFailureCauses(Object? error)` exposes that same walk — `error` and every
`rootException` beneath it, outermost first. It is public because a caller that
has decided a failure is ambiguous usually wants to log *what* it was, and the
driver exception worth naming is several wrappers down.

The scheduler's job store is the module that needs all of this; see
[`scheduling.md`](scheduling.md#when-the-answer-to-a-claim-is-lost) for the
claim path that consumes it.

### Deciding whether to retry

`isLostConnectionFailure(Object? error, {required bool connected})` answers a
neighbouring but distinct question: not *did the write happen*, but *is there
any point trying again*. Both drivers answer `TomSqlDatasource.isLostConnection`
with it, and `TomSqlPreparedStatement.run` uses that for its one retry on another
connection.

It is `true` when both halves hold:

| Half | Reads | Why it is needed |
| --- | --- | --- |
| `!connected` | The driver's own record of whether the connection the statement ran on is up (`MySQLConnection.connected`, PostgreSQL's `Connection.isOpen`), at the moment the failure was caught | The exception alone cannot say. The MariaDB client reports a link it knows is gone as a bare `MySQLClientException` carrying no error code, and raises that *same type* for a protocol desync, a second `BEGIN` and a failed handshake — so the type would retry failures a second attempt cannot fix. Every "connection closed" the client throws sits behind its own `!connected` guard, so the flag recognises exactly those. |
| `classifySqlFailure(error) == ambiguous` | The `rootException` chain | A server exception anywhere beneath means the server received the statement and rejected it. That verdict stands however the link looks afterwards, and retrying would re-run a statement the server has already judged — for a write, one whose effect is unknown. |

Neither half is matched against message text. Binding a retry to the wording of
a third-party `toString` makes the driver's behaviour change on a dependency
bump, silently and with no compile error.

Because the type returned *is* the signal — `run` catches
`TomSqlConnectionLostException` (the driver's subtype, keyed
`error.failed-to-execute.connection_closed`) and nothing else, while every other
failure is the driver's `TomSqlDatasourceException` subtype keyed
`error.failed-to-execute.exception` — both branches attach the driver exception
as `rootException`. Without it the chain ends
at this layer and `classifySqlFailure` can never reach the server's own verdict.

The retry happens only **outside a transaction**. There the lost connection is
discarded, the pool lends a working one, and the statement runs again on it. A
statement inside a transaction has nothing to retry on: the transaction lived on
the connection that was lost, and running the statement on another would run it
outside the transaction it belongs to. So inside one the failure is the
driver's `TomSqlDatasourceException` subtype keyed
`error.failed-to-execute.transaction_connection_lost`, carrying the
`connection_closed` exception as its `rootException`, and the transaction is
concluded by its owner as any failed transaction is.

## The Connection Pool

A connection carries one transaction at a time: every statement on it between
`START TRANSACTION` and `COMMIT` belongs to that transaction, whoever issued
it. So a data source serves concurrent transactions only by giving each one a
connection of its own. `TomConnectionPool<C>` is where those connections come
from: it lends one per caller, up to a bound, and takes it back for reuse.

The pool knows nothing about any database. A driver supplies a
`TomConnectionFactory<C>` for its own connection type and decides what a lease
is held for:

| Factory member | What the pool uses it for |
| --- | --- |
| `open()` | Opening a connection when none is idle and there is room. A failure propagates to the `acquire` that needed it, and frees the slot it had reserved |
| `close(connection)` | Retiring a connection. Called once per connection; a failure is the driver's to log and never reaches the pool's caller |
| `isUsable(connection)` | The driver's own record of whether the link is up, asked without a round trip before a connection is lent and when it is handed back |
| `validate(connection)` | Asking the server whether the connection still works (a `SELECT 1`), for a connection that sat idle past `validateAfterIdle` |

`acquire()` lends a connection and `release(connection)` takes it back. A
released connection goes to the caller that has waited longest, so a later
caller cannot overtake an earlier one; with nobody waiting it joins the idle
connections, and the most recently released idle connection is lent first, so
the rest age out. Releasing a connection the pool did not lend is a
bookkeeping bug in the caller and throws `StateError`. `release(connection,
discard: true)` closes the connection instead of keeping it.

`TomConnectionPoolSettings` sizes the pool and decides when a connection is
retired. The defaults are those common to JDBC pools, HikariCP among them:

| Setting | Default | Meaning |
| --- | --- | --- |
| `maxSize` | `10` | The most connections open at once, lent or idle. At least 1 |
| `minIdle` | `0` | Idle connections kept open past the idle timeout, and refilled in the background when a connection is discarded on its return. At most `maxSize`; `0` opens connections only when they are asked for |
| `acquireTimeout` | 30 s | How long `acquire` waits when all `maxSize` connections are lent |
| `idleTimeout` | 10 min | How long a connection may sit idle before it is closed, while more than `minIdle` are idle |
| `maxLifetime` | 30 min | How long a connection is used at all before it is replaced, bounding what a long-lived session accumulates and staying clear of the server's own idle disconnect |
| `validateAfterIdle` | 30 s | A connection idle longer than this is validated before it is lent, and replaced if the check fails; a shorter idle period is trusted |

The pool calls `validate()` on its settings when it is built, and settings it
cannot use — `maxSize` below 1, `minIdle` outside `0..maxSize`, a timeout that
is not positive, a negative `validateAfterIdle` — are refused with
`error.datasource.pool.invalid_settings`, its `fault` parameter naming which.

**Retirement is lazy.** A connection past its idle timeout or its lifetime is
closed the next time the pool is used — on an `acquire` or a `release` — not by
a timer. A pool with no traffic closes its idle connections when traffic
resumes. A timer would keep a process that never closes its data source from
exiting. A connection that is no longer usable or past its lifetime is closed
when it is handed back, and one found that way among the idle connections is
skipped and closed rather than lent.

**Waiting is bounded.** With every connection lent, `acquire` waits in line.
When a connection is released it is handed straight to the first waiter; when
one is discarded, or an open fails, the first waiter is woken to try again with
the slot that freed up. A waiter still without a connection after
`acquireTimeout` fails with `error.datasource.pool.acquire_timeout`, carrying
`maxSize` and `timeoutMs`.

**Closing** closes the idle connections at once and every lent one when it is
handed back, and fails every waiter with `error.datasource.pool.closed`; an
`acquire` after `close` is refused with the same key. Closing twice does
nothing.

Every refusal is a `TomConnectionPoolException`, a `TomServerException` raised
with `clientThrow: false`: the condition is the server's, and its key is what an
operator matches on. `size`, `lentCount`, `idleCount`, `waitingCount`,
`connections`, `idleConnections`, `isLent(connection)` and `isClosed` describe
the pool's state, and `toString` summarises it.

**Every SQL data source reports its pool and its statements as metrics.**
`TomSqlDatasource` records the wait for a connection
(`tom_db_pool_acquire_duration_seconds`), the acquires that failed
(`tom_db_pool_acquire_failures`), each statement's duration on its connection by
operation (`tom_db_statement_duration_seconds`), the statements that threw
(`tom_db_statement_errors`), and — while it is open — the pool's connections by
state (`tom_db_pool_connections`: `idle`, `in_use`, `waiting`, `max`). Every
series is labelled `datasource` with `registeredName`, the name
`TomDataSourceInfo.initialize` records through `registerAs`; a tenant's own pool
is `<base>@<tenant>`, so each tenant pool's usage is visible on its own. The
series names are the constants `tomDbStatementDurationMetric`,
`tomDbStatementErrorsMetric`, `tomDbPoolConnectionsMetric`,
`tomDbPoolAcquireDurationMetric` and `tomDbPoolAcquireFailuresMetric`. See
[metrics.md](metrics.md#data-sources).

### Connection budgets

Each pool bounds itself; a `TomConnectionBudget` bounds several pools
together. It is built with a name and `maxTotal`, and every pool constructed
with it (`TomConnectionPool(factory, budget: budget)`) draws on it: each
connection the pool opens, lent or idle, holds one slot of the budget, given
back when the pool closes that connection — retired, discarded, evicted or
closed with the pool. The check is made whenever a member opens a connection,
not when a pool is created, so any number of pools may join, each keeping its
own `maxSize`.

A member that needs a new connection while all `maxTotal` slots are held:

1. **evicts** — closes the connection of another member that has been idle
   the longest, and takes its slot; its own idle connections it would have
   lent before opening one, and another member's are preferred to its own;
2. **waits** — when no member has an idle connection, waits until a slot comes
   free or a member's connection goes idle (which it then evicts), within the
   same `acquireTimeout` as its own `acquire`, and then fails with
   `error.datasource.pool.budget_exhausted` (parameters `budget`, `maxTotal`,
   `timeoutMs`). The slot it had reserved is given back.

A connection that fails to open gives its slot back. `minIdle` connections are
opened ahead of demand only while the budget has a free slot: keeping a spare
is never a reason to evict another pool's. A closed pool is never an eviction
target. A budget needs a `maxTotal` of at least 1
(`error.datasource.pool.invalid_settings`). `inUse`, `waitingCount`,
`evictions` and `poolCount` describe it.

A SQL data source joins a budget by its `poolBudget` setting, the name of a
budget registered with `TomConnectionBudget.register` before the data source
connects; a name nothing is registered under is refused with
`error.initialize.unknown_pool_budget`. A registered budget is reported while
registered: `tom_db_pool_budget_connections{budget,state}` with `state`
`in_use` (slots held), `max` (`maxTotal`) and `waiting`, and the counter
`tom_db_pool_budget_evictions{budget}` (`_total` in the Prometheus
exposition) — the constants `tomDbPoolBudgetConnectionsMetric` and
`tomDbPoolBudgetEvictionsMetric`. `TomConnectionBudget.unregister` ends both;
the pools keep the budget until they close.

The budget's user is tenancy: with `tenancy.pool.maxTotal` set, a node's
tenant pools share the budget `tenancy`, so many tenants cannot take the
database server past its connection limit
([tenancy.md](tenancy.md#operating-costs)). Measured with fifty pools of two
under a budget of ten (`connection_pool_test.dart`, BU-1): used one at a time
and a hundred acquires at once, they never held more than ten connections.

### Tracing

With a tracer installed (`TomTracing`; a server installs one when `tracing` is
on, see [tracing.md](tracing.md)) every statement `TomSqlDatasource` runs on a
connection is a `client` span, opened in `withLink` around the same work the
statement duration measures — the statement on its connection, not the wait for
the connection. The span follows the OpenTelemetry database conventions:

| Attribute | Value |
| --- | --- |
| `db.system.name` | `dbSystemName`, which each driver declares: `mariadb` for `MariaDbDatasource`, `postgresql` for `PostgresDatasource` |
| `db.operation.name` | The statement's first keyword, upper-cased — `SELECT`, `INSERT`, `WITH` — or `PREPARE` for preparing a statement |
| `db.query.text` | The statement as written, with its placeholders |
| `tom.datasource` | `registeredName` — `<base>@<tenant>` for a tenant's own pool |

The span is named after the first keyword, and preparing a statement is a
`PREPARE` span: each connection keeps the statements it prepared, so most
prepares answer from that and run nothing, and naming them for the statement
would count them as statements run. A query and a prepared statement's
execution pass their SQL to `withLink` as `statement`, which read-replica
routing also reads; a command and a statement being prepared pass it as
`sqlText`, which only names the span. Without either — `withDriverConnection` —
the span is named after the operation (`driver`). A statement a read replica
serves is a span of the replica, under its own `registeredName`. A statement
that throws is a failed span with the error recorded.

**A statement is recorded only inside traced work.** The span is started with
`childOnly` (`TomTracing.start`): inside a request, a job run or another span it
is recorded; a statement run outside any trace — a scheduler polling its job
store — records nothing.

**`db.query.text` never carries a bound value.** It is the statement as the
caller wrote it, with its `:name` or `?` placeholders; the values bound to them
are not recorded anywhere in the span. `test/tracing_db_test.dart` binds a
marker value and checks that no attribute of any exported span carries it.

## The SQL Drivers

Two drivers ship, and they share everything that does not depend on the
database. `TomSqlDatasource` (`sql_datasource.dart`) holds the connection pool,
the transaction a connection is pinned to, the statement paths, the row mapping
and the settings binding, once; a driver extends it and supplies the wire — how
a connection is opened, how a statement runs on it, how its results read as
text, which words open and close a transaction:

| Configured `type` | Driver | Database | Transactions |
| --- | --- | --- | --- |
| `mariadb` | `MariaDbDatasource` | MariaDB / MySQL, over `mysql_client` | `START TRANSACTION` / `COMMIT` / `ROLLBACK` |
| `mariadb_xa` | `MariaDbXADatasource` | the same | XA two-phase: `XA START` / `XA END` + `XA PREPARE` / `XA COMMIT` / `XA ROLLBACK` |
| `postgresql` | `PostgresDatasource` | PostgreSQL 15 and later, over `package:postgres` | `BEGIN` / `COMMIT` / `ROLLBACK` |
| `postgresql_xa` | `PostgresXADatasource` | the same | two-phase: `BEGIN` / `PREPARE TRANSACTION` / `COMMIT PREPARED` / `ROLLBACK [PREPARED]` |

Because every rule below lives in the base, the two drivers cannot drift apart
on one that has nothing to do with which server is on the other end: the
connection a statement runs on, when a data source counts as open, the
one-statement rule, the retry after a lost connection, the five row shapes and
their failure keys, and the transaction guard are the same code for both. Each
driver throws its own subtypes of the two base exceptions
(`TomSqlDatasourceException`, `TomSqlConnectionLostException`), so a log names
the database while a caller catching any of them catches the base type.

### Settings

Settings are filled from the configuration map by reflection in `initialize`,
which then opens the data source. Every setting bound to an `int` may also be
given as a string holding one — an environment substitution such as
`port: ${DB_PORT:3306}` always yields a string — and `normalizeSettings` folds
those before binding; the keys it folds are `TomSqlDatasource.integerSettings`.
A `port` that is neither an integer nor a string holding one is refused with
`error.initialize.invalid_port`; any other integer setting that is not is
refused with `error.initialize.invalid_integer`, whose `setting` and `value`
parameters name it. Every key in the block has to name a field of the
configured driver ([Every settings key has to bind](#every-settings-key-has-to-bind)).

| Key | Drivers | Default | Meaning |
| --- | --- | --- | --- |
| `host` | both | `""` | The database host. |
| `port` | both | `5432` on PostgreSQL; unset (`-1`) on MariaDB | The database port. |
| `username` / `password` | both | `""` | The credentials. |
| `databaseName` | both | `""` | The database. Empty selects no default database on MariaDB and the `postgres` database on PostgreSQL. |
| `timeOut` | both | `10000` | The connect timeout, in milliseconds. |
| `poolMaxSize` … `poolValidateAfterIdleMs` | both | see [Connections](#connections) | The six pool settings. |
| `poolSweepIdle` | both | `false` | Whether a timer closes idle connections past `poolIdleTimeoutMs` while the pool sees no traffic. A schema-isolated tenant's pool sets it ([Tenancy](tenancy.md#operating-costs)). |
| `connectLazily` | both | `false` | Whether `connect` opens the pool without a connection, so the first statement opens one. A tenant's own pool sets it. |
| `poolBudget` | both | empty | The name of a registered `TomConnectionBudget` the pool draws on, capping it together with the other pools of that budget ([Connection budgets](#connection-budgets)); a name nothing is registered under is refused with `error.initialize.unknown_pool_budget`. A tenant's own pool sets it to `tenancy` when `tenancy.pool.maxTotal` is set. |
| `replicas` | both | `[]` | The read replicas: one settings map per replica, each overriding the primary's settings — usually only `host`. Anything but a list of maps is refused with `error.initialize.invalid_replicas`. See [Read Replicas](#read-replicas). |
| `replicaStickinessMs` | both | `5000` | How long after a principal's write its reads stay on the primary — read-your-writes, per node. |
| `replicaRetryMs` | both | `30000` | How long a replica that failed to serve a connection is left out; the primary serves its reads meanwhile. |
| `schema` | PostgreSQL | `""` | The schema unqualified names resolve in — set as the session's `search_path` when a connection opens. Empty keeps the server's default (`public`). |
| `sslMode` | PostgreSQL | `require` | `disable`, `require` (encrypt, accept any certificate) or `verifyFull` (encrypt and verify the certificate). Anything else fails the first connection with `error.initialize.invalid_ssl_mode`, its `sslMode` parameter naming the value. `require` unless set, so a deployment that has not thought about it still encrypts. |

```yaml
datasources:
  main:
    type: postgresql
    host: db
    port: ${DB_PORT:5432}
    databaseName: app
    schema: app
    sslMode: verifyFull
    username: app
    password: secret
    poolMaxSize: 20
```

Opening creates the pool and opens its first connection, so a server that
cannot be reached or refuses the session fails `connect` with the client
library's own error, and a `connect` that returns has reached its database.
`executeQuery` maps result rows back onto annotated `@tomReflector` entity
classes (including JSON columns, custom converters, and reference-field
dereferencing) — see [Reading rows](#reading-rows).

### Connections

The data source holds a `TomConnectionPool` of `TomSqlLink`s — each driver's own
connection wrapped with the server-side statements prepared on it — and one
method, `withLink`, chooses the connection for every statement, whichever entry
point it arrives through:

| The statement | Runs on |
| --- | --- |
| Inside a running transaction | The connection pinned to that transaction. Its first statement on this data source enlists the data source in the transaction, which takes a connection from the pool; every later statement of the transaction runs on the same one; `endTransaction` hands it back |
| Outside any transaction | A connection lent for that statement alone and handed back when it completes — discarded instead when it went down while in use |

So **concurrent transactions run side by side**, each on its own connection,
and a statement outside a transaction never runs inside somebody else's. A
caller waits only when all `poolMaxSize` connections are lent, for at most
`poolAcquireTimeoutMs`, after which the statement fails with
`error.datasource.pool.acquire_timeout`. Statements of one transaction issued
concurrently start it once: the ones that arrive while the first is still
issuing its begin statement wait for it rather than start it again. A
transaction's connection and any two-phase branch it opened are held in a
`TomSqlBranch`.

The pool is configured through six fields, bound like every other setting:

| Key | Default | Pool setting |
| --- | --- | --- |
| `poolMaxSize` | `10` | `maxSize` |
| `poolMinIdle` | `0` | `minIdle` |
| `poolAcquireTimeoutMs` | `30000` | `acquireTimeout` |
| `poolIdleTimeoutMs` | `600000` | `idleTimeout` |
| `poolMaxLifetimeMs` | `1800000` | `maxLifetime` |
| `poolValidateAfterIdleMs` | `30000` | `validateAfterIdle` |

```yaml
datasources:
  main:
    type: mariadb
    host: db
    port: ${DB_PORT:3306}
    databaseName: app
    username: app
    password: secret
    poolMaxSize: 20
    poolAcquireTimeoutMs: 5000
```

`poolSettings` is the `TomConnectionPoolSettings` those fields describe, and is
read when the data source is opened. `openConnectionCount` and
`lentConnectionCount` report how many connections the pool holds and how many
are lent; `toString` reads `open (N lent, M idle)` while the data source is
open.

**A prepared statement belongs to no connection.** A server-side prepared
statement lives on one connection, while a `TomSqlPreparedStatement` runs on
whichever connection the rule above selects. Each pooled connection therefore
prepares the statement's `command` the first time it runs it and keeps the
server-side statement for the next run, so a repository prepares a statement
once and keeps it for the life of the process. `prepareStatement` prepares it
on the connection its own zone selects, so a statement the server cannot compile
fails there rather than at its first execution. It does so through the driver's
`prepareOn(link, command, parameterCount)`, which is told how many parameters
the statement binds — the MariaDB driver does not prepare a statement that binds
none and answers no rows (see [The MariaDB driver](#the-mariadb-driver)), so
such a statement's errors surface at its first run instead. `deallocate` forgets the
statement on every connection; each connection frees it the next time it is
handed back, so nothing is freed under a statement that is running.

### The connection lifecycle

**A data source is opened explicitly, and never by the statement that wants to
run.** Opening it means one of the two forms the package documents:
`initialize(settings)`, which binds the configuration and opens the data source,
or setting the fields directly and calling `connect()`. Calling `connect()` on
an open data source does nothing.

Every execution entry point then observes the same rule:

| State of the data source | What an entry point does |
| --- | --- |
| Never opened | Throws `error.datasource.not_opened`, with `state: "never_opened"`. Nothing dials out |
| Closed | Throws the same `error.datasource.not_opened`, with `state: "closed"`. Nothing dials out |
| Open, and a connection has dropped | The pool discards it and lends a working connection, opening one if need be |
| Open | Runs the statement on the connection [Connections](#connections) selects |

Both refusals also name the calling entry point in the exception's `operation`
parameter, so a log says which call ran too early.

Opening on demand is not offered because it could not work. The pool opens
connections with `host`, `port` and the credentials, and those arrive only from
`initialize` or a direct assignment; before either, `host` is `""`. An implicit
connect could therefore never succeed — it could only turn "this data source was
never opened" into "the database is unreachable", sending the reader to the
network for what is a configuration bug.

Re-opening a *closed* data source, by contrast, would work — and that is exactly
why it must not happen by itself. `close()` is the application saying it is done
with this data source; a statement that quietly re-opened it would resurrect
something deliberately let go, and on the shutdown path would open a socket that
nothing is left to close. So `close()` closes the pool **and lets go of it**,
putting the data source back to not-open. Idle connections are closed at once; a
connection still lent — to a transaction, or to a running statement — is closed
when it is handed back. A connection that fails to close is logged and dropped,
and `close()` completes normally: the caller is done with it either way.

Which of the two not-open states it is rides in the `state` parameter and in
`toString`, rather than in the key: a caller matching "this data source has no
connection" should not have to match twice, but a reader diagnosing it needs the
distinction, because the two point at different faults — `never_opened` at
configuration or start-up ordering, `closed` at shutdown ordering. Closing a
data source that was never opened releases nothing and leaves it reading as
never opened.

The dropped-connection row is the half that must survive all of this. It is
the one case the driver repairs, because the caller never asked for the loss:
the settings are known, so a fresh connection is exactly what it wants and it
arrives without being asked. Only outside a transaction, though — a transaction
whose connection dropped has lost its work, and is reported as
`error.failed-to-execute.transaction_connection_lost` (see
[Deciding whether to retry](#deciding-whether-to-retry)).

`isOperational()` answers whether the data source is open and can reach its
database: open, and either holding a live connection or — holding none, because
the pool retired them all — having opened the last one it tried. `connected` answers the narrower
question of whether it is open and at least one of its connections is
established.

One private helper, `_requirePool(operation)`, is the only implementation of
the refusal, and one, `withLink`, the only place a connection is chosen. Every
site that needs a connection goes through both — `prepareStatement`,
`executeQuery`, `executeCommand`, the MariaDB driver's `withDriverConnection` and
a prepared statement's `run` — so the same data source is usable or unusable the
same way whichever method a caller reaches for first.

### One statement per call

`executeQuery` and `executeCommand` take **one SQL statement** and refuse more
with `error.datasource.multiple_statements`, carrying the `operation`, the
`statements` count and the `command`. The check runs before a connection is
touched, and it is quote- and comment-aware (`TomSqlLexer.splitStatements`): a
terminating `;`, and a `;` inside a literal, a quoted identifier or a comment,
do not count.

The reason differs by driver and the rule does not. `mysql_client` completes a
call on the first reply it reads and never checks whether more follow, so every
reply after the first stays on the wire and is read by the *next* call on the
same connection — which is then answered by its predecessor's reply, for the
rest of the connection's life. Nothing reports it: a query comes back empty, an
`XA COMMIT` returns before the server has committed, and an error in any
statement after the first is never raised at all. PostgreSQL's extended
protocol refuses a second statement outright. A script is split first; the
migration adaptors do exactly that.

### Reading rows

**Every column is read as text, in one convention.** A driver hands its rows to
the shared mapper as `TomSqlRow`s, whose `text`, `temporalText` and `boolean`
answer each column as: an instant as `YYYY-MM-DD HH:MM:SS.ffffff` in UTC
(`sqlInstant`), a date as `YYYY-MM-DD`, a time as `HH:MM:SS`, a number as its
decimal digits, a truth value as `1` or `0`. That is how the MariaDB protocol
delivers values anyway; the PostgreSQL driver, whose protocol delivers typed
values, renders them into it. The mapper therefore reads one representation,
with one set of parsers and one set of failure keys, whichever database a row
came from. A statement's rows, its affected-row count and its generated key
arrive together as a `TomSqlResult`.

The same holds on the way in. `tomSqlBindValue` marshals every bind value of
both statement paths the same way for both drivers: a `TomDbType` box is
unwrapped, a `bool` becomes `1`/`0`, a `TomZonedDate` its `DATE` text, a
`TomZonedTime` its `TIME` text and any other `DateTime` its UTC instant text.
MariaDB has no boolean type and rejects both a bound `'false'` and an instant
ending in `Z`; PostgreSQL, sent each value as text of unspecified type, reads
the same text correctly into a `SMALLINT`, a `BOOLEAN` or a `TIMESTAMP` column.

A grouped query takes a different path through the same mapper. A grouped row
has no entity class and no column metadata — its shape is decided by the query —
so `prepareStatement` copies the query's `projectionTypes` (alias → Dart type)
onto the prepared statement, and `mapGroupedRow` reads each alias as the type
the query declared for it, producing a `TomGroupedRow`. That runs before any
mirror is taken; an alias whose declared type is outside
`int`/`double`/`String`/`bool`/`DateTime` raises
`error.result_processing_grouped.unknown_type`.

**The shape decision is one public method.** `mapSqlResult` is the mapper's
largest decision, and which of five shapes a result takes is settled entirely by
what the result type declares (`MariaDbDatasource.mapResultSet` is the same
decision over a `mysql_client` result set):

| Result type | Bound by | A row that cannot be built | A member type it cannot read |
| --- | --- | --- | --- |
| any, with a grouped projection | the query's alias → type projection, into a `TomGroupedRow` | — | `error.result_processing_grouped.unknown_type` |
| a `TomClass` with no `@TomDbTable` | the observable member's own name | `error.result_processing_tcp.failed_to_instantiate_row` | `error.result_processing_tcp.unknown_type` |
| a `TomClass` with `@TomDbTable` | the `@TomDbColumn` name | `error.result_processing_tc.failed_to_instantiate_row` | `error.result_processing_tc.unknown_type` |
| a reflected holder with no `@TomDbTable` | the declared field name | `error.result_processing_field.failed_to_instantiate_row` | `error.result_processing_field.unknown_type` |
| a reflected entity with `@TomDbTable` | its persistent column list | `error.result_processing.failed_to_instantiate_row` | `error.result_processing.unknown_type` |

On the entity path a column can also be read through its declaration rather
than by type: a `fromDbConverter` that throws is
`error.result_processing.failed_custom_conversion`, and a JSON column whose text
does not decode into its declared type is
`error.result_processing.failed_json_conversion`; both carry the converter's
or decoder's exception as the root.

An entity's `@TomEncrypted` column is decrypted on the same path. Before the
rows are mapped, the mapper collects the data-key ids the result's ciphertexts
name and has the installed keyring load the ones it does not hold
(`TomFieldEncryption.prepareRead`), so each value then decrypts in place
(`TomFieldEncryption.decrypt`), raising a `field_encryption.*` key when it
cannot. Inside `TomFieldEncryption.raw` the mapper skips both: an encrypted
column is mapped as stored and no `@TomReference` is loaded — the read a
maintenance pass makes of the row's own columns. See
[object_persistence.md](object_persistence.md#writes-and-reads).

A column the result does not carry is skipped on **every** shape, so a
projection that selects a subset of an entity's columns maps rather than fails.
A result type the reflector does not hold is refused where the mirror is taken,
by `error.result_processing.unsuitable_class` naming the type — the one shape
the mapper cannot map, and the only outcome besides the five.

It is public, and takes a result rather than a connection, because nothing in
it needs a server: every column is already text, and only a `@TomReference`
column reaches back to the database. That column's own query is compiled,
rendered to SQL, run, and its rows added to the list the field already holds,
and each step that fails has its key:
`error.result_processing.ref_qsc_creation_failed` (no compiler for the target
and join entities), `error.result_processing.ref_query_compilation_failed`,
`error.result_processing.ref_query_generation_failed`,
`error.result_processing.ref_query_execution_failed`,
`error.result_processing.ref_failed_adding_result_to_value` and
`error.result_processing.ref_failed_invoke_setter`. A reference field holding
`null` has no list to fill and is
`error.result_processing.ref_reference_field_must_have_non-null_value`; anything
else that escapes the resolution is `error.result_processing.ref_failed_unexpected`.
That is what lets the whole decision be tested in the ordinary run
(`mariadb_row_mapping_test.dart`) instead of only where a database happens to be
listening.

> **Numeric columns are read as text, deliberately — on every path.**
> `mysql_client` converts a column to `double` only from a whitelist of protocol
> types (TINY, SHORT, LONG, LONGLONG, INT24, FLOAT, DOUBLE), and to `int` from a
> similar one. `DECIMAL`/`NEWDECIMAL` (protocol type 246) is in neither, so
> asking the driver for a number there throws `MySQLProtocolException` rather
> than widening. That is not an aggregate curiosity: `DECIMAL` is the correct SQL
> type for money, so an ordinary entity hits it on its first select —
> `SUM`/`AVG` over an integer column merely reach it first, which is how the gap
> was found. The mapper therefore reads the text and parses it in two shared
> helpers, `_readDouble` and `_readInt`, used by `mapGroupedRow` and by all four
> entity-mapping variants alike, for both drivers. Parsing here is lossless: the
> MariaDB driver's own conversion starts from exactly this text (the whitelist is
> a gate, not a decoder), and the PostgreSQL driver renders a `NUMERIC` as its
> exact digits. Text that is no number at all is refused by column name —
> `error.result_processing.not_a_double` for a `double` field,
> `error.result_processing.not_an_int` for an `int` one — so the failure names
> the column and the value, which a client's own conversion error does not.
>
> **Dates and times are refused the same way.** A stored instant, `DATE` or
> `TIME` is read through `parseSqlInstant`, `parseSqlDate` or
> `parseSqlTimeOfDay`, which are public parse functions and throw a
> `FormatException` as Dart's own parsers do. A stored row is data from outside
> the process, so the mapper converts: text none of them can read raises
> `error.result_processing.not_an_instant`, `error.result_processing.not_a_date`
> (a `DATE` column holding a timestamp) or `error.result_processing.not_a_time`
> (a `TIME` column holding an interval), naming the column and the value, with
> the parser's exception as the root. Every row shape goes through the one
> helper that does this, `_readTemporal`.
>
> **An `int`-declared field over a `DECIMAL` column is decided here, not by the
> driver.** `DECIMAL(n,0)` is a legitimate exact-integer mapping, so refusing
> every `DECIMAL`→`int` read would break real models; but reading `DECIMAL(10,2)`
> into an `int` and dropping the cents would turn a modelling mistake into wrong
> money that nothing downstream would catch. The encoded rule: **an exactly
> integral value is read, a fractional one is refused by name**
> (`error.result_processing.fractional_int`, naming the column and the value).
> Silent truncation never happens.

> **A `TomClass` result holder maps by observable member, nullable or not.**
> Two of the four entity-mapping variants take a `TomClass` rather than a
> reflected entity: without `@TomDbTable` the member's own name is the column
> name, with it the `@TomDbColumn` name is, and both then read the member
> according to the element type it declares. `TomObject<T>` reports that type
> *as declared*, so a `TomNString` answers `String?` rather than `String`, and
> the element type is therefore **normalised to its non-nullable counterpart
> before dispatch** — `int`, `double`, `String`, `bool` and `DateTime` are
> supported whether the member is the plain or the `TomN…` observable, and
> anything else raises `error.result_processing_tc.unknown_type` (with
> `@TomDbTable`) or `error.result_processing_tcp.unknown_type` (without) naming the
> type it refused. Normalising once is what keeps the two variants a single
> decision rather than two switches drifting apart.
>
> A SQL `NULL` reads as `null` for every one of those types. A member declared
> non-nullable over a column that is `NULL` therefore fails loudly, which is the
> intended outcome: the alternative — leaving the member holding whatever its
> field initialiser put there — presents a stale value as if it had been read.

### Transactions

As a transaction participant the plain driver is one-phase: its begin statement
(`START TRANSACTION` on MariaDB, `BEGIN` on PostgreSQL, each with a `READ ONLY`
form for a read-only transaction), then `COMMIT` or `ROLLBACK`, each issued on
the transaction's own connection. Every hook is handed the transaction it
concludes, which is how a data source serving several transactions at once knows
which connection a `commit` belongs to. `endTransaction` issues no statement — a
one-phase transaction has nothing to prepare — and **hands the transaction's
connection back to the pool**; the coordinator calls it on every participant
after either conclusion, which is what makes it the place the connection
returns. It always reports `true`, because the coordinator ands the
participants' results together and a `false` would fail a transaction that had
in fact completed.

The two-phase variants (`MariaDbXADatasource`, `PostgresXADatasource`) override
the lifecycle and keep a branch id per transaction, which each mints in
`startTransaction` with `tomSqlBranchId`:
`<database>@<host>:<port>_<process>_<time>_<counter>`, bounded to what the
server accepts — 64 bytes for an XA `gtrid`, 200 for a PostgreSQL prepared
transaction's id. The unique tail — a random per-process tag, the time in
microseconds and a per-process counter — is always kept whole, and the readable
head is what is truncated: a shortened name still tells an operator reading the
list of prepared transactions whose branch it is, while a shortened tail could
name two branches alike. Characters outside `[A-Za-z0-9_.@:-]` become `_`,
which keeps the id single-byte and safe to quote.

Concurrent two-phase transactions on one data source are separate branches.
The id doubles as the guard: a second start of the same transaction while its
branch is set throws rather than opening a nested branch. **Every exit clears
the id except a failing `prepare` and a failing `commit`.** A failing prepare
hands it on to `rollback`, which the coordinator issues in answer to the veto
and which has to name the branch; a failing commit leaves a prepared branch in
doubt, and the id is kept so it has a name. A start the database refused clears
it too: the branch never began, and a kept id would refuse every later start of
that transaction — which its caller cannot clear by rolling back, having just
been told the transaction did not begin.

**The statements map onto the coordinator's two phases.** `prepare` makes the
commit certain without performing it, `commit` performs it, and
`endTransaction` is the same no-op that reports success as on the one-phase
driver. It has to be this way round because `TomTransaction.commitTransaction`
drains its `commit` loop before it calls `endTransaction` on anyone, so a
prepare placed in `endTransaction` would run *after* the commit it is a
precondition of: the server refuses the commit of a branch that was never
prepared, the `false` reads as a veto, and the transaction becomes a rollback
with the branch left holding its locks.

All four lifecycles refuse a second start of the same transaction the same way,
through one shared helper (`refuseNestedTransaction`): the driver's
`TomSqlDatasourceException` subtype keyed **`error.transaction.already_active`**,
naming the participant and — for a two-phase driver, which has one — the branch
already open. Another transaction is not refused: it gets a connection of its
own. The type is the point. Starting a transaction has two ways of not
happening, and they are not the same kind of event:

| What happened | How the caller hears it | What the caller can do |
| --- | --- | --- |
| The database refused the begin statement | `startTransaction` returns `false` | Retry, route around it, or give up |
| The data source is already in this transaction | Throws `error.transaction.already_active` | Nothing — fix the code |

Which is why the guard sits **in front of** the `try`, not inside it. Inside,
the catch-all that turns a failed statement into `false` would swallow the
refusal and hand the caller the first row's answer for the second row's
situation. And it is thrown as the module's own type rather than a bare
`Exception` because `Exception` is the supertype of every failure there is: a
`catch` narrow enough to act on the one case the caller can fix cannot be
written against it.

### Recovering prepared branches

A process that dies between the two phases leaves its branches prepared on
the server. The two-phase drivers take part in their recovery in two roles,
both through the mixin `TomSqlTwoPhaseRecovery`:

- as a **`TomPreparedBranchHolder`**, `preparedBranchOf(transaction)` answers
  the id of the branch prepared for the transaction, unquoted, which the
  coordinator records in its decision log before the commit phase;
- as a **`TomTwoPhaseRecoverable`**, the data source lists its database's
  prepared branches and commits or rolls back one by id, which is what
  `TomTransactionRecovery.recover` drives — see
  [transactions.md](transactions.md#recovering-prepared-branches) for the
  decision record and the rules a recovery follows.

| Data source | Lists prepared branches with | Commits one with | Rolls one back with |
| --- | --- | --- | --- |
| `MariaDbXADatasource` | `XA RECOVER` (the id in its `data` column) | `XA COMMIT '<id>'` | `XA ROLLBACK '<id>'` |
| `PostgresXADatasource` | `SELECT gid FROM pg_prepared_xacts WHERE database = current_database()` | `COMMIT PREPARED '<id>'` | `ROLLBACK PREPARED '<id>'` |

A branch is committed or rolled back by a statement of its own, on any pooled
connection — the session that prepared it is gone. Run a recovery outside a
transaction: inside one, the data source enlists at its first statement and
issues the `COMMIT` or `ROLLBACK` within the running transaction's branch.

**A branch is recognised by its id.** `XA RECOVER` lists every prepared branch
of the MariaDB server, whatever database or program it belongs to, so the
listing alone cannot say which branches a recovery of this data source may
touch. The id can: `tomSqlBranchId` writes the data source's coordinates as the
id's head and a fixed-shape tail after it. `tomSqlOwnsBranch(branchId,
databaseName:, host:, port:)` — what `ownsBranch` answers — accepts an id
whose tail has that shape (`_<8 hex digits>_<base-36 time>_<base-36 counter>`)
and whose head is `<database>@<host>:<port>`, with the characters
`tomSqlBranchId` replaces replaced — whole, or truncated as `tomSqlBranchId`
truncates a head that does not fit. A truncated head is accepted only when it
keeps at least sixteen characters: fewer would match the branches of any
database whose name begins the same way. The coordinates are those the data
source is configured with, so two data sources reaching one server under two
host names — `db` and its IP address — do not recognise each other's branches.

**A branch is dated by its id.** `tomSqlBranchOpenedAt(branchId)` reads the
time `tomSqlBranchId` wrote into the tail — the moment the transaction started
on this data source — or answers `null` for an id of another shape. That is
`branchOpenedAt`, which the recovery holds against its minimum age.

**An id is checked before it is quoted.** A prepared branch's id comes from the
server's listing, not from this process. Before it is spliced into a
`COMMIT` or `ROLLBACK` statement it must consist of the characters
`tomSqlBranchId` writes (`[A-Za-z0-9_.@:-]`); any other id is refused with the
driver's `TomSqlDatasourceException` subtype keyed
**`error.datasource.invalid_branch_id`**, its `branch` parameter naming it, and
no statement runs. `recoveryLabel` names the data source in the recovery's
report and log lines: `<driver> <host>:<port>/<database>`.

**A driver of your own** that implements two-phase transactions on
`TomSqlDatasource` mixes in `TomSqlTwoPhaseRecovery`, mints its branch ids with
`tomSqlBranchId` (so `ownsBranch` and `branchOpenedAt` read them) and keeps the
quoted id in `TomSqlBranch.xaId`, and supplies four members: `listPreparedSql`,
the statement listing the prepared branches; `preparedIdColumn`, the result
column holding an id; and `commitPreparedSql(quotedId)` /
`rollbackPreparedSql(quotedId)`, the statements resolving one. Everything else
— the listing, the ownership and age checks, the character check, the quoting —
is the mixin's.

### Session locks

Some work must run in one process at a time across a whole deployment — every
replica of a server sharing one database. Migrations are the case the framework
has ([the migration lock](db_migration.md#one-run-per-database-at-a-time-the-migration-lock)).
`withSessionLock` is the primitive under it:

```dart
Future<void> reindexOrders(TomSqlDatasource datasource) async {
  await datasource.withSessionLock(
    'reindex:orders',
    () async {
      // One process at a time, across every process using this database.
    },
    wait: const Duration(minutes: 2),
  );
}
```

`withSessionLock(name, body, {wait, poll})` runs `body` while this process holds
the database-wide session lock `name`. A process finding it held tries again
every `poll` (250 ms by default) for up to `wait` (10 minutes by default), and
then throws `error.datasource.session_lock_timeout`, a `TomSqlDatasourceException`
whose parameters carry the `lock` and the `waitMs`.

The lock is a **session** lock, and that is the whole of its design. It is taken
on a connection of its own, opened through `openLink` beside the pool rather
than lent from it, and closed when `body` ends. So:

- it is released when `body` returns and when it throws — explicitly, and by
  the connection's close if the release itself fails, which is logged;
- it is released by the **database** when the process holding it dies, because
  a session lock belongs to the session and the session ends with its
  connection. There is no lease to expire, no row left behind and nothing for an
  operator to clear;
- it holds no connection of the pool, so `body`'s own statements run on the pool
  as usual — the lock is a mutual exclusion between processes, not a
  transaction, and work inside it is not rolled back with it.

**Re-entrant within the zone.** `body` runs in a zone recording the locks it
holds, keyed by `host:port/databaseName` and `name`. A `body` that asks for the
same lock on the same database again — directly, or through a call that takes
it on its own — runs without waiting for itself. Two data sources on the same
database share the key, so a lock taken through one is held for the other too.

A name is the database's to interpret. On MariaDB a lock name is server-wide —
two databases on one server share one namespace — and at most 64 characters, so
a name should carry what it protects, database included. On PostgreSQL an
advisory lock lives in its database.

**What a driver supplies.** `TomSqlDatasource` declares two protected members,
and the base does the rest — the dedicated connection, the waiting, the zone and
the release:

| Member | Obligation | MariaDB | PostgreSQL |
| --- | --- | --- | --- |
| `tryLockOn(link, name)` | try **once**, without waiting, to take lock `name` on `link`; `true` when this session now holds it | `SELECT GET_LOCK(:name, 0)` | `SELECT pg_try_advisory_lock(hashtextextended(:name, 0))` |
| `unlockOn(link, name)` | release lock `name` that `tryLockOn` took on `link` | `SELECT RELEASE_LOCK(:name)` | `SELECT pg_advisory_unlock(hashtextextended(:name, 0))` |

Both must run on the `link` they are given — the lock belongs to that
connection's session — and the lock taken must be one the database releases when
the session ends. `tryLockOn` must not block: the base waits, polling, so that
the wait is bounded and timed the same way on every database. PostgreSQL's
advisory locks take a number rather than a name, so the name is hashed into one
with `hashtextextended`, which every node of a deployment computes alike.

### The MariaDB driver

`MariaDbDatasource` (`@TomDatasourceDriver("mariadb")`) connects to MariaDB /
MySQL through `mysql_client`. It binds positional `?` placeholders
(`toPositionalStatement`, over `SqlPlaceholderScan`) and renders SQL through
`MariadbSqlDialect`. `openConnection()` opens one `MySQLConnection` from the
configured settings; the pool calls it whenever it needs a connection, and a
test overrides it to hand out stand-in connections.
`normalizeIntegerSettings` and `parsePort` are the integer-settings folding
under static names, raising `MariadbDatasourceException`.

**`withDriverConnection(body)`** runs `body` with the `MySQLConnection` the
[Connections](#connections) rule selects — the transaction's when the data
source is enlisted in one, otherwise one lent for the call. It is for work that
needs the driver's own API: its typed row accessors, or a session-scoped lock
that must be taken and released on one connection. The connection must not be
kept beyond `body`.

Rows from a prepared statement arrive over MariaDB's binary protocol, where the
client writes a `DATETIME`'s microsecond field as a bare integer — 91 371 µs
becomes `.91371`, which every parser reads as 0.91371 s. The driver restores the
six-digit fraction in `temporalText` for exactly those rows: over the text
protocol the *server* formats the value with the column's precision, so the same
digits there mean what they say.

**A statement that binds nothing and answers no rows runs over the text
protocol.** For a statement with neither parameters nor result columns —
`DELETE FROM t WHERE label IS NULL` — the server answers `PREPARE` with the
`PREPARE_OK` packet alone, and `mysql_client` waits for an `EOF` packet that
never comes, so the call would never return. With nothing to bind, the prepare
step has nothing to offer either: `runPreparedOn` runs such a statement with the
connection's `execute`, and `prepareOn` skips the prepare for it. What the
server rejects in such a statement is therefore reported when it runs, not when
`prepareStatement` returns. A statement answers rows when it starts with
`SELECT`, `WITH`, `SHOW` or a bracket; such a statement keeps the prepared path
even when it binds nothing, because the server sends its column definitions and
the binary protocol is what its temporal columns are read through (above). Every
statement binding a parameter is prepared on its connection and executed with
its parameters bound.

`MariaDbXADatasource` (`@TomDatasourceDriver("mariadb_xa")`) is the XA variant:
`prepare` issues `XA END` and then `XA PREPARE`, as two calls (see
[One statement per call](#one-statement-per-call)); `commit` issues `XA COMMIT`.
`XA START` has no read-only form in MariaDB or MySQL, so a read-only transaction
cannot be honoured on this data source; it is logged as unprotected rather than
silently ignored.

`rollback` ends the branch too, when it is still active. `XA END` is legal
exactly once and on an ACTIVE branch only, and it decides what the rollback may
issue: `XA ROLLBACK` is refused on an ACTIVE branch (`XAER_RMFAIL: The command
cannot be executed when global transaction is in the ACTIVE state`) and `XA END`
is refused on an IDLE or prepared one. A rollback can arrive in any of the three
states — before `prepare` ran, after its `XA END` succeeded and its
`XA PREPARE` did not, or after a prepare succeeded and the commit did not. So
the driver tracks whether the branch has been ended (`TomSqlBranch.ended`), and
issues `XA END` then `XA ROLLBACK` for an active branch and `XA ROLLBACK` alone
otherwise, rather than sending a statement and ignoring the failure — a rollback
the server refuses leaves the branch exactly where it was, and is reported as a
failed rollback.

### The PostgreSQL driver

`PostgresDatasource` (`@TomDatasourceDriver("postgresql")`) connects to
PostgreSQL 15 and later through `package:postgres`, and renders SQL through
`PostgresSqlDialect`. What differs from MariaDB is the wire, and each
difference is settled in the driver so that nothing above it has to know:

| PostgreSQL | What the driver does |
| --- | --- |
| A session has a time zone, and `CURRENT_TIMESTAMP` reads in it | Every session runs with `TimeZone` set to `UTC`, so a server-side default writes in the zone the framework writes instants in. |
| Placeholders are `$1`, `$2`, …, and a backslash in a literal is itself | `toPositional` rewrites `:name` with `SqlPlaceholderScan.toPositional(slot: …, backslashEscapes: false)`, one slot per occurrence; `::` casts are left alone. |
| Parameters are typed | Every bind value is sent as text of **unspecified** type, so the server infers each parameter's type from where it is used — which is what lets the one marshalled `1` or instant text read into a `SMALLINT`, a `BOOLEAN` or a `TIMESTAMP` alike. A typed bind would have to know the column's type before the server does. |
| Results are typed values | Each value is rendered into the [text convention](#reading-rows): a timestamp through `sqlInstant`, a `date` through `sqlDate`, a `time` as `HH:MM:SS` (with a fraction only when there is one), a `bool` as `1`/`0`, `json`/`jsonb` as its JSON text, `bytea` as its UTF-8 text. |
| Unquoted identifiers fold to lower case | Result columns are matched without regard to case (`TomSqlResultValues.caseInsensitiveColumns`), so `SELECT due_at AS dueAt` answers the `dueAt` the mapper asks for. |
| No last-insert id | An `INSERT … RETURNING` answering one row of one integer column reports that integer as the generated id; the dialect asks for it (`returningKey`, `incrementCounter`, `upsert`). |
| A prepared statement whose table changed shape is refused — `cached plan must not change result type`, SQLSTATE `0A000` | The statement is dropped and prepared again, once, on that connection. MariaDB re-prepares such a statement on its own; without this, a migration that adds a column under a long-lived repository's `SELECT *` would need every pooled connection replaced. |
| A rejected statement is a `ServerException` | `classifySqlFailure` reads it as `definite`, exactly as it reads MariaDB's `MySQLServerException`. |

A schema-isolated tenant on PostgreSQL is a schema inside the one database:
`schema` is the setting that points a data source at it (the dialect's
`schemaSetting`), and its connections set `search_path` to it — see
[tenancy.md](tenancy.md).

`PostgresXADatasource` (`@TomDatasourceDriver("postgresql_xa")`) is the
two-phase variant over PostgreSQL's prepared transactions. `startTransaction`
issues `BEGIN` (`BEGIN READ ONLY` for a read-only transaction, which PostgreSQL
honours — unlike `XA START`); `prepare` issues `PREPARE TRANSACTION '<id>'`;
`commit` issues `COMMIT PREPARED '<id>'`; `rollback` issues `ROLLBACK` while the
transaction is still open and `ROLLBACK PREPARED '<id>'` once it has been
prepared. A prepared transaction survives a server restart and is resolved only
by those two statements — which is the promise the prepare phase asks every
participant for. A failed `PREPARE TRANSACTION` aborts the transaction on the
server, so the rollback that answers the veto finds an ordinary session and has
only to clear the branch; a failed `COMMIT PREPARED` leaves the branch in doubt,
named in `pg_prepared_xacts`.

**The server must allow prepared transactions.** `max_prepared_transactions` is
`0` by default, which makes every `PREPARE TRANSACTION` fail and so vetoes
every two-phase transaction a `postgresql_xa` data source joins. Raise it to at
least the number of two-phase transactions that may be prepared at once.

### SQLite

A SQLite database is one file — a server of one instance that needs no
database server beside it. Its driver, `SqliteDatasource`
(`@TomDatasourceDriver("sqlite")`), is in the package
[`tom_core_datasource_sqlite`](../../../core_extension/tom_core_datasource_sqlite/README.md),
not here: `package:sqlite3` bundles SQLite through a build hook, so every
program depending on it carries the native library and is built with
`dart build cli` — `dart compile exe` refuses build hooks. A server that uses
SQLite adds that package; one that does not, builds without it.

What depends on the database rather than the driver is here, so it is tested
without the driver and the reference migrations are generated in SQLite's
words: `SqliteSqlDialect` and `SqliteMigrationAdaptor`
([db_migration.md](db_migration.md#the-sql-adaptors)). How the canonical
declarations read on SQLite is in
[One declaration, every database](#one-declaration-every-database). A SQLite
file holds one schema, `main`: the dialect answers `supportsSchemas` `false`,
the tenancy serves shared tenants of the type `default` only and refuses any
other before it records it (`tenancy.config.isolation_unsupported`), and the
dialect refuses to create or drop a schema or database
(`error.datasource.sqlite.no_schemas`). The catalogue is asked through
`sqlite_master` and `pragma_table_info` — `tableExistsQuery`,
`tableColumnsQuery`, `columnTypesQuery` and `guardTriggersQuery`, the queries
every dialect answers for what the framework asks a catalogue.

The driver's own rules — `BEGIN IMMEDIATE`, the writers of a file queued in
the isolate, session locks on lock files — are in that package's
[guide](../../../core_extension/tom_core_datasource_sqlite/doc/sqlite_datasource.md).

## Read Replicas

A SQL data source configured with `replicas` keeps a pool per read replica
beside its own and lets a replica serve the repository reads of read-only
work. Everything else — every write, every read inside a write transaction,
every statement the framework's own stores issue — runs on the data source
itself, the **primary**, exactly as it would without replicas. The rules live
in `read_replicas.dart` (`TomReplicaRouting`, `TomPrimaryReads`); the data
source applies them in `withLink`, the one place a statement's connection is
chosen.

### Configuring replicas

`replicas` lists one settings map per replica. Each map **overrides** the
primary's own settings, so it usually names only what differs — the host, and
the port when it is not the primary's:

```yaml
datasources:
  main:
    type: postgresql
    host: db-primary
    databaseName: app
    username: app
    password: ${DB_PASSWORD}
    poolMaxSize: 20
    replicas:
      - host: db-replica-1
      - host: db-replica-2
        port: 5433
    replicaStickinessMs: 5000
    replicaRetryMs: 30000
```

Every other setting — the credentials, the database, the pool settings, the
driver's own (`schema`, `sslMode`) — is the primary's. A replica is a data
source of the primary's driver, made by `newReplica()`, registered as
`<name>.replica<n>` — `n` counting from one in the order of the list — which is
the `datasource` label its [metrics](metrics.md#data-sources) carry. It opens with
the primary — `connect()` opens the replicas after the primary's own pool — and
closes with it. `replicaSources` lists them.

`replicas` that is not a list of settings maps is refused with
`error.initialize.invalid_replicas`, its `replicas` parameter naming the value,
before the data source dials out. `replicaStickinessMs` and `replicaRetryMs`
are integer settings (`TomSqlDatasource.integerSettings`), so a `${…}`
substitution binds.

### Which statements a replica serves

A statement runs on a replica only when all four hold; when any does not, it
runs on the primary:

| # | Rule | Where it is decided |
| --- | --- | --- |
| 1 | **Read-only work.** The statement runs in a read-only transaction, in a `GET` or `HEAD` request, or in a `TomReplicaRouting.readOnly` block. A running transaction decides for itself: everything inside a write transaction runs on the primary, even in a `GET` request. | `TomReplicaRouting.isReadOnlyContext` |
| 2 | **A repository read.** It is issued by a read method of `TomSqlDatasourceRepository` — `findById`, `findAll`, `findAllById`, `existsById`, `count`, `findByQuerySentence`, `countByQuerySentence`, `findByQuery`, `countByQuery`, `findGroupedByQuery`, `executeQueryString` — for an entity not marked `@TomPrimaryReads`. The framework's own stores — the audit sink, the scheduler, the lease lock, the idempotency, saga and inbox stores — query the data source directly and so read the primary: they act on what they read, and a replica's lag would make them act on the past. | `TomReplicaRouting.isRepositoryRead` |
| 3 | **A read.** The statement is a `SELECT` (or `WITH … SELECT`, or a bracketed one) that locks nothing, writes nothing and calls no session function. | `TomReplicaRouting.isReadStatement` |
| 4 | **No recent write.** The principal in context has not written through this data source within `replicaStickinessMs`. | the data source |

Rule 3 is conservative on purpose. `FOR UPDATE`, `FOR SHARE`, `FOR NO KEY
UPDATE`, `SELECT … INTO`, `LOCK`, `CALL`, `nextval` / `setval`,
`LAST_INSERT_ID`, `GET_LOCK` and the advisory-lock functions, `SLEEP` /
`pg_sleep` and every writing keyword send a statement to the primary wherever
they appear — a word inside a string literal included, which sends an innocent
read to the primary rather than a writing one to a replica. Comments are
ignored.

### Read-your-writes, and its limit

A principal who has just saved something reads it back from where it was
written. Every write a data source with replicas runs — an `executeCommand`, or
any statement that is not a read — records the principal in context (per
tenant: `<tenant>/<principal>`), and that principal's reads stay on the primary
for `replicaStickinessMs` (default `5000`). Choose it longer than the replicas'
usual lag.

**The record is per process.** Each node remembers the writes it ran, so a
request routed to another node within the lag window can read a replica that
has not yet caught up — a load balancer without session affinity lets a user's
next request read stale data there. A read that must see the latest write
wherever it runs uses `TomReplicaRouting.primary`, or its entity is marked
`@TomPrimaryReads`.

### Choosing a replica, and when one fails

Replicas are used **round-robin**, one statement at a time. A **read-only
transaction stays on one replica** — the first its reads were routed to — so
its reads see one snapshot rather than several replicas' different lags.

A replica that cannot be reached when its data source opens is **marked down,
not fatal**: the primary opens and serves. A replica that fails to lend a
connection before a statement starts on it is left out for `replicaRetryMs`
(default `30000`) with a warning logged that names the replica and the
window — and the statement runs on the primary. After that window the next
read that would use it tries to open it again. A statement that fails *on* a
replica, once it has started, fails as it would on the primary: it may have
run, so it is not silently repeated.

### Reads pinned to the primary: `@TomPrimaryReads`

`@TomPrimaryReads()` on an entity keeps its reads on the primary in every
context — for data a decision is taken on the moment it changes. The framework
marks six of its own entities so: `TomResourceGrant`,
`TomPrincipalResourceGrant`, `TomPrincipalDelegation` (grants and delegations),
`TomUserTwoFactorEnrolment` (second-factor enrolments), `TomExternalIdentityLink`
and `TomExternalIdentityToken` (external identities and their tokens) — a
revoked grant or an unlinked identity takes effect at once, not after a
replica's lag.

```dart
@tomReflector
@TomPrimaryReads()
@TomDbTable(
  datasource: 'main',
  table: 'account_balance',
  primaryKeyFields: ['id'],
)
class AccountBalance {
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int? id;

  @TomDbColumn(columnName: 'balance_cents')
  int? balanceCents;
}
```

`TomReplicaRouting.readsFromPrimary(type)` answers whether a type is marked,
and caches the answer per type.

### `TomReplicaRouting`

The routing rules, as statics:

| Member | What it does |
| --- | --- |
| `routeSafeRequests` | Whether a `GET` or `HEAD` request is read-only work. `true` by default; a deployment whose safe requests write sets it `false`, and its requests then read the primary unless they mark read-only work themselves. |
| `readOnly(body)` | Runs `body` as read-only work. A scheduled report or a batch export that only reads uses it to let a replica serve. |
| `primary(body)` | Runs `body` with every read on the primary, whatever the context. |
| `repositoryRead(entity, body)` | Runs `body` marked as a repository read of `entity` — unless `entity` is `@TomPrimaryReads`. The repository wraps every read method in it. |
| `isReadOnlyContext` · `isPrimaryForced` · `isRepositoryRead` | Whether the current zone is read-only work, forces the primary, or is a repository read a replica may serve. |
| `readsFromPrimary(type)` | Whether `type` is `@TomPrimaryReads`. |
| `isReadStatement(sql)` | Whether `sql` only reads — rule 3. |

```dart
// A nightly report: read-only work, so its repository reads may go to a
// replica; the one balance it must not read stale goes to the primary.
final orders = await TomReplicaRouting.readOnly(() => orderRepository.findAll());
final balance = await TomReplicaRouting.primary(
  () => balanceRepository.findById(accountId),
);
```

### Two-phase primaries

A replica of a two-phase data source (`mariadb_xa`, `postgresql_xa`) is a
plain one-phase data source of the same database (`MariaDbDatasource`,
`PostgresDatasource`): a replica only ever serves reads, and a read-only
transaction routed to it has nothing to prepare. The two-phase branch stays on
the primary, with every write of the transaction.

## Framework-Owned Tables

An application's tables are guarded end to end: the entity model declares a
shape, the migration chain builds one, and `TomSchemaConvergenceCheck` proves
the two agree. The framework's *own* tables — the job queue, the lease table,
the roll call, the blob pair, the audit trail — are not entities, so they sat
outside that guard entirely, and each declared its columns **twice**: once in a
`CREATE TABLE` string and again in the column lists of the statements that read
and write it. Nothing related the two.

That is a bad place for a divergence to live. A column renamed on one side and
not the other fails at runtime on a path that may only ever execute in
production — `recoverAbandoned` after a node dies, a chunk read of a large file
— and the framework's own tables are the ones a deployment is least able to
repair by hand.

`TomFrameworkTable` is that declaration, made once. Everything else is derived
from it:

| Derived | From |
| --- | --- |
| The create-if-missing DDL each store issues on first use, in the connected database's words | `create(datasource)`, `createStatements(dialect)` |
| The canonical DDL — the types as declared | `createTableDdl` |
| The column lists its statements interpolate | `columnList`, `columnsOf(names)` |
| Its row writes | `insertRow(dialect, values, ignoreConflict: …)`, `replaceStatements(dialect, values, table: …)`, `replaceRow(datasource, values, params, table: …)` |
| The `TomSchemaModel` the convergence guard compares | `db_migration/framework_convergence.dart`, which replays `createTableDdl` through the same `TomSchemaDdlReader` the migration side uses |

A `TomFrameworkColumn` carries a name, a SQL type, nullability, an optional
default and an auto-increment flag; a `TomFrameworkKey` carries the columns it
covers and whether it is unique. A key's *name* is built from the table's name
plus a suffix rather than given outright, because the table name is a
per-instance argument of the owning store — two stores over differently-named
tables in one schema would otherwise collide on an index name, and the second
`CREATE TABLE` would fail.

Every failure this type can catch, it catches as early as it can. A key part
that names no column throws at construction, because a descriptor is built once
at start-up and a typo there would otherwise surface as a `CREATE TABLE` failure
against a live server. `columnsOf` throws when a name is not a column, so a
projection that outlived the column it names fails at the first call. The row
writes key by column name rather than by position — a positional list would put the
column list and the value list in lock-step order, so inserting a column in the
descriptor would silently shift every value one place along, which type-checks
and is therefore worse than the failure this file exists to remove.

It lives here, and not in `db_migration/`, because the stores that own these
tables (`scheduling/`, `file_storage/`, `audit/`) already depend on
`datasources/` and must not be made to depend on the migration module — a
deployment can use the scheduler without ever running a migration. The
comparison is migration-shaped and lives there, depending on this file rather
than the other way round.

It is deliberately **not** a query builder. The statements in these stores are
conditional writes whose exact shape is load-bearing and documented at length —
the affected-row count of `UPDATE … WHERE state = 'pending'` *is* the
arbitration — so rendering them from a template would trade a readable invariant
for an unreadable one. What is generated is the part that is pure repetition:
the DDL and the column lists. Column references inside `SET`, `WHERE` and
`ORDER BY` stay written out, and are guarded by `unknownFrameworkColumns`,
which drives a store through a recording data source and audits every statement
it actually issued:

```dart
final jobs = jobRunTable('tom_job_run');

unknownFrameworkColumns('UPDATE tom_job_run SET state = :s '
    "WHERE state = 'pending'", [jobs]);
// []  — every identifier is a column, the table, or SQL

unknownFrameworkColumns('UPDATE tom_job_run SET stat = :s '
    'WHERE id = :i', [jobs]);
// ['stat']  — a rename the column lists could never have caught
```

The audit is conservative in the direction that matters. String literals, binds
and numbers are stripped before the scan and a fixed set of SQL words is
ignored; anything else that survives is reported. A word missing from that set
is a false positive in a test — noisy and self-correcting — whereas a missed
column reference is the production failure the whole file exists to prevent.
The names a statement declares for itself — a table's alias
(`FROM tom_job_run_archive a`), a derived table's (`(SELECT …) kept`), a result
column's (`AS now`) — are known for that statement, and a column read through
an alias (`a.nope`) is still checked.

### System tables and tenant tables

Every descriptor names its kind, a `TomTableKind`, and the kind decides where
the table's rows live:

| Kind | Kept in | Rows |
| --- | --- | --- |
| `system` | the system data source — the registered base, never routed, also when a tenant is in context | the deployment's; a table that does work for tenants names the tenant in a column |
| `tenant` | the tenant in context's data source — `TomDataSourceInfo.route` of the base | one tenant's, each naming it |

A store finds its data source by one rule. `placedInfo(held)` answers it for the
`TomDataSourceInfo` a store looked up: `systemInfoOf(held)` — the registered base
of `held`, so a tenant's pool `main@acme` or a type's pool `main@type.retail`
answers `main` — for a system table, and that base routed for the tenant in
context for a tenant table. `placed(datasource)` answers the same for a data
source object, looking it up by its `registeredName`; one registered under no
name — a test's fake, a store's private pool — is used as it is, and
`TomFrameworkTable.systemOf(datasource)` answers the system data source for it.

A system store applies the rule once, in its constructor, so whichever pool it
was handed it writes to the system data source. A tenant store applies it on
every call, so one store built at start-up serves every tenant:

```dart
final inbox = inboxTable('tom_message_inbox');   // kind: TomTableKind.tenant

final ds = TomTenantContext.run('acme', () => inbox.placed(base));
// acme's schema or database
final system = jobRunTable('tom_job_run').placed(base); // always the base
```

The framework's tables with their kind and store are listed in
[tenancy.md](tenancy.md#framework-tables).

### One declaration, every database

A framework table is declared once, in a **canonical** type vocabulary —
MariaDB's spelling: `DATETIME(6)`, `TINYINT(1)`, `LONGTEXT`, `AUTO_INCREMENT`,
inline `KEY`s — and each database renders that declaration in its own words
through its dialect. `createTableDdl` is the canonical rendering, which the
convergence guard reads; `createStatements(dialect)` is the rendering a store
runs, and `create(datasource)` runs it in the data source's own dialect. The
canonical spelling is also the one the reference migrations are written in and
the convergence guard reads, so one declaration is compared against one chain;
each database's own spelling is derived from it, never written beside it.

| Canonical | MariaDB | PostgreSQL | SQLite |
| --- | --- | --- | --- |
| `DATETIME(6)` | as declared | `TIMESTAMP(6)` — both hold a wall reading with no zone; the framework writes UTC into it | as declared — SQLite keeps any type name, reading it for its affinity, and the text sorts as the instants do |
| `TINYINT(1)` | as declared | `SMALLINT` — a truth value is bound as `1`/`0` on every database, so it stays an integer | as declared |
| `INT`, `MEDIUMINT` | as declared | `INTEGER` | as declared |
| `DOUBLE` / `FLOAT` | as declared | `DOUBLE PRECISION` / `REAL` | as declared |
| `TINYTEXT`, `MEDIUMTEXT`, `LONGTEXT` | as declared | `TEXT` | as declared |
| `CHAR(n)` | as declared | `VARCHAR(n)` — PostgreSQL pads a `CHAR(n)` on read; MariaDB strips the padding, and the framework's code expects that | as declared — SQLite pads nothing |
| `BLOB` and its sizes, `VARBINARY(n)`, `BINARY(n)` | as declared | `BYTEA` | as declared |
| `ENUM(…)` | as declared | `VARCHAR(255)`, with a `CHECK` on the values when a canonical statement is translated | the same |
| `… AUTO_INCREMENT` | as declared | `… GENERATED BY DEFAULT AS IDENTITY` | the primary key: `INTEGER PRIMARY KEY AUTOINCREMENT`, without the separate `PRIMARY KEY (…)`; another column: `NOT NULL DEFAULT 0`, numbered from the row id by an `AFTER INSERT` trigger (`rowNumbering`) |
| inline `KEY name (…)` | inline | a separate `CREATE INDEX IF NOT EXISTS` after the table | the same |
| inline `UNIQUE KEY name (…)` | inline | `CONSTRAINT name UNIQUE (…)` | the same |

A hand-written canonical statement — a migration script, a fixture table, a
store's own `CREATE TABLE` — goes through `translateCanonical(statement)`, which
returns the statements this database runs to the same effect (unchanged on
MariaDB), and `translateCanonicalScript(script)` does the same for a whole
`;`-separated script. On PostgreSQL that covers `CREATE TABLE` (each type
through the table above; `UNSIGNED`, `COMMENT`, `CHARACTER SET`, `COLLATE` and
`ON UPDATE CURRENT_TIMESTAMP` dropped, except that a binary collation such as
`utf8mb4_bin` becomes `COLLATE "C"`, both meaning case-sensitive identity and
code-unit order; a `TRUE`/`FALSE` default on a truth column as `1`/`0`; table
options dropped; an index name that does not already name its table prefixed
with it, because an index name is schema-wide in PostgreSQL), `ALTER TABLE …
ADD` and `… MODIFY` a column, MariaDB's refusing `SIGNAL SQLSTATE` trigger, and
`TRUNCATE` (with `RESTART IDENTITY`, as an `AUTO_INCREMENT` restarts). Backtick
quoting is removed throughout, so a name folds to lower case exactly as every
unquoted reference to it does. Leading comment lines stay on the first
statement. On SQLite it covers `CREATE TABLE` (the table above; the same
attributes dropped, a binary collation too, since SQLite compares text by code
unit already), `ALTER TABLE … ADD`, the refusing trigger as `CREATE TRIGGER …
BEGIN SELECT RAISE(ABORT, …); END` — one statement to a splitter that reads
`triggerBlocks` — and `TRUNCATE` as `DELETE FROM`; an `ALTER TABLE … MODIFY`
has no SQLite form and is refused (`error.datasource.sqlite.no_modify`). The
reading both translations share is `TomCanonicalDdl`'s.

The framework's conflicting writes are rendered the same way:

| Write | Dialect method | MariaDB | PostgreSQL | SQLite |
| --- | --- | --- | --- | --- |
| Insert, keeping a stored row on a key conflict | `insertInto(…, ignoreConflict: true)` | `INSERT IGNORE` | `INSERT … ON CONFLICT DO NOTHING` | `INSERT OR IGNORE` |
| Write a row over every row it supersedes | `replaceInto` | `REPLACE INTO` | `DELETE` of the superseded rows, then `INSERT … ON CONFLICT (<pk>) DO UPDATE` | `INSERT OR REPLACE`, which supersedes on any unique key as `REPLACE` does |
| Insert, or overwrite the row holding the same conflict key, in one statement | `upsert` | `ON DUPLICATE KEY UPDATE c = VALUES(c), id = LAST_INSERT_ID(id)` | `ON CONFLICT (…) DO UPDATE SET c = EXCLUDED.c RETURNING id` | `ON CONFLICT (…) DO UPDATE SET c = excluded.c RETURNING id` |
| Count one more and read the count, in one statement | `incrementCounter` | `ON DUPLICATE KEY UPDATE c = LAST_INSERT_ID(c + 1)` | `ON CONFLICT (…) DO UPDATE SET c = t.c + 1 RETURNING c` | the same as PostgreSQL |
| Report a generated surrogate key | `returningKey` | unchanged — the last-insert id reports it | `… RETURNING <key>` | `… RETURNING <key>` |

**What "supersedes" means is MariaDB's `REPLACE`, kept.** `REPLACE` deletes the
row with the new row's primary key *and every row colliding with it on any
unique key*, then inserts. The second half is load-bearing: the job queue's
window key is how a second run for the same window supersedes the first, and an
upsert on the primary key alone would refuse that run as a duplicate. So
PostgreSQL's `replaceInto` deletes every row matching the new one on the primary
key or on a unique key whose columns the write supplies in full — a key over a
column the database generates cannot collide with a row the write has not given
it — and then inserts with `ON CONFLICT (<primary key>) DO UPDATE`, which
absorbs a writer that inserted the same key between the two statements. Two
statements, because one cannot do it: a row deleted by a `WITH` still holds its
key against the `INSERT` of the same statement. `replaceRow(datasource, values,
params)` runs them in one transaction when there are two, so no reader sees the
row missing. Both take an optional `table`: the table as the statement
addresses it, `name` by default. A store writing its table over a connection of
another data source passes the qualified name (`TomSqlDatasource.qualify`).

`incrementCounter` takes and reads the count in one statement because a second
read is wrong under concurrency: every caller of a burst would see the final
total rather than its own place in it. The rate limiter is built on it.

### Creating a store's tables once

Each framework store creates its tables on first use, in `ensureSchema`. Two
requests reaching a fresh store at the same moment both see "not yet created";
with a connection pool their two `CREATE TABLE IF NOT EXISTS` run on two
connections, and the second can return — the table "exists" — before the first
has finished creating it, so the second request's statement fails on a table
that does not exist yet. A boolean flag set after the creation cannot close that
window.

`TomSchemaProvisioning` closes it by sharing the one creation in flight:
`ensure(create)` runs `create` once, and every caller — the first and every one
arriving while it runs — awaits the same future. A creation that fails is
forgotten, so the next call tries again rather than inheriting the failure for
the life of the store.

`TomFrameworkTable.create` does more than `CREATE TABLE IF NOT EXISTS`: it then
adds every declared column an existing table lacks, read through the dialect's
`tableColumnsQuery`. That is what lets a store that creates its own table gain a
column in a later release — `tom_tenant`'s `attributes` — where `IF NOT EXISTS`
would leave a table created by an earlier release as it was. A column added
later is nullable or has a default; one an existing row could not fill is
refused with `error.datasource.framework_table.missing_column` and belongs in a
migration, as every added column is also shipped in the reference migrations
for a deployment whose user may not run DDL.

```dart
class TodoArchiveStore {
  TodoArchiveStore(this.datasource);

  final TomDataSource datasource;
  final TomSchemaProvisioning _schema = TomSchemaProvisioning();

  Future<void> ensureSchema() => _schema.ensure(() async {
    // archiveTableDdl is written in the canonical DDL; the dialect turns it
    // into the statements the connected database runs.
    for (final statement
        in datasource.sqlDialect.translateCanonical(archiveTableDdl)) {
      await datasource.executeCommand(statement);
    }
  });
}
```

Every framework store provisions its tables this way — `TomSqlJobStore`,
`TomSqlLeaseLock`, `TomSqlSchedulerNodes`, `TomSqlDeliveryReportStore`,
`TomSqlInvalidationChannel`, `TomSqlOAuthStateStore`, `TomSqlScimStore`,
`TomDatabaseBlobStore` and `TomSqlBlobLedger` among them.

## Verification

Four suites cover the drivers, split by what needs a server rather than by
what is interesting, and one covers the connection pool. Two more cover the
framework-table declarations, split the same way, two cover read replicas, and
three pin the module's error vocabulary. Every suite that needs a server runs against both databases.

`test/connection_pool_test.dart` drives `TomConnectionPool` over a fake factory
and an injectable clock, so every timeout is asserted without waiting for it:
the default settings and the refusal of unusable ones, lending (nothing opened
until asked, a released connection reused, never more than `maxSize`, a failed
open freeing its slot), waiting (a waiter served by the next release, waiters in
arrival order, the typed timeout), retiring (a connection gone down replaced,
validation only after `validateAfterIdle`, the idle timeout and its `minIdle`
exemption, the lifetime) and closing.

`test/read_replicas_test.dart` covers the routing rules that need no server:
`isReadStatement` over reads and over writes, locking reads and session
functions, `@TomPrimaryReads` on a fixture entity and on the framework's grant
and delegation entities, `readOnly` and `primary` marking their zones,
`repositoryRead` marking a read unless its entity is pinned, and a `replicas`
setting of the wrong shape refused with `error.initialize.invalid_replicas`.
`test/read_replicas_db_test.dart` (tagged `db`) runs the routing against a
server whose primary and replica are two databases holding different rows, so
every read shows which one answered: the replica opened, a read outside
read-only work on the primary, a read-only transaction and a `readOnly` read on
the replica, everything in a write transaction on the primary, a principal's
write kept on the primary for its stickiness window while another principal
still reads the replica, the stickiness ending with its window,
`primary()`, a `@TomPrimaryReads` entity, a statement that is not a repository
read, and a replica that cannot be reached left out while the primary serves.

`test/datasources_error_keys_test.dart`, `test/datasources_driver_scan_error_keys_test.dart`, `test/datasources_row_mapping_error_keys_test.dart` pin the module's error vocabulary: each case reaches a raise with a real input and asserts the exact key, so a key the module stops raising, or raises for a different condition, fails by name. None needs a database.

`test/datasources_test.dart` always runs, and reaches further into the driver
than "no connection" suggests. Beyond the dialect's SQL generation and the
`TomDbInt.of` / `TomDbBool.of` conversions it covers `MariadbPreparedStatement`'s
`buildPositionalParameters` and `normalizeGeneratedId`, its `run` — the count an
execution returned, the count on the retry after a lost connection, and two
overlapping executions of one handle each reporting their own —
`MariaDbDatasource.toPositionalStatement` and the placeholder scan it shares
with `crud_repository`, `sqlInstant` / `parseSqlInstant` /
`parseOptionalSqlInstant` — including the local-reading trap that
[Instants Are UTC](#instants-are-utc) exists to close — `parsePort` /
`normalizeIntegerSettings`, the `initializeDatasourceInfo` configuration guard,
`isLostConnectionFailure` — the retry decision described in
[When a Write Fails](#when-a-write-fails) — and the rule that a driver owns its
dialect. `escapeLikePattern` is covered here too, including the ordering that
makes it correct and the agreement between what it escapes and what the
rendered `ESCAPE` clause names; that the escaping actually changes which rows
match is settled where it has to be, against a live server, by
`object_persistence_db_test.dart`.

`test/sqlite_dialect_test.dart` covers `SqliteSqlDialect` without the driver:
the canonical types kept but for `ENUM` and `TINYINT(1)` classified as a truth
value (SQ-01); a framework table's auto-increment primary key as the row id
without a second `PRIMARY KEY` clause, and an auto-increment column that is not
the key defaulting to `0` and numbered by a trigger (SQ-02, SQ-03);
`translateCanonical` over a `CREATE TABLE` with its key, a numbered column, an
`ENUM`, the attributes MariaDB alone reads and its indexes, over an
auto-increment primary key, an added column, a truncate and the refusing
trigger, and its refusal of a `MODIFY` (SQ-04 to SQ-06); a translated script
splitting into its statements with a trigger body whole (SQ-07); the
conflicting writes (SQ-08); literals, truth values and identifiers (SQ-09); the
catalogue queries (SQ-10); and a second schema or database refused (SQ-11).
`test/sql_lexer_test.dart`'s *SQLite trigger blocks* group covers
`splitStatements(triggerBlocks: true)`. The driver itself runs against SQLite in
tom_core_datasource_sqlite's suite.

The `subquery`, `exists` and `inSubquery` members are asserted through the
object-persistence nodes that call them, by `query_associations_test.dart`; its
server half, `query_associations_db_test.dart`, also runs a `DELETE` that binds
no parameter, the statement the MariaDB driver runs over the text protocol.
`datasources_test.dart` asserts that route without a server: a statement that
binds nothing and answers no rows is executed and never prepared.

Two things there are worth knowing about, because they are what let a
connection-free suite assert connection behaviour at all. The **connection
lifecycle** table above is asserted state by state: never-opened, closed, and a
connection that dropped, each against every execution entry point, with
`openConnection` overridden to hand the pool stand-in connections. Over the same
stand-ins the suite runs **concurrent transactions**: a slow transaction does
not block another, every statement of a transaction runs on its one connection,
a statement outside any transaction borrows another, a transaction waits its
turn only when every connection is lent, concurrent statements of one
transaction start it once, and XA transactions side by side are separate
branches. It also covers a prepared statement on a pool — prepared once per
connection and reused, deallocated on every connection that prepared it once it
is handed back — and a lost connection inside a transaction not being retried.
And the **transaction state machine** is driven by overriding `executeCommand`
to script each command's outcome and record the SQL it was given, which is how a
failed `XA START` / `XA END` / `XA ROLLBACK` can be shown to clear the branch
id — a cleared id surfaces as the literal `XA COMMIT null`, so the recording is
the assertion.

`test/postgres_dialect_test.dart` covers the PostgreSQL side without a server:
the canonical vocabulary in PostgreSQL's words and PostgreSQL's own type names
classified into their families; a framework table created with an identity, a
unique constraint and a separate index while its canonical rendering stays what
the convergence guard reads; `translateCanonical` over a hand-written
`CREATE TABLE`, an added column, a `TRUNCATE`, a comment header, a refusing
trigger and a statement it leaves as written (and the identity on the standard
dialect); a backslash kept single in a literal, a truth value as `1`/`0`, a
generated key asked for with `RETURNING`; `upsert` on both dialects — the
conflict key named and the row key returned on PostgreSQL, `DO NOTHING` with no
column to update, `ON DUPLICATE KEY UPDATE` with `LAST_INSERT_ID` on MariaDB;
the driver's `$n` rewrite — every
occurrence numbered, a cast left alone, a backslash read as PostgreSQL reads
it; and the settings — an `sslMode` that is none of the three refused with
`error.initialize.invalid_ssl_mode`, the default port and the encrypted default.

`test/mariadb_row_mapping_test.dart` covers the shape decision
[Reading rows](#reading-rows) sets out, and also runs without a
server. It drives
`mapResultSet` over a result set whose rows carry what the protocol carries —
a column type, a length and the column's text — and hands every typed read to
the driver's own `MySQLColumnType.convertStringValueToProvidedType`, which is
the entire body of the real `ResultSetRow.typedColByName`. So a `NEWDECIMAL`
column refuses a `double` there for the same reason and from the same code as
against a live server, which is the fact the text readers exist to work around.
Each of the five shapes is mapped and asserted, as are the refusal of an
unreflected result type, a `NULL` on every element type, a projection that
omits columns, and the text spellings the numeric readers decide on —
`1234.56`, `43.0000`, `-42.05`, an exactly integral `10.00` onto an `int`, the
fractional value that is refused instead of truncated, and text that is no
number at all.

What a fake cannot stand in for is what the *server* sends: which protocol type
a given SQL expression yields and what text arrives in the column. That stays
the `db`-tagged suites' job — `test/decimal_column_db_test.dart` pins the
`NEWDECIMAL` spellings an entity meets, `test/grouped_query_db_test.dart` the
aggregate widening, `test/nullable_observable_db_test.dart` the two `TomClass`
variants over real columns. The two halves are complementary: those files
establish what arrives, this one establishes what the mapper does with it.

`test/datasources_db_test.dart` covers what only a real server can settle, on
whichever database the suites run against:
`connect` opening a live connection, `executeCommand` reporting an affected-row
count, `executeQuery` mapping result rows onto a reflected entity and binding
named parameters, `prepareStatement` binding positional parameters, and the
plain transaction lifecycle actually committing or discarding rows. It runs a
transaction that commits while another sleeps inside `SELECT SLEEP(1)`
(`SELECT pg_sleep(1)` on PostgreSQL), and
requires it to finish well inside that second. It also re-asserts that
starting the same transaction twice is refused, because on a real server the
guard and a genuine database failure are both reachable through the same call —
which is the only place the module's own exception type is doing work that
`isA<Exception>()` could not.

`test/datasources_xa_db_test.dart` covers the one thing neither of those can:
that the two-phase lifecycle, driven by the real coordinator, is a sequence the
server accepts — `mariadb_xa` on MariaDB, `postgresql_xa` on PostgreSQL. The
scripted suite proves the *order* of the statements by recording them, which is
a different claim — a recorder cannot object to `XA COMMIT` on a branch that was
never ended, and a server can. On a PostgreSQL server whose
`max_prepared_transactions` is `0` it skips with that reason stated rather than
failing. It commits through a real
`TomTransaction` and reads the row back on a *separate* connection, because the
connection that wrote can see its own uncommitted work and would report success
either way; it rolls one back and finds nothing; and it runs two transactions in
succession, which is the cheapest assertion that no branch was stranded holding
its locks.

`test/db_migration_lock_db_test.dart` (tagged `db`) exercises `withSessionLock`
through the migration lock on whichever database the DB suites run against, two
data sources on one database standing for two processes: one holder at a time,
a waiter that gets the lock once the holder is done and one that gives up with
`error.datasource.session_lock_timeout`, a holder whose connection ends releasing
the lock, and the re-entrant inner call — see
[db_migration.md](db_migration.md#verification).

The framework tables are covered by two files, because two different things
have to be proved about them.

`test/framework_table_test.dart` covers the descriptor types themselves — what
they *do*, rather than what they agree with. Every assertion in the convergence
file below reads a descriptor and compares it with something else, so all of
them stay green when the rendering is wrong the same way on both sides, and none
of them constructs a descriptor to see what it produces. This one does: the
padded column lines, the `DEFAULT` and `AUTO_INCREMENT` clauses in SQL's order,
the character capacity read back out of a type (and the `null` a `DECIMAL(10,2)`
must answer, so a precision cannot become a length), the index names built from
the table name, the three `ArgumentError` guards, a conflict policy rendered in
each database's words, and
`unknownFrameworkColumns` against a statement carrying a known column, an
unknown one and a bind. Its fixture is a small invented table rather than a real
one, so widening a real column cannot fail a test about padding.

`test/framework_schema_test.dart` runs without a server and closes the four
ways a second spelling of a column could survive: each declaration is compared
against the shipped reference migration, against the reflected row types the
mapper materialises, and — through `unknownFrameworkColumns`, driving each store
through a recording data source — against the statements the stores actually
issue. Its fourth test introduces a deliberate drift and asserts it is *caught*,
because a guard nobody has watched fail is a guard nobody knows works.

`test/framework_schema_db_test.dart` is the only variant that can see a schema
edited by hand after provisioning — the dropped "redundant" index, the widened
column, the `ALTER` applied outside the chain. The other three are readings of
the source tree and stay true of a database that no longer matches it. This one
creates each table by both of the routes a deployment may take — the stores'
create-on-first-use and the reference migration files a DBA applies — reads the
result back through the dialect's `tableColumnsQuery`, and compares it with the
descriptor. On PostgreSQL the reference migrations it applies are the generated
`migrations_postgresql` ones (see
[db_migration.md](db_migration.md#reference-migrations-for-postgresql-and-sqlite)).
It also grows a table created before a column was declared — the nullable
column added by `create`, one an existing row cannot fill refused with
`error.datasource.framework_table.missing_column`.

It, `test/datasources_db_test.dart` and `test/datasources_xa_db_test.dart` are
tagged `db` and skip themselves when no database is reachable, so the default
`testkit :test` run stays green with no database. The same suites run against
either database; `TOM_CORE_SERVER_TEST_DB_ENGINE` (`mariadb`, the default, or
`postgresql`) says which. To run them:

```bash
testkit :test --profile db            # a throwaway MariaDB on 3309: boots, runs, tears down
testkit :test --profile db-postgres   # the same against PostgreSQL 15 on 5439
```

The two profiles (`test-profiles:` `db` and `db-postgres` in `buildkit.yaml`)
need Docker with Compose v2 and their free host port; a host without Docker
skips the profile with the reason. The same run by hand is
`docker compose -f <file> up -d --wait`, then `dart test --tags db`. The two
compose files (`docker-compose.test.yaml`, `docker-compose.test.postgres.yaml`)
run as compose projects of their own, so both databases can run side by side; the
PostgreSQL one starts the server with `max_prepared_transactions=20` so the
two-phase suite can prepare transactions. A test of a behaviour only MariaDB has
— the MariaDB client's own protocol, MariaDB's account syntax — skips itself on
PostgreSQL with the reason stated (`TestDatabase.onlyOnMariaDb`); everything the
framework does on every database runs on both. To run against a server you
already have, export `TOM_CORE_SERVER_TEST_DB_ENGINE`,
`TOM_CORE_SERVER_TEST_DB_HOST`, `_PORT`, `_USER`, `_PASSWORD` and `_NAME`
instead and run `dart test --tags db` — or name one file after it. The port and
user default to `3309` / `root` on MariaDB and `5439` / `postgres` on
PostgreSQL.

**Every DB-backed suite file runs in a database of its own**, so no suite can
truncate or drop another's tables — neither the next suite file nor a second run
against the same server. The shared fixture
(`test/fixtures/test_database.dart`) names the database
`<_NAME>_<minutes since epoch>_<6 hex digits>` per suite isolate, creates it
when the suite registers its data source, and drops it when that group ends; a
database left by a killed run is swept by a later one after twelve hours.
`_NAME` is therefore a prefix, and the credential needs `CREATE` and `DROP` on
databases (on PostgreSQL, `CREATEDB`; a database is dropped `WITH (FORCE)`). The package's suite files still run one at a time, and the reason
is not the database: `dart_test.yaml` explains it — two suites change the
process-wide working directory.

`example/datasources/datasources_example.dart` is the readable entry point to
the same connection-free surface the first suite covers, in ten numbered
steps: boxing and parsing typed values; rendering literals; letting `objectOp`
dispatch on a runtime type, including an iterable becoming a comma-separated
list; emitting the `:name` placeholder that keeps untrusted input out of the
SQL; writing and reading back an instant through the one `DATETIME(6)`
encoding; rendering each clause a generated statement is assembled from;
scanning a statement for its placeholders without mistaking a colon inside a
literal for one; classifying a failed write as definite or ambiguous; declaring
a framework-owned table, then deriving its DDL, its column lists and its
row writes — in MariaDB's and in PostgreSQL's words — from that one
declaration; and walking an expression tree to reach the
column metadata a rendered fragment cannot carry.

Only two things genuinely need more than a Dart VM, which is why they are
described in this document instead of run there: the drivers and the registry
need a live server, and rendering a whole `TomSelect`, `TomCount` or `TomDelete`
needs annotated entity types, because the column list and the `ORDER BY` are
resolved from reflected persistence metadata. The clause builders those
statements are assembled from are static and pure, so step 6 runs them
directly.

```bash
dart run example/datasources/datasources_example.dart
dart run example/datasources/read_replicas_example.dart
```

`test/datasources_test.dart` runs the example under precisely that command and
requires it to exit 0 having printed exactly those ten steps, in order and with
no others — an added step nothing lists is a surface nothing checks. So the
transcript in the file is what the module currently does rather than what it did
when the file was written. Its expectations are written through the shared
`example/_support/check.dart`, which throws rather than asserting — see
[A green run is a verification](../README.md#a-green-example-run-is-a-verification)
for why, and for the suite that holds that line across every example. A second
test here requires this file in particular to keep using it.

`example/datasources/read_replicas_example.dart` shows, without a server, what
the routing decides on: which SQL counts as a read, a `readOnly` block and a
read-only transaction as read-only work and a write transaction as not,
`primary()`, the six framework entities pinned with `@TomPrimaryReads`,
`repositoryRead`, the replica settings and their defaults, and a malformed
`replicas` setting refused. It needs the example suite's reflection root for
the annotations and the settings binding; every step checks its own result,
and `test/examples_test.dart` runs it.

## Core Components

- **`TomDbType<T>`** and its concrete subtypes — boxed SQL values with
  `of(String?)` parsing.
- **`sqlInstant` / `parseSqlInstant` / `parseOptionalSqlInstant`** — the one
  encoding of an instant in a `DATETIME(6)` column, applied to hand-written and
  reflected SQL alike. See [Instants Are UTC](#instants-are-utc).
- **`sqlDate` / `sqlTimeOfDay`** — the `DATE` and `TIME` renderings, components
  as labelled rather than normalised to UTC. Shared by the dialect's literals
  and the bind boundary so the two routes to a column agree. See
  [The two halves an instant splits into](#the-two-halves-an-instant-splits-into).
- **`parseSqlDate` / `parseSqlTimeOfDay`** — their reading halves, back to a
  `TomZonedDate` and a `TomZonedTime`. A renderer and a reader are only correct
  as a pair, so they are named as one and `TomDbDate.of` / `TomDbTime.of` call
  through to them.
- **`TomOperator<R>`** — the typed SQL expression node (`generate`, `getFields`,
  `getParameters`).
- **`TomStandardSqlDialect`** — SQL-fragment generation, including the
  single-statement `upsert`; `SqlString`. Also the
  reading side: `typeFamily` / `baseTypeName` / `typeArguments` reduce a DDL
  type name to a **`TomSqlTypeFamily`**, which is how a declared Dart type and
  a stored SQL type are compared at all.
- **`TomSqlFailureMode`** (+ `classifySqlFailure`, `sqlFailureCauses`) — whether
  a failed write is known not to have happened or merely unknown. Ambiguous is
  the default because the set of transport failures is open-ended and the set of
  "the server answered" is not.
- **`isLostConnectionFailure`** — whether a retry on another connection is worth
  one attempt, from the link state plus the cause chain. Deliberately not from the
  exception's message text, and deliberately not from its type alone: the driver
  raises one un-coded type for both a dropped link and a protocol desync.
- **`TomAggregateFunction`** and the aggregate fragments (`aggregate`,
  `aliased`, `groupByClause`, `havingClause`) — the whole SQL surface a grouped
  query renders through.
- **`TomQuery` / `TomGeneratedQuery`** and `TomSelect` / `TomCount` /
  `TomDelete` / `TomLiteralSelect` — query objects; `TomTypePersistenceInfo` /
  `TomTypedPersistenceBase` for the per-type metadata.
- **`SqlPlaceholderScan`** — the quote-aware `:name` scan the positional rewrite
  and the CRUD repository share, so neither mistakes a colon inside a literal
  for a bind. See
  [Finding Placeholders in Quoted SQL](#finding-placeholders-in-quoted-sql).
- **`TomSqlLexer`** — the package's one quote- and comment-aware SQL scanner:
  `endOfQuotedRun`, `commentOpensAt`, `endOfComment` and `splitStatements`. The
  driver uses it to refuse a multi-statement command
  ([One statement per call](#one-statement-per-call)); `db_migration`'s applier
  and DDL reader are written on it.
- **`TomSqlTableQualification`** — the table positions of the statements
  rendered inside `run` (`FROM`, `INSERT INTO`, `UPDATE`, `DELETE FROM`)
  qualified with a schema: the generated queries, subqueries, grouped selects
  and `TomFrameworkTable.insertRow` name their tables through `table`. A system
  table's repository runs its statements this way on a tenant's connection
  ([object_persistence.md](object_persistence.md#one-transaction-two-kinds)).
- **`TomDataSource`** (+ `TomPreparedStatement`, `TomDatasourceDriver`,
  `TomDataSourceInfo`) — the data-source/driver abstraction and registry.
- **`TomSqlDatasource`** (+ `TomSqlPreparedStatement`, `TomSqlRow`,
  `TomSqlResult` / `TomSqlResultValues`, `TomSqlLink`, `TomSqlBranch`,
  `tomSqlBindValue` / `tomSqlBindParams`, `tomSqlBranchId`,
  `tomSqlOwnsBranch` / `tomSqlBranchOpenedAt`, `TomSqlTwoPhaseRecovery`,
  `TomSqlDatasourceException`, `TomSqlConnectionLostException`) — everything a
  SQL driver does that does not depend on the database, once, including
  `withSessionLock`, the database-wide lock its holder's session releases, and
  the recovery of prepared branches. See
  [The SQL Drivers](#the-sql-drivers), [Session locks](#session-locks) and
  [Recovering prepared branches](#recovering-prepared-branches).
- **`TomStatementOutcome`** — what one execution of a prepared statement
  reported, returned by `TomPreparedStatement.run` rather than kept on the
  shared handle. See [What one execution reports](#what-one-execution-reports).
- **`MariaDbDatasource` / `MariaDbXADatasource` / `MariadbSqlDialect`** — the
  MariaDB implementation. See [The MariaDB driver](#the-mariadb-driver).
- **`PostgresDatasource` / `PostgresXADatasource` / `PostgresSqlDialect`** — the
  PostgreSQL 15+ implementation, and the dialect that renders the canonical DDL
  and the framework's conflicting writes in PostgreSQL's words. See
  [The PostgreSQL driver](#the-postgresql-driver) and
  [One declaration, every database](#one-declaration-every-database).
- **`TomReplicaRouting`** (+ `TomPrimaryReads`) — the read-replica routing
  rules a `TomSqlDatasource` with `replicas` applies to every statement, and
  the annotation pinning an entity's reads to the primary. See
  [Read Replicas](#read-replicas).
- **`TomConnectionPool`** (+ `TomConnectionPoolSettings`,
  `TomConnectionFactory`, `TomConnectionPoolException`) — the driver-neutral
  bounded pool both SQL drivers draw their connections from. See
  [The Connection Pool](#the-connection-pool).
- **`TomConnectionBudget`** — a cap several pools share, checked per
  connection; the tenant pools' is `tenancy`. See
  [Connection budgets](#connection-budgets).
- **`TomFrameworkTable` / `TomFrameworkColumn` / `TomFrameworkKey`** (+
  `unknownFrameworkColumns`) — the single declaration of a table the *framework*
  owns (the scheduler's queue and lease, the blob store's pair, the audit
  trail), from which its `CREATE TABLE`, its projections and its row writes are
  all derived, in each database's own words. See [Framework-Owned Tables](#framework-owned-tables) and
  [Schema Convergence](db_migration.md#schema-convergence).
- **`TomSchemaProvisioning`** — creates a store's tables once, however many
  first calls arrive together; see
  [Creating a store's tables once](#creating-a-stores-tables-once).

## Not Yet Implemented

- **A `DATE` or `TIME` column does not carry a zone, so a value read back from
  one has none.** Both are stored as the components the value labels — the 5th
  is written as the 5th, 14:30 as 14:30 — which is what makes the column
  orderable and comparable in SQL, and there is nowhere in `'2026-07-05'` or
  `'14:30:00'` to put `Pacific/Kiritimati`. So the reading survives the round
  trip and the anchoring does not: the value comes back anchored in UTC. A
  deployment that needs the zone stores `TomZonedDate.toString()` /
  `TomZonedTime.toString()` — the `@D@…` / `@T@…` form, which carries it — in a
  text column; both readers accept that form as well as the native one.
  <!-- pinned: test/documented_limitations_test.dart › a DATE read back keeps its components and is anchored in UTC -->
- **A `TIME` column may hold an interval, and this module will not read one.**
  MariaDB's `TIME` spans -838:59:59 to 838:59:59 because it doubles as a
  duration type. `TomZonedTime` holds a clock reading, so a column value past 23
  hours raises a `FormatException` rather than wrapping into the next day —
  wrapping would turn a modelling mistake into a plausible wrong answer. Store a
  duration as an integer count of its unit.
  <!-- pinned: test/mariadb_row_mapping_test.dart › a TIME column holding an interval is not a time of day -->
- **`run` is yours to answer, and only you can.** `TomPreparedStatement.run`
  is abstract, and the `TomStatementOutcome` it returns has no defaults. The
  generated key belongs to the connection the insert ran on, and the driver is
  the only layer that knows which connection that was; the affected-row count
  is what callers return as *the* answer to "how many rows went", and what a
  versioned update reads as a conflict. A default would let a driver stay
  silent and have the silence read as a real answer. Return what the
  execution's own result reported, on every path including a retry — see
  [What one execution reports](#what-one-execution-reports).

  Every member of the contract is abstract, and `datasources_test.dart` holds it
  there: a member that grows a body is one a driver can leave unanswered while
  the layers above read the default as its answer.
  <!-- unpinned: decision — abstract by design: only the driver knows the connection -->
- **A prepared branch is recognised by the coordinates in its id.** A recovery
  resolves only the branches whose id names its data source's database, host
  and port as configured. A branch opened through a data source configured with
  another host name for the same server, or prepared by a program that does not
  build its ids with `tomSqlBranchId`, is not this data source's and is left
  for whoever owns it — at the server, by hand, when nobody does (`XA RECOVER`
  / `XA COMMIT` on MariaDB, `pg_prepared_xacts` / `COMMIT PREPARED` on
  PostgreSQL). See [Recovering prepared branches](#recovering-prepared-branches).
  <!-- pinned: test/transaction_recovery_test.dart › a branch id names its data source and when it was opened -->
- **Read-your-writes holds on one node.** The writes that keep a principal's
  reads on the primary for `replicaStickinessMs` are remembered by the process
  that ran them, not shared across a cluster, so a request served by another
  node within a replica's lag can read data that is not yet there. A
  deployment that needs read-your-writes across nodes routes a user's requests
  to one node, marks the entity `@TomPrimaryReads`, or reads through
  `TomReplicaRouting.primary` — see
  [Read-your-writes, and its limit](#read-your-writes-and-its-limit).
  <!-- unpinned: decision — per-process stickiness; a shared record would put a store on every write -->

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | `connection_pool.dart`, `sql_datasource.dart`, `mariadb_datasource.dart`, `postgres_datasource.dart`, `read_replicas.dart`, `table_qualification.dart` | `Completer` and `Timer`: a caller waiting for a connection and its acquire timeout, and a statement waiting for its transaction's start; `Zone`: the zone marking a transaction's own lifecycle statements, the zones marking read-only work, a forced primary and a repository read, and the zone a statement's table positions are qualified in |
| `dart:collection` | dart | `connection_pool.dart`, `sql_datasource.dart` | `Queue` for the pool's waiters, and identity-keyed `HashMap`s for lent connections and each transaction's branch |
| `dart:convert` | dart | `postgres_datasource.dart` | `utf8` and `jsonEncode`, rendering a `bytea` or a JSON value into the text convention |
| `dart:math` | dart | `mariadb_datasource.dart`, `postgres_datasource.dart` | `Random`, the per-process tag in a two-phase branch id |
| `dart:typed_data` | dart | `postgres_datasource.dart` | `Uint8List`, a `bytea` value as PostgreSQL's client delivers it |
| `meta` | package | `sql_datasource.dart` | `@protected` on the members a driver supplies or calls |
| `mysql_client` | package | `mariadb_datasource.dart`, `sql_failure_mode.dart` | the MariaDB / MySQL client used by `MariaDbDatasource`, and its `MySQLServerException` |
| `postgres` | package | `postgres_datasource.dart`, `sql_failure_mode.dart` | the PostgreSQL client used by `PostgresDatasource`, and its `ServerException` |
| `tom_core_kernel` | package | 9 of 19 files | `TomBaseException` (walked to find the driver exception at the root of a failure chain), `TomObject`, `tomReflector` / `ClassMirror` / `InstanceMirror`, `TomException`, `TomZonedDate` / `TomZonedTime`, `TomExecutionContext`, `runChecked` / `runCheckedSync`, `tomLog`, `TomTracing` / `TomSpanKind` (a statement's span); `tomNow` / `tomSystemNow`, the clocks its time reads go through |
| [little_things](little_things.md) | module | `connection_pool.dart`, `datasource_initialization.dart`, `sql_datasource.dart` | `TomServerException` |
| [object_persistence](object_persistence.md) | module | `sql_datasource.dart`, `sql_dialects.dart`, `read_replicas.dart` | `TomAnnotationAnalyzer` (also reading `@TomPrimaryReads` off an entity), `TomColumnInformation`, `TomDbTable`, `DbCol`, `TomQuerySentenceCompiler`, `TomGroupedSelect` / `TomGroupedRow`, `TomFieldEncryption` (decrypting an entity's encrypted columns, and the raw read) |
| [transactions](transactions.md) | module | `datasource_initialization.dart`, `sql_datasource.dart`, `mariadb_datasource.dart`, `postgres_datasource.dart`, `framework_table.dart`, `read_replicas.dart` | `TomTransactionParticipant` for the contract `TomDataSource` implements, `TomTransaction` for the one a driver is handed on enlistment (which is where `isReadOnly` becomes a `READ ONLY` begin statement), `TomTransactionManager.runInTransaction` for `TomFrameworkTable.replaceRow`'s two statements, and `TomTransactionManager.getCurrentTransaction` for whether the running transaction is read-only work; `TomPreparedBranchHolder` and `TomTwoPhaseRecoverable`, the two roles `TomSqlTwoPhaseRecovery` gives a two-phase driver in recovering its prepared branches |
