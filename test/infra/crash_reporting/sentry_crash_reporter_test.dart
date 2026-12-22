import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/crash_reporting/crash_reporter.dart';
import 'package:gpg/infra/crash_reporting/crash_reporting_config.dart';
import 'package:gpg/infra/crash_reporting/crash_scrubber.dart';
import 'package:gpg/infra/crash_reporting/sentry_crash_reporter.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Transporte que guarda los eventos en memoria en vez de mandarlos.
class _MemoryTransport implements Transport {
  final events = <Map<String, dynamic>>[];

  /// Espera a que el SDK entregue lo que se le pidió reportar (es asíncrono).
  Future<void> settle() async {
    for (var i = 0; i < 50 && events.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      if (item.header.type != 'event') continue;
      final bytes = await item.dataFactory();
      events.add(jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>);
    }
    return envelope.header.eventId;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CrashReportingConfig', () {
    test('sin SENTRY_DSN en el build no hay reporte', () {
      final config = CrashReportingConfig.fromBuild(environment: 'staging');
      expect(config.dsn, isEmpty);
      expect(config.isEnabled, isFalse);
      expect(config.environment, 'staging');
    });

    test('con DSN está activa', () {
      const config = CrashReportingConfig(
        dsn: 'https://clave@sentry.invalid/1',
        environment: 'production',
      );
      expect(config.isEnabled, isTrue);
    });
  });

  group('SentryCrashReporter.start', () {
    test('sin DSN arranca la app con el reporter que no hace nada', () async {
      CrashReporter? received;
      var runs = 0;
      await SentryCrashReporter.start(
        const CrashReportingConfig(dsn: '', environment: 'local'),
        appRunner: (reporter) {
          received = reporter;
          runs++;
        },
      );
      expect(runs, 1);
      expect(received, isA<NoopCrashReporter>());
      expect(received!.isEnabled, isFalse);
    });
  });

  group('con el SDK activo', () {
    late _MemoryTransport transport;
    late CrashReporter reporter;

    setUp(() async {
      transport = _MemoryTransport();
      const config = CrashReportingConfig(
        dsn: 'https://clave@sentry.invalid/1',
        environment: 'staging',
      );
      await SentryFlutter.init((options) {
        SentryCrashReporter.configureOptions(options, config);
        options
          ..transport = transport
          ..release = 'gpg@2.1.5+3';
      }, appRunner: () {});
      reporter = const SentryCrashReporter();
    });

    tearDown(() async => Sentry.close());

    test('las opciones respetan la decisión de datos', () async {
      late SentryFlutterOptions captured;
      await Sentry.close();
      await SentryFlutter.init((options) {
        SentryCrashReporter.configureOptions(
          options,
          const CrashReportingConfig(
            dsn: 'https://c@s.invalid/1',
            environment: 'production',
          ),
        );
        options.transport = transport;
        captured = options;
      }, appRunner: () {});
      expect(captured.environment, 'production');
      expect(captured.sendDefaultPii, isFalse);
      expect(captured.attachScreenshot, isFalse);
      expect(captured.attachViewHierarchy, isFalse);
      expect(captured.enableUserInteractionBreadcrumbs, isFalse);
      expect(captured.tracesSampleRate, isNull);
    });

    test(
      'un error forzado sale con versión, entorno y solo el ID de usuario',
      () async {
        expect(reporter.isEnabled, isTrue);
        reporter.identifyUser('uid-123');

        reporter.captureError(
          'Falló la subida de ana@gustagua.com',
          exception: StateError('sin permiso para ana@gustagua.com'),
          stackTrace: StackTrace.current,
          ctx: {'report_id': 'r-9', 'email': 'ana@gustagua.com', 'lat': -34.6},
        );
        await transport.settle();

        expect(transport.events, hasLength(1));
        final event = transport.events.single;
        expect(event['release'], 'gpg@2.1.5+3');
        expect(event['environment'], 'staging');
        expect(event['user'], {'id': 'uid-123'});

        final dump = jsonEncode(event);
        expect(dump, isNot(contains('ana@gustagua.com')));
        expect(dump, isNot(contains('-34.6')));
        final log = (event['contexts'] as Map)['log'] as Map;
        expect(log['report_id'], 'r-9');
        expect(log['email'], CrashScrubber.redacted);
        expect(log['lat'], CrashScrubber.redacted);
      },
    );

    test('un error sin excepción se reporta como mensaje', () async {
      reporter.captureError('Cola inconsistente', ctx: {'queue': 'reportes'});
      await transport.settle();
      expect(transport.events, hasLength(1));
      expect(
        transport.events.single['message']['formatted'],
        'Cola inconsistente',
      );
      expect(transport.events.single['level'], 'error');
    });

    test('una medición sale como evento informativo y limpio (SYNC-34)', () async {
      reporter
        ..identifyUser('uid-123')
        ..captureMeasurement(
          'sync_fotos_subidas',
          ctx: {
            'cantidad': 2,
            'bytes_maximo': 9000000,
            'fotos': [
              {'bytes': 9000000, 'captura_a_confirmacion_s': 40},
              {'bytes': 1000, 'email': 'ana@gustagua.com'},
            ],
          },
        );
      await transport.settle();

      expect(transport.events, hasLength(1));
      final event = transport.events.single;
      expect(event['level'], 'info');
      expect(event['message']['formatted'], 'Medición: sync_fotos_subidas');
      expect(event['user'], {'id': 'uid-123'});
      expect((event['tags'] as Map)['medicion'], 'sync_fotos_subidas');
      final context = (event['contexts'] as Map)['medicion'] as Map;
      expect(context['cantidad'], 2);
      expect(context['bytes_maximo'], 9000000);
      expect(jsonEncode(event), isNot(contains('ana@gustagua.com')));
    });

    test('NoopCrashReporter ignora una medición', () {
      const NoopCrashReporter().captureMeasurement('x', ctx: {'a': 1});
    });

    test('clearUser saca al usuario de los próximos reportes', () async {
      reporter
        ..identifyUser('uid-123')
        ..clearUser();
      reporter.captureError('x', exception: StateError('y'));
      await transport.settle();
      expect(transport.events.single['user'], isNull);
    });
  });
}
