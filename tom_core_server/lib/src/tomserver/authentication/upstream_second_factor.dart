/// A second factor proven upstream, counted only where its source may.
///
/// As relying party — an OpenID Connect sign-in through `TomOAuthFlow`, a
/// SAML single sign-on through `TomSamlFlow` — the identity provider tells how
/// it authenticated the user: the ID token's `amr` claim (RFC 8176), the SAML
/// assertion's authentication context (`AuthnContextClassRef`). Both reach
/// [TomExternalIdentity.authenticationMethods].
///
/// Whether that counts as the user's second factor here is the installation's
/// decision per identity source: an upstream factor is only as good as the
/// identity provider's enforcement of it, and one source may be trusted for
/// it where another is not. [TomUpstreamSecondFactors], a bean the application
/// installs (Tom UAM answers it per identity source), decides. Where it
/// allows the source and the methods prove a second factor
/// ([TomUpstreamAuthentication.provesSecondFactor]), the sign-in completes
/// without a local challenge; otherwise the local second factor is asked, as
/// for any sign-in. Without the bean no source counts.
library;

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'external_provider.dart';
import 'oauth_flow.dart';

/// Which upstream authentication methods prove a second factor.
abstract final class TomUpstreamAuthentication {
  /// The `amr` values (RFC 8176) that prove a second factor: `mfa` itself, and
  /// every method of possession or inherence — a one-time password, a
  /// hardware or software key, a code sent by SMS or telephone, a smart card,
  /// proof of possession of a key, and the biometric methods.
  static Set<String> secondFactorAmr = const {
    'mfa',
    'otp',
    'hwk',
    'swk',
    'sms',
    'tel',
    'sc',
    'pop',
    'fpt',
    'face',
    'iris',
    'retina',
    'vbm',
  };

  /// The SAML authentication context classes that prove a second factor: the
  /// SAML 2.0 classes of a second factor or a token, the REFEDS MFA profile,
  /// and Microsoft Entra ID's multi-factor value.
  static Set<String> secondFactorSamlContexts = const {
    'urn:oasis:names:tc:SAML:2.0:ac:classes:MobileTwoFactorContract',
    'urn:oasis:names:tc:SAML:2.0:ac:classes:MobileTwoFactorUnregistered',
    'urn:oasis:names:tc:SAML:2.0:ac:classes:TimeSyncToken',
    'urn:oasis:names:tc:SAML:2.0:ac:classes:Smartcard',
    'urn:oasis:names:tc:SAML:2.0:ac:classes:SmartcardPKI',
    'https://refeds.org/profile/mfa',
    'http://schemas.microsoft.com/claims/multipleauthn',
  };

  /// The SAML attribute Microsoft Entra ID lists the authentication methods
  /// in, read beside the authentication context.
  static const String samlMethodsAttribute =
      'http://schemas.microsoft.com/claims/authnmethodsreferences';

  /// Whether [methods] — `amr` values or SAML authentication context classes
  /// — prove a second factor.
  static bool provesSecondFactor(Iterable<String> methods) => methods.any(
    (method) =>
        secondFactorAmr.contains(method) ||
        secondFactorSamlContexts.contains(method),
  );
}

/// Whether a second factor proven at an identity source counts as the second
/// factor here — the installation's setting per source, installed as a bean
/// (Tom UAM answers it per identity source). Without one, no source counts.
abstract interface class TomUpstreamSecondFactors {
  /// Whether a second factor [source] proved for [identity] counts here.
  Future<bool> countsFrom(
    TomExternalProvider source,
    TomExternalIdentity identity,
  );

  /// The installed setting, or `null`.
  static TomUpstreamSecondFactors? resolve() {
    final installed = TomBean.getBeanByType(TomUpstreamSecondFactors);
    return installed is TomUpstreamSecondFactors ? installed : null;
  }

  /// Whether [identity], signed in through [source], proved a second factor
  /// upstream that counts here: its methods prove one and the installed
  /// setting allows the source.
  static Future<bool> satisfiedBy(
    TomExternalProvider source,
    TomExternalIdentity identity,
  ) async {
    if (!TomUpstreamAuthentication.provesSecondFactor(
      identity.authenticationMethods,
    )) {
      return false;
    }
    return await resolve()?.countsFrom(source, identity) ?? false;
  }
}

/// A [TomUpstreamSecondFactors] that counts the second factors of the sources
/// whose ids ([TomExternalProvider.id]) are in [sources].
class TomStaticUpstreamSecondFactors implements TomUpstreamSecondFactors {
  /// Counts the second factors of [sources].
  const TomStaticUpstreamSecondFactors(this.sources);

  /// The provider ids whose second factors count.
  final Set<String> sources;

  @override
  Future<bool> countsFrom(
    TomExternalProvider source,
    TomExternalIdentity identity,
  ) async => sources.contains(source.id);
}
