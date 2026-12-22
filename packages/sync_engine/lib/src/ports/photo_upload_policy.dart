/// Qué dice la política de subida de fotos en este momento.
enum PhotoUploadVerdict {
  /// Las fotos pueden salir.
  allowed,

  /// Las fotos esperan el Wi-Fi: el piletero eligió «Subir fotos solo con
  /// Wi-Fi» y la red de ahora no lo es (datos móviles, sin red o ilegible).
  waitForWifi,
}

/// Decide si el carril de fotos puede salir ahora (SYNC-33, «Subir fotos solo
/// con Wi-Fi»).
///
/// Afecta **solo** al carril de fotos: los datos del reporte y las visitas
/// salen siempre, con la red que haya. El motor la consulta cada vez que va a
/// tomar una foto y al contar lo pendiente para el aviso; no guarda la
/// respuesta, así un cambio de red o de preferencia vale desde la foto
/// siguiente.
///
/// Reglas del contrato:
/// - Nunca lanza por algo esperable. Si lanza, el motor deja las fotos
///   esperando ([PhotoUploadVerdict.waitForWifi]) e informa el error por
///   `onError`: ante la duda no se gastan datos que el piletero pidió no
///   gastar. Los datos del reporte no se ven afectados.
/// - No cambia el estado de ningún trabajo: una foto que espera sigue
///   `pending`, con sus intentos y su error intactos.
abstract interface class PhotoUploadPolicy {
  Future<PhotoUploadVerdict> check();
}

/// Sin restricción: las fotos salen con cualquier red. Es la política por
/// defecto del motor y la que tiene el piletero sin tocar nada en Ajustes.
final class AlwaysUploadPhotos implements PhotoUploadPolicy {
  const AlwaysUploadPhotos();

  @override
  Future<PhotoUploadVerdict> check() async => PhotoUploadVerdict.allowed;
}
