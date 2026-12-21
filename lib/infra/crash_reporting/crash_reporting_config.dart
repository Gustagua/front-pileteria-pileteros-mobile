/// Configuración del reporte de errores, resuelta al compilar.
///
/// El DSN es de la compilación (`--dart-define=SENTRY_DSN=...`): no va en el
/// repo, ni en un issue, ni en un comentario. Sin DSN la app no reporta y no
/// falla.
class CrashReportingConfig {
  const CrashReportingConfig({required this.dsn, required this.environment});

  /// Lee `SENTRY_DSN` del build y toma [environment] del entorno de la app
  /// (`local`, `staging` o `production`; el mismo que `GUSTAGUA_ENV`).
  factory CrashReportingConfig.fromBuild({required String environment}) {
    const dsn = String.fromEnvironment('SENTRY_DSN', defaultValue: '');
    return CrashReportingConfig(dsn: dsn.trim(), environment: environment);
  }

  /// DSN del proyecto de Sentry. Vacío = no reportar.
  final String dsn;

  /// Entorno que va en cada evento (develop/staging/production).
  final String environment;

  /// True si hay a dónde reportar.
  bool get isEnabled => dsn.isNotEmpty;
}
