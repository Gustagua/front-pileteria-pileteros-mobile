import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/report_repository.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../infra/logging/console_logger.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/background_sync_service.dart';
import '../../infra/sync/queue/models/add_product_queue_item.dart';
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
    required Box<AddProductQueueItem> addProductQueueBox,
    required BackgroundSyncService backgroundSyncService,
    required String Function() getUserId,
    ReportRemoteDataSource? remoteDataSource,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource,
        _queueRepository = queueRepository,
        _catalogLocalDataSource = catalogLocalDataSource,
        _addProductQueueBox = addProductQueueBox,
        _backgroundSyncService = backgroundSyncService,
        _getUserId = getUserId;

  final _logger = ConsoleLogger(tag: 'ReportRepo');
  final ReportLocalDataSource _localDataSource;
  final ReportRemoteDataSource? _remoteDataSource;
  final QueueRepository _queueRepository;
  final CatalogLocalDataSource _catalogLocalDataSource;
  final Box<AddProductQueueItem> _addProductQueueBox;
  final BackgroundSyncService _backgroundSyncService;
  final String Function() _getUserId;

  // Cache de catálogos para resolver nombres (lazy load)
  Map<int, Piscina>? _piscinasCache;
  Map<String, Cuenta>? _cuentasCache;

  /// Carga catálogos de Hive para resolver nombres.
  Future<void> _ensureCatalogsLoaded() async {
    try {
      if (_piscinasCache == null) {
        final piscinas = await _catalogLocalDataSource.getPiscinas();
        _piscinasCache = {for (final p in piscinas) p.id: p};
        _logger.debug('Loaded piscinas cache',
            ctx: {'count': _piscinasCache!.length});
      }
      if (_cuentasCache == null) {
        final cuentas = await _catalogLocalDataSource.getCuentas();
        _cuentasCache = {for (final c in cuentas) c.id: c};
        _logger.debug('Loaded cuentas cache',
            ctx: {'count': _cuentasCache!.length});
      }
    } catch (e, st) {
      _logger.error('Error loading catálogos', exception: e, stackTrace: st);
      // Inicializar vacíos para evitar null checks repetidos
      _piscinasCache ??= {};
      _cuentasCache ??= {};
    }
  }

  /// Resuelve nombres de piscina/cuenta usando catálogos locales.
  List<Reporte> _resolveNames(List<Reporte> reportes) {
    if (_piscinasCache == null || _cuentasCache == null) {
      _logger.warn('Cache not initialized, names will not be resolved');
      return reportes;
    }

    return reportes.map((r) {
      try {
        _logger.debug('Resolving report names', ctx: {
          'reporteId': r.id,
          'piscinaId': r.piscinaId,
        });

        final piscina = _piscinasCache![r.piscinaId];

        if (piscina == null) {
          _logger.warn('Piscina not found in cache',
              ctx: {'piscinaId': r.piscinaId});
          return r;
        }

        _logger.debug('Piscina found', ctx: {
          'nombre': piscina.nombre,
          'cuentaId': piscina.cuentaId,
        });

        // Verificar que cuentaId no sea null antes de buscar
        final cuentaId = piscina.cuentaId;

        final cuenta = _cuentasCache![cuentaId];
        if (cuenta == null) {
          _logger
              .warn('Cuenta not found in cache', ctx: {'cuentaId': cuentaId});
        }

        return r.copyWithRelated(
          piscinaNombre: piscina.nombre,
          cuentaNombre: cuenta?.nombre,
        );
      } catch (e, st) {
        _logger.error('Error in _resolveNames',
            exception: e,
            stackTrace: st,
            ctx: {
              'reporteId': r.id,
            });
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
      _logger.error('Error in getReportesFiltered',
          exception: e, stackTrace: st);
      // Sin fallback - propagar el error para que el UI lo maneje
      return Result.failure(
        NetworkFailure(message: 'Error al cargar reportes: ${e.toString()}'),
      );
    }
  }

  /// Resuelve nombres para un solo reporte.
  Future<Reporte> _resolveSingleReportNames(Reporte reporte) async {
    try {
      await _ensureCatalogsLoaded();

      if (_piscinasCache == null || _cuentasCache == null) {
        _logger.warn('Cache not initialized for single report',
            ctx: {'reporteId': reporte.id});
        return reporte;
      }

      _logger.debug('Resolving single report', ctx: {
        'reporteId': reporte.id,
        'piscinaId': reporte.piscinaId,
      });

      final piscina = _piscinasCache![reporte.piscinaId];
      if (piscina == null) {
        _logger
            .warn('Piscina not found', ctx: {'piscinaId': reporte.piscinaId});
        return reporte;
      }

      // Verificar que cuentaId no sea null
      final cuentaId = piscina.cuentaId;

      final cuenta = _cuentasCache![cuentaId];
      if (cuenta == null) {
        _logger.warn('Cuenta not found', ctx: {'cuentaId': cuentaId});
      }

      return reporte.copyWithRelated(
        piscinaNombre: piscina.nombre,
        cuentaNombre: cuenta?.nombre,
      );
    } catch (e, st) {
      _logger.error('Error in _resolveSingleReportNames',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporte.id,
          });
      return reporte; // Devolver sin nombres en caso de error
    }
  }

  @override
  Future<Result<Reporte, Failure>> getReporteById(String id) async {
    _logger.debug('getReporteById', ctx: {'id': id});

    try {
      // Primero buscar local
      _logger.debug('Searching local');
      final local = await _localDataSource.getReporteById(id);
      if (local != null) {
        _logger.debug('Found in local');
        final localConNombres = await _resolveSingleReportNames(local);
        return Result.success(localConNombres);
      }
      _logger.debug('Not found in local');

      // Si tiene mapeo de ID, buscar con ID del servidor
      final serverId = await _localDataSource.getServerIdForLocal(id);
      _logger.debug('serverId mapping', ctx: {'serverId': serverId});

      if (serverId != null && _remoteDataSource != null) {
        _logger.debug('Searching remote with serverId',
            ctx: {'serverId': serverId});
        final remote = await _remoteDataSource!.fetchReporteById(serverId);
        if (remote != null) {
          _logger.debug('Found in remote via serverId');
          final remoteConNombres = await _resolveSingleReportNames(remote);
          return Result.success(remoteConNombres);
        }
      }

      // Buscar en remoto directamente
      final isLocalId = _localDataSource.isLocalId(id);
      _logger.debug('Checking remote', ctx: {
        'isLocalId': isLocalId,
        'hasRemote': _remoteDataSource != null,
      });

      if (_remoteDataSource != null && !isLocalId) {
        _logger.debug('Searching remote with id', ctx: {'id': id});
        try {
          final remote = await _remoteDataSource!.fetchReporteById(id);
          if (remote != null) {
            _logger.debug('Found in remote', ctx: {
              'piscinaNombre': remote.piscinaNombre,
              'cuentaNombre': remote.cuentaNombre,
              'imagenesCount': remote.imagenes?.length,
            });
            final remoteConNombres = await _resolveSingleReportNames(remote);
            return Result.success(remoteConNombres);
          }
          _logger.debug('Not found in remote');
        } catch (e, st) {
          _logger.error('Error fetching from remote',
              exception: e, stackTrace: st);
          rethrow;
        }
      }

      _logger.debug('Report not found');
      return const Result.failure(
          NotFoundFailure(message: 'Reporte no encontrado'));
    } catch (e, st) {
      _logger.error('Exception in getReporteById',
          exception: e, stackTrace: st);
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
      _logger.error('Error in getReportesByPiscina',
          exception: e,
          stackTrace: st,
          ctx: {
            'piscinaId': piscinaId,
          });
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
      _logger.error('Error in getDraftByPiscina',
          exception: e,
          stackTrace: st,
          ctx: {
            'piscinaId': piscinaId,
          });
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ESCRITURA
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<Reporte, Failure>> createReporte(ReporteCreate data) async {
    try {
      final piscina =
          await _catalogLocalDataSource.getPiscinaById(data.piscinaId);
      if (piscina == null) {
        return const Result.failure(
          ValidationFailure(message: 'Piscina no encontrada en catálogo'),
        );
      }

      final cuenta =
          await _catalogLocalDataSource.getCuentaById(piscina.cuentaId);
      if (cuenta == null) {
        return const Result.failure(
          ValidationFailure(message: 'Hotel no encontrado en catálogo'),
        );
      }

      if (!cuenta.activo) {
        return const Result.failure(
          ValidationFailure(
            message: 'El hotel está inactivo. No se puede crear el reporte.',
          ),
        );
      }

      final localId = 'local_${DateTime.now().millisecondsSinceEpoch}';
      final now = DateTime.now();
      final piscinaIdInt = int.tryParse(data.piscinaId) ?? 0;

      final reporte = Reporte(
        id: 0, // Será reemplazado por el servidor
        piscinaId: piscinaIdInt,
        pileteroId: '', // Se llenará desde AuthRepository
        estado: EstadoReporte.regular, // Estado de piscina por defecto
        observaciones: data.notas,
        realizadoEn: now,
        clientLocalId: localId, // Guardar el localId para poder recuperarlo
        createdAt: now,
        updatedAt: now,
      );

      await _localDataSource.saveReporte(reporte, localId);
      return Result.success(reporte);
    } catch (e, st) {
      _logger.error('Error in createReporte', exception: e, stackTrace: st);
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

      // Solo se pueden editar drafts no enviados
      final status = await _localDataSource.getDraftStatus(data.id);
      if (status == DraftStatus.complete) {
        return const Result.failure(
          ValidationFailure(message: 'Solo se pueden editar borradores'),
        );
      }

      // Recrear con cambios (Reporte es inmutable)
      final updated = _copyReporteWith(existing, observaciones: data.notas);

      await _localDataSource.saveReporte(updated, data.id);
      return Result.success(updated);
    } catch (e, st) {
      _logger
          .error('Error in updateReporte', exception: e, stackTrace: st, ctx: {
        'id': data.id,
      });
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
          ValidationFailure(message: 'No se puede eliminar un reporte en cola'),
        );
      }

      await _localDataSource.deleteReporte(id);
      return const Result.success(null);
    } catch (e, st) {
      _logger.error('Error in deleteReporte',
          exception: e, stackTrace: st, ctx: {'id': id});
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
      _logger.debug('saveReporteItem', ctx: {
        'reporteId': reporteId,
        'propiedadId': data.propiedadId,
      });

      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final itemIdInt = int.tryParse(data.propiedadId) ?? 0;

      _logger.debug('Parsed IDs', ctx: {
        'reporteIdInt': reporteIdInt,
        'itemIdInt': itemIdInt,
      });

      final item = ReporteItem(
        reporteId: reporteIdInt,
        itemId: itemIdInt,
        cantidadUsada: data.valor,
      );

      await _localDataSource.saveReporteItem(reporteId, item);
      return Result.success(item);
    } catch (e, st) {
      _logger.error('Error in saveReporteItem',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporteId,
          });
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
      _logger.error('Error in deleteReporteItem',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporteId,
            'itemId': itemId,
          });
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
      _logger.error('Error in getReporteTareas',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporteId,
          });
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<ReporteTarea, Failure>> saveReporteTarea(
    String reporteId,
    ReporteTareaData data,
  ) async {
    try {
      _logger.debug('saveReporteTarea', ctx: {
        'reporteId': reporteId,
        'tareaId': data.tareaId,
      });

      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      final tareaIdInt = int.tryParse(data.tareaId) ?? 0;

      _logger.debug('Parsed IDs', ctx: {
        'reporteIdInt': reporteIdInt,
        'tareaIdInt': tareaIdInt,
      });

      final tarea = ReporteTarea(
        reporteId: reporteIdInt,
        tareaId: tareaIdInt,
      );

      await _localDataSource.saveReporteTarea(reporteId, tarea);
      return Result.success(tarea);
    } catch (e, st) {
      _logger.error('Error in saveReporteTarea',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporteId,
          });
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
      _logger.error('Error in deleteReporteTarea',
          exception: e,
          stackTrace: st,
          ctx: {
            'reporteId': reporteId,
            'tareaId': tareaId,
          });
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
      _logger.debug('addImage', ctx: {
        'reporteId': reporteId,
        'path': imagePath,
      });

      final reporteIdInt = int.tryParse(reporteId) ?? 0;
      _logger.debug('Parsed reporteIdInt', ctx: {'reporteIdInt': reporteIdInt});

      final imagen = ReporteImagen(
        id: 0, // Será asignado por el servidor
        reporteId: reporteIdInt,
        url: imagePath, // Ruta local temporalmente
        createdAt: DateTime.now(),
      );

      await _localDataSource.saveReporteImagen(reporteId, imagen);
      return Result.success(imagen);
    } catch (e, st) {
      _logger.error('Error in addImage', exception: e, stackTrace: st, ctx: {
        'reporteId': reporteId,
      });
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
      _logger.error('Error in deleteImage', exception: e, stackTrace: st, ctx: {
        'reporteId': reporteId,
        'imageId': imageId,
      });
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
      await _localDataSource.updateDraftStatus(id, DraftStatus.complete);

      // Encolar para upload
      // NOTA: enqueue() ya llama a scheduleImmediateSync() internamente,
      // no es necesario llamarlo de nuevo aquí
      await _queueRepository.enqueue(id);

      return const Result.success(null);
    } catch (e, st) {
      _logger.error('Error in submitReporte',
          exception: e, stackTrace: st, ctx: {'id': id});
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
      // - Debe ser draft no enviado
      // - Debe tener piscina válida
      final status = await _localDataSource.getDraftStatus(id);
      final isDraft = status != null && status != DraftStatus.complete;
      final hasBasicData = reporte.piscinaId > 0;

      return Result.success(isDraft && hasBasicData);
    } catch (e, st) {
      _logger.error('Error in canSubmit',
          exception: e, stackTrace: st, ctx: {'id': id});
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

  // ══════════════════════════════════════════════════════════════════════════
  // AÑADIR PRODUCTOS A REPORTES EXISTENTES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<AddProductPermission, Failure>> canAddProduct(
    int reporteId,
  ) async {
    _logger.debug('canAddProduct', ctx: {'reporteId': reporteId});

    if (_remoteDataSource == null) {
      return const Result.failure(
        NetworkFailure(message: 'Sin conexión al servidor'),
      );
    }

    try {
      final response =
          await _remoteDataSource!.canAddProductToReport(reporteId);

      final canAdd = response['can_add'] as bool? ?? false;
      final reason = response['reason'] as String?;
      final hoursRemaining = (response['hours_remaining'] as num?)?.toDouble();
      final deadlineStr = response['deadline'] as String?;

      DateTime? deadline;
      if (deadlineStr != null) {
        deadline = DateTime.tryParse(deadlineStr);
      }

      return Result.success(AddProductPermission(
        canAdd: canAdd,
        hoursRemaining: hoursRemaining,
        deadline: deadline,
        reason: reason,
      ));
    } catch (e, st) {
      _logger.error('Error in canAddProduct', exception: e, stackTrace: st);
      return Result.failure(
        NetworkFailure(message: 'Error verificando permisos: ${e.toString()}'),
      );
    }
  }

  @override
  Future<Result<void, Failure>> addProductToReport(AddProductData data) async {
    _logger.debug('addProductToReport', ctx: {
      'reporteId': data.reporteId,
      'itemId': data.itemId,
      'cantidad': data.cantidadUsada,
    });

    try {
      final userId = _getUserId();
      if (userId.isEmpty) {
        return const Result.failure(
          AuthFailure(message: 'Usuario no autenticado'),
        );
      }

      // Crear item de cola
      final queueItem = AddProductQueueItem.create(
        reporteId: data.reporteId,
        itemId: data.itemId,
        cantidadUsada: data.cantidadUsada,
        nombreSnapshot: data.nombreSnapshot,
        marcaSnapshot: data.marcaSnapshot,
        pileteroId: userId,
      );

      // Guardar en la cola
      await _addProductQueueBox.put(queueItem.clientLocalId, queueItem);

      _logger.info('Producto encolado para agregar a reporte', ctx: {
        'clientLocalId': queueItem.clientLocalId,
        'reporteId': data.reporteId,
        'itemId': data.itemId,
      });

      // Programar sincronización inmediata
      await _backgroundSyncService.scheduleImmediateSync();
      _logger.debug('Scheduled immediate sync for add_product queue');

      return const Result.success(null);
    } catch (e, st) {
      _logger.error('Error in addProductToReport',
          exception: e, stackTrace: st);
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }
}
