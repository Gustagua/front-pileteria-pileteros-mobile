// test/infra/sync/sin_cola_vieja_test.dart
//
// SYNC-40 (mobile#44): lo retirado no vuelve. Guardas de que la app no tiene
// más cola vieja, ni procesadores, ni tarea de fondo del sistema (Workmanager),
// ni credenciales prestadas a un worker; y pruebas de lo que quedó en su lugar
// (el pedido de ciclos al motor y el borrado de las credenciales del worker).
//
// Las guardas leen el código fuente y los archivos nativos: el
// ServiceLocator y el AppDelegate no se arman en tests.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/legacy_worker_auth_purge.dart';
import 'package:gpg/infra/sync/sync_requester.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:hive_ce/hive.dart';

String _source(String path) => File(path).readAsStringSync();

/// El código sin comentarios de línea ni de documentación.
String _code(String path) => _source(
  path,
).split('\n').where((line) => !line.trimLeft().startsWith('//')).join('\n');

Iterable<File> _dartFiles(String root) => Directory(root)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));

/// Lo que se borró: nada en `lib/` puede nombrarlo.
final _retired = RegExp(
  r'BackgroundSyncService|BackgroundSyncConfig|ImmediateSyncScheduler|'
  r'QueueOrchestrator|BaseQueueProcessor|QueueRetryPolicy|ReportProcessor|'
  r'VisitaProcessor|AddProductProcessor|StockUsageProcessor|'
  r'NotificationProcessor|ImageUploader|SignedUploadImageRepository|'
  r'R2ImageUploadRepository|SupabaseStorageImageUploadRepository|'
  r'WorkerSupabaseClient|WorkerAuthStorage|WorkerTokenClient|WorkerLogger|'
  r'QueueRepositoryImpl|QueuedNotificationRepository|QueueLocalDataSource|'
  r'QueueItemModel|ReportQueueItem|VisitaQueueItem|AddProductQueueItem|'
  r'StockUsageQueueItem|NotificationRetryItem|HiveConfig\b|SyncStateBus|'
  r'GetQueueStatsUseCase|RetryQueueItemUseCase|FullSyncUseCase|'
  r'UploadRetryPolicy|WorkmanagerIds|SyncTrigger\b|handOffSessionToWorker',
);

