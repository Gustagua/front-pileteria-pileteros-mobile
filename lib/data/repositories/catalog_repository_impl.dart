import 'package:gustagua_core/gustagua_core.dart';

import '../../domain/core/result.dart';
import '../../domain/entities/medicion.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../datasources/catalog_datasource.dart';

/// Implementación de CatalogRepository.
class CatalogRepositoryImpl implements CatalogRepository {
  CatalogRepositoryImpl({
    required CatalogLocalDataSource localDataSource,
    CatalogRemoteDataSource? remoteDataSource,
    LoggerPort? logger,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource,
        _logger = logger ?? const NullLogger();

  final CatalogLocalDataSource _localDataSource;
  final CatalogRemoteDataSource? _remoteDataSource;
  final LoggerPort _logger;

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Piscina>, Failure>> getPiscinas() async {
    try {
      final piscinas = await _localDataSource.getPiscinas();
      return Result.success(piscinas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Piscina, Failure>> getPiscinaById(String id) async {
    try {
      final piscina = await _localDataSource.getPiscinaById(id);
      if (piscina == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Piscina no encontrada'));
      }
      return Result.success(piscina);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROPIEDADES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Propiedad>, Failure>> getPropiedades() async {
    try {
      final propiedades = await _localDataSource.getPropiedades();
      return Result.success(propiedades);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<PropiedadPiscina>, Failure>> getPropiedadesByPiscina(
    String piscinaId,
  ) async {
    try {
      final props = await _localDataSource.getPropiedadesByPiscina(piscinaId);
      return Result.success(props);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Tarea>, Failure>> getTareas() async {
    try {
      final tareas = await _localDataSource.getTareas();
      return Result.success(tareas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<TareaPiscina>, Failure>> getTareasByPiscina(
    String piscinaId,
  ) async {
    try {
      final tareas = await _localDataSource.getTareasByPiscina(piscinaId);
      return Result.success(tareas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<TaskConfig>, Failure>> getTaskConfigs(
    String piscinaId,
  ) async {
    try {
      final configs = await _localDataSource.getTaskConfigs(piscinaId);
      return Result.success(configs);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<MedicionTipo>, Failure>> getMedicionTipos() async {
    try {
      final tipos = await _localDataSource.getMedicionTipos();
      return Result.success(tipos);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<MedicionTipo, Failure>> getMedicionTipoById(int id) async {
    try {
      final tipo = await _localDataSource.getMedicionTipoById(id);
      if (tipo == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Tipo de medición no encontrado'));
      }
      return Result.success(tipo);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<MedicionTipo>, Failure>> getMedicionesByPiscina(
    String piscinaId,
  ) async {
    try {
      final tipos = await _localDataSource.getMedicionesByPiscina(piscinaId);
      return Result.success(tipos);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<PropiedadMedicion>, Failure>> getPropiedadMediciones() async {
    try {
      final items = await _localDataSource.getPropiedadMediciones();
      return Result.success(items);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // STOCK
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Marca>, Failure>> getMarcas() async {
    try {
      final marcas = await _localDataSource.getMarcas();
      return Result.success(marcas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<Item>, Failure>> getItems() async {
    try {
      final items = await _localDataSource.getItems();
      return Result.success(items);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<void, Failure>> syncAll() async {
    _logger.debug('syncAll: iniciando sync de catálogos', ctx: {
      'hasRemoteDataSource': _remoteDataSource != null,
    });
    
    final catalogs = ['piscinas', 'propiedades', 'tareas', 'items'];
    int successCount = 0;
    int failCount = 0;
    
    for (final catalog in catalogs) {
      final result = await syncCatalog(catalog);
      if (result.isFailure) {
        failCount++;
        _logger.warn('syncAll: fallo en catálogo', ctx: {
          'catalog': catalog,
          'error': result.error.toString(),
        });
      } else {
        successCount++;
      }
    }
    
    _logger.info('syncAll: completado', ctx: {
      'success': successCount,
      'failed': failCount,
    });
    
    return const Result.success(null);
  }

  @override
  Future<Result<void, Failure>> syncCatalog(String catalogName) async {
    _logger.debug('syncCatalog: iniciando', ctx: {'catalog': catalogName});
    
    if (_remoteDataSource == null) {
      _logger.warn('syncCatalog: sin remoteDataSource, abortando', ctx: {
        'catalog': catalogName,
      });
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }

    try {
      final lastSync = await _localDataSource.getLastSyncDate(catalogName);
      _logger.debug('syncCatalog: lastSync obtenido', ctx: {
        'catalog': catalogName,
        'lastSync': lastSync?.toIso8601String(),
        'syncMode': lastSync != null ? 'delta' : 'full',
      });

      if (lastSync != null) {
        // Delta sync - solo cambios desde última sincronización
        final changes = await _remoteDataSource!.fetchChanges(
          catalogName,
          lastSync,
        );
        _logger.debug('syncCatalog: cambios obtenidos', ctx: {
          'catalog': catalogName,
          'changesCount': changes.length,
        });
        await _applyChanges(catalogName, changes);
      } else {
        // Full sync - descargar todo
        _logger.debug('syncCatalog: ejecutando fullSync', ctx: {
          'catalog': catalogName,
        });
        await _fullSync(catalogName);
      }

      await _localDataSource.setLastSyncDate(catalogName, DateTime.now());
      _logger.info('syncCatalog: completado', ctx: {'catalog': catalogName});
      return const Result.success(null);
    } catch (e) {
      _logger.error('syncCatalog: error', ctx: {
        'catalog': catalogName,
        'error': e.toString(),
      });
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<DateTime?> getLastSyncDate(String catalogName) async {
    return _localDataSource.getLastSyncDate(catalogName);
  }

  @override
  Future<void> invalidateCatalog(String catalogName) async {
    await _localDataSource.clearCatalog(catalogName);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // HELPERS
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _fullSync(String catalogName) async {
    if (_remoteDataSource == null) return;

    switch (catalogName) {
      case 'piscinas':
        // Nota: Se necesita userId del auth repository
        // Por ahora dejamos vacío - se completará en la integración
        break;
      case 'propiedades':
        final propiedades = await _remoteDataSource!.fetchPropiedades();
        await _localDataSource.savePropiedades(propiedades);
      case 'tareas':
        final tareas = await _remoteDataSource!.fetchTareas();
        await _localDataSource.saveTareas(tareas);
      case 'items':
        final marcas = await _remoteDataSource!.fetchMarcas();
        await _localDataSource.saveMarcas(marcas);
        final items = await _remoteDataSource!.fetchItems();
        await _localDataSource.saveItems(items);
    }
  }

  Future<void> _applyChanges(String catalogName, List<SyncChange> changes) async {
    // Aplicar cambios incrementales
    // Los cambios pueden ser inserts (I), updates (U) o deletes (D)
    for (final change in changes) {
      // Solo aplicar si tiene datos y coincide con el catálogo
      if (change.tipoEntidad != catalogName || change.datos == null) {
        continue;
      }

      final isDelete = change.accion == 'D';

      switch (catalogName) {
        case 'piscinas':
          if (!isDelete) {
            final piscina = Piscina.fromJson(change.datos!);
            await _localDataSource.savePiscinas([piscina]);
          }
          // No eliminamos piscinas localmente por seguridad
        case 'propiedades':
          if (!isDelete) {
            final prop = Propiedad.fromJson(change.datos!);
            await _localDataSource.savePropiedades([prop]);
          }
        case 'tareas':
          if (!isDelete) {
            final tarea = Tarea.fromJson(change.datos!);
            await _localDataSource.saveTareas([tarea]);
          }
        case 'items':
          if (!isDelete) {
            final item = Item.fromJson(change.datos!);
            await _localDataSource.saveItems([item]);
          }
      }
    }
  }
}
