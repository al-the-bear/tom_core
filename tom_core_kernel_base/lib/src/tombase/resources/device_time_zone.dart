/// The reader's time zone a composition root sets before its first widget:
/// the device's.
///
/// A text shows a date or a time in the reader's zone
/// ([TomResourceContext.setTimeZone]), else in UTC. The device's zone is the
/// one whose wall clock Dart's local time reads, so a time a text formats
/// and a time read as `DateTime.toLocal()` agree.
library;

import 'package:tom_basics/tom_basics.dart' show tomNow;

import '../timezoned/timezones.dart';
import 'platform_time_zone_io.dart'
    if (dart.library.js_interop) 'platform_time_zone_web.dart'
    as platform;
import 'tom_resource_context.dart';

/// The IANA id of the device's zone.
///
/// [platformId] (default: the id the system names: the browser's, `TZ`,
/// `/etc/localtime`) is taken when the time-zone database knows it and its
/// offsets agree with Dart's local time at [now] (default the framework's
/// clock) and half a year later, so daylight saving counts too. Otherwise
/// (Windows names its zones otherwise, a stale `TZ`) the first zone the
/// database holds with the same two offsets; `UTC` when none matches. The
/// database must be set up ([tomSetupTimezones]).
String tomDeviceTimeZone({
  String? Function() platformId = platform.tomPlatformTimeZoneId,
  DateTime? now,
}) {
  final instants = _sampleInstants(now ?? tomNow());
  final named = TomResourceContext.knownTimeZone(platformId());
  if (named != null) {
    final zone = TomTimezone.fromName(named);
    if (zone != null && _agrees(zone, instants)) return named;
  }
  final first = instants.first;
  for (final zone in TomTimezone.allWithOffsetOn(
    first.timeZoneOffset.inMinutes,
    first.toUtc(),
  )) {
    if (_agrees(zone, instants)) return zone.timezone;
  }
  return 'UTC';
}

/// Sets the reader's zone to [id], by default the device's
/// ([tomDeviceTimeZone]): what a composition root awaits beside its text
/// install, before its first widget.
///
/// The time-zone database is set up first ([tomSetupTimezones]): embedded
/// on a desktop or a phone, fetched in a browser, where no zone can be read
/// before it has arrived.
Future<void> tomSetReaderTimeZone([String? id]) async {
  await tomSetupTimezones();
  TomResourceContext.setTimeZone(id ?? tomDeviceTimeZone());
}

/// [now] and half a year later, as local times.
List<DateTime> _sampleInstants(DateTime now) {
  final local = now.toLocal();
  return [local, DateTime(local.year, local.month + 6, local.day, 12)];
}

/// Whether [zone] has Dart's local offset at each of [instants].
bool _agrees(TomTimezone zone, List<DateTime> instants) => instants.every(
  (instant) =>
      zone.getUtcOffsetOn(instant.toUtc()) == instant.timeZoneOffset.inMinutes,
);
