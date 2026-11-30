/// The number, date and time-zone functions of the text language:
/// `number`, `currency`, `percent`, `date`, `time`, `dateTime`, `zone`,
/// `zoneName` and `now`.
///
/// They format with `package:intl`'s locale data for the locale the text is
/// rendered for ([TomTextFunctionContext.locale]), and convert between zones
/// with the kernel's time-zone database ([TomTimezone]). [TomTextFunctions]
/// registers them among its built-ins; this library is not exported.
library;

import 'dart:async';

import 'package:intl/date_symbol_data_local.dart' as intl_dates;
import 'package:intl/intl.dart';
import 'package:timezone/timezone.dart' as tz;

import '../observable/tom_observable_objects.dart';
import '../timezoned/date_timestamp.dart';
import '../timezoned/timezones.dart';
import 'tom_text_functions.dart';

/// The functions this library adds to the registry, by name.
Map<String, TomTextFunction> tomTextFormatFunctions() => {
  'number': _number,
  'currency': _currency,
  'percent': _percent,
  'date': (a, c) => _formatDate('date', a, c),
  'time': (a, c) => _formatDate('time', a, c),
  'dateTime': (a, c) => _formatDate('dateTime', a, c),
  'zone': _zone,
  'zoneName': _zoneName,
  'now': _now,
};

// --- locales -----------------------------------------------------------

/// The locales dates are formatted for.
///
/// A top-level final is initialised on first read, so the date data of
/// every locale is loaded the first time a text formats a date, and never
/// in a process that does not.
final _DateLocales _dateLocales = _DateLocales();

final class _DateLocales {
  _DateLocales() {
    // Loads every locale's date symbols and patterns into memory. The
    // future it answers is already complete when it returns: the data is
    // compiled in, so the synchronous text functions can use it at once.
    unawaited(intl_dates.initializeDateFormatting());
  }

  /// The locale [c] formats dates for, as `intl` knows it: the full locale
  /// (`de_CH`), else its language (`de`), else English.
  String of(TomTextFunctionContext c) => Intl.verifiedLocale(
    c.locale,
    DateFormat.localeExists,
    onFailure: (_) => 'en',
  )!;
}

/// The locale [c] formats numbers for (number symbols need no loading).
String _numberLocale(TomTextFunctionContext c) => Intl.verifiedLocale(
  c.locale,
  NumberFormat.localeExists,
  onFailure: (_) => 'en',
)!;

// --- values ------------------------------------------------------------

Object? _at(List<Object?> args, int index) =>
    index < args.length ? args[index] : null;

/// The value an observable holds, or [value] itself.
Object? _unwrap(Object? value) => value is TomObject ? value.get() : value;

/// [value] as a number: a `num`, a text holding one, or an observable of
/// either.
num _numberOf(String function, Object? value) {
  final unwrapped = _unwrap(value);
  if (unwrapped is num) return unwrapped;
  if (unwrapped is String) {
    final parsed = num.tryParse(unwrapped.trim());
    if (parsed != null) return parsed;
  }
  throw ArgumentError(
    '$function formats a number, not '
    '${unwrapped is String ? 'the text "$unwrapped"' : 'a ${unwrapped.runtimeType}'}',
  );
}

/// [value] as the wall clock it is shown with: a [TomTimezoned] (and a
/// [TomOZonedDate] and the like) in its own zone, a zoned [tz.TZDateTime]
/// in its location, a [TomDateTime] and any other [DateTime] as it is.
DateTime _timeOf(String function, Object? value) {
  final unwrapped = _unwrap(value);
  if (unwrapped is TomTimezoned) return unwrapped.toDateTime();
  if (unwrapped is DateTime) return unwrapped;
  throw ArgumentError(
    '$function formats a DateTime, a TomDateTime or a zoned value '
    '(TomZonedDate, TomZonedTime, TomZonedDateTime), not '
    '${unwrapped is String ? 'the text "$unwrapped"' : 'a ${unwrapped.runtimeType}'}',
  );
}

