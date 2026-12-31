/// The platform secret store where there is none a program may use: the web.
library;

import 'package:tom_core_storage/settings.dart';

/// No store: the token is kept in memory only.
TomSecretStore? tomPlatformSecretStore(String service) => null;
