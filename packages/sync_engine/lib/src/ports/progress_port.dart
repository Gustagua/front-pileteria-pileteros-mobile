import '../model/progress.dart';

/// Los avisos de avance: el motor publica, la pantalla y lo nativo leen.
///
/// Reglas del contrato:
/// - [updates] es un stream broadcast: cualquier cantidad de lectores.
/// - Al suscribirse, un lector recibe primero el último aviso (si hubo) y
///   después los nuevos, en orden.
/// - Un aviso igual al anterior no se vuelve a emitir.
/// - Después de [dispose] no se emite nada más y [publish] se ignora.
abstract interface class SyncProgressPort {
  /// El último aviso publicado, o `null` si todavía no hubo ninguno.
  SyncProgress? get latest;

  Stream<SyncProgress> get updates;

  /// Lo llama el motor.
  void publish(SyncProgress progress);

  /// Cierra los streams.
  void dispose();
}
