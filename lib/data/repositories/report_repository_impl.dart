import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../core/service_locator.dart';
import '../../domain/core/result.dart';
import '../../domain/repositories/report_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../datasources/catalog_datasource.dart';
import '../datasources/report_datasource.dart';

/// Implementación de ReportRepository.
///
/// Nota: Hay discrepancias entre el modelo del core y la interfaz del repositorio.
/// El core usa IDs int, esta capa usa Strings para facilitar IDs locales.
/// 
/// Los nombres de piscina/cuenta se resuelven localmente usando catálogos
/// cacheados en Hive (no se hace JOIN cross-schema en Supabase).
class ReportRepositoryImpl implements ReportRepository {
  ReportRepositoryImpl({
    required ReportLocalDataSource localDataSource,
    required QueueRepository queueRepository,
    required CatalogLocalDataSource catalogLocalDataSource,
    ReportRemoteDataSource? remoteDataSource,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource,
        _queueRepository = queueRepository,
        _catalogLocalDataSource = catalogLocalDataSource;

  final ReportLocalDataSource _localDataSource;
  final ReportRemoteDataSource? _remoteDataSource;
  final QueueRepository _queueRepository;
  final CatalogLocalDataSource _catalogLocalDataSource;

  // Cache de catálogos para resolver nombres (lazy load)
  Map<int, Piscina>? _piscinasCache;
  Map<String, Cuenta>? _cuentasCache;

  /// Carga catálogos de Hive para resolver nombres.
  Future<void> _ensureCatalogsLoaded() async {
    try {
      if (_piscinasCache == null) {
        final piscinas = await _catalogLocalDataSource.getPiscinas();
        _piscinasCache = {for (final p in piscinas) p.id: p};
        debugPrint('[ReportRepo] Cargados ${_piscinasCache!.length} piscinas en cache');
      }
      if (_cuentasCache == null) {
        final cuentas = await _catalogLocalDataSource.getCuentas();
        _cuentasCache = {for (final c in cuentas) c.id: c};
        debugPrint('[ReportRepo] Cargadas ${_cuentasCache!.length} cuentas en cache');
      }
    } catch (e, st) {
      debugPrint('[ReportRepo] Error cargando catálogos: $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      // Inicializar vacíos para evitar null checks repetidos
      _piscinasCache ??= {};
      _cuentasCache ??= {};
    }
  }

  /// Resuelve nombres de piscina/cuenta usando catálogos locales.
  List<Reporte> _resolveNames(List<Reporte> reportes) {
    if (_piscinasCache == null || _cuentasCache == null) {
      debugPrint('[ReportRepo] WARN: Cache no inicializado, no se resolverán nombres');
      return reportes;
    }

    return reportes.map((r) {
      try {
        debugPrint('[ReportRepo] Resolviendo reporte ${r.id}, piscinaId=${r.piscinaId}');
        
        final piscina = _piscinasCache![r.piscinaId];
        
        if (piscina == null) {
          debugPrint('[ReportRepo] WARN: Piscina ${r.piscinaId} no encontrada en cache');
          return r;
        }
        
        debugPrint('[ReportRepo] Piscina encontrada: ${piscina.nombre}, cuentaId=${piscina.cuentaId}');
        
        // Verificar que cuentaId no sea null antes de buscar
        final cuentaId = piscina.cuentaId;
        if (cuentaId == null) {
          debugPrint('[ReportRepo] WARN: Piscina ${piscina.id} tiene cuentaId null');
          return r.copyWithRelated(piscinaNombre: piscina.nombre);
        }
        
        final cuenta = _cuentasCache![cuentaId];
        if (cuenta == null) {
          debugPrint('[ReportRepo] WARN: Cuenta $cuentaId no encontrada en cache');
        }
        
        return r.copyWithRelated(
          piscinaNombre: piscina.nombre,
          cuentaNombre: cuenta?.nombre,
        );
      } catch (e, st) {
        debugPrint('[ReportRepo] ERROR en _resolveNames para reporte ${r.id}: $e');
        debugPrint('[ReportRepo] StackTrace: $st');
        return r; // Devolver sin nombres en caso de error
      }
    }).toList();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LECTURA
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Reporte>, Failure>> getReportesFiltered(
    ReporteQueryParams params,
  ) async {
    // RF5: Los reportes siempre se leen del servidor (live data)
    // NO hay fallback a locales - si no hay red, mostrar error
    if (_remoteDataSource == null) {
      return const Result.failure(
        NetworkFailure(message: 'Sin conexión al servidor'),
      );
    }

    try {
      // Cargar catálogos para resolver nombres
      await _ensureCatalogsLoaded();
      
      final remotos = await _remoteDataSource!.fetchReportesFiltered(params);
      
      // Resolver nombres de piscina/cuenta usando catálogos locales
      final remotosConNombres = _resolveNames(remotos);

      // Solo agregar borradores locales en la primera página y sin filtros
      if (params.offset == 0 && !params.hasFilters) {
        // Combinar con borradores locales no subidos
        final locales = await _localDataSource.getLocalReportes();
        final borradoresNoSubidos = locales.where((r) {
          return _localDataSource.isLocalId(r.id.toString());
        }).toList();
        
        // También resolver nombres para borradores
        final borradoresConNombres = _resolveNames(borradoresNoSubidos);

        return Result.success([...borradoresConNombres, ...remotosConNombres]);
      }

      return Result.success(remotosConNombres);
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en getReportesFiltered: $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      // Sin fallback - propagar el error para que el UI lo maneje
      return Result.failure(
        NetworkFailure(message: 'Error al cargar reportes: ${e.toString()}'),
      );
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
    String orderBy = 'realizado_en',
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

  /// Resuelve nombres para un solo reporte.
  Future<Reporte> _resolveSingleReportNames(Reporte reporte) async {
    try {
      await _ensureCatalogsLoaded();
      
      if (_piscinasCache == null || _cuentasCache == null) {
        debugPrint('[ReportRepo] WARN: Cache no inicializado para reporte ${reporte.id}');
        return reporte;
      }
      
      debugPrint('[ReportRepo] Resolviendo single reporte ${reporte.id}, piscinaId=${reporte.piscinaId}');
      
      final piscina = _piscinasCache![reporte.piscinaId];
      if (piscina == null) {
        debugPrint('[ReportRepo] WARN: Piscina ${reporte.piscinaId} no encontrada');
        return reporte;
      }
      
      // Verificar que cuentaId no sea null
      final cuentaId = piscina.cuentaId;
      if (cuentaId == null) {
        debugPrint('[ReportRepo] WARN: Piscina ${piscina.id} tiene cuentaId null');
        return reporte.copyWithRelated(piscinaNombre: piscina.nombre);
      }
      
      final cuenta = _cuentasCache![cuentaId];
      if (cuenta == null) {
        debugPrint('[ReportRepo] WARN: Cuenta $cuentaId no encontrada');
      }
      
      return reporte.copyWithRelated(
        piscinaNombre: piscina.nombre,
        cuentaNombre: cuenta?.nombre,
      );
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en _resolveSingleReportNames para reporte ${reporte.id}: $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      return reporte; // Devolver sin nombres en caso de error
    }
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
        final localConNombres = await _resolveSingleReportNames(local);
        return Result.success(localConNombres);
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
          final remoteConNombres = await _resolveSingleReportNames(remote);
          return Result.success(remoteConNombres);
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
            final remoteConNombres = await _resolveSingleReportNames(remote);
            debugPrint('[ReportRepo] piscinaNombre: ${remoteConNombres.piscinaNombre}');
            debugPrint('[ReportRepo] cuentaNombre: ${remoteConNombres.cuentaNombre}');
            debugPrint('[ReportRepo] imagenes: ${remoteConNombres.imagenes?.length}');
            return Result.success(remoteConNombres);
          }
          debugPrint('[ReportRepo] No encontrado en remoto');
        } catch (e, st) {
          debugPrint('[ReportRepo] Error en remoto: $e');
          debugPrint('[ReportRepo] StackTrace: $st');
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

    // Cargar catálogos para resolver nombres
    await _ensureCatalogsLoaded();

    if (_remoteDataSource == null) {
      // Sin conexión, filtrar locales
      final locales = await _localDataSource.getLocalReportes();
      final filtrados =
          locales.where((r) => r.piscinaId == piscinaIdInt).toList();
      return Result.success(_resolveNames(filtrados));
    }

    try {
      final remotos =
          await _remoteDataSource!.fetchReportesByPiscina(piscinaId);
      return Result.success(_resolveNames(remotos));
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en getReportesByPiscina($piscinaId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Reporte?, Failure>> getDraftByPiscina(String piscinaId) async {
    try {
      final draft = await _localDataSource.getDraftByPiscina(piscinaId);
      if (draft != null) {
        final draftConNombres = await _resolveSingleReportNames(draft);
        return Result.success(draftConNombres);
      }
      return const Result.success(null);
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en getDraftByPiscina($piscinaId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en createReporte: $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en updateReporte(${data.id}): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en deleteReporte($id): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
      debugPrint('[ReportRepo] saveReporteItem: reporteId=$reporteId, propiedadId=${data.propiedadId}');
      
      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final itemIdInt = int.tryParse(data.propiedadId) ?? 0;
      
      debugPrint('[ReportRepo] Parsed: reporteIdInt=$reporteIdInt, itemIdInt=$itemIdInt');

      final item = ReporteItem(
        reporteId: reporteIdInt,
        itemId: itemIdInt,
        cantidadUsada: data.valor,
      );

      await _localDataSource.saveReporteItem(reporteId, item);
      return Result.success(item);
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en saveReporteItem($reporteId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en deleteReporteItem($reporteId, $itemId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en getReporteTareas($reporteId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<ReporteTarea, Failure>> saveReporteTarea(
    String reporteId,
    ReporteTareaData data,
  ) async {
    try {
      debugPrint('[ReportRepo] saveReporteTarea: reporteId=$reporteId, tareaId=${data.tareaId}');
      
      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final tareaIdInt = int.tryParse(data.tareaId) ?? 0;
      
      debugPrint('[ReportRepo] Parsed: reporteIdInt=$reporteIdInt, tareaIdInt=$tareaIdInt');

      final tarea = ReporteTarea(
        reporteId: reporteIdInt,
        tareaId: tareaIdInt,
        observacion: data.notas,
      );

      await _localDataSource.saveReporteTarea(reporteId, tarea);
      return Result.success(tarea);
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en saveReporteTarea($reporteId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en deleteReporteTarea($reporteId, $tareaId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
      debugPrint('[ReportRepo] addImage: reporteId=$reporteId, path=$imagePath');
      
      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      debugPrint('[ReportRepo] Parsed reporteIdInt=$reporteIdInt');

      final imagen = ReporteImagen(
        id: 0, // Será asignado por el servidor
        reporteId: reporteIdInt,
        url: imagePath, // Ruta local temporalmente
        createdAt: DateTime.now(),
      );

      await _localDataSource.saveReporteImagen(reporteId, imagen);
      return Result.success(imagen);
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en addImage($reporteId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en deleteImage($reporteId, $imageId): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en submitReporte($id): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
    } catch (e, st) {
      debugPrint('[ReportRepo] ERROR en canSubmit($id): $e');
      debugPrint('[ReportRepo] StackTrace: $st');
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
