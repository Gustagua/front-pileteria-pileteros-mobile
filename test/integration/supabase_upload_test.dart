// test/integration/supabase_upload_test.dart
//
// Tests de integración para subida de reportes a Supabase.
//
// IMPORTANTE: Estos tests requieren Supabase CLI local corriendo.
//   cd gustagua && supabase start
//   .\scripts\reset-supabase.ps1
//
// Ejecutar:
//   flutter test test/integration/supabase_upload_test.dart
//
// Tags: [UPLOAD] para tests de subida, [ROLLBACK] para tests de atomicidad

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:gpg_mobile/infra/storage/adapters/adapters.dart';
import 'package:gpg_mobile/data/services/report_draft_service.dart';
import 'package:gpg_mobile/data/datasources/impl/queue_local_datasource_impl.dart';
import 'package:gpg_mobile/domain/repositories/queue_repository.dart' as domain;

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
        reactivo_ph,
        reactivo_cloro,
        sal_ppm,
        temperatura,
        porcentaje_produccion,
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
// MOCK DE SUPABASE CLIENT CON FALLO CONTROLADO
// ============================================================================

/// Cliente Supabase que puede simular fallos en operaciones específicas.
class FailableSupabaseClient {
  FailableSupabaseClient(this._realClient);

  final SupabaseClient _realClient;

  bool failOnInsertMediciones = false;
  bool failOnInsertTareas = false;
  bool failOnInsertItems = false;
  bool failOnInsertImagenes = false;

  int insertMedicionesCallCount = 0;
  int insertTareasCallCount = 0;

  SupabaseClient get client => _realClient;

  /// Inserta mediciones con posibilidad de fallo controlado.
  Future<void> insertMediciones(
    int reporteId,
    List<Map<String, dynamic>> payload,
  ) async {
    insertMedicionesCallCount++;
    if (failOnInsertMediciones) {
      throw Exception('Simulated network failure on insert mediciones');
    }
    await _realClient
        .schema('pileteria')
        .from('reporte_mediciones')
        .insert(payload);
  }

  /// Inserta tareas con posibilidad de fallo controlado.
  Future<void> insertTareas(
    int reporteId,
    List<Map<String, dynamic>> payload,
  ) async {
    insertTareasCallCount++;
    if (failOnInsertTareas) {
      throw Exception('Simulated network failure on insert tareas');
    }
    await _realClient
        .schema('pileteria')
        .from('reporte_tareas')
        .insert(payload);
  }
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

    // Inicializar Supabase
    await Supabase.initialize(
      url: _supabaseUrl,
      anonKey: _supabaseAnonKey,
    );
    supabase = Supabase.instance.client;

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

      // Act - Simular subida manual (sin worker)
      final payload = {
        'piscina_id': int.parse(draft.piscinaId),
        'estado': 'enviado',
        'reactivo_ph': 7.4,
        'reactivo_cloro': 1.8,
        'observaciones': draft.observacionGeneral,
        'realizado_en': draft.createdAt.toIso8601String(),
        'client_local_id': localId,
      };

      final inserted = await supabase
          .schema('pileteria')
          .from('reportes')
          .insert(payload)
          .select('id')
          .single();

      final reporteId = inserted['id'] as int;

      // Insertar mediciones
      final medicionesPayload = [
        {
          'reporte_id': reporteId,
          'medicion_tipo_id': _testMedicionTipoPhId,
          'valor_decimal': 7.4,
        },
        {
          'reporte_id': reporteId,
          'medicion_tipo_id': _testMedicionTipoCloroId,
          'valor_decimal': 1.8,
        },
      ];
      await supabase
          .schema('pileteria')
          .from('reporte_mediciones')
          .insert(medicionesPayload);

      // Assert - Verificar datos en Supabase
      final savedReport = await fetchReportFromSupabase(supabase, localId);
      expect(savedReport, isNotNull);
      expect(savedReport!['piscina_id'], equals(int.parse(_testPiscinaId)));
      expect(savedReport['estado'], equals('enviado'));
      expect(savedReport['reactivo_ph'], equals(7.4));
      expect(savedReport['reactivo_cloro'], equals(1.8));
      expect(savedReport['observaciones'], equals('Test de subida automatizado'));
      expect(savedReport['client_local_id'], equals(localId));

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

      // Act
      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'observaciones': 'Test con tareas',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      final inserted = await supabase
          .schema('pileteria')
          .from('reportes')
          .insert(payload)
          .select('id')
          .single();

      final reporteId = inserted['id'] as int;

      // Insertar tareas
      await supabase.schema('pileteria').from('reporte_tareas').insert([
        {'reporte_id': reporteId, 'tarea_id': _testTareaId},
      ]);

