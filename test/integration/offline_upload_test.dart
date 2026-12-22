// test/integration/offline_upload_test.dart
//
// Tests de integración para el flujo offline de subida de reportes.
// Verifica escenarios de desconexión/reconexión con app abierta y cerrada.
//
// v2.0: Ahora el procesamiento es via WorkManager (BackgroundSyncService).
// Estos tests verifican el flujo de datos, no el procesamiento real.

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/datasources/impl/queue_local_datasource_impl.dart';
import 'package:gpg/domain/repositories/queue_repository.dart' as domain;

void main() {
  late Box<ReportDraftModel> draftsBox;
  late Box<QueueItemModel> queueBox;
  late ReportDraftService draftService;
  late QueueLocalDataSourceImpl queueDataSource;

  setUpAll(() async {
    // Inicializar Hive en modo test
    Hive.init('./test_hive');

    // Registrar adapters
    if (!Hive.isAdapterRegistered(10)) {
      Hive.registerAdapter(ReportDraftModelAdapter());
    }
    if (!Hive.isAdapterRegistered(11)) {
      Hive.registerAdapter(DraftPropiedadItemAdapter());
    }
    if (!Hive.isAdapterRegistered(12)) {
      Hive.registerAdapter(DraftTareaItemAdapter());
    }
    if (!Hive.isAdapterRegistered(13)) {
      Hive.registerAdapter(DraftProductoItemAdapter());
    }
    if (!Hive.isAdapterRegistered(14)) {
      Hive.registerAdapter(DraftMedicionItemAdapter());
    }
    if (!Hive.isAdapterRegistered(15)) {
      Hive.registerAdapter(QueueItemModelAdapter());
    }
    if (!Hive.isAdapterRegistered(17)) {
      Hive.registerAdapter(QueueItemTypeAdapter());
    }
    if (!Hive.isAdapterRegistered(18)) {
      Hive.registerAdapter(QueueItemStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter());
    }
  });

  setUp(() async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    draftsBox = await Hive.openBox<ReportDraftModel>('test_drafts_$timestamp');
    queueBox = await Hive.openBox<QueueItemModel>('test_queue_$timestamp');
    draftService = ReportDraftService(
      draftsBox: draftsBox,
      currentUserId: () => 'test-user',
    );
    queueDataSource = QueueLocalDataSourceImpl(queueBox: queueBox);
  });

  tearDown(() async {
    await draftsBox.clear();
    await draftsBox.close();
    await queueBox.clear();
    await queueBox.close();
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
  });

  group('[OFFLINE] Crear reporte sin conexión', () {
    test('draft se guarda localmente sin conexión a internet', () async {
      // Arrange - Simular sin conexión (no hay llamadas a red)
      const piscinaId = '100';

      // Act - Crear y guardar draft completamente offline
      await draftService.saveDraft(
        piscinaId: piscinaId,
        observacionGeneral: 'Piscina en buen estado',
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.2),
          DraftMedicionItem(medicionTipoId: 2, valorNumerico: 1.5),
        ],
        tareas: [
          DraftTareaItem(tareaId: '1', completada: true),
          DraftTareaItem(tareaId: '2', completada: true),
        ],
      );

      // Assert - Draft guardado localmente
      final draft = draftService.getOrCreateDraft(piscinaId);
      expect(draft.observacionGeneral, equals('Piscina en buen estado'));
      expect(draft.mediciones.length, equals(2));
      expect(draft.tareas.length, equals(2));
    });

    test('múltiples drafts de diferentes piscinas se guardan independientemente', () async {
      // Arrange & Act - Crear varios drafts sin conexión
      await draftService.saveDraft(
        piscinaId: '100',
        observacionGeneral: 'Piscina 100',
      );
      await draftService.saveDraft(
        piscinaId: '101',
        observacionGeneral: 'Piscina 101',
      );
      await draftService.saveDraft(
        piscinaId: '102',
        observacionGeneral: 'Piscina 102',
      );

      // Assert
      expect(draftService.getOrCreateDraft('100').observacionGeneral, equals('Piscina 100'));
      expect(draftService.getOrCreateDraft('101').observacionGeneral, equals('Piscina 101'));
      expect(draftService.getOrCreateDraft('102').observacionGeneral, equals('Piscina 102'));
    });

    test('draft se puede editar múltiples veces sin conexión', () async {
      // Arrange
      const piscinaId = '100';

      // Act - Múltiples ediciones
      await draftService.saveDraft(piscinaId: piscinaId, observacionGeneral: 'V1');
      await draftService.saveDraft(piscinaId: piscinaId, observacionGeneral: 'V2');
      await draftService.saveDraft(
        piscinaId: piscinaId,
        observacionGeneral: 'V3 - Final',
        mediciones: [DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.4)],
      );

      // Assert - Solo la última versión
      final draft = draftService.getOrCreateDraft(piscinaId);
      expect(draft.observacionGeneral, equals('V3 - Final'));
      expect(draft.mediciones.length, equals(1));
    });
  });

  group('[OFFLINE] Encolar para subida posterior', () {
    test('reporte completo se encola para subida', () async {
      // Arrange - Crear draft completo
      const piscinaId = '100';
      final localId = draftService.generateDraftKey(piscinaId);

      await draftService.saveDraft(
        piscinaId: piscinaId,
        observacionGeneral: 'Completo',
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.2),
        ],
      );

      // Act - Encolar para subida
      final queueItem = domain.QueueItem(
        id: 'queue_${DateTime.now().millisecondsSinceEpoch}',
        reporteId: localId,
        payload: '{"localId":"$localId"}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );
      await queueDataSource.saveQueueItem(queueItem);

      // Assert
      final pending = await queueDataSource.getItemsByStatus(
        domain.QueueItemStatus.pending,
      );
      expect(pending.length, equals(1));
      expect(pending.first.reporteId, equals(localId));
    });

    test('múltiples reportes se encolan en orden FIFO', () async {
      // Arrange & Act - Encolar varios reportes
      for (var i = 1; i <= 3; i++) {
        final queueItem = domain.QueueItem(
          id: 'queue_$i',
          reporteId: 'report_$i',
          payload: '{"localId":"report_$i"}',
          status: domain.QueueItemStatus.pending,
          createdAt: DateTime.now().add(Duration(seconds: i)),
        );
        await queueDataSource.saveQueueItem(queueItem);
      }

      // Assert - Verificar orden
      final pending = await queueDataSource.getItemsByStatus(
        domain.QueueItemStatus.pending,
      );
      expect(pending.length, equals(3));

      // getNextPending debería retornar el primero
      final next = await queueDataSource.getNextPending();
      expect(next, isNotNull);
      expect(next!.reporteId, equals('report_1'));
    });
  });

  group('[OFFLINE] Estados de la cola', () {
    test('item pasa por estados: pending → uploading → completed', () async {
      // Arrange
      final queueItem = domain.QueueItem(
        id: 'queue_1',
        reporteId: 'report_1',
        payload: '{}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );
      await queueDataSource.saveQueueItem(queueItem);

      // Act & Assert - pending
      var item = await queueDataSource.getQueueItemById('queue_1');
      expect(item!.status, domain.QueueItemStatus.pending);

      // Simular worker lo toma (uploading)
      await queueDataSource.updateStatus('queue_1', domain.QueueItemStatus.uploading);
      item = await queueDataSource.getQueueItemById('queue_1');
      expect(item!.status, domain.QueueItemStatus.uploading);

      // Simular upload exitoso (completed)
      await queueDataSource.updateStatus('queue_1', domain.QueueItemStatus.completed);
      item = await queueDataSource.getQueueItemById('queue_1');
      expect(item!.status, domain.QueueItemStatus.completed);
    });

    test('item falla: pending → uploading → failed (para retry manual)', () async {
      // Arrange
      final queueItem = domain.QueueItem(
        id: 'queue_1',
        reporteId: 'report_1',
        payload: '{}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );
      await queueDataSource.saveQueueItem(queueItem);

      // Act - Simular fallo
      await queueDataSource.updateStatus('queue_1', domain.QueueItemStatus.uploading);
      await queueDataSource.updateStatus(
        'queue_1',
        domain.QueueItemStatus.failed,
        errorMessage: 'Network timeout',
      );

      // Assert
      final item = await queueDataSource.getQueueItemById('queue_1');
      expect(item!.status, domain.QueueItemStatus.failed);
      expect(item.errorMessage, contains('Network'));
    });
  });

  group('[OFFLINE] Estadísticas de cola', () {
    test('countByStatus retorna conteo correcto', () async {
      // Arrange - Crear items en diferentes estados
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q1',
        reporteId: 'r1',
        payload: '{}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q2',
        reporteId: 'r2',
        payload: '{}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q3',
        reporteId: 'r3',
        payload: '{}',
        status: domain.QueueItemStatus.completed,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q4',
        reporteId: 'r4',
        payload: '{}',
        status: domain.QueueItemStatus.failed,
        createdAt: DateTime.now(),
      ));

      // Act
      final stats = await queueDataSource.countByStatus();

      // Assert
      expect(stats[domain.QueueItemStatus.pending], 2);
      expect(stats[domain.QueueItemStatus.completed], 1);
      expect(stats[domain.QueueItemStatus.failed], 1);
    });
  });

  group('[OFFLINE] Limpieza de cola', () {
    test('deleteCompleted elimina solo items completed', () async {
      // Arrange
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q1',
        reporteId: 'r1',
        payload: '{}',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q2',
        reporteId: 'r2',
        payload: '{}',
        status: domain.QueueItemStatus.completed,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q3',
        reporteId: 'r3',
        payload: '{}',
        status: domain.QueueItemStatus.completed,
        createdAt: DateTime.now(),
      ));

      // Act
      final deletedCount = await queueDataSource.deleteCompleted();

      // Assert
      expect(deletedCount, 2);
      final remaining = await queueDataSource.getAllItems();
      expect(remaining.length, 1);
      expect(remaining.first.status, domain.QueueItemStatus.pending);
    });
  });
}
