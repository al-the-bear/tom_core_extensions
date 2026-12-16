# tom_core_datasource_sqlite

> **Attribution.** The Tom Framework is developed by Peter Nicolai Alexis Kyaw.
> These packages are BSD-3-Clause licensed.

The SQLite driver of the Tom Framework's SQL data sources: `SqliteDatasource`,
registered as the data-source type `sqlite`, so
[`tom_core_server`](../../core/tom_core_server/README.md)'s repositories,
migrations, stores and shared tenancy run on one database file — a server of
one instance that needs no database server beside it.

| Library | Holds |
| ------- | ----- |
| `package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart` | `SqliteDatasource`, `SqliteDatasourceException` |

## Overview

A server opens its data sources from configuration; with this package imported
and reflected, `type: sqlite` opens a SQLite file:

```yaml
datasources:
  main:
    type: sqlite
    databaseName: /var/lib/app/app.sqlite   # or :memory:
```

The driver is built on [`sqlite3`](https://pub.dev/packages/sqlite3) 3.x, which
bundles SQLite through a build hook. That is why it is a package of its own and
not part of `tom_core_server`: a program that depends on it is built with
`dart build cli` — `dart compile exe` refuses packages with build hooks — and
carries the SQLite library beside its executable. A server that does not use
SQLite does not depend on it, and compiles with `dart compile exe`.

What depends on the database rather than the driver is in `tom_core_server`:
`SqliteSqlDialect` (the framework's canonical DDL and conflicting writes in
SQLite's words), `SqliteMigrationAdaptor` (the migration history, registered
for the type `sqlite`), and the reference migrations in SQLite's words, each
module's `example/<module>/migrations_sqlite/` tree.

## Installation

```yaml
dependencies:
  tom_core_server: ^1.20.0
  tom_core_datasource_sqlite: ^0.1.0
```

Dart SDK `^3.10.0`. Build a program that uses it with `dart build cli`.

## Features

| Feature | What it does |
| ------- | ------------ |
| `type: sqlite` | `databaseName` the file (created when missing) or `:memory:`; `busyTimeoutMs`, `journalMode` (`wal`), `foreignKeys` (on). `host`, `port`, `username` and `password` are not read. |
| Transactions | `BEGIN IMMEDIATE`: the file's write lock from the start, so writers queue rather than fail; a read-only transaction is `BEGIN` on a `query_only` connection. |
| Writers of one file | queued in the isolate without blocking it, up to `busyTimeoutMs` (`error.datasource.sqlite.busy`); readers read beside the writer (WAL). |
| Statements | `?` placeholders, values in the shared text convention, the generated key from `RETURNING` or the row id, `FOR UPDATE` dropped, `REGEXP` as Dart's `RegExp`. |
| Session locks | `withSessionLock` held in the isolate and as an exclusive lock on a file in `<database>.locks/`, released with the process. |
| Tenancy | shared tenants of the type `default`; schema and database isolation refused (`tenancy.config.isolation_unsupported`). |

## Quick start

```dart
import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'app.reflection.dart'; // the program's reflection seed

Future<void> main() async {
  initializeReflection();
  await TomDataSourceInfo.initializeDatasourceInfo({
    'main': {'type': 'sqlite', 'databaseName': 'app.sqlite'},
  });
  final main = TomDataSourceInfo.getDataSourceInfo('main')!.datasource;
  await main.executeCommand('CREATE TABLE IF NOT EXISTS note (text TEXT)');
  await TomDataSourceInfo.closeAll();
}
```

## Example

[`example/sqlite_datasource_example.dart`](example/sqlite_datasource_example.dart)
opens a file from configuration, creates a table from the canonical DDL, runs a
transaction that commits and one that rolls back, and reads the numbered row
back — each step checked:

```bash
dart run example/sqlite_datasource_example.dart
```

## Limits

- One schema per file: no schema or database isolation, no tenant type with a
  shared schema of its own.
- One isolate serves a database file: session locks keep processes apart, not
  two isolates of one process.
- No two-phase commit; a SQLite data source takes part in a transaction as a
  one-phase participant.
- A statement runs synchronously on the calling isolate (`package:sqlite3`), so
  a long statement holds it for its duration.

## Documentation

| Document | Covers |
| -------- | ------ |
| [doc/index.md](doc/index.md) | The catalogue of this package's documentation |
| [doc/sqlite_datasource.md](doc/sqlite_datasource.md) | Settings, transactions and the write gate, statements and values, session locks, tenancy, migrations, the error keys, verification |
| [doc/api/api_summary_index.md](doc/api/api_summary_index.md) | The API reference |

## Dependencies

| Dependency | Kind | For |
| ---------- | ---- | --- |
| `sqlite3` | runtime | SQLite, bundled by its build hook: the connection, prepared statements, functions |
| `tom_core_server` | runtime | `TomSqlDatasource`, `SqliteSqlDialect`, `TomDatasourceDriver`, `SqlPlaceholderScan`, `TomReplicaRouting`, `TomSqlResultValues` |
| `tom_core_kernel`, `tom_core_kernel_base`, `tom_reflection` | runtime | `tomLog`, the reflector, and what the package's reflection segment imports |
| `tom_core_test_support` | dev | `TomTestDatabase` with the engine `sqlite` |
| `test`, `lints`, `path` | dev | The suites and analysis |

## Status

Version **0.1.0**. `dart test` runs every suite against SQLite files in the
system's temporary directory — no server, no container — and the example runs
as a test of its own.
