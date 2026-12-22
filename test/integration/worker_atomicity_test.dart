// test/integration/worker_atomicity_test.dart
//
// Tests de atomicidad e integridad para el worker de sincronización.
//
// Estos tests verifican que:

// ignore_for_file: depend_on_referenced_packages, unused_local_variable
// 1. La función RPC submit_reporte es atómica (todo o nada)
// 2. Si falla cualquier parte, NO queda nada en la DB
// 3. La idempotencia funciona correctamente via client_local_id
// 4. Al reconectarse después de un fallo, se sube todo correctamente
//
// IMPORTANTE: Requieren Supabase CLI local corriendo con la migración
//             20260123000001_submit_reporte_rpc.sql aplicada.
//
// Ejecutar: flutter test test/integration/worker_atomicity_test.dart
//
// Tags: [ATOMICITY] para tests de transacciones, [RPC] para tests de la función

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:supabase/supabase.dart';

import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/datasources/impl/queue_local_datasource_impl.dart';
import 'package:gpg/domain/repositories/queue_repository.dart' as domain;

// Configuración Supabase local
const _supabaseUrl = 'http://localhost:54321';
const _supabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9.CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0';
const _debugEmail = 'debug@debug.com';
const _debugPassword = 'debug';
const _testPiscinaId = '1';
const _testMedicionTipoPhId = 1;
const _testMedicionTipoCloroId = 2;
const _testTareaId = 1;
const _dbContainer = 'supabase_db_gustagua';

// ============================================================================
// HELPERS
// ============================================================================

/// Sube un reporte usando la función RPC atómica (como lo hace el worker).
/// 
/// La RPC actual usa tipos custom (medicion_input[], etc) pero se pueden
/// pasar como arrays JSON que Postgres convierte automáticamente.
Future<Map<String, dynamic>> submitReportViaRpc({
  required SupabaseClient supabase,
  required ReportDraftModel draft,
  List<String> imageUrls = const [],
}) async {
  // Convertir mediciones al formato esperado por la RPC
  final medicionesArray = draft.mediciones
      .map((m) => {
            'medicion_tipo_id': m.medicionTipoId,
            'valor_decimal': m.valorNumerico,
            'valor_entero': null,
            'valor_enum': m.valorEnum,
          })
      .toList();

  final tareasArray = draft.tareas
      .map((t) => {
            'tarea_id': int.tryParse(t.tareaId) ?? 0,
            'observacion': t.observacion,
          })
      .toList();

  final imagenesArray = imageUrls.map((url) => {'url': url}).toList();

  // Llamar a la RPC con la nueva firma (sin campos legacy)
  final result =
      await supabase.schema('pileteria').rpc('submit_reporte', params: {
    'p_piscina_id': int.parse(draft.piscinaId),
    'p_client_local_id': draft.localId,
    'p_estado': 'bueno',
    'p_observaciones': draft.observacionGeneral,
    'p_realizado_en': draft.createdAt.toIso8601String(),
    'p_mediciones': medicionesArray,
    'p_tareas': tareasArray,
    'p_items': <Map<String, dynamic>>[],
    'p_imagenes': imagenesArray,
  });

  return result as Map<String, dynamic>;
}

/// Sube usando inserts separados (método antiguo NO atómico).
/// Usado para demostrar por qué la RPC es necesaria.
/// 
/// Este método intenta insertar directamente en la tabla reportes,
/// lo cual falla por RLS (la política requiere piletero_id = auth.uid()
/// pero el insert directo no lo establece automáticamente).
Future<int> submitReportNonAtomic({
  required SupabaseClient supabase,
  required ReportDraftModel draft,
  bool failAfterReport = false,
  bool failAfterMediciones = false,
}) async {
  // Estructura sin campos legacy
  final payload = {
    'piscina_id': int.parse(draft.piscinaId),
    'estado': 'bueno',
    'observaciones': draft.observacionGeneral,
    'realizado_en': draft.createdAt.toIso8601String(),
    'client_local_id': draft.localId,
    // piletero_id se debe establecer, pero RLS lo bloquea si no es auth.uid()
  };

  final inserted = await supabase
      .schema('pileteria')
      .from('reportes')
      .insert(payload)
      .select('id')
      .single();

  final reporteId = inserted['id'] as int;

  if (failAfterReport) {
    throw Exception('Simulated failure after report insert');
  }

  if (draft.mediciones.isNotEmpty) {
    await supabase.schema('pileteria').from('reporte_mediciones').insert(
          draft.mediciones
              .map((m) => {
                    'reporte_id': reporteId,
                    'medicion_tipo_id': m.medicionTipoId,
                    'valor_decimal': m.valorNumerico,
                  })
              .toList(),
        );
  }

  if (failAfterMediciones) {
    throw Exception('Simulated failure after mediciones insert');
  }

  return reporteId;
}

