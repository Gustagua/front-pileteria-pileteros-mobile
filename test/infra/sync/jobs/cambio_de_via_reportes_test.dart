// test/infra/sync/jobs/cambio_de_via_reportes_test.dart
//
// SYNC-26 (mobile#42): el cambio de vía de los reportes y sus fotos. Guardas de
// que no vuelvan a salir por dos vías (nadie escribe la cola vieja, retirada en
// SYNC-40, mobile#44) y del cableado que no se arma en tests (el
// ServiceLocator y el arranque).
//
// Esos archivos no se arman en tests: las guardas leen el código fuente.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _source(String path) => File(path).readAsStringSync();

/// El código sin comentarios de línea ni de documentación.
String _code(String path) => _source(path)
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('«Reintentar» y «Sincronizar» pasan por el motor', () {
    test('le piden un ciclo al motor, no a una tarea de fondo', () {
      final locator = _code('lib/core/service_locator.dart');
      expect(locator, contains('_syncRuntime?.engine'));
      expect(locator, contains('engine.syncNow()'));
    });

    test('no queda ningún programador de tareas de fondo', () {
      final init = _code('lib/infra/bootstrap/app_initialization_service.dart');
      expect(init, isNot(contains('retireLegacyTasks')));
      expect(init, isNot(contains('schedulePeriodicSync')));
      expect(init, isNot(contains('registerOneOffTask')));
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

    test('nadie en lib nombra las colas viejas de reportes', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final code = _code(entity.path);
        if (code.contains('report_queue_modular_box') ||
            code.contains('report_queue_box') ||
            code.contains('ReportQueueItem') ||
            code.contains('QueueItemModel') ||
            code.contains('signed_queue')) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);
    });

    test('el barrido de fotos solo mira borradores y trabajos del motor', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, contains('PhotoFileSweeper.forDrafts('));
      expect(locator, contains('drafts: () => _draftsBox'));
      expect(locator, isNot(contains('BoxPhotoReferences.legacy')));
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
      expect(locator, contains('PhotoFileSweeper.forDrafts('));
      expect(locator, contains('StuckPhotoSweeper('));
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
