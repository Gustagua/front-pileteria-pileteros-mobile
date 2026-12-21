// test/infra/sync/jobs/cambio_de_via_reportes_test.dart
//
// SYNC-26 (mobile#42): el cambio de vía de los reportes y sus fotos. Guardas de
// que no vuelvan a salir por dos vías (el worker no registra su procesador ni
// hace nada, y nadie escribe la cola vieja) y del cableado que no se arma en
// tests (el ServiceLocator, el arranque y Workmanager).
//
// Los archivos que importan Workmanager no compilan en test: las guardas leen
// el código fuente.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

/// El código sin comentarios de línea ni de documentación.
String _code(String path) => _source(path)
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('el worker de fondo queda inerte', () {
    final worker = _code('lib/infra/sync/background_sync_service.dart');

    test('no registra ningún procesador ni abre Hive', () {
      expect(worker, isNot(contains('Processor(')));
      expect(worker, isNot(contains('QueueOrchestrator')));
      expect(worker, isNot(contains('Hive.')));
      expect(worker, isNot(contains('WorkerSupabaseClient')));
      expect(worker, isNot(contains('SignedUploadImageRepository')));
    });

    test('el punto de entrada conserva su nombre y devuelve «listo» sin hacer '
        'nada', () {
      expect(worker, contains('void _callbackDispatcher()'));
      expect(worker, contains("@pragma('vm:entry-point')"));
      expect(
        worker,
        contains('executeTask((taskName, inputData) async => true)'),
      );
    });

    test('no programa ninguna tarea nueva', () {
      expect(worker, isNot(contains('registerOneOffTask')));
      expect(worker, isNot(contains('registerPeriodicTask')));
    });

    test('cancela las tareas que dejó una versión anterior', () {
      expect(worker, contains('Workmanager().cancelAll()'));
      final init = _code('lib/infra/bootstrap/app_initialization_service.dart');
      expect(init, contains('retireLegacyTasks()'));
      expect(init, isNot(contains('schedulePeriodicSync')));
      expect(init, isNot(contains('registerOneOffTask')));
    });

    test('«Reintentar» y «Sincronizar» le piden un ciclo al motor', () {
      final locator = _code('lib/core/service_locator.dart');
      expect(locator, contains('_syncRuntime?.engine'));
      expect(locator, contains('engine.syncNow()'));
    });
  });

  group('la cola vieja de reportes deja de escribirse', () {
    test('la app encola por el motor y no construye la cola vieja', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, contains('JobQueueRepository('));
      expect(locator, contains('ReportJobEnqueuer('));
      expect(locator, isNot(contains('QueueRepositoryImpl(')));
      expect(locator, contains('_syncRuntime?.jobStore'));
    });

    test('el repositorio de reportes no toca la cola vieja', () {
      final repo = _code('lib/data/repositories/job_queue_repository.dart');

      expect(repo, isNot(contains('ReportQueueItem')));
      expect(repo, isNot(contains('report_queue')));
      expect(repo, isNot(contains('Workmanager')));
    });

    test('nadie más escribe report_queue_modular_box', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final path = entity.path;
        // La cola vieja y sus retirados (los borra #44).
        if (path.startsWith('lib/infra/sync/queue/')) continue;
        if (path.endsWith('queue_repository_impl.dart')) continue;
        if (path.endsWith('hive_config.dart')) continue;
        if (path.endsWith('report_queue_mapping.dart')) continue;
        if (path.endsWith('photo_reference_source.dart')) continue;
        final code = _code(path);
        if (RegExp(r'_?reportQueueBox\s*\.\s*(put|add|delete|clear)\(')
            .hasMatch(code)) {
          offenders.add(path);
        }
      }
      expect(offenders, isEmpty);
    });

    test('las clases retiradas quedan marcadas hasta que #44 retire la cola '
        'vieja', () {
      expect(
        _source('lib/infra/sync/queue/processors/report_processor.dart'),
        contains('RETIRADO (SYNC-26'),
      );
      expect(
        _source('lib/data/repositories/queue_repository_impl.dart'),
        contains('RETIRADO (SYNC-26'),
      );
    });

    test('la cola vieja sigue abierta solo para que el barrido de fotos sepa '
        'qué archivos nombra', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, contains('BoxPhotoReferences.legacyReportQueue('));
      expect(locator, contains('BoxPhotoReferences.legacyQueue('));
      expect(locator, contains('BoxPhotoReferences.drafts('));
    });
  });

  group('el cableado del arranque', () {
    final locator = _code('lib/core/service_locator.dart');

    test('el almacén que usa el motor deja constancia de los reportes '
        'descartados', () {
      expect(locator, contains('DiscardRecordingJobStore('));
      expect(locator, contains('_reportMarkers.markDiscarded'));
    });

    test('la limpieza del ciclo marca lo confirmado, barre fotos, purga y limpia '
        'borradores', () {
      expect(locator, contains('ReportHousekeepingTask('));
      expect(locator, contains('PhotoFileSweeper('));
      expect(locator, contains('hiveJobStoreSweepGate(opening)'));
      expect(locator, contains('cleanupOldDrafts('));
    });

    test('al arrancar se reconcilian los borradores con el almacén', () {
      expect(locator, contains('unawaited(reconcileReports())'));
      final main = _code('lib/main.dart');
      expect(main, contains('_reconcileReports()'));
    });

    test('se registra el aviso del almacén apartado y Home lo muestra', () {
      expect(locator, contains('registerOpening('));
      expect(
        _code('lib/presentation/features/home/views/home_view.dart'),
        contains('showPendingSyncStoreNotice('),
      );
    });

    test('cerrar sesión ya no lee la cola vieja de reportes', () {
      expect(locator, isNot(contains('legacyReports')));
    });

    test('ya no se presta el token de sesión a un proceso de fondo', () {
      expect(locator, isNot(contains('handOffSessionToWorker')));
      expect(locator, isNot(contains('SyncTrigger(')));
      final main = _code('lib/main.dart');
      expect(main, isNot(contains('syncTrigger')));
    });
  });
}
