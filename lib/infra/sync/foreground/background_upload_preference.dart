// lib/infra/sync/foreground/background_upload_preference.dart
//
// Si la subida en Android usa el servicio en primer plano («segundo plano») o
// va «sin segundo plano» (solo con la app abierta). Decisión de Cristian
// (21/12/2026, «Prueba Android»): es configurable, por defecto con segundo
// plano, y si el servicio da errores la app lo apaga sola y vuelve a lo seguro.
//
// Acá vive solo la preferencia y la marca del aviso. El ajuste que la muestra
// y la cambia es de mobile#90.

import 'package:shared_preferences/shared_preferences.dart';

/// Por qué la app apagó sola la subida en segundo plano.
enum BackgroundUploadFailure {
  /// El sistema no dejó iniciar el servicio varias veces seguidas.
  startRefused,

  /// El servicio se cortó solo, sin avance, varias veces seguidas.
  cutOff,
}

abstract interface class BackgroundUploadPreference {
  /// true si la subida usa el servicio en primer plano. Por defecto, sí.
  Future<bool> isEnabled();

  /// Lo elige el piletero (ajuste de #90). Volver a encenderlo borra el aviso
  /// de un apagado anterior.
  Future<void> setEnabled(bool enabled);

  /// La app lo apaga sola por [reason] y deja pendiente el aviso al piletero.
  Future<void> disableAfterFailure(BackgroundUploadFailure reason);

  /// Devuelve el motivo del último apagado automático que el piletero todavía
  /// no vio (y lo borra), o null si no hay ninguno.
  Future<BackgroundUploadFailure?> takePendingNotice();
}

class SharedPrefsBackgroundUploadPreference
    implements BackgroundUploadPreference {
  const SharedPrefsBackgroundUploadPreference();

  static const String enabledKey = 'sync_background_upload_enabled';
  static const String noticeKey = 'sync_background_upload_notice';

  @override
  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(enabledKey) ?? true;
  }

  @override
  Future<void> setEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, enabled);
    if (enabled) await prefs.remove(noticeKey);
  }

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(enabledKey, false);
    await prefs.setString(noticeKey, reason.name);
  }

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(noticeKey);
    if (raw == null) return null;
    await prefs.remove(noticeKey);
    for (final reason in BackgroundUploadFailure.values) {
      if (reason.name == raw) return reason;
    }
    return null;
  }
}