/// Verifica el estado de un reporte en Supabase.
Future<ReportState> checkReportState(
  SupabaseClient supabase,
  String clientLocalId,
) async {
  final report = await supabase
      .schema('pileteria')
      .from('reportes')
      .select('id')
      .eq('client_local_id', clientLocalId)
      .maybeSingle();

  if (report == null) {
    return ReportState.notExists;
  }

  final reporteId = report['id'] as int;

  final mediciones = await supabase
      .schema('pileteria')
      .from('reporte_mediciones')
      .select('id')
      .eq('reporte_id', reporteId);

  final tareas = await supabase
      .schema('pileteria')
      .from('reporte_tareas')
      .select('reporte_id')
      .eq('reporte_id', reporteId);

  return ReportState(
    exists: true,
    reporteId: reporteId,
    hasMediciones: (mediciones as List).isNotEmpty,
    hasTareas: (tareas as List).isNotEmpty,
    medicionCount: (mediciones).length,
    tareaCount: (tareas as List).length,
  );
}

/// Estado de un reporte en Supabase.
class ReportState {
  const ReportState({
    required this.exists,
    this.reporteId,
    this.hasMediciones = false,
    this.hasTareas = false,
    this.medicionCount = 0,
    this.tareaCount = 0,
  });

  static const notExists = ReportState(exists: false);

  final bool exists;
  final int? reporteId;
  final bool hasMediciones;
  final bool hasTareas;
  final int medicionCount;
  final int tareaCount;

  bool get isComplete => exists && hasMediciones;
  bool get isPartial => exists && !hasMediciones;
}

/// Crea un draft de prueba.
ReportDraftModel createTestDraft({
  required String localId,
  String piscinaId = _testPiscinaId,
  double? ph = 7.2,
  double? cloro = 1.5,
  List<int> tareaIds = const [],
  String? observacion,
}) {
  final mediciones = <DraftMedicionItem>[];
  if (ph != null) {
    mediciones.add(DraftMedicionItem(
      medicionTipoId: _testMedicionTipoPhId,
      valorNumerico: ph,
    ));
  }
  if (cloro != null) {
    mediciones.add(DraftMedicionItem(
      medicionTipoId: _testMedicionTipoCloroId,
      valorNumerico: cloro,
    ));
  }

  return ReportDraftModel(
    localId: localId,
    piscinaId: piscinaId,
    cuentaId: '1',
    fechaVisita: DateTime.now(),
    mediciones: mediciones,
    tareas: tareaIds
        .map((id) => DraftTareaItem(tareaId: id.toString(), completada: true))
        .toList(),
    observacionGeneral: observacion,
    status: DraftStatus.complete,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );
}

/// Limpia un reporte de test.
Future<void> cleanupReport(
    SupabaseClient supabase, String clientLocalId) async {
  try {
    await supabase
        .schema('pileteria')
        .from('reportes')
        .delete()
        .eq('client_local_id', clientLocalId);
  } catch (_) {}
}

// ============================================================================
// TESTS
// ============================================================================

