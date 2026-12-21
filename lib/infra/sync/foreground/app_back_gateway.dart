// lib/infra/sync/foreground/app_back_gateway.dart
//
// Dejar la app en segundo plano (sin cerrarla) desde Atrás en la pantalla
// principal, para que la subida siga con el servicio en primer plano. Lo hace
// `MainActivity.moveTaskToBack`; en las demás plataformas no hay nada que hacer.

import 'dart:io' show Platform;

import 'package:flutter/services.dart';

abstract interface class AppBackGateway {
  /// Manda la app a segundo plano. Devuelve true si el sistema lo hizo.
  /// Nunca lanza: si no se puede, devuelve false y quien llama cierra la app
  /// como siempre.
  Future<bool> moveToBackground();
}

class PluginAppBackGateway implements AppBackGateway {
  const PluginAppBackGateway();

  /// Mismo valor que `MainActivity.CHANNEL` del lado nativo.
  static const MethodChannel channel = MethodChannel(
    'com.gustagua.gpg/app_back',
  );

  @override
  Future<bool> moveToBackground() async {
    if (!Platform.isAndroid) return false;
    try {
      return await channel.invokeMethod<bool>('moveToBackground') ?? false;
    } on Object {
      return false;
    }
  }
}
