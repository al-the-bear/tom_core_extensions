/// The example's reflection root: the driver, which a program finds by its
/// `@TomDatasourceDriver("sqlite")` annotation (`buildkit
/// :reflectiongenerator`, `example_reflection.reflection.dart`).
library;

import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart';

/// Keeps the driver in this root's import graph.
const Type exampleReflectionAnchor = SqliteDatasource;

void main() {}
