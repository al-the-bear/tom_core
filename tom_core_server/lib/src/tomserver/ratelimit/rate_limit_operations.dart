/// Rate limits by named operation and by operation class: what a call is,
/// which class it counts in, in which state it runs, and the keys it is
/// counted by.
///
/// A path rule ([TomRateLimitRule.pathPrefixes]) is counted by the middleware
/// before a request is routed; it knows a path and nothing else. A rule that
/// names [TomRateLimitRule.operations] or [TomRateLimitRule.classes] is
/// counted once the operation is known — by the endpoint pipeline after the
/// operation's arguments are bound, and by application code through
/// [TomRateLimits.enforce] for what an operation does inside (a code sent to
/// a delivery address, a confirmation e-mail to a recipient).
///
/// ## The operation registry
///
/// [TomRateLimitOperations] names each operation's class — `signIn` in
/// `authentication`, `listUsers` in `administration` — and, where the class
/// depends on the state the call runs in, the class per state:
/// `enrolSecondFactor` counts in `authentication` in a pending sign-in and in
/// `administration` in a session. [TomRateLimitOperation.keysOf] reads the
/// keys a rule may count an unauthenticated call by from the bound arguments:
/// the account a sign-in names, the address a code goes to.
///
/// ## The class registry
///
/// [TomRateLimitClass] is one class with its scope, limit and window; a class
/// without a limit counts nothing (`test-support`, `local`). Each counted
/// class becomes a rule named after it, selecting its class.
library;

import 'package:shelf/shelf.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';

import 'rate_limit.dart';

/// The state a call runs in, which a rule may select by and an operation's
/// class may depend on.
enum TomRateLimitCallState {
  /// No principal: a call before anyone signed in.
  anonymous,

  /// A sign-in that still owes a step — its token carries
  /// `requires2FA` — before any session opens.
  pendingSignIn,

  /// A signed-in principal or a service account.
  session;

  /// The state named [raw] (`anonymous`, `pendingSignIn` /
  /// `pending-sign-in`, `session`).
  static TomRateLimitCallState parse(String raw) {
    final normalized = raw.replaceAll(RegExp(r'[_\-\s]'), '').toLowerCase();
    for (final value in values) {
      if (value.name.toLowerCase() == normalized) return value;
    }
    throw TomRateLimitException(
      'rate_limit.config.unknown_state',
      "Unknown call state '$raw'; expected one of "
          "${values.map((v) => v.name).join(', ')}.",
      parameters: {'state': raw},
    );
  }

  /// The state of the call running now: [pendingSignIn] while the zone's
  /// token owes a second factor, [session] for an authenticated principal or
  /// an API key, [anonymous] otherwise.
  static TomRateLimitCallState current() {
    final token = getFromCurrentZone<TomClientJwtToken>();
    if (token != null &&
        Tom2FAClaims.isTrue(token.payload?[Tom2FAClaims.requires2FA])) {
      return pendingSignIn;
    }
    final principal = getFromCurrentZone<TomPrincipal>();
    if (principal != null &&
        principal.requires2FA &&
        !principal.authenticated) {
      return pendingSignIn;
    }
    if (principal != null && principal.authenticated) return session;
    return anonymous;
  }
}

/// One call being counted: the operation, the class it counts in, the state
/// it runs in and the keys it is counted by.
class TomRateLimitCall {
  /// A call of [operation] (or none, for a counter of its own name in
  /// [counter]) in [rateLimitClass], in [state], with [keys] — the values of
  /// [TomRateLimitScope.account], [TomRateLimitScope.target] and any scope
  /// the caller knows better than the zone.
  const TomRateLimitCall({
    this.operation,
    this.rateLimitClass,
    required this.state,
    this.keys = const {},
    this.request,
  });

  /// The named operation, or `null`.
  final String? operation;

  /// The class the call counts in, or `null`.
  final String? rateLimitClass;

  /// The state the call runs in.
  final TomRateLimitCallState state;

  /// Keys the caller supplies; they win over what the zone holds.
  final Map<TomRateLimitScope, String> keys;

