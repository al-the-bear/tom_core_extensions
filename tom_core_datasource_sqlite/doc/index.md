# tom_core_datasource_sqlite — documentation

The catalogue of this package's documentation. The package
[README](../README.md) says what the package is for and how a server opens a
SQLite data source; the pages below carry the detail.

| Document | Covers |
| -------- | ------ |
| [sqlite_datasource.md](sqlite_datasource.md) | Settings, transactions and the write gate, statements and values, session locks, tenancy, migrations, the error keys, verification |
| [api/api_summary_index.md](api/api_summary_index.md) | The API reference index |
| [api/api_summary_sqlite_datasource.md](api/api_summary_sqlite_datasource.md) | `SqliteDatasource` and `SqliteDatasourceException`: every public member, with signatures |

**Elsewhere in the workspace:**

| Document | Covers |
| -------- | ------ |
| [`tom_core_server/doc/datasources.md`](../../../core/tom_core_server/doc/datasources.md) | The data-source registry, the connection pool, the transaction seam and the dialects, `SqliteSqlDialect` among them |
| [`tom_core_server/doc/db_migration.md`](../../../core/tom_core_server/doc/db_migration.md) | The migration orchestrator and its adaptors, `SqliteMigrationAdaptor` among them, and the reference migrations |
| [`tom_core_server/doc/tenancy.md`](../../../core/tom_core_server/doc/tenancy.md) | Tenancy: the registry, tenant attributes, purging, and what a database of one schema serves |
