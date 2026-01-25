import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../core/service_locator.dart';
import '../../domain/core/result.dart';
import '../../domain/repositories/report_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../datasources/report_datasource.dart';

/// Implementación de ReportRepository.
///
/// Nota: Hay discrepancias entre el modelo del core y la interfaz del repositorio.
/// El core usa IDs int, esta capa usa Strings para facilitar IDs locales.
class ReportRepositoryImpl implements ReportRepository {
  ReportRepositoryImpl({
    required ReportLocalDataSource localDataSource,
    required QueueRepository queueRepository,
    ReportRemoteDataSource? remoteDataSource,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource,
        _queueRepository = queueRepository;

  final ReportLocalDataSource _localDataSource;
  final ReportRemoteDataSource? _remoteDataSource;
  final QueueRepository _queueRepository;

  // ══════════════════════════════════════════════════════════════════════════
  // LECTURA
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Reporte>, Failure>> getReportesFiltered(
    ReporteQueryParams params,
  ) async {
    // RF5: Los reportes siempre se leen del servidor (live data)
    if (_remoteDataSource == null) {
      // Sin conexión, retornar solo los locales
      final locales = await _localDataSource.getLocalReportes();
      return Result.success(locales);
    }

    try {
      final remotos = await _remoteDataSource!.fetchReportesFiltered(params);

      // Solo agregar borradores locales en la primera página y sin filtros
      if (params.offset == 0 && !params.hasFilters) {
        // Combinar con borradores locales no subidos
        final locales = await _localDataSource.getLocalReportes();
        final borradoresNoSubidos = locales.where((r) {
          return _localDataSource.isLocalId(r.id.toString());
        }).toList();

        return Result.success([...borradoresNoSubidos, ...remotos]);
      }

      return Result.success(remotos);
    } catch (e) {
      // Fallback a locales
      final locales = await _localDataSource.getLocalReportes();
      return Result.success(locales);
    }
  }

  @override
  @Deprecated('Usar getReportesFiltered para filtros avanzados')
  Future<Result<List<Reporte>, Failure>> getReportes({
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
    int offset = 0,
    int limit = 20,
    String orderBy = 'fecha_creado',
    bool ascending = false,
  }) async {
    // Convertir a ReporteQueryParams y delegar
    final params = ReporteQueryParams(
      fechaDesde: desde,
      fechaHasta: hasta,
      estados: estado != null ? [estado.value] : null,
      offset: offset,
      limit: limit,
      orderBy: orderBy,
      ascending: ascending,
    );
    return getReportesFiltered(params);
  }

  @override
  Future<Result<Reporte, Failure>> getReporteById(String id) async {
    debugPrint('[ReportRepo] getReporteById($id)');
    
    try {
      // Primero buscar local
      debugPrint('[ReportRepo] Buscando en local...');
      final local = await _localDataSource.getReporteById(id);
      if (local != null) {
        debugPrint('[ReportRepo] Encontrado en local');
        return Result.success(local);
      }
      debugPrint('[ReportRepo] No encontrado en local');

      // Si tiene mapeo de ID, buscar con ID del servidor
      final serverId = await _localDataSource.getServerIdForLocal(id);
      debugPrint('[ReportRepo] serverId mapping: $serverId');
      
      if (serverId != null && _remoteDataSource != null) {
        debugPrint('[ReportRepo] Buscando en remoto con serverId: $serverId');
        final remote = await _remoteDataSource!.fetchReporteById(serverId);
        if (remote != null) {
          debugPrint('[ReportRepo] Encontrado en remoto via serverId');
          return Result.success(remote);
        }
      }

      // Buscar en remoto directamente
      final isLocalId = _localDataSource.isLocalId(id);
      debugPrint('[ReportRepo] isLocalId: $isLocalId, hasRemote: ${_remoteDataSource != null}');
      
      if (_remoteDataSource != null && !isLocalId) {
        debugPrint('[ReportRepo] Buscando en remoto con id: $id');
        try {
          final remote = await _remoteDataSource!.fetchReporteById(id);
          if (remote != null) {
            debugPrint('[ReportRepo] Encontrado en remoto');
            debugPrint('[ReportRepo] piscinaNombre: ${remote.piscinaNombre}');
            debugPrint('[ReportRepo] cuentaNombre: ${remote.cuentaNombre}');
            debugPrint('[ReportRepo] imagenes: ${remote.imagenes?.length}');
            return Result.success(remote);
          }
          debugPrint('[ReportRepo] No encontrado en remoto');
        } catch (e) {
          debugPrint('[ReportRepo] Error en remoto: $e');
          rethrow;
        }
      }

      debugPrint('[ReportRepo] Reporte no encontrado');
      return const Result.failure(
          NotFoundFailure(message: 'Reporte no encontrado'));
    } catch (e, st) {
      debugPrint('[ReportRepo] Exception: $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<Reporte>, Failure>> getReportesByPiscina(
    String piscinaId,
  ) async {
    final piscinaIdInt = int.tryParse(piscinaId) ?? 0;

    if (_remoteDataSource == null) {
      // Sin conexión, filtrar locales
      final locales = await _localDataSource.getLocalReportes();
      final filtrados =
          locales.where((r) => r.piscinaId == piscinaIdInt).toList();
      return Result.success(filtrados);
    }

    try {
      final remotos =
          await _remoteDataSource!.fetchReportesByPiscina(piscinaId);
      return Result.success(remotos);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Reporte?, Failure>> getDraftByPiscina(String piscinaId) async {
    try {
      final draft = await _localDataSource.getDraftByPiscina(piscinaId);
      return Result.success(draft);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ESCRITURA
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<Reporte, Failure>> createReporte(ReporteCreate data) async {
    try {
      final localId = 'local_${DateTime.now().millisecondsSinceEpoch}';
      final now = DateTime.now();
      final piscinaIdInt = int.tryParse(data.piscinaId) ?? 0;

      final reporte = Reporte(
        id: 0, // Será reemplazado por el servidor
        piscinaId: piscinaIdInt,
        pileteroId: '', // Se llenará desde AuthRepository
        estado: EstadoReporte.borrador,
        observaciones: data.notas,
        realizadoEn: now,
        clientLocalId: localId, // Guardar el localId para poder recuperarlo
        createdAt: now,
        updatedAt: now,
      );

      await _localDataSource.saveReporte(reporte, localId);
      return Result.success(reporte);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Reporte, Failure>> updateReporte(ReporteUpdate data) async {
    try {
      final existing = await _localDataSource.getReporteById(data.id);
      if (existing == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Reporte no encontrado'));
      }

      // Solo se pueden editar borradores
      if (existing.estado != EstadoReporte.borrador) {
        return const Result.failure(
          ValidationFailure(message: 'Solo se pueden editar borradores'),
        );
      }

      // Recrear con cambios (Reporte es inmutable)
      final updated = _copyReporteWith(existing, observaciones: data.notas);

      await _localDataSource.saveReporte(updated, data.id);
      return Result.success(updated);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> deleteReporte(String id) async {
    try {
      // Verificar que no esté en cola
      final queueItem = await _queueRepository.getQueueItemByReporte(id);
      if (queueItem.isSuccess && queueItem.value != null) {
        return const Result.failure(
          ValidationFailure(
              message: 'No se puede eliminar un reporte en cola'),
        );
      }

      await _localDataSource.deleteReporte(id);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ITEMS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<ReporteItem, Failure>> saveReporteItem(
    String reporteId,
    ReporteItemData data,
  ) async {
    try {
      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final itemIdInt = int.tryParse(data.propiedadId) ?? 0;

      final item = ReporteItem(
        reporteId: reporteIdInt,
        itemId: itemIdInt,
        cantidadUsada: data.valor,
      );

      await _localDataSource.saveReporteItem(reporteId, item);
      return Result.success(item);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> deleteReporteItem(
    String reporteId,
    String itemId,
  ) async {
    try {
      await _localDataSource.deleteReporteItem(reporteId, itemId);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<ReporteTarea>, Failure>> getReporteTareas(
    String reporteId,
  ) async {
    try {
      final tareas = await _localDataSource.getReporteTareas(reporteId);
      return Result.success(tareas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<ReporteTarea, Failure>> saveReporteTarea(
    String reporteId,
    ReporteTareaData data,
  ) async {
    try {
      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final tareaIdInt = int.tryParse(data.tareaId) ?? 0;

      final tarea = ReporteTarea(
        reporteId: reporteIdInt,
        tareaId: tareaIdInt,
        observacion: data.notas,
      );

      await _localDataSource.saveReporteTarea(reporteId, tarea);
      return Result.success(tarea);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> deleteReporteTarea(
    String reporteId,
    String tareaId,
  ) async {
    try {
      await _localDataSource.deleteReporteTarea(reporteId, tareaId);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // IMÁGENES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<ReporteImagen, Failure>> addImage(
    String reporteId,
    String imagePath,
  ) async {
    try {
      final reporteIdInt = int.tryParse(reporteId) ?? 0;

      final imagen = ReporteImagen(
        id: 0, // Será asignado por el servidor
        reporteId: reporteIdInt,
        url: imagePath, // Ruta local temporalmente
        createdAt: DateTime.now(),
      );

      await _localDataSource.saveReporteImagen(reporteId, imagen);
      return Result.success(imagen);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> deleteImage(
    String reporteId,
    String imageId,
  ) async {
    try {
      await _localDataSource.deleteReporteImagen(reporteId, imageId);
      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SUBMIT
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<void, Failure>> submitReporte(String id) async {
    try {
      final reporte = await _localDataSource.getReporteById(id);
      if (reporte == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Reporte no encontrado'));
      }

      // Validar que se puede enviar
      final canSubmitResult = await canSubmit(id);
      if (canSubmitResult.isFailure) {
        return Result.failure(canSubmitResult.error);
      }
      if (canSubmitResult.value != true) {
        return const Result.failure(
          ValidationFailure(message: 'El reporte no está completo'),
        );
      }

      // IMPORTANTE: Solo actualizar el STATUS del draft, no recrearlo
      // saveReporte() crea un draft nuevo que pierde mediciones, tareas, etc.
      // Usamos updateDraftStatus() para preservar todos los datos
      await _localDataSource.updateDraftStatus(id, EstadoReporte.enviado);

      // Encolar para upload
      await _queueRepository.enqueue(id);

      // Trigger sync inmediato si hay conexión
      // Esto inicia el upload en background sin bloquear
      sl.backgroundSync.scheduleImmediateSync();

      return const Result.success(null);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<bool, Failure>> canSubmit(String id) async {
    try {
      final reporte = await _localDataSource.getReporteById(id);
      if (reporte == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Reporte no encontrado'));
      }

      // Validaciones mínimas
      // - Debe ser borrador
      // - Debe tener piscina válida
      final isDraft = reporte.estado == EstadoReporte.borrador;
      final hasBasicData = reporte.piscinaId > 0;

      return Result.success(isDraft && hasBasicData);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════════════════════════════════

  /// Helper para crear copia de Reporte con cambios (inmutable).
  Reporte _copyReporteWith(
    Reporte original, {
    String? observaciones,
    EstadoReporte? estado,
  }) {
    return Reporte(
      id: original.id,
      piscinaId: original.piscinaId,
      pileteroId: original.pileteroId,
      estado: estado ?? original.estado,
      observaciones: observaciones ?? original.observaciones,
      realizadoEn: original.realizadoEn,
      revisadoEn: original.revisadoEn,
      revisorId: original.revisorId,
      clientLocalId: original.clientLocalId,
      metadata: original.metadata,
      createdAt: original.createdAt,
      updatedAt: DateTime.now(),
      mediciones: original.mediciones,
      imagenes: original.imagenes,
      items: original.items,
      tareas: original.tareas,
      piscinaNombre: original.piscinaNombre,
      cuentaNombre: original.cuentaNombre,
      pileteroNombre: original.pileteroNombre,
    );
  }
}
