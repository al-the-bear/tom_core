# Database Migration Module

Versioned, file-driven schema migrations. A directory tree describes the
migrations for each data source and schema; the orchestrator
(`TomDbMigrations`) walks it and applies each script through a
database-specific migrator (`TomDbMigrator`), which records what it applied so
re-runs are idempotent and edits to past migrations are detected. Two SQL
implementations are provided on one database-neutral base
(`TomSqlMigrationAdaptor`): MariaDB (`MariadbMigrationAdaptor`, for the
`mariadb` and `mariadb_xa` data-source types) and PostgreSQL
(`PostgresMigrationAdaptor`, for `postgresql` and `postgresql_xa`). A migration
with a down script beside it can be [rolled back](#rolling-migrations-back).

## Table of Contents

- [Overview](#overview)
  - [The migration engine](#the-migration-engine)
  - [The convergence checks](#the-convergence-checks)
  - [The shared schema model and DDL replay](#the-shared-schema-model-and-ddl-replay)
- [Migrations and Tenancy](#migrations-and-tenancy)
- [The Directory Layout](#the-directory-layout)
  - [One File per Migration](#one-file-per-migration)
  - [What a Schema Directory May Hold Besides Migrations](#what-a-schema-directory-may-hold-besides-migrations)
  - [One Migration per Version](#one-migration-per-version)
  - [Environment Tags](#environment-tags)
  - [Down Scripts](#down-scripts)
  - [The Tree Root Has to Be There](#the-tree-root-has-to-be-there)
- [Running Migrations](#running-migrations)
  - [One run per database at a time: the migration lock](#one-run-per-database-at-a-time-the-migration-lock)
  - [Tenants, by their type](#tenants-by-their-type)
  - [When migrations run](#when-migrations-run)
  - [Where the last run stands](#where-the-last-run-stands)
- [Rolling Deploys: Version Skew](#rolling-deploys-version-skew)
  - [Expand, then contract](#expand-then-contract)
  - [The system schema at start](#the-system-schema-at-start)
  - [A tenant behind or ahead](#a-tenant-behind-or-ahead)
- [Migration Kinds and Invasive Runs](#migration-kinds-and-invasive-runs)
  - [An invasive run](#an-invasive-run)
  - [Snapshots](#snapshots)
- [Adaptor Discovery](#adaptor-discovery)
- [The SQL Adaptors](#the-sql-adaptors)
  - [The outcome row is written with bound parameters](#the-outcome-row-is-written-with-bound-parameters)
  - [A failed script: recorded on MariaDB, rolled back on PostgreSQL](#a-failed-script-recorded-on-mariadb-rolled-back-on-postgresql)
  - [Reference migrations for PostgreSQL and SQLite](#reference-migrations-for-postgresql-and-sqlite)
- [Idempotency and Stability](#idempotency-and-stability)
  - [A recorded failure stops the next run](#a-recorded-failure-stops-the-next-run)
  - [The checksum has to outlive the process that wrote it](#the-checksum-has-to-outlive-the-process-that-wrote-it)
  - [An unreadable checksum is not an edited migration](#an-unreadable-checksum-is-not-an-edited-migration)
- [Repairing a Failed Migration](#repairing-a-failed-migration)
  - [Remove, or mark resolved](#remove-or-mark-resolved)
  - [From the command line](#from-the-command-line)
  - [What repair refuses](#what-repair-refuses)
- [Rolling Migrations Back](#rolling-migrations-back)
  - [What is checked before anything is undone](#what-is-checked-before-anything-is-undone)
  - [A failed down script: left half-way on MariaDB, rolled back on PostgreSQL](#a-failed-down-script-left-half-way-on-mariadb-rolled-back-on-postgresql)
  - [Rolling back from the command line](#rolling-back-from-the-command-line)
  - [What a rollback refuses](#what-a-rollback-refuses)
- [Schema Convergence](#schema-convergence)
  - [The Application's Entities](#the-applications-entities)
  - [When the Entity Model Contradicts Itself](#when-the-entity-model-contradicts-itself)
  - [A Version Column Must Hold a Value](#a-version-column-must-hold-a-value)
  - [Replaying the Chain: What the Guards Mean](#replaying-the-chain-what-the-guards-mean)
  - [What the Reader Refuses to Guess At](#what-the-reader-refuses-to-guess-at)
  - [Down Scripts Are Replayed Too](#down-scripts-are-replayed-too)
  - [The Framework's Own Tables](#the-frameworks-own-tables)
  - [The Four Places a Column Name Could Have Been Spelled](#the-four-places-a-column-name-could-have-been-spelled)
  - [What the Live Check Adds](#what-the-live-check-adds)
  - [Pinning the Entity-Owned Migrations](#pinning-the-entity-owned-migrations)
- [What Returns a Future, and Why](#what-returns-a-future-and-why)
- [Reading raw SQL: one lexer, not five](#reading-raw-sql-one-lexer-not-five)
  - [Structure comes from tokens, never from `indexOf`](#structure-comes-from-tokens-never-from-indexof)
- [Verification](#verification)
- [Core Components](#core-components)
- [Not Yet Implemented](#not-yet-implemented)
- [Dependencies](#dependencies)

---

## Overview

The module has two halves, and which one a type belongs to is the first thing
worth knowing about it. The **engine** brings a database up to date: it walks a
directory tree, applies the pending scripts, and records what it applied. The
**checks** answer a different question — *does this chain build the shape the
rest of the code expects* — and answer it with no database at all, by replaying
the chain's DDL text into an in-memory model. Between them sits a third group
that is neither: the schema vocabulary and the SQL reading both halves are built
on. A single flat list hides that structure, and a reader who cannot tell the
replay types from the engine types has to open the source to find out which of
them run against a live server.

### The migration engine

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomDbMigrations` | class | The orchestrator; `migrateAll(root)` migrates the system schema, then every tenant by its type; `migrateTenant(id)` migrates one tenant's target, as `TomTenancy.addTenant` does when it onboards |
| `TomDbMigrator` | abstract class | The per-database migrator contract (`initializeMigration` / `applyMigration` / `reset`, and `withMigrationLock` / `repair` / `rollback`) |
| `TomMigrationRepair` | enum | What `repair` does with a migration recorded as failed: `remove` it or `markResolved` |
| `TomDbMigrationAdaptor` | class | Binds a migrator to its data-source types (`type` and `alsoServes`) for reflection discovery |
| `TomMigrationScript` | class | One migration's description, up script and down script, as a rollback reads them from the tree |
| `TomMigrationFileName` | class | A migration file name parsed into version, description and environment tags |
| `TomSqlMigrationAdaptor` | abstract class | Everything a SQL migrator does that does not depend on the database: the versioning history, checksum stability, rebinding per schema, the migration lock, the repair of a failed record and the checks of a rollback |
| `MariadbMigrationAdaptor` | class | The MariaDB migrator, for `mariadb` and `mariadb_xa` |
| `TomTransactionalSqlMigrationAdaptor` | abstract class | A SQL migrator for a database that rolls DDL back: a script and its version row in one transaction, the script split by the data source's dialect |
| `PostgresMigrationAdaptor` | class | The PostgreSQL migrator, for `postgresql` and `postgresql_xa` — a script and its version row in one transaction |
| `SqliteMigrationAdaptor` | class | The SQLite migrator, for `sqlite` (the driver is `tom_core_datasource_sqlite`'s) — a script and its version row in one transaction |
| `TomDbVersion` | class | One row of a `<schema>_versioning` table |
| `TomMigrationRun` | class | One target of a `migrateAll` call — `system`, `shared:<type>` or `tenant:<id>` — with its state, tenants, start, end and error (`TomDbMigrations.runs`) |
| `TomMigrationRunState` | enum | `notRun`, `running`, `succeeded`, `failed` or `rolledBack` — what the framework readiness check reads |
| `TomMigrationTargetKind` | enum | What a target is: the `system` schema, a type's `shared` schema, or one `tenant`'s own |
| `TomMigrationResult` | class | Every target's run of one `migrateAll` call, with `succeeded`, `failed`, `rolledBack` and `runOf` |
| `TomMemoryDbMigrator` | class | A migrator that records what it applies instead of running SQL — for tests and examples of the orchestration |
| `TomSchemaVersionCheck` | class | How the system schema or a tenant's schema stands against the code's migration versions, with the kind markers (`-- tom:expand`, `-- tom:invasive`, `kindOf`, `withoutKindMarker`) and their arithmetic |
| `TomMigrationKind` | enum | What a migration declares it does: `expand` or `invasive` |
| `TomSchemaSnapshotter` | abstract interface class | Takes, restores and discards the snapshot of a schema before an invasive migration (`TomDbMigrations.snapshotter`) |
| `TomSchemaSnapshot` | class | One snapshot: the data source, the schema, where the snapshot is and when it was taken |
| `TomSqlSchemaSnapshotter` | class | The default snapshotter: a copy inside the same MariaDB, PostgreSQL or SQLite database |
| `TomSnapshotNameRow`, `TomSnapshotObjectRow`, `TomSnapshotOwnedSequenceRow`, `TomSnapshotSequenceRow`, `TomSnapshotConstraintRow`, `TomSnapshotGrantRow` | class | The catalogue rows the snapshotter reads |
| `TomSchemaSkew` | enum | `current`, `behind`, `aheadCompatible` or `aheadIncompatible` — whether a schema serves the code |
| `TomChainVersion` | typedef | A chain's highest version and the lowest code version a schema at it serves |
| `TomDbMigrationException` | class | Orchestration / discovery / parsing failures |
| `TomSqlMigrationException` | class | SQL migration failures, whichever adaptor raised them |
| `MariadbMigrationException` / `PostgresMigrationException` / `SqliteMigrationException` | class | Its MariaDB, PostgreSQL and SQLite subtypes |

### The convergence checks

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomSchemaConvergenceCheck` | class | The comparison: entity model against migration chain, or against a live database |
| `TomEntitySchemaReader` | class | Reads the schema the `@TomDbTable` entity classes expect |
| `TomLiveSchemaReader` | class | Reads the schema a connected database's tables actually have, from its catalogue |
| `TomSchemaConvergenceReport` | class | What one `<datasource>/<schema>` pair was checked against, and how it disagreed |
| `TomSchemaDivergence` | class | One disagreement: kind, table, column, origin, message |
| `TomSchemaDivergenceKind` | enum | Which of the twelve disagreements it is — each a different culprit |
| `TomFrameworkSchemaCheck` | class | The same comparison for the tables the framework itself owns |
| `TomInformationSchemaColumnRow` | class | One `information_schema.COLUMNS` row, as `TomLiveSchemaReader` reads it |
| `frameworkOwnedTables` | function | Every framework-owned table, at its default name |
| `frameworkSystemTables` / `frameworkTenantTables` | function | The framework-owned tables of one kind: the system tree's and the tenant tree's |

### The shared schema model and DDL replay

Both halves compare through one vocabulary, so a difference between them is a
real disagreement rather than two spellings of the same thing.

| Type | Kind | Purpose |
| --- | --- | --- |
| `TomSchemaDdlReader` | class | Replays a chain of artifacts into the schema it produces |
| `TomMigrationArtifact` | class | One migration artifact as the reader consumes it — a basename and its SQL |
| `TomDdlReplayResult` | class | That schema, together with whatever would not replay |
| `TomDdlReplayError` | class | One statement that could not be replayed — reported, never thrown |
| `TomSchemaModel` | class | A whole schema, in the one vocabulary both sides are reduced to |
| `TomSchemaTable` | class | One table: its columns, primary key and origin |
| `TomSchemaColumn` | class | One column: its type family, declared type and origin |
| `TomSchemaBuilder` | class | The mutable accumulator both sides build their model through |
| `TomSqlTypeFamilyCompatibility` | extension | How much difference between two type families still counts as agreement |

## Migrations and Tenancy

Migrations and tenancy are one path, described from the tenancy side in
[tenancy.md](tenancy.md#tenancy-and-migrations-end-to-end). This guide holds
its migration steps: the system tree and one tree per tenant type under one
root ([The Directory Layout](#the-directory-layout)); `migrateAll`, which the
start runs after it installed the tenancy — the system schema first, then each
type's shared schema and every tenant of its own
([Tenants, by their type](#tenants-by-their-type)); and the version guard that
keeps a node from serving a schema its code does not fit
([Rolling Deploys](#rolling-deploys-version-skew)). Which tables a type's tree
must create, and what the start refuses, is in
[tenancy.md](tenancy.md#what-the-start-refuses);
[`multi_tenant_sample`](../../tom_core_samples/multi_tenant_sample/README.md)
runs both halves live on MariaDB and PostgreSQL.

## The Directory Layout

One **migration root** holds two trees: `system/` for the system schema, keyed
by **data-source name** then **schema name**, and `tenant/` for the tenants'
tables, keyed by **tenant type** then **data-source name**:

```text
migrations/
  system/
    main/                   # a registered TomDataSourceInfo name
      app/                  # a history of that data source's own schema
        [1]-create_users.sql
        [2]-add_orders.sql
      audit/                # a second history in the *same* schema
        [1]-create_audit_log.sql
    reporting/
      analytics/
        [1]-create_facts.sql
  tenant/
    standard/               # a tenant type
      main/                 # a data source the type routes
        [1]-create_invoice.sql
    enterprise/
      main/
        [1]-create_invoice.sql
        [2]-create_contract.sql
```

`system/` is applied to the **system schema** — each registered data source
itself, never routed. A data source may hold **any number of histories**, as
`main` does above: each `<schema>` folder keeps its own versioning table,
`<schema>_versioning`, so the `[1]` under `audit` and the `[1]` under `app` are
unrelated migrations that both apply.

A type's tree has no schema level. It is applied to every **target** of the
type — the type's shared schema once, for its shared-isolation tenants, and the
schema or database of each tenant with one of its own — under the history
`tenant_<type>` (`TomDbMigrations.tenantHistoryLabel`), so each target keeps
its own `tenant_<type>_versioning` table, apart from the system tree's even
where the type's shared schema is the system schema (the type `default`). A
type that names its own tree (`TomTenantType.migrations`) is read from there
instead of `<root>/tenant/<type>`.

A non-tenant application has `system/` only — and `tenant/default/` when it has
tenant tables, applied to the registered data sources as the implicit tenant's
shared schema. The root holds nothing else: a folder at the root other than
`system/` and `tenant/` — a data-source folder of a flat tree among them — is
refused with `db_migration.layout.unknown_entry` before anything runs.

Each file name must match

```text
[<numeric version>]-<description>[@<env>[,<env>...]].<anyfileextension>
```

which is the grammar `parseMigrationFileName` quotes back when it refuses a
name. The description is letters and underscores (`[a-zA-Z_]+`) — no digits —
and the `@<env>` tag is **optional**: `[3]-demo_seed@dev.sql` applies only under
the `dev` environment, `[3]-demo_seed@dev,test.sql` under either, and an
untagged name applies everywhere. A name that does not match aborts the run with
a `TomDbMigrationException` keyed
`db_migration.migration.illegal_filename_in_migrations_directory`; see [Environment Tags](#environment-tags) for what
the tag does.

Within a schema, files are applied in **ascending numeric version order** — so
`[2]` precedes `[10]`, which is exactly where numeric order and name order
disagree.

### One File per Migration

The extension is not part of a migration's identity: a migration *is* its
basename, which is what the version ordering, the environment tag and the
recorded applied-version history are all read from. Two files in one schema
directory that differ only in extension therefore claim the same migration, and
the run aborts naming both paths:

```text
app/
  [3]-add_index.sql
  [3]-add_index.ddl     # both claim "[3]-add_index" → the run aborts
```

```text
Duplicate migration filename in migrations directory: [3]-add_index.
A migration is identified by its filename without extension, so
…/[3]-add_index.ddl and …/[3]-add_index.sql cannot be told apart.
Remove or rename one.
```

The key is `db_migration.migration.duplicate_migration_basename`.

The alternative is not a tie-break but a coin toss. Collecting the directory
into a map keyed by basename means the second file the listing yields
overwrites the first, and the run continues as though the directory had always
held one — with no record of which of the two ran, and no guarantee that the
next machine, whose file system enumerates the directory differently, makes the
same choice.

What turns that from untidy into dangerous is the shape of the names involved.
An editor or a merge leaves `[3]-add_index.orig` beside `[3]-add_index.sql`,
and `.orig` strips to exactly the same basename — so the *backup* can be the
file that wins, and the migration it was a backup of never runs. The failure is
silent at every stage: the engine records version 3 as applied, the checksum it
stores is the backup's, and the schema is left in a state no artifact in the
tree describes.

Aborting is also the rule this module already follows everywhere else. A file
whose name it cannot parse does not get skipped — it stops the run, on the
reasoning that a surprising file in a migrations directory is far more likely to
be a migration nobody noticed was not running than deliberate clutter. A
duplicate is that same hazard with a sharper edge, and gets the same answer.

The rule is enforced by one function, `TomDbMigrations.collectMigrationFiles`,
which both the engine and the [convergence check](#schema-convergence) collect
through — for the same reason they share the name parser and the ordering. A
check that quietly read one of two colliding files would report on a chain the
engine refuses to apply, which is worse than either behaviour on its own.

### What a Schema Directory May Hold Besides Migrations

Refusing a name it cannot parse is the rule this module follows, and it stays.
But the argument for it — a surprising file in a migrations directory is more
likely a migration nobody noticed was not running than deliberate clutter — is
about files **a developer put there**. It does not reach the ones an operating
system, a file explorer or an editor writes without being asked, and for those
the refusal is a hard startup failure whose fix is to delete a file the operator
did not create.

Two classes are therefore skipped, and only two:

| Skipped | Why |
| --- | --- |
| Any **dot-file** — `.DS_Store`, `.gitkeep`, `.gitignore`, the swap file an editor leaves beside the migration it has open | A dot-file is hidden by convention on every platform this runs on, which is as close as a file system comes to saying "not content" |
| The fixed list `readme.md`, `thumbs.db`, `desktop.ini`, matched case-insensitively | Each is written by something other than the author of the chain: a file explorer, or a person documenting the directory |

Everything else is collected, and so must parse. That is the point of drawing
the line here rather than at the extension:

```text
app/
  [3]-add_index.sql     # applied
  [3]-add_index.sqll    # a mis-typed migration → reported, not skipped
  [3]-add_index.orig    # an editor's backup   → reported as a duplicate
  README.md             # ignored
  .DS_Store             # ignored
```

An extension filter — "only `.sql` counts" — would be simpler to state and would
make the first two invisible, which is exactly the failure the abort exists to
prevent: the file that was meant to run simply would not, and nothing would say
so. A file a developer put there under a name that is neither a migration nor
recognised clutter still stops the run.

The rule is one predicate, `TomDbMigrations.isNotAMigrationFile`, applied inside
`collectMigrationFiles` — so the engine and the
[convergence check](#schema-convergence) ignore the same files, and it is
applied *before* the duplicate-basename check, so an ignored name can never be
reported as half of a collision.

### One Migration per Version

The rule above is about files that cannot be told apart *as files*. Two files
can also be perfectly distinct and still claim the same migration, by sharing a
version number:

```text
app/
  [1]-schema.sql
  [1]-seed.sql          # distinct basenames, one version → the run aborts
```

```text
Duplicate migration version in migrations directory: version 1 is claimed by
both [1]-schema and [1]-seed. A migration is recorded and skipped by its
version, so two files sharing one cannot be told apart once they are applied.
Renumber one of them.
```

The version is the whole of a migration's *recorded* identity. The versioning
table stores it, and `applyMigration` decides "already applied" by scanning the
loaded history for it — so two migrations sharing a version are two rows that no
later run can attribute to the right file.

Left unguarded the pair fails in three stages, and only the first is visible
while it is happening:

1. **Both apply, in one pass.** A migrator's applied-version list is a snapshot
   taken by `initializeMigration` and is deliberately not extended as
   `applyMigration` runs, so the second call cannot see what the first just did
   and the skip check does not fire.
2. **In an order nothing defines.** Ordering is by version, and these two
   compare equal, so which runs first is whatever the sort left them in — a
   `[1]-seed` can run before the `[1]-schema` that creates the table it inserts
   into, and differently on the next machine.
3. **The next run cannot proceed at all.** The table now holds two rows for
   version 1. The skip check stops at the first row it finds whatever file it is
   being offered, so one of the two migrations is compared against the other's
   description and script — and the run aborts reporting a description or
   checksum mismatch. That message means "a past migration was edited", which is
   not what happened; the operator is sent looking for a change to a file nobody
   touched.

So the collision is refused while it is still a pair of filenames, by
`TomDbMigrations.orderMigrationNames`, as
`db_migration.migration.duplicate_migration_version` naming both files. Two details of *how* it is refused are
deliberate:

- **The comparison is on the parsed integer**, not the bracketed text, so `[1]`
  and `[001]` collide as they should. Leading zeroes are formatting, not
  identity.
- **The check runs before environment selection**, so an untagged `[1]-schema`
  and a `[1]-seed@dev` are refused even on a box that would only apply one of
  them. A tag decides which of the pair runs *here*; it does not give them
  separate rows in the history they share, and a box switched between
  environments (which [environment tags](#environment-tags) explicitly support)
  meets the other one's row. A tree that is valid on production and broken on a
  developer's machine is exactly the failure this module refuses to allow.

  Placing it before selection is what makes the answer *environment-independent*,
  and that matters for the [convergence check](#schema-convergence) as much as
  for the engine. The check filters the chain by an environment too —
  `TomSchemaConvergenceCheck` takes one and defaults it to the active name — so
  had the duplicate check run after selection, the same tree would be pronounced
  sound when the check ran under `prod` and unsound under `dev`. Refusing the
  pair while it is still two filenames gives both tools one answer.

### Environment Tags

A migration may name the environments it belongs to by appending
`@<env>[,<env>...]` to its description. The tag is matched against the **active
environment name** — `TomDbMigrations.resolveActiveEnvironment()`, resolved
through `TomRuntime` rather than a raw environment-variable read:

```text
app/
  [1]-create_users.sql          # untagged → applies in every environment
  [2]-demo_seed@dev.sql         # only under `dev`
  [3]-add_indexes.sql           # untagged
  [4]-fixtures@dev,test.sql     # under `dev` or `test`
```

**Untagged is the safe default.** A migration with no tag applies everywhere, so
schema never becomes environment-scoped by accident — the tag is something you
opt into for the data you did *not* want in production. Matching is on the
environment name directly, with no hierarchy walk: a `@dev` migration is skipped
under `prod` and applied under `dev`, and nothing makes `dev` a "kind of" any
other environment. When no environment has been initialized at all, the engine
falls back to `defaultTomEnvironment`, under which only untagged migrations
apply — the production-safe reading of an unanswerable question.

The rule is spelled in two places, one per file and one per chain.
`TomMigrationFileName.appliesInEnvironment(name)` is the whole predicate — true
when the tag list is empty, or when it contains `name` — and
`TomDbMigrations.selectForEnvironment(ordered, name)` applies it across an
already-ordered chain, preserving order. Selection is therefore the **last**
step: the names are parsed, checked for duplicate versions and sorted by version
first, and only the surviving order is filtered. Nothing is reordered by being
tagged.

Skipping is a **pure omission**. The applied-version bookkeeping is untouched —
a skipped migration is not recorded as applied, failed, or anything else — so
re-running in the same environment skips it again and stays idempotent, and
switching environments later finds it still pending rather than already spent.

A tagged migration still occupies its version number in the schema's single
history — the tag decides *whether* it runs, not which number it takes — so
`[2]-demo_seed@dev` and an untagged `[2]-add_orders` are the same migration
claiming one slot, not two alternatives.

Skipping is therefore not the same as not existing, and the difference shows up
as a history that is not in version order. A box that ran the tree above under
`prod` applied `[1]` and `[3]` and skipped the other two; switched to `dev`, it
applies `[2]` and `[4]` next, leaving `1, 3, 2, 4` in installation order. That
is why
`initializeMigration` hands back the applied list in installation order rather
than a single "current version" — see [Running
Migrations](#running-migrations).

### Down Scripts

A migration may have a **down script** beside it: a file named after the
migration's basename plus `.down`, which undoes it.

```text
app/
  [1]-create_users.sql
  [2]-add_orders.sql
  [2]-add_orders.down.sql       # undoes [2]-add_orders
  [3]-demo_seed@dev.sql
  [3]-demo_seed@dev.down.sql    # the environment tag stays in the name
```

The suffix is `TomDbMigrations.downSuffix` (`.down`), and
`TomDbMigrations.isDownMigration(basename)` recognises a down script by its
basename without extension. Like a migration, a down script is identified by
its basename, so its extension is free and two down scripts for one migration —
`[2]-add_orders.down.sql` and `[2]-add_orders.down.ddl` — are refused with
`db_migration.migration.duplicate_migration_basename`, naming both paths.

A down script is not a migration. `collectMigrationFiles` skips it, so the
forward run never applies one and the [convergence check](#schema-convergence)
never replays one into the chain it compares; `collectDownMigrationFiles`
collects them, keyed by the basename of the migration each undoes, for a
[rollback](#rolling-migrations-back) and for the convergence check, which
[replays each one](#down-scripts-are-replayed-too) to see that it undoes its
migration. A down script is optional: a migration without one runs forward and
cannot be rolled back.

### The Tree Root Has to Be There

A migrations directory a tool is *told* to walk is an **input**, not content.
Handed a path that does not exist, both `TomDbMigrations.migrateAll` and
`TomSchemaConvergenceCheck.checkAll` / `checkSchema` abort with
`db_migration.migration.migrations_directory_not_found`:

```text
Migrations directory not found: migrations (resolved to
/srv/app/build/migrations). The migration tree has to exist where it is
configured — check the path and the working directory the process was started
in.
```

A **relative** path is reported with what it resolved to as well, because its
most common cause is the right path read from the wrong working directory, and
the path on its own cannot tell that apart from a typo. An absolute path is
already unambiguous and is not repeated.

Tolerating the absence is the worst of the available answers, because *both*
tools then succeed while having done nothing:

- the engine walks zero data sources, applies zero migrations, and returns
  normally — so the server boots reporting migrations complete against a
  database that was never touched;
- the check returns an empty report list, which no call site can distinguish
  from "every pair converged". A CI gate written as
  `reports.every((r) => r.converged)` passes **vacuously** on a path that was
  never read.

The two tools also have to agree. Before this rule they did not: the check
returned `[]` while the engine surfaced a raw `PathNotFoundException` — a
`dart:io` type from outside this module's exception family, carrying no key and
no mention of migrations, so a caller matching on `TomDbMigrationException` saw
a mistyped path as an unrelated crash. Two entry points over one tree cannot
hold different opinions about whether the tree being absent is a failure.

Three things are deliberately **not** errors:

| Case | Behaviour | Why |
| --- | --- | --- |
| The root exists but is empty | No migrations run; no reports | "Nothing to migrate yet" is a legitimate state for a project whose migrations have not been written. |
| The root has no `system/` or no `tenant/` | That tree is not applied | A deployment without tenants has no `tenant/`; one whose system schema a DBA provisions may have no `system/`. |
| A datasource directory holds no schema sub-directories | Nothing runs | Same reason; the walk simply has no schemas to visit. |
| A `<datasource>/<schema>` pair is absent below an existing root | `readChain` yields an empty chain | This is content below a root already proven to exist, and an empty chain lets `verify` report every entity as *missing from the migrations* — a precise finding, which is what the check exists to produce. An exception here would replace that finding with a crash. |

The guard is one function, `TomDbMigrations.requireMigrationsDirectory`, shared
by the engine and the check for the same reason `collectMigrationFiles` and the
name parser are.

The engine checks the path **before** scanning for adaptors, so a caller who
gets the path wrong is told about the path rather than about reflection not
being initialised.

On the check's side the refusal is raised by the call rather than delivered in a
future — `checkAll` and `checkSchema` are synchronous. That is what keeps it
un-ignorable: a future-returning check hands a caller who forgets an `await`
precisely the vacuous pass this guard exists to prevent, with the exception
surfacing later as an unhandled rejection nothing is watching.

## Running Migrations

```dart
// Data sources must already be registered (see the datasources module), and
// the tenancy installed when the deployment has one:
await TomDataSourceInfo.initializeDatasourceInfo(config);

// The system schema, then every tenant by its type:
final result = await TomDbMigrations.migrateAll('migrations');
if (!result.succeeded) tomLog.warn('Not every tenant migrated: $result');
```

`TomDbMigrations.migrateAll(root, {parallelism, tenant, migrators})` checks the
whole tree first — the root exists, holds only `system/` and `tenant/`, every
type folder names a declared type (`db_migration.tenant.undeclared_type`) and
every data-source folder of a type tree is one the type routes
(`db_migration.tenant.unrouted_datasource`, because its tenant tables would
otherwise land in the system schema) — and then, in order:

1. **The system schema.** For each `<datasourceName>` under `system/` it
   resolves the registered data source itself, unrouted (missing →
   `db_migration.migration.no_datasource_info_found`), and a migrator for its
   `type` (missing →
   `db_migration.migration.no_migrator_found_for_datasource_type`), and hands
   both to `TomDbMigrations.migrateDataSource`, which takes the data source's
   [migration lock](#one-run-per-database-at-a-time-the-migration-lock) and
   walks the schemas while holding it. **A failure here is fatal**: it is
   recorded and rethrown, and nothing else runs.
2. **Each type's shared schema**, once, for the type's shared-isolation
   tenants.
3. **Each tenant with a schema or database of its own**, by its type's tree.

Steps 2 and 3 are described in [Tenants, by their type](#tenants-by-their-type).
Each target gets a migrator of its own (`TomDbMigrations.newMigratorFor`), so
targets migrated at once share no binding; `migrators` replaces that factory —
a test passes a `TomMemoryDbMigrator`, which records the versions it applies
per `<datasource>/<history>` in a map its instances share and runs no SQL. It
fails a migration named in its `failing` set with
`db_migration.memory.apply_failed`, a migration applied to a pair it is not
bound to with `db_migration.memory.not_initialized`, and a rollback of a version
without a down script with `db_migration.memory.no_down_script`.

Then, **for each history under a data source**, the walk:

1. calls `reset()`, releasing whatever `(data source, history)` pair the
   migrator was serving before;
2. calls `initializeMigration(dsi, schemaName)`, binding it to this pair and
   loading *this history's* applied versions;
3. parses each file's version/description and calls
   `applyMigration(dsi, schemaName, version, description, sql)` in ascending
   version order.

The reset/initialise pair runs **once per history, not once per data source**.
A migrator's applied-version state belongs to a `(data source, history)` pair:
one data source routinely holds several, each with its own `<schema>_versioning`
table, so two may legitimately both be at version 1. A migrator that carried
the first's history into the second would read the second's version 1 as
already applied and skip it silently. The SQL adaptors enforce the same
invariant from their own side — see below. `TomDbMigrations.migrateTree` applies
one chain of a type tree the same way, under its `tenant_<type>` history.

### One run per database at a time: the migration lock

Several replicas of one server starting together each run `migrateAll`
against the same database. Without arbitration each reads an applied-version
history that predates the others, and each applies the same scripts: a
`CREATE TABLE` meets a table another process created a moment earlier, and the
versioning table gains a row per process for one version. So
`migrateDataSource` runs every schema of a data source under that data source's
**migration lock**, `TomDbMigrator.withMigrationLock(dsi, body)`: one migration
run per database at a time, across every process that migrates it. A second
process waits for the first to finish, then reads a history that holds the
first's migrations and skips them.

The SQL adaptors take the lock through the data source's
[session lock](datasources.md#session-locks), `TomSqlDatasource.withSessionLock`:

| Database | Lock | Name |
| --- | --- | --- |
| MariaDB | `GET_LOCK(name, 0)` / `RELEASE_LOCK(name)` | `tom_db_migration:<databaseName>` |
| PostgreSQL | `pg_try_advisory_lock(hashtextextended(name, 0))` / `pg_advisory_unlock(…)` | the same name, hashed into the advisory lock's number |

`TomSqlMigrationAdaptor.migrationLockName(databaseName)` is that name. MariaDB's
lock names are server-wide and at most 64 characters, so the name carries the
database — two databases on one server migrate side by side — and a database
name too long to fit is replaced by the leading characters of its checksum.

The lock is held on a **connection of its own**, opened beside the data
source's pool for the length of the run and closed when it ends. The scripts run
on the pool as usual; the lock is a mutual exclusion between processes, not a
transaction. That is what makes it safe to leave to the database:

- **Released on every exit.** It is released when the run returns and when it
  throws, and the connection is closed either way.
- **Released when the process dies.** A session lock belongs to the session
  that took it, and the database ends the session when its connection goes —
  a killed process, a lost host. There is no lease to expire and no row left
  behind for an operator to clear: the next process takes the lock at once.
- **Waited for, within a bound.** A process finding the lock held tries again
  every 250 ms for up to `TomSqlMigrationAdaptor.lockWait` (10 minutes), then
  gives up with `error.datasource.session_lock_timeout`, naming the lock and the
  wait. The bound is generous on purpose: the process holding the lock is
  migrating, and a long migration is not a dead process — a dead one releases
  at once. Lower `lockWait` for a deployment whose migrations are known to be
  short; raise it for one that rebuilds large tables.
- **Re-entrant.** A run inside a run that already holds the lock of the same
  database takes it without waiting for itself, so a caller may hold it around
  several runs.

A data source that is not a `TomSqlDatasource` has no session lock to migrate
under, and the SQL adaptors refuse it with
`<initialize>.lock.not_a_sql_datasource`
(`mariadb_migration_adapter.lock.not_a_sql_datasource`,
`postgres_migration_adapter.lock.not_a_sql_datasource`).

`TomDbMigrations.withMigrationLock(datasourceName, body)` takes the lock of a
registered data source by name, for a caller's own work that must not overlap a
migration of that database.

### Tenants, by their type

With a `TomTenancy` installed, `migrateAll` migrates every registered tenant
that is not `removed` after the system schema. A type's tree is applied:

- **once to the type's shared schema**, for every shared-isolation tenant of
  the type — the target `shared:<type>`, whose run lists those tenants; the
  shared schema of the type `default` is the system schema;
- **once to each tenant's own schema or database** — the target
  `tenant:<id>`.

The data source of a target is the type's data source as one of its tenants
reaches it whatever its status (`TomTenancy.routeForMaintenance`, which also
reaches a tenant whose migration failed), so the scripts run in the tenant's
place.

What the tenants of a target go through depends on the kinds of its pending
migrations ([Migration Kinds and Invasive Runs](#migration-kinds-and-invasive-runs)).
A target whose pending migrations are all **expand** migrates while its
tenants keep their status — they are served throughout:

| Outcome | Status | Also recorded |
| --- | --- | --- |
| every migration applied | `active` — a `suspended` tenant stays `suspended` | the highest version applied per data source, `TomTenantRegistry.setMigrated(id, '<datasource>', version)` |
| a migration failed | unchanged for an `active` or `suspended` tenant, the failure as its status detail (`expand migration failed: …`), logged at error level; a tenant not served yet — one being onboarded — `migration-failed`, refused with `tenancy.tenant.migration_failed` (503) and not routed | — |

In an **invasive** run, a target with a pending invasive migration has its
tenants set `migrating` — refused as `tenancy.tenant.unavailable` (503) — from
its snapshot until the whole run is settled.

**In a run without an invasive migration a failing target does not stop the
others**: its failure is its run's, and the result lists every target. Each target is migrated under its database's
migration lock and the registry's lock of the target,
`TomTenantRegistry.withMigrationLock('tenant:<id>' | 'shared:<type>')`, so two
processes never migrate one tenant at once; the SQL registry holds it as a
database session lock (`tom_tenant_migration:<target>`), which the database
releases when the holder dies. `parallelism` (default 1) bounds how many
shared schemas, then how many tenants, migrate at once; below one it is refused
with `db_migration.migration.invalid_parallelism`.

`migrateAll(root, tenant: id)` migrates one tenant's target alone — its own, or
its type's shared schema for a shared tenant — and not the system schema: the
retry of a `migration-failed` tenant, or the migration of a tenant onboarded
later. An unknown or removed tenant is refused with `tenancy.tenant.unknown`.

```dart
await TomTenancy.install(tenancy);
final result = await TomDbMigrations.migrateAll('migrations', parallelism: 4);
for (final run in result.failed) {
  tomLog.warn('${run.target} (${run.tenants.join(', ')}): ${run.error}');
}
// Once the cause is fixed:
await TomDbMigrations.migrateAll('migrations', tenant: 'initech');
```

### When migrations run

Migration is a deployment step, started in one of three ways:

| How | What runs |
| --- | --- |
| `--migrate` on a start script (`TomDbMigrations.migrateFromArgs`) | `migrateAll` of the configured root; the script exits, non-zero when a target failed |
| `--migrate-tenant=<id>` | that tenant's target alone |
| `migrations.onStart: true` in the server configuration | `migrateAll` in `TomServer.start`, before the transaction recovery — a failing system schema fails the start, a failing tenant is recorded and the start goes on |

`--migrate-parallelism=<n>` and the configuration's `parallelism` bound the
tenants migrated at once; the configuration's `root` replaces
`databaseMigrationsDirectory`:

```yaml
migrations:
  onStart: true
  parallelism: 2
```

```dart
// In a start script, once the data sources and the tenancy are installed:
final migration = await TomDbMigrations.migrateFromArgs(
  args,
  configuration.databaseMigrationsDirectory,
);
if (migration != null) exit(migration.succeeded ? 0 : 1);
```

A malformed option is refused with `db_migration.migration.invalid_arguments`,
a malformed configuration with `db_migration.config.invalid`.

### Where the last run stands

Every `migrateAll` call records each target's run in `TomDbMigrations.runs`, a
`TomMigrationRun` per target in the order they started — the system schema
first:

| `state` | When | Also set |
| --- | --- | --- |
| `running` | the target's migration has started and not ended | `startedAt` |
| `succeeded` | it applied every migration | `startedAt`, `finishedAt` |
| `failed` | it failed | `startedAt`, `finishedAt`, `error` (the error as text) |
| `rolledBack` | it succeeded, but another target of the same invasive run failed and its schema was restored from its snapshot | `startedAt`, `finishedAt`, `error` naming the target that failed |

A check of the tree that fails — a missing root, an entry it does not hold —
is the system schema's failure. A failed system schema still throws; the record
is what lets something other than the caller see it. The framework readiness
check on `GET /ready` reads it per target: a system schema that is running or
failed answers not ready, with the error in the body; a shared schema or a
tenant is listed with its state and does not hold the server back, because its
own requests are refused while it is not active. A system schema
`rolledBack` answers not ready too: it is at the version before, which this
release does not serve. `TomMigrationResult.rolledBack` says whether a run was
rolled back. A process that never migrates
— its schema applied by a DBA or a job — passes (see
[healthcheck.md](healthcheck.md#the-framework-readiness-checks)).

A call replaces the record of the one before. `TomDbMigrations.resetRuns()`
forgets it, as a fresh process starts — for tests.

## Rolling Deploys: Version Skew

During a rolling deploy, and after a migration run that left a tenant behind,
nodes of two releases and schemas at two versions coexist. Every node knows the
highest version its own tree carries — per `<datasource>/<schema>` history of
`system/` and per `<datasource>` chain of each type's tree, for the active
environment — and compares it with what each schema has recorded
(`TomSchemaVersionCheck`, its `TomSchemaSkew`):

| Skew | When | Served |
| --- | --- | --- |
| `current` | every history is at the code's version | yes |
| `behind` | a history is below the code's version, or was never migrated | no — the code expects tables the schema does not have yet |
| `aheadCompatible` | a history is above the code's version, and every migration in between is marked expand | yes — the schema only grew |
| `aheadIncompatible` | a history is above the code's version, and a migration in between is not marked expand | no — it removed or changed what this code reads |

### Expand, then contract

A migration is **marked expand** by a leading comment line — before its first
statement — `-- tom:expand` (`TomSchemaVersionCheck.expandMarker`; case and the
space after `--` aside):

```sql
-- tom:expand
-- Adds the invoice note; nullable, so the release before keeps writing rows.
ALTER TABLE invoice ADD COLUMN note VARCHAR(200) NULL;
```

An expand migration only adds — a table, a nullable or defaulted column, an
index — so the code of the release before it still works on the schema it
leaves. Anything else — dropping or renaming a column, tightening a
constraint, changing a type — is a **contract** migration, declared
`-- tom:invasive`: an invasive migration in the sense of
[Migration Kinds and Invasive Runs](#migration-kinds-and-invasive-runs). A
change that needs both is split over two releases:

1. **Release N expands**: it adds the new column (marked expand) and writes
   both the old and the new; nodes of release N−1 still serve, because the
   migration in between is expand.
2. **Release N+1 contracts**: once no node of release N−1 runs, it drops the
   old column (`-- tom:invasive`); nodes of release N would now be refused by a schema
   ahead incompatibly — which is why the contraction waits a release.

The marker is in the script, not the file name, because it has to travel with
the schema: the versioning table records the script, so a node of an older
release — whose tree has never seen the newer files — reads the marker from
the history. The lowest code version a schema serves is the highest version of
its migrations not marked expand
(`TomSchemaVersionCheck.requiredCodeVersion`). A history recorded before every
migration declared its kind counts an unmarked script as invasive.

### The system schema at start

`TomServer.start` checks the system schema right after it migrated
(`migrateOnStart`) — `TomServer.guardSchemaOnStart`, through
`TomDbMigrations.guardOnStart` — when the migration root exists, comparing
each history's applied versions (`TomDbMigrator.appliedScripts`, which reads
the versioning table without creating it) with the code's. **Behind** is a set
comparison: any version the code carries that the history has not applied,
even below the history's highest. **Ahead** counts only applied versions above
the code's highest. Both matter because several packages may contribute to one
history — the advanced sample's ops server adds `[100]` and up to the app
server's `app_db/app_schema` — and each carries only its own versions: the app
server serves that history because the ops migrations above its `[004]` are
marked expand, and the ops server is not judged by the app server's migrations
below its own.

| The system schema | At start |
| --- | --- |
| behind the code | refused with `db_migration.schema.system_behind`, naming each history's code and recorded versions — or, with `onBehind: wait`, waited for up to `waitSeconds` (a release job migrating meanwhile) before refusing |
| ahead, by expand migrations only | started, the skew logged |
| ahead, by a migration not marked expand | refused with `db_migration.schema.system_ahead`, naming the versions and what the schema requires |

```yaml
migrations:
  onBehind: wait      # refuse (default) | wait
  waitSeconds: 600    # default 300
  # guard: false      # turns the check off
```

`TomDbMigrations.checkSystemSchema(root)` answers the comparison without
refusing, and `guardSystemSchema(root, wait:, poll:)` refuses as the start
does; the last answer is `TomDbMigrations.systemSchemaCheck`, which the
readiness check lists while it is not current. A malformed setting is refused
with `db_migration.config.invalid`.

### A tenant behind or ahead

A tenant's recorded versions are its registry row's: `migrateAll` writes,
beside the highest version of each data source (`migrated['main']`), the lowest
code version that schema serves (`migrated['main/requires']`,
`TomDbMigrations.requiresKey`); a record without it serves only its own
version. Each node compares them with its type's tree
(`TomTenancy.checkSchemaVersions`) at install, on every refresh from the
registry, and after `migrateAll` migrated the tenant:

| The tenant's schema | Its requests |
| --- | --- |
| behind the code | refused, 503 `tenancy.tenant.schema_behind` |
| ahead, by expand migrations only | served |
| ahead, by a migration not marked expand | refused, 503 `tenancy.tenant.schema_ahead` |

The other tenants are served meanwhile, and the readiness check lists every
tenant that is not current (`schema tenant:<id>`) without holding the server
back. `TomTenancy.schemaCheckOf(id)` answers one tenant's comparison. Run the
migration of a release before its nodes take traffic — `--migrate` as the
release job — and a node of the new release refuses only the tenants whose
migration failed.

## Migration Kinds and Invasive Runs

**Every migration declares its kind** by a leading comment line — before its
first statement — `-- tom:expand` or `-- tom:invasive`
(`TomSchemaVersionCheck.expandMarker`, `invasiveMarker`, read by `kindOf` into a
`TomMigrationKind`):

| Kind | What it does | How it runs |
| --- | --- | --- |
| `expand` | only expands the schema — a table, a nullable or defaulted column, an index, rows — so the release before and the release after both run on it | in the background, without downtime and without a snapshot; its tenants are served throughout, and a failure leaves them served and is repaired forward by a corrected migration |
| `invasive` | changes or removes what the release before uses | in a short downtime: each schema is snapshotted just before its migration, its tenants are in maintenance until every schema of the run is migrated, and any failure restores every schema the run migrated |

A migration that declares no kind is refused before anything runs, the system
schema included, with `db_migration.kind.undeclared` naming the file
(`TomDbMigrations.requireKinds` checks a chain). Down scripts declare none.

```sql
-- tom:invasive
-- Drops the column release 7 stopped reading.
ALTER TABLE invoice DROP COLUMN legacy_ref;
```

**The kind is no part of the checksum**: `checksumOf` digests the script
without its marker line, so declaring the kind of a migration already applied
— or changing it — is no edit of what ran. A record written by an earlier
release over a script that already carried its marker, the digest of the whole
file, is accepted too (`TomSqlMigrationAdaptor.checksumMatches`).

### An invasive run

`migrateAll` (and `migrateTenant`) first reads every target's applied history
(`appliedScripts`, which changes nothing) and finds the schemas an invasive
migration is pending in. When there is one, **the run is invasive and is one
unit**:

1. Each schema with a pending invasive migration — a system data source, a
   type's shared schema, a tenant's schema or database — is snapshotted under
   its migration lock, just before its migration
   (`TomDbMigrations.snapshotter.snapshot`).
2. The tenants of such a target are set `migrating` from its snapshot on and
   stay there — their versions not yet recorded — until the run is settled; a
   target whose pending migrations are all expand migrates in the same run
   while its tenants are served, and takes no snapshot.
3. **On the first failure no further target starts.** Once the running ones
   end, every snapshot is restored, newest first, and discarded; every held
   tenant goes back to its status before the run, with
   `invasive migration rolled back: the run failed at <target>` as its detail.
   The target that failed stays `failed` (its error says its schemas were
   restored), the targets migrated before it are `rolledBack`, and so is the
   system schema when it was snapshotted. The run is logged at error level.
4. **When every target succeeded**, the snapshots are discarded, the held
   tenants' versions recorded and their statuses set (`active`, a suspended
   tenant `suspended`), and the guard judges them again.

A snapshot that cannot be restored is kept for a restore by hand, its tenants
go `migration-failed` with the restore's error as their detail, and the failed
target's error says what could not be restored. Every migration of a release
must be done before the next release's upgrade starts: the schema version guard
refuses a schema behind its code
([Rolling Deploys](#rolling-deploys-version-skew)).

An invasive system-schema migration makes the system schema part of the unit
(it is snapshotted first, and restored with the tenants); a system schema that
fails still throws, after restoring what it migrated.

### Snapshots

`TomDbMigrations.snapshotter` is a `TomSchemaSnapshotter` — `snapshot(target)`
answering a `TomSchemaSnapshot` (`target`, `schema`, `location`, `takenAt`),
`restore(snapshot)`, `discard(snapshot)` — and defaults to
`TomSqlSchemaSnapshotter`, a copy inside the same database server:

| Engine | The snapshot | The restore |
| --- | --- | --- |
| MariaDB | a database `<schema>__snap`: a copy of every table's rows, and the exact definitions (`SHOW CREATE TABLE` — the `AUTO_INCREMENT` position included —, `SHOW CREATE TRIGGER`, `SHOW CREATE VIEW`) in its `tom_schema_snapshot_object` | on one connection with foreign-key checks off: the schema's views and tables dropped, the tables recreated from their definitions and their rows copied back, the triggers and views recreated; table grants survive, as MariaDB keeps them by name |
| PostgreSQL | a schema `<schema>__snap`: every table copied with `LIKE … INCLUDING ALL` (columns, defaults, constraints, indexes, identity) and its rows, every sequence at its position (the copies' defaults point at the copied sequences), and the definitions a copy does not carry — foreign keys, triggers, the schema's functions, views, grants on the schema and its relations | in one transaction: the schema dropped, the snapshot renamed in its place, then the functions, foreign keys, views, triggers and grants recreated |
| SQLite | copies `__tomsnap_<table>` and the definitions from `sqlite_master` (and `sqlite_sequence`), in the same database | with foreign keys off: every view, trigger and table dropped, the tables recreated and their rows copied back, then the indexes, triggers and views |

The name is shortened with a digest of the full one where the engine's limit
(64, PostgreSQL 63) requires. A snapshot found already there is refused with
`db_migration.snapshot.exists`: it belongs to a run that died before it
restored or discarded it, and only an operator can tell which state the schema
should return to. A data source that is not SQL, or of another engine, is
refused with `db_migration.snapshot.unsupported`, as is a PostgreSQL schema with
types of its own (an enum, a domain, a composite type), which a restore would
drop with the columns that use them. A failure while copying is
`db_migration.snapshot.failed`, a failed restore
`db_migration.snapshot.restore_failed`. An installation whose database offers
native snapshots — a managed service's point-in-time copy — installs its own
`TomSchemaSnapshotter`.

The database needs room for a second copy of each schema an invasive run
migrates while it runs, and the migration credential the right to create a
database (MariaDB) or schema (PostgreSQL).

## Adaptor Discovery

A migrator registers by annotating its class with
`@TomDbMigrationAdaptor("<type>")` and `@tomReflector`; further types it serves
are listed in `alsoServes` —
`@TomDbMigrationAdaptor("mariadb", alsoServes: ["mariadb_xa"])`. A two-phase
data source speaks the same SQL as the plain one, so one migrator serves both.
`TomDbMigrations` scans `tomReflector.annotatedClasses` on first use, builds
**one instance per adaptor class** and registers it under each of its types,
and rejects duplicate or non-conforming registrations with a
`TomDbMigrationException`: a second adaptor for a type already claimed —
through `type` or `alsoServes` — is
`db_migration.initialization.found_more_than_one_migration_adapter`, and an
annotated class that does not implement `TomDbMigrator` is
`db_migration.initialization.migrator_does_not_implement_tom_db_migrator`. The `<type>` must match the data source's
`TomDataSourceInfo.type`.

Building a candidate is the one step here that can fail for a reason outside
the module, so `instantiateMigrator` reports it in full, as
`db_migration.initialization.failed_to_instantiate_migrator`: the constructor's
error is named in the message **and** forwarded as the raised exception's root
cause, together with the trace from where it was thrown. The name of the class
that could not be built says nothing about why — a missing zero-argument
constructor, a throwing field initialiser and a failed dependency lookup all
read alike from the outside — and this runs at startup, over a registry
assembled by reflection, which is the worst position from which to reconstruct
a cause by hand.

## The SQL Adaptors

Three adaptors ship, one per database, and everything they have in common lives
once in `TomSqlMigrationAdaptor`: the versioning table and its history, the
checksum, the rebinding, and the refusal of a history that records a failure.
What differs is the versioning table's DDL (`versioningTableDdl`), how a
script runs (`applyScript`) and how a down script runs (`revertScript`):

| `type` | Adaptor | A script runs | A failed script | A failed down script |
| --- | --- | --- | --- | --- |
| `mariadb`, `mariadb_xa` | `MariadbMigrationAdaptor` | statement by statement | its statements so far stay applied, and it is recorded with `success = 0` | its statements so far stay done, and the migration stays recorded |
| `postgresql`, `postgresql_xa` | `PostgresMigrationAdaptor` | statement by statement, with the version row, inside one transaction | rolled back entirely, and nothing is recorded | rolled back entirely; the migration stays applied and recorded |
| `sqlite` | `SqliteMigrationAdaptor` | statement by statement — a trigger's `BEGIN … END` body as one — with the version row, inside one transaction | rolled back entirely, and nothing is recorded | rolled back entirely; the migration stays applied and recorded |

The PostgreSQL and SQLite adaptors share how they run a script:
`TomTransactionalSqlMigrationAdaptor` runs it and its version row in one
transaction and splits it by the data source's own dialect (its literal rule,
dollar quotes and trigger blocks).

The two-phase types (`mariadb_xa`, `postgresql_xa`; see
[datasources.md](datasources.md)) migrate through the adaptor of their database:
a migration run uses the data source's ordinary statements, not a two-phase
transaction.

Each raises its keys under its own prefixes, so a key names the database it came
from — `mariadb_migration.` / `mariadb_migration_adapter.` for MariaDB,
`postgres_migration.` / `postgres_migration_adapter.` for PostgreSQL,
`sqlite_migration.` / `sqlite_migration_adapter.` for SQLite. Below,
`<apply>` stands for the first of each pair and `<initialize>` for the second.

Each keeps a `<schema>_versioning` table per schema:

| Column | Meaning |
| --- | --- |
| `installedRank` | auto-increment insertion order (primary key) |
| `version` | the migration version number |
| `description` | the description from the file name |
| `script` | the full migration script text |
| `checksum` | the script's content digest (hex SHA-256), to detect later edits |
| `downChecksum` | the down script's content digest when the migration was applied, to detect later edits of it; empty when none was recorded |
| `installedBy` / `installedOn` | who/when (DB defaults) |
| `executionTimeMs` | how long the script's statements took, in ms — including a script that failed part-way, where it is the time spent before the failure |
| `success` | `1` on success, `0` on failure |

Every column is mapped onto a `TomDbVersion` field, so everything the table
records is readable from the loaded history rather than only by querying the
table by hand. The PostgreSQL table is the same, column for column, in
PostgreSQL's words (`installedRank` an identity, `script` a `TEXT`, `success` a
`SMALLINT`); its camel-case column names fold to lower case and read back under
the same names, because PostgreSQL results are matched without regard to
case. The SQLite table is the same again: `installedRank` the row id
(`INTEGER PRIMARY KEY AUTOINCREMENT`), and `installedBy` empty — a SQLite file
has no database user.

`initializeMigration` binds the instance to one `(data source, schema)` pair,
creates that pair's table if absent, adds the `downChecksum` column to a table
created before it (`upgradeVersioningTable`: `ALTER TABLE ... ADD COLUMN IF NOT
EXISTS` on MariaDB and PostgreSQL; on SQLite, which has no `IF NOT EXISTS` there,
the column is looked up in `pragma_table_info` first) and loads its applied
versions (mapped onto `TomDbVersion`); a failure to create or upgrade the table is
`<initialize>.initialize.schema_creation_failed`
(`mariadb_migration_adapter.initialize.schema_creation_failed`,
`postgres_migration_adapter.initialize.schema_creation_failed`), and a failure
to read the history `<initialize>.initialize.version_query_failed`
(`mariadb_migration_adapter.initialize.version_query_failed`,
`postgres_migration_adapter.initialize.version_query_failed`). Because one
instance serves every schema of its type in turn,
binding is a **rebind**: the loaded version list is *replaced*, never extended,
so it always describes the schema currently in hand. `applyMigration` refuses —
with `<apply>.apply_migration.not_initialized_for_schema`
(`mariadb_migration.apply_migration.not_initialized_for_schema`,
`postgres_migration.apply_migration.not_initialized_for_schema`) — to run
against any pair the instance is not currently bound to, rather than judging a
migration against another schema's history.

That loaded list **is** the method's output — it returns nothing. The history is
what a caller wants, and no single number stands for it: once environment tags
(C-16) are in play, "the lowest version" and "the version installed first" are
different rows. The list comes back in **installation order, oldest first**
(`installedRank`, read with an explicit `ORDER BY`), which is *not* version
order whenever migrations were applied out of numeric order — a box switched to
`dev` applies `[1]@dev` after the untagged `[3]` it already had, leaving the
history `3, 1, 2`. Sort a copy by `version` if version order is what you need.

`applyMigration` then, per script:

- if the `version` is already recorded, verifies the **description matches**
  (`<apply>.apply_migration.description_mismatch` —
  `mariadb_migration.apply_migration.description_mismatch`,
  `postgres_migration.apply_migration.description_mismatch`), the recorded
  **checksum is readable**, and the **checksum matches**
  (`<apply>.apply_migration.checksum_mismatch` —
  `mariadb_migration.apply_migration.checksum_mismatch`,
  `postgres_migration.apply_migration.checksum_mismatch`; a mismatch means a
  past migration was edited), then compares the **down script**: a row recorded
  without a down script checksum (the migration had no down script when it was
  applied, or it was applied before the column existed) gets the checksum of the
  down script the tree holds now; a down script that differs from the recorded
  one is logged as a warning — it does not change the schema the run builds, and
  a [rollback](#rolling-migrations-back) refuses it — and skips;
- otherwise hands the script to `applyScript`, which runs it and records the
  outcome with the checksum of its down script (empty without one), and on failure throws `<apply>.apply_migration.failed`
  (`mariadb_migration.apply_migration.failed`,
  `postgres_migration.apply_migration.failed`), carrying the script's error as
  its root cause. A failure to write the outcome row is reported instead as
  `<apply>.apply_migration.update_version_table_failed`
  (`mariadb_migration.apply_migration.update_version_table_failed`,
  `postgres_migration.apply_migration.update_version_table_failed`).

### The outcome row is written with bound parameters

The `INSERT` into `<schema>_versioning` binds every value — `version`,
`description`, `script`, `checksum`, `downChecksum`, `executionTimeMs`,
`success` — as a named
parameter. Nothing is interpolated into the statement text, and there is no
escaping step to get right.

That is not a stylistic preference. The `script` column stores the migration's
**full body**, and a migration script routinely contains quote characters: a
seed row with a JSON payload, an apostrophe in an English comment, a default
like `'["a","b"]'`. Interpolated, the first of those closes the string literal
early and the server is handed a fragment — so the *recording* of a perfectly
good migration fails after the migration itself has already run, which is the
worst moment for this module to fail. Binding removes the question rather than
answering it.

The **table name** is the one part that is interpolated (`${schemaName}_versioning`,
in all three of the adaptor's statements), because an identifier cannot be a
bound parameter. It is not migration content: it is the schema directory's name,
taken from the tree the deployment ships and fixed before any script is read.

### A failed script: recorded on MariaDB, rolled back on PostgreSQL

**MariaDB does not roll DDL back.** Each DDL statement commits on its own, so a
script that fails at its third statement has applied the first two, and nothing
can take them back. `MariadbMigrationAdaptor` therefore runs the script
statement by statement, times it, and records the outcome whichever way it
went: a failed script gets a row with `success = 0` and the time spent before
the failure, and then the error is rethrown. That row is what makes the next run
stop — see [A recorded failure stops the next run](#a-recorded-failure-stops-the-next-run).

**PostgreSQL rolls DDL back, and its adaptor relies on it.**
`PostgresMigrationAdaptor` runs the script's statements and the row recording
it inside one `TomTransactionManager.runInTransaction`. A script that fails
part-way is undone entirely — its first `CREATE TABLE` included — nothing is
recorded, and the error is thrown as `postgres_migration.apply_migration.failed`
with a message saying it was rolled back. The next run applies the script again
from the start, against a schema exactly as it was before the attempt, so a
failure on PostgreSQL never needs the human repair a MariaDB failure does.

The one kind of statement that cannot ride along is one PostgreSQL refuses
inside a transaction — `CREATE INDEX CONCURRENTLY`, `CREATE DATABASE`,
`VACUUM`. A script containing one fails with the server's own message naming the
statement. Such a statement belongs outside the migration chain, as a separate
single-statement operation.

### Reference migrations for PostgreSQL and SQLite

Every module that owns framework tables ships its reference migrations under
`example/<module>/migrations/`, in two trees by the tables' kind
([The Framework's Own Tables](#the-frameworks-own-tables)):

| Tree | Holds | Applied |
| --- | --- | --- |
| `system/main/tomcore/` | the module's system tables | once, to the system schema |
| `tenant/default/main/` | the module's tenant tables | where each tenant's data lives — every tenant type's tree holds them |

Both are written in the framework's canonical DDL — MariaDB's spelling, which
is also what the convergence guard reads. Beside them sit their PostgreSQL and
SQLite forms, `example/<module>/migrations_postgresql/` and
`example/<module>/migrations_sqlite/`, at the same relative paths and under the
same file names: the canonical script put through the database's
`translateCanonicalScript` (`PostgresSqlDialect`, `SqliteSqlDialect`; see
[datasources.md](datasources.md#one-declaration-every-database)) under a
three-line header naming the file it came from. A PostgreSQL or SQLite
deployment copies its tree the way a MariaDB one copies the canonical one.

The generated files are **never edited**: change the canonical file and
regenerate them all.

```bash
buildkit :regenerate --only reference-migrations
```

`buildkit :regenerate --check` says whether they are current, writing nothing
(the generator is `tool/generate_reference_migrations.dart`, the `regenerate:`
entry `reference-migrations` of `buildkit.yaml`).

`test/generated_migrations_test.dart` requires every canonical reference
migration to have a PostgreSQL and a SQLite form and each form to be exactly
what the generator writes for its source, so a canonical migration changed
without regenerating fails the suite rather than a deployment. A canonical
`ALTER TABLE … MODIFY` has no SQLite form (SQLite changes no column in place)
and is refused when the tree is generated
(`error.datasource.sqlite.no_modify`).

## Idempotency and Stability

Recording every applied version makes re-running `migrateAll` safe: only
genuinely new versions execute. Recording the **checksum** enforces that
historical migrations stay immutable — editing an already-applied script is a
hard error rather than a silent divergence between environments.

### A recorded failure stops the next run

The outcome row is written on both paths: a script that raised is recorded with
`success = 0` before the error is rethrown. That row is read back.
`initializeMigration` refuses to bind to a schema whose history holds one,
raising `<initialize>.initialize.failed_migration_recorded`
(`mariadb_migration_adapter.initialize.failed_migration_recorded`,
`postgres_migration_adapter.initialize.failed_migration_recorded`) and naming
the version, the description, the schema and the repair. Only the MariaDB
adaptor writes such a row; the PostgreSQL adaptor reads the same history and
refuses the same way when it holds one — a row a hand-written repair or an
imported history left behind.

Read back, because for a long time it was not, and the consequence is the reason
this section exists at all. A failed version is *present* in the history, and its
description and checksum agree with the script — both were written from it — so
the idempotency rule above found it applied and skipped it, silently, from then
on. The column recording the failure was written by this module and read by
nobody in it.

The refusal is deliberately blunt. MariaDB does not roll DDL back, so a script
that failed halfway left statements behind and the schema is in a state nothing
describes; re-running it blindly meets its own `CREATE TABLE` on a table that
now exists. So the run stops, before any script is offered — which also stops
the migrations *after* the failed one, and stops on a node whose environment
tags mean it would never have run that script. Both follow from where the
damage is: in the database the node is about to use, not in the tree it would
have applied.

Repair is a human's. Finish or undo what the script left, then repair the
record — mark it resolved to count the migration as applied, or remove it to
have the migration applied again. See
[Repairing a Failed Migration](#repairing-a-failed-migration).

### The checksum has to outlive the process that wrote it

The checksum is written once, when a migration is applied, and read back on
every startup thereafter — by a different process, quite possibly on a different
machine, a different platform and a different SDK. So it can only be a value
that means the same thing everywhere: `TomSqlMigrationAdaptor.checksumOf`
returns the lowercase hex **SHA-256 of the script's UTF-8 bytes**, and the
comparison is a string comparison of that text.

`String.hashCode` stored as a decimal string is the obvious cheaper choice and
is not usable here. Dart guarantees that value only within a single run: it
varies with the SDK release, the platform, and the isolate's hash seed. Nothing
shows until it changes — and then *every row already recorded, in every deployed
database, becomes a mismatch at the same moment*. The failure is total, it
happens at startup, and it presents as `checksum_mismatch`, which is the module
saying "someone edited a migration". An operator's first instinct would be to
look for an edit that never happened.

The digest is taken over the script without the line that declares its kind
([Migration Kinds and Invasive Runs](#migration-kinds-and-invasive-runs)), so
declaring a kind is no edit; the digest of the whole file, what an earlier
release recorded for a script that already declared its kind, is accepted as
well.

A digest is checkable in a way a hash code is not: a test pins
`checksumOf('CREATE TABLE orders (id INT PRIMARY KEY);')` to the literal
`9ad9167c…`, so a change of algorithm fails the suite instead of a deployment.
The value is also reproducible outside Dart, so an operator repairing a row can
compute what the adaptor expects (`shasum -a 256 < the-script.sql`).

The comparison being textual matters too: it cannot throw. The previous code
parsed the column with `int.parse`, so a stored value that was not a number
escaped the module as an unhandled `FormatException` — naming neither the schema
nor the migration.

> **No upgrade path is provided.** A database whose versioning table still holds
> the old hash-code checksums will fail its stability check on the next run. Fix
> it by recomputing each row's `checksum` from its stored `script`
> (`UPDATE <schema>_versioning SET checksum = <sha256 of script>`).

### An unreadable checksum is not an edited migration

Before the two checksums are compared, the stored one is checked for *shape*:
`TomSqlMigrationAdaptor.isWellFormedChecksum` — the counterpart of `checksumOf`
— accepts exactly 64 lowercase hex characters, anchored at both ends. A value
that fails it is rejected with its own key,
`<apply>.apply_migration.checksum_unreadable`
(`mariadb_migration.apply_migration.checksum_unreadable`,
`postgres_migration.apply_migration.checksum_unreadable`), and never reaches the
comparison.

The distinction is not pedantry: the two facts call for opposite responses.

| Stored value | Key | What it means | What to do |
| --- | --- | --- | --- |
| a digest, but a different one | `checksum_mismatch` | the script was edited after it was applied | find the edit |
| not a digest at all | `checksum_unreadable` | the row was not written by `applyMigration` | recompute it from the row's `script` |

The unreadable case is reachable by ordinary means, not just by tampering. The
versioning DDL declares `checksum VARCHAR(200) NOT NULL DEFAULT ''`, so any row
inserted by anything other than `applyMigration` — a hand-written repair, a
partially applied insert, an older schema — carries the empty string. A database
written before the checksum became a content digest carries a decimal
`String.hashCode`. Reporting either as a mismatch would tell the operator to go
looking for an edit that never happened — the same misdirection the hash-code
checksum would eventually have caused, arriving by a different route.

Anchoring the pattern is deliberate. An unanchored one would accept a padded or
prefixed value (`" 9ad9167c… "`, `"sha256:9ad9167c…"`) as well-formed, and no
string comparison could ever match it — an unreadable row would become a
permanent, unexplainable mismatch instead.

## Repairing a Failed Migration

A failed MariaDB script leaves its schema part-applied and its record with
`success = 0`, and every later run refuses the schema until the record is
resolved ([A recorded failure stops the next run](#a-recorded-failure-stops-the-next-run)).
Resolving it is two steps, and only the second is the module's:

1. **The operator puts the schema right**, by hand — undoes what the script
   left behind, or finishes what it set out to do. Nothing in the module can do
   this: which statements ran is in the database, and what they should have
   been is a judgement.
2. **The operator repairs the record**, telling the next run which of the two
   was done:

```dart
await TomDbMigrations.repair(
  'app_db',                     // the data source
  'app_schema',                 // the schema
  7,                            // the version recorded as failed
  TomMigrationRepair.remove,    // or TomMigrationRepair.markResolved
);
```

`TomDbMigrations.repair(datasourceName, schemaName, version, action)` resolves
the registered data source and its migrator as `migrateAll` does and
calls `TomDbMigrator.repair(dsi, schemaName, version, action)`. Repair changes
the history only — **it never runs a script** — and it runs under the
[migration lock](#one-run-per-database-at-a-time-the-migration-lock), so it
cannot interleave with a migration run of another process. It touches only the
rows of that version whose `success` is not `1`, and it logs what it did, naming
the version, its description and the action.

On PostgreSQL a failed script is rolled back together with its record (see
[A failed script](#a-failed-script-recorded-on-mariadb-rolled-back-on-postgresql)),
so the case repair resolves arises chiefly on MariaDB. The PostgreSQL adaptor
repairs the same way when its history holds such a record — one an imported
history left behind.

### Remove, or mark resolved

The two actions answer what the operator did to the schema:

| Action | The operator | The record | The next run |
| --- | --- | --- | --- |
| `TomMigrationRepair.remove` (`--repair-action=remove`) | undid what the script left behind, and may have corrected the script | deleted | applies the migration again, from the script file as it is then |
| `TomMigrationRepair.markResolved` (`--repair-action=resolve`) | finished by hand what the script set out to do | kept, with `success = 1` | skips the migration, as applied |

Choose `remove` when the schema is back where it was before the script ran.
The script file may be corrected first — its record is gone, so there is no
checksum to disagree with — and that is the usual case: the script failed for a
reason, and the reason is in the script.

Choose `markResolved` when the schema is where the script meant to take it.
The kept record carries the checksum of the script **as it was recorded**, so
the script file must stay exactly as it was: a corrected file fails the next
run's [checksum check](#the-checksum-has-to-outlive-the-process-that-wrote-it)
with `<apply>.apply_migration.checksum_mismatch`. A correction that has to ship
belongs in the next migration.

### From the command line

A repair is an operator's one-off command, not a step of every start, so a
server's start script offers it as two options and exits once it ran:

```dart
// After the data sources are registered, before migrateAll:
if (await TomDbMigrations.repairFromArgs(args)) {
  tomLog.info('Migration repaired, exiting.');
  exit(0);
}
```

```sh
dart run bin/server_start.dart \
  --repair-migration=system/app_db/app_schema/7 --repair-action=remove
dart run bin/server_start.dart \
  --repair-migration=tenant:initech/main/2 --repair-action=resolve
```

`TomDbMigrations.repairFromArgs(args)` reads `--repair-migration`
(`TomDbMigrations.repairMigrationOption`) — a system history,
`system/<datasource>/<schema>/<version>`, or a tenant's,
`tenant:<id>/<datasource>/<version>`, which repairs the `tenant_<type>` history
in the tenant's target (its type's shared schema for a shared tenant,
`TomDbMigrations.repairTenant`) — and `--repair-action=remove|resolve`
(`TomDbMigrations.repairActionOption`), runs the repair and answers `true`.
Without `--repair-migration` it does nothing and answers `false`, so the start
goes on. A request it cannot read — a target of neither form with a
whole-number version, or an action other than `remove` or `resolve`, including
a missing one — throws
`db_migration.repair.invalid_arguments`, naming the two options and what was
given; nothing is repaired. The four servers in `tom_core_samples` wire it this
way.

### What repair refuses

| Key | When |
| --- | --- |
| `db_migration.repair.invalid_arguments` | `repairFromArgs` was given a malformed `--repair-migration` or `--repair-action` |
| `db_migration.migration.no_datasource_info_found` | no data source is registered under the name |
| `db_migration.migration.no_migrator_found_for_datasource_type` | no migrator is registered for the data source's `type` |
| `<initialize>.repair.no_failed_record` (`mariadb_migration_adapter.repair.no_failed_record`, `postgres_migration_adapter.repair.no_failed_record`) | the schema holds no failed record of that version — it is applied, or was never attempted. An applied migration is not repaired; repair resolves failures only. The exception carries `schema`, `datasource` and `version` |
| `<initialize>.repair.failed` (`mariadb_migration_adapter.repair.failed`, `postgres_migration_adapter.repair.failed`) | the history could not be read, or the record could not be deleted or updated; the database's error is the root cause |
| `<initialize>.lock.not_a_sql_datasource` | the data source has no session lock to repair under |
| `error.datasource.session_lock_timeout` | another process held the migration lock for longer than `lockWait` |

## Rolling Migrations Back

A rollback undoes applied migrations with their [down scripts](#down-scripts):
every migration of one schema applied above a version, newest first.

```dart
final undone = await TomDbMigrations.rollback(
  configuration.databaseMigrationsDirectory, // the migration tree
  datasource: 'app_db',
  schema: 'app_schema',
  toVersion: 4,                              // keep 4 and below; -1 keeps none
);
// undone: the versions undone, in the order they were — e.g. [7, 6, 5]
```

`TomDbMigrations.rollback(directory, datasource:, schema:, toVersion:)`
resolves the registered data source and its migrator as `migrateAll`
does, reads the schema directory `<directory>/<datasource>/<schema>/` and
calls `rollbackDataSource(migrator, dsInfo, dataSourceDirectory, schema,
toVersion:)`, which takes the migrator as a parameter as `migrateDataSource`
does. That reads every migration of the tree with its down script into a
`TomMigrationScript(description, up, down)` per version and hands them to
`TomDbMigrator.rollback(dsi, schemaName, toVersion, scripts)`, under the
[migration lock](#one-run-per-database-at-a-time-the-migration-lock).

The order is the history's, not the file names': the migrations recorded above
`toVersion` are undone **newest installed first**, by `installedRank`. Where
migrations were applied out of numeric order — a box switched to `dev` that
applied `[1]@dev` after the untagged `[3]` — that is the reverse of the order
they went in, which is the only order in which each down script meets the
schema its migration left. Environment tags do not filter a rollback: it undoes
what the history records, and the history may hold a migration this process's
environment would not apply.

Each migration is undone by running its down script and then **deleting its
record** from `<schema>_versioning` (`forgetMigration`), so the next forward run
applies it again. Nothing is undone when nothing was applied above `toVersion`;
the answer is then an empty list.

### What is checked before anything is undone

A rollback that stops half-way for a reason it could have seen leaves a schema
between two versions nobody chose, so everything is checked before the first
down script runs:

1. **The history holds no failed record.** The rollback starts with
   `initializeMigration`, which refuses a schema whose history records a failed
   script ([A recorded failure stops the next run](#a-recorded-failure-stops-the-next-run));
   [repair](#repairing-a-failed-migration) it first.
2. **Every migration to undo has a down script.** One without is refused with
   `<apply>.rollback_migration.no_down_script`.
3. **Every migration to undo is recorded with the script the tree holds** — the
   same description and the same checksum of the up script. A down script is
   written against the migration it undoes; when the up script in the tree is
   not the one that ran, nothing says the down script undoes what ran, and the
   rollback is refused with `<apply>.rollback_migration.script_changed`.
4. **Every down script is the one recorded with its migration.** The checksum
   of the down script is recorded when the migration is applied (and, for a
   migration applied before the column existed, by the first run that sees its
   down script). A down script edited since is not the one written to undo
   what ran, and the rollback is refused with
   `<apply>.rollback_migration.down_script_changed`. A migration with no
   recorded down script checksum has nothing to compare with, and its down
   script is taken as the tree holds it.

The refusals carry the parameters `version` and `schema`, and leave the schema
and its history exactly as they were.

### A failed down script: left half-way on MariaDB, rolled back on PostgreSQL

A down script fails the way a migration does, and the two databases leave
different things behind:

- **PostgreSQL** runs the down script's statements and the deletion of the
  record inside one `TomTransactionManager.runInTransaction`. A down script
  that fails undoes nothing: the migration stays applied and recorded, and the
  rollback stops with `postgres_migration.rollback_migration.failed`. The
  migrations undone before it stay undone.
- **MariaDB does not roll DDL back.** A down script that fails part-way leaves
  the statements it ran done, and the migration **stays recorded** — the schema
  is between the two versions, as after a failed migration. The rollback stops
  with `mariadb_migration.rollback_migration.failed`; the operator puts the
  schema right by hand and either corrects the down script and rolls back
  again, or reapplies what the down script took away.

### Rolling back from the command line

A rollback is an operator's one-off command, like a repair, so the start
scripts offer it beside the repair and exit once it ran:

```dart
// After the data sources are registered, before migrateAll:
if (await TomDbMigrations.rollbackFromArgs(
  args,
  configuration.databaseMigrationsDirectory,
)) {
  tomLog.info('Migrations rolled back, exiting.');
  exit(0);
}
```

```sh
dart run bin/server_start.dart --rollback-migrations=system/app_db/app_schema/4
dart run bin/server_start.dart --rollback-migrations=tenant:acme/main/-1
```

`TomDbMigrations.rollbackFromArgs(args, root)` reads `--rollback-migrations`
(`TomDbMigrations.rollbackMigrationsOption`) — `system/<datasource>/<schema>/<version>`
for a system history (`TomDbMigrations.rollback`), or
`tenant:<id>/<datasource>/<version>` for the tenant's target with the down
scripts of its type's tree, under the registry's lock of the target
(`TomDbMigrations.rollbackTenant`) — runs the rollback against the migration
root, logs the versions it undid and answers `true`. Without the option it does
nothing and answers `false`, so the start goes on. A target of neither form,
with an empty part or a version that is not a whole number, throws
`db_migration.rollback.invalid_arguments`, naming the option and what was
given; nothing is rolled back. The four servers in `tom_core_samples` wire it
this way.

### What a rollback refuses

| Key | When |
| --- | --- |
| `db_migration.rollback.invalid_arguments` | `rollbackFromArgs` was given a malformed `--rollback-migrations` |
| `db_migration.rollback.invalid_target` | `toVersion` is below `-1` |
| `db_migration.migration.no_datasource_info_found` | no data source is registered under the name |
| `db_migration.migration.no_migrator_found_for_datasource_type` | no migrator is registered for the data source's `type` |
| `db_migration.migration.migrations_directory_not_found` | the schema directory is not in the tree |
| `db_migration.migration.duplicate_migration_basename` | two up files, or two down scripts, claim one migration |
| `<initialize>.initialize.failed_migration_recorded` (`mariadb_migration_adapter.initialize.failed_migration_recorded`, `postgres_migration_adapter.initialize.failed_migration_recorded`) | the schema's history records a failed script |
| `<apply>.rollback_migration.no_down_script` (`mariadb_migration.rollback_migration.no_down_script`, `postgres_migration.rollback_migration.no_down_script`) | a migration to undo has no down script in the tree; nothing is undone |
| `<apply>.rollback_migration.script_changed` (`mariadb_migration.rollback_migration.script_changed`, `postgres_migration.rollback_migration.script_changed`) | a migration to undo is recorded with a different description or up script than the tree holds; nothing is undone |
| `<apply>.rollback_migration.down_script_changed` (`mariadb_migration.rollback_migration.down_script_changed`, `postgres_migration.rollback_migration.down_script_changed`, `sqlite_migration.rollback_migration.down_script_changed`) | a migration to undo has a down script whose checksum differs from the one recorded when it was applied; nothing is undone |
| `<apply>.rollback_migration.failed` (`mariadb_migration.rollback_migration.failed`, `postgres_migration.rollback_migration.failed`) | a down script, or the deletion of its record, failed; the database's error is the root cause |
| `<initialize>.lock.not_a_sql_datasource` | the data source has no session lock to roll back under |
| `error.datasource.session_lock_timeout` | another process held the migration lock for longer than `lockWait` |

## Schema Convergence

A migration chain is a *history*: it says how the schema was reached, never what
it is now. Nothing in the chain relates its DDL back to the code that reads and
writes those tables, so the two can part company silently — a column widened in
one and not the other surfaces as a runtime failure, on whichever path happens to
touch it first.

The convergence checks close that gap. Both build a `TomSchemaModel` — a
dialect-neutral table/column model — from each side and compare them, and neither
needs a database to do it.

### The Application's Entities

`TomSchemaConvergenceCheck` (`ce-mg.schema-convergence`) takes the **expected**
schema from the reflected `@TomDbTable` / `@TomDbColumn` declarations on the
application's entities, and the **actual** schema by replaying the migration
chain's DDL text through `TomSchemaDdlReader`. A column an entity declares and
the chain never creates is an error; so is a type family the chain cannot hold.

`verifyLive(dsi, schema: ..., entityTypes: ...)` is its live half: the same
comparison with the **actual** schema read from the connected database's
catalogue (`TomLiveSchemaReader`, the reader the framework-table check uses —
see [What the Live Check Adds](#what-the-live-check-adds)). It reads the tables
the entities of `dsi.name` and `schema` map, classified in the database's own
dialect, so a table applied correctly once and edited by hand afterwards — a
column dropped, a type changed, a table removed — is reported as
`missingColumn`, `columnTypeMismatch` or `missingTable`, its message naming the
live database. It needs a server; `test/schema_convergence_db_test.dart` drops a
column and a table by hand and runs it on MariaDB and PostgreSQL.

### When the Entity Model Contradicts Itself

Several entities may map the same table, and that is normal: a table is often
read through more than one projection, and the projections differ only in which
columns and which member shapes they present. `TomEntitySchemaReader.read`
merges their columns for exactly that reason.

Their **primary keys** cannot be merged, because a table has exactly one. If two
entities on one table declare different keys, one of the two declarations is
wrong, and no migration chain can reconcile them. `read` therefore returns
findings alongside the model: the first entity to declare a table fixes both its
reported origin and its key, and a later entity whose key differs produces a
`conflictingEntityPrimaryKey` error. Keys are compared as case-insensitive sets,
the same tolerance the chain comparison applies, since field declaration order
carries no intent.

The finding is distinct from `primaryKeyMismatch` on purpose. That one says the
entity model and the migration chain disagree, and sends the reader to the
migration scripts; this one says the entity model disagrees with itself, before
the chain is consulted at all, and the scripts are not where the fix goes.

The first key is kept rather than the last because the reported origin and the
reported key then describe the same entity. A union of the two would put a key
in the model that neither entity declares, and the chain comparison would then
report a second, invented mismatch against DDL that is in fact correct. The
verdict is order-independent — the contradiction is reported whichever entity is
read first — while which key survives follows the origin.

### A Version Column Must Hold a Value

Nullability is compared for one kind of column only. Every other mapped field
is Dart-nullable so that an unsaved record can exist, which says nothing about
the column; a `@TomVersion` field is the one declaration that says its column
must hold a value. `TomEntitySchemaReader` therefore reads a version column as
`nullable: false`, and when the chain leaves that column nullable the check
reports `nullableVersionColumn`, an error.

It is an error rather than a warning because the feature cannot work over such a
column: a versioned update matches its row by `version = ?`, and `NULL` equals
nothing, so every save of a row whose version is `NULL` would be refused as a
conflict (see
[Optimistic Locking](object_persistence.md#optimistic-locking)). A table that
gains a version column adds it `NOT NULL` with a default, so the rows already
there take a value:

```sql
ALTER TABLE invoice ADD COLUMN version BIGINT NOT NULL DEFAULT 0;
```

Those rows load at version `0` and move to `1` on their first save. A chain that
never adds the column at all reports the ordinary `missingColumn`.

### Replaying the Chain: What the Guards Mean

`TomSchemaDdlReader` applies each artifact's DDL to an in-memory model in the
order the engine would. Because it is modelling what a *real* server would do, a
statement that would fail against one is a chain defect and is reported — and the
`IF [NOT] EXISTS` guard is precisely how an author says the statement was meant
conditionally.

That gives one rule, applied identically in every direction:

| Statement | Unguarded | Guarded |
| --- | --- | --- |
| `CREATE TABLE` of a table the chain already has | reported | `IF NOT EXISTS` → silent no-op |
| `ADD COLUMN` of a column the table already has | reported | `IF NOT EXISTS` → silent no-op |
| `ALTER TABLE` on a table the chain does not have | reported | — |
| `DROP TABLE` of a table the chain does not have | reported | `IF EXISTS` → silent no-op |

A `DROP` that stayed quiet would be the one hole in that rule, and it would not
stay local: a mistyped table name replays clean, the table it was meant to remove
stays standing in the model, and the mistake resurfaces much later as a table the
entity model has no entity for — a finding that points at the entities, which is
not where the fix goes. `DROP TABLE` takes a list (`DROP TABLE a, b`), and every
name in it is read, for the same reason: a half-applied list leaves tables in the
model that the chain does in fact drop.

### What the Reader Refuses to Guess At

Only one `CREATE TABLE` form is modelled: `CREATE TABLE <name> (<column list>)`,
the one that spells its columns out. The forms that derive their columns from
somewhere else — `AS SELECT …`, `AS (SELECT …)`, `LIKE other` — are rejected as
an unsupported form, because the reader has no way to know what those columns
are without executing the statement, which is precisely what it does not do.

The rejection happens **before the builder is touched**, and that is the part
worth stating. Half-reading one of these is not a contained mistake:

- `CREATE TABLE copy AS SELECT id, name FROM src WHERE x = COALESCE(a, b)` — the
  first parenthesis in the statement belongs to `COALESCE`, so a header parser
  that trusts it reads `a, b` as the column list. Two "unreadable column" errors,
  **and** a table `copy` committed with no columns at all.
- `CREATE TABLE copy AS (SELECT id FROM src)` — worse, because the parenthesised
  SELECT parses *cleanly* as a one-entry column list. No error at all, and a
  fabricated column named `select`.

Either way the bogus table reaches the convergence diff, where every column the
entity model declares on it becomes a `missingColumn` divergence. The report then
describes a disagreement between the entities and the chain that does not exist —
findings generated by the parse failure, pointing away from it.

*Inside* a genuine column list the opposite rule applies, deliberately: an entry
the reader cannot read is reported on its own and the rest of the table survives.
Discarding the table there would manufacture the same derived noise for the sake
of one bad entry. Atomicity is at the level of the statement **form**, not the
entry.

### Down Scripts Are Replayed Too

`readChain` carries each migration's [down script](#down-scripts) with it
(`TomMigrationArtifact.down`), and `verify` hands the chain to
`TomSchemaConvergenceCheck.verifyDownScripts`, which replays every down script in
memory. For a migration with a down script, the schema the chain builds
*before* that migration is compared with the schema it builds with the migration
and then its down script:

| Finding | Example |
| --- | --- |
| a table left behind | the migration creates `extra`, the down script never drops it |
| a table dropped that existed before | the down script drops a table an earlier migration created |
| a column left behind or dropped | an `ADD COLUMN` the down script does not undo; a `DROP COLUMN` of an older column |
| a column whose declared type or nullability differs | a `MODIFY` the down script does not put back |
| a primary key not restored | the migration changes the key, the down script does not |
| a statement that cannot be replayed | `DROP TABLE ghost` on a table the chain does not have |

Each is a `downScriptMismatch` error whose origin is the down script
(`[2]-add_orders.down`), so a down script that does not undo its migration is
found by the check rather than by the rollback that runs it. Declared types are
compared without regard to case and spacing, and column order is not compared:
a down script that adds a dropped column back adds it at the end of the table,
which is the same schema. What the reader skips — data, indexes, views — is not
compared either.

### The Framework's Own Tables

The framework's tables — `tom_job_run`, `tom_lease`, `tom_scheduler_node`,
`tom_job_pause`, `tom_job_run_archive`,
`tom_blob`, `tom_blob_chunk`, `tom_blob_ledger`, `tom_blob_content`,
`tom_audit_trail`, `tom_merkle_leaf`, `tom_audit_question`, `tom_oauth_state`, `tom_key_challenge`,
`tom_totp_step`, `tom_two_factor_attempt`, `tom_two_factor_send`, `tom_workload_proof`,
`tom_quorum_proposal`,
`tom_service_account`, `tom_api_key`, `tom_rate_limit`,
`tom_rate_limit_block`, `tom_scim_resource`, `tom_delivery_report`, `tom_message_suppression`,
`tom_message_inbox`,
`tom_cache_invalidation`, `tom_idempotency_key`, `tom_saga`,
`tom_encryption_key`, `tom_subject_key`, `tom_transaction_decision`,
`tom_export`, `tom_sync_change`, `tom_sync_sequence`, `tom_tenant`, `tom_protocol_state` — are not
application entities
and deliberately stay that way: making them entities would pull them into the
application's reflection build and have `discoverEntityTypes()` report them
against every application schema. So they sit outside the guard above and have
a guard of their own.

Each is declared exactly once, as a **`TomFrameworkTable`** descriptor
(`datasources/framework_table.dart`) — a name, its kind, an ordered column list
with types and nullability, and its keys. Everything else is derived from it:

| Derived from the descriptor | By |
| --- | --- |
| The `CREATE TABLE IF NOT EXISTS` each store issues on first use, in the connected database's words | `create(datasource)` / `createStatements(dialect)` |
| The canonical `CREATE TABLE` this check reads | `createTableDdl` |
| The column list of every `SELECT` the store issues | `columnList` / `columnsOf([…])` |
| Every insert and replacing write the store issues | `insertRow(dialect, {column: bind}, ignoreConflict: …)` / `replaceRow(datasource, …)` |

The row writes are keyed by **column name**, not position. A positional list would put
the column list and the value list in lock-step, so adding a column would shift
every value one place along — a worse failure than the one this design removes,
because it type-checks.

Table names stay per-instance constructor arguments, so the descriptor is a
*factory* (`jobRunTable(name)`), and index names are derived from the table name
so two queues in one schema cannot collide.

`frameworkOwnedTables()` returns them all at their default names;
`frameworkSystemTables()` and `frameworkTenantTables()` return those of one
kind.

**The kind decides where a table lives** (`TomTableKind`). A **system** table is
kept once, in the system schema — the base schema of its data source, never
routed, also when a tenant is in context — and a system table that does work for
tenants names the tenant in a column: `tom_job_run.tenant` (part of the unique
window key `(job_name, tenant, window_at)`), `tom_audit_trail.tenant`,
`tom_blob.tenant`, `tom_delivery_report.tenant`,
`tom_message_suppression.tenant`, `tom_oauth_state.tenant` and
`tom_service_account.tenant`. A **tenant** table — `tom_message_inbox`,
`tom_idempotency_key`, `tom_saga`, `tom_encryption_key`, `tom_subject_key`,
`tom_scim_resource`, `tom_sync_change`, `tom_sync_sequence` and `tom_protocol_state` — is kept where
the tenant in context's data lives, and every row names its tenant. Every store
finds its data source by one rule, `TomFrameworkTable.placedInfo`; the table of
every framework table with its kind and its store is in
[tenancy.md](tenancy.md#framework-tables).

**Each kind has its migration tree.** A module's reference migrations for its
system tables are under `example/<module>/migrations/system/main/tomcore/`,
migrated once into the system schema; those for its tenant tables under
`example/<module>/migrations/tenant/default/main/`, migrated into every
tenant's data source. `verifyTree(kind: …, chain: …)` checks one tree: it
converges every framework table of that kind the tree builds (as `verifyChain`
does) and reports a table of the other kind built there — a framework table, or
the table of an entity passed as `entities` whose `@TomTenantTable`
classification is the other kind — as `misplacedTable`.

### The Four Places a Column Name Could Have Been Spelled

`TomFrameworkSchemaCheck` (`ce-fw.schema-convergence`) exists so that the single
declaration is provably the *only* one. Each of the four ways a second spelling
could survive is closed by a check, and each check has a negative test in
`test/framework_schema_test.dart` that proves it can fail:

1. **The shipped reference migration.** `verifyChain` compares the descriptors
   against the hand-written SQL under `example/*/migrations/`. Those files stay
   hand-written and reviewable on purpose — a migration is what a DBA applies and
   must read like it. What is generated is the *comparison*, not the migration.
   `modelOf` renders the descriptor's `CREATE TABLE` and feeds it through the same
   `TomSchemaDdlReader` the migration side uses, so one parser cannot disagree
   with itself about what `TINYINT(1)` means. This covers the migrations that
   ship a *descriptor* table; the ones that ship an *entity* table are pinned
   character-for-character against the entity's `createTableSql` instead — see
   [Pinning the entity-owned migrations](#pinning-the-entity-owned-migrations).
2. **The reflected row type.** `verifyRowTypes` checks that every column the row
   mapper maps is a column the descriptor declares (absent → error) and that its
   Dart type can hold the declared SQL type (mismatch → error). A descriptor
   column that no row type maps is a warning, not an error — a table may
   legitimately carry a column the mapper does not need. `String` fields are
   exempt from the type comparison: every SQL driver hands the mapper each
   column value as text, so a `String` field is the driver's raw form and claims
   nothing, which is exactly why the scheduling row types read `DATETIME(6)` as
   text and parse it with `parseSqlInstant`. A non-`String` field *is* a coercion
   claim, and is checked.
3. **The statements the stores issue.** `unknownFrameworkColumns(sql, tables)`
   audits arbitrary SQL for identifiers that no descriptor declares. The suite
   drives every statement-issuing method of every store through a recording data
   source and puts each captured statement through it.
4. **The provisioned database.** See below.

### What the Live Check Adds

The three checks above are readings of the *source tree*, so all three stay true
of a deployment whose database was provisioned correctly once and then edited by
hand: the drop of a "redundant" index, the widening of a column, the `ALTER`
applied outside the chain.

`verifyLive(datasource, tables)` reads the catalogue through
`TomLiveSchemaReader`, with the data source's dialect (`tableColumnsQuery` — `information_schema.COLUMNS` on MariaDB, the
same view joined to `pg_attribute` on PostgreSQL, both in MariaDB's column
shape) and compares what is actually there with the descriptors. Both sides are
classified in the connected database's dialect: the descriptors' canonical
`TINYINT(1)` is a truth value to MariaDB, and the `smallint` PostgreSQL stores
it as is an integer to PostgreSQL, so each side is read the way the other one
will be. `test/framework_schema_db_test.dart` runs it against both provisioning
routes — the stores' create-on-first-use and the shipped migration files (on
PostgreSQL, the generated `migrations_postgresql` ones), which must not diverge
— and then hand-edits a column to prove the comparison reports something. It is
tagged `db` and skips when no server is reachable; bring one up with
`testkit :test --profile db` (MariaDB) or `testkit :test --profile db-postgres`
(PostgreSQL).

### Pinning the Entity-Owned Migrations

Not every framework table is a descriptor. Seven of them —
`tom_user_two_factor_enrolment`, `tom_external_identity`,
`tom_external_identity_token`, `tom_resource_grant`,
`tom_principal_resource_grant`, `tom_principal_delegation` and
`tom_user_preference` — are ordinary reflected **entities**, each carrying its
own `createTableSql`. There is no descriptor to converge against, so the shipped
`.sql` is compared to that constant **verbatim**: a substring match, not a
parse. `test/reference_migrations_test.dart` holds all seven, and its negative
test mutates a constant to prove the comparison can fail.

The guard that matters most there is not any individual pin but the one that
counts them. A pin that was never written leaves nothing behind to fail — the
absence is invisible, which is exactly how two of these seven shipped unpinned.
So the same file walks both trees of `example/*/migrations/` and requires every
`.sql` it finds to be named either by the entity-pin table or by the list of
migrations covered elsewhere (`framework_schema_test.dart` for descriptors,
`audit_sql_test.dart` and `scheduling_schema_test.dart` for the triggers and
their chains). A reverse test catches list entries whose file is gone. Adding a
migration without a guard therefore fails when it is added, rather than when it
drifts.

## What Returns a Future, and Why

Reading migration files is synchronous everywhere in this module, and the
signatures say so. **A `Future` here means a database is involved** — nothing
else does:

| Synchronous | Asynchronous |
| --- | --- |
| `TomSchemaConvergenceCheck.checkAll` / `checkSchema` / `readChain` / `verify` | `TomDbMigrations.migrateAll` / `migrateDataSource` / `migrateTree` |
| `TomFrameworkSchemaCheck.verifyChain` / `verifyRowTypes` | `TomDbMigrator.applyMigration` / `initializeMigration` |
| `TomSchemaDdlReader.replay`, `TomDbMigrations.collectMigrationFiles` / `collectDownMigrationFiles` / `isDownMigration` | `TomFrameworkSchemaCheck.verifyLive` |
| `TomSqlMigrationAdaptor.migrationLockName` | `TomDbMigrations.withMigrationLock` / `repair` / `repairFromArgs` / `rollback` / `rollbackDataSource` / `rollbackFromArgs`, `TomDbMigrator.withMigrationLock` / `repair` / `rollback` |

An `async` method whose I/O is all synchronous never yields: the future is
complete before the first `await`, so the signature promises the caller that the
walk is off the event loop while it blocks the loop entirely — a mis-signalled
cost that matters most where these checks actually run, at startup.

The rule is worth keeping because it is what makes the signature readable at a
glance. A caller seeing `Future` knows a connection is in play and a failure can
be a network failure; a caller seeing a plain return knows the work is a file
walk that either produces a report or throws on the spot.

## Reading raw SQL: one lexer, not five

Two things in this module walk migration text character by character: the
**applier**, which must send a script one statement at a time, and the
**reader**, which parses a schema out of it. Both need the same answer to the
same question — *is this character inside a quoted run?* — and getting it wrong
does not fail loudly. It cuts a statement in half inside a string literal and
sends a syntactically broken fragment to the server, or it swallows a closing
quote and welds two statements into one.

`TomSqlLexer` is the single place that answers it. `endOfQuotedRun` finds where
a quoted run closes; `splitStatements` is built on it and is the package's one
statement splitter, used by the applier directly and by the reader through
`TomSchemaDdlReader.splitStatements`. It lives one layer down, in
[datasources](datasources.md) (`sql_lexer.dart`), because the SQL drivers need
the same answer — they refuse a multi-statement command — and a module below
this one cannot import from it.

The escaping rules it implements are the ones MariaDB actually has, which are
not uniform across the three quote characters:

| Quote | `''` doubling | `\'` backslash |
| --- | --- | --- |
| `'` string literal | yes | yes |
| `"` string literal | yes | yes |
| `` ` `` identifier | yes | **no** |

A backslash is an ordinary character inside a backtick identifier:
``CREATE TABLE `bs\` (id INT)`` creates a table genuinely named ``bs\`` and
terminates at that second backtick. Both backslash columns assume the default
`sql_mode` (`NO_BACKSLASH_ESCAPES` off), which is the mode migrations run under.
PostgreSQL reads a backslash in an ordinary literal as itself, so `'C:\'` is a
complete literal there. The lexer takes the database's rule as
`backslashEscapes` — a dialect states it as
`TomStandardSqlDialect.backslashEscapes`, `false` for PostgreSQL — and the
PostgreSQL adaptor splits its scripts, and the SQL drivers check for a second
statement, by their own database's rule. The driver's placeholder scan reads the
same rule (`SqlPlaceholderScan.toPositional(backslashEscapes: false)`).

**The splitter keeps comments.** They are not noise that can be dropped on the
way to the server: `/*!40101 SET NAMES utf8 */` is a MariaDB *executable*
comment — real, version-gated SQL — so stripping it would silently discard a
statement the migration author wrote. Comment removal is therefore a separate,
opt-in step, `TomSchemaDdlReader.stripComments`, which only the reader takes
because it compares declared structure rather than executing anything.

Splitting at all matters because the underlying `mysql_client` only half-reads a
multi-statement command: it consumes the first result set and leaves the rest,
desyncing the single shared connection so every later read returns stale data.

### Structure comes from tokens, never from `indexOf`

Once a statement is split off, the reader has to find things inside it: where the
column list opens, where the `ALTER` actions begin, which columns a
`PRIMARY KEY` names. Every one of those is a question about *structure* — about
the token after the table name, or the bracket that opens a group — and none of
them can be answered by searching the raw text for a name or a character.

Searching answers a different question: the **first** place those characters
occur. That is a different place whenever the name is a substring of what
precedes it, and names are substrings of keywords far more often than the
examples suggest. `ALTER TABLE ab ADD COLUMN …` written in ordinary lowercase
finds the `ab` inside `table`; uppercase DDL escapes only because `indexOf` is
case-sensitive. A bracket inside a quoted identifier is likewise a character of a
name, not structure: ``CREATE TABLE `w(1)` (id BIGINT)`` opens its column list at
the *second* `(`.

The failure mode is what makes this worth a rule. Neither misfire raises a parse
error — the reader carries on and builds a **wrong schema**: a table registered
under a truncated name, a column silently never added, a primary key quietly
dropped. The comparison then reports a divergence the chain does not have, with a
message naming a fragment of a keyword. A false divergence that points at the
wrong thing costs more to diagnose than an outright parse failure.

So the reader derives structure two ways only, and never a third:

- **From the token list** produced by its own tokenizer — `ALTER` actions are
  everything past the third token, not everything past the first textual
  occurrence of the name. The tokenizer keeps quoted runs whole and keeps a
  parenthesised group attached to the word before it, so `KEY(a, b)` (which
  MariaDB accepts) is one token; keyword comparisons take the head of a token for
  that reason.
- **From a quote-aware scan** when a character genuinely is the target — finding
  the bracket that opens a group skips quoted runs via `TomSqlLexer`, so brackets
  inside an identifier are passed over.

## Verification

Four suites always run: one per half of the module, the orchestrator, and the
module's error vocabulary.

`test/migration_kinds_test.dart` holds [Migration Kinds and Invasive
Runs](#migration-kinds-and-invasive-runs) with the in-memory migrator and a
recording snapshotter: the marker read from the leading comments and left out
of the checksum; an undeclared migration refused before anything runs; an
expand-only run leaving a failed tenant served; an invasive run snapshotting
each schema before its migration and holding its tenants in maintenance until
the last; a failure stopping the run and restoring every schema newest first,
the tenants back to where they were; the system schema part of the unit when
its migration is invasive; a failed restore leaving its tenants
`migration-failed`; and `migrateTenant` as a unit of its own.
`test/schema_snapshot_db_test.dart` (tagged `db`, on MariaDB and PostgreSQL)
snapshots a schema with foreign keys, a trigger, a view and counters, changes
it invasively and restores it — tables, columns, rows, the foreign key
enforced, the trigger firing, the view back and the counters where they were —,
refuses a second snapshot, and fails an invasive run in one of two schema
tenants: both are restored, serve again, and their histories are back at the
version before.

`test/db_migration_error_keys_test.dart` pins the module's error vocabulary: each case reaches a raise with a real input and asserts the exact key, so a key the module stops raising, or raises for a different condition, fails by name. None needs a database.

`test/db_migration_test.dart` covers the connection-free surface: file-name
parsing and its refusals, ascending-version ordering on the parsed integer,
duplicate basenames and duplicate versions, environment tag parsing and
selection, `resolveActiveEnvironment` and its uninitialised-environment
fallback, adaptor discovery and instantiation, the checksum and its
well-formedness test, and the missing-directory refusal. It also drives
`migrateDataSource` through a stub migrator, which is how the schema lifecycle
— rebind, apply, reset — is asserted without a server.

`test/schema_convergence_test.dart` covers the reading half: type-family
classification and compatibility, `TomSchemaBuilder`, the DDL reader's statement
lexing and its replay of `CREATE` / `ALTER` / `DROP`, `TomEntitySchemaReader`,
and `TomSchemaConvergenceCheck` end to end, including the duplicate-basename and
missing-directory refusals. Two of its groups check the *document* rather than
the code — that the tolerance the summary states is the tolerance the code
applies, and that the builder documents the contract it actually has.

`test/optimistic_locking_test.dart` covers [A Version Column Must Hold a
Value](#a-version-column-must-hold-a-value): an `ADD COLUMN … NOT NULL DEFAULT`
migration converges, a nullable one is reported as `nullableVersionColumn`, and
a chain that never adds the column is a `missingColumn`.
`test/optimistic_locking_db_test.dart` applies that migration through the
adaptor of the database the DB suites run against to a table that already holds
a row.

`test/framework_schema_test.dart` covers the framework-table check against the
shipped migrations, the reflected row types and the statements the stores issue,
and `test/reference_migrations_test.dart` pins the seven entity-owned
migrations; both are described under [Schema
Convergence](#schema-convergence).

`test/structured_logs_readiness_test.dart`, in the group
`framework readiness`, pins `TomDbMigrations.runs`: a call against a missing
directory throws and leaves the system schema's run `failed`, and the readiness
check then answers not ready — see [Where the last run stands](#where-the-last-run-stands).

`test/migration_orchestrator_test.dart` drives `migrateAll` with the
in-memory migrator: the system tree and the implicit type `default` without a
tenancy; a fatal system failure; the flat layout, an undeclared type's tree and
a type tree over a data source the type does not route, each refused before
anything runs; two types and three tenants with one failing — marked
`migration-failed` with its error while the others are `active` with their
versions recorded — then retried alone; bounded parallelism; a suspended tenant
staying suspended and a removed one left out; a type `default` whose shared
tenants share the system schema's target; the registry lock; and the readiness
check per target. `test/migration_orchestrator_db_test.dart` runs the same on
MariaDB and PostgreSQL: the system tree in the system schema only, `standard`'s
tree in a tenant's own schema and the type's shared schema with a versioning
table each, `enterprise`'s failing in a tenant's own database, the tenant
repaired (MariaDB) and migrated alone to `active`, and a tenant rollback
undoing its own target only.

`test/schema_version_guard_test.dart` covers the [version
guard](#rolling-deploys-version-skew) with the in-memory migrator: the expand
marker and the arithmetic of `requiredCodeVersion`, `skewOf` and `worst`; a
system schema behind the code refused with its versions, waited for while
another run migrates it, ahead by an expand migration served and by a contract
migration refused; `guardOnStart`'s settings; a tenant never migrated refused
with `tenancy.tenant.schema_behind` and served once migrated while another is
still refused and listed by readiness; an older release serving a tenant ahead
by expand migrations and refusing one ahead by a contract migration
(`tenancy.tenant.schema_ahead`); and a refresh from the registry judging again.
`test/migration_orchestrator_db_test.dart` reads the real versioning tables:
`appliedScripts` of a history and of one never migrated, and every schema
current after the run.

`test/db_migration_lock_db_test.dart` covers the [migration
lock](#one-run-per-database-at-a-time-the-migration-lock) and
[repair](#repairing-a-failed-migration) against a live server, two data sources
on one database standing for two processes: two migrators started together, of
which exactly one applies the script; a run that waits for the holder and one
that gives up after `lockWait` with `error.datasource.session_lock_timeout`; a
holder whose session ends — the process gone — releasing the lock to the next;
a run inside `withMigrationLock` not waiting for itself; and repair — `remove`
followed by a run that applies the corrected script, `markResolved` followed by
a run that skips the migration, a version with no failed record refused with
`repair.no_failed_record`, and `repairFromArgs` running the repair the command
line names. Its last group needs no database: no repair option answers `false`,
and a malformed request is refused with `db_migration.repair.invalid_arguments`.

`test/db_migration_rollback_db_test.dart` covers [down scripts and the
rollback](#rolling-migrations-back) against a live server: a set of three
migrations applied, rolled back to a version — newest first, the down scripts'
effects visible — and applied again; `-1` undoing everything and a second
rollback finding nothing to undo; a missing down script and an up script
changed since it was applied refused before anything is undone; a failing down
script leaving the migration recorded; `rollbackFromArgs` running the rollback
the command line names and refusing malformed requests and a target below
`-1`; and a two-phase data source (`mariadb_xa` / `postgresql_xa`) migrating and
rolling back through the adaptor of its database.

`test/generated_migrations_test.dart` holds the generated PostgreSQL and SQLite
reference migrations to the generator's output for their canonical sources —
see [Reference migrations for PostgreSQL and SQLite](#reference-migrations-for-postgresql-and-sqlite).
The SQLite trees are applied to a SQLite file, and the tables they build
checked against the framework's declarations, by the suite of the package
[tom_core_datasource_sqlite](../../../core_extension/tom_core_datasource_sqlite/doc/sqlite_datasource.md#verification).

`test/db_migration_db_test.dart` is what only a real server can substantiate, on
whichever database the DB suites run against:
`migrateAll` walking the committed tree under `test/fixtures/migrations/system/`,
the adaptor creating the `<schema>_versioning` table, running the script and
recording the row — then skipping it idempotently on a second run. It carries
the cases a stub cannot reach honestly: the recorded execution time on both the
succeeding and the failing path, an unreadable stored checksum, a script full of
quote characters going in and coming back out intact, and **two schemas under
one data source**, which is the only arrangement that can tell a migrator whose
applied-version state is per `(data source, schema)` pair from one whose state
is per data source. The failure path is asserted per database: on MariaDB a
failed script is recorded with `success = 0` and the next run refuses the
schema; on PostgreSQL a failed script leaves neither its first statement's table
nor a history row behind. `test/framework_schema_db_test.dart` adds the live
catalogue comparison. Both are tagged `db` and skip themselves when no server is
reachable, so the default `testkit :test` run stays green without one; bring a
server up with `testkit :test --profile db` (MariaDB) or
`testkit :test --profile db-postgres` (PostgreSQL).

`example/db_migration/db_migration_example.dart` shows the connection-free
surface a caller touches — the `TomDbMigrationAdaptor` type binding, a
`TomDbVersion` row with its checksum, the file-name grammar and the ordering
rule. The names it exhibits are **parsed rather than printed**, so an example
that claimed a legal name the parser rejects would throw instead of misinforming
its reader. `example/db_migration/db_migration_repair_example.dart` shows the
half of the lock, the repair and the rollback that needs no database: the
lock's name, a command line without a repair answered `false`, malformed repair
requests refused before anything is touched, down scripts collected beside
their migrations and skipped by the forward collection, a command line without
a rollback answered `false`, and malformed rollback requests refused.
`example/db_migration/migrate_all_example.dart` runs `migrateAll` on the
in-memory migrator: a root with a system tree and two types' trees, a tenancy
of three tenants on databases of their own, one tenant's expand migration
failing — it keeps serving, the failure in its status detail — while the others
go on, the failed one migrated
alone once fixed, and the readiness check's lines per target.

One guard is worth naming separately, because it is the reason this page can be
trusted on the subject it is most likely to be wrong about. The file-name
grammar is stated in three places — the source, this guide and the example — and
`db_migration_test.dart` holds all three to what
`parseMigrationFileName` actually accepts, reading the canonical form out of the
parser's own refusal message. It further requires every migration file name any
of the three *exhibits* to parse — a down script's name by the migration it
undoes — and fails on any text still claiming
migrations run in name order. Prose about a grammar drifts from the grammar;
here it cannot drift silently.

## Core Components

- **`TomDbMigrations`** — the orchestrator and reflection-based adaptor
  discovery; `migrateAll` (the system schema, then every tenant by its type,
  answering a **`TomMigrationResult`**), `migrateFromArgs` (`--migrate`,
  `--migrate-tenant`) and `migrateOnStart` (`migrations.onStart`), and `runs`
  (a **`TomMigrationRun`** per target with its `TomMigrationTargetKind` and
  `TomMigrationRunState`), the record readiness reads; `requireKinds` and
  `snapshotter` — every migration's declared **`TomMigrationKind`** and the
  **`TomSchemaSnapshotter`** an invasive run snapshots and restores its
  schemas with (**`TomSqlSchemaSnapshotter`** by default, each snapshot a
  **`TomSchemaSnapshot`**).
- **`TomMemoryDbMigrator`** — a migrator in memory, for tests and examples of
  the orchestration.
- **`TomDbMigrator`** (+ the `TomDbMigrationAdaptor` annotation) — the migrator
  contract, including `withMigrationLock` (one run per database at a time),
  `repair` with its **`TomMigrationRepair`** action, and `rollback` with the
  **`TomMigrationScript`**s it undoes with.
- **`TomDbMigrations.withMigrationLock` / `repair` / `repairFromArgs`** — the
  migration lock by data-source name, the repair of a failed record, and its
  command-line form (`--repair-migration`, `--repair-action`).
- **`TomDbMigrations.rollback` / `rollbackDataSource` / `rollbackFromArgs`**,
  with `collectDownMigrationFiles` / `isDownMigration` / `downSuffix` — the
  rollback of applied migrations with their down scripts, and its command-line
  form (`--rollback-migrations`).
- **`TomSqlMigrationAdaptor`**, **`MariadbMigrationAdaptor`**,
  **`TomTransactionalSqlMigrationAdaptor`**, **`PostgresMigrationAdaptor`**,
  **`SqliteMigrationAdaptor`** and **`TomDbVersion`** — the database-neutral
  SQL migrator, its MariaDB (`mariadb`, `mariadb_xa`), PostgreSQL
  (`postgresql`, `postgresql_xa`) and SQLite (`sqlite`) implementations — the
  latter two on the transactional base — and the versioning-row type.
- **`TomDbMigrationException` / `TomSqlMigrationException` /
  `MariadbMigrationException` / `PostgresMigrationException` /
  `SqliteMigrationException`** — the error types.
- **`TomSchemaConvergenceCheck`** — the application-entity guard, plus
  `TomSchemaModel` / `TomSchemaDdlReader`, the model and the DDL parser both
  guards share.
- **`TomFrameworkSchemaCheck`** — the framework-table guard: `verifyChain`,
  `verifyRowTypes`, `verifyLive`, and `frameworkOwnedTables()`.
- **`TomFrameworkTable`** (in the datasources module) — the single declaration
  every framework table's DDL and statements are derived from.

## Not Yet Implemented

- **A failed MariaDB migration is refused until an operator repairs it.**
  `initializeMigration` reads the history and stops the run when it holds a
  `success = 0` row, naming the version, the description, the schema and the
  repair — see [Idempotency and Stability](#idempotency-and-stability). Nothing
  retries the script and nothing undoes what it left: the operator finishes or
  reverses the part-applied change by hand and then
  [repairs the record](#repairing-a-failed-migration), which only changes the
  history.

  On PostgreSQL the case does not arise: a failed script is rolled back with
  its version row and is simply applied again on the next run (see
  [A failed script](#a-failed-script-recorded-on-mariadb-rolled-back-on-postgresql)).
  On MariaDB, refusing is the answer rather than retrying because **MariaDB does
  not roll DDL back**: a script that failed halfway has already applied the statements
  before the failure, so a blind re-run meets its own `CREATE TABLE` on a table
  that now exists and fails again, every time. And the refusal is not
  conditional on the node caring about that migration — a schema whose middle is
  unknown is not one later statements can be reasoned about, so it blocks the
  migrations after it too, and blocks on a node whose environment tags mean it
  would never have run the script. The damage is in the database the node is
  about to use, not in the tree it would have applied.
  <!-- pinned: test/db_migration_db_test.dart › stops the whole run, not just its own version -->
- **A down script is checked by its checksum only.** The versioning row holds
  the down script's checksum, not its text: a rollback refuses a down script
  edited since its migration was applied, but cannot run the recorded one in its
  place — the tree's down script has to be restored. A migration applied before
  the checksum was recorded, whose down script no migration run has seen since,
  has none to compare with.
  <!-- pinned: test/db_migration_rollback_db_test.dart › a down script edited since its migration was applied refuses the rollback before anything is undone -->
- **A down script is checked against the schema model only.** The
  [convergence check replays it in memory](#down-scripts-are-replayed-too) and
  compares tables, columns, types, nullability and primary keys; what the reader
  skips — data a down script should delete or restore, indexes, views — and
  what it cannot read is not compared, and a down script is never run against a
  database before a rollback runs it.
  <!-- pinned: test/schema_convergence_test.dart › a down script that leaves a table behind is reported -->
- **A snapshot copies tables, their rows and the definitions listed under
  [Snapshots](#snapshots), not everything a schema can hold.** MariaDB's
  stored routines and events, PostgreSQL's materialized views and objects of
  other schemas that depend on the schema's (a view or foreign key elsewhere,
  which the restore's `DROP SCHEMA … CASCADE` removes) are not carried; a
  PostgreSQL schema with types of its own is refused rather than half-restored.
  <!-- pinned: test/schema_snapshot_db_test.dart › SS-1: a restore undoes an invasive change: tables, columns, rows, foreign keys, triggers, views and counters as they were -->
- **The migration lock excludes only runs made through this module.** It is a
  session lock the migrators take; SQL applied by anything else — a database
  container's init hook running the same tree, a DBA's session, another
  migration tool — does not ask for it and is not held back by it.
  <!-- unpinned: absence — the lock is advisory; nothing outside the migrators takes it -->
- **The live checks run when called.** `TomSchemaConvergenceCheck.verifyLive`
  and `TomFrameworkSchemaCheck.verifyLive` compare a connected database with
  the entity model and the framework descriptors, but nothing runs them: a
  server's start does not, and a deployment that wants drift found calls them
  itself (a health check, an operator's command). They compare what the schema
  model holds — tables, columns, type families, the primary key — and not
  indexes, defaults or constraints.
  <!-- pinned: test/schema_convergence_db_test.dart › a column dropped by hand is reported as missing -->

## Dependencies

| Dependency | Kind | Imported by | For |
| --- | --- | --- | --- |
| `dart:async` | dart | `sql_migration_adaptor.dart` | `Future` |
| `dart:convert` | dart | `sql_migration_adaptor.dart` | `utf8` |
| `dart:io` | dart | `db_migration.dart`, `schema_convergence.dart` | walking the migration directory tree |
| `dart:math` | dart | `db_migration.dart` | `min` and `max`: the workers of a bounded run, a tree's highest version |
| `crypto` | package | `sql_migration_adaptor.dart` | `sha256`, for the checksum that pins a migration's SQL to the row recording it |
| `meta` | package | `sql_migration_adaptor.dart` | `@protected` on the members an adaptor supplies or calls |
| `mysql_client` | package | `schema_snapshot.dart` | `MySQLConnection`: `TomSqlSchemaSnapshotter` reads `SHOW CREATE` output and copies a MariaDB schema on one driver connection |
| `path` | package | `db_migration.dart`, `schema_convergence.dart` | migration-file name parsing |
| `tom_core_kernel` | package | 7 of 13 files | `tomReflector` (adaptor discovery, row mapping), `tomLog` |
| [audit](audit.md) | module | `framework_convergence.dart` | `auditTrailTable`, `defaultAuditTrailTable`, `defaultMerkleLeafTable`, `merkleLeafTable` |
| [audit_reports](audit_reports.md) | module | `framework_convergence.dart` | `auditQuestionTable`, `defaultAuditQuestionTable` |
| [authentication](authentication.md) | module | `framework_convergence.dart` | `defaultApiKeyTable`, `defaultOAuthStateTable`, `defaultScimResourceTable`, `defaultServiceAccountTable`, `apiKeyTable`, `oauthStateTable`, `scimResourceTable`, `serviceAccountTable` |
| [authorization](authorization.md) | module | `framework_convergence.dart` | `defaultQuorumProposalTable`, `quorumProposalTable` |
| [cache](cache.md) | module | `framework_convergence.dart` | `defaultInvalidationTable`, `invalidationTable` |
| [cmdline](cmdline.md) | module | `db_migration.dart` | `TomArgs.parseArgsToMap`, reading `--repair-migration`, `--repair-action` and `--rollback-migrations` |
| [datasources](datasources.md) | module | 10 of 13 files | `TomDataSourceInfo` (named data sources) and its `executeCommand` / `executeQuery`; `TomSqlLexer`, the statement splitter and quote scanner; the connected data source's dialect, which `verifyLive` classifies and queries the catalogue with; `TomSqlDatasource.withSessionLock`, which holds the migration lock |
| [endpoints](endpoints.md) | module | `framework_convergence.dart` | `defaultIdempotencyTable`, `idempotencyTable` |
| [export](export.md) | module | `framework_convergence.dart` | `defaultExportRegisterTable`, `exportRegisterTable` |
| [file_storage](file_storage.md) | module | `framework_convergence.dart` | `blobChunkTable`, `blobContentTable`, `blobLedgerTable`, `blobManifestTable`, `defaultBlobChunkTable`, `defaultBlobContentTable`, `defaultBlobLedgerTable`, `defaultBlobManifestTable` |
| [little_things](little_things.md) | module | `db_migration.dart`, `mariadb_migration_adapter.dart`, `postgres_migration_adapter.dart`, `sql_migration_adaptor.dart`, `sqlite_migration_adapter.dart` | `TomServerException` |
| [messaging](messaging.md) | module | `framework_convergence.dart` | `defaultDeliveryReportTable`, `deliveryReportTable`, `defaultSuppressionTable`, `suppressionTable`, `defaultInboxTable`, `inboxTable` |
| [object_persistence](object_persistence.md) | module | `framework_convergence.dart`, `schema_convergence.dart`, `schema_snapshot.dart`, `sql_migration_adaptor.dart`, `sqlite_migration_adapter.dart` | `TomDbTable` / `TomDbColumn` on `TomDbVersion` and on the snapshotter's catalogue rows; `TomCountResult`, which SQLite's `upgradeVersioningTable` reads the versioning table's columns into; `defaultEncryptionKeyTable` and `encryptionKeyTable`, the data-key table of field-level encryption; `TomAnnotationAnalyzer.isTenantTable` and `findTable`, which `verifyTree` reads an entity's classification and table with |
| [privacy](privacy.md) | module | `framework_convergence.dart` | `defaultSubjectKeyTable`, `subjectKeyTable` |
| [ratelimit](ratelimit.md) | module | `framework_convergence.dart` | `defaultRateLimitTable`, `rateLimitTable` |
| [scheduling](scheduling.md) | module | `framework_convergence.dart` | `defaultJobRunTable`, `defaultLeaseTable`, `defaultSchedulerNodeTable`, `defaultJobPauseTable`, `defaultJobRunArchiveTable`, `jobRunTable`, `leaseTable`, `schedulerNodeTable`, `jobPauseTable`, `jobRunArchiveTable` |
| [sync](sync.md) | module | `framework_convergence.dart` | `defaultSyncChangeTable`, `defaultSyncSequenceTable`, `syncChangeTable`, `syncSequenceTable` |
| [tenancy](tenancy.md) | module | `db_migration.dart`, `framework_convergence.dart` | `TomTenancy` (the installed tenancy whose tenants `migrateAll` migrates: `tenants`, `types`, `isolationOf`, `datasourcesOf`, `runFor`, `setStatus`, `statusOf`, `unknownTenant`), `TomTenant`, `TomTenantIsolation`, `TomTenantType` (`migrations`, `treeUnder`), `TomTenantStatus`, `TomTenantRegistry` (`withMigrationLock`, `setMigrated`); `defaultTenantTable`, `tenantTable` |
| [transactions](transactions.md) | module | `framework_convergence.dart`, `schema_snapshot.dart`, `sql_migration_adaptor.dart` | `defaultSagaTable` and `sagaTable`, `defaultDecisionTable` and `decisionTable`; `TomTransactionManager.runInTransaction`, which runs a PostgreSQL or SQLite script and its version row — or a down script and the deletion of its record — as one transaction, and a PostgreSQL snapshot's restore |
