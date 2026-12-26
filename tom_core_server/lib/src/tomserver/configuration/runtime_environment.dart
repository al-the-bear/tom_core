/// Resolves which runtime environment a deployment selected, from the same
/// sources the configuration merge reads and in the same order.
///
/// The selection has to happen *before* the configuration exists — the
/// environment is what picks the configuration overlay
/// (`config-resources_<env>.yaml`) — so it cannot come out of the merge and has
/// to read the sources itself. That is the whole reason this is a separate
/// lookup rather than a configuration field.
library;

import 'dart:io';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../cmdline/args.dart';
import '../cmdline/env_file.dart';

/// Returns the runtime environment name the deployment selected, or null when
/// no source named one.
///
/// Sources, highest precedence first:
///
/// 1. a command-line argument, `env=dev` — or `--env=dev`, since `TomArgs`
///    strips a key's leading dashes (see `doc/cmdline.md`);
/// 2. the `.env` file in the current directory;
/// 3. the OS environment.
///
/// That is the order [TomBaseServerConfiguration.getDefaultValues] gives the
/// same three sources, so a server's environment and its configuration are
/// never chosen by different rules.
///
/// Null means nobody named one, which is exactly what
/// `TomRuntime.setCurrentEnvironment` takes as "apply the fallback" — so the
/// choice of default stays with the caller that knows it:
///
/// ```dart
/// TomRuntime.setCurrentEnvironment(selectedRuntimeEnvironmentName(args), 'prod');
/// ```
///
/// [variable] is the name looked up in each source; it defaults to `env`, which
/// is what every sample and server in this workspace writes. The value is
/// returned as text even when a source typed it — `TomEnvFile` converts `2` to
/// an int, and an environment is named rather than numbered, so a caller
/// comparing against `TomEnvironment.env` would otherwise silently miss.
String? selectedRuntimeEnvironmentName(
  List<String> args, {
  String variable = 'env',
}) {
  final fromArgs = TomArgs.parseArgsToMap(args)[variable];
  if (fromArgs != null) return fromArgs.toString();

  final fromEnvFile = TomEnvFile.read()[variable];
  if (fromEnvFile != null) return fromEnvFile.toString();

  return Platform.environment[variable];
}

/// Whether the active runtime environment is a development or test one, or
/// development mode is on (`TOM_DEV_MODE=TRUE`, [TomDevMode]).
///
/// Under a runtime environment that is neither a development nor a test one
/// (whatever its name), `TOM_DEV_MODE` is ignored with a warning: only
/// `TomDevMode.enabled = true` set in code relaxes anything there.
///
/// The question the server asks before it relaxes something for convenience:
/// signing with the development keys generated for this machine, serving its
/// development TLS pair, or booting with resource-key grants
/// unenforced without a warning. It is tom_basics'
/// [TomDevMode.permitsDevelopmentFallbacks], so the server and tom_crypto
/// relax under the same rule.
///
/// A boot that never called `TomRuntime.setCurrentEnvironment` and is not in
/// development mode reads as production: a deployment that never said it was
/// a development server has not said so, and the safe reading of silence is
/// the strict one.
bool isDevelopmentOrTestRuntime() => TomDevMode.permitsDevelopmentFallbacks;

/// Why this process may take development fallbacks, in words for the boot log,
/// or `null` when [isDevelopmentOrTestRuntime] is false.
///
/// The reasons follow [TomDevMode.permitsDevelopmentFallbacks]: development
/// mode set in code (`TomDevMode.enabled = true`), a runtime environment
/// flagged as a development or test one (named, since the name is the
/// deployment's choice and the flag decides), or `TOM_DEV_MODE=TRUE` in a
/// process that set no runtime environment.
String? developmentFallbackReason() {
  if (!isDevelopmentOrTestRuntime()) return null;
  if (TomDevMode.enabled == true) {
    return 'TomDevMode.enabled = true is set in code';
  }
  final environment = TomRuntime.currentEnvironmentOrNull;
  if (environment != null) {
    final kind = environment.isDevelopment ? 'development' : 'test';
    return "the runtime environment '${environment.env}' is a $kind one";
  }
  return '${TomDevMode.variable}=TRUE and no runtime environment is set';
}
