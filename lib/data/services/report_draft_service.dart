// lib/data/services/report_draft_service.dart
//
// Servicio centralizado para manejar borradores de reportes.
// Basado en el patrón del sistema legacy que funciona correctamente.

import 'package:gustagua_core/gustagua_core.dart' show ConsoleLogger;
import 'package:hive_ce/hive.dart';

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
/// - Múltiples drafts por piscina por día (key: piscinaId_timestamp)
/// - Estados claros: notStarted, inProgress, completed, submitted
/// - Auto-limpieza de drafts antiguos
/// - Estadísticas por cuenta
/// - Cada borrador tiene dueño: el usuario que lo creó. Todo lo que este
///   servicio lee, edita o borra es solo del usuario con sesión iniciada
///   (mobile#102). Sin sesión no hay borradores a la vista.
class ReportDraftService {
  ReportDraftService({
    required Box<ReportDraftModel> draftsBox,
    required String? Function() currentUserId,
  })  : _box = draftsBox,
        _currentUserId = currentUserId;

  final _logger = ConsoleLogger(tag: 'DraftService');
  final Box<ReportDraftModel> _box;
  final String? Function() _currentUserId;

  /// Usuario con sesión iniciada, o `null` si no hay.
  String? get _owner {
    final id = _currentUserId();
    return (id == null || id.isEmpty) ? null : id;
  }

  /// Si el borrador es del usuario con sesión iniciada.
  bool _isOwn(ReportDraftModel draft) {
    final owner = _owner;
    return owner != null && draft.ownerId == owner;
  }

  /// Asigna al usuario con sesión iniciada los borradores que no tienen dueño
  /// (los de antes de esta versión). Los de otro usuario no se tocan. Es seguro
  /// repetirla. Devuelve cuántos asignó.
  Future<int> adoptUnowned() async {
    final owner = _owner;
    if (owner == null) return 0;
    var adopted = 0;
    for (final key in _box.keys.toList()) {
      final ReportDraftModel? draft;
      try {
        draft = _box.get(key);
      } catch (_) {
        continue; // Dañado: lo trata cleanupCorruptedDrafts.
      }
      if (draft == null || draft.ownerId != null) continue;
      await _box.put(
        key,
        draft.copyWith(ownerId: owner, updatedAt: draft.updatedAt),
      );
      adopted++;
    }
    if (adopted > 0) {
      await _box.flush();
      _logger.info('Borradores sin dueño asignados al usuario', ctx: {
        'event': 'drafts_adopted',
        'count': adopted,
      });
    }
    return adopted;
  }

  /// Genera la key única para un draft: "piscinaId_timestamp"
  /// 
  /// El timestamp es millisecondsSinceEpoch para garantizar unicidad
  /// y permitir múltiples reportes por día para la misma piscina.
  String generateDraftKey(String piscinaId) {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    return '${piscinaId}_$timestamp';
  }
  
