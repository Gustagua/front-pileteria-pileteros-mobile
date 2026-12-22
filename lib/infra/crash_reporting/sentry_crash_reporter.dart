import 'dart:async';

import 'package:sentry_flutter/sentry_flutter.dart';

import 'crash_reporter.dart';
import 'crash_reporting_config.dart';
import 'crash_scrubber.dart';

/// [CrashReporter] sobre Sentry (Decisión de Cristian, 18/12/2026: Sentry para
/// web y mobile, un solo centro de información de errores).
///
/// Cada evento lleva el entorno y la versión de la app (`gpg@x.y.z+build`, que
/// el SDK arma solo desde el paquete instalado) y el sistema operativo. El
/// usuario es solo el ID de la cuenta; ver [CrashScrubber].
class SentryCrashReporter implements CrashReporter {
  const SentryCrashReporter();

  /// Arranca la app con el SDK activo si hay DSN; si no, la arranca sin él.
  ///
  /// [appRunner] es el `runApp`: recibe el reporter que hay que usar, que es el
  /// de Sentry si el SDK arrancó, o [NoopCrashReporter] si falta el DSN o el
  /// SDK falló al iniciar. Un fallo del SDK nunca impide abrir la app. El SDK
  /// engancha `FlutterError.onError` y `PlatformDispatcher.onError`, y reporta
  /// las caídas nativas.
  static Future<void> start(
    CrashReportingConfig config, {
    required FutureOr<void> Function(CrashReporter reporter) appRunner,
  }) async {
    if (!config.isEnabled) {
      await appRunner(const NoopCrashReporter());
      return;
    }

    var appStarted = false;
    try {
      await SentryFlutter.init(
        (options) => configureOptions(options, config),
        appRunner: () {
          appStarted = true;
          return appRunner(const SentryCrashReporter());
        },
      );
    } catch (_) {
      // Si el SDK falló antes de arrancar la app, la app se abre igual.
      if (!appStarted) await appRunner(const NoopCrashReporter());
    }
  }

  /// Opciones del SDK. Pública para poder verificarla en tests.
  static void configureOptions(
    SentryFlutterOptions options,
    CrashReportingConfig config,
  ) {
    options
      ..dsn = config.dsn
      ..environment = config.environment
      // Sin IP, correo ni nombre de usuario por defecto.
      ..sendDefaultPii = false
      // Sin capturas de pantalla ni jerarquía de vistas: pueden mostrar datos
      // del cliente o del piletero.
      ..attachScreenshot = false
      ..attachViewHierarchy = false
      // El texto de los botones tocados puede traer nombres.
      ..enableUserInteractionBreadcrumbs = false
      // Solo errores y caídas: sin trazas de rendimiento.
      ..tracesSampleRate = null;
    // Última barrera de datos personales: todo evento y breadcrumb pasa por acá.
    options.beforeSend = (event, hint) => CrashScrubber.scrubEvent(event);
    options.beforeBreadcrumb = (breadcrumb, hint) =>
        breadcrumb == null ? null : CrashScrubber.scrubBreadcrumb(breadcrumb);
  }

  @override
  bool get isEnabled => Sentry.isEnabled;

  @override
  void captureError(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    try {
      final safeCtx = <String, dynamic>{
        'message': CrashScrubber.scrubText(message),
        if (ctx != null) ...CrashScrubber.scrubMap(ctx),
      };
      Future<void> withContext(Scope scope) =>
          scope.setContexts('log', safeCtx);

      if (exception != null) {
        unawaited(
          Sentry.captureException(
            exception,
            stackTrace: stackTrace,
            withScope: withContext,
          ).catchError((_) => const SentryId.empty()),
        );
      } else {
        unawaited(
          Sentry.captureMessage(
            CrashScrubber.scrubText(message),
            level: SentryLevel.error,
            withScope: withContext,
          ).catchError((_) => const SentryId.empty()),
        );
      }
    } catch (_) {
      // Reportar un error nunca puede causar otro.
    }
  }

  @override
  void captureMeasurement(String name, {Map<String, dynamic>? ctx}) {
    try {
      final safeCtx = <String, dynamic>{
        'medicion': name,
        if (ctx != null) ...CrashScrubber.scrubMap(ctx),
      };
      unawaited(
        Sentry.captureMessage(
          'Medición: ${CrashScrubber.scrubText(name)}',
          level: SentryLevel.info,
          withScope: (scope) {
            scope.setTag('medicion', name);
            return scope.setContexts('medicion', safeCtx);
          },
        ).catchError((_) => const SentryId.empty()),
      );
    } catch (_) {
      // Medir nunca puede causar un error.
    }
  }

  @override
  void identifyUser(String userId) {
    try {
      Sentry.configureScope((scope) => scope.setUser(SentryUser(id: userId)));
    } catch (_) {
      // El reporter no puede reportar su propio fallo (no hay a dónde): se
      // ignora; el siguiente ingreso vuelve a asociar la cuenta.
    }
  }

  @override
  void clearUser() {
    try {
      Sentry.configureScope((scope) => scope.setUser(null));
    } catch (_) {
      // Igual que arriba: un fallo del SDK al limpiar la cuenta no se puede
      // reportar al mismo SDK.
    }
  }
}
