/// One place to install the shared stores a cluster of authentication nodes
/// needs, over one data source.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import '../datasources/datasource_initialization.dart';
import 'key_challenge_sign_in.dart';
import 'key_challenge_sql.dart';
import 'passkey_sign_in.dart';
import 'two_factor_attempts.dart';
import 'two_factor_attempts_sql.dart';
import 'two_factor_send_limit.dart';
import 'two_factor_send_limit_sql.dart';
import 'two_factor_totp_steps.dart';
import 'two_factor_totp_steps_sql.dart';

/// Installs the shared stores of authentication over one data source.
///
/// Each of these seams defaults to a map in the process, which holds on one
/// node only: on several, a replayed TOTP code signs in once on each other
/// node within its window, an interim two-factor token is answered once per
/// node, codes are sent at the pace once per node, a passkey or device-key
/// answer has to reach the node that issued its challenge, and a nonce seen
/// by one node is new to the others. [install] puts the SQL store of each
/// behind its seam as a bean.
abstract final class TomSqlAuthenticationStores {
  /// Installs [TomSqlTotpStepStore], [TomSqlTwoFactorAttemptStore],
  /// [TomSqlTwoFactorSendLimiter], [TomSqlPasskeyChallengeStore] and
  /// [TomSqlKeyChallengeStore] over [datasource] as the beans of
  /// [TomTotpStepStore], [Tom2FAAttemptStore], [Tom2FASendLimiter],
  /// [TomPasskeyChallengeStore] and [TomKeyChallengeStore]; [createSchema] as
  /// each store takes it. Throws `TomBeanLocatorException` when one of them is
  /// installed already.
  static void install(TomDataSource datasource, {bool createSchema = true}) {
    TomBean.withType<TomTotpStepStore>(
      TomSqlTotpStepStore(datasource, createSchema: createSchema),
    );
    TomBean.withType<Tom2FAAttemptStore>(
      TomSqlTwoFactorAttemptStore(datasource, createSchema: createSchema),
    );
    TomBean.withType<Tom2FASendLimiter>(
      TomSqlTwoFactorSendLimiter(datasource, createSchema: createSchema),
    );
    TomBean.withType<TomPasskeyChallengeStore>(
      TomSqlPasskeyChallengeStore(datasource, createSchema: createSchema),
    );
    TomBean.withType<TomKeyChallengeStore>(
      TomSqlKeyChallengeStore(datasource, createSchema: createSchema),
    );
  }
}
