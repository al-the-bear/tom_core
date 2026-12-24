/// The zone id the system names, where no system name can be read without
/// `dart:io` (a desktop or a phone): none.
///
/// The package reads no file and no environment (its supply-chain rule), so
/// [tomDeviceTimeZone] finds the device's zone by its offsets there.
library;

/// No name: the device's zone is found by its offsets.
String? tomPlatformTimeZoneId() => null;
