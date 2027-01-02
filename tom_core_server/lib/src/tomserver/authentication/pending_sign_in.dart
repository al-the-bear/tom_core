/// The pending state of a local sign-in, shared across nodes.
///
/// Between the accepted password and the opened session a sign-in is
/// pending: a second-factor challenge is open, or a factor is being enrolled.
/// The interim token the client carries only **names** the pending record
/// ([TomPendingSignIns.idClaim]); the record itself is kept server-side in a
/// [TomPendingSignInStore] — [TomMemoryPendingSignInStore] in one process,
/// `TomSqlPendingSignInStore` in `tom_pending_sign_in`, which every node
/// shares — so a challenge begun on one node is answered on another, and its
/// wrong-code count is counted once, wherever the answers land.
///
/// A record holds:
///
/// - the open challenge: its mechanism, how many attempts it allows and how
///   many were spent, its deadline, and what its mechanism needs to check the
///   answer (`Tom2FAChallengeSpec.verificationData` — for a code sent by SMS
///   or e-mail its salted hash, never the code);
/// - a step-up's challenge in the same form, naming the session it steps up;
/// - the pending enrolment of a factor — the offer and, for a code sent to the
///   factor's delivery target, the hash of the code proving it — bounded by
///   the enrolment window ([TomPendingSignIns.enrolmentWindow]);
/// - what the sign-in policies and callouts decided and still decide: the
///   session kind, a phishing-resistant requirement, whether callouts are
///   asked.
///
/// Every answer spends an attempt before it is checked (a compare-and-swap
/// on the record's version, so two nodes cannot both spend the last one), and
/// an accepted answer takes the record ([TomPendingSignInStore.take]): a
/// challenge, a sent code and an enrolment are each used once.
library;

import 'dart:convert';
import 'dart:math';

import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'sessions.dart';
import 'two_factor_enrolment.dart';

/// Which step a pending sign-in waits for.
enum TomPendingStep {
  /// A second-factor challenge (at a sign-in or a step-up).
  challenge,

  /// The enrolment of a second factor, before the session opens.
  enrolment;

  /// The step named [name], or `null`.
  static TomPendingStep? tryParse(String? name) =>
      name == null ? null : values.asNameMap()[name];
}

/// One pending sign-in: see the library documentation.
///
/// A value: [copyWith] makes the next state, and a store answers the state
/// it stored with its [version] advanced.
class TomPendingSignIn {
  /// A pending sign-in.
  TomPendingSignIn({
    required this.id,
    required this.tenant,
    required this.username,
    required this.step,
    required this.createdAt,
    required this.expiresAt,
    this.version = 0,
    this.attempts = 0,
    this.attemptsAllowed = 0,
    this.challengeType,
    this.verificationData = const {},
    this.offeredTypes = const [],
    this.skippable = false,
    this.skipSpendsGrace = false,
    this.offer,
    this.offerExpiresAt,
    this.stepUpSession,
    this.sessionKind = TomSessionKind.interactive,
    this.phishingResistant = false,
    this.callouts = true,
  });

  /// The record's id, which the interim token names: 32 random bytes,
  /// base64url.
  final String id;

  /// The tenant the sign-in is in, or `null`.
  final String? tenant;

  /// The account.
  final String username;

  /// What it waits for.
  final TomPendingStep step;

  /// When it began.
  final DateTime createdAt;

  /// When it lapses: a challenge's deadline, or the end of the enrolment
  /// window.
  final DateTime expiresAt;

  /// The version a compare-and-swap checks; advanced by every store write.
  final int version;

  /// The attempts spent on the challenge, or on the begun enrolment offer.
  final int attempts;

  /// The attempts the challenge or the offer allows.
  final int attemptsAllowed;

  /// The challenged mechanism.
  final String? challengeType;

  /// What the challenged mechanism needs to check the answer — for a sent
  /// code its salt and hash, never the code.
  final Map<String, Object?> verificationData;

  /// The mechanisms offered for enrolment.
  final List<String> offeredTypes;

  /// Whether the enrolment may be declined.
  final bool skippable;

  /// Whether declining spends a grace login.
  final bool skipSpendsGrace;

  /// The begun enrolment offer, with its server-only material (for a code
  /// sent to the delivery target, the code's hash).
  final Tom2FAEnrolmentOffer? offer;

  /// When the begun offer lapses.
  final DateTime? offerExpiresAt;

  /// For a step-up: the session it steps up.
  final String? stepUpSession;

  /// The kind of session the sign-in opens.
  final TomSessionKind sessionKind;

