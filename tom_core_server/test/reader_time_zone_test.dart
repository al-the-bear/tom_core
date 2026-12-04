import 'dart:async';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

import 'fixtures/jwt_test_keys.dart';

/// The reader's time zone on the server: the texts a request renders show
/// dates in the signed-in user's zone, and a message to a user in that user's.
///
/// 10:05 UTC is 19:05 in Tokyo and 12:05 in Berlin (summer time).
final _at = DateTime.utc(2026, 7, 1, 10, 5);

TomLocalizedTextResources _texts() => TomLocalizedTextResources(
  defaultLocale: TomTextLocale('en'),
  bundles: {
    'en': {
      'email': {
        'appointment': {
          'subject': 'Your appointment',
          'text': r"At ${at|time:'HH:mm'} (${at|zoneName})",
        },
      },
    },
  },
);

TomPrincipal _principal({String? timezone}) => TomPrincipal(
  authenticated: true,
  user: TomUser(id: '7', username: 'erin', email: 'erin@example.com'),
  timezone: timezone,
);

void main() {
  setUpAll(installTestJwtConfiguration);
  tearDown(TomResourceContext.reset);

  group('TomLocalizedTextResources.textOrNull', () {
    test('shows dates in the time zone it is given', () {
      expect(
        _texts().textOrNull(
          'email.appointment.text',
          parameters: {'at': _at},
          timeZone: 'Asia/Tokyo',
        ),
        'At 19:05 (JST)',
      );
    });

    test("without one, in the context's zone, else UTC", () {
      final texts = _texts();
      String render() =>
          texts.textOrNull('email.appointment.text', parameters: {'at': _at})!;
      expect(render(), 'At 10:05 (UTC)');
      expect(
        TomResourceContext.run({'timeZone': 'Europe/Berlin'}, render),
        'At 12:05 (CEST)',
      );
    });
  });

  group('TomEmailRequest', () {
    late TomMessageOutbox outbox;
    late TomEmailService service;

    setUp(() {
      outbox = TomMessageOutbox(
        router: TomMessageRouter([TomMemoryMessageTransport()]),
      );
      addTearDown(outbox.close);
      service = TomEmailService(outbox: outbox, texts: _texts());
    });

    String textOf(TomEmailRequest request) =>
        service.render(request).textBody!.content;

    test("toPrincipal renders in the principal's zone", () {
      final request = TomEmailRequest.toPrincipal(
        templateKey: 'email.appointment',
        principal: _principal(timezone: 'Asia/Tokyo'),
        parameters: {'at': _at},
      );
      expect(request.timeZone, 'Asia/Tokyo');
      expect(textOf(request), 'At 19:05 (JST)');
    });

    test('a zone named on the request wins; an unknown zone is left out', () {
      expect(
        TomEmailRequest.toPrincipal(
          templateKey: 'email.appointment',
          principal: _principal(timezone: 'Asia/Tokyo'),
          timeZone: 'Europe/Berlin',
        ).timeZone,
        'Europe/Berlin',
      );
      final unknown = TomEmailRequest.toPrincipal(
        templateKey: 'email.appointment',
        principal: _principal(timezone: 'Mars/Olympus'),
        parameters: {'at': _at},
      );
      expect(unknown.timeZone, isNull);
      expect(textOf(unknown), 'At 10:05 (UTC)');
    });
  });

  test("a notification recipient's zone is its principal's", () {
    expect(
      TomNotificationRecipient(
        principal: _principal(timezone: 'Asia/Tokyo'),
      ).timeZone,
      'Asia/Tokyo',
    );
    expect(
      TomNotificationRecipient(principal: _principal(timezone: 'utc')).timeZone,
      'UTC',
    );
    expect(TomNotificationRecipient(principal: _principal()).timeZone, isNull);
  });

  group('a request', () {
    final handler = const Pipeline()
        .addMiddleware(
          contextSetupMiddleware('reader time zone test', {
            TomRequestLogInfo.contextName: TomRequestLogInfo(),
          }),
        )
        .addMiddleware(tomDefaultAuthenticationMiddleware('reader time zone'))
        .addHandler(
          (request) => Response.ok(
            TomTextTemplate.renderText(
              r"${at|time:'HH:mm'}",
              params: {'at': _at},
            ),
          ),
        );

    Future<String> renderedFor(Map<String, Object?>? claims) async {
      final token = claims == null
          ? null
          : TomServerJwtToken(
              claims.cast<String, dynamic>(),
            ).getJWT(TomJwtSigning.current.issuer);
      final response = await handler(
        Request(
          'GET',
          Uri.parse('http://localhost/when'),
          headers: {'authorization': ?(token == null ? null : 'Bearer $token')},
        ),
      );
      return response.readAsString();
    }

    test("renders in the signed-in user's zone", () async {
      expect(
        await renderedFor({
          'userId': 'ada',
          'username': 'ada',
          'timezone': 'Asia/Tokyo',
        }),
        '19:05',
      );
    });

    test('renders in UTC for an anonymous caller', () async {
      expect(await renderedFor(null), '10:05');
    });
  });
}
