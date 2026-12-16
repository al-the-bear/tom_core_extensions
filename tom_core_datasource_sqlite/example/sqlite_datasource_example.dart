// The SQLite driver end to end: a data source of the type "sqlite" opened from
// configuration over a database file, a table made from the framework's
// canonical DDL, a transaction that commits and one that rolls back, a row
// numbered by SQLite and read back in the shared text convention. Every step
// checks what it did, so the program exits non-zero when one fails.
//
//     dart run example/sqlite_datasource_example.dart

import 'dart:io';

import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'example_reflection.reflection.dart';

void _check(bool holds, String what) {
  if (!holds) throw StateError('example failed: $what');
  print('ok - $what');
}

Future<void> main() async {
  // The driver is found by reflection (`@TomDatasourceDriver("sqlite")`).
  initializeReflection();
  final directory = Directory.systemTemp.createTempSync('tom_sqlite_example_');
  try {
    await TomDataSourceInfo.initializeDatasourceInfo({
      'main': {
        'type': 'sqlite',
        'databaseName': '${directory.path}/app.sqlite',
      },
    });
    final main = TomDataSourceInfo.getDataSourceInfo('main')!.datasource;
    _check(
      main is SqliteDatasource,
      'the type "sqlite" opens a SqliteDatasource',
    );

    // One declaration, written in the canonical DDL, serves every database.
    for (final statement in main.sqlDialect.translateCanonical('''
CREATE TABLE IF NOT EXISTS invoice (
  id     BIGINT       NOT NULL AUTO_INCREMENT,
  number VARCHAR(32)  NOT NULL,
  paid   TINYINT(1)   NOT NULL DEFAULT FALSE,
  PRIMARY KEY (id),
  UNIQUE KEY uq_invoice_number (number)
)''')) {
      await main.executeCommand(statement);
    }

    await TomTransactionManager.runInTransaction((_) async {
      await main.executeCommand(
        'INSERT INTO invoice (number) VALUES (:number)',
        {'number': 'INV-1'},
      );
    });
    try {
      await TomTransactionManager.runInTransaction((_) async {
        await main.executeCommand(
          "INSERT INTO invoice (number) VALUES ('INV-2')",
        );
        throw StateError('changed my mind');
      });
    } on Object {
      // The second invoice was rolled back with its transaction.
    }
    final sqlite = main as SqliteDatasource;
    final rows = await sqlite.executeResult(
      'SELECT id, number, paid FROM invoice ORDER BY id',
    );
    _check(rows.rows.length == 1, 'the rolled-back insert left no row');
    _check(rows.rows.single.text('number') == 'INV-1', 'the committed row');
    _check(rows.rows.single.boolean('paid') == false, 'a truth value as 1/0');
    _check(rows.rows.single.text('id') == '1', 'SQLite numbered the row');
  } finally {
    await TomDataSourceInfo.closeAll();
    directory.deleteSync(recursive: true);
  }
}