  /// Verifica si la key es del día de hoy.
  bool _isKeyFromToday(String key) {
    final parts = key.split('_');
    if (parts.length < 2) return false;
    
    final timestamp = int.tryParse(parts[1]);
    if (timestamp == null) return false;
    
    final keyDate = DateTime.fromMillisecondsSinceEpoch(timestamp);
    final now = DateTime.now();
    
    return keyDate.year == now.year && 
           keyDate.month == now.month && 
           keyDate.day == now.day;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CRUD DE DRAFTS
  // ══════════════════════════════════════════════════════════════════════════

  /// Guarda o actualiza un borrador (bajo nivel).
  Future<void> saveDraftModel(ReportDraftModel draft) async {
    final existing = _box.get(draft.localId);
    if (existing != null && !_isOwn(existing)) {
      throw StateError('El borrador ${draft.localId} es de otro usuario');
    }
    await _box.put(draft.localId, draft);
  }

  /// Obtiene el draft activo más reciente de una piscina para hoy.
  /// 
  /// Retorna null si:
  /// - No existe ningún draft hoy
  /// - El único draft existente está en estado `submitted`
  /// 
  /// Esto permite que `getOrCreateDraft` cree un nuevo draft después
  /// de que el anterior fue enviado.
  ReportDraftModel? getDraft(String piscinaId) {
    return _findDraftForPiscina(piscinaId, excludeSubmitted: true);
  }
  
  /// Obtiene cualquier draft de la piscina para hoy, incluyendo submitted.
  /// Útil para reportar el estado real del reporte.
  ReportDraftModel? _getDraftIncludingSubmitted(String piscinaId) {
    return _findDraftForPiscina(piscinaId, excludeSubmitted: false);
  }
  
  /// Busca el draft más reciente de una piscina para hoy.
  ReportDraftModel? _findDraftForPiscina(String piscinaId, {required bool excludeSubmitted}) {
    ReportDraftModel? mostRecent;
    
    for (final key in _box.keys) {
      if (!key.toString().startsWith('${piscinaId}_')) continue;
      if (!_isKeyFromToday(key.toString())) continue;
      
      try {
        final draft = _box.get(key);
        if (draft == null) continue;
        if (!_isOwn(draft)) continue;
        
        // Ignorar drafts ya enviados si se solicita
        // 'complete' y 'submitted' se tratan como encolados para subir
        if (excludeSubmitted && draft.status == DraftStatus.complete) continue;
        
        // Buscar el más reciente
        if (mostRecent == null || draft.createdAt.isAfter(mostRecent.createdAt)) {
          mostRecent = draft;
        }
      } catch (e) {
        // Ignorar drafts corruptos
        _box.delete(key);
      }
    }
    
    return mostRecent;
  }
  
  /// Borradores que las limpiezas automáticas no se llevan. Lo fija el
  /// arranque de la app.
  bool Function(ReportDraftModel draft)? keepsDraft;

  /// Obtiene un draft específico por su localId (key completa).
  ReportDraftModel? getDraftByKey(String localId) {
    try {
      final draft = _box.get(localId);
      return draft != null && _isOwn(draft) ? draft : null;
    } catch (e) {
      _box.delete(localId);
      return null;
    }
  }

  /// Obtiene o crea el borrador de una piscina.
  /// 
  /// Si existe un draft en progreso para hoy, lo retorna.
  /// Si no existe o el existente está submitted, crea uno nuevo.
  ReportDraftModel getOrCreateDraft(String piscinaId, [String cuentaId = '']) {
    // Buscar draft existente de hoy que NO esté submitted
    final existing = getDraft(piscinaId);
    if (existing != null && 
        existing.status != DraftStatus.complete && 
        existing.status != DraftStatus.complete) {
      return existing;
    }

    // Crear nuevo draft con timestamp único
    final now = DateTime.now();
    final key = generateDraftKey(piscinaId);
    
    final newDraft = ReportDraftModel(
      localId: key,
      piscinaId: piscinaId,
      cuentaId: cuentaId,
      fechaVisita: now,
      status: DraftStatus.empty,
      createdAt: now,
      updatedAt: now,
      ownerId: _owner,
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
  }) async {
    final owner = _owner;
    if (owner == null) {
      throw StateError('No se puede guardar un borrador sin sesión iniciada');
    }

    // Buscar draft existente activo de hoy, o crear key nueva
    final existing = getDraft(piscinaId);
    final key = existing?.localId ?? generateDraftKey(piscinaId);
    final now = DateTime.now();
    
    // DEBUG: Log para verificar qué se está guardando
    _logger.debug('saveDraft', ctx: {
      'key': key,
      'mediciones': mediciones?.length ?? 0,
      'tareas': tareas?.length ?? 0,
    });
    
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
      _logger.debug('Updated existing draft', ctx: {
        'mediciones': draft.mediciones.length,
        'tareas': draft.tareas.length,
      });
    } else {
      // Crear nuevo
      draft = ReportDraftModel(
        localId: key,
        piscinaId: piscinaId,
        cuentaId: cuentaId,
        fechaVisita: now,
        mediciones: mediciones ?? const [],
        tareas: tareas ?? const [],
        productos: productos ?? const [],
        observacionGeneral: observacionGeneral,
        estadoPiscina: estadoPiscina,
        fotosPaths: fotosPaths ?? const [],
        status: DraftStatus.inProgress,
        createdAt: now,
        updatedAt: now,
        ownerId: owner,
      );
      _logger.debug('Created new draft', ctx: {
        'mediciones': draft.mediciones.length,
        'tareas': draft.tareas.length,
      });
    }
    
    await _box.put(key, draft);
    // Forzar flush a disco para que el worker pueda leerlo
    await _box.flush();
    return draft;
  }