  /// The HTTP request, when the call came as one (for the client address).
  final Request? request;
}

/// One operation of the registry: its class, per state where it differs, and
/// how its keys are read.
class TomRateLimitOperation {
  /// [name] in [rateLimitClass]; [classByState] overrides the class in a
  /// state; [keysOf] reads the account or target a rule counts by from the
  /// bound [arguments].
  const TomRateLimitOperation(
    this.name, {
    this.rateLimitClass,
    this.classByState = const {},
    this.keysOf,
  });

  /// The operation's name — its contract id, or its handler method's name.
  final String name;

  /// The class the operation counts in, unless [classByState] names another
  /// for the call's state.
  final String? rateLimitClass;

  /// The class per call state, where it differs from [rateLimitClass].
  final Map<TomRateLimitCallState, String> classByState;

  /// The keys of a call from its bound arguments, or `null`.
  final Map<TomRateLimitScope, String> Function(List<Object?> arguments)?
  keysOf;

  /// The class a call in [state] counts in.
  String? classIn(TomRateLimitCallState state) =>
      classByState[state] ?? rateLimitClass;
}

/// The operation registry: which class each named operation counts in.
class TomRateLimitOperations {
  /// A registry of [operations].
  TomRateLimitOperations([
    Iterable<TomRateLimitOperation> operations = const [],
  ]) : _operations = {for (final o in operations) o.name: o};

  final Map<String, TomRateLimitOperation> _operations;

  /// The registered operations.
  Iterable<TomRateLimitOperation> get all => _operations.values;

  /// The operation named [name], or `null`.
  TomRateLimitOperation? operator [](String name) => _operations[name];

  /// Adds or replaces [operation].
  void register(TomRateLimitOperation operation) =>
      _operations[operation.name] = operation;

  /// Reads the registry from the `rateLimits.operations:` map: operation →
  /// class, or operation → `{class:, <state>: class}`.
  ///
  /// ```yaml
  /// operations:
  ///   signIn: authentication
  ///   enrolSecondFactor: {class: administration, pendingSignIn: authentication}
  /// ```
  static TomRateLimitOperations fromSettings(Object? raw) {
    if (raw == null) return TomRateLimitOperations();
    if (raw is! Map) {
      throw TomRateLimitException(
        'rate_limit.config.invalid_operations',
        "'${TomRateLimits.configurationKey}.operations' must map an operation "
            'to its class.',
      );
    }
    final operations = <TomRateLimitOperation>[];
    raw.forEach((name, value) {
      if (value is Map) {
        operations.add(
          TomRateLimitOperation(
            '$name',
            rateLimitClass: value['class'] == null ? null : '${value['class']}',
            classByState: {
              for (final entry in value.entries)
                if (entry.key != 'class')
                  TomRateLimitCallState.parse('${entry.key}'): '${entry.value}',
            },
          ),
        );
      } else {
        operations.add(
          TomRateLimitOperation('$name', rateLimitClass: '$value'),
        );
      }
    });
    return TomRateLimitOperations(operations);
  }
}

/// One class of the class registry: its scope, and the limit and window a
/// holder of the scope may call the class's operations within; a class
/// without a limit counts nothing.
class TomRateLimitClass {
  /// The class [name], counted per [scope] (and [alsoPer]) at [limit] per
  /// [window] when [limit] is given.
  const TomRateLimitClass(
    this.name, {
    this.scope,
    this.alsoPer = const [],
    this.limit,
    this.window,
    this.failOpen = false,
    this.blocks = false,
  });

  /// The class's name.
  final String name;

  /// What the class counts by, with [alsoPer].
  final TomRateLimitScope? scope;

  /// Further scopes the class's key combines with [scope].
  final List<TomRateLimitScope> alsoPer;

  /// The calls allowed per [window]; `null` for a class that counts nothing.
  final int? limit;

  /// The window [limit] is measured over.
  final Duration? window;

  /// Whether a call is admitted when the count cannot be taken.
  final bool failOpen;

  /// Whether a refusal also blocks the address.
  final bool blocks;

  /// Whether the class counts its calls.
  bool get counted => limit != null;

