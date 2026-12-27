/// The tool definition of resourcekit: its commands, their options and
/// help. The commands were buildkit's (`buildkit :tom-resources`, which
/// still runs them as a chained tool: `nested_tools:` of
/// buildkit_master.yaml).
library;

import 'package:tom_build_base/tom_build_base_v2.dart';

import '../version.versioner.dart';

/// Options for the tom-resources command.
const tomResourcesOptions = <OptionDefinition>[
  OptionDefinition.flag(
    name: 'check',
    description:
        'Write nothing; exit 1 when a committed file differs from a fresh '
        'assembly',
  ),
];

/// Options for the tom-resource-export command.
const tomResourceExportOptions = <OptionDefinition>[
  OptionDefinition.option(
    name: 'dir',
    description:
        'Folder the XLIFF files are written into, relative to the folder '
        'resourcekit is started in (default: tom-resource-translation: dir, else '
        'build/translations in each package); also the first argument',
    valueName: 'dir',
  ),
  OptionDefinition.option(
    name: 'languages',
    description:
        'Target languages, comma-separated (default: '
        'tom-resource-translation: languages, else tom-resources: languages, '
        'else the language files the package has)',
    valueName: 'de,fr',
  ),
  OptionDefinition.option(
    name: 'reference',
    description:
        'The reference language (default: tom-resource-translation: '
        'reference, else the first of tom-resources: languages, else en)',
    valueName: 'en',
  ),
];

/// Options for the tom-resource-import command.
const tomResourceImportOptions = <OptionDefinition>[
  OptionDefinition.option(
    name: 'dir',
    description:
        'Folder the XLIFF files are read from when no file is named, '
        'relative to the folder resourcekit is started in (default: '
        'tom-resource-translation: dir, else build/translations in each '
        'package)',
    valueName: 'dir',
  ),
];

const tomResourcesCommand = CommandDefinition(
  name: 'tom-resources',
  description:
      'Assemble an application\'s resource files from the packages its '
      'buildkit.yaml tom-resources: section mounts, each under its scope: '
      'the texts (one file per language, from lib/resources/<package>_'
      '<language>.json) and the authorization file (from lib/resources/'
      '<package>_auth.json and the application\'s auth_policy.yaml, '
      'checked); buildkit :build runs it first',
  options: tomResourcesOptions,
  worksWithNatures: {DartProjectFolder},
  supportsProjectTraversal: true,
  supportsGitTraversal: false,
  requiresTraversal: true,
  canRunStandalone: true,
  examples: [
    'resourcekit :tom-resources',
    'resourcekit :tom-resources --check',
    'resourcekit -p tom_forge_app :tom-resources',
  ],
);

const tomResourceExportCommand = CommandDefinition(
  name: 'tom-resource-export',
  description:
      'Hand a package\'s texts to translation tools: one XLIFF 2.0 file per '
      'target language (<package>_<language>.xlf) from lib/resources/'
      '<package>_<reference>.json, every marker an inline code, every plural '
      'form the language needs a unit; existing translations are the targets',
  options: tomResourceExportOptions,
  worksWithNatures: {DartProjectFolder},
  supportsProjectTraversal: true,
  supportsGitTraversal: false,
  requiresTraversal: true,
  canRunStandalone: true,
  examples: [
    'resourcekit :tom-resource-export',
    'resourcekit -p rename_demo :tom-resource-export translations/out',
    'resourcekit :tom-resource-export --languages de,fr',
  ],
);

const tomResourceImportCommand = CommandDefinition(
  name: 'tom-resource-import',
  description:
      'Take translated XLIFF 2.0 files back into the package\'s language '
      'files (lib/resources/<package>_<language>.json): codes become markers '
      'again; a unit with a code missing, added or moved out of its block, '
      'or a count lacking a plural form, refuses the file; the resource '
      'check runs on the result',
  options: tomResourceImportOptions,
  worksWithNatures: {DartProjectFolder},
  supportsProjectTraversal: true,
  supportsGitTraversal: false,
  requiresTraversal: true,
  canRunStandalone: true,
  examples: [
    'resourcekit :tom-resource-import',
    'resourcekit -p rename_demo :tom-resource-import translations/in/rename_demo_de.xlf',
    'resourcekit :tom-resource-import translations/in --dry-run',
  ],
);

/// resourcekit.
final resourcekitTool = ToolDefinition(
  name: 'resourcekit',
  description:
      "Tom Core resource files: an application's texts and authorization "
      "file assembled from its packages and checked; a package's texts to "
      'and from translation tools (XLIFF 2.0)',
  version: ResourceKitVersionInfo.version,
  versionString: 'Tom ResourceKit ${ResourceKitVersionInfo.versionLong}',
  mode: ToolMode.multiCommand,
  helpTopics: defaultHelpTopics,
  features: const NavigationFeatures(
    projectTraversal: true,
    gitTraversal: false,
    recursiveScan: true,
    interactiveMode: false,
    dryRun: true,
    jsonOutput: false,
    verbose: true,
  ),
  globalOptions: const [],
  commands: const [
    tomResourcesCommand,
    tomResourceExportCommand,
    tomResourceImportCommand,
  ],
  helpFooter: '''
Configuration (the project's buildkit.yaml):
  tom-resources: — languages, mounts, outputs, overrides, functions
  tom-resource-translation: — languages, reference, dir

Through buildkit: buildkit :tom-resources, :tom-resource-export and
:tom-resource-import run resourcekit (nested_tools: of buildkit_master.yaml),
and buildkit :build runs :tom-resources first.

Guide: doc/resourcekit_user_guide.md of tom_resource_kit.
''',
);