  /// Whether a sign-in policy requires a phishing-resistant factor.
  final bool phishingResistant;

  /// Whether the sign-in callouts are asked when the session opens.
  final bool callouts;

  /// Whether it lapsed as of [now].
  bool isExpired([DateTime? now]) => !(now ?? tomNow()).isBefore(expiresAt);

  /// The attempts left. Never negative.
  int get attemptsLeft {
    final left = attemptsAllowed - attempts;
    return left < 0 ? 0 : left;
  }

  /// Whether every attempt was spent.
  bool get isExhausted => attemptsLeft <= 0;

  /// A copy with the fields given.
  TomPendingSignIn copyWith({
    int? version,
    int? attempts,
    int? attemptsAllowed,
    Tom2FAEnrolmentOffer? offer,
    DateTime? offerExpiresAt,
  }) => TomPendingSignIn(
    id: id,
    tenant: tenant,
    username: username,
    step: step,
    createdAt: createdAt,
    expiresAt: expiresAt,
    version: version ?? this.version,
    attempts: attempts ?? this.attempts,
    attemptsAllowed: attemptsAllowed ?? this.attemptsAllowed,
    challengeType: challengeType,
    verificationData: verificationData,
    offeredTypes: offeredTypes,
    skippable: skippable,
    skipSpendsGrace: skipSpendsGrace,
    offer: offer ?? this.offer,
    offerExpiresAt: offerExpiresAt ?? this.offerExpiresAt,
    stepUpSession: stepUpSession,
    sessionKind: sessionKind,
    phishingResistant: phishingResistant,
    callouts: callouts,
  );

  /// The details a store keeps as one JSON object: everything but the id,
  /// tenant, user, step, instants, version and attempts.
  Map<String, Object?> toData() => {
    'attemptsAllowed': attemptsAllowed,
    'challengeType': ?challengeType,
    if (verificationData.isNotEmpty) 'verificationData': verificationData,
    if (offeredTypes.isNotEmpty) 'offeredTypes': offeredTypes,
    if (skippable) 'skippable': true,
    if (skipSpendsGrace) 'skipSpendsGrace': true,
    'offer': ?offer?.toClaim(),
    'offerExpiresAt': ?offerExpiresAt?.toUtc().toIso8601String(),
    'stepUpSession': ?stepUpSession,
    if (sessionKind != TomSessionKind.interactive)
      'sessionKind': sessionKind.name,
    if (phishingResistant) 'phishingResistant': true,
    if (!callouts) 'callouts': false,
  };

  /// A record from its stored parts, [data] as [toData] wrote it.
  static TomPendingSignIn fromParts({
    required String id,
    required String? tenant,
    required String username,
    required TomPendingStep step,
    required DateTime createdAt,
    required DateTime expiresAt,
    required int version,
    required int attempts,
    required Map<String, Object?> data,
  }) {
    final offerExpires = data['offerExpiresAt'];
    final verification = data['verificationData'];
    final offered = data['offeredTypes'];
    final kind = data['sessionKind'];
    return TomPendingSignIn(
      id: id,
      tenant: tenant,
      username: username,
      step: step,
      createdAt: createdAt.toUtc(),
      expiresAt: expiresAt.toUtc(),
      version: version,
      attempts: attempts,
      attemptsAllowed: data['attemptsAllowed'] is int
          ? data['attemptsAllowed']! as int
          : 0,
      challengeType: data['challengeType'] as String?,
      verificationData: verification is Map
          ? verification.cast<String, Object?>()
          : const {},
      offeredTypes: offered is List
          ? offered.whereType<String>().toList()
          : const [],
      skippable: data['skippable'] == true,
      skipSpendsGrace: data['skipSpendsGrace'] == true,
      offer: Tom2FAEnrolmentOffer.fromClaim(data['offer']),
      offerExpiresAt: offerExpires is String
          ? DateTime.tryParse(offerExpires)?.toUtc()
          : null,
      stepUpSession: data['stepUpSession'] as String?,
      sessionKind: TomSessionKind.parse(kind is String ? kind : null),
      phishingResistant: data['phishingResistant'] == true,
      callouts: data['callouts'] != false,
    );
  }

  /// Names it without its material.
  @override
  String toString() =>
      'TomPendingSignIn(${step.name} of $username'
      '${tenant == null ? '' : ' in $tenant'}, $attempts/$attemptsAllowed)';
}