      // Assert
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

      // Act - Subir 3 reportes
      for (var i = 0; i < localIds.length; i++) {
        final payload = {
          'piscina_id': int.parse(_testPiscinaId),
          'estado': 'enviado',
          'reactivo_ph': 7.0 + (i * 0.2), // 7.0, 7.2, 7.4
          'observaciones': 'Reporte $i',
          'realizado_en': DateTime.now().toIso8601String(),
          'client_local_id': localIds[i],
        };

        await supabase.schema('pileteria').from('reportes').insert(payload);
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
    test('reporte duplicado no crea nuevo registro', () async {
      // Arrange
      final localId = 'test_idem_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'reactivo_ph': 7.2,
        'observaciones': 'Primera subida',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      // Act - Primera subida
      await supabase.schema('pileteria').from('reportes').insert(payload);

      // Verificar que existe
      final existing = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId)
          .maybeSingle();

      expect(existing, isNotNull);
      final firstId = existing!['id'];

      // Act - Intentar segunda subida (como haría el worker)
      final existingCheck = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId)
          .maybeSingle();

      // Assert - Debería encontrar el existente y NO crear nuevo
      expect(existingCheck, isNotNull);
      expect(existingCheck!['id'], equals(firstId));

      // Verificar que solo hay uno
      final allWithId = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId);

