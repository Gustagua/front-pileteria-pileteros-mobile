// lib/dev/crash_reporting_probe.dart
//
// Prueba del reporte de errores (G-19) en un teléfono o emulador. NO es parte
// de la app: es un punto de entrada aparte que arranca el SDK con el DSN que
// se le pase y deja disparar un error a mano para verlo en el panel de Sentry
// con la versión de la app, el entorno y el ID de usuario (nunca correo,
// nombre ni ubicación). Procedimiento: docs/observabilidad.md, sección 8.
//
//   flutter run -t lib/dev/crash_reporting_probe.dart \
//     --dart-define=SENTRY_DSN=<dsn del proyecto> --dart-define=GUSTAGUA_ENV=staging
//
// El DSN va solo en la línea de comandos: no se pega en archivos ni en
// comentarios.

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:sentry_flutter/sentry_flutter.dart';

import '../infra/crash_reporting/crash_reporter.dart';
import '../infra/crash_reporting/crash_reporting_config.dart';
import '../infra/crash_reporting/sentry_crash_reporter.dart';
import '../infra/logging/crash_reporting_logger.dart';
import '../infra/logging/logger_port.dart';

/// ID de prueba: no es de ninguna cuenta real.
const String _probeUserId = 'probe-crash-reporting';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  EnvironmentConfig.initializeFromBuild();
  await SentryCrashReporter.start(
    CrashReportingConfig.fromBuild(environment: EnvironmentConfig.current.name),
    appRunner: (reporter) {
      reporter.identifyUser(_probeUserId);
      runApp(MaterialApp(home: _ProbePage(reporter: reporter)));
    },
  );
}

class _ProbePage extends StatelessWidget {
  const _ProbePage({required this.reporter});

  final CrashReporter reporter;

  @override
  Widget build(BuildContext context) {
    final logger = CrashReportingLogger(
      inner: const NullLogger(),
      reporter: reporter,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Prueba de reporte de errores')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            reporter.isEnabled
                ? 'Reporte activo (entorno ${EnvironmentConfig.current.name}).'
                : 'Sin SENTRY_DSN: no se reporta nada.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => logger.error(
              'Error forzado desde la prueba',
              exception: StateError('Error forzado (capturado por el logger)'),
              stackTrace: StackTrace.current,
              ctx: {'origen': 'crash_reporting_probe'},
            ),
            child: const Text('Error logueado (LoggerPort.error)'),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => throw StateError('Error forzado no capturado'),
            child: const Text('Error no capturado'),
          ),
          const SizedBox(height: 8),
          const FilledButton(
            onPressed: SentryFlutter.nativeCrash,
            child: Text('Caída nativa (cierra la app)'),
          ),
        ],
      ),
    );
  }
}
