// lib/data/services/report_draft_service.dart
//
// Servicio centralizado para manejar borradores de reportes.
// Basado en el patrón del sistema legacy que funciona correctamente.

import 'package:hive/hive.dart';

import '../../infra/storage/adapters/report_draft_model.dart';

/// Estado del reporte para UI (similar al legacy).
enum ReportState {
  notStarted(0),  // No iniciado - estado normal
  inProgress(1),  // En progreso - amarillo, datos guardados
  completed(2);   // Completado - verde, reporte enviado

  const ReportState(this.value);
  final int value;

  static ReportState fromValue(int value) {
    return switch (value) {
      0 => ReportState.notStarted,
      1 => ReportState.inProgress,
      2 => ReportState.completed,
      _ => ReportState.notStarted,
    };
  }

  String get displayName {
    return switch (this) {
      ReportState.notStarted => 'No iniciado',
      ReportState.inProgress => 'En progreso',
      ReportState.completed => 'Completado',
    };
  }
}

/// Servicio para manejar borradores de reportes usando Hive.
///
/// Características clave:
/// - Un draft por piscina por día (key: piscinaId_YYYYMMDD)
/// - Estados claros: notStarted, inProgress, completed
/// - Auto-limpieza de drafts antiguos
/// - Estadísticas por cuenta
class ReportDraftService {
  ReportDraftService({required Box<ReportDraftModel> draftsBox})
      : _box = draftsBox;

  final Box<ReportDraftModel> _box;

  /// Genera la key única para un draft: "piscinaId_YYYYMMDD"
  /// Público para que el ViewModel pueda usarlo si necesita.
  String generateDraftKey(String piscinaId, [DateTime? date]) {
    final d = date ?? DateTime.now();
    final dateStr = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    return '${piscinaId}_$dateStr';
  }

