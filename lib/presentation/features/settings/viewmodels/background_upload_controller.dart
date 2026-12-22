// lib/presentation/features/settings/viewmodels/background_upload_controller.dart
//
// El ajuste «Subir en segundo plano» (solo Android, mobile#90). Lee y guarda
// `BackgroundUploadPreference`. El puente del motor con el servicio la lee en
// cada aviso de avance, así que un cambio rige solo, también a mitad de una
// subida.
//
// Reglas:
// - Un cambio a la vez: mientras se guarda, otro toque no hace nada (doble
//   toque) y el control queda deshabilitado. Pase lo que pase, al terminar
//   vuelve a habilitarse.
// - Si no se pudo guardar, el interruptor queda en lo que estaba guardado y se
//   avisa. Nunca muestra un estado que no es el guardado.
// - Si la app lo apaga sola con la pantalla abierta, el interruptor lo refleja
//   al instante.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../infra/sync/foreground/background_upload_preference.dart';

class BackgroundUploadController extends ChangeNotifier {
  BackgroundUploadController({
    required BackgroundUploadPreference preference,
    Stream<BackgroundUploadFailure>? fallbacks,
  }) : _preference = preference,
       _fallbacks = fallbacks;

  final BackgroundUploadPreference _preference;
  final Stream<BackgroundUploadFailure>? _fallbacks;

  StreamSubscription<BackgroundUploadFailure>? _sub;
  bool? _enabled;
  bool _loadFailed = false;
  bool _saving = false;
  bool _saveFailed = false;
  bool _turnedOffByApp = false;
  bool _started = false;
  bool _disposed = false;

  /// Lo guardado, o `null` mientras se lee (o si no se pudo leer).
  bool? get enabled => _enabled;

  /// No se pudo leer lo guardado: el ajuste no se puede cambiar.
  bool get loadFailed => _loadFailed;

  bool get isSaving => _saving;

  /// El último cambio no se pudo guardar.
  bool get saveFailed => _saveFailed;

  /// La app lo apagó sola y el piletero todavía no lo volvió a tocar.
  bool get turnedOffByApp => _turnedOffByApp && _enabled == false;

  /// Lee lo guardado y empieza a seguir los apagados automáticos. Se puede
  /// llamar más de una vez: solo lee de nuevo si la lectura anterior falló.
  Future<void> start() async {
    if (_disposed) return;
    if (!_started) {
      _started = true;
      _sub = _fallbacks?.listen(_onFallback);
    }
    if (_enabled != null) return;
    try {
      final value = await _preference.isEnabled();
      if (_disposed) return;
      _enabled = value;
      _loadFailed = false;
    } on Object {
      if (_disposed) return;
      _loadFailed = true;
    }
    notifyListeners();
  }

  void _onFallback(BackgroundUploadFailure _) {
    if (_disposed) return;
    // La preferencia ya quedó guardada en «sin segundo plano».
    _enabled = false;
    _loadFailed = false;
    _turnedOffByApp = true;
    notifyListeners();
  }

  /// El piletero tocó el interruptor. Devuelve `true` si quedó guardado.
  Future<bool> setEnabled(bool value) async {
    final current = _enabled;
    if (_disposed || _saving || current == null || current == value) {
      return false;
    }
    _saving = true;
    _saveFailed = false;
    notifyListeners();
    var saved = false;
    try {
      await _preference.setEnabled(value);
      saved = true;
      _enabled = value;
      _turnedOffByApp = false;
    } on Object {
      _saveFailed = true;
    } finally {
      _saving = false;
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