void main() {
  group('lo retirado no vuelve', () {
    test('ningún archivo de lib/ nombra las clases borradas', () {
      // Solo `lib/`: otras guardas de `test/` nombran estas clases para
      // asegurarse de que no vuelvan (y un import roto lo ve el análisis).
      final offenders = <String>[
        for (final file in _dartFiles('lib'))
          if (_retired.hasMatch(_code(file.path))) file.path,
      ];
      expect(offenders, isEmpty);
    });

    test('las carpetas de las colas y del worker ya no existen', () {
      expect(Directory('lib/infra/sync/queue').existsSync(), isFalse);
      expect(Directory('lib/infra/sync/queue_worker').existsSync(), isFalse);
      expect(
        File('lib/infra/sync/background_sync_service.dart').existsSync(),
        isFalse,
      );
      expect(
        File('lib/infra/storage/worker_auth_storage.dart').existsSync(),
        isFalse,
      );
      expect(
        File('lib/infra/storage/worker_supabase_client.dart').existsSync(),
        isFalse,
      );
    });

    test('nadie abre ni nombra los boxes de las colas viejas', () {
      final offenders = <String>[];
      for (final file in _dartFiles('lib')) {
        final code = _code(file.path);
        if (RegExp(
          r'report_queue_box|report_queue_modular_box|visita_queue_box|'
          r'add_product_queue_box|stock_usage_queue_box|'
          r'notification_retry_queue_box|signed_queue|HiveBoxes\.(queue|'
          r'reportQueue|visitaQueue|addProductQueue|stockUsageQueue|'
          r'notificationRetryQueue)',
        ).hasMatch(code)) {
          offenders.add(file.path);
        }
      }
      expect(offenders, isEmpty);
    });

    test('la app ya no depende de Workmanager', () {
      final offenders = <String>[];
      for (final file in _dartFiles('lib')) {
        if (_code(file.path).contains('package:workmanager')) {
          offenders.add(file.path);
        }
      }
      expect(offenders, isEmpty);
      expect(_source('pubspec.yaml'), isNot(contains('workmanager')));
    });

    test('el arranque no programa ni cancela tareas de fondo', () {
      final init = _code('lib/infra/bootstrap/app_initialization_service.dart');
      expect(init, isNot(contains('Workmanager')));
      expect(init, isNot(contains('retireLegacyTasks')));
    });
  });

  group('lo nativo: sin registros de Workmanager', () {
    test('iOS: sin modos de fondo fetch/processing ni identificadores', () {
      final plist = _source('ios/Runner/Info.plist');

      expect(plist, isNot(contains('<string>fetch</string>')));
      expect(plist, isNot(contains('<string>processing</string>')));
      expect(plist, isNot(contains('BGTaskSchedulerPermittedIdentifiers')));
      expect(plist, isNot(contains('com.gustagua.gpg.reportUpload')));
      // Lo que no se toca: las notificaciones push.
      expect(plist, contains('<string>remote-notification</string>'));
    });

    test('iOS: el AppDelegate no registra Workmanager ni pide background fetch',
        () {
      final delegate = _code('ios/Runner/AppDelegate.swift');

      expect(delegate, isNot(contains('workmanager')));
      expect(delegate, isNot(contains('Workmanager')));
      expect(delegate, isNot(contains('setMinimumBackgroundFetchInterval')));
      expect(delegate, isNot(contains('BGTaskScheduler')));
      // Lo que no se toca: la prórroga al salir y las notificaciones.
      expect(delegate, contains('BackgroundGrace('));
      expect(delegate, contains('Messaging.messaging()'));
    });

    test('iOS: el Podfile.lock no trae el pod de Workmanager', () {
      expect(_source('ios/Podfile.lock'), isNot(contains('workmanager')));
    });

    test('Android: sin el servicio de WorkManager ni el permiso de alarmas '
        'exactas', () {
      final manifest = _source('android/app/src/main/AndroidManifest.xml');

      expect(manifest, isNot(contains('androidx.work')));
      expect(manifest, isNot(contains('SCHEDULE_EXACT_ALARM')));
      // Lo que no se toca: el servicio de la subida (#69) y sus permisos.
      expect(
        manifest,
        contains('com.dexterous.flutterlocalnotifications.ForegroundService'),
      );
      expect(manifest, contains('FOREGROUND_SERVICE_DATA_SYNC'));
      expect(manifest, contains('POST_NOTIFICATIONS'));
    });

    test('Android: sin reglas de ProGuard para WorkManager', () {
      expect(
        _source('android/app/proguard-rules.pro'),
        isNot(contains('androidx.work')),
      );
    });
  });

  group('SyncRequester (lo que quedó de BackgroundSyncService)', () {
    test('«Sincronizar ahora» pide un ciclo manual', () async {
      var manual = 0;
      var enqueued = 0;
      final requester = SyncRequester(
        logger: const NullLogger(),
        requestSync: () async => manual++,
        requestEnqueuedSync: () async => enqueued++,
      );

      await requester.scheduleImmediateSync();

      expect(manual, 1);
      expect(enqueued, 0);
    });

    test('«se encoló algo» pide un ciclo que respeta las esperas, no el '
        'manual', () async {
      var manual = 0;
      var enqueued = 0;
      final requester = SyncRequester(
        logger: const NullLogger(),
        requestSync: () async => manual++,
        requestEnqueuedSync: () async => enqueued++,
      );

      await requester.notifyJobEnqueued();

      expect(manual, 0);
      expect(enqueued, 1);
    });

    test('si el motor falla, el pedido no lanza y queda en el log', () async {
      final log = _RecordingLogger();
      final requester = SyncRequester(
        logger: log,
        requestSync: () async => throw StateError('motor caído'),
        requestEnqueuedSync: () async => throw StateError('motor caído'),
      );

      await requester.scheduleImmediateSync();
      await requester.notifyJobEnqueued();

      expect(log.warnings, hasLength(2));
      expect(log.warnings.first, contains('No se pudo pedir un ciclo'));
    });

    test('sin motor arrancado (sin callbacks) no hace nada ni falla', () async {
      final requester = SyncRequester(logger: const NullLogger());

      await requester.scheduleImmediateSync();
      await requester.notifyJobEnqueued();
    });

    test('dos pedidos seguidos llegan los dos, sin pisarse', () async {
      var calls = 0;
      final requester = SyncRequester(
        logger: const NullLogger(),
        requestSync: () async => calls++,
      );

      await Future.wait([
        requester.scheduleImmediateSync(),
        requester.scheduleImmediateSync(),
      ]);

      expect(calls, 2);
    });
  });

  group('credenciales del worker de versiones anteriores', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('worker_auth_purge_');
      Hive.init(dir.path);
    });

    tearDown(() async {
      await Hive.close();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('se borra el box con el refresh token que dejaba el worker',
        () async {
      final box = await Hive.openBox<dynamic>(kLegacyWorkerAuthBoxName);
      await box.put('refresh_token', 'secreto');
      await box.close();
      expect(await Hive.boxExists(kLegacyWorkerAuthBoxName), isTrue);

      await purgeLegacyWorkerAuth();

      expect(await Hive.boxExists(kLegacyWorkerAuthBoxName), isFalse);
    });

    test('también se borra si el box quedó abierto', () async {
      final box = await Hive.openBox<dynamic>(kLegacyWorkerAuthBoxName);
      await box.put('refresh_token', 'secreto');

      await purgeLegacyWorkerAuth();

      expect(await Hive.boxExists(kLegacyWorkerAuthBoxName), isFalse);
    });

    test('sin el box no hace nada (se llama en cada arranque)', () async {
      await purgeLegacyWorkerAuth();
      await purgeLegacyWorkerAuth();

      expect(await Hive.boxExists(kLegacyWorkerAuthBoxName), isFalse);
    });

    test('no toca los demás boxes', () async {
      final drafts = await Hive.openBox<dynamic>('report_drafts_box');
      await drafts.put('a', 'borrador');
      await drafts.close();

      await purgeLegacyWorkerAuth();

      expect(await Hive.boxExists('report_drafts_box'), isTrue);
    });
  });
}

class _RecordingLogger extends NullLogger {
  _RecordingLogger();

  final List<String> warnings = [];

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add(message);
}
