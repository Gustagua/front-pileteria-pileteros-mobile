// lib/infra/notifications/notification_permission_adapters.dart
//
// Adaptadores reales de [NotificationPermissionPrompt]: permission_handler y
// shared_preferences.

import 'dart:io' show Platform;

import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_permission_prompt.dart';

class PermissionHandlerNotificationGateway
    implements NotificationPermissionGateway {
  const PermissionHandlerNotificationGateway();

  @override
  Future<bool> isGranted() async {
    // Antes de Android 13 y en iOS no hay nada que pedir para este aviso.
    if (!Platform.isAndroid) return true;
    return Permission.notification.isGranted;
  }

  @override
  Future<bool> request() async {
    if (!Platform.isAndroid) return true;
    return (await Permission.notification.request()).isGranted;
  }
}

class SharedPrefsNotificationPermissionMemory
    implements NotificationPermissionMemory {
  const SharedPrefsNotificationPermissionMemory();

  static const String key = 'notification_permission_asked_v1';

  @override
  Future<bool> wasAsked() async =>
      (await SharedPreferences.getInstance()).getBool(key) ?? false;

  @override
  Future<void> markAsked() async =>
      (await SharedPreferences.getInstance()).setBool(key, true);
}
