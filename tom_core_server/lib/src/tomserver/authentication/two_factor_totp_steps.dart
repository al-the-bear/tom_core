/// The used-time-step record that makes a TOTP code single use.
///
/// ## What the window alone allows
///
/// A TOTP code is valid for its 30-second time step, and the verifier accepts
/// the steps either side of now as well, so a phone whose clock is a little
/// off still signs in. Without a record of what was used, one code therefore
/// signs in as often as it is presented for up to a minute and a half: a code
/// read over a shoulder, or taken from a phishing page that relays it, works a
/// second time. RFC 6238 §5.2: the verifier "MUST NOT accept the second attempt
/// of the same OTP after the successful validation has been issued for the
/// first OTP".
///
/// ## What closes it
///
/// The highest time step each account has signed in with. A code is accepted
/// only for a step **above** it, and accepting it records that step — so the
/// same code is refused the second time, and so is any older code in the
/// window, which an attacker who watched the newer one could otherwise still
/// use.
///
/// [TomTotpStepStore] is a seam for the reason `Tom2FAAttemptStore` is: where
/// the record lives is a topology question. [TomMemoryTotpStepStore] is
/// installed by default and is per process; a load-balanced cluster installs a
/// store its nodes share.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// Records the TOTP time step each account last signed in with.
///
/// Resolved through [resolve], so a deployment installs one as a bean
/// (`TomBean.withType<TomTotpStepStore>(...)`). A missing installation is not
/// "no replay protection": the default is [TomMemoryTotpStepStore.shared].
abstract class TomTotpStepStore {
  /// Records [step] as used by [account] and answers whether it was **above**
  /// every step that account used before.
  ///
  /// `true` lets the code sign in; `false` refuses it as already used. One
  /// call rather than a read and a write, so that two requests racing with one
  /// code cannot both be told they are first: a store over shared storage makes
  /// it atomic (a conditional update `... SET step = :step WHERE step < :step`,
  /// one row changed meaning `true`).
  ///
  /// [notAfter] is when the step leaves the verifier's window; a record older
  /// than that refuses nothing the window would still accept, so a store may
  /// drop it then.
  Future<bool> claim(String account, int step, DateTime notAfter);

  /// The installed store, or the process-wide default. Never `null`.
  static TomTotpStepStore resolve() {
    final installed = TomBean.getBeanByType(TomTotpStepStore);
    return installed is TomTotpStepStore
        ? installed
        : TomMemoryTotpStepStore.shared;
  }
}

/// The default store: a map in this process.
///
/// **Per process.** In a cluster each node remembers only the codes that
/// reached it, so a replayed code can still sign in once on each other node
/// within its window; a deployment that runs several nodes installs a store
/// they share.
class TomMemoryTotpStepStore implements TomTotpStepStore {
  /// The process-wide instance [TomTotpStepStore.resolve] falls back to.
  static final TomMemoryTotpStepStore shared = TomMemoryTotpStepStore();

  final Map<String, (int step, DateTime notAfter)> _lastStep = {};

  /// How many accounts are held. Test support.
  int get size => _lastStep.length;

  @override
  Future<bool> claim(String account, int step, DateTime notAfter) async {
    _pruneLapsed();
    final last = _lastStep[account];
    if (last != null && step <= last.$1) return false;
    _lastStep[account] = (step, notAfter.toUtc());
    return true;
  }

  /// Discards every record. Test support only.
  void clear() => _lastStep.clear();

  void _pruneLapsed() {
    final now = DateTime.now().toUtc();
    _lastStep.removeWhere((_, record) => !now.isBefore(record.$2));
  }
}
