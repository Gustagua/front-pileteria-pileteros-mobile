// test/integration/offline_upload_test.dart
//
// Tests de integración para el flujo offline de subida de reportes.
// Verifica escenarios de desconexión/reconexión con app abierta y cerrada.

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:gpg_mobile/infra/storage/adapters/adapters.dart';
import 'package:gpg_mobile/data/services/report_draft_service.dart';
import 'package:gpg_mobile/data/datasources/impl/queue_local_datasource_impl.dart';
import 'package:gpg_mobile/domain/repositories/queue_repository.dart' as domain;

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
    draftService = ReportDraftService(draftsBox: draftsBox);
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
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.2), // pH
          DraftMedicionItem(medicionTipoId: 2, valorNumerico: 1.5), // Cloro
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
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      );
      await queueDataSource.saveQueueItem(queueItem);

      // Assert
      final pending = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(1));
      expect(pending.first.reporteId, equals(localId));
    });

    test('múltiples reportes se encolan en orden FIFO', () async {
      // Arrange & Act - Encolar varios reportes
      for (var i = 1; i <= 3; i++) {
        final queueItem = domain.QueueItem(
          id: 'queue_$i',
          reporteId: 'report_$i',
          status: domain.QueueItemStatus.pending,
          createdAt: DateTime.now().add(Duration(seconds: i)),
        );
        await queueDataSource.saveQueueItem(queueItem);
      }

      // Assert - Verificar orden
      final pending = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(3));
      
      // getNextPending debería retornar el primero
      final next = await queueDataSource.getNextPending();
      expect(next, isNotNull);
      expect(next!.reporteId, equals('report_1'));
    });
  });

  group('[OFFLINE] Escenario: App abierta, pierde conexión, reconecta', () {
    test('reportes se siguen encolando mientras no hay conexión', () async {
      // Simular: App abierta → pierde conexión → crea reportes → reconecta

      // 1. App abierta, conexión OK (no hacemos nada especial)
      
      // 2. Pierde conexión - el usuario crea reportes
      await draftService.saveDraft(
        piscinaId: '100',
        observacionGeneral: 'Creado sin conexión 1',
      );
      
      await draftService.saveDraft(
        piscinaId: '101',
        observacionGeneral: 'Creado sin conexión 2',
      );

      // Encolar ambos
      final localId1 = draftService.generateDraftKey('100');
      final localId2 = draftService.generateDraftKey('101');
      
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q1',
        reporteId: localId1,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q2',
        reporteId: localId2,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now().add(const Duration(seconds: 1)),
      ));

      // 3. Reconecta - verificar que la cola está lista
      final pending = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(2));

      // 4. Simular procesamiento de cola
      final next1 = await queueDataSource.getNextPending();
      expect(next1, isNotNull);
      await queueDataSource.updateStatus(next1!.id, domain.QueueItemStatus.completed);

      final next2 = await queueDataSource.getNextPending();
      expect(next2, isNotNull);
      await queueDataSource.updateStatus(next2!.id, domain.QueueItemStatus.completed);

      // Verificar cola vacía
      final pendingAfter = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pendingAfter.length, equals(0));
    });

    test('draft status se actualiza con saveDraftModel', () async {
      // Arrange
      const piscinaId = '100';
      await draftService.saveDraft(piscinaId: piscinaId, observacionGeneral: 'Test');
      
      var draft = draftService.getOrCreateDraft(piscinaId);
      expect(draft.status, equals(DraftStatus.inProgress));

      // Act - Simular marcar como completo (actualizar status directamente)
      final completedDraft = draft.copyWith(status: DraftStatus.complete);
      await draftService.saveDraftModel(completedDraft);

      // Assert
      draft = draftService.getOrCreateDraft(piscinaId);
      expect(draft.status, equals(DraftStatus.complete));
    });
  });

  group('[OFFLINE] Escenario: App cerrada, worker procesa en background', () {
    test('cola persiste y puede ser procesada después de reinicio', () async {
      // 1. App abierta - crear draft y encolar
      const piscinaId = '200';
      await draftService.saveDraft(
        piscinaId: piscinaId,
        observacionGeneral: 'Para background',
      );

      final localId = draftService.generateDraftKey(piscinaId);
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_bg',
        reporteId: localId,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // 2. Verificar que está en cola
      final draftBeforeClose = draftService.getOrCreateDraft(piscinaId);
      expect(draftBeforeClose.status, equals(DraftStatus.inProgress));

      // 3. Simular worker processing
      final next = await queueDataSource.getNextPending();
      expect(next, isNotNull);
      expect(next!.reporteId, equals(localId));

      // 4. Worker marca como completado
      await queueDataSource.updateStatus(next.id, domain.QueueItemStatus.completed);

      // 5. Verificar estado
      final completed = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.completed);
      expect(completed.length, equals(1));
    });

    test('items con error se marcan con intentos fallidos', () async {
      // Arrange
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_error',
        reporteId: 'report_error',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Act - Simular varios intentos fallidos
      for (var i = 0; i < 3; i++) {
        await queueDataSource.incrementAttemptCount('q_error');
      }

      // Assert
      final items = await queueDataSource.getAllItems();
      final errorItem = items.firstWhere((i) => i.id == 'q_error');
      expect(errorItem.attemptCount, equals(3));
    });

    test('item se marca como failed después de max reintentos', () async {
      // Arrange
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_max_retry',
        reporteId: 'report_max_retry',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Act - Simular max reintentos (5)
      for (var i = 0; i < 5; i++) {
        await queueDataSource.incrementAttemptCount('q_max_retry');
      }
      
      // Marcar como failed
      await queueDataSource.updateStatus(
        'q_max_retry',
        domain.QueueItemStatus.failed,
        errorMessage: 'Max retries exceeded',
      );

      // Assert
      final failed = await queueDataSource.getItemsByStatus(domain.QueueItemStatus.failed);
      expect(failed.length, equals(1));
      expect(failed.first.errorMessage, equals('Max retries exceeded'));
    });
  });

  group('[OFFLINE] Idempotencia con client_local_id', () {
    test('mismo draft genera mismo localId consistentemente', () {
      // Arrange
      const piscinaId = '300';
      final today = DateTime(2026, 1, 22);

      // Act
      final key1 = draftService.generateDraftKey(piscinaId, today);
      final key2 = draftService.generateDraftKey(piscinaId, today);

      // Assert - Mismo ID para misma piscina y fecha
      expect(key1, equals(key2));
      expect(key1, equals('300_20260122'));
    });

    test('diferentes piscinas generan diferentes localIds', () {
      // Arrange
      final today = DateTime(2026, 1, 22);

      // Act
      final key1 = draftService.generateDraftKey('100', today);
      final key2 = draftService.generateDraftKey('101', today);

      // Assert
      expect(key1, isNot(equals(key2)));
    });

    test('misma piscina en diferentes días genera diferentes localIds', () {
      // Arrange
      const piscinaId = '100';
      final day1 = DateTime(2026, 1, 22);
      final day2 = DateTime(2026, 1, 23);

      // Act
      final key1 = draftService.generateDraftKey(piscinaId, day1);
      final key2 = draftService.generateDraftKey(piscinaId, day2);

      // Assert
      expect(key1, equals('100_20260122'));
      expect(key2, equals('100_20260123'));
      expect(key1, isNot(equals(key2)));
    });
  });
}
