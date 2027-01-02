/// Writes the bundled test databases of `ip_location_test.dart`:
///
/// - `tom-test-city.mmdb` — the addresses the suite looks up;
/// - `tom-test-city-replaced.mmdb` — the same networks, `81.2.69.0/24` moved
///   to Paris: the file a replacement test swaps in.
///
/// Run from the package root after changing a record:
///
/// ```sh
/// dart run test/fixtures/geo/build_test_mmdb.dart
/// ```
library;

import 'dart:io';

import '../mmdb_writer.dart';

List<MmdbNetwork> _networks({required bool replaced}) => [
  MmdbNetwork(
    '81.2.69.0/24',
    replaced
        ? cityRecord(
            country: 'FR',
            countryName: 'France',
            continent: 'EU',
            subdivision: 'Île-de-France',
            city: 'Paris',
            latitude: 48.8566,
            longitude: 2.3522,
            accuracyRadius: 20,
            timeZone: 'Europe/Paris',
          )
        : cityRecord(
            country: 'GB',
            countryName: 'United Kingdom',
            continent: 'EU',
            subdivision: 'England',
            city: 'London',
            latitude: 51.5142,
            longitude: -0.0931,
            accuracyRadius: 10,
            timeZone: 'Europe/London',
          ),
  ),
  MmdbNetwork(
    '89.160.20.0/24',
    cityRecord(
      country: 'SE',
      countryName: 'Sweden',
      continent: 'EU',
      subdivision: 'Östergötland',
      city: 'Linköping',
      latitude: 58.4167,
      longitude: 15.6167,
      accuracyRadius: 50,
      timeZone: 'Europe/Stockholm',
    ),
  ),
  MmdbNetwork(
    '2001:db8:1::/48',
    cityRecord(
      country: 'DE',
      countryName: 'Germany',
      continent: 'EU',
      subdivision: 'Berlin',
      city: 'Berlin',
      latitude: 52.52,
      longitude: 13.405,
      accuracyRadius: 100,
      timeZone: 'Europe/Berlin',
    ),
  ),
  MmdbNetwork(
    '203.0.113.0/24',
    cityRecord(country: 'AU', countryName: 'Australia', continent: 'OC'),
  ),
];

void main() {
  File(
    'test/fixtures/geo/tom-test-city.mmdb',
  ).writeAsBytesSync(writeMmdb(_networks(replaced: false)));
  File(
    'test/fixtures/geo/tom-test-city-replaced.mmdb',
  ).writeAsBytesSync(writeMmdb(_networks(replaced: true)));
}
