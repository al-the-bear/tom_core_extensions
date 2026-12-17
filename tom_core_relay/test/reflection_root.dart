/// The reflection root of this package's server suites: the relay's
/// service, its implementation and its configuration class with the server
/// surface they reach (`buildkit :reflectiongenerator`,
/// `reflection_root.reflection.dart`).
library;

import 'package:tom_core_relay/tom_core_relay.dart';

/// Keeps the relay's annotated classes in this root's import graph.
const List<Type> reflectionRootAnchors = [
  TomRelayService,
  TomRelayServer,
  TomRelayServerConfiguration,
];

void main() {}
