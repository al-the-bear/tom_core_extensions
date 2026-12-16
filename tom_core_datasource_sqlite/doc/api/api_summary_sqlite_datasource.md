# Tom Core Datasource SQLite API Reference: tom_core_datasource_sqlite

The SQLite driver of the Tom Framework's SQL data sources: `SqliteDatasource`
and `SqliteDatasourceException`. One library,
`package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart`.

For settings, the write gate, session locks and the error keys, see
[sqlite_datasource.md](../sqlite_datasource.md); for the shared SQL data source
(`TomSqlDatasource`) and the dialect (`SqliteSqlDialect`), `tom_core_server`'s
[datasources summary](../../../../core/tom_core_server/doc/api/api_summary_datasources.md).

## Table of Contents

- [Overview](#overview)
- [Class Hierarchy](#class-hierarchy)
- [Classes](#classes)
  - [SqliteDatasource](#sqlitedatasource)
  - [SqliteDatasourceException](#sqlitedatasourceexception)

## Overview

Source: `lib/src/sqlite_datasource.dart`.

| File | Declares |
| ---- | -------- |
| `sqlite_datasource.dart` | `SqliteDatasource`, `SqliteDatasourceException` |

A program opens the driver from configuration (`type: sqlite`), which finds it
by its `@TomDatasourceDriver("sqlite")` annotation, or constructs it and calls
`connect()`.

## Class Hierarchy

```text
TomSqlDatasource  (tom_core_server)
    └── SqliteDatasource
TomSqlDatasourceException  (tom_core_server)
    └── SqliteDatasourceException
```

## Classes

### SqliteDatasource

A `TomSqlDatasource` over a SQLite database file, registered as the data-source
type `sqlite` (`@TomDatasourceDriver("sqlite")`, `@tomReflector`).

- **Extends:** `TomSqlDatasource` (from `tom_core_server`)

#### Constructors

```dart
SqliteDatasource()
```

#### Static Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `memory` | `String` | `:memory:` — the `databaseName` of an in-memory database. |

#### Properties

| Property | Type | Description |
| -------- | ---- | ----------- |
| `busyTimeoutMs` | `int` | How long a statement waits for another process's lock on the file, and a writer of this isolate for the one before it (default `30000`). |
| `journalMode` | `String` | The journal mode of a file database (default `wal`). |
| `foreignKeys` | `bool` | Whether SQLite enforces foreign keys (default `true`). |
| `isMemory` | `bool` | *(getter)* Whether the database is in memory. |
| `databaseFile` | `String` | *(getter)* The database file's absolute path, or `:memory:`. |
| `writeGateWait` | `Duration` | *(getter)* How long a writer of this isolate waits for the one before it. |
| `sqlDialect` | `TomStandardSqlDialect` | *(override)* A `SqliteSqlDialect`. |
| `dbSystemName` | `String` | *(override)* `sqlite`. |
| `schemaName` | `String` | *(override)* `main`. |
| `driverLabel` | `String` | *(override)* `SqliteDatasource`. |
| `preparedStatementLabel` | `String` | *(override)* `SqlitePreparedStatement`. |
| `participantPrefix` | `String` | *(override)* `Sqlite`. |
| `commitStatement` | `String` | *(override)* `COMMIT`. |
| `rollbackStatement` | `String` | *(override)* `ROLLBACK`. |

#### Methods

| Method | Signature | Description |
| ------ | --------- | ----------- |
| `connect` | `Future<void> connect()` | *(override)* Opens the pool; an in-memory database's holds one connection. |
| `openLink` | `Future<TomSqlLink> openLink()` | *(override)* Opens a connection: the busy timeout, the journal mode and `synchronous = NORMAL` for a file, foreign keys, `regexp`. |
| `closeLink` | `Future<void> closeLink(TomSqlLink link)` | *(override)* Releases the write gate it holds and closes its statements and connection. |
| `validateLink` | `Future<bool> validateLink(TomSqlLink link)` | *(override)* Whether `SELECT 1` answers. |
| `prepareOn` | `Future<void> prepareOn(TomSqlLink link, String command, int parameterCount)` | *(override)* Prepares the statement on the connection and keeps it. |
| `runPreparedOn` | `Future<TomSqlResult> runPreparedOn(TomSqlLink link, String command, List<Object?> parameters)` | *(override)* Runs a prepared statement, inside the write gate where it writes. |
| `runCommandOn` | `Future<TomSqlResult> runCommandOn(TomSqlLink link, String command, Map<String, Object?>? params)` | *(override)* Runs a named-parameter statement; a transaction's `BEGIN IMMEDIATE` takes the write gate, its `COMMIT` or `ROLLBACK` gives it back. |
| `forgetStatementOn` | `void forgetStatementOn(TomSqlLink link, String command)` | *(override)* Sets a prepared statement aside to close. |
| `releaseForgottenOn` | `Future<void> releaseForgottenOn(TomSqlLink link)` | *(override)* Closes the statements set aside. |
| `isLostConnection` | `bool isLostConnection(Object error, TomSqlLink link)` | *(override)* Only a closed connection is lost. |
| `beginStatement` | `String beginStatement({required bool readOnly})` | *(override)* `BEGIN IMMEDIATE`, or `BEGIN DEFERRED` for a read-only transaction. |
| `toPositional` | `(String, List<String>) toPositional(String namedSql)` | *(override)* `:name` to `?`, a backslash in a literal as itself. |
| `tryLockOn` | `Future<bool> tryLockOn(TomSqlLink link, String name)` | *(override)* Takes the session lock in the isolate and, for a file, on its lock file. |
| `unlockOn` | `Future<void> unlockOn(TomSqlLink link, String name)` | *(override)* Releases it. |
| `getParticipantId` | `String getParticipantId()` | *(override)* `Sqlite-<file>`. |
| `canQualify` | `bool canQualify(TomSqlDatasource other)` | *(override)* Only another data source over the same file. |
| `newReplica` | `TomSqlDatasource newReplica()` | *(override)* A `SqliteDatasource`. |
| `datasourceException` | `SqliteDatasourceException datasourceException(String key, String message, {...})` | *(override)* The driver's exception. |
| `normalizeSettings` | `Map<String, dynamic> normalizeSettings(Map<String, dynamic> settings)` | *(override)* Folds `busyTimeoutMs` given as text, with the shared integer settings. |
| `bindSettings` | `void bindSettings(Map<String, dynamic> settings)` | *(override)* Binds the settings onto the fields by reflection. |

### SqliteDatasourceException

A SQLite data-source failure: open, execute, a write that waited too long for
the file.

- **Extends:** `TomSqlDatasourceException` (from `tom_core_server`)

#### Constructors

```dart
SqliteDatasourceException(
  String key,
  String defaultUserMessage, {
  Map<String, dynamic>? parameters,
  StackTrace? stack,
  Object? rootException,
  bool autoLog = false,
})
```
