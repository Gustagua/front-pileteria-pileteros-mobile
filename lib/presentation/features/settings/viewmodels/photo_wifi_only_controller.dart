// lib/presentation/features/settings/viewmodels/photo_wifi_only_controller.dart
//
// El ajuste «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40). Lee y guarda la
// preferencia, avisa al motor cuando cambia y sigue sus avisos de avance para
// decir cuántos MB de fotos esperan el Wi-Fi.
//
// Reglas:
// - Un cambio a la vez: mientras se guarda, otro toque no hace nada (doble
//   toque) y el control queda deshabilitado. Pase lo que pase, al terminar
//   vuelve a habilitarse.
// - Si no se pudo guardar, el interruptor vuelve a lo que estaba y se avisa.
//   Nunca queda en un estado que no es el guardado.
// - Avisar al motor es secundario: si falla, la preferencia ya está guardada y
//   rige desde el próximo ciclo; no se le muestra un error al piletero.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sync_engine/sync_engine.dart';

import '../../../../infra/sync/photo_policy/photo_upload_preference.dart';

class PhotoWifiOnlyController extends ChangeNotifier {
  PhotoWifiOnlyController({
    required PhotoUploadPreference preference,
    required VoidCallback onChanged,
    SyncProgressPort? progress,
  }) : _preference = preference,
       _onChanged = onChanged,
       _progressPort = progress,
       _progress = progress?.latest ?? const SyncProgress();

  final PhotoUploadPreference _preference;
  final VoidCallback _onChanged;
  final SyncProgressPort? _progressPort;

  StreamSubscription<SyncProgress>? _sub;
  SyncProgress _progress;
  bool? _wifiOnly;
  bool _loadFailed = false;
  bool _saving = false;
  bool _saveFailed = false;
  bool _started = false;
  bool _disposed = false;

  /// Lo guardado, o `null` mientras se lee (o si no se pudo leer).
  bool? get wifiOnly => _wifiOnly;

  /// No se pudo leer lo guardado: el ajuste no se puede cambiar.
  bool get loadFailed => _loadFailed;

  bool get isSaving => _saving;

  /// El último cambio no se pudo guardar.
  bool get saveFailed => _saveFailed;

  /// Las fotos pendientes esperan el Wi-Fi ahora mismo.
  bool get photosWaiting => _wifiOnly == true && _progress.photosWaitForWifi;

  /// Lo que pesan las fotos que esperan.
  int get waitingBytes => _progress.pendingBytes;

  /// Lee lo guardado y empieza a seguir al motor. Se puede llamar más de una
  /// vez: solo lee de nuevo si la lectura anterior falló.
  Future<void> start() async {
    if (_disposed) return;
    if (!_started) {
      _started = true;
      _sub = _progressPort?.updates.listen(_onProgress);
    }
    if (_wifiOnly != null) return;
    try {
      final value = await _preference.isWifiOnly();
      if (_disposed) return;
      _wifiOnly = value;
      _loadFailed = false;
    } on Object {
      if (_disposed) return;
      _loadFailed = true;
    }
    notifyListeners();
  }

  void _onProgress(SyncProgress progress) {
    if (_disposed) return;
    _progress = progress;
    notifyListeners();
  }

  /// El piletero tocó el interruptor. Devuelve `true` si quedó guardado.
  Future<bool> setWifiOnly(bool value) async {
    final current = _wifiOnly;
    if (_disposed || _saving || current == null || current == value) {
      return false;
    }
    _saving = true;
    _saveFailed = false;
    notifyListeners();
    var saved = false;
    try {
      await _preference.setWifiOnly(value);
      saved = true;
      _wifiOnly = value;
    } on Object {
      _saveFailed = true;
    } finally {
      _saving = false;
    }
    if (saved) {
      try {
        _onChanged();
      } on Object {
        // La preferencia ya quedó guardada: rige desde el próximo ciclo.
      }
    }
    if (!_disposed) notifyListeners();
    return saved;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    _sub = null;
    super.dispose();
  }
}
