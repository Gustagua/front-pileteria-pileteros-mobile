import 'dart:io' show Platform;

import 'package:device_info_plus/device_info_plus.dart';
import 'package:hive/hive.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../domain/repositories/queue_repository.dart';
import '../../infra/storage/worker_auth_storage.dart';

/// Clave en el config box donde el worker registra el timestamp de su
/// ultimo run exitoso. Permite distinguir "worker nunca corrio en 9 dias"
/// vs "worker corrio pero fallo".
const String kLastSuccessfulWorkerRunAtKey = 'last_successful_worker_run_at';

/// Recopila un snapshot del estado de la app para diagnostico remoto.
///
/// Incluye device, app version, estado de auth del worker, stats de cola
/// y timestamp del ultimo run exitoso. Se exporta junto con los reportes
/// pendientes para que podamos diagnosticar por que un piletero remoto
/// no esta subiendo.
class DiagnosticsCollector {
  DiagnosticsCollector({
    required QueueRepository queueRepository,
    required Box<dynamic> configBox,
  })  : _queueRepository = queueRepository,
        _configBox = configBox;

  final QueueRepository _queueRepository;
  final Box<dynamic> _configBox;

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
      'sync_state': _collectSyncState(),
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
      final workerToken = await WorkerAuthStorage.getWorkerToken();
      final creds = await WorkerAuthStorage.getCredentials();
      return {
        'has_worker_token': workerToken != null,
        'worker_token_expires_at': workerToken?.expiresAt.toIso8601String(),
        'worker_token_expired': workerToken?.isExpired,
        'has_credentials': creds != null,
        'access_token_expires_at': creds?.expiresAt?.toIso8601String(),
        'access_token_expired': creds?.isExpired,
        'user_id': creds?.userId,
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

  Map<String, dynamic> _collectSyncState() {
    try {
      final lastRun = _configBox.get(kLastSuccessfulWorkerRunAtKey) as String?;
      return {
        'last_successful_worker_run_at': lastRun,
        if (lastRun != null)
          'minutes_since_last_run': DateTime.now()
              .difference(DateTime.parse(lastRun))
              .inMinutes,
      };
    } catch (e) {
      return {'error': e.toString()};
    }
  }
}
