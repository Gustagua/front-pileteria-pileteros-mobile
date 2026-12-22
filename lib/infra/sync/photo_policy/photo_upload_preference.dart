// lib/infra/sync/photo_policy/photo_upload_preference.dart
//
// La preferencia «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40). Decisión
// de Cristian (18/12/2026, «Fotos Wi-Fi»): por defecto las fotos suben con
// cualquier red; en Ajustes hay «Subir fotos solo con Wi-Fi». Afecta solo a las
// fotos: los reportes y las visitas salen siempre.
//
// Es del teléfono, no del usuario: depende del plan de datos del aparato.

import 'package:shared_preferences/shared_preferences.dart';

abstract interface class PhotoUploadPreference {
  /// `true` si las fotos esperan el Wi-Fi. Por defecto, no.
  Future<bool> isWifiOnly();

  /// Lo elige el piletero. Si no se pudo guardar, lanza: quien llama no da el
  /// cambio por hecho.
  Future<void> setWifiOnly(bool value);
}

class SharedPrefsPhotoUploadPreference implements PhotoUploadPreference {
  const SharedPrefsPhotoUploadPreference();

  static const String wifiOnlyKey = 'sync_photos_wifi_only';

  @override
  Future<bool> isWifiOnly() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(wifiOnlyKey) ?? false;
  }

  @override
  Future<void> setWifiOnly(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setBool(wifiOnlyKey, value);
    if (!saved) {
      throw StateError('No se pudo guardar la preferencia de fotos');
    }
  }
}