  /// Parsea piscinaId desde una key de draft.
  String? _parsePiscinaIdFromKey(String key) {
    final parts = key.split('_');
    if (parts.length >= 2) {
      return parts[0];
    }
    return null;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CRUD DE DRAFTS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda o actualiza un borrador (bajo nivel).
  Future<void> saveDraftModel(ReportDraftModel draft) async {
    await _box.put(draft.localId, draft);
  }

  /// Obtiene el borrador de una piscina para hoy.
  /// Retorna null si no existe o si hay error de deserialización.
  ReportDraftModel? getDraft(String piscinaId, [DateTime? date]) {
    final key = generateDraftKey(piscinaId, date);
    try {
      return _box.get(key);
    } catch (e) {
      // Si hay error de deserialización, eliminar el draft corrupto
      _box.delete(key);
      return null;
    }
  }

  /// Obtiene o crea el borrador de una piscina para hoy.
  /// Si no existe, crea uno vacío.
  /// Si hay error de lectura, crea uno nuevo.
  ReportDraftModel getOrCreateDraft(String piscinaId, [String cuentaId = '', DateTime? date]) {
    final key = generateDraftKey(piscinaId, date);
    
    try {
      final existing = _box.get(key);
      if (existing != null) {
        return existing;
      }
    } catch (e) {
      // Error de deserialización - eliminar y crear nuevo
      _box.delete(key);
    }

    // Crear nuevo draft vacío
    final now = DateTime.now();
    final newDraft = ReportDraftModel(
      localId: key,
      piscinaId: piscinaId,
      cuentaId: cuentaId,
      fechaVisita: date ?? now,
      status: DraftStatus.empty,
      createdAt: now,
      updatedAt: now,
    );
    
    return newDraft;
  }

  /// Guarda datos de un draft de forma conveniente (alto nivel).
  /// Crea el draft si no existe, actualiza si existe.
  /// 
  /// NOTA: Para campos opcionales que se pasan explícitamente (ej: observacionGeneral),
  /// se guarda el valor tal cual, incluso si es null o vacío.
  /// Los campos que no se pasan se mantienen con su valor anterior.
  Future<ReportDraftModel> saveDraft({
    required String piscinaId,
    String cuentaId = '',
    List<DraftMedicionItem>? mediciones,
    List<DraftTareaItem>? tareas,
    List<DraftProductoItem>? productos,
    String? observacionGeneral,
    int? estadoPiscina,
    List<String>? fotosPaths,
    DateTime? date,
  }) async {
    final key = generateDraftKey(piscinaId, date);
    final existing = _box.get(key);
    final now = DateTime.now();
    
    // DEBUG: Log para verificar qué se está guardando
    // ignore: avoid_print
    print('[DraftService] saveDraft key=$key');
    // ignore: avoid_print
    print('[DraftService] mediciones recibidas: ${mediciones?.length ?? 0}');
    // ignore: avoid_print
    print('[DraftService] tareas recibidas: ${tareas?.length ?? 0}');
    
    ReportDraftModel draft;
    
    if (existing != null) {
      // Actualizar existente - usar valores pasados explícitamente
      draft = existing.copyWith(
        mediciones: mediciones ?? existing.mediciones,
        tareas: tareas ?? existing.tareas,
        productos: productos ?? existing.productos,
        // observacionGeneral siempre se actualiza con el valor pasado
        observacionGeneral: observacionGeneral,
        estadoPiscina: estadoPiscina ?? existing.estadoPiscina,
        fotosPaths: fotosPaths ?? existing.fotosPaths,
        status: DraftStatus.inProgress, // Tiene datos = in progress
        updatedAt: now,
      );
      // ignore: avoid_print
      print('[DraftService] UPDATED existing draft, mediciones=${draft.mediciones.length}, tareas=${draft.tareas.length}');
    } else {
      // Crear nuevo
      draft = ReportDraftModel(
        localId: key,
        piscinaId: piscinaId,
        cuentaId: cuentaId,
        fechaVisita: date ?? now,
        mediciones: mediciones ?? const [],
        tareas: tareas ?? const [],
        productos: productos ?? const [],
        observacionGeneral: observacionGeneral,
        estadoPiscina: estadoPiscina,
        fotosPaths: fotosPaths ?? const [],
        status: DraftStatus.inProgress,
        createdAt: now,
        updatedAt: now,
      );
      // ignore: avoid_print
      print('[DraftService] CREATED new draft, mediciones=${draft.mediciones.length}, tareas=${draft.tareas.length}');
    }
    
    await _box.put(key, draft);
    // Forzar flush a disco para que el worker pueda leerlo
    await _box.flush();
    return draft;
  }

  /// Elimina un borrador.
  Future<void> deleteDraft(String draftId) async {
    // ignore: avoid_print
    print('[DraftService] deleteDraft: $draftId');
    final exists = _box.containsKey(draftId);
    // ignore: avoid_print
    print('[DraftService] Key exists before delete: $exists');
    await _box.delete(draftId);
    final existsAfter = _box.containsKey(draftId);
    // ignore: avoid_print
    print('[DraftService] Key exists after delete: $existsAfter');
  }

  /// Elimina el borrador de una piscina para hoy.
  Future<void> deleteDraftByPiscina(String piscinaId, [DateTime? date]) async {
    final key = generateDraftKey(piscinaId, date);
    await _box.delete(key);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS POR CUENTA
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los borradores de una cuenta para hoy.
  List<ReportDraftModel> getDraftsByCuenta(String cuentaId, [DateTime? date]) {
    final d = date ?? DateTime.now();
    final dateStr = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    
    // ignore: avoid_print
    print('[DraftService] getDraftsByCuenta: cuentaId=$cuentaId, dateStr=$dateStr');
    // ignore: avoid_print
    print('[DraftService] Total drafts in box: ${_box.length}');
    
    // Listar todos los drafts para debugging
    for (final draft in _box.values) {
      // ignore: avoid_print
      print('[DraftService] Draft: localId=${draft.localId}, cuentaId=${draft.cuentaId}, status=${draft.status}');
    }
    
    return _box.values
        .where((draft) => 
            draft.cuentaId == cuentaId && 
            draft.localId.endsWith('_$dateStr'))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// Verifica si hay reportes en progreso para una cuenta.
  bool hasPendingReports(String cuentaId, [DateTime? date]) {
    final drafts = getDraftsByCuenta(cuentaId, date);
    return drafts.any((d) => d.status == DraftStatus.inProgress);
  }

  /// Obtiene estadísticas rápidas de una cuenta.
  Map<String, int> getQuickStats(String cuentaId, [DateTime? date]) {
    final drafts = getDraftsByCuenta(cuentaId, date);
    return {
      'notStarted': drafts.where((d) => d.status == DraftStatus.empty).length,
      'inProgress': drafts.where((d) => d.status == DraftStatus.inProgress).length,
      'completed': drafts.where((d) => d.status == DraftStatus.complete || d.status == DraftStatus.submitted).length,
    };
  }

  /// Obtiene estadísticas globales de todos los drafts de hoy.
  Map<String, int> getAllStats([DateTime? date]) {
    final d = date ?? DateTime.now();
    final dateStr = '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';
    
    final todayDrafts = _box.values
        .where((draft) => draft.localId.endsWith('_$dateStr'))
        .toList();
    
    return {
      'notStarted': todayDrafts.where((d) => d.status == DraftStatus.empty).length,
      'inProgress': todayDrafts.where((d) => d.status == DraftStatus.inProgress).length,
      'completed': todayDrafts.where((d) => d.status == DraftStatus.complete || d.status == DraftStatus.submitted).length,
      'total': todayDrafts.length,
    };
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS POR PISCINA
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el estado del reporte de una piscina.
  ReportState getReportState(String piscinaId, [DateTime? date]) {
    final draft = getDraft(piscinaId, date);
    if (draft == null) return ReportState.notStarted;
    
    return switch (draft.status) {
      DraftStatus.empty => ReportState.notStarted,
      DraftStatus.inProgress => ReportState.inProgress,
      DraftStatus.complete => ReportState.completed,
      DraftStatus.submitted => ReportState.completed,
    };
  }

  /// Obtiene los estados de todas las piscinas de una lista.
  Map<String, ReportState> getPoolStates(List<String> piscinaIds, [DateTime? date]) {
    final states = <String, ReportState>{};
    for (final id in piscinaIds) {
      states[id] = getReportState(id, date);
    }
    return states;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ACTUALIZACIÓN DE ESTADO
  // ══════════════════════════════════════════════════════════════════════════

  /// Marca un draft como en progreso (tiene datos).
  Future<ReportDraftModel> markInProgress(String piscinaId, String cuentaId, [DateTime? date]) async {
    var draft = getDraft(piscinaId, date);
    
    if (draft == null) {
      draft = getOrCreateDraft(piscinaId, cuentaId, date);
    }
    
    final updated = draft.copyWith(
      status: DraftStatus.inProgress,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
    return updated;
  }

  /// Marca un draft como completado.
  Future<void> markCompleted(String piscinaId, [DateTime? date]) async {
    final draft = getDraft(piscinaId, date);
    if (draft == null) return;
    
    final updated = draft.copyWith(
      status: DraftStatus.complete,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
  }

  /// Marca un draft como enviado.
  Future<void> markSubmitted(String piscinaId, [DateTime? date]) async {
    final draft = getDraft(piscinaId, date);
    if (draft == null) return;
    
    final updated = draft.copyWith(
      status: DraftStatus.submitted,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LIMPIEZA
  // ══════════════════════════════════════════════════════════════════════════

  /// Limpia los borradores completados de una cuenta (hoy).
  Future<void> clearCompletedDrafts(String cuentaId, [DateTime? date]) async {
    final drafts = getDraftsByCuenta(cuentaId, date);
    final completed = drafts.where(
      (d) => d.status == DraftStatus.complete || d.status == DraftStatus.submitted,
    );
    
    for (final draft in completed) {
      await deleteDraft(draft.localId);
    }
  }

  /// Limpia todos los borradores de una cuenta (hoy).
  Future<void> clearCuentaDrafts(String cuentaId, [DateTime? date]) async {
    // ignore: avoid_print
    print('[DraftService] clearCuentaDrafts: cuentaId=$cuentaId, date=$date');
    final drafts = getDraftsByCuenta(cuentaId, date);
    
    // Filtrar: NO eliminar drafts que están en cola de subida (status submitted)
    final toDelete = drafts.where((d) => d.status != DraftStatus.submitted).toList();
    
    // ignore: avoid_print
    print('[DraftService] Found ${drafts.length} drafts, ${toDelete.length} to clear (excluding submitted)');
    for (final draft in toDelete) {
      // ignore: avoid_print
      print('[DraftService] Clearing draft: ${draft.localId}, status=${draft.status}');
    }
    
    for (final draft in toDelete) {
      await deleteDraft(draft.localId);
    }
    
    await _box.flush();
    // ignore: avoid_print
    print('[DraftService] Flush complete. Remaining drafts: ${_box.length}');
  }

  /// Limpia borradores antiguos (más de N días).
  Future<void> cleanupOldDrafts({int days = 30}) async {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final keysToDelete = <String>[];
    
    for (final draft in _box.values) {
      // Eliminar drafts completados/enviados muy antiguos
      if ((draft.status == DraftStatus.complete || 
           draft.status == DraftStatus.submitted) &&
          draft.createdAt.isBefore(cutoff)) {
        keysToDelete.add(draft.localId);
      }
    }
    
    for (final key in keysToDelete) {
      await _box.delete(key);
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // DEBUGGING Y MANTENIMIENTO
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los drafts (para debugging).
  /// Ignora drafts corruptos.
  List<ReportDraftModel> getAllDrafts() {
    final drafts = <ReportDraftModel>[];
    for (final key in _box.keys) {
      try {
        final draft = _box.get(key);
        if (draft != null) {
          drafts.add(draft);
        }
      } catch (e) {
        // Ignorar drafts corruptos
      }
    }
    return drafts;
  }

  /// Limpia drafts con datos corruptos.
  /// Llamar al inicio de la app para evitar crashes.
  Future<int> cleanupCorruptedDrafts() async {
    int deleted = 0;
    final keysToDelete = <dynamic>[];
    
    for (final key in _box.keys) {
      try {
        _box.get(key);
      } catch (e) {
        keysToDelete.add(key);
        deleted++;
      }
    }
    
    for (final key in keysToDelete) {
      await _box.delete(key);
    }
    
    if (deleted > 0) {
      await _box.flush();
    }
    
    return deleted;
  }

  /// Cantidad total de drafts.
  int get totalCount => _box.length;
}