  /// The rule counting the class, or `null` when it counts nothing.
  TomRateLimitRule? toRule() {
    final scope = this.scope;
    final limit = this.limit;
    final window = this.window;
    if (limit == null) return null;
    if (scope == null || window == null) {
      throw TomRateLimitException(
        'rate_limit.config.invalid_class',
        "Rate-limit class '$name' has a limit but no scope or window.",
        parameters: {'class': name},
      );
    }
    return TomRateLimitRule(
      name: name,
      scope: scope,
      alsoPer: alsoPer,
      limit: limit,
      window: window,
      classes: [name],
      anonymousOnly: false,
      failOpen: failOpen,
      blocks: blocks,
    );
  }

  /// Reads the class registry from the `rateLimits.classes:` map.
  ///
  /// ```yaml
  /// classes:
  ///   authentication: {per: [account, address], limit: 10, windowSeconds: 60}
  ///   administration: {per: [principal, tenant], limit: 120, windowSeconds: 60,
  ///                    failOpen: true}
  ///   test-support: {}          # counts nothing
  /// ```
  static List<TomRateLimitClass> fromSettings(Object? raw) {
    if (raw == null) return const [];
    if (raw is! Map) {
      throw TomRateLimitException(
        'rate_limit.config.invalid_class',
        "'${TomRateLimits.configurationKey}.classes' must map a class to its "
            'settings.',
      );
    }
    final classes = <TomRateLimitClass>[];
    raw.forEach((name, value) {
      final settings = value is Map ? value : const {};
      final scopes = TomRateLimitRule.scopesOf(settings['per'], '$name');
      int? number(String key) {
        final v = settings[key];
        if (v == null) return null;
        final parsed = v is int ? v : int.tryParse('$v');
        if (parsed == null) {
          throw TomRateLimitException(
            'rate_limit.config.invalid_class',
            "Rate-limit class '$name' needs a whole-number '$key'.",
            parameters: {'class': '$name', 'field': key},
          );
        }
        return parsed;
      }

      final seconds = number('windowSeconds');
      classes.add(
        TomRateLimitClass(
          '$name',
          scope: scopes.isEmpty ? null : scopes.first,
          alsoPer: scopes.skip(1).toList(),
          limit: number('limit'),
          window: seconds == null ? null : Duration(seconds: seconds),
          failOpen: settings['failOpen'] == true,
          blocks: settings['blocks'] == true,
        ),
      );
    });
    return classes;
  }
}

/// A call a rate limit refused: the rule and its decision.
class TomRateLimitRefusal {
  /// [rule] refused the call with [decision]; [unavailable] when the count
  /// could not be taken and the rule fails closed.
  const TomRateLimitRefusal(
    this.rule,
    this.decision, {
    this.unavailable = false,
  });

  /// The rule that refused.
  final TomRateLimitRule rule;

  /// Its decision.
  final TomRateLimitDecision decision;

  /// Whether the store could not count and the rule fails closed.
  final bool unavailable;
}

/// Raised by [TomRateLimits.enforce] for a call a rule refuses: key
/// `rate_limit.exceeded`, [retryAfter] the wait.
class TomRateLimitedException extends TomRateLimitException {
  /// The refusal of [refusal].
  TomRateLimitedException(this.refusal)
    : super(
        'rate_limit.exceeded',
        'Too many requests; try again in '
            '${refusal.decision.retryAfterSeconds} seconds.',
        parameters: {
          'rule': refusal.rule.name,
          'retryAfter': refusal.decision.retryAfterSeconds,
        },
        clientThrow: true,
      );

  /// What refused the call.
  final TomRateLimitRefusal refusal;

  /// How long to wait, in whole seconds (at least one).
  int get retryAfter => refusal.decision.retryAfterSeconds;
}

/// How a refusal of a named operation is answered: the operation contract's
/// error arm (an application's envelope, in a 2xx response) instead of the
/// default `429`. A protocol binding never uses it: a standard protocol
/// answers its standard's status.
typedef TomRateLimitOperationRefusal =
    Response Function(TomRateLimitRefusal refusal, Request request);
