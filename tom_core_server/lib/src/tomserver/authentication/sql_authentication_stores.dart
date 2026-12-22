/// One place to install the shared stores a cluster of authentication nodes
/// needs, over one data source.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import 'key_challenge_sign_in.dart';
import 'key_challenge_sql.dart';
import 'passkey_sign_in.dart';
import 'two_factor_totp_steps.dart';
import 'two_factor_totp_steps_sql.dart';

/// Installs the shared stores of authentication over one data source.
///
/// Each of these seams defaults to a map in the process, which holds on one
/// node only: on several, a replayed TOTP code signs in once on each other
/// node within its window, a passkey or device-key answer has to reach the
/// node that issued its challenge, and a nonce seen by one node is new to the
/// others. [install] puts the SQL store of each behind its seam as a bean.
abstract final class TomSqlAuthenticationStores {
  /// Installs [TomSqlTotpStepStore], [TomSqlPasskeyChallengeStore] and
  /// [TomSqlKeyChallengeStore] over [datasource] as the beans of
  /// [TomTotpStepStore], [TomPasskeyChallengeStore] and
  /// [TomKeyChallengeStore]; [createSchema] as each store takes it.
  static void install(TomDataSource datasource, {bool createSchema = true}) {
    TomBean.withType<TomTotpStepStore>(
      TomSqlTotpStepStore(datasource, createSchema: createSchema),
    );
    TomBean.withType<TomPasskeyChallengeStore>(
      TomSqlPasskeyChallengeStore(datasource, createSchema: createSchema),
    );
    TomBean.withType<TomKeyChallengeStore>(
      TomSqlKeyChallengeStore(datasource, createSchema: createSchema),
    );
  }
}