  /// Elimina un borrador.
  Future<void> deleteDraft(String draftId) async {
    _logger.debug('deleteDraft', ctx: {'draftId': draftId});
    final draft = _box.get(draftId);
    if (draft != null && !_isOwn(draft)) {
      _logger.warn('No se borra un borrador de otro usuario', ctx: {
        'event': 'draft_delete_not_owner',
        'draftId': draftId,
      });
      return;
    }
    final exists = _box.containsKey(draftId);
    _logger.debug('Key status', ctx: {'existsBefore': exists});
    await _box.delete(draftId);
    final existsAfter = _box.containsKey(draftId);
    _logger.debug('Delete complete', ctx: {'existsAfter': existsAfter});
  }

  /// Elimina el borrador activo de una piscina para hoy.
  /// Si no hay draft activo, no hace nada.
  Future<void> deleteDraftByPiscina(String piscinaId) async {
    final draft = getDraft(piscinaId);
    if (draft != null) {
      await _box.delete(draft.localId);
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS POR CUENTA
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene todos los borradores de una cuenta para hoy.
  /// Filtra por drafts creados hoy usando el timestamp en la key.
  List<ReportDraftModel> getDraftsByCuenta(String cuentaId) {
    _logger.debug('getDraftsByCuenta', ctx: {
      'cuentaId': cuentaId,
      'totalDraftsInBox': _box.length,
    });
    
    return _box.values
        .where((draft) => 
            _isOwn(draft) &&
            draft.cuentaId == cuentaId && 
            _isKeyFromToday(draft.localId))
        .toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  /// Verifica si hay reportes en progreso para una cuenta.
  bool hasPendingReports(String cuentaId) {
    final drafts = getDraftsByCuenta(cuentaId);
    return drafts.any((d) => d.status == DraftStatus.inProgress);
  }

  /// Obtiene estadísticas rápidas de una cuenta.
  Map<String, int> getQuickStats(String cuentaId) {
    final drafts = getDraftsByCuenta(cuentaId);
    return {
      'notStarted': drafts.where((d) => d.status == DraftStatus.empty).length,
      'inProgress': drafts.where((d) => d.status == DraftStatus.inProgress).length,
      'completed': drafts.where((d) => d.status == DraftStatus.complete).length,
    };
  }

  /// Obtiene estadísticas globales de todos los drafts de hoy.
  Map<String, int> getAllStats() {
    final todayDrafts = _box.values
        .where((draft) => _isOwn(draft) && _isKeyFromToday(draft.localId))
        .toList();
    
    return {
      'notStarted': todayDrafts.where((d) => d.status == DraftStatus.empty).length,
      'inProgress': todayDrafts.where((d) => d.status == DraftStatus.inProgress).length,
      'completed': todayDrafts.where((d) => d.status == DraftStatus.complete).length,
      'total': todayDrafts.length,
    };
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS POR PISCINA
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el estado del reporte de una piscina para hoy.
  /// Incluye drafts submitted para reportar el estado real.
  ReportState getReportState(String piscinaId) {
    // Usar versión que incluye submitted para reportar estado real
    final draft = _getDraftIncludingSubmitted(piscinaId);
    if (draft == null) return ReportState.notStarted;
    
    return switch (draft.status) {
      DraftStatus.empty => ReportState.notStarted,
      DraftStatus.inProgress => ReportState.inProgress,
      DraftStatus.complete => ReportState.completed,
    };
  }

  /// Obtiene los estados de todas las piscinas de una lista.
  Map<String, ReportState> getPoolStates(List<String> piscinaIds) {
    final states = <String, ReportState>{};
    for (final id in piscinaIds) {
      states[id] = getReportState(id);
    }
    return states;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ACTUALIZACIÓN DE ESTADO
  // ══════════════════════════════════════════════════════════════════════════

  /// Marca un draft como en progreso (tiene datos).
  Future<ReportDraftModel> markInProgress(String piscinaId, String cuentaId) async {
    var draft = getDraft(piscinaId);
    
    draft ??= getOrCreateDraft(piscinaId, cuentaId);
    
    final updated = draft.copyWith(
      status: DraftStatus.inProgress,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
    return updated;
  }

  /// Marca un draft como completado.
  Future<void> markCompleted(String piscinaId) async {
    final draft = getDraft(piscinaId);
    if (draft == null) return;
    
    final updated = draft.copyWith(
      status: DraftStatus.complete,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
  }

  /// Marca un draft como enviado.
  Future<void> markSubmitted(String piscinaId) async {
    final draft = getDraft(piscinaId);
    if (draft == null) return;
    
    final updated = draft.copyWith(
      status: DraftStatus.complete,
      updatedAt: DateTime.now(),
    );
    
    await saveDraftModel(updated);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LIMPIEZA
  // ══════════════════════════════════════════════════════════════════════════

  /// Limpia los borradores completados de una cuenta (hoy).
  Future<void> clearCompletedDrafts(String cuentaId) async {
    final drafts = getDraftsByCuenta(cuentaId);
    final completed = drafts.where(
      (d) => d.status == DraftStatus.complete,
    );
    
    for (final draft in completed) {
      await deleteDraft(draft.localId);
    }
  }

  /// Limpia los borradores en progreso de una cuenta (hoy).
  ///
  /// Solo elimina drafts con status [DraftStatus.inProgress] o [DraftStatus.empty].
  /// Los drafts [DraftStatus.complete] no se tocan porque son reportes encolados
  /// para upload — su payload ya está en ReportQueueItem pero conservar el draft
  /// original permite recuperación ante fallos del worker.
  Future<void> clearCuentaDrafts(String cuentaId) async {
    _logger.debug('clearCuentaDrafts', ctx: {'cuentaId': cuentaId});
    final drafts = getDraftsByCuenta(cuentaId);

    // Un borrador que nombra algo dado de baja se descarta solo desde su aviso,
    // con confirmación (mobile#146): acá el piletero no lo ve en la lista.
    final toDelete = drafts
        .where((d) => d.status != DraftStatus.complete)
        .where((d) => !(keepsDraft?.call(d) ?? false))
        .toList();

    _logger.debug('Found drafts to clear', ctx: {
      'total': drafts.length,
      'toDelete': toDelete.length,
    });
    for (final draft in toDelete) {
      _logger.debug('Clearing draft', ctx: {
        'localId': draft.localId,
        'status': draft.status.toString(),
      });
    }

    for (final draft in toDelete) {
      await deleteDraft(draft.localId);
    }

    await _box.flush();
    _logger.debug('Flush complete', ctx: {'remainingDrafts': _box.length});
  }

  /// Limpia borradores antiguos (más de N días).
  Future<void> cleanupOldDrafts({int days = 30}) async {
    final cutoff = DateTime.now().subtract(Duration(days: days));
    final keysToDelete = <String>[];
    
    for (final draft in _box.values) {
      // Eliminar drafts completados/enviados muy antiguos
      if ((draft.status == DraftStatus.complete || 
           draft.status == DraftStatus.complete) &&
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

  /// Obtiene todos los drafts del usuario (para debugging).
  /// Ignora drafts corruptos.
  List<ReportDraftModel> getAllDrafts() {
    final drafts = <ReportDraftModel>[];
    for (final key in _box.keys) {
      try {
        final draft = _box.get(key);
        if (draft != null && _isOwn(draft)) {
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
