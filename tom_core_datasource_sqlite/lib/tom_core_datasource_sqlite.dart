/// The SQLite driver of the Tom Framework's SQL data sources:
/// `SqliteDatasource`, registered as the data-source type `"sqlite"`.
///
/// A program that imports this library and reflects it — its reflection seed
/// reaches the package — opens SQLite data sources from configuration:
///
/// ```yaml
/// datasources:
///   main:
///     type: sqlite
///     databaseName: /var/lib/app/app.sqlite
/// ```
library;

export 'src/sqlite_datasource.dart';
