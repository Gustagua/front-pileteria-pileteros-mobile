// lib/infra/sync/foreground/app_upload_foreground_service.dart
//
// La instancia única del servicio en primer plano de la app: en Android usa el
// servicio nativo; en las demás plataformas no hace nada.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import 'plugin_upload_service_gateway.dart';
import 'upload_foreground_service.dart';
import 'upload_service_gateway.dart';

class AppUploadForegroundService {
  AppUploadForegroundService._();

  static UploadForegroundService? _instance;

  /// La primera llamada fija el [logger]; las siguientes lo ignoran.
  static UploadForegroundService instance({
    LoggerPort logger = const NullLogger(),
  }) => _instance ??= UploadForegroundService(
    gateway: Platform.isAndroid
        ? PluginUploadServiceGateway()
        : const NoopUploadServiceGateway(),
    logger: logger,
  );

  @visibleForTesting
  static void reset() => _instance = null;
}
