# The SQLite Driver

`SqliteDatasource` is a `TomSqlDatasource` over a SQLite database file. Every
part a SQL data source shares — the pool, the transaction a connection is
pinned to, the statement paths, the row mapping, replicas, metrics, tracing —
is `tom_core_server`'s; this page says what is particular to SQLite.

## Table of Contents

- [Opening a Database](#opening-a-database)
- [Transactions and the Write Gate](#transactions-and-the-write-gate)
- [Statements and Values](#statements-and-values)
- [Session Locks](#session-locks)
- [Tenancy](#tenancy)
- [Migrations](#migrations)
- [Building a Program](#building-a-program)
- [Error Keys](#error-keys)
- [Not Yet Implemented](#not-yet-implemented)
- [Verification](#verification)

## Opening a Database

| Setting | Default | Meaning |
| ------- | ------- | ------- |
| `type` | — | `sqlite` |
| `databaseName` | — | The database file, created when missing; `:memory:` (`SqliteDatasource.memory`) for a database in memory |
| `busyTimeoutMs` | `30000` | How long a statement waits for another process's lock on the file, and a writer of this isolate for the one before it |
| `journalMode` | `wal` | The journal mode of a file database: `wal`, `delete`, `truncate`, `persist`, `memory`, `off`; another is refused with `error.initialize.invalid_journal_mode` |
| `foreignKeys` | `true` | `PRAGMA foreign_keys` |
| `poolMaxSize`, … | as for every SQL data source | The pool settings; an in-memory database is held on one connection |

`host`, `port`, `username` and `password` are not read. Each connection runs
`PRAGMA busy_timeout`, and for a file `journal_mode` and `synchronous =
NORMAL`, then registers `regexp`. Integer settings may be given as strings, as
an environment substitution yields them.

## Transactions and the Write Gate

A transaction is `BEGIN IMMEDIATE`: it takes the file's write lock at its start,
so two writers queue there instead of one failing at its first write. A
read-only transaction is `BEGIN` on a connection set `query_only`, which SQLite
refuses every write on until the transaction ends.

`package:sqlite3` runs a statement synchronously on the calling isolate. Two
connections of one isolate that both wanted to write would meet in SQLite's own
lock: the second would wait in `busy_timeout` — blocking the isolate — for the
first, which cannot continue while the isolate is blocked. So the writers of a
file in an isolate queue in the driver, without blocking it: a write
transaction holds the file's gate from its `BEGIN IMMEDIATE` to its `COMMIT` or
`ROLLBACK`, a write outside a transaction for its statement. A writer that waits
longer than `busyTimeoutMs` is refused with `error.datasource.sqlite.busy`, and
the writers after it are not held up by it. A reader never waits: in WAL mode it
reads the last committed state beside the writer.

Another process's writer is waited for by SQLite, up to `busyTimeoutMs`.

## Statements and Values

- Placeholders are `?`, from the framework's `:name` form through
  `SqlPlaceholderScan`; a backslash in a literal is itself.
- Values are read into the shared text convention: an integer and a fraction as
  their text, text as itself, bytes as UTF-8, `NULL` as `null`; a truth value
  reads `1`/`0`. Instants are the `DATETIME(6)` text `sqlInstant` writes.
- The generated key is the one integer `RETURNING` answers when the statement
  asks for it, otherwise the row id an `INSERT` numbered
  (`last_insert_rowid()`). Affected rows are reported for `INSERT`, `UPDATE`,
  `DELETE` and `REPLACE` only.
- A trailing `FOR UPDATE` (`SKIP LOCKED`, `NOWAIT`) is dropped: SQLite locks the
  file, and a write transaction holds that lock from its `BEGIN IMMEDIATE`.
- `X REGEXP Y` is Dart's `RegExp(Y).hasMatch(X)`.

How the framework's tables and conflicting writes read on SQLite —
`INTEGER PRIMARY KEY AUTOINCREMENT`, the numbering trigger of an
auto-increment column that is not the key, `INSERT OR REPLACE`,
`ON CONFLICT … DO UPDATE … RETURNING`, the catalogue through `sqlite_master`
and `pragma_table_info` — is `SqliteSqlDialect`'s, described in
`tom_core_server`'s [datasources guide](../../../core/tom_core_server/doc/datasources.md).

## Session Locks

`withSessionLock(name, body)` — what the migration orchestrator and the tenant
registry serialise migrations with — needs a lock released when its holder
dies. SQLite has no named locks, so the driver holds one in two places: in the
isolate, and, for a file database, as an exclusive lock on a file of the
directory `<database>.locks/` beside it, named by a hash of the lock's name. The
operating system releases a file lock with the process that held it, as a
database server ends a session lock with its session.

Two isolates of one process share the process's file locks, so the driver does
not keep them apart: one isolate serves a database file.

## Tenancy

A SQLite file holds one schema. Shared tenants of the type `default` live side
by side in it, their rows kept apart by the tenant column, and a purge deletes
a tenant's rows from every tenant table. Schema and database isolation — and a
tenant type with a shared schema of its own — need a second schema, so the
tenancy refuses such a tenant before it records it
(`tenancy.config.isolation_unsupported`), and the dialect refuses to create or
drop one (`error.datasource.sqlite.no_schemas`).

The tenant registry, `TomSqlTenantRegistry`, works on SQLite as on the other
databases, tenant attributes and a purged tenant's kept record included.

## Migrations

`SqliteMigrationAdaptor` (in `tom_core_server`) keeps the migration history for
the type `sqlite`; SQLite rolls DDL back, so a migration that fails part-way is
undone and recorded nowhere. The framework's reference migrations in SQLite's
words are each module's `example/<module>/migrations_sqlite/` tree in
`tom_core_server`, generated from the canonical trees.

## Building a Program

`sqlite3` bundles SQLite through a build hook. A program that depends on this
package is built with `dart build cli`, which runs the hook and puts the
SQLite library beside the executable; `dart compile exe` refuses a program with
build hooks. `dart run` and `dart test` run the hook themselves.

## Error Keys

| Key | Raised when | Parameters |
| --- | ----------- | ---------- |
| `error.datasource.sqlite.busy` | A writer waited longer than `busyTimeoutMs` for the one before it | `database`, `waitMs` |
| `error.initialize.invalid_journal_mode` | `journalMode` is none SQLite knows | `journalMode` |
| `error.initialize.invalid_integer` | `busyTimeoutMs` given as text that is no integer | `setting`, `value` |
| `error.datasource.sqlite.no_schemas` | Creating or dropping a schema or database, or pointing at another schema (`SqliteSqlDialect`) | `operation` |
| `error.datasource.sqlite.no_modify` | A canonical `ALTER TABLE … MODIFY` translated for SQLite (`SqliteSqlDialect`) | `statement` |

A statement SQLite refuses fails with the shared keys of every SQL data source
(`error.result_processing.executecommand_failed` and the others), the SQLite
error as their root exception.

## Not Yet Implemented

- Two-phase commit: SQLite has no prepared transactions.
- Read replicas of a file are possible through the shared settings but serve
  nothing a single file does not.
- Keeping two isolates of one process apart on one file.

## Verification

| Suite | Settles |
| ----- | ------- |
| `test/sqlite_datasource_test.dart` | SDS-01 a file opened from configuration (WAL, foreign keys, the busy timeout); SDS-02 values, the row id, `RETURNING`, affected rows; SDS-03 commit, rollback, a read-only transaction refusing a write; SDS-04 two write transactions queued without blocking the isolate, a reader beside the writer; SDS-05 `FOR UPDATE` dropped, `REGEXP`; SDS-06 session locks, re-entrant, a second taker timed out; SDS-07 a writer past its busy timeout refused (`error.datasource.sqlite.busy`, the root of the shared statement path's failure), the next one served; SDS-08 an in-memory database on one connection; SDS-09 settings as strings, a `busyTimeoutMs` that is no integer and an unknown journal mode refused. |
| `test/sqlite_framework_test.dart` | SFW-01 a repository's save, find, update and delete; SFW-02 the reference migrations applied by the orchestrator and checked against the framework's declarations; SFW-03 the tables the stores create on first use, checked likewise; SFW-04 the job queue numbering its runs and claiming each once; SFW-05 a framework table gaining a column added after it was created; SFW-06 a column an existing row cannot fill refused (`error.datasource.framework_table.missing_column`); SFW-07 an address block kept in the file across a restart, escalated there and lifted. |
| `test/sqlite_tenancy_test.dart` | STN-01 the SQL tenant registry with attributes and a purged record; STN-02 shared tenants, their attributes, a purge that keeps the record; STN-03 schema and database isolation refused before anything is recorded. |
| `test/example_test.dart` | The example runs to the end. |

```bash
dart test
```

No server and no container: the suites run on SQLite files in the system's
temporary directory, each suite a file of its own (`TomTestDatabase`, engine
`sqlite`), removed when it ends.
