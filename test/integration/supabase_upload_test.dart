// test/integration/supabase_upload_test.dart
//
// Tests de integración para subida de reportes a Supabase.
//
// IMPORTANTE: Estos tests requieren Supabase CLI local corriendo.

// ignore_for_file: depend_on_referenced_packages, unused_local_variable
//   cd gustagua && supabase start
//   .\scripts\reset-supabase.ps1
//
// Ejecutar:
//   flutter test test/integration/supabase_upload_test.dart
//
// Tags: [UPLOAD] para tests de subida, [ROLLBACK] para tests de atomicidad

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase/supabase.dart';

import 'package:gpg/infra/storage/adapters/adapters.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/datasources/impl/queue_local_datasource_impl.dart';
import 'package:gpg/domain/repositories/queue_repository.dart' as domain;

// ============================================================================
// CONFIGURACIÓN DE SUPABASE LOCAL
// ============================================================================

const _supabaseUrl = 'http://localhost:54321';
const _supabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZS1kZW1vIiwicm9sZSI6ImFub24iLCJleHAiOjE5ODM4MTI5OTZ9.CRXP1A7WOeoJeXxjNni43kdQwgnWNReilDMblYTn_I0';
const _debugEmail = 'debug@debug.com';
const _debugPassword = 'debug';

// IDs de test (deben existir en seeds)
const _testPiscinaId = '1'; // Piscina Principal del Hotel Sol
const _testMedicionTipoPhId = 1;
const _testMedicionTipoCloroId = 2;
const _testTareaId = 1; // Barrefondo

// ============================================================================
// HELPERS PARA TESTS
// ============================================================================

