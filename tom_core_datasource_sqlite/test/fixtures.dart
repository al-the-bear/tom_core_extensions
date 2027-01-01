/// The suite's entities and its database, and where the server's reference
/// migrations are.
library;

import 'dart:io';
import 'dart:isolate';

import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

/// The data source every entity of the suite binds to.
const String sqliteTestDatasource = 'sqlite_test';

/// A database file of the suite's own (`TomTestDatabase`, engine `sqlite`).
TomTestDatabase suiteDatabase() => TomTestDatabase(
  datasourceName: sqliteTestDatasource,
  envPrefix: 'TOM_SQLITE_TEST_DB',
  defaultEngine: 'sqlite',
);

/// A task: every column type a repository maps.
@tomReflector
@TomDbTable(
  datasource: sqliteTestDatasource,
  table: 'lite_task',
  primaryKeyFields: ['id'],
)
class SqliteTask {
  /// The row id SQLite numbers.
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int? id;

  /// A text column.
  @TomDbColumn(columnName: 'title')
  String? title;

  /// An integer column.
  @TomDbColumn(columnName: 'priority')
  int? priority;

  /// A truth value, stored as `1` / `0`.
  @TomDbColumn(columnName: 'done')
  bool? done;

  /// A fraction.
  @TomDbColumn(columnName: 'weight')
  double? weight;

  /// An instant, stored as the `DATETIME(6)` text in UTC.
  @TomDbColumn(columnName: 'due_at')
  DateTime? dueAt;
}

/// The repository of [SqliteTask].
class SqliteTaskRepository
    extends TomSqlDatasourceRepository<SqliteTask, int> {}

/// The canonical DDL of [SqliteTask]'s table.
const String sqliteTaskDdl = '''
CREATE TABLE IF NOT EXISTS lite_task (
  id       BIGINT       NOT NULL AUTO_INCREMENT,
  title    VARCHAR(255) NULL,
  priority INT          NULL,
  done     TINYINT(1)   NULL,
  weight   DOUBLE       NULL,
  due_at   DATETIME(6)  NULL,
  PRIMARY KEY (id)
)''';

/// A note of a tenant: a tenant table, routed by the tenant in context.
@tomReflector
@TomTenantTable()
@TomDbTable(
  datasource: sqliteTestDatasource,
  table: 'lite_tenant_note',
  primaryKeyFields: ['id'],
)
class SqliteTenantNote {
  /// The row id.
  @TomEntityId()
  @TomDbColumn(columnName: 'id', isReadOnly: true)
  int? id;

  /// The tenant the note belongs to, filled on insert.
  @TomDbColumn(columnName: 'tenant_id')
  String? tenantId;

  /// The note's text.
  @TomDbColumn(columnName: 'text')
  String? text;
}

/// The repository of [SqliteTenantNote].
class SqliteTenantNoteRepository
    extends TomSqlDatasourceRepository<SqliteTenantNote, int> {}

/// The canonical DDL of [SqliteTenantNote]'s table.
const String sqliteTenantNoteDdl = '''
CREATE TABLE IF NOT EXISTS lite_tenant_note (
  id        BIGINT      NOT NULL AUTO_INCREMENT,
  tenant_id VARCHAR(32) NOT NULL,
  text      TEXT        NULL,
  PRIMARY KEY (id),
  KEY ix_lite_tenant_note_tenant (tenant_id)
)''';

/// The root of the tom_core_server package this suite resolves.
Directory serverPackageRoot() {
  final library = Isolate.resolvePackageUriSync(
    Uri.parse('package:tom_core_server/tom_core_server.dart'),
  )!;
  return File.fromUri(library).parent.parent;
}

/// The server's reference migrations in SQLite's words, one chain per module
/// and tree, laid out as `TomDbMigrations.migrateAll` reads them under
/// `system/<datasource>/<schema>/` — concatenated into one chain, renumbered in
/// chain order, as the server's framework-schema suite does for the other
/// databases.
Directory referenceMigrationRoot(String datasource, String schema) {
  final example = Directory('${serverPackageRoot().path}/example');
  final chains = [
    for (final module in example.listSync().whereType<Directory>())
      for (final tree in ['system/main/tomcore', 'tenant/default/main'])
        if (Directory('${module.path}/migrations_sqlite/$tree').existsSync())
          '${module.path}/migrations_sqlite/$tree',
  ]..sort();
  final root = Directory.systemTemp.createTempSync('tom_sqlite_migrations_');
  final target = Directory('${root.path}/system/$datasource/$schema')
    ..createSync(recursive: true);
  var version = 0;
  for (final chain in chains) {
    // In version order, as the orchestrator applies them: `[10]` after `[9]`.
    int number(File file) => int.parse(
      RegExp(r'\[([0-9]+)\]').firstMatch(file.uri.pathSegments.last)!.group(1)!,
    );
    final files = Directory(chain).listSync().whereType<File>().toList()
      ..sort((a, b) => number(a).compareTo(number(b)));
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      final tail = name.substring(name.indexOf(']-') + 2);
      file.copySync('${target.path}/[${++version}]-$tail');
    }
  }
  return root;
}