// --- numbers -----------------------------------------------------------

/// `number[:style]`: the locale's decimal format, `compact` (`1.2K`),
/// `compactLong` (`1.2 thousand`), or a pattern (`'#,##0.00'`).
Object? _number(List<Object?> a, TomTextFunctionContext c) {
  final value = _numberOf('number', _at(a, 0));
  final locale = _numberLocale(c);
  final style = a.length > 1 ? c.text(a[1]) : '';
  final format = switch (style) {
    '' || 'decimal' => NumberFormat.decimalPattern(locale),
    'compact' => NumberFormat.compact(locale: locale),
    'compactLong' => NumberFormat.compactLong(locale: locale),
    _ => NumberFormat(style, locale),
  };
  return format.format(value);
}

/// `currency[:code[:code]]`: an amount in the currency [code] (ISO 4217,
/// default the locale's own currency) with its symbol (`€`), or with the
/// code itself when the second argument is `code` (`EUR`).
Object? _currency(List<Object?> a, TomTextFunctionContext c) {
  final value = _numberOf('currency', _at(a, 0));
  final locale = _numberLocale(c);
  final code = a.length > 1 ? c.text(a[1]).trim().toUpperCase() : '';
  final display = a.length > 2 ? c.text(a[2]) : 'symbol';
  final name = code.isEmpty ? null : code;
  final format = switch (display) {
    'symbol' => NumberFormat.simpleCurrency(locale: locale, name: name),
    'code' => NumberFormat.currency(locale: locale, name: name),
    _ => throw ArgumentError(
      'currency shows the symbol or the code, not "$display"',
    ),
  };
  return _spaceCurrency(format.format(value));
}

/// CLDR's currency spacing, which `intl` leaves out: a currency shown by
/// letters (`EUR`, `CHF`) is kept apart from the digits by a no-break space,
/// so English writes the code, a space and the amount (`EUR 1,234.50`).
String _spaceCurrency(String text) => text
    .replaceFirstMapped(
      RegExp(r'^([A-Za-z]+)(?=[-\d])'),
      (m) => '${m[1]}\u00a0',
    )
    .replaceFirstMapped(RegExp(r'(?<=\d)([A-Za-z]+)$'), (m) => '\u00a0${m[1]}');

/// `percent[:digits]`: a fraction as a percentage (0.25 is 25 %), with at
/// most [digits] fraction digits (default none).
Object? _percent(List<Object?> a, TomTextFunctionContext c) {
  final value = _numberOf('percent', _at(a, 0));
  final format = NumberFormat.percentPattern(_numberLocale(c));
  if (a.length > 1) {
    final digits = int.tryParse(c.text(a[1]).trim());
    if (digits == null || digits < 0) {
      throw ArgumentError('percent takes a number of digits, got "${a[1]}"');
    }
    format.maximumFractionDigits = digits;
  }
  return format.format(value);
}

// --- dates -------------------------------------------------------------

const _dateStyles = {'short', 'medium', 'long', 'full'};

/// `date`, `time` and `dateTime` with a style (`short`, `medium`, `long`,
/// `full`) or a pattern (`'yyyy-MM-dd'`).
///
/// Without a style a date is `medium` and a time `short`; `dateTime` joins
/// the date and the time of one style the locale's way. A time of style
/// `long` adds the zone's abbreviation, `full` its full name.
Object? _formatDate(
  String function,
  List<Object?> a,
  TomTextFunctionContext c,
) {
  final value = _timeOf(function, _at(a, 0));
  final locale = _dateLocales.of(c);
  final style = a.length > 1 ? c.text(a[1]) : '';
  if (style.isNotEmpty && !_dateStyles.contains(style)) {
    return DateFormat(style, locale).format(value);
  }
  final DateFormat format;
  switch (function) {
    case 'date':
      format = _datePart(style.isEmpty ? 'medium' : style, locale);
    case 'time':
      format = _timePart(style.isEmpty ? 'short' : style, locale);
    default:
      final s = style.isEmpty ? 'medium' : style;
      format = _datePart(s, locale);
      if (s == 'short') {
        format.add_jm();
      } else {
        format.add_jms();
      }
  }
  final text = format.format(value);
  if (function == 'date' || (style != 'long' && style != 'full')) {
    return text;
  }
  return '$text ${_zoneText(value, style == 'full' ? 'full' : 'short', c)}';
}