/// Sube un reporte usando la función RPC atómica (como lo hace el worker).
///
/// La RPC establece piletero_id = auth.uid() automáticamente y es idempotente
/// (retorna already_exists: true si ya existe con ese client_local_id).
Future<Map<String, dynamic>> submitReportViaRpc({
  required SupabaseClient supabase,
  required ReportDraftModel draft,
  List<String> imageUrls = const [],
}) async {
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

/// Helper para crear un ReportDraftModel de prueba.
ReportDraftModel createTestDraft({
  required String localId,
  required String piscinaId,
  double? ph,
  double? cloro,
  String? observacion,
  List<int> tareaIds = const [],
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

  final tareas = tareaIds
      .map((id) => DraftTareaItem(
            tareaId: id.toString(),
            completada: true,
          ))
      .toList();

  return ReportDraftModel(
    localId: localId,
    piscinaId: piscinaId,
    cuentaId: '1',
    fechaVisita: DateTime.now(),
    mediciones: mediciones,
    tareas: tareas,
    observacionGeneral: observacion,
    status: DraftStatus.complete,
    createdAt: DateTime.now(),
    updatedAt: DateTime.now(),
  );
}

/// Helper para limpiar reportes de test en Supabase.
Future<void> cleanupTestReports(
  SupabaseClient supabase,
  List<String> clientLocalIds,
) async {
  for (final localId in clientLocalIds) {
    try {
      await supabase
          .schema('pileteria')
          .from('reportes')
          .delete()
          .eq('client_local_id', localId);
    } catch (_) {
      // Ignorar si no existe
    }
  }
}

/// Verifica que un reporte existe en Supabase con los datos correctos.
Future<Map<String, dynamic>?> fetchReportFromSupabase(
  SupabaseClient supabase,
  String clientLocalId,
) async {
  final result = await supabase
      .schema('pileteria')
      .from('reportes')
      .select('''
        id,
        piscina_id,
        piletero_id,
        estado,
        observaciones,
        realizado_en,
        client_local_id,
        created_at
      ''')
      .eq('client_local_id', clientLocalId)
      .maybeSingle();
  return result;
}

/// Verifica las mediciones de un reporte en Supabase.
Future<List<Map<String, dynamic>>> fetchMedicionesFromSupabase(
  SupabaseClient supabase,
  int reporteId,
) async {
  final result = await supabase
      .schema('pileteria')
      .from('reporte_mediciones')
      .select('*')
      .eq('reporte_id', reporteId);
  return List<Map<String, dynamic>>.from(result);
}

/// Verifica las tareas de un reporte en Supabase.
Future<List<Map<String, dynamic>>> fetchTareasFromSupabase(
  SupabaseClient supabase,
  int reporteId,
) async {
  final result = await supabase
      .schema('pileteria')
      .from('reporte_tareas')
      .select('*')
      .eq('reporte_id', reporteId);
  return List<Map<String, dynamic>>.from(result);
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

  // IDs de reportes creados durante los tests (para cleanup)
  final createdLocalIds = <String>[];

  setUpAll(() async {
    // Inicializar Hive en modo test
    Hive.init('./test_hive_supabase');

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

    // Usar cliente directo (sin Supabase.initialize que requiere WidgetsBinding)
    supabase = SupabaseClient(_supabaseUrl, _supabaseAnonKey);

    // Autenticar con usuario debug
    await supabase.auth.signInWithPassword(
      email: _debugEmail,
      password: _debugPassword,
    );
  });

  setUp(() async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    draftsBox =
        await Hive.openBox<ReportDraftModel>('test_drafts_sb_$timestamp');
    queueBox = await Hive.openBox<QueueItemModel>('test_queue_sb_$timestamp');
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
    // Limpiar reportes creados
    await cleanupTestReports(supabase, createdLocalIds);
    await supabase.auth.signOut();
    await Hive.deleteFromDisk();
  });

  // ==========================================================================
  // TESTS DE SUBIDA EXITOSA
  // ==========================================================================

  group('[UPLOAD] Subida exitosa a Supabase', () {
    test('reporte con mediciones se sube correctamente y datos coinciden',
        () async {
      // Arrange
      final localId = 'test_upload_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.4,
        cloro: 1.8,
        observacion: 'Test de subida automatizado',
      );

      // Act - Usar RPC atómica (como lo hace el worker real)
      final result = await submitReportViaRpc(
        supabase: supabase,
        draft: draft,
      );

      // Assert - Verificar respuesta de la RPC
      expect(result['success'], isTrue);
      expect(result['already_exists'], isFalse);
      final reporteId = result['reporte_id'] as int;

      // Assert - Verificar datos en Supabase
      final savedReport = await fetchReportFromSupabase(supabase, localId);
      expect(savedReport, isNotNull);
      expect(savedReport!['piscina_id'], equals(int.parse(_testPiscinaId)));
      expect(savedReport['estado'], equals('bueno'));
      expect(savedReport['observaciones'], equals('Test de subida automatizado'));
      expect(savedReport['client_local_id'], equals(localId));
      // La RPC establece piletero_id automáticamente
      expect(savedReport['piletero_id'], isNotNull);

      // Verificar mediciones
      final mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      expect(mediciones.length, equals(2));

      final phMedicion = mediciones.firstWhere(
        (m) => m['medicion_tipo_id'] == _testMedicionTipoPhId,
      );
      expect(phMedicion['valor_decimal'], equals(7.4));

      final cloroMedicion = mediciones.firstWhere(
        (m) => m['medicion_tipo_id'] == _testMedicionTipoCloroId,
      );
      expect(cloroMedicion['valor_decimal'], equals(1.8));
    });

    test('reporte con tareas se sube correctamente', () async {
      // Arrange
      final localId = 'test_tareas_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.2,
        observacion: 'Test con tareas',
        tareaIds: [_testTareaId],
      );

      // Act - Usar RPC atómica
      final result = await submitReportViaRpc(
        supabase: supabase,
        draft: draft,
      );

      // Assert
      expect(result['success'], isTrue);
      expect((result['counts'] as Map)['tareas'], equals(1));

      final reporteId = result['reporte_id'] as int;
      final tareas = await fetchTareasFromSupabase(supabase, reporteId);
      expect(tareas.length, equals(1));
      expect(tareas.first['tarea_id'], equals(_testTareaId));
    });

    test('múltiples reportes se suben correctamente', () async {
      // Arrange
      final localIds = <String>[];
      for (var i = 0; i < 3; i++) {
        final localId = 'test_multi_${i}_${DateTime.now().millisecondsSinceEpoch}';
        localIds.add(localId);
        createdLocalIds.add(localId);
      }

      // Act - Subir 3 reportes usando RPC atómica
      for (var i = 0; i < localIds.length; i++) {
        final draft = createTestDraft(
          localId: localIds[i],
          piscinaId: _testPiscinaId,
          ph: 7.0 + (i * 0.2), // 7.0, 7.2, 7.4
          cloro: null,
          observacion: 'Reporte $i',
        );

        final result = await submitReportViaRpc(
          supabase: supabase,
          draft: draft,
        );
        expect(result['success'], isTrue);
      }

      // Assert
      for (var i = 0; i < localIds.length; i++) {
        final report = await fetchReportFromSupabase(supabase, localIds[i]);
        expect(report, isNotNull);
        expect(report!['observaciones'], equals('Reporte $i'));
      }
    });
  });

  // ==========================================================================
  // TESTS DE IDEMPOTENCIA
  // ==========================================================================

  group('[UPLOAD] Idempotencia con client_local_id', () {
    test('reporte duplicado retorna already_exists y no crea nuevo registro',
        () async {
      // Arrange
      final localId = 'test_idem_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.2,
        observacion: 'Primera subida',
      );

      // Act - Primera subida via RPC
      final firstResult = await submitReportViaRpc(
        supabase: supabase,
        draft: draft,
      );

      expect(firstResult['success'], isTrue);
      expect(firstResult['already_exists'], isFalse);
      final firstId = firstResult['reporte_id'] as int;

      // Act - Segunda subida con mismo client_local_id (idempotencia)
      final secondResult = await submitReportViaRpc(
        supabase: supabase,
        draft: draft,
      );

      // Assert - La RPC detecta duplicado y retorna el existente
      expect(secondResult['success'], isTrue);
      expect(secondResult['already_exists'], isTrue);
      expect(secondResult['reporte_id'], equals(firstId));

      // Verificar que solo hay uno en DB
      final allWithId = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId);

      expect(allWithId.length, equals(1));
    });

    test('RPC maneja idempotencia - segunda llamada retorna already_exists',
        () async {
      // Este test verifica que la RPC es idempotente:
      // Al llamar dos veces con el mismo client_local_id,
      // la segunda llamada retorna already_exists: true sin error.

      final localId = 'test_unique_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.2,
        observacion: 'Primera',
      );

      // Act - Primera subida
      final first = await submitReportViaRpc(supabase: supabase, draft: draft);
      expect(first['success'], isTrue);
      expect(first['already_exists'], isFalse);

      // Act - Segunda subida con mismo localId
      final second = await submitReportViaRpc(supabase: supabase, draft: draft);

      // Assert - No lanza excepción, retorna already_exists
      expect(second['success'], isTrue);
      expect(second['already_exists'], isTrue);
      expect(second['reporte_id'], equals(first['reporte_id']));
    });
  });

  // ==========================================================================
  // TESTS DE ATOMICIDAD Y ROLLBACK
  // ==========================================================================

  group('[ROLLBACK] Atomicidad de subida', () {
    test(
        'SKIP: fallo parcial ya no es posible - la RPC es atómica',
        skip: 'La RPC submit_reporte es atómica: todo o nada. '
            'No puede haber reportes huérfanos. '
            'Ver worker_atomicity_test.dart para tests de atomicidad.',
        () async {
      // Este escenario ya NO es posible con la RPC atómica:
      // - Antes: insert reporte -> fallo -> reporte sin mediciones (huérfano)
      // - Ahora: RPC atómica hace todo o nada en una transacción
      //
      // El test de atomicidad real está en worker_atomicity_test.dart
    });

    test(
        'ON DELETE CASCADE limpia mediciones y tareas al eliminar reporte',
        skip: 'RLS no permite DELETE de reportes desde cliente móvil. '
            'El CASCADE funciona a nivel DB pero el delete está bloqueado por políticas. '
            'Este comportamiento es correcto: pileteros no deben poder borrar reportes.',
        () async {
      // NOTA: Este test verificaba que ON DELETE CASCADE funciona,
      // pero ahora RLS bloquea el DELETE de reportes desde el cliente.
      // El CASCADE sigue funcionando a nivel DB (verificable con service_role).
      //
      // El test original creaba un reporte, lo eliminaba, y verificaba
      // que las mediciones y tareas hijas también se eliminaban.
      //
      // Para verificar CASCADE, usar psql o un test con service_role key.
    });
  });

  // ==========================================================================
  // TESTS DE COLA CON SUPABASE
  // ==========================================================================

  group('[QUEUE] Cola de subida con verificación en Supabase', () {
    test('item encolado se procesa y datos llegan a Supabase', () async {
      // Arrange
      final localId = 'test_queue_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      // Guardar draft localmente
      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.3,
        observacion: 'Test desde cola',
      );
      await draftsBox.put(localId, draft);

      // Encolar
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_$localId',
        reporteId: localId,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Act - Simular procesamiento del worker
      final pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(1));

      final item = pending.first;
      final localDraft = draftsBox.get(item.reporteId);
      expect(localDraft, isNotNull);

      // Subir a Supabase usando RPC atómica (como lo hace el worker real)
      final result = await submitReportViaRpc(
        supabase: supabase,
        draft: localDraft!,
      );

      expect(result['success'], isTrue);
      final reporteId = result['reporte_id'] as int;

      // Marcar como completado
      await queueDataSource.updateStatus(
          item.id, domain.QueueItemStatus.completed);

      // Assert - Verificar en Supabase
      final saved = await fetchReportFromSupabase(supabase, localId);
      expect(saved, isNotNull);

      // Verificar medición de pH
      final mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      final phMedicion = mediciones.firstWhere(
        (m) => m['medicion_tipo_id'] == _testMedicionTipoPhId,
      );
      expect(phMedicion['valor_decimal'], equals(7.3));

      // Verificar cola vacía
      final pendingAfter =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pendingAfter, isEmpty);
    });

    test('item con error incrementa contador y puede reintentar', () async {
      // Arrange
      final localId =
          'test_queue_error_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final draft = createTestDraft(
        localId: localId,
        piscinaId: _testPiscinaId,
        ph: 7.2,
        observacion: 'Test error handling',
      );
      await draftsBox.put(localId, draft);

      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_err_$localId',
        reporteId: localId,
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Act - Simular 3 errores
      for (var i = 0; i < 3; i++) {
        await queueDataSource.incrementAttemptCount('q_err_$localId');
      }

      // Assert
      final items = await queueDataSource.getAllItems();
      final errorItem = items.firstWhere((i) => i.id == 'q_err_$localId');
      expect(errorItem.attemptCount, equals(3));
      expect(errorItem.status, equals(domain.QueueItemStatus.pending));

      // Simular reintento exitoso usando RPC
      final result = await submitReportViaRpc(
        supabase: supabase,
        draft: draft,
      );
      expect(result['success'], isTrue);

      await queueDataSource.updateStatus(
          'q_err_$localId', domain.QueueItemStatus.completed);

      // Verificar completado
      final completed =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.completed);
      expect(completed.any((i) => i.id == 'q_err_$localId'), isTrue);

      // Verificar en Supabase
      final saved = await fetchReportFromSupabase(supabase, localId);
      expect(saved, isNotNull);
    });

    test('item con max reintentos se marca como failed', () async {
      // Arrange
      const maxRetries = 5;
      await queueDataSource.saveQueueItem(domain.QueueItem(
        id: 'q_max_fail',
        reporteId: 'report_max_fail',
        status: domain.QueueItemStatus.pending,
        createdAt: DateTime.now(),
      ));

      // Act - Exceder max reintentos
      for (var i = 0; i < maxRetries; i++) {
        await queueDataSource.incrementAttemptCount('q_max_fail');
      }
      await queueDataSource.updateStatus(
        'q_max_fail',
        domain.QueueItemStatus.failed,
        errorMessage: 'Max retries exceeded after $maxRetries attempts',
      );

      // Assert
      final failed =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.failed);
      expect(failed.length, equals(1));
      expect(failed.first.id, equals('q_max_fail'));
      expect(failed.first.errorMessage, contains('Max retries'));
    });
  });

  // ==========================================================================
  // TESTS DE RECONEXIÓN
  // ==========================================================================

  group('[RECONNECT] Reconexión después de pérdida de conexión', () {
    test('reportes encolados offline se suben al reconectar', () async {
      // Este test simula el flujo completo:
      // 1. Usuario crea reportes sin conexión
      // 2. Se encolan localmente
      // 3. Al reconectar, se suben a Supabase via RPC

      final localIds = <String>[];
      for (var i = 0; i < 2; i++) {
        final localId =
            'test_reconnect_${i}_${DateTime.now().millisecondsSinceEpoch}';
        localIds.add(localId);
        createdLocalIds.add(localId);

        // 1. Crear draft offline
        final draft = createTestDraft(
          localId: localId,
          piscinaId: _testPiscinaId,
          ph: 7.0 + (i * 0.1),
          observacion: 'Offline $i',
        );
        await draftsBox.put(localId, draft);

        // 2. Encolar
        await queueDataSource.saveQueueItem(domain.QueueItem(
          id: 'q_reconnect_$i',
          reporteId: localId,
          status: domain.QueueItemStatus.pending,
          createdAt: DateTime.now().add(Duration(seconds: i)),
        ));
      }

      // Verificar cola con 2 items
      var pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending.length, equals(2));

      // 3. "Reconectar" - procesar cola usando RPC atómica
      for (final item in pending) {
        final draft = draftsBox.get(item.reporteId);
        if (draft == null) continue;

        // Subir reporte via RPC (como lo hace el worker real)
        final result = await submitReportViaRpc(
          supabase: supabase,
          draft: draft,
        );

        expect(result['success'], isTrue);

        await queueDataSource.updateStatus(
            item.id, domain.QueueItemStatus.completed);
      }

      // Assert - Todos subidos
      pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);
      expect(pending, isEmpty);

      // Verificar en Supabase
      for (final localId in localIds) {
        final saved = await fetchReportFromSupabase(supabase, localId);
        expect(saved, isNotNull, reason: 'Reporte $localId no encontrado');
      }
    });
  });

  // ==========================================================================
  // TESTS DE DATOS PARCIALES (EDGE CASES)
  // ==========================================================================

  group('[FALLBACK] Recuperación de datos parciales', () {
    test(
        'SKIP: reporte parcial ya no es posible - la RPC es atómica',
      skip: 'La RPC submit_reporte es atómica: inserta reporte y sus relaciones '
        'en una sola transacción. Si falla, no queda nada. '
        'Puede existir un reporte válido sin mediciones si se envía vacío. '
            'Ver worker_atomicity_test.dart para tests de atomicidad.',
        () async {
      // Escenario ANTIGUO (ya no posible):
      // El worker insertó el reporte pero falló al insertar mediciones.
      // El siguiente intento detecta que el reporte existe pero no tiene mediciones.
      //
      // Con la RPC atómica, esto NO puede pasar:
      // - Si la RPC falla, no se crea nada (rollback)
      // - Si la RPC tiene éxito, todo está completo
    });

    test('worker puede continuar con siguiente item si uno falla', () async {
      // Escenario: Hay 3 items en cola, el segundo falla, el tercero se procesa

      final localIds = <String>[];
      for (var i = 0; i < 3; i++) {
        final localId = 'test_continue_${i}_${DateTime.now().millisecondsSinceEpoch}';
        localIds.add(localId);
        if (i != 1) {
          // No agregar el que va a fallar al cleanup
          createdLocalIds.add(localId);
        }

        final draft = createTestDraft(
          localId: localId,
          piscinaId: _testPiscinaId,
          ph: 7.2,
          observacion: 'Continue test $i',
        );
        await draftsBox.put(localId, draft);

        await queueDataSource.saveQueueItem(domain.QueueItem(
          id: 'q_continue_$i',
          reporteId: localId,
          status: domain.QueueItemStatus.pending,
          createdAt: DateTime.now().add(Duration(seconds: i)),
        ));
      }

      // Procesar cola (el item 1 "falla")
      final pending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);

      for (var i = 0; i < pending.length; i++) {
        final item = pending[i];
        final draft = draftsBox.get(item.reporteId);

        try {
          if (i == 1) {
            // Simular fallo (ej: sin conexión, error de red)
            throw Exception('Simulated failure');
          }

          // Subir via RPC atómica
          final result = await submitReportViaRpc(
            supabase: supabase,
            draft: draft!,
          );
          expect(result['success'], isTrue);

          await queueDataSource.updateStatus(
              item.id, domain.QueueItemStatus.completed);
        } catch (_) {
          await queueDataSource.incrementAttemptCount(item.id);
        }
      }

      // Assert
      final completed =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.completed);
      final stillPending =
          await queueDataSource.getItemsByStatus(domain.QueueItemStatus.pending);

      expect(completed.length, equals(2)); // Items 0 y 2
      expect(stillPending.length, equals(1)); // Item 1 sigue pendiente

      // Verificar que los exitosos están en Supabase
      final saved0 = await fetchReportFromSupabase(supabase, localIds[0]);
      final saved1 = await fetchReportFromSupabase(supabase, localIds[1]);
      final saved2 = await fetchReportFromSupabase(supabase, localIds[2]);

      expect(saved0, isNotNull);
      expect(saved1, isNull); // Este falló
      expect(saved2, isNotNull);
    });
  });
}
