// test/data/services/report_draft_service_test.dart
//
// Suite de tests para ReportDraftService.
// Verifica el correcto funcionamiento del sistema de borradores.

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';

void main() {
  late Box<ReportDraftModel> mockBox;
  late ReportDraftService service;

  setUpAll(() async {
    // Inicializar Hive en modo test
    Hive.init('./test_hive');
    
    // Registrar adapters necesarios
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
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter());
    }
  });

  setUp(() async {
    // Crear box fresco para cada test
    mockBox = await Hive.openBox<ReportDraftModel>('test_drafts_${DateTime.now().millisecondsSinceEpoch}');
    service = ReportDraftService(
      draftsBox: mockBox,
      currentUserId: () => 'piletero-1',
    );
  });

  tearDown(() async {
    await mockBox.clear();
    await mockBox.close();
  });

  tearDownAll(() async {
    await Hive.deleteFromDisk();
  });

  group('[DRAFT] Key Generation', () {
    test('generateDraftKey crea key con formato correcto piscinaId_timestamp', () {
      final beforeTime = DateTime.now().millisecondsSinceEpoch;
      final key = service.generateDraftKey('123');
      final afterTime = DateTime.now().millisecondsSinceEpoch;
      
      // Verificar formato: piscinaId_timestamp
      final parts = key.split('_');
      expect(parts.length, equals(2));
      expect(parts[0], equals('123'));
      
      // Verificar que el timestamp es un número válido en el rango esperado
      final timestamp = int.parse(parts[1]);
      expect(timestamp, greaterThanOrEqualTo(beforeTime));
      expect(timestamp, lessThanOrEqualTo(afterTime));
    });

    test('generateDraftKey genera keys únicas para misma piscina', () async {
      final key1 = service.generateDraftKey('456');
      await Future.delayed(const Duration(milliseconds: 10));
      final key2 = service.generateDraftKey('456');
      
      // Las keys deben ser diferentes (timestamps diferentes)
      expect(key1, isNot(equals(key2)));
      expect(key1.startsWith('456_'), isTrue);
      expect(key2.startsWith('456_'), isTrue);
    });
  });

  group('[DRAFT] CRUD Operations', () {
    test('getOrCreateDraft crea draft vacío si no existe', () {
      final draft = service.getOrCreateDraft('100');
      
      expect(draft.piscinaId, equals('100'));
      expect(draft.status, equals(DraftStatus.empty));
      expect(draft.mediciones, isEmpty);
      expect(draft.tareas, isEmpty);
      expect(draft.productos, isEmpty);
      expect(draft.fotosPaths, isEmpty);
    });

    test('getOrCreateDraft retorna draft existente', () async {
      // Primero crear y guardar un draft
      await service.saveDraft(
        piscinaId: '100',
        observacionGeneral: 'Test observation',
      );
      
      // Obtener el draft
      final draft = service.getOrCreateDraft('100');
      
      expect(draft.observacionGeneral, equals('Test observation'));
      expect(draft.status, equals(DraftStatus.inProgress));
    });

    test('getDraft retorna null si no existe', () {
      final draft = service.getDraft('nonexistent');
      
      expect(draft, isNull);
    });

    test('getDraft retorna draft existente', () async {
      await service.saveDraft(piscinaId: '200', estadoPiscina: 3);
      
      final draft = service.getDraft('200');
      
      expect(draft, isNotNull);
      expect(draft!.estadoPiscina, equals(3));
    });

    test('deleteDraft elimina el draft', () async {
      await service.saveDraft(piscinaId: '300');
      expect(service.getDraft('300'), isNotNull);
      
      await service.deleteDraftByPiscina('300');
      
      expect(service.getDraft('300'), isNull);
    });
  });

  group('[DRAFT] Mediciones', () {
    test('saveDraft guarda mediciones correctamente', () async {
      final mediciones = [
        DraftMedicionItem(
          medicionTipoId: 1,
          valorNumerico: 7.2,
          observacion: 'pH normal',
        ),
        DraftMedicionItem(
          medicionTipoId: 2,
          valorNumerico: 1.5,
        ),
      ];
      
      await service.saveDraft(
        piscinaId: '400',
        mediciones: mediciones,
      );
      
      final draft = service.getDraft('400');
      expect(draft!.mediciones.length, equals(2));
      expect(draft.mediciones[0].medicionTipoId, equals(1));
      expect(draft.mediciones[0].valorNumerico, equals(7.2));
      expect(draft.mediciones[0].observacion, equals('pH normal'));
      expect(draft.mediciones[1].medicionTipoId, equals(2));
      expect(draft.mediciones[1].valorNumerico, equals(1.5));
    });

    test('saveDraft actualiza mediciones existentes', () async {
      // Guardar inicial
      await service.saveDraft(
        piscinaId: '401',
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.0),
        ],
      );
      
      // Actualizar
      await service.saveDraft(
        piscinaId: '401',
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.4),
          DraftMedicionItem(medicionTipoId: 2, valorNumerico: 2.0),
        ],
      );
      
      final draft = service.getDraft('401');
      expect(draft!.mediciones.length, equals(2));
      expect(draft.mediciones[0].valorNumerico, equals(7.4));
    });
  });

  group('[DRAFT] Tareas', () {
    test('saveDraft guarda tareas correctamente', () async {
      final tareas = [
        DraftTareaItem(tareaId: '1', completada: true, observacion: 'Hecho'),
        DraftTareaItem(tareaId: '2', completada: false),
        DraftTareaItem(tareaId: '3', completada: true),
      ];
      
      await service.saveDraft(
        piscinaId: '500',
        tareas: tareas,
      );
      
      final draft = service.getDraft('500');
      expect(draft!.tareas.length, equals(3));
      expect(draft.tareas.where((t) => t.completada).length, equals(2));
      expect(draft.tareas[0].observacion, equals('Hecho'));
    });

    test('saveDraft actualiza estado de tareas', () async {
      await service.saveDraft(
        piscinaId: '501',
        tareas: [DraftTareaItem(tareaId: '1', completada: false)],
      );
      
      await service.saveDraft(
        piscinaId: '501',
        tareas: [DraftTareaItem(tareaId: '1', completada: true)],
      );
      
      final draft = service.getDraft('501');
      expect(draft!.tareas[0].completada, isTrue);
    });
  });

  group('[DRAFT] Productos', () {
    test('saveDraft guarda productos correctamente', () async {
      final productos = [
        DraftProductoItem(productoId: 'p1', cantidad: 2.5),
        DraftProductoItem(productoId: 'p2', cantidad: 1.0),
      ];
      
      await service.saveDraft(
        piscinaId: '600',
        productos: productos,
      );
      
      final draft = service.getDraft('600');
      expect(draft!.productos.length, equals(2));
      expect(draft.productos[0].productoId, equals('p1'));
      expect(draft.productos[0].cantidad, equals(2.5));
    });

    test('saveDraft actualiza productos', () async {
      await service.saveDraft(
        piscinaId: '601',
        productos: [DraftProductoItem(productoId: 'p1', cantidad: 1.0)],
      );
      
      await service.saveDraft(
        piscinaId: '601',
        productos: [
          DraftProductoItem(productoId: 'p1', cantidad: 3.0),
          DraftProductoItem(productoId: 'p2', cantidad: 0.5),
        ],
      );
      
      final draft = service.getDraft('601');
      expect(draft!.productos.length, equals(2));
      expect(draft.productos[0].cantidad, equals(3.0));
    });
  });

  group('[DRAFT] Fotos', () {
    test('saveDraft guarda paths de fotos', () async {
      final fotos = ['/path/to/foto1.jpg', '/path/to/foto2.jpg'];
      
      await service.saveDraft(
        piscinaId: '700',
        fotosPaths: fotos,
      );
      
      final draft = service.getDraft('700');
      expect(draft!.fotosPaths.length, equals(2));
      expect(draft.fotosPaths[0], equals('/path/to/foto1.jpg'));
    });

    test('saveDraft actualiza fotos', () async {
      await service.saveDraft(
        piscinaId: '701',
        fotosPaths: ['/foto1.jpg'],
      );
      
      await service.saveDraft(
        piscinaId: '701',
        fotosPaths: ['/foto1.jpg', '/foto2.jpg', '/foto3.jpg'],
      );
      
      final draft = service.getDraft('701');
      expect(draft!.fotosPaths.length, equals(3));
    });
  });

  group('[DRAFT] Observaciones y Estado', () {
    test('saveDraft guarda observación general', () async {
      await service.saveDraft(
        piscinaId: '800',
        observacionGeneral: 'Piscina en buen estado general',
      );
      
      final draft = service.getDraft('800');
      expect(draft!.observacionGeneral, equals('Piscina en buen estado general'));
    });

    test('saveDraft guarda estado de piscina', () async {
      await service.saveDraft(
        piscinaId: '801',
        estadoPiscina: 4, // Excelente
      );
      
      final draft = service.getDraft('801');
      expect(draft!.estadoPiscina, equals(4));
    });

    test('saveDraft preserva datos no actualizados', () async {
      // Guardar datos iniciales
      await service.saveDraft(
        piscinaId: '802',
        observacionGeneral: 'Observación inicial',
        estadoPiscina: 3,
      );
      
      // Actualizar solo mediciones
      await service.saveDraft(
        piscinaId: '802',
        mediciones: [DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.0)],
      );
      
      // Verificar que observación y estado se preservaron
      final draft = service.getDraft('802');
      expect(draft!.observacionGeneral, equals('Observación inicial'));
      expect(draft.estadoPiscina, equals(3));
      expect(draft.mediciones.length, equals(1));
    });
  });

  group('[DRAFT] Estados de Reporte', () {
    test('getReportState retorna notStarted para draft inexistente', () {
      final state = service.getReportState('nonexistent');
      expect(state, equals(ReportState.notStarted));
    });

    test('getReportState retorna inProgress para draft con datos', () async {
      await service.saveDraft(piscinaId: '900');
      
      final state = service.getReportState('900');
      expect(state, equals(ReportState.inProgress));
    });

    test('markCompleted cambia estado a completed', () async {
      await service.saveDraft(piscinaId: '901');
      await service.markCompleted('901');
      
      final state = service.getReportState('901');
      expect(state, equals(ReportState.completed));
    });

    test('markSubmitted cambia estado a completed', () async {
      await service.saveDraft(piscinaId: '902');
      await service.markSubmitted('902');
      
      final state = service.getReportState('902');
      expect(state, equals(ReportState.completed));
    });

    test('getPoolStates retorna estados de múltiples piscinas', () async {
      await service.saveDraft(piscinaId: '1001');
      await service.saveDraft(piscinaId: '1002');
      await service.markCompleted('1002');
      // 1003 no existe
      
      final states = service.getPoolStates(['1001', '1002', '1003']);
      
      expect(states['1001'], equals(ReportState.inProgress));
      expect(states['1002'], equals(ReportState.completed));
      expect(states['1003'], equals(ReportState.notStarted));
    });
  });

  group('[DRAFT] Drafts por Timestamp', () {
    test('drafts de hoy tienen timestamp único', () async {
      // Crear primer draft
      final firstDraft = await service.saveDraft(
        piscinaId: '1100',
        observacionGeneral: 'Primero',
      );
      
      // Marcar el primero como completado (enviado) para que se pueda crear otro
      await service.markSubmitted('1100');
      
      // Esperar un poco para garantizar timestamp diferente
      await Future.delayed(const Duration(milliseconds: 50));
      
      // Crear segundo draft (saveDraft debe crear uno nuevo porque el anterior está complete)
      final secondDraft = await service.saveDraft(
        piscinaId: '1100',
        observacionGeneral: 'Segundo',
      );
      
      // Verificar que son drafts diferentes (keys distintas)
      expect(firstDraft.localId, isNot(equals(secondDraft.localId)));
      expect(secondDraft.observacionGeneral, equals('Segundo'));
    });

    test('getDraft retorna el draft activo más reciente de hoy', () async {
      await service.saveDraft(
        piscinaId: '1101',
        observacionGeneral: 'Draft activo',
      );
      
      // getDraft debería encontrar el draft activo de hoy
      final draft = service.getDraft('1101');
      
      expect(draft, isNotNull);
      expect(draft!.observacionGeneral, equals('Draft activo'));
    });
    
    test('getDraft ignora drafts ya completados (encolados)', () async {
      await service.saveDraft(
        piscinaId: '1102',
        observacionGeneral: 'Enviado',
      );
      await service.markSubmitted('1102');
      
      // getDraft no debería encontrar drafts complete (encolados)
      final draft = service.getDraft('1102');
      
      expect(draft, isNull);
    });
  });

  group('[DRAFT] Flujo Completo', () {
    test('simula flujo completo de uso del formulario', () async {
      const piscinaId = '2000';
      
      // 1. Usuario abre formulario - se crea draft vacío
      var draft = service.getOrCreateDraft(piscinaId);
      expect(draft.status, equals(DraftStatus.empty));
      
      // 2. Usuario agrega medición de pH
      await service.saveDraft(
        piscinaId: piscinaId,
        mediciones: [
          DraftMedicionItem(medicionTipoId: 1, valorNumerico: 7.2),
        ],
      );
      draft = service.getDraft(piscinaId)!;
      expect(draft.status, equals(DraftStatus.inProgress));
      expect(draft.mediciones.length, equals(1));
      
      // 3. Usuario completa tarea
      await service.saveDraft(
        piscinaId: piscinaId,
        mediciones: draft.mediciones,
        tareas: [
          DraftTareaItem(tareaId: '1', completada: true),
        ],
      );
      draft = service.getDraft(piscinaId)!;
      expect(draft.tareas.length, equals(1));
      
      // 4. Usuario agrega producto
      await service.saveDraft(
        piscinaId: piscinaId,
        mediciones: draft.mediciones,
        tareas: draft.tareas,
        productos: [
          DraftProductoItem(productoId: 'cloro', cantidad: 2.0),
        ],
      );
      draft = service.getDraft(piscinaId)!;
      expect(draft.productos.length, equals(1));
      
      // 5. Usuario agrega foto
      await service.saveDraft(
        piscinaId: piscinaId,
        mediciones: draft.mediciones,
        tareas: draft.tareas,
        productos: draft.productos,
        fotosPaths: ['/path/foto.jpg'],
      );
      draft = service.getDraft(piscinaId)!;
      expect(draft.fotosPaths.length, equals(1));
      
      // 6. Usuario agrega observación y estado
      await service.saveDraft(
        piscinaId: piscinaId,
        mediciones: draft.mediciones,
        tareas: draft.tareas,
        productos: draft.productos,
        fotosPaths: draft.fotosPaths,
        observacionGeneral: 'Todo en orden',
        estadoPiscina: 4,
      );
      draft = service.getDraft(piscinaId)!;
      expect(draft.observacionGeneral, equals('Todo en orden'));
      expect(draft.estadoPiscina, equals(4));
      
      // 7. Usuario cierra app y vuelve a abrir
      final draftReloaded = service.getOrCreateDraft(piscinaId);
      
      // 8. Verificar que todos los datos persisten
      expect(draftReloaded.mediciones.length, equals(1));
      expect(draftReloaded.tareas.length, equals(1));
      expect(draftReloaded.productos.length, equals(1));
      expect(draftReloaded.fotosPaths.length, equals(1));
      expect(draftReloaded.observacionGeneral, equals('Todo en orden'));
      expect(draftReloaded.estadoPiscina, equals(4));
      expect(draftReloaded.status, equals(DraftStatus.inProgress));
      
      // 9. Usuario envía reporte
      await service.markSubmitted(piscinaId);
      expect(service.getReportState(piscinaId), equals(ReportState.completed));
    });
  });

  group('[DRAFT] Limpieza', () {
    test('clearCompletedDrafts elimina solo drafts completados', () async {
      await service.saveDraft(piscinaId: '3001', cuentaId: 'cuenta1');
      await service.saveDraft(piscinaId: '3002', cuentaId: 'cuenta1');
      await service.markCompleted('3002');
      
      await service.clearCompletedDrafts('cuenta1');
      
      // El draft en progreso debe existir
      expect(service.getDraft('3001'), isNotNull);
      // El draft completado se elimina (ya está en queue box)
      expect(service.getDraft('3002'), isNull);
    });

    test('clearCuentaDrafts preserva drafts complete de la cuenta', () async {
      final now = DateTime.now();
      final emptyKey = service.generateDraftKey('3101');
      final progressKey = service.generateDraftKey('3102');
      final completeKey = service.generateDraftKey('3103');

      // Crear 3 drafts para la misma cuenta con estados mixtos.
      await mockBox.put(
        emptyKey,
        ReportDraftModel(
          localId: emptyKey,
          piscinaId: '3101',
          cuentaId: 'cuenta_mix',
          fechaVisita: now,
          status: DraftStatus.empty,
          mediciones: const [],
          tareas: const [],
          productos: const [],
          fotosPaths: const [],
          createdAt: now,
          updatedAt: now,
          ownerId: 'piletero-1',
        ),
      );
      await mockBox.put(
        progressKey,
        ReportDraftModel(
          localId: progressKey,
          piscinaId: '3102',
          cuentaId: 'cuenta_mix',
          fechaVisita: now,
          status: DraftStatus.inProgress,
          mediciones: const [],
          tareas: const [],
          productos: const [],
          fotosPaths: const [],
          createdAt: now,
          updatedAt: now,
          ownerId: 'piletero-1',
        ),
      );
      await mockBox.put(
        completeKey,
        ReportDraftModel(
          localId: completeKey,
          piscinaId: '3103',
          cuentaId: 'cuenta_mix',
          fechaVisita: now,
          status: DraftStatus.complete,
          mediciones: const [],
          tareas: const [],
          productos: const [],
          fotosPaths: const [],
          createdAt: now,
          updatedAt: now,
          ownerId: 'piletero-1',
        ),
      );

      await service.clearCuentaDrafts('cuenta_mix');

      expect(mockBox.get(emptyKey), isNull);
      expect(mockBox.get(progressKey), isNull);
      expect(mockBox.get(completeKey), isNotNull);
      expect(mockBox.get(completeKey)!.status, DraftStatus.complete);
    });
  });
}