DateFormat _datePart(String style, String locale) => switch (style) {
  'short' => DateFormat.yMd(locale),
  'medium' => DateFormat.yMMMd(locale),
  'long' => DateFormat.yMMMMd(locale),
  _ => DateFormat.yMMMMEEEEd(locale),
};

DateFormat _timePart(String style, String locale) =>
    style == 'short' ? DateFormat.jm(locale) : DateFormat.jms(locale);

// --- zones -------------------------------------------------------------

TomTimezone _zoneNamed(String function, Object? id, TomTextFunctionContext c) {
  final name = c.text(id).trim();
  if (name.isEmpty) {
    throw ArgumentError('$function takes a time zone id (Europe/Berlin)');
  }
  if (name == 'UTC') return TomTimezone.utc;
  return TomTimezone.fromName(name) ??
      (throw ArgumentError('$function: no time zone "$name" is known'));
}

/// `zone:id`: the instant of the value in the zone [id], as the wall clock
/// there; the date and time functions after it show that zone's time.
Object? _zone(List<Object?> a, TomTextFunctionContext c) {
  final value = _timeOf('zone', _at(a, 0));
  if (a.length < 2) {
    throw ArgumentError('zone takes a time zone id (Europe/Berlin)');
  }
  return tz.TZDateTime.from(value, _zoneNamed('zone', a[1], c).location);
}

/// `zoneName[:short|full|narrow]`: the zone the value is shown in.
Object? _zoneName(List<Object?> a, TomTextFunctionContext c) {
  final value = _timeOf('zoneName', _at(a, 0));
  final style = a.length > 1 ? c.text(a[1]) : 'short';
  if (style != 'short' && style != 'full' && style != 'narrow') {
    throw ArgumentError('zoneName is short, full or narrow, not "$style"');
  }
  return _zoneText(value, style, c);
}

/// The zone of [value] in [style]:
/// - `short`: the abbreviation in force at that instant (`CEST`, `JST`);
/// - `full`: the text at `format.zoneName.<id>` when the resources have one
///   (`Mitteleuropäische Zeit`), else the IANA id (`Europe/Berlin`);
/// - `narrow`: the offset from UTC (`UTC+2`, `UTC+5:30`, `UTC`).
String _zoneText(DateTime value, String style, TomTextFunctionContext c) {
  final String id;
  final String abbreviation;
  if (value is tz.TZDateTime) {
    id = value.location.name;
    abbreviation = value.timeZoneName;
  } else if (value.isUtc) {
    id = 'UTC';
    abbreviation = 'UTC';
  } else {
    id = value.timeZoneName;
    abbreviation = value.timeZoneName;
  }
  switch (style) {
    case 'short':
      return abbreviation;
    case 'full':
      return c.textAt('${TomTextFunctions.zoneNameKey}.$id') ?? id;
    default:
      final minutes = value.isUtc ? 0 : value.timeZoneOffset.inMinutes;
      if (minutes == 0) return 'UTC';
      final sign = minutes < 0 ? '-' : '+';
      final hours = minutes.abs() ~/ 60;
      final rest = minutes.abs() % 60;
      return 'UTC$sign$hours${rest == 0 ? '' : ':${'$rest'.padLeft(2, '0')}'}';
  }
}

/// `now[:id]`: the current time ([TomTextFunctions.clock]), in the zone
/// [id] when given, else as the clock answers it.
Object? _now(List<Object?> a, TomTextFunctionContext c) {
  final now = TomTextFunctions.clock();
  if (a.isEmpty || c.text(a[0]).trim().isEmpty) return now;
  return tz.TZDateTime.from(now, _zoneNamed('now', a[0], c).location);
}
