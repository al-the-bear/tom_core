/// The platform secret store of a desktop: the macOS keychain, the Windows
/// Credential Manager, the Linux Secret Service.
library;

import 'dart:io';

import 'package:tom_core_storage/io.dart';
import 'package:tom_core_storage/settings.dart';

/// The keychain of this desktop for [service]; `null` on iOS and Android,
/// where an application passes a store of its own.
TomSecretStore? tomPlatformSecretStore(String service) =>
    Platform.isMacOS || Platform.isWindows || Platform.isLinux
    ? TomDesktopSecretStore(service: service)
    : null;
