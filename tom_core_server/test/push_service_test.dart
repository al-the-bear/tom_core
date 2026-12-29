import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_core_test_support/tom_core_test_support.dart';

/// The templating layer above the push transport — the email and SMS rule on a
/// third channel, with its own `title` and `body` sub-keys.

TomLocalizedTextResources _texts() => TomLocalizedTextResources(
  defaultLocale: TomTextLocale('en'),
  bundles: {
    'en': {
      'push': {
        'task_assigned': {'title': 'New task', 'body': r'${task} is yours.'},
        'untitled': {'body': 'No title here.'},
      },
    },
    'de': {
      'push': {
        'task_assigned': {
          'title': 'Neue Aufgabe',
          'body': r'${task} gehört Ihnen.',
        },
      },
    },
  },
);

void main() {
  late TomMemoryMessageTransport transport;
  late TomMessageOutbox outbox;
  late TomPushService service;

  setUp(() {
    transport = TomMemoryMessageTransport(channel: TomMessageChannel.push);
    outbox = TomMessageOutbox(
      router: TomMessageRouter([transport]),
      clock: TomTestClock(DateTime.utc(2026, 10, 7, 10)).call,
    );
    addTearDown(outbox.close);
    service = TomPushService(outbox: outbox, texts: _texts());
  });

  TomPushRequest assigned({
    String templateKey = 'push.task_assigned',
    TomTextLocale? locale,
  }) => TomPushRequest(
    templateKey: templateKey,
    to: [TomRecipient('device-a'), TomRecipient('device-b')],
    locale: locale,
    parameters: {'task': 'Alpha'},
    data: {'taskId': '42'},
    messageId: 'push-42',
  );

  group('TomPushService.render', () {
    test('renders title and body from resource keys, on the push channel', () {
      final message = service.render(assigned());
      expect(message.id, 'push-42');
      expect(message.channel, TomMessageChannel.push);
      expect(message.subject, 'New task');
      expect(message.textBody!.content, 'Alpha is yours.');
      expect(message.recipients.map((r) => r.address), [
        'device-a',
        'device-b',
      ]);
      expect(message.metadata[TomPushTransport.dataMetadataKey], {
        'taskId': '42',
      });
    });

    test('renders in the requested locale', () {
      final message = service.render(assigned(locale: TomTextLocale('de')));
      expect(message.subject, 'Neue Aufgabe');
      expect(message.textBody!.content, 'Alpha gehört Ihnen.');
    });

    test('a missing title fails at render, naming the key', () {
      expect(
        () => service.render(assigned(templateKey: 'push.untitled')),
        throwsA(
          isA<TomMessagingException>()
              .having((e) => e.key, 'key', 'messaging.push.template.missing')
              .having(
                (e) => e.parameters?['resourceKey'],
                'resourceKey',
                'push.untitled.title',
              ),
        ),
      );
    });
  });

  group('TomPushService.send', () {
    test(
      'queues the rendered notification and the outbox delivers it',
      () async {
        await service.sendNow(assigned());
        expect(transport.last!.subject, 'New task');
      },
    );

    test('two device tokens are two messages, each with its own id', () async {
      // The push transport takes one token per message, so each is retried
      // and correlated with its gateway id on its own.
      await service.sendNow(assigned());
      expect(transport.sent.map((m) => m.id), ['push-42-1', 'push-42-2']);
      expect(transport.sent.map((m) => m.recipients.single.address), [
        'device-a',
        'device-b',
      ]);
      expect(transport.sent.map((m) => m.subject).toSet(), {
        'New task',
      }, reason: 'the same notification, rendered once');
    });

    test('deliverNow answers one receipt per token', () async {
      final receipts = await service.deliverNow(assigned());
      expect(receipts.map((r) => r.messageId), ['push-42-1', 'push-42-2']);
    });
  });

  group('TomPushRequest', () {
    test('refuses a blank template key', () {
      expect(
        () => TomPushRequest(templateKey: ' ', to: [TomRecipient('d')]),
        throwsA(
          isA<TomMessagingException>().having(
            (e) => e.key,
            'key',
            'messaging.push.template.empty',
          ),
        ),
      );
    });

    test('refuses an empty token list', () {
      expect(
        () => TomPushRequest(templateKey: 'push.x', to: const []),
        throwsA(
          isA<TomMessagingException>().having(
            (e) => e.key,
            'key',
            'messaging.push.recipients.empty',
          ),
        ),
      );
    });
  });

  group('TomPushService', () {
    test('is its own subclass of the shared base, named push', () {
      expect(service, isA<TomTemplatedMessageService<TomPushRequest>>());
      expect(service, isNot(isA<TomEmailService>()));
      expect(service, isNot(isA<TomSmsService>()));
      expect(service.channelName, 'push');
    });

    test('resolve returns null when no service was installed', () {
      expect(TomPushService.resolve(), isNull);
    });
  });
}
