// The number, date and time-zone functions of the text language, per locale.
//
// Spaces in the expectations are what CLDR writes: ` ` a no-break
// space, ` ` a narrow no-break space.
import 'package:test/test.dart';
import 'package:tom_core_kernel_base/tom_core_kernel_base.dart';

/// 2026-03-09 14:05:07 UTC, a Monday, before Europe's change to summer time.
final _at = DateTime.utc(2026, 3, 9, 14, 5, 7);

String _render(
  String text, {
  String language = 'en',
  String? country,
  Map<String, Object?>? params,
  TomTextLookup? lookup,
}) => TomTextTemplate.renderText(
  text,
  key: 'test.text',
  params: {
    'n': 1234567.891,
    'amount': 1234.5,
    'share': 0.256,
    'at': _at,
    ...?params,
  },
  language: language,
  country: country,
  lookup: lookup ?? (_) => null,
);

/// [text] rendered in en, de, fr and ja.
Map<String, String> _inLocales(String text, {Map<String, Object?>? params}) => {
  for (final language in const ['en', 'de', 'fr', 'ja'])
    language: _render(text, language: language, params: params),
};

void main() {
  tearDown(() {
    TomTextFunctions.reset();
    TomResourceContext.reset();
  });

  group('number', () {
    test(r'FMT-NUM-01: ${n|number} is the locale decimal format', () {
      expect(_inLocales(r'${n|number}'), {
        'en': '1,234,567.891',
        'de': '1.234.567,891',
        'fr': '1 234 567,891',
        'ja': '1,234,567.891',
      });
    });

    test('FMT-NUM-02: a pattern sets the digits, the locale the symbols', () {
      expect(_inLocales(r"${n|number:'#,##0.00'}"), {
        'en': '1,234,567.89',
        'de': '1.234.567,89',
        'fr': '1 234 567,89',
        'ja': '1,234,567.89',
      });
    });

    test('FMT-NUM-03: compact and compactLong', () {
      expect(_inLocales(r'${n|number:compact}'), {
        'en': '1.23M',
        'de': '1,23 Mio.',
        'fr': '1,23 M',
        'ja': '123万',
      });
      expect(_render(r'${n|number:compactLong}'), '1.23 million');
      expect(
        _render(r'${n|number:compactLong}', language: 'de'),
        '1,23 Millionen',
      );
    });

    test('FMT-NUM-04: a numeric text and an observable number format too', () {
      expect(_render(r'${x|number}', params: {'x': ' 1234.5 '}), '1,234.5');
      expect(_render(r'${x|number}', params: {'x': TomInt(42000)}), '42,000');
    });

    test('FMT-NUM-05: the country picks the regional symbols', () {
      expect(
        _render(r'${n|number}', language: 'de', country: 'CH'),
        "1'234'567.891",
      );
    });

    test('FMT-NUM-06: a language intl does not know formats as English', () {
      expect(_render(r'${n|number}', language: 'xx'), '1,234,567.891');
    });
  });

  group('currency', () {
    test(r'FMT-CUR-01: ${amount|currency:EUR} with the symbol', () {
      expect(_inLocales(r'${amount|currency:EUR}'), {
        'en': '€1,234.50',
        'de': '1.234,50 €',
        'fr': '1 234,50 €',
        'ja': '€1,234.50',
      });
    });

    test('FMT-CUR-02: :code shows the ISO code, apart from the digits', () {
      expect(_inLocales(r'${amount|currency:EUR:code}'), {
        'en': 'EUR 1,234.50',
        'de': '1.234,50 EUR',
        'fr': '1 234,50 EUR',
        'ja': 'EUR 1,234.50',
      });
    });

    test('FMT-CUR-03: the currency sets the decimals (yen has none)', () {
      expect(_render(r'${amount|currency:JPY}'), '¥1,235');
      expect(_render(r'${amount|currency:jpy}', language: 'de'), '1.235 ¥');
    });

    test("FMT-CUR-04: without a code, the locale's own currency", () {
      expect(_inLocales(r'${amount|currency}'), {
        'en': r'$1,234.50',
        'de': '1.234,50 €',
        'fr': '1 234,50 €',
        'ja': '¥1,235',
      });
      expect(
        _render(r'${amount|currency}', language: 'de', country: 'CH'),
        "CHF 1'234.50",
      );
    });

    test('FMT-CUR-05: a display other than symbol or code is an error', () {
      expect(
        () => _render(r'${amount|currency:EUR:name}'),
        throwsA(
          isA<TomTextTemplateException>().having(
            (e) => e.kind,
            'kind',
            'function_failed',
          ),
        ),
      );
    });
  });

  group('percent', () {
    test(r'FMT-PCT-01: ${share|percent} and with a fraction digit', () {
      expect(_inLocales(r'${share|percent}'), {
        'en': '26%',
        'de': '26 %',
        'fr': '26 %',
        'ja': '26%',
      });
      expect(_inLocales(r'${share|percent:1}'), {
        'en': '25.6%',
        'de': '25,6 %',
        'fr': '25,6 %',
        'ja': '25.6%',
      });
    });
  });

  group('date, time and dateTime', () {
    test('FMT-DATE-01: the four date styles; medium without a style', () {
      expect(_inLocales(r'${at|date:short}'), {
        'en': '3/9/2026',
        'de': '9.3.2026',
        'fr': '09/03/2026',
        'ja': '2026/3/9',
      });
      expect(_inLocales(r'${at|date}'), {
        'en': 'Mar 9, 2026',
        'de': '9. März 2026',
        'fr': '9 mars 2026',
        'ja': '2026年3月9日',
      });
      expect(_inLocales(r'${at|date:long}'), {
        'en': 'March 9, 2026',
        'de': '9. März 2026',
        'fr': '9 mars 2026',
        'ja': '2026年3月9日',
      });
      expect(_inLocales(r'${at|date:full}'), {
        'en': 'Monday, March 9, 2026',
        'de': 'Montag, 9. März 2026',
        'fr': 'lundi 9 mars 2026',
        'ja': '2026年3月9日月曜日',
      });
    });

    test('FMT-DATE-02: a pattern', () {
      expect(_render(r"${at|date:'yyyy-MM-dd'}"), '2026-03-09');
      expect(
        _render(r"${at|date:'EEEE d. MMMM'}", language: 'de'),
        'Montag 9. März',
      );
    });

    test('FMT-TIME-01: time styles; long adds the zone abbreviation', () {
      expect(_inLocales(r'${at|time}'), {
        'en': '2:05 PM',
        'de': '14:05',
        'fr': '14:05',
        'ja': '14:05',
      });
      expect(_inLocales(r'${at|time:medium}'), {
        'en': '2:05:07 PM',
        'de': '14:05:07',
        'fr': '14:05:07',
        'ja': '14:05:07',
      });
      expect(_render(r'${at|time:long}', language: 'de'), '14:05:07 UTC');
    });

    test('FMT-DTIME-01: dateTime joins date and time of one style', () {
      expect(_inLocales(r'${at|dateTime:short}'), {
        'en': '3/9/2026 2:05 PM',
        'de': '9.3.2026 14:05',
        'fr': '09/03/2026 14:05',
        'ja': '2026/3/9 14:05',
      });
      expect(
        _render(r'${at|dateTime}', language: 'fr'),
        '9 mars 2026 14:05:07',
      );
      expect(
        _render(r'${at|dateTime:long}', language: 'ja'),
        '2026年3月9日 14:05:07 UTC',
      );
    });

    test('FMT-DATE-03: a zoned value is shown in the reader\'s zone, '
        'zone:own keeps its own', () {
      final tokyo = TomTimezone.fromName('Asia/Tokyo');
      final params = {
        'zoned': TomZonedDateTime.fromDateTime(_at, tokyo),
        'day': TomZonedDate(
          year: 2026,
          month: 3,
          day: 9,
          timezone: TomTimezone.fromName('America/New_York'),
        ),
      };
      // No reader's zone set: UTC.
      expect(
        _render(r'${zoned|time}', language: 'de', params: params),
        '14:05',
      );
      expect(_inLocales(r'${zoned|zone:own|time:long}', params: params), {
        'en': '11:05:07 PM JST',
        'de': '23:05:07 JST',
        'fr': '23:05:07 JST',
        'ja': '23:05:07 JST',
      });
      // Midnight in New York is 05:00 UTC: the 9th in UTC, the 8th in Los
      // Angeles.
      expect(
        _render(r'${day|date:full}', language: 'de', params: params),
        'Montag, 9. März 2026',
      );
      TomResourceContext.setTimeZone('America/Los_Angeles');
      expect(
        _render(r'${day|date:full}', language: 'de', params: params),
        'Sonntag, 8. März 2026',
      );
      expect(
        _render(r'${day|zone:own|date:full}', language: 'de', params: params),
        'Montag, 9. März 2026',
      );
    });

    test('FMT-DATE-04: observables of dates format their value', () {
      final params = {
        'obs': TomDateTime(_at),
        'zonedObs': TomOZonedDate(
          TomZonedDate(
            year: 2026,
            month: 12,
            day: 24,
            timezone: TomTimezone.fromName('Europe/Berlin'),
          ),
        ),
      };
      expect(
        _render(r'${obs|date:short}', language: 'fr', params: params),
        '09/03/2026',
      );
      // Midnight in Berlin is the 23rd in UTC, the reader's zone here.
      expect(
        _render(r'${zonedObs|date:long}', language: 'de', params: params),
        '23. Dezember 2026',
      );
      expect(
        _render(
          r'${zonedObs|zone:own|date:long}',
          language: 'de',
          params: params,
        ),
        '24. Dezember 2026',
      );
    });

    test(
      'FMT-DATE-05: a value that is no date fails naming key and filter',
      () {
        for (final value in <Object>['2026-03-09', 42, true]) {
          expect(
            () => _render(r'Due ${due|date:short}', params: {'due': value}),
            throwsA(
              isA<TomTextTemplateException>()
                  .having((e) => e.kind, 'kind', 'function_failed')
                  .having((e) => e.textKey, 'textKey', 'test.text')
                  .having((e) => e.detail, 'detail', contains('"date"'))
                  .having((e) => e.detail, 'detail', contains('DateTime')),
            ),
          );
        }
        expect(
          () => _render(r'${x|time}', params: {'x': 'noon'}),
          throwsA(
            isA<TomTextTemplateException>().having(
              (e) => e.detail,
              'detail',
              allOf(contains('"time"'), contains('the text "noon"')),
            ),
          ),
        );
      },
    );

    test('FMT-NUM-07: a value that is no number fails naming the filter', () {
      expect(
        () => _render(r'${x|number}', params: {'x': 'many'}),
        throwsA(
          isA<TomTextTemplateException>()
              .having((e) => e.textKey, 'textKey', 'test.text')
              .having((e) => e.detail, 'detail', contains('"number"')),
        ),
      );
      expect(
        () => _render(r'${x|percent}', params: {'x': _at}),
        throwsA(isA<TomTextTemplateException>()),
      );
    });

    test(
      'FMT-DATE-06: a missing value stays missing (the filter is skipped)',
      () {
        expect(_render(r'[${nothing|date:short}]'), r'[${nothing|date:short}]');
      },
    );
  });

  group('zones', () {
    test('FMT-ZONE-01: zone converts the instant into the zone', () {
      expect(_inLocales(r"${at|zone:'Europe/Berlin'|dateTime:short}"), {
        'en': '3/9/2026 3:05 PM',
        'de': '9.3.2026 15:05',
        'fr': '09/03/2026 15:05',
        'ja': '2026/3/9 15:05',
      });
      // A zoned value converts by its instant, not by its wall clock.
      final tokyo = TomZonedDateTime.fromDateTime(
        _at,
        TomTimezone.fromName('Asia/Tokyo'),
      );
      expect(
        _render(
          r"${t|zone:'America/New_York'|time:long}",
          language: 'de',
          params: {'t': tokyo},
        ),
        '10:05:07 EDT',
      );
    });

    test('FMT-ZONE-02: the zone id may come from the context', () {
      TomResourceContext.setApplication({'timeZone': 'Asia/Tokyo'});
      expect(_render(r'${at|zone:#{timeZone}|time}', language: 'de'), '23:05');
    });

    test('FMT-ZONE-03: an unknown zone id is an error', () {
      expect(
        () => _render(r"${at|zone:'Mars/Olympus'}"),
        throwsA(
          isA<TomTextTemplateException>().having(
            (e) => e.detail,
            'detail',
            contains('Mars/Olympus'),
          ),
        ),
      );
    });

    test('FMT-ZNAME-01: short is the abbreviation in force at the instant', () {
      final july = DateTime.utc(2026, 7, 1, 12);
      expect(_render(r"${at|zone:'Europe/Berlin'|zoneName}"), 'CET');
      expect(
        _render(
          r"${t|zone:'Europe/Berlin'|zoneName:short}",
          params: {'t': july},
        ),
        'CEST',
      );
      expect(_render(r'${at|zoneName}'), 'UTC');
    });

    test('FMT-ZNAME-02: narrow is the offset from UTC', () {
      expect(_render(r"${at|zone:'Asia/Kolkata'|zoneName:narrow}"), 'UTC+5:30');
      expect(
        _render(r"${at|zone:'America/New_York'|zoneName:narrow}"),
        'UTC-4',
      ); // EDT: the US changed on 8 March
      expect(_render(r'${at|zoneName:narrow}'), 'UTC');
    });

    test('FMT-ZNAME-03: full reads format.zoneName.<id>, else the IANA id', () {
      final texts = {'format.zoneName.Europe/Berlin': 'Mitteleuropäische Zeit'};
      expect(
        _render(
          r"${at|zone:'Europe/Berlin'|zoneName:full}",
          language: 'de',
          lookup: (key) => texts[key],
        ),
        'Mitteleuropäische Zeit',
      );
      expect(
        _render(
          r"${at|zone:'Asia/Tokyo'|zoneName:full}",
          lookup: (key) => texts[key],
        ),
        'Asia/Tokyo',
      );
      expect(
        _render(
          r"${at|zone:'Europe/Berlin'|time:full}",
          language: 'de',
          lookup: (key) => texts[key],
        ),
        '15:05:07 Mitteleuropäische Zeit',
      );
    });

    test('FMT-ZNAME-05: zone names read the same in every language', () {
      // The database's abbreviation and the offset are not translated; a
      // full name is, through the resources (FMT-ZNAME-03).
      for (final text in [
        r"${at|zone:'Asia/Tokyo'|zoneName}",
        r"${at|zone:'Asia/Tokyo'|zoneName:narrow}",
        r"${at|zone:'Asia/Tokyo'|zoneName:full}",
      ]) {
        expect(_inLocales(text).values.toSet(), hasLength(1), reason: text);
      }
      expect(_inLocales(r"${at|zone:'Asia/Tokyo'|zoneName:narrow}"), {
        'en': 'UTC+9',
        'de': 'UTC+9',
        'fr': 'UTC+9',
        'ja': 'UTC+9',
      });
      expect(
        _render(r"${at|zone:'Asia/Tokyo'|zoneName}", language: 'ja'),
        'JST',
      );
    });

    test(
      'FMT-ZNAME-04: a style other than short, full, narrow is an error',
      () {
        expect(
          () => _render(r'${at|zoneName:long}'),
          throwsA(isA<TomTextTemplateException>()),
        );
      },
    );
  });

  group("the reader's zone", () {
    test('FMT-RZ-01: a DateTime is shown in the reader\'s zone, else UTC', () {
      expect(_render(r'${at|time}', language: 'de'), '14:05');
      TomResourceContext.setTimeZone('Asia/Tokyo');
      expect(TomResourceContext.current.timeZone, 'Asia/Tokyo');
      expect(_render(r'${at|time}', language: 'de'), '23:05');
      expect(_render(r'${at|zoneName}'), 'JST');
      // A local DateTime is an instant like any other.
      expect(
        _render(r'${t|time}', language: 'de', params: {'t': _at.toLocal()}),
        '23:05',
      );
      // setApplication keeps the zone; a request's zone wins.
      TomResourceContext.setApplication({'stage': 'prod'});
      expect(_render(r'${at|time}', language: 'de'), '23:05');
      TomResourceContext.run({'timeZone': 'America/New_York'}, () {
        expect(_render(r'${at|time}', language: 'de'), '10:05');
      });
    });

    test('FMT-RZ-02: zone:reader names the reader\'s zone', () {
      TomResourceContext.setTimeZone('Asia/Tokyo');
      final berlin = TomZonedDateTime.fromDateTime(
        _at,
        TomTimezone.fromName('Europe/Berlin'),
      );
      expect(
        _render(
          r'${t|zone:own|zoneName} ${t|zone:reader|zoneName}',
          params: {'t': berlin},
        ),
        'CET JST',
      );
    });

    test('FMT-RZ-03: a TomZonedTime is taken on a date in its own zone', () {
      TomTextFunctions.clock = () => _at; // 9 March: Berlin is UTC+1
      TomResourceContext.setTimeZone('Asia/Tokyo');
      final params = {
        't': TomZonedTime(
          hour: 10,
          timezone: TomTimezone.fromName('Europe/Berlin'),
        ),
        'summer': TomZonedDate(
          year: 2026,
          month: 7,
          day: 1,
          timezone: TomTimezone.fromName('Europe/Berlin'),
        ),
      };
      // Today, 10:00 in Berlin is 18:00 in Tokyo.
      expect(_render(r'${t|time}', language: 'de', params: params), '18:00');
      expect(
        _render(r'${t|zone:own|time}', language: 'de', params: params),
        '10:00',
      );
      // On 1 July Berlin is UTC+2: 17:00 in Tokyo.
      expect(
        _render(
          r"${t|zone:reader:'2026-07-01'|time}",
          language: 'de',
          params: params,
        ),
        '17:00',
      );
      expect(
        _render(
          r'${t|zone:reader:${summer}|time}',
          language: 'de',
          params: params,
        ),
        '17:00',
      );
    });

    test('FMT-RZ-04: zone:own needs a value with a zone of its own', () {
      expect(
        () => _render(r'${at|zone:own|time}'),
        throwsA(
          isA<TomTextTemplateException>().having(
            (e) => e.detail,
            'detail',
            contains('zone:own'),
          ),
        ),
      );
    });

    test('FMT-RZ-05: now is the reader\'s current time', () {
      TomTextFunctions.clock = () => _at;
      TomResourceContext.setTimeZone('Asia/Tokyo');
      expect(_render(r'${now|time}', language: 'de'), '23:05');
      expect(_render(r"${now('UTC')|time}", language: 'de'), '14:05');
    });

    test('FMT-RZ-06: setTimeZone refuses an unknown zone; null removes it', () {
      expect(
        () => TomResourceContext.setTimeZone('Mars/Olympus'),
        throwsArgumentError,
      );
      TomResourceContext.setTimeZone('UTC');
      expect(TomResourceContext.current.timeZone, 'UTC');
      TomResourceContext.setTimeZone('Asia/Tokyo');
      TomResourceContext.setTimeZone(null);
      expect(TomResourceContext.current.timeZone, isNull);
      expect(_render(r'${at|time}', language: 'de'), '14:05');
    });

    test('FMT-RZ-07: an unknown zone in the context is an error', () {
      TomResourceContext.setApplication({'timeZone': 'Mars/Olympus'});
      expect(
        () => _render(r'${at|time}'),
        throwsA(
          isA<TomTextTemplateException>().having(
            (e) => e.detail,
            'detail',
            contains('Mars/Olympus'),
          ),
        ),
      );
    });

    test('FMT-RZ-08: a date without a function is shown as it is', () {
      TomResourceContext.setTimeZone('Asia/Tokyo');
      expect(_render(r'${at}'), _at.toString());
    });
  });

  group('now', () {
    test(r'FMT-NOW-01: ${now} reads TomTextFunctions.clock', () {
      TomTextFunctions.clock = () => _at;
      expect(_inLocales(r"${now|date:'yyyy-MM-dd HH:mm'}"), {
        'en': '2026-03-09 14:05',
        'de': '2026-03-09 14:05',
        'fr': '2026-03-09 14:05',
        'ja': '2026-03-09 14:05',
      });
      expect(_render(r'${now|date:full}', language: 'ja'), '2026年3月9日月曜日');
    });

    test('FMT-NOW-02: now in a zone', () {
      TomTextFunctions.clock = () => _at;
      expect(
        _render(r"${now('Asia/Tokyo')|time:long}", language: 'fr'),
        '23:05:07 JST',
      );
    });

    test('FMT-NOW-03: reset restores the system clock', () {
      TomTextFunctions.clock = () => _at;
      TomTextFunctions.reset();
      final before = DateTime.now();
      final year = _render(r"${now|date:'yyyy'}");
      expect(int.parse(year), inInclusiveRange(before.year, before.year + 1));
    });
  });

  group('locale', () {
    test("FMT-LOC-01: the context's language and country apply", () {
      TomResourceContext.setLocale('de', 'CH');
      String render(String text, {String? language}) =>
          TomTextTemplate.renderText(
            text,
            params: {'amount': 1234.5},
            language: language,
          );
      expect(render(r'${amount|currency}'), "CHF 1'234.50");
      // Another language drops the context's country: French, not Swiss.
      expect(render(r'${amount|currency}', language: 'fr'), '1 234,50 €');
    });

    test('FMT-LOC-02: every format function is registered', () {
      expect(
        TomTextFunctions.names,
        containsAll(<String>[
          'number',
          'currency',
          'percent',
          'date',
          'time',
          'dateTime',
          'zone',
          'zoneName',
          'now',
        ]),
      );
    });
  });
}
