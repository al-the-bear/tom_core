/// The context a resource lookup runs in: named values such as the language,
/// the country, a tenant or a stage, set once for an application or for one
/// server request.
library;

import 'dart:async';

import 'package:meta/meta.dart';

import '../timezoned/timezones.dart';
import 'tom_resource_provider.dart';

/// Named values every text lookup can read: `#{country}` in a text inserts
/// one, the `plural` function reads the [language], and the date and time
/// functions show their values in the [timeZone].
///
/// There are two places to set them:
///
/// - **Once for an application**, with [setApplication] and [setLocale]. A
///   client has one user and one language at a time.
/// - **For one request**, with [run]. A server answers many users at once, so
///   the values ride on the request's zone, as a `TomScope` does: concurrent
///   requests never see each other's context, and everything the body
///   schedules keeps it.
///
/// ```dart
/// TomResourceContext.setLocale('de', 'CH');
/// TomResourceContext.setTimeZone('Europe/Zurich');
/// TomResourceContext.setApplication({'stage': 'prod'});
///
/// // On a server, per request:
/// TomResourceContext.run({
///   'language': 'fr',
///   'timeZone': 'America/Montreal',
///   'dealerId': '4711',
/// }, () {
///   TomResourceContext.current['dealerId']; // 4711
///   TomResourceContext.current['stage'];    // prod, from the application
/// });
/// ```
///
/// A value set for a request wins over the application's value of the same
/// name; a nested [run] wins over the one around it.
class TomResourceContext {
  const TomResourceContext._(this.values);

  /// A context of exactly [values], neither the application's nor a
  /// request's: what a text is rendered against when the caller names its
  /// context itself (`TomTextTemplate.renderRestricted`'s `contextValues`).
  factory TomResourceContext.of(Map<String, Object?> values) =>
      TomResourceContext._(Map.unmodifiable(values));

  /// The name of the language value.
  static const String languageName = 'language';

  /// The name of the country value.
  static const String countryName = 'country';

  /// The name of the time-zone value: the reader's zone, an IANA id
  /// (`Europe/Berlin`) or `UTC`.
  static const String timeZoneName = 'timeZone';

  /// The language when none was set.
  static const String defaultLanguage = 'en';

  static final Object _zoneKey = Object();

  static Map<String, Object?> _application = const {};

  static List<String> _hierarchy = const [];

  /// The context hierarchy: the names whose values select context stems,
  /// in order (`['region', 'city']`). Empty until [setHierarchy].
  static List<String> get hierarchy => _hierarchy;

  /// Sets the context hierarchy, once for the whole process.
  ///
  /// With `region` = `EU` and `city` = `Hamburg`, a resource hierarchy reads
  /// after each of its stems the context stems `<stem>@EU` and
  /// `<stem>@EU@Hamburg` (`TomResourceHierarchy`); a name without a value
  /// ends the chain at that level. Announced like [setApplication].
  static void setHierarchy(List<String> names) {
    _hierarchy = List.unmodifiable(names);
    TomTextResourceProvider.contextChanged();
  }

  /// The values, by name. Unmodifiable.
  final Map<String, Object?> values;

  /// The value named [name], or null when there is none.
  Object? operator [](String name) => values[name];

  /// Whether a value named [name] is set (and not null).
  bool has(String name) => values[name] != null;

  /// The language code (`en`, `de`), [defaultLanguage] when none was set.
  String get language => '${values[languageName] ?? defaultLanguage}';

  /// The country code (`CH`), or null when none was set.
  String? get country {
    final value = values[countryName];
    return value == null ? null : '$value';
  }

  /// The reader's time zone (`Europe/Berlin`), or null when none was set.
  ///
  /// The date and time functions of the text language show every date and
  /// time in it, and in UTC when none is set.
  String? get timeZone {
    final value = values[timeZoneName];
    return value == null || '$value'.trim().isEmpty ? null : '$value';
  }

  /// The values of the [hierarchy]'s names, in order, up to the first name
  /// without a value: the context path that selects the context stems
  /// (`['EU', 'Hamburg']`).
  List<String> get contextPath {
    final path = <String>[];
    for (final name in _hierarchy) {
      final value = values[name];
      if (value == null || '$value'.isEmpty) break;
      path.add('$value');
    }
    return path;
  }

  /// The context of the code that asks: the application's values with those
  /// of every [run] around the caller laid over them.
  static TomResourceContext get current {
    final overlay = Zone.current[_zoneKey];
    if (overlay is Map<String, Object?>) {
      return TomResourceContext._(
        Map.unmodifiable({..._application, ...overlay}),
      );
    }
    return TomResourceContext._(Map.unmodifiable(_application));
  }

  /// Sets the application's values, replacing those set before. The
  /// language, the country and the time zone are kept unless [values] names
  /// them.
  ///
  /// Announces the change like a new text bundle
  /// ([TomTextResourceProvider.contextChanged]), so texts that read the
  /// context are rendered again; an installed provider over a hierarchy
  /// loads the tree of the new context and announces it once more when it
  /// is there.
  static void setApplication(Map<String, Object?> values) {
    _application = {
      for (final name in const [languageName, countryName, timeZoneName])
        if (_application[name] != null) name: _application[name],
      ...values,
    };
    TomTextResourceProvider.contextChanged();
  }

  /// Sets the application's language and country (`setLocale('de', 'CH')`);
  /// a null [country] removes the country. Announces the change like
  /// [setApplication].
  static void setLocale(String language, [String? country]) {
    _application = {
      ..._application,
      languageName: language,
      countryName: country,
    }..removeWhere((name, value) => value == null);
    TomTextResourceProvider.contextChanged();
  }

  /// Sets the reader's time zone of the application (`Europe/Berlin`); null
  /// removes it, so dates are shown in UTC.
  ///
  /// The hook a client calls at start with the device's zone and again when
  /// the user chooses another zone in the settings; a server sets the zone
  /// per request with [run] instead. Throws an [ArgumentError] for an id the
  /// time-zone database does not know. Announces the change like
  /// [setApplication].
  static void setTimeZone(String? id) {
    final name = id?.trim();
    if (name != null && name.isNotEmpty && knownTimeZone(name) == null) {
      throw ArgumentError.value(id, 'id', 'no time zone of this id is known');
    }
    _application = {
      ..._application,
      timeZoneName: (name == null || name.isEmpty) ? null : name,
    }..removeWhere((key, value) => value == null);
    TomTextResourceProvider.contextChanged();
  }

  /// [id] when the time-zone database knows it (`Europe/Berlin`; `UTC` in
  /// any case), else null: for a zone read from a user's record before it is
  /// set as the reader's zone.
  static String? knownTimeZone(String? id) {
    final name = id?.trim();
    if (name == null || name.isEmpty) return null;
    if (name.toUpperCase() == 'UTC') return 'UTC';
    return TomTimezone.fromName(name) == null ? null : name;
  }

  /// Runs [body] with [values] laid over the current context. The values are
  /// carried by the zone, so they reach what [body] schedules and nothing
  /// outside it. A null value hides the value of that name.
  static T run<T>(Map<String, Object?> values, T Function() body) {
    final outer = Zone.current[_zoneKey];
    return runZoned(
      body,
      zoneValues: {
        _zoneKey: <String, Object?>{
          if (outer is Map<String, Object?>) ...outer,
          ...values,
        },
      },
    );
  }

  /// Forgets the application's values.
  @visibleForTesting
  static void reset() {
    _application = const {};
    _hierarchy = const [];
  }

  @override
  String toString() => 'TomResourceContext($values)';
}
