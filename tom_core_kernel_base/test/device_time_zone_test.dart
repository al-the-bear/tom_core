// The reader's time zone a composition root sets before its first widget:
// the device's, so a time a text formats reads as Dart's local time.

import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// Whether [id]'s offsets agree with Dart's local time on every day of the
/// coming year.
bool _agreesWithDevice(String id) {
  final zone = TomTimezone.fromName(id)!;
  final now = DateTime.now();
  return [
    for (var day = 0; day <= 366; day++)
      DateTime(now.year, now.month, now.day + day, 12),
  ].every((t) => zone.getUtcOffsetOn(t.toUtc()) == t.timeZoneOffset.inMinutes);
}

/// A zone whose offset now is not the device's.
String _otherZone() => DateTime.now().timeZoneOffset.inHours == 14
    ? 'Etc/GMT+12'
    : 'Pacific/Kiritimati';

void main() {
  setUpAll(tomSetupTimezones);
  tearDown(() => TomResourceContext.setTimeZone(null));

  group('tomDeviceTimeZone', () {
    test(
      'DTZ-1: the device\'s zone agrees with Dart\'s local time all year',
      () {
        final id = tomDeviceTimeZone();
        expect(TomResourceContext.knownTimeZone(id), isNotNull, reason: id);
        expect(_agreesWithDevice(id), isTrue, reason: id);
      },
    );

    test('DTZ-2: an id that disagrees with the device, an unknown one or '
        'none gives way to a zone that agrees', () {
      final named = _otherZone();
      final fromOther = tomDeviceTimeZone(platformId: () => named);
      expect(fromOther, isNot(named));
      expect(_agreesWithDevice(fromOther), isTrue, reason: fromOther);
      for (final id in const ['Mars/Olympus', null]) {
        final zone = tomDeviceTimeZone(platformId: () => id);
        expect(_agreesWithDevice(zone), isTrue, reason: '$id → $zone');
      }
    });

    test('DTZ-3: an id that agrees is taken as named', () {
      final id = tomDeviceTimeZone();
      expect(tomDeviceTimeZone(platformId: () => id), id);
    });
  });

  group('tomSetReaderTimeZone', () {
    test('DTZ-4: sets the reader\'s zone to the device\'s, or to the id '
        'given', () async {
      await tomSetReaderTimeZone();
      expect(TomResourceContext.current.timeZone, tomDeviceTimeZone());
      await tomSetReaderTimeZone('Asia/Tokyo');
      expect(TomResourceContext.current.timeZone, 'Asia/Tokyo');
    });
  });
}
