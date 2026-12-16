/// The reflection root of this package's suites: the driver
/// (`@TomDatasourceDriver("sqlite")`), the suite's entities and the server
/// surface they reach (`buildkit :reflectiongenerator`,
/// `reflection_root.reflection.dart`).
library;

import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart';

import 'fixtures.dart';

/// Keeps the driver and the fixtures in this root's import graph.
const List<Type> reflectionRootAnchors = [
  SqliteDatasource,
  SqliteTask,
  SqliteTenantNote,
];

void main() {}
