import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_core_kernel/tom_core_kernel_io.dart';

import 'package:yaml/yaml.dart';

import 'tom_config.dart';

/// Utility class for loading and processing YAML configuration files.
///
/// [loadYamlFile] reads one file; [loadHierarchy] reads a configuration of
/// several files (a base and its overlays) as a resource hierarchy. Both
/// substitute environment variables written `${VAR_NAME}` or
/// `${VAR_NAME:default}`. [loadTextBundle] reads a file of texts and
/// substitutes nothing: a text's `${…}` are the text language's.
///
/// Substitution runs *after* the YAML parser has assigned types and writes its
/// expansion back into the tree as text, so a substituted value is always a
/// `String`: `port: 3306` yields the `int` `3306`, `port: ${DB_PORT:3306}` the
/// `String` `'3306'` — even when `DB_PORT` is unset and the default supplies
/// the same digits. The map keeps the text; a typed `TomConfig` reads it as its
/// type, so `TomIntConfig` resolves both forms to `3306`.
class TomYaml {
  /// Loads a YAML file and returns it as a Map, substituting environment
  /// variables.
  ///
  /// Values are expanded from [environment] — [Platform.environment] when it is
  /// omitted — and support placeholders like `${VAR_NAME}` or
  /// `${VAR_NAME:default}`.
  ///
  /// Pass [environment] when the process environment is not the whole story.
  /// The case this exists for is a `.env` file: `TomEnvFile.resolveEnvironment`
  /// returns the OS environment with `./.env` layered on top, in the same order
  /// `TomBaseServerConfiguration.getDefaultValues` uses, so a boot that resolves
  /// it once and passes it here expands its YAML from the same variables its
  /// configuration keys came from. Left to the default, a `.env` reaches the
  /// configuration and *not* the placeholders — the datasource keeps the
  /// `${VAR:default}` defaults while everything else follows the file.
  ///
  /// ## Example YAML with placeholders
  /// ```yaml
  /// database:
  ///   host: ${DB_HOST:localhost}
  ///   port: ${DB_PORT:3306}
  ///   user: ${DB_USER}
  /// ```
  ///
  /// Throws a [PathNotFoundException] if [filename] does not exist. Note the
  /// contrast with the sibling loader in the same configuration pipeline:
  /// `TomEnvFile.read` returns an empty map for an absent file, where this one
  /// throws. Overlays that may legitimately be absent are the later stems of
  /// [loadHierarchy].
  static Map<String, Object?> loadYamlFile(
    String filename, {
    Map<String, String>? environment,
  }) {
    var yamlText = File(filename).readAsStringSync();
    var yamlData = loadYaml(yamlText);
    var cleanMap = makeCleanJsonMap(yamlData);
    substituteEnvVars(cleanMap, environment ?? Platform.environment);
    return cleanMap;
  }

  /// Loads a YAML file of texts, a bundle of `TomLocalizedTextResources`, as
  /// written: **no environment substitution**.
  ///
  /// A text is written in the kernel's text language, whose parameters share
  /// the placeholders' syntax: [loadYamlFile] would answer `${user}` with the
  /// process's `USER` and read `${due|date:'yyyy-MM-dd'}` as a placeholder
  /// with a default, writing `'yyyy-MM-dd'` into the text. A value that
  /// depends on the deployment reaches a text as a context value (`#{name}`)
  /// or through the `config` function instead. Throws
  /// `PathNotFoundException` when [filename] is absent, as [loadYamlFile]
  /// does.
  static Map<String, Object?> loadTextBundle(String filename) =>
      makeCleanJsonMap(loadYaml(File(filename).readAsStringSync()) as Map);

  /// Loads the configuration of [stems] as a resource hierarchy, without a
  /// locale chain: each stem is one file (`config.yaml` for `config`), and
  /// each overlay is a later stem that wins
  /// (`['assets/config', 'assets/config_dev', 'assets/config_local']`).
  ///
  /// The files are read from [source] (default: files under the working
  /// directory) and resolved as every resource tree is: maps merge key by
  /// key, a value or a list replaces, `@remove` deletes, `@ref:`, `@file:`,
  /// `@tree:` and the `...` spread are resolved, and the context stems of
  /// [context] (default: the current one) follow
  /// (`TomResourceContext.setHierarchy`). Then `${VAR}` and
  /// `${VAR:default}` are substituted from [environment]
  /// ([Platform.environment] when omitted; see [loadYamlFile]), and
  /// [commandLine] is laid over the result last, so a command-line argument
  /// wins over every file.
  ///
  /// Only the first stem is required: an overlay stem without a file is
  /// skipped (`config_prod` when production ships none), while a missing
  /// base throws a [TomConfigurationException]
  /// (`configuration.yaml.base_missing`) naming the stem and the
  /// source. A file that does not parse, or a directive that cannot be
  /// resolved, throws as well (`TomResourceStructureException`), and
  /// nothing is merged.
  static Future<Map<String, Object?>> loadHierarchy(
    List<String> stems, {
    TomResourceSource? source,
    Map<String, String>? environment,
    Map<String, Object?>? commandLine,
    TomResourceContext? context,
  }) async {
    final files = source ?? TomFileResourceSource();
    final tree = await TomResourceHierarchy(
      stems,
      source: files,
      localized: false,
    ).load(context: context);
    if (stems.isNotEmpty && await files.loadTree(stems.first, null) == null) {
      throw TomConfigurationException(
        'configuration.yaml.base_missing',
        'The configuration base "${stems.first}" (.yaml, .yml or .json) is '
            'not in ${files.name}. Run from the directory it is read '
            'relative to.',
        parameters: {'stem': stems.first, 'source': files.name},
      );
    }
    final result = Map<String, Object?>.from(deepCopyJsonTree(tree.values));
    substituteEnvVars(result, environment ?? Platform.environment);
    if (commandLine != null) mergeMapsOneSided(result, commandLine);
    return result;
  }
}
