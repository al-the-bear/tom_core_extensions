# Changelog

## 0.1.1

- **Fixed:** the reflection segment is regenerated: it was behind
  tom_core_server's current types (found by `buildkit :check`'s
  `generated.fresh`).

## 0.1.0

The first release: the SQLite driver of the Tom Framework's SQL data sources,
in `tom_core_extensions`.

- **`SqliteDatasource`**, registered as the data-source type `sqlite`, over
  `sqlite3` ^3.9.3 (SQLite bundled by its build hook): `databaseName` a file
  or `:memory:` (one connection), `busyTimeoutMs` (30000), `journalMode`
  (`wal`), `foreignKeys` (on).
- **Transactions**: `BEGIN IMMEDIATE`, and `BEGIN` on a `query_only`
  connection for a read-only one; the writers of one file in an isolate queue
  for it without blocking the isolate (`error.datasource.sqlite.busy` after
  `busyTimeoutMs`).
- **Statements**: `?` placeholders through `SqlPlaceholderScan`, values read
  into the shared text convention, the generated key from `RETURNING` or
  `last_insert_rowid()`, `FOR UPDATE` dropped, `REGEXP` registered.
- **Session locks**: held in the isolate and as an exclusive lock on a file in
  `<database>.locks/`.
- **`SqliteDatasourceException`**: the driver's `TomSqlDatasourceException`.
