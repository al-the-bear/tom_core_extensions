# Tom Core Datasource SQLite API Reference: Index

API summaries for `tom_core_datasource_sqlite` — the SQLite driver of the Tom
Framework's SQL data sources. The barrel
(`lib/tom_core_datasource_sqlite.dart`) exports one module, documented here.

Each summary follows the standard format (Overview with source paths, class
hierarchy, per-class constructors / static & instance members). Only public
members are listed; `_`-prefixed declarations are omitted.

## Quick Navigation

| Module | Summary | What it provides |
| ------ | ------- | ---------------- |
| SQLite Datasource | [api_summary_sqlite_datasource.md](api_summary_sqlite_datasource.md) | `SqliteDatasource`, the data-source type `sqlite`, and its exception. |

## Modules

### SQLite Datasource (`lib/src/sqlite_datasource.dart`)

| Type | Kind | Description |
| ---- | ---- | ----------- |
| `SqliteDatasource` | class | A `TomSqlDatasource` over a SQLite file, registered as the type `sqlite`. |
| `SqliteDatasourceException` | class | The driver's `TomSqlDatasourceException`. |

## Alphabetical Type Index

| Type | Module |
| ---- | ------ |
| `SqliteDatasource` | SQLite Datasource |
| `SqliteDatasourceException` | SQLite Datasource |

The dialect (`SqliteSqlDialect`) and the migration adaptor
(`SqliteMigrationAdaptor`) are `tom_core_server`'s; see its
[datasources](../../../../core/tom_core_server/doc/api/api_summary_datasources.md)
and [db_migration](../../../../core/tom_core_server/doc/api/api_summary_db_migration.md)
summaries.
