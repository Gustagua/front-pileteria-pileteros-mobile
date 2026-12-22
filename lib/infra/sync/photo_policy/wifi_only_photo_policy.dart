// lib/infra/sync/photo_policy/wifi_only_photo_policy.dart
//
// La política de fotos del motor (SYNC-33, mobile#40): con «Subir fotos solo
// con Wi-Fi» activo, el carril de fotos solo sale por Wi-Fi.
//
// «Solo con Wi-Fi» es literal: sin red, datos móviles y cualquier otra red
// (cable, una VPN sola, que no se sabe sobre qué viaja) dejan las fotos
// esperando. Es lo que cuida el plan de datos del piletero; si la red no se
// puede leer, tampoco se arriesga. Los datos del reporte no pasan por acá.

import 'package:sync_engine/sync_engine.dart';

import 'photo_upload_preference.dart';

final class WifiOnlyPhotoPolicy implements PhotoUploadPolicy {
  const WifiOnlyPhotoPolicy({
    required PhotoUploadPreference preference,
    required ConnectivityPort connectivity,
  }) : _preference = preference,
       _connectivity = connectivity;

  final PhotoUploadPreference _preference;
  final ConnectivityPort _connectivity;

  @override
  Future<PhotoUploadVerdict> check() async {
    if (!await _preference.isWifiOnly()) return PhotoUploadVerdict.allowed;
    final kind = await _connectivity.check();
    return kind == NetworkKind.wifi
        ? PhotoUploadVerdict.allowed
        : PhotoUploadVerdict.waitForWifi;
  }
}
