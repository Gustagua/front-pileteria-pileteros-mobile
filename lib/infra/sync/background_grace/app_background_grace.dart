// lib/infra/sync/background_grace/app_background_grace.dart
//
// La instancia única de la prórroga de la app: en iOS usa el código nativo; en
// las demás plataformas no hace nada.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import 'background_grace.dart';
import 'background_grace_gateway.dart';
import 'method_channel_background_grace_gateway.dart';

class AppBackgroundGrace {
  AppBackgroundGrace._();

  static BackgroundGrace? _instance;

  /// La primera llamada fija el [logger]; las siguientes lo ignoran.
  static BackgroundGrace instance({LoggerPort logger = const NullLogger()}) =>
      _instance ??= BackgroundGrace(
        gateway: Platform.isIOS
            ? MethodChannelBackgroundGraceGateway()
            : const NoopBackgroundGraceGateway(),
        logger: logger,
      );

  @visibleForTesting
  static void reset() => _instance = null;
}
