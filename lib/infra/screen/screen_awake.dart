// lib/infra/screen/screen_awake.dart
//
// Mantener la pantalla encendida mientras el piletero mira la pantalla
// «Sincronización» (M-38b, SYNC-31, sync-mobile.md §5.11): en iOS la subida
// solo corre con la app a la vista y un bloqueo automático la frenaría.
//
// Son unas líneas nativas, no un plugin (§5.14): Android pone
// `FLAG_KEEP_SCREEN_ON` en la ventana (`MainActivity.kt`) e iOS apaga el
// temporizador de inactividad (`AppDelegate.swift`). Canal:
// `com.gustagua.gpg/keep_screen_on`, mismo valor en los dos lados.

import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

/// Lo que hace la plataforma. Cualquiera puede lanzar: [ScreenAwake] lo atrapa.
abstract interface class ScreenAwakeGateway {
  Future<void> setKeepOn(bool keepOn);
}

class MethodChannelScreenAwakeGateway implements ScreenAwakeGateway {
  const MethodChannelScreenAwakeGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  /// Mismo valor que `MainActivity.KEEP_SCREEN_ON_CHANNEL` y que el canal de
  /// `AppDelegate.swift`.
  static const String channelName = 'com.gustagua.gpg/keep_screen_on';

  final MethodChannel _channel;

  @override
  Future<void> setKeepOn(bool keepOn) =>
      _channel.invokeMethod<void>(keepOn ? 'enable' : 'disable');
}

/// Un pedido de pantalla encendida. Soltarlo dos veces es lo mismo que una.
final class ScreenAwakeLease {
  ScreenAwakeLease._(this._owner);

  final ScreenAwake _owner;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _owner._release();
  }
}

/// Lleva la cuenta de quién pide la pantalla encendida: se enciende con el
/// primer pedido y se apaga cuando se soltó el último. Dos pantallas que la
/// piden a la vez no se pisan, y una que se va no apaga la de la otra.
///
/// Nunca lanza: si la plataforma no puede, la pantalla se apaga sola como
/// siempre y el motivo queda en el log.
class ScreenAwake {
  ScreenAwake({
    required ScreenAwakeGateway gateway,
    LoggerPort logger = const NullLogger(),
  }) : _gateway = gateway,
       _logger = logger;

  final ScreenAwakeGateway _gateway;
  final LoggerPort _logger;

  int _holders = 0;
  bool _applied = false;

  /// Las órdenes a la plataforma van de a una y en orden: pedir y soltar
  /// seguido no deja la pantalla en el estado equivocado.
  Future<void> _tail = Future<void>.value();

  /// true si hay al menos un pedido sin soltar.
  bool get isRequested => _holders > 0;

  /// Pide la pantalla encendida hasta que se suelte el pedido devuelto.
  ScreenAwakeLease acquire() {
    _holders++;
    unawaited(_apply());
    return ScreenAwakeLease._(this);
  }

  void _release() {
    if (_holders > 0) _holders--;
    unawaited(_apply());
  }

  /// Espera a que la plataforma haya recibido lo último que se pidió.
  Future<void> get settled => _tail;

  Future<void> _apply() {
    final next = _tail.then((_) async {
      final want = _holders > 0;
      if (want == _applied) return;
      try {
        await _gateway.setKeepOn(want);
        _applied = want;
      } on Object catch (error) {
        _logger.warn(
          'No se pudo ${want ? 'mantener' : 'dejar de mantener'} la pantalla '
          'encendida',
          ctx: {'event': 'screen_awake_failed', 'error': error.toString()},
        );
      }
    });
    _tail = next;
    return next;
  }

  static ScreenAwake? _instance;

  /// La instancia única de la app. La primera llamada fija el [logger].
  static ScreenAwake instance({LoggerPort logger = const NullLogger()}) =>
      _instance ??= ScreenAwake(
        gateway: const MethodChannelScreenAwakeGateway(),
        logger: logger,
      );

  @visibleForTesting
  static void useForTesting(ScreenAwake? awake) => _instance = awake;
}
