/// Da de baja el token de notificaciones de este teléfono en el servidor.
///
/// Va **antes** de cerrar la sesión: sin sesión el servidor no puede saber de
/// quién es el token y los avisos del piletero que se fue podrían llegar al
/// teléfono que ahora usa otro (SYNC-27, D-13).
abstract interface class PushTokenUnregistrar {
  /// `true` si el servidor confirmó la baja o no había token que dar de baja.
  /// `false` si no se pudo (por ejemplo, sin conexión). Nunca lanza.
  Future<bool> unregister();
}
