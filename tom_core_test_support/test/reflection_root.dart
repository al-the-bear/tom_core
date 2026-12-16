/// The reflection root of this package's suites: the server's data source
/// drivers are found by reflection (`@TomDatasourceDriver`), so a suite that
/// registers a database initializes the seed generated from here
/// (`buildkit :reflectiongenerator`, `reflection_root.reflection.dart`).
library;

import 'package:tom_core_server/tom_core_server.dart';

/// Keeps the server barrel in this root's import graph.
const Type reflectionRootAnchor = TomDataSource;

void main() {}
