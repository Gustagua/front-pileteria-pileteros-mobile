import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:http/http.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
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

  /// Guard para prevenir syncAll() concurrentes.
  /// Múltiples callers comparten el mismo Future.
  Future<Result<void, Failure>>? _activeSyncAll;

  /// Obtiene el userId del usuario autenticado.
  String? get _currentUserId => Supabase.instance.client.auth.currentUser?.id;

  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<Cuenta>, Failure>> getCuentas() async {
    try {
      final cuentas = await _localDataSource.getCuentas();
      return Result.success(cuentas);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Cuenta, Failure>> getCuentaById(String id) async {
    try {
      final cuenta = await _localDataSource.getCuentaById(id);
      if (cuenta == null) {
        return const Result.failure(
            NotFoundFailure(message: 'Cuenta no encontrada'));
      }
      return Result.success(cuenta);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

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
  Future<Result<List<PropiedadMedicion>, Failure>>
      getPropiedadMediciones() async {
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

  @override
  Future<Result<List<UnidadMedida>, Failure>> getUnidades() async {
    try {
      final unidades = await _localDataSource.getUnidades();
      return Result.success(unidades);
    } catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<void, Failure>> syncAll() async {
    // Si ya hay un sync en progreso, compartir el mismo Future
    if (_activeSyncAll != null) {
      _logger.debug('syncAll: ya en progreso, esperando sync existente');
      return _activeSyncAll!;
    }

    _activeSyncAll = _doSyncAll();
    try {
      return await _activeSyncAll!;
    } finally {
      _activeSyncAll = null;
    }
  }

  Future<Result<void, Failure>> _doSyncAll() async {
    _logger.debug('syncAll: iniciando sync de catálogos', ctx: {
      'hasRemoteDataSource': _remoteDataSource != null,
    });

    // Orden importante:
    // 1. cuentas primero (para mostrar nombres de hoteles)
    // 2. propiedades antes de piscinas (piscinas sincroniza propiedades_piscina)
    // 3. medicion_tipos y propiedad_mediciones ANTES de usar getMedicionesByPiscina
    final catalogs = [
      'cuentas',
      'propiedades',
      'medicion_tipos', // Tipos de medición
      'propiedad_mediciones', // Qué mediciones habilita cada propiedad
      'piscinas',
      'propiedades_piscina', // Relaciones piscina-propiedad (delta)
      'tareas',
      'tareas_piscina', // Scheduling por piscina (delta)
      'marcas', // Catálogo separado (delta)
      'unidades_medida',
      'items',
    ];
    int successCount = 0;
    int failCount = 0;
    Failure? firstFailure;

    for (final catalog in catalogs) {
      final result = await syncCatalog(catalog);
      if (result.isFailure) {
        failCount++;
        firstFailure ??= result.error;
        _logger.warn('syncAll: fallo en catálogo', ctx: {
          'catalog': catalog,
          'error': result.error.toString(),
        });

        // Si es error de auth, abortar los catálogos restantes
        if (result.error is AuthFailure) {
          _logger.error('syncAll: error de auth, abortando catálogos restantes',
              ctx: {
            'failedAt': catalog,
            'remaining': catalogs.length - catalogs.indexOf(catalog) - 1,
          });
          break;
        }
      } else {
        successCount++;
      }
    }

    _logger.info('syncAll: completado', ctx: {
      'success': successCount,
      'failed': failCount,
    });

    if (failCount > 0) {
      return Result.failure(
        firstFailure ??
            const UnexpectedFailure(
              message: 'Sync incompleto: uno o más catálogos fallaron',
            ),
      );
    }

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
      // 1. Comparar versiones para evitar requests innecesarios
      final localVersion = await _localDataSource.getLocalVersion(catalogName);
      final remoteVersionData =
          await _remoteDataSource!.fetchCatalogVersion(catalogName);
      final remoteVersion = remoteVersionData?.version;

      _logger.debug('syncCatalog: comparando versiones', ctx: {
        'catalog': catalogName,
        'localVersion': localVersion,
        'remoteVersion': remoteVersion,
      });

      // catalog_versions es crítico para el flujo de delta sync.
      // Si no se puede leer (RLS/permisos), fallamos explícitamente.
      if (remoteVersion == null) {
        _logger.error('syncCatalog: sin acceso a catalog_versions', ctx: {
          'catalog': catalogName,
        });
        return Result.failure(
          AuthFailure(
            message:
                'Sin permisos para leer pileteria.catalog_versions en $catalogName',
            code: 'CATALOG_VERSION_PERMISSION_DENIED',
          ),
        );
      }

      // Si las versiones coinciden, no hay nada que sincronizar
      if (localVersion > 0 && localVersion == remoteVersion) {
        _logger.info('syncCatalog: versiones iguales, omitiendo', ctx: {
          'catalog': catalogName,
          'version': localVersion,
        });
        return const Result.success(null);
      }

      // 2. Decidir modo de sync
      final lastSync = await _localDataSource.getLastSyncDate(catalogName);
      _logger.debug('syncCatalog: lastSync obtenido', ctx: {
        'catalog': catalogName,
        'lastSync': lastSync?.toIso8601String(),
        'syncMode': lastSync != null ? 'delta' : 'full',
      });

      if (lastSync != null && localVersion > 0) {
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

      // 3. Actualizar estado local
      await _localDataSource.setLastSyncDate(catalogName, DateTime.now());
      await _localDataSource.setLocalVersion(catalogName, remoteVersion);

      _logger.info('syncCatalog: completado', ctx: {
        'catalog': catalogName,
        'newVersion': remoteVersion,
      });
      return const Result.success(null);
    } on SocketException catch (e) {
      _logger.warn('syncCatalog: error de red', ctx: {
        'catalog': catalogName,
        'error': e.toString(),
      });
      return Result.failure(NetworkFailure(message: e.toString()));
    } on ClientException catch (e) {
      _logger.warn('syncCatalog: error de red', ctx: {
        'catalog': catalogName,
        'error': e.toString(),
      });
      return Result.failure(NetworkFailure(message: e.toString()));
    } on PostgrestException catch (e) {
      // Error de auth/permisos propagado desde fetchCatalogVersion
      final code = e.code ?? '';
      _logger.error('syncCatalog: error de auth/permisos', ctx: {
        'catalog': catalogName,
        'code': code,
        'error': e.message,
      });
      return Result.failure(
        AuthFailure(
          message: 'Sin permisos para sincronizar $catalogName ($code)',
          code: 'CATALOG_AUTH_ERROR',
          isExpiredToken: code == 'PGRST301' || code == '401',
        ),
      );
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

    final userId = _currentUserId;

    switch (catalogName) {
      case 'cuentas':
        if (userId == null) {
          _logger.warn('_fullSync: no userId para cuentas');
          return;
        }
        final cuentas = await _remoteDataSource!.fetchCuentas(userId);
        await _localDataSource.saveCuentas(cuentas);
        break;
      case 'piscinas':
        if (userId == null) {
          _logger.warn('_fullSync: no userId para piscinas');
          return;
        }
        final piscinas = await _remoteDataSource!.fetchPiscinas(userId);
        await _localDataSource.savePiscinas(piscinas);

        // Sincronizar propiedades y tareas por piscina
        for (final piscina in piscinas) {
          final piscinaId = piscina.id.toString();

          // Propiedades de la piscina
          final propPiscina =
              await _remoteDataSource!.fetchPropiedadesByPiscina(piscinaId);
          await _localDataSource.savePropiedadesPiscina(propPiscina);

          // Tareas de la piscina
          final tareasPiscina =
              await _remoteDataSource!.fetchTareasByPiscina(piscinaId);
          await _localDataSource.saveTareasPiscina(tareasPiscina);
        }
        break;
      case 'propiedades_piscina':
        // Full sync para relaciones: recorrer piscinas y bajar relaciones.
        // Esto se usa cuando no hay lastSync/localVersion para este catálogo.
        final piscinasLocales = await _localDataSource.getPiscinas();
        final piscinas = piscinasLocales.isNotEmpty
            ? piscinasLocales
            : (userId != null
                ? await _remoteDataSource!.fetchPiscinas(userId)
                : <Piscina>[]);

        if (piscinas.isEmpty) {
          _logger.warn('_fullSync: sin piscinas para propiedades_piscina');
          return;
        }

        // Guardar piscinas si vinieron remotas
        if (piscinasLocales.isEmpty && piscinas.isNotEmpty) {
          await _localDataSource.savePiscinas(piscinas);
        }

        for (final piscina in piscinas) {
          final piscinaId = piscina.id.toString();
          final rel =
              await _remoteDataSource!.fetchPropiedadesByPiscina(piscinaId);
          await _localDataSource.savePropiedadesPiscina(rel);
        }
        break;
      case 'propiedades':
        final propiedades = await _remoteDataSource!.fetchPropiedades();
        await _localDataSource.savePropiedades(propiedades);
        break;
      case 'tareas':
        final tareas = await _remoteDataSource!.fetchTareas();
        await _localDataSource.saveTareas(tareas);

        // También sincronizar tareas_piscina para todas las piscinas locales
        final piscinasLocales = await _localDataSource.getPiscinas();
        for (final piscina in piscinasLocales) {
          final piscinaId = piscina.id.toString();
          final tareasPiscina =
              await _remoteDataSource!.fetchTareasByPiscina(piscinaId);
          await _localDataSource.saveTareasPiscina(tareasPiscina);
        }
        break;
      case 'tareas_piscina':
        // Full sync de scheduling por piscina.
        final piscinasLocales = await _localDataSource.getPiscinas();
        final piscinas = piscinasLocales.isNotEmpty
            ? piscinasLocales
            : (userId != null
                ? await _remoteDataSource!.fetchPiscinas(userId)
                : <Piscina>[]);

        if (piscinas.isEmpty) {
          _logger.warn('_fullSync: sin piscinas para tareas_piscina');
          return;
        }

        if (piscinasLocales.isEmpty && piscinas.isNotEmpty) {
          await _localDataSource.savePiscinas(piscinas);
        }

        for (final piscina in piscinas) {
          final piscinaId = piscina.id.toString();
          final rel = await _remoteDataSource!.fetchTareasByPiscina(piscinaId);
          await _localDataSource.saveTareasPiscina(rel);
        }
        break;
      case 'marcas':
        final marcas = await _remoteDataSource!.fetchMarcas();
        await _localDataSource.saveMarcas(marcas);
        break;
      case 'items':
        final marcas = await _remoteDataSource!.fetchMarcas();
        await _localDataSource.saveMarcas(marcas);
        final items = await _remoteDataSource!.fetchItems();
        await _localDataSource.saveItems(items);
        break;
      case 'unidades_medida':
        final unidades = await _remoteDataSource!.fetchUnidades();
        await _localDataSource.saveUnidades(unidades);
        break;
      case 'medicion_tipos':
        final medicionTipos = await _remoteDataSource!.fetchMedicionTipos();
        await _localDataSource.saveMedicionTipos(medicionTipos);
        break;
      case 'propiedad_mediciones':
        final propMediciones =
            await _remoteDataSource!.fetchPropiedadMediciones();
        await _localDataSource.savePropiedadMediciones(propMediciones);
        break;
      default:
        break;
    }
  }

  Future<void> _applyChanges(
      String catalogName, List<SyncChange> changes) async {
    // Aplicar cambios incrementales
    // Los cambios pueden ser inserts (I), updates (U) o deletes (D)
    for (final change in changes) {
      // Solo aplicar si tiene datos y coincide con el catálogo
      if (change.tipoEntidad != catalogName || change.datos == null) {
        continue;
      }

      final isDelete = change.accion == 'D';

      switch (catalogName) {
        case 'cuentas':
          if (!isDelete) {
            final cuenta = Cuenta.fromJson(change.datos!);
            await _localDataSource.saveCuentas([cuenta]);
          }
          // No eliminamos cuentas localmente por seguridad
          break;
        case 'piscinas':
          if (!isDelete) {
            final piscina = Piscina.fromJson(change.datos!);
            await _localDataSource.savePiscinas([piscina]);
          }
          // No eliminamos piscinas localmente por seguridad
          break;
        case 'propiedades_piscina':
          if (!isDelete) {
            final rel = PropiedadPiscina.fromJson(change.datos!);
            await _localDataSource.savePropiedadesPiscina([rel]);
          } else {
            final piscinaId = change.datos!['piscina_id'] as int?;
            final propiedadId = change.datos!['propiedad_id'] as int?;
            if (piscinaId != null && propiedadId != null) {
              await _localDataSource.deletePropiedadPiscina(
                piscinaId: piscinaId,
                propiedadId: propiedadId,
              );
            }
          }
          break;
        case 'propiedades':
          if (!isDelete) {
            final prop = Propiedad.fromJson(change.datos!);
            await _localDataSource.savePropiedades([prop]);
          }
          break;
        case 'tareas':
          if (!isDelete) {
            final tarea = Tarea.fromJson(change.datos!);
            await _localDataSource.saveTareas([tarea]);
          }
          break;
        case 'tareas_piscina':
          if (!isDelete) {
            final rel = TareaPiscina.fromJson(change.datos!);
            await _localDataSource.saveTareasPiscina([rel]);
          } else {
            final piscinaId = change.datos!['piscina_id'] as int?;
            final tareaId = change.datos!['tarea_id'] as int?;
            if (piscinaId != null && tareaId != null) {
              await _localDataSource.deleteTareaPiscina(
                piscinaId: piscinaId,
                tareaId: tareaId,
              );
            }
          }
          break;
        case 'marcas':
          if (!isDelete) {
            final marca = Marca.fromJson(change.datos!);
            await _localDataSource.saveMarcas([marca]);
          } else {
            final id = change.datos!['id'] as int?;
            if (id != null) {
              await _localDataSource.deleteMarca(id);
            }
          }
          break;
        case 'items':
          if (!isDelete) {
            final item = Item.fromJson(change.datos!);
            await _localDataSource.saveItems([item]);
          } else {
            final id = change.datos!['id'] as int?;
            if (id != null) {
              await _localDataSource.deleteItem(id);
            }
          }
          break;
        case 'unidades_medida':
          if (!isDelete) {
            final unidad = UnidadMedida.fromJson(change.datos!);
            await _localDataSource.saveUnidades([unidad]);
          } else {
            final id = change.datos!['id'] as int?;
            if (id != null) {
              await _localDataSource.deleteUnidad(id);
            }
          }
          break;
        case 'medicion_tipos':
          if (!isDelete) {
            final tipo = MedicionTipo.fromJson(change.datos!);
            await _localDataSource.saveMedicionTipos([tipo]);
          } else {
            final id = change.datos!['id'] as int?;
            if (id != null) {
              await _localDataSource.deleteMedicionTipo(id);
            }
          }
          break;
        case 'propiedad_mediciones':
          if (!isDelete) {
            final rel = PropiedadMedicion.fromJson(change.datos!);
            await _localDataSource.savePropiedadMediciones([rel]);
          } else {
            final propiedadId = change.datos!['propiedad_id'] as int?;
            final medicionTipoId = change.datos!['medicion_tipo_id'] as int?;
            if (propiedadId != null && medicionTipoId != null) {
              await _localDataSource.deletePropiedadMedicion(
                propiedadId: propiedadId,
                medicionTipoId: medicionTipoId,
              );
            }
          }
          break;
        default:
          break;
      }
    }
  }
}
