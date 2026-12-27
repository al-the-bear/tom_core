/// The executors of resourcekit's commands.
library;

import 'package:tom_build_base/tom_build_base_v2.dart';

import 'executors/tom_resource_translation_executor.dart';
import 'executors/tom_resources_executor.dart';

/// Every command's executor.
Map<String, CommandExecutor> createResourcekitExecutors() => {
  'tom-resources': TomResourcesExecutor(),
  tomResourceExportCommandName: TomResourceExportExecutor(),
  tomResourceImportCommandName: TomResourceImportExecutor(),
};
