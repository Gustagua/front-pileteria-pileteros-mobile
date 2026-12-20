// lib/infra/sync/background_grace/background_grace_gateway.dart
//
// Puerto entre la API Dart de la prórroga de iOS y la plataforma. En iOS lo
// cumple [MethodChannelBackgroundGraceGateway]; en las pruebas, un doble.

import 'pending_photos_notice.dart';

/// Lo que el lado nativo le avisa a Dart sobre la prórroga en curso.
enum BackgroundGraceSignal {
  /// Faltan unos segundos para que venza: es la hora de cortar limpio y dejar
  /// el trabajo pendiente.
  ending,

  /// Venció. El nativo ya la cerró (y mostró el aviso si había fotos) sin
  /// esperar a Dart.
  expired,
}

/// Operaciones nativas de la prórroga. Cualquiera puede lanzar una excepción:
/// quien lo usa la atrapa y sigue sin prórroga.
abstract interface class BackgroundGraceGateway {
  /// Pide la prórroga al sistema. Devuelve false si el sistema no la da.
  /// Si ya hay una en curso, solo actualiza el aviso y devuelve true.
  Future<bool> begin(PendingPhotosNotice notice);

  /// Cambia el aviso que el nativo mostrará si la prórroga vence. No muestra
  /// nada por sí solo.
  Future<void> updateNotice(PendingPhotosNotice notice);

  /// Suelta la prórroga. Si [notice] tiene fotos pendientes y la app sigue
  /// fuera de pantalla, el nativo muestra el aviso (una vez por salida).
  /// Es idempotente.
  Future<void> end(PendingPhotosNotice notice);

  /// Avisos del nativo (cuenta regresiva y vencimiento).
  Stream<BackgroundGraceSignal> get signals;
}

/// Para Android y otras plataformas: no hay prórroga que pedir.
class NoopBackgroundGraceGateway implements BackgroundGraceGateway {
  const NoopBackgroundGraceGateway();

  @override
  Future<bool> begin(PendingPhotosNotice notice) async => false;

  @override
  Future<void> updateNotice(PendingPhotosNotice notice) async {}

  @override
  Future<void> end(PendingPhotosNotice notice) async {}

  @override
  Stream<BackgroundGraceSignal> get signals =>
      const Stream<BackgroundGraceSignal>.empty();
}
