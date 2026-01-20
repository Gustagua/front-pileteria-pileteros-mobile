/// Configuración de entorno para GPG Mobile.
///
/// Define las URLs y keys según el entorno de ejecución.
enum Environment {
  /// Desarrollo local con Docker
  local,

  /// Staging para pruebas
  staging,

  /// Producción
  production,
}

/// Configuración de Supabase por entorno.
class EnvironmentConfig {
  const EnvironmentConfig._();

  /// Entorno actual - cambiar según necesidad
  static const Environment current = Environment.local;

  /// URL de la API de Supabase
  static String get supabaseUrl {
    return switch (current) {
      // Para Android emulator: usar 10.0.2.2 en vez de localhost
      // Para dispositivo físico: usar IP de la máquina host
      Environment.local => 'http://10.0.2.2:8000',
      Environment.staging => 'https://staging.supabase.gustagua.com',
      Environment.production => 'https://api.supabase.gustagua.com',
    };
  }

  /// URL alternativa para localhost directo (Chrome/web)
  static const String localUrlWeb = 'http://localhost:8000';

  /// URL para conexión desde dispositivo físico en red local
  /// Reemplazar con la IP de tu máquina
  static const String localUrlDevice = 'http://192.168.1.X:8000';

  /// Anon Key de Supabase (pública, segura para incluir en el código)
  static String get supabaseAnonKey {
    return switch (current) {
      Environment.local => 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNzY4NzgzMzAzLCJleHAiOjIwODQxNDMzMDN9.4VruTsNquBvVMe5MTL8P8pJxebKZziQiCQqJSYK9oHc',
      Environment.staging => 'YOUR_STAGING_ANON_KEY',
      Environment.production => 'YOUR_PRODUCTION_ANON_KEY',
    };
  }

  /// Service Role Key (NUNCA incluir en código de producción)
  /// Solo para debugging local
  static String get serviceRoleKey {
    if (current != Environment.local) {
      throw StateError('Service role key solo disponible en local');
    }
    return 'REDACTED_SERVICE_ROLE_KEY';
  }

  /// Si estamos en modo debug
  static bool get isDebug => current == Environment.local;

  /// Dashboard URL para debugging
  static String get dashboardUrl {
    return switch (current) {
      Environment.local => 'http://localhost:8000',
      Environment.staging => 'https://staging.supabase.gustagua.com',
      Environment.production => 'https://supabase.gustagua.com',
    };
  }
}