/// Where pending sign-ins are kept.
///
/// Every call names the tenant; a record is found only in its own. A store
/// shared by the nodes (`TomSqlPendingSignInStore`) makes a pending sign-in
/// answerable on any of them.
abstract interface class TomPendingSignInStore {
  /// Stores a new record.
  Future<void> insert(TomPendingSignIn record);

  /// The record [id] of [tenant] — also when it has lapsed, so the caller can
  /// say so — or `null`: never stored, taken, or swept a while after it
  /// lapsed.
  Future<TomPendingSignIn?> read(String? tenant, String id);

  /// Replaces the stored record with [record] when the stored one still has
  /// `record.version` (a compare-and-swap): answers the record as stored,
  /// its version advanced, or `null` when it changed in between or is gone.
  Future<TomPendingSignIn?> update(TomPendingSignIn record);

  /// Removes the record [id] of [tenant]: `true` for the one call that
  /// removed it — an accepted answer is used once —, `false` when it was
  /// gone already.
  Future<bool> take(String? tenant, String id);

  /// Removes the records that lapsed before [before].
  Future<int> purgeExpired(DateTime before);

  /// The installed store, or the process-wide memory store.
  static TomPendingSignInStore resolve() {
    final installed = TomBean.getBeanByType(TomPendingSignInStore);
    return installed is TomPendingSignInStore
        ? installed
        : TomMemoryPendingSignInStore.shared;
  }
}

/// The store of one process: a map. Correct for one node; a cluster installs
/// one the nodes share (`TomSqlPendingSignInStore`), or a challenge begun on
/// one node is unknown on the next.
class TomMemoryPendingSignInStore implements TomPendingSignInStore {
  /// A store.
  TomMemoryPendingSignInStore();

  /// The process-wide instance [TomPendingSignInStore.resolve] falls back to.
  static final TomMemoryPendingSignInStore shared =
      TomMemoryPendingSignInStore();

  final Map<(String, String), TomPendingSignIn> _records = {};

  /// How many records are held. Test support.
  int get size => _records.length;

  @override
  Future<void> insert(TomPendingSignIn record) async {
    _sweep();
    _records[(record.tenant ?? '', record.id)] = record;
  }

  @override
  Future<TomPendingSignIn?> read(String? tenant, String id) async =>
      _records[(tenant ?? '', id)];

  @override
  Future<TomPendingSignIn?> update(TomPendingSignIn record) async {
    final key = (record.tenant ?? '', record.id);
    final stored = _records[key];
    if (stored == null || stored.version != record.version) return null;
    return _records[key] = record.copyWith(version: record.version + 1);
  }

  @override
  Future<bool> take(String? tenant, String id) async =>
      _records.remove((tenant ?? '', id)) != null;

  @override
  Future<int> purgeExpired(DateTime before) async => _purge(before);

  /// Drops every record. Test support.
  void clear() => _records.clear();

  int _purge(DateTime before) {
    final held = _records.length;
    _records.removeWhere((_, record) => !record.expiresAt.isAfter(before));
    return held - _records.length;
  }

  void _sweep() => _purge(tomNow().subtract(TomPendingSignIns.sweepAfter));
}

/// The settings and helpers of pending sign-ins.
abstract final class TomPendingSignIns {
  /// The claim of an interim token that names its pending sign-in.
  static const String idClaim = 'pending_sign_in';

  /// How long an enrolment inside a pending sign-in may take, from the
  /// accepted password to the confirmed factor. Default 15 minutes.
  static Duration enrolmentWindow = const Duration(minutes: 15);

  /// How long a lapsed record is kept before a sweep removes it, so an
  /// answer a little late is told it lapsed rather than that it is unknown.
  static const Duration sweepAfter = Duration(minutes: 10);

  static final Random _secure = Random.secure();

  /// A new record id: 32 random bytes, base64url.
  static String newId() => base64Url
      .encode(List<int>.generate(32, (_) => _secure.nextInt(256)))
      .replaceAll('=', '');
}

/// The second factors an imported user's source required of them — the
/// application's answer (Tom UAM's `User.sourceSecondFactors`). A user whose
/// source required any must hold a second factor: without a usable one, the
/// sign-in enrols one before its session opens.
abstract interface class TomSourceSecondFactors {
  /// The mechanisms [principal]'s source required; empty for none.
  Future<List<String>> secondFactorsOf(TomPrincipal principal);

  /// The installed hook, or `null`.
  static TomSourceSecondFactors? resolve() {
    final installed = TomBean.getBeanByType(TomSourceSecondFactors);
    return installed is TomSourceSecondFactors ? installed : null;
  }
}
