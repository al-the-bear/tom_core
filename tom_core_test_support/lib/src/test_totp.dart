/// Second-factor codes at the test clock's time: [TomTestTotp].
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

/// The time-based one-time password a test's authenticator would show now —
/// computed from a fixture secret at the framework clock's time
/// (`TomClock.current`, a [TomTestClock] once installed).
///
/// ```dart
/// final totp = TomTestTotp(TomTestTotp.fixtureSecret);
/// await enrol(secret: totp.secret);
/// await signIn(code: totp.code());
/// clock.advance(const Duration(seconds: 30));
/// await signIn(code: totp.code()); // the next step's code
/// ```
class TomTestTotp {
  /// The helper for [secret] (base32, as authenticators take it), with
  /// [digits] and [period] as the enrolment chose.
  const TomTestTotp(
    this.secret, {
    this.digits = TomTotp.defaultDigits,
    this.period = TomTotp.defaultPeriod,
  });

  /// A fixed base32 secret for fixtures: `JBSWY3DPEHPK3PXP`, the
  /// RFC 4226/6238 examples' "Hello!" key, so a code can be checked by hand.
  static const String fixtureSecret = 'JBSWY3DPEHPK3PXP';

  /// The shared secret, base32.
  final String secret;

  /// The number of digits of a code.
  final int digits;

  /// The time step.
  final Duration period;

  /// The code for the step the framework clock is in, moved by [steps]
  /// (`-1` the previous step's code, `1` the next one's).
  String code({int steps = 0}) => TomTotp.codeFor(
    secret,
    at: tomNow().add(period * steps),
    digits: digits,
    period: period,
  );

  /// The code for the step [at] falls in.
  String codeAt(DateTime at) =>
      TomTotp.codeFor(secret, at: at, digits: digits, period: period);
}
