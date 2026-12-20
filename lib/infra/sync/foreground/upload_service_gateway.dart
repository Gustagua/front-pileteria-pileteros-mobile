// lib/infra/sync/foreground/upload_service_gateway.dart
//
// Puerto entre la API Dart del servicio en primer plano y la plataforma. En
// Android lo cumple [PluginUploadServiceGateway]; en las pruebas, un doble.

import 'upload_progress.dart';

/// Operaciones nativas del servicio. Cualquiera puede lanzar una excepción
/// (el sistema no deja iniciar el servicio, por ejemplo): quien lo usa la
/// atrapa y sigue sin servicio.
abstract interface class UploadServiceGateway {
  /// Inicia el servicio con su notificación.
  Future<void> start(UploadNotificationContent content);

  /// Cambia el texto y la barra de la notificación del servicio vivo.
  Future<void> update(UploadNotificationContent content);

  /// Detiene el servicio y quita la notificación. Es idempotente.
  Future<void> stop();
}

/// Para iOS y otras plataformas: no hay servicio que iniciar.
class NoopUploadServiceGateway implements UploadServiceGateway {
  const NoopUploadServiceGateway();

  @override
  Future<void> start(UploadNotificationContent content) async {}

  @override
  Future<void> update(UploadNotificationContent content) async {}

  @override
  Future<void> stop() async {}
}
