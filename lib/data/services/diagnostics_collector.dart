import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../../domain/repositories/queue_repository.dart';

/// Recopila un snapshot del estado de la app para diagnostico remoto.
///
/// Incluye device, app version, estado de la sesion del SDK y stats de cola.
/// Se exporta junto con los reportes pendientes para que podamos diagnosticar
/// por que un piletero remoto no esta subiendo.
class DiagnosticsCollector {
  DiagnosticsCollector({
    required QueueRepository queueRepository,
  }) : _queueRepository = queueRepository;

  final QueueRepository _queueRepository;

  Future<Map<String, dynamic>> collect() async {
    final results = await Future.wait([
      _collectAppInfo(),
      _collectDeviceInfo(),
      _collectAuthInfo(),
      _collectQueueStats(),
    ]);

    return {
      'collected_at': DateTime.now().toIso8601String(),
      'app': results[0],
      'device': results[1],
      'auth': results[2],
      'queue_stats': results[3],
    };
  }

  Future<Map<String, dynamic>> _collectAppInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return {
        'name': info.appName,
        'package_name': info.packageName,
        'version': info.version,
        'build_number': info.buildNumber,
      };
    } catch (e) {
      return {'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> _collectDeviceInfo() async {
    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isIOS) {
        final ios = await plugin.iosInfo;
        return {
          'platform': 'ios',
          'model': ios.model,
          'model_identifier': ios.utsname.machine,
          'system_name': ios.systemName,
          'system_version': ios.systemVersion,
          'name': ios.name,
          'is_physical_device': ios.isPhysicalDevice,
          'locale': ios.utsname.nodename,
        };
      } else if (Platform.isAndroid) {
        final android = await plugin.androidInfo;
        return {
          'platform': 'android',
          'model': android.model,
          'manufacturer': android.manufacturer,
          'brand': android.brand,
          'android_version': android.version.release,
          'sdk_int': android.version.sdkInt,
          'is_physical_device': android.isPhysicalDevice,
        };
      } else {
        return {'platform': Platform.operatingSystem};
      }
    } catch (e) {
      return {'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> _collectAuthInfo() async {
    try {
      final session = Supabase.instance.client.auth.currentSession;
      final expiresAt = session?.expiresAt;
      final expiresAtUtc = expiresAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresAt * 1000, isUtc: true);
      return {
        'has_session': session != null,
        'access_token_expires_at': expiresAtUtc?.toIso8601String(),
        'access_token_expired': session?.isExpired,
        'user_id': session?.user.id,
      };
    } catch (e) {
      return {'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> _collectQueueStats() async {
    try {
      final result = await _queueRepository.getQueueStats();
      return result.when(
        success: (stats) => {
          for (final entry in stats.entries) entry.key.name: entry.value,
        },
        failure: (err) => {'error': err.message},
      );
    } catch (e) {
      return {'error': e.toString()};
    }
  }
}
