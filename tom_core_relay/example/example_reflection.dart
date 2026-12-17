/// The example's reflection root: the relay's service, its implementation
/// and its configuration class (`buildkit :reflectiongenerator`,
/// `example_reflection.reflection.dart`).
library;

import 'package:tom_core_relay/tom_core_relay.dart';

/// Keeps the relay's annotated classes in this root's import graph.
const List<Type> exampleReflectionAnchors = [
  TomRelayService,
  TomRelayServer,
  TomRelayServerConfiguration,
];

void main() {}
