/// resourcekit: an application's resource files assembled and checked, and
/// a package's texts handed to translation tools and taken back.
///
/// Run `resourcekit --help` for usage information.
library;

import 'package:tom_build_base/tom_build_base_v2.dart';
import 'package:tom_resource_kit/src/v2/resourcekit_executors.dart';
import 'package:tom_resource_kit/src/v2/resourcekit_tool.dart';

void main(List<String> args) async {
  final normalizedArgs = ToolRunner.normalizeArgs(args);
  await runWithConsoleMarkdown(
    () => ToolRunner(
      tool: resourcekitTool,
      executors: createResourcekitExecutors(),
    ).runToCompletion(normalizedArgs),
  );
}