void main() {
  late SupabaseClient supabase;
  late Box<ReportDraftModel> draftsBox;
  late Box<QueueItemModel> queueBox;
  late ReportDraftService draftService;
  late QueueLocalDataSourceImpl queueDataSource;
  final createdLocalIds = <String>[];

  setUpAll(() async {
    Hive.init('./test_hive_atomicity');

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

    // Usar cliente directo sin Supabase.initialize (evita plugins de Flutter)
    supabase = SupabaseClient(_supabaseUrl, _supabaseAnonKey);

    await supabase.auth.signInWithPassword(
      email: _debugEmail,
      password: _debugPassword,
    );
  });

  setUp(() async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    draftsBox =
        await Hive.openBox<ReportDraftModel>('test_drafts_atom_$timestamp');
    queueBox = await Hive.openBox<QueueItemModel>('test_queue_atom_$timestamp');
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
    for (final id in createdLocalIds) {
      await cleanupReport(supabase, id);
    }
    await supabase.auth.signOut();
    await Hive.deleteFromDisk();
  });

  // ==========================================================================
  // TESTS: RPC ATÓMICA - HAPPY PATH
  // ==========================================================================

  group('[RPC] Subida atómica exitosa', () {
    test('reporte completo se sube correctamente via RPC', () async {
      final localId = 'rpc_ok_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        ph: 7.4,
        cloro: 1.8,
        tareaIds: [_testTareaId],
        observacion: 'Test RPC atómico',
      );

      // Act
      final result = await submitReportViaRpc(supabase: supabase, draft: draft);

      // Assert
      expect(result['success'], isTrue);
      expect(result['already_exists'], isFalse);
      expect(result['reporte_id'], isA<int>());
      final counts = result['counts'] as Map;
      expect(counts['mediciones'], equals(2));
      expect(counts['tareas'], equals(1));

      // Verificar en DB
      final state = await checkReportState(supabase, localId);
      expect(state.exists, isTrue);
      expect(state.isComplete, isTrue);
      expect(state.medicionCount, equals(2));
      expect(state.tareaCount, equals(1));
    });

    test('múltiples reportes se suben correctamente', () async {
      final ids = <String>[];
      for (var i = 0; i < 3; i++) {
        final id = 'rpc_multi_${i}_${DateTime.now().millisecondsSinceEpoch}';
        ids.add(id);
        createdLocalIds.add(id);
      }

      // Act - Subir 3 reportes
      for (var i = 0; i < ids.length; i++) {
        final draft = createTestDraft(
          localId: ids[i],
          ph: 7.0 + (i * 0.1),
          observacion: 'Multi $i',
        );
        final result =
            await submitReportViaRpc(supabase: supabase, draft: draft);
        expect(result['success'], isTrue);
      }

      // Assert
      for (final id in ids) {
        final state = await checkReportState(supabase, id);
        expect(state.exists, isTrue);
        expect(state.isComplete, isTrue);
      }
    });
  });

  // ==========================================================================
  // TESTS: IDEMPOTENCIA
  // ==========================================================================

  group('[RPC] Idempotencia', () {
    test('subir el mismo reporte dos veces retorna already_exists', () async {
      final localId = 'rpc_idem_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(localId: localId, observacion: 'Idem test');

      // Primera subida
      final result1 =
          await submitReportViaRpc(supabase: supabase, draft: draft);
      expect(result1['success'], isTrue);
      expect(result1['already_exists'], isFalse);
      final firstId = result1['reporte_id'];

      // Segunda subida (mismo client_local_id)
      final result2 =
          await submitReportViaRpc(supabase: supabase, draft: draft);
      expect(result2['success'], isTrue);
      expect(result2['already_exists'], isTrue);
      expect(result2['reporte_id'], equals(firstId));

      // Verificar que solo hay 1 reporte
      final all = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId);
      expect((all as List).length, equals(1));
    });
  });

  // ==========================================================================
  // TESTS: COMPARACIÓN CON MÉTODO NO ATÓMICO
  // ==========================================================================

  group('[ATOMICITY] Comparación atómico vs no-atómico', () {
    test('método NO atómico: RLS bloquea inserts directos (justifica usar RPC)',
        () async {
      final localId = 'nonatom_fail_${DateTime.now().millisecondsSinceEpoch}';

      final draft = createTestDraft(
        localId: localId,
        ph: 7.3,
        observacion: 'Test no atómico',
      );

      // Act - Intento de insert directo (sin RPC)
      // RLS bloquea porque la tabla tiene política que requiere piletero_id = auth.uid()
      // pero el insert directo no puede garantizar eso
      try {
        await submitReportNonAtomic(
          supabase: supabase,
          draft: draft,
          failAfterReport: true,
        );
        fail('Debería haber fallado por RLS');
      } catch (e) {
        // El método directo no funciona - esto JUSTIFICA usar la RPC
        // Puede fallar por RLS o porque falta piletero_id (NOT NULL)
        expect(
          e.toString(),
          anyOf(
            contains('row-level security'),
            contains('Simulated failure'),
            contains('violates not-null constraint'),
            contains('piletero_id'),
          ),
        );
      }

      // El reporte NO debería existir (RLS lo bloqueó)
      final state = await checkReportState(supabase, localId);
      expect(state.exists, isFalse);
    });

    test('método ATÓMICO (RPC): si falla la DB, no queda NADA', () async {
      // Nota: No podemos simular un fallo dentro de la RPC fácilmente,
      // pero podemos verificar que si la RPC falla, no queda nada.
      
      final localId = 'atom_fail_${DateTime.now().millisecondsSinceEpoch}';
      // No añadir a cleanup porque no debería existir

      final draft = createTestDraft(
        localId: localId,
        piscinaId: '99999', // Piscina que no existe
        observacion: 'Test fallo atómico',
      );

      // Act - La RPC debería fallar por FK violation
      try {
        await submitReportViaRpc(supabase: supabase, draft: draft);
        fail('Debería haber fallado');
      } catch (e) {
        // Esperado
      }

      // Assert - NO debe quedar NADA
      final state = await checkReportState(supabase, localId);
      expect(state.exists, isFalse); // Todo o nada
    });
  });

  // ==========================================================================
  // TESTS: RECONEXIÓN Y REINTENTO
  // ==========================================================================

  group('[ATOMICITY] Reconexión después de fallo', () {
    test('al reconectar, el reporte se sube completo', () async {
      final localId = 'reconnect_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        ph: 7.5,
        cloro: 2.0,
        tareaIds: [_testTareaId],
        observacion: 'Test reconexión',
      );

      // Guardar en Hive (como lo haría la app)
      await draftsBox.put(localId, draft);
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_$localId',
        reporteId: localId,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Simular: "sin conexión" no hace nada
      // ...

      // Simular: "reconecta" y procesa cola
      final pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(1));

      final item = pending.first;
      final localDraft = draftsBox.get(item.reporteId);
      expect(localDraft, isNotNull);

      // Subir via RPC
      final result =
          await submitReportViaRpc(supabase: supabase, draft: localDraft!);
      expect(result['success'], isTrue);

      await queueDataSource.updateStatus(
          item.id, domain.QueueItemStatus.completed);

      // Assert
      final state = await checkReportState(supabase, localId);
      expect(state.isComplete, isTrue);
      expect(state.medicionCount, equals(2));
      expect(state.tareaCount, equals(1));

      final completedItems =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.completed);
      expect(completedItems.length, equals(1));
    });

    test('múltiples reintentos: idempotencia protege de duplicados', () async {
      final localId = 'retry_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(localId: localId, observacion: 'Retry test');

      // Simular 3 "reintentos" (como si el worker reintentara)
      for (var attempt = 0; attempt < 3; attempt++) {
        final result =
            await submitReportViaRpc(supabase: supabase, draft: draft);
        expect(result['success'], isTrue);

        if (attempt == 0) {
          expect(result['already_exists'], isFalse);
        } else {
          expect(result['already_exists'], isTrue);
        }
      }

      // Solo debe haber 1 reporte
      final all = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId);
      expect((all as List).length, equals(1));
    });
  });

  // ==========================================================================
  // TESTS: COLA DE SUBIDA
  // ==========================================================================

  group('[ATOMICITY] Cola con múltiples items', () {
    test('fallo en un item no afecta a los demás', () async {
      final ids = <String>[];
      for (var i = 0; i < 3; i++) {
        final id = 'queue_multi_${i}_${DateTime.now().millisecondsSinceEpoch}';
        ids.add(id);
        if (i != 1) createdLocalIds.add(id); // El 1 va a fallar
      }

      // Crear drafts y encolar
      for (var i = 0; i < ids.length; i++) {
        final draft = createTestDraft(
          localId: ids[i],
          // Item 1 tiene piscina inválida
          piscinaId: i == 1 ? '99999' : _testPiscinaId,
          observacion: 'Queue test $i',
        );
        await draftsBox.put(ids[i], draft);
        await queueDataSource.saveQueueItem(domain.QueueItem(
          id: 'q_$i',
          reporteId: ids[i],
          status: domain.QueueItemStatus.pending,
          createdAt: DateTime.now().add(Duration(seconds: i)),
        ));
      }

      // Procesar cola
      final pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);

      for (final item in pending) {
        final draft = draftsBox.get(item.reporteId);
        if (draft == null) continue;

        try {
          final result =
              await submitReportViaRpc(supabase: supabase, draft: draft);
          if (result['success'] == true) {
            await queueDataSource.updateStatus(
                item.id, domain.QueueItemStatus.completed);
          }
        } catch (_) {
          await queueDataSource.incrementAttemptCount(item.id);
        }
      }

      // Assert
      final state0 = await checkReportState(supabase, ids[0]);
      final state1 = await checkReportState(supabase, ids[1]);
      final state2 = await checkReportState(supabase, ids[2]);

      expect(state0.exists, isTrue); // OK
      expect(state1.exists, isFalse); // Falló, NO hay datos parciales
      expect(state2.exists, isTrue); // OK

      final completed =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.completed);
      final stillPending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);

      expect(completed.length, equals(2));
      expect(stillPending.length, equals(1));
    });
  });

  // ==========================================================================
  // TESTS: INTEGRIDAD
  // ==========================================================================

  group('[ATOMICITY] DELETE CASCADE', () {
    test('eliminar reporte elimina todas las relaciones (via DB directa)',
        () async {
      final localId = 'cascade_${DateTime.now().millisecondsSinceEpoch}';
      // No añadir a cleanup - lo borramos en el test

      final draft = createTestDraft(
        localId: localId,
        ph: 7.2,
        cloro: 1.5,
        tareaIds: [_testTareaId],
      );

      // Crear con el cliente normal (piletero) via RPC
      final result =
          await submitReportViaRpc(supabase: supabase, draft: draft);
      final reporteId = result['reporte_id'] as int;

      var state = await checkReportState(supabase, localId);
      expect(state.isComplete, isTrue);
      expect(state.medicionCount, equals(2));
      expect(state.tareaCount, equals(1));

      // Eliminar via docker exec (simula operación de mantenimiento/admin)
      // Esto es lo que haría un DBA o una Edge Function con service_role
      final deleteResult = await Process.run('docker', [
        'exec',
        _dbContainer,
        'psql',
        '-U',
        'postgres',
        '-d',
        'postgres',
        '-c',
        'DELETE FROM pileteria.reportes WHERE id = $reporteId',
      ]);

      expect(deleteResult.exitCode, equals(0),
          reason: 'DELETE debe ejecutarse correctamente: ${deleteResult.stderr}');

      // Verificar CASCADE - el reporte y todas sus relaciones deben desaparecer
      state = await checkReportState(supabase, localId);
      expect(state.exists, isFalse, reason: 'Reporte debe estar eliminado');

      // Verificar que no quedaron mediciones huérfanas (via psql)
      final checkMediciones = await Process.run('docker', [
        'exec',
        _dbContainer,
        'psql',
        '-U',
        'postgres',
        '-d',
        'postgres',
        '-t',
        '-c',
        'SELECT COUNT(*) FROM pileteria.reporte_mediciones WHERE reporte_id = $reporteId',
      ]);
      final medicionCount = int.tryParse(checkMediciones.stdout.toString().trim()) ?? -1;
      expect(medicionCount, equals(0),
          reason: 'CASCADE debe eliminar mediciones');

      // Verificar que no quedaron tareas huérfanas
      final checkTareas = await Process.run('docker', [
        'exec',
        _dbContainer,
        'psql',
        '-U',
        'postgres',
        '-d',
        'postgres',
        '-t',
        '-c',
        'SELECT COUNT(*) FROM pileteria.reporte_tareas WHERE reporte_id = $reporteId',
      ]);
      final tareaCount = int.tryParse(checkTareas.stdout.toString().trim()) ?? -1;
      expect(tareaCount, equals(0),
          reason: 'CASCADE debe eliminar tareas');
    });
  });
}
