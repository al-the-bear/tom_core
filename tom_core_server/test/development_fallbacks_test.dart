// A server that may take development fallbacks — sign with tom_crypto's
// published sample keys, serve the published development TLS pair — says so at
// boot, and the framework's readiness keeps it out of an orchestrator's
// traffic unless the deployment opts in. The reason is in the log only.
import 'dart:io';

import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';

class _NoopConfig extends TomBaseServerConfiguration {
  _NoopConfig() : super([]);
  @override
  void setValues(Map<String, Object?> values) {}
}

class _CapturingLogOutput extends TomLogOutput {
  final List<String> messages = [];
  @override
  void output(
    TomLogLevel loggerLevel,
    TomLogLevel logLevel,
    String level,
    Object message,
    String isolateName,
    DateTime timeStamp, [
    String? origin,
  ]) => messages.add(convertToString(message));
}

void main() {
  final realReader = TomDevMode.environmentReader;
  late _CapturingLogOutput captured;
  late TomLogOutput installed;

  void selectEnvironment(
    String name, {
    bool development = false,
    bool test = false,
  }) {
    TomRuntime.addEnvironment(
      TomEnvironment(name, isDevelopment: development, isTest: test),
    );
    TomRuntime.setCurrentEnvironment(name, '');
  }

  setUp(() {
    TomRuntime.reset();
    TomDevMode.enabled = null;
    TomDevMode.environmentReader = () => null;
    installed = tomLog.logOutput;
    captured = _CapturingLogOutput();
    tomLog.logOutput = captured;
  });

  tearDown(() {
    tomLog.logOutput = installed;
    TomRuntime.reset();
    TomDevMode.enabled = null;
    TomDevMode.environmentReader = realReader;
  });

  String bootLine() => captured.messages
      .where((m) => m.contains('Development fallbacks are permitted'))
      .join('\n');

  group('developmentFallbackReason names why', () {
    test('DF-1: a production environment, whatever its name, has none', () {
      selectEnvironment('customer-live');
      expect(developmentFallbackReason(), isNull);
      TomDevMode.environmentReader = () => 'TRUE';
      expect(
        developmentFallbackReason(),
        isNull,
        reason: 'TOM_DEV_MODE is ignored under a production environment',
      );
    });

    test('DF-2: a development or test environment is named with its kind', () {
      selectEnvironment('laptop', development: true);
      expect(
        developmentFallbackReason(),
        "the runtime environment 'laptop' is a development one",
      );
      TomRuntime.reset();
      selectEnvironment('ci', test: true);
      expect(
        developmentFallbackReason(),
        "the runtime environment 'ci' is a test one",
      );
    });

    test('DF-3: development mode set in code, and the variable without an '
        'environment', () {
      selectEnvironment('prod');
      TomDevMode.enabled = true;
      expect(
        developmentFallbackReason(),
        'TomDevMode.enabled = true is set in code',
      );
      TomDevMode.enabled = null;
      TomRuntime.reset();
      TomDevMode.environmentReader = () => 'TRUE';
      expect(
        developmentFallbackReason(),
        'TOM_DEV_MODE=TRUE and no runtime environment is set',
      );
    });
  });

  group('the boot line', () {
    test('DF-4: logged with the reason and the readiness consequence when '
        'fallbacks are permitted', () {
      selectEnvironment('dev', development: true);
      TomServer(_NoopConfig()).logDevelopmentFallbacks();
      expect(bootLine(), contains("'dev' is a development one"));
      expect(bootLine(), contains('GET /ready answers 503'));
      expect(bootLine(), contains('readyWithDevelopmentFallbacks'));
    });

    test('DF-5: with the opt-in it says readiness answers ready', () {
      selectEnvironment('dev', development: true);
      TomServer(
        _NoopConfig()..readyWithDevelopmentFallbacks = true,
      ).logDevelopmentFallbacks();
      expect(bootLine(), contains('answers ready all the same'));
    });

    test('DF-6: silent in production, the variable set or not', () {
      selectEnvironment('prod');
      TomDevMode.environmentReader = () => 'TRUE';
      TomServer(_NoopConfig()).logDevelopmentFallbacks();
      expect(bootLine(), isEmpty);
    });

    test('DF-7: start() logs it right after the TLS check, before anything '
        'is configured', () {
      final lines = File(
        'lib/src/tomserver/server/server.dart',
      ).readAsLinesSync();
      final tls = lines.indexWhere(
        (l) => l.trim() == 'checkDevelopmentTlsMaterial();',
      );
      final boot = lines.indexWhere(
        (l) => l.trim() == 'logDevelopmentFallbacks();',
      );
      final configure = lines.indexWhere(
        (l) => l.trim() == 'configureHttpClients();',
      );
      expect(boot, greaterThan(tls));
      expect(configure, greaterThan(boot));
    });

    test('DF-8: start() hands the setting to the framework readiness', () {
      final source = File(
        'lib/src/tomserver/server/server.dart',
      ).readAsStringSync();
      expect(
        source,
        contains(
          'readyWithDevelopmentFallbacks:\n'
          '              configuration.readyWithDevelopmentFallbacks',
        ),
      );
    });
  });

  group('the framework readiness', () {
    test('DF-9: a server that may take development fallbacks is not ready, '
        'and the body names no reason', () async {
      selectEnvironment('dev', development: true);
      final status = await TomFrameworkReadinessAnalyzer().analyzeHealth(
        TomHealthCheck('readiness', const Duration(seconds: 5)),
      );
      expect(status.isHealthy, isFalse);
      expect(
        status.message,
        contains('deployment: not ready for traffic (see the boot log)'),
      );
      expect(status.message, isNot(contains('dev')));
      expect(status.message, isNot(contains('development')));
    });

    test('DF-10: with readyWithDevelopmentFallbacks it is ready', () async {
      selectEnvironment('dev', development: true);
      final status = await TomFrameworkReadinessAnalyzer(
        readyWithDevelopmentFallbacks: true,
      ).analyzeHealth(TomHealthCheck('readiness', const Duration(seconds: 5)));
      expect(status.isHealthy, isTrue);
      expect(status.message, isNot(contains('deployment')));
    });

    test('DF-11: production is ready and the check is not listed', () async {
      selectEnvironment('prod');
      TomDevMode.environmentReader = () => 'TRUE';
      final checks = await TomFrameworkReadinessAnalyzer().checks();
      expect(checks.map((c) => c.subject), isNot(contains('deployment')));
      final status = await TomFrameworkReadinessAnalyzer().analyzeHealth(
        TomHealthCheck('readiness', const Duration(seconds: 5)),
      );
      expect(status.isHealthy, isTrue);
    });

    test('DF-12: development mode set in code is not ready either', () async {
      TomDevMode.enabled = true;
      final status = await TomFrameworkReadinessAnalyzer().analyzeHealth(
        TomHealthCheck('readiness', const Duration(seconds: 5)),
      );
      expect(status.isHealthy, isFalse);
    });
  });

  test('DF-13: the setting is off by default', () {
    expect(_NoopConfig().readyWithDevelopmentFallbacks, isFalse);
  });
}