      expect(allWithId.length, equals(1));
    });

    test('constraint UNIQUE impide duplicados forzados', () async {
      // Arrange
      final localId = 'test_unique_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'observaciones': 'Primera',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      // Act - Primera subida
      await supabase.schema('pileteria').from('reportes').insert(payload);

      // Act/Assert - Segunda subida debería fallar
      expect(
        () => supabase.schema('pileteria').from('reportes').insert(payload),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  // ==========================================================================
  // TESTS DE ATOMICIDAD Y ROLLBACK
  // ==========================================================================

  group('[ROLLBACK] Atomicidad de subida', () {
    test('si falla insertar mediciones, el reporte NO debería quedar huérfano',
        () async {
      // Nota: Este test verifica que si hay un fallo parcial,
      // el sistema puede manejar la recuperación.
      //
      // En el worker actual, si falla _insertMediciones después de
      // insertar el reporte, el reporte queda en DB sin mediciones.
      // El worker reintenta, pero el reporte ya existe (idempotencia),
      // por lo que las mediciones nunca se insertan.
      //
      // Esto es un BUG potencial que este test documenta.

      final localId = 'test_rollback_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      // Simular: reporte insertado, mediciones fallidas
      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'reactivo_ph': 7.5,
        'observaciones': 'Test rollback',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      // Insertar reporte
      final inserted = await supabase
          .schema('pileteria')
          .from('reportes')
          .insert(payload)
          .select('id')
          .single();

      final reporteId = inserted['id'] as int;

      // Simular fallo al insertar mediciones (no hacemos nada)
      // En el worker real, aquí habría un throw

      // Verificar estado: reporte existe sin mediciones
      final report = await fetchReportFromSupabase(supabase, localId);
      expect(report, isNotNull);

      final mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      expect(mediciones, isEmpty); // Las mediciones nunca se insertaron

      // Este es el escenario de fallo parcial.
      // El sistema debería poder recuperarse en el siguiente intento.
      // Verificar que el siguiente intento puede completar las mediciones.

      // "Reintento" - insertar mediciones
      await supabase.schema('pileteria').from('reporte_mediciones').insert([
        {
          'reporte_id': reporteId,
          'medicion_tipo_id': _testMedicionTipoPhId,
          'valor_decimal': 7.5,
        },
      ]);

      final medicionesAfterRetry =
          await fetchMedicionesFromSupabase(supabase, reporteId);
      expect(medicionesAfterRetry.length, equals(1));
    });

    test(
        'ON DELETE CASCADE limpia mediciones y tareas al eliminar reporte',
        () async {
      // Arrange
      final localId = 'test_cascade_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      // Crear reporte completo
      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'observaciones': 'Test cascade',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      final inserted = await supabase
          .schema('pileteria')
          .from('reportes')
          .insert(payload)
          .select('id')
          .single();

      final reporteId = inserted['id'] as int;

      // Insertar mediciones y tareas
      await supabase.schema('pileteria').from('reporte_mediciones').insert([
        {
          'reporte_id': reporteId,
          'medicion_tipo_id': _testMedicionTipoPhId,
          'valor_decimal': 7.2,
        },
      ]);
      await supabase.schema('pileteria').from('reporte_tareas').insert([
        {'reporte_id': reporteId, 'tarea_id': _testTareaId},
      ]);

      // Verificar que existen
      var mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      var tareas = await fetchTareasFromSupabase(supabase, reporteId);
      expect(mediciones.length, equals(1));
      expect(tareas.length, equals(1));

      // Act - Eliminar reporte
      await supabase
          .schema('pileteria')
          .from('reportes')
          .delete()
          .eq('id', reporteId);

      // Assert - CASCADE debe eliminar hijos
      mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      tareas = await fetchTareasFromSupabase(supabase, reporteId);
      expect(mediciones, isEmpty);
      expect(tareas, isEmpty);

      // Remover de cleanup ya que fue eliminado
      createdLocalIds.remove(localId);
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

      // Subir a Supabase
      final payload = {
        'piscina_id': int.parse(localDraft!.piscinaId),
        'estado': 'enviado',
        'reactivo_ph': 7.3,
        'observaciones': localDraft.observacionGeneral,
        'realizado_en': localDraft.createdAt.toIso8601String(),
        'client_local_id': localId,
      };

      await supabase.schema('pileteria').from('reportes').insert(payload);

      // Marcar como completado
      await queueDataSource.updateStatus(
          item.id, domain.QueueItemStatus.completed);

      // Assert - Verificar en Supabase
      final saved = await fetchReportFromSupabase(supabase, localId);
      expect(saved, isNotNull);
      expect(saved!['reactivo_ph'], equals(7.3));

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

      // Simular reintento exitoso
      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'observaciones': draft.observacionGeneral,
        'realizado_en': draft.createdAt.toIso8601String(),
        'client_local_id': localId,
      };
      await supabase.schema('pileteria').from('reportes').insert(payload);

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
      // 3. Al reconectar, se suben a Supabase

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

      // 3. "Reconectar" - procesar cola
      for (final item in pending) {
        final draft = draftsBox.get(item.reporteId);
        if (draft == null) continue;

        // Subir
        final payload = {
          'piscina_id': int.parse(draft.piscinaId),
          'estado': 'enviado',
          'reactivo_ph': draft.mediciones
              .firstWhere((m) => m.medicionTipoId == _testMedicionTipoPhId)
              .valorNumerico,
          'observaciones': draft.observacionGeneral,
          'realizado_en': draft.createdAt.toIso8601String(),
          'client_local_id': item.reporteId,
        };
        await supabase.schema('pileteria').from('reportes').insert(payload);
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
        'reporte sin mediciones puede completarse en segundo intento',
        () async {
      // Escenario: El worker insertó el reporte pero falló al insertar mediciones.
      // El siguiente intento detecta que el reporte existe pero no tiene mediciones.

      final localId = 'test_partial_${DateTime.now().millisecondsSinceEpoch}';
      createdLocalIds.add(localId);

      // 1. Primer intento: solo reporte (simular fallo antes de mediciones)
      final payload = {
        'piscina_id': int.parse(_testPiscinaId),
        'estado': 'enviado',
        'reactivo_ph': 7.4,
        'reactivo_cloro': 2.0,
        'observaciones': 'Parcial',
        'realizado_en': DateTime.now().toIso8601String(),
        'client_local_id': localId,
      };

      final inserted = await supabase
          .schema('pileteria')
          .from('reportes')
          .insert(payload)
          .select('id')
          .single();

      final reporteId = inserted['id'] as int;

      // Verificar: reporte existe, sin mediciones
      var mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      expect(mediciones, isEmpty);

      // 2. Segundo intento: detectar existente y completar mediciones
      final existing = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('id')
          .eq('client_local_id', localId)
          .maybeSingle();

      expect(existing, isNotNull);
      final existingId = existing!['id'] as int;

      // Verificar si ya tiene mediciones
      final existingMediciones =
          await fetchMedicionesFromSupabase(supabase, existingId);

      if (existingMediciones.isEmpty) {
        // Completar mediciones
        await supabase.schema('pileteria').from('reporte_mediciones').insert([
          {
            'reporte_id': existingId,
            'medicion_tipo_id': _testMedicionTipoPhId,
            'valor_decimal': 7.4,
          },
          {
            'reporte_id': existingId,
            'medicion_tipo_id': _testMedicionTipoCloroId,
            'valor_decimal': 2.0,
          },
        ]);
      }

      // Assert - Mediciones completadas
      mediciones = await fetchMedicionesFromSupabase(supabase, reporteId);
      expect(mediciones.length, equals(2));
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
            // Simular fallo
            throw Exception('Simulated failure');
          }

          final payload = {
            'piscina_id': int.parse(draft!.piscinaId),
            'estado': 'enviado',
            'observaciones': draft.observacionGeneral,
            'realizado_en': draft.createdAt.toIso8601String(),
            'client_local_id': item.reporteId,
          };
          await supabase.schema('pileteria').from('reportes').insert(payload);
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
