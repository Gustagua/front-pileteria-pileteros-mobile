import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:http/http.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/catalog_repository.dart';
import '../../infra/logging/logger_port.dart';
import '../datasources/catalog_changes_page.dart';
import '../datasources/catalog_datasource.dart';

/// Un cambio del servidor que el teléfono no puede leer o aplicar (datos que no
/// tienen la forma esperada). No es un error de red: se resuelve bajando todo.
class _UnreadableChange implements Exception {
  _UnreadableChange(this.change, this.cause);

  final SyncChange change;
  final Object cause;

  @override
  String toString() =>
      'cambio ilegible (${change.tipoEntidad} ${change.accion} ${change.entidadId}): $cause';
}

/// Implementación de CatalogRepository.
///
/// La bajada (SYNC-28) lee los cambios del servidor con **su** cursor
/// (`get_catalog_changes`) y lo guarda solo cuando aplicó todo lo que trajo:
/// una lectura que falla no lo avanza (D-23). Los borrados y las bajas se
/// aplican (D-24). «Bajá todo» y «Forzar resincronización» descargan primero
/// y reemplazan al final: sin red o con un fallo a mitad de camino, lo que hay
/// en el teléfono queda como estaba (D-25). Lo bajado lleva el usuario al que
/// pertenece y se descarta si entra otro.
class CatalogRepositoryImpl implements CatalogRepository {
  CatalogRepositoryImpl({
    required CatalogLocalDataSource localDataSource,
    CatalogRemoteDataSource? remoteDataSource,
    LoggerPort? logger,
    String? Function()? currentUserId,
    DateTime Function()? now,
  })  : _localDataSource = localDataSource,
        _remoteDataSource = remoteDataSource,
        _logger = logger ?? const NullLogger(),
        _userIdProvider = currentUserId,
        _now = now ?? DateTime.now;

  final CatalogLocalDataSource _localDataSource;
  final CatalogRemoteDataSource? _remoteDataSource;
  final LoggerPort _logger;
  final String? Function()? _userIdProvider;
  final DateTime Function() _now;

  /// Cambios que se piden por página al servidor.
  static const _changesPageLimit = 500;

  /// Tope de páginas por corrida: si el servidor tiene más, lo que falta sigue
  /// en la próxima (el cursor guardado ya cubre lo aplicado).
  static const _maxPagesPerRun = 200;

  /// Catálogos que guarda el teléfono: los nombres que el servidor pone en
  /// `tipo_entidad`. El orden es el de la bajada completa.
  static const _catalogs = [
    'cuentas',
    'propiedades',
    'medicion_tipos',
    'propiedad_mediciones',
    'piscinas',
    'propiedades_piscina',
    'tareas',
    'tareas_piscina',
    'marcas',
    'unidades_medida',
    'items',
  ];

  /// Lo que depende de qué hoteles tiene asignados el piletero: cuando le
  /// asignan o le quitan uno, se vuelve a bajar entero (las piscinas de un
  /// hotel recién asignado no se vuelven a emitir como cambios).
  static const _assignmentDependents = {
    'cuentas',
    'piscinas',
    'propiedades_piscina',
    'tareas_piscina',
  };

  /// Catálogos que la bajada completa trae solo si están activos: un cambio que
  /// los deja inactivos equivale a borrarlos.
  static const _activeOnly = {
    'piscinas',
    'propiedades',
    'tareas',
    'marcas',
    'items',
    'unidades_medida',
  };

  /// Guard para prevenir syncs concurrentes.
  /// Múltiples callers comparten el mismo Future.
  Future<Result<void, Failure>>? _activeSyncAll;

  /// Obtiene el userId del usuario autenticado.
  String? get _currentUserId => _userIdProvider != null
      ? _userIdProvider()
      : Supabase.instance.client.auth.currentUser?.id;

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
  Future<Result<void, Failure>> syncAll() =>
      _exclusive(() => _doSync(force: false), joinRunning: true);

  @override
  Future<Result<void, Failure>> forceResync() =>
      _exclusive(() => _doSync(force: true), joinRunning: false);

  /// Una sola bajada a la vez. Quien pide lo mismo que ya corre ([joinRunning])
  /// comparte su resultado; quien pide algo distinto espera su turno.
  Future<Result<void, Failure>> _exclusive(
    Future<Result<void, Failure>> Function() job, {
    required bool joinRunning,
  }) async {
    final running = _activeSyncAll;
    if (running != null) {
      if (joinRunning) {
        _logger.debug('sync: ya en progreso, esperando sync existente');
        return running;
      }
      await running;
    }

    final run = job();
    _activeSyncAll = run;
    try {
      return await run;
    } finally {
      if (identical(_activeSyncAll, run)) _activeSyncAll = null;
    }
  }

  Future<Result<void, Failure>> _doSync({required bool force}) async {
    final remote = _remoteDataSource;
    if (remote == null) {
      _logger.warn('sync: sin remoteDataSource, abortando');
      return const Result.failure(NetworkFailure(message: 'Sin conexión'));
    }
    final userId = _currentUserId;
    if (userId == null) {
      return const Result.failure(AuthFailure(
        message: 'No hay una sesión para sincronizar los catálogos',
        code: 'CATALOG_NO_SESSION',
      ));
    }

    _logger.debug('sync: iniciando bajada de catálogos', ctx: {'force': force});
    try {
      await _discardIfOtherUser(userId);

      // «Forzar» no usa el cursor guardado: pide al servidor bajar todo. Lo
      // que hay en el teléfono no se toca hasta tener todo descargado.
      var cursor = force ? null : (await _localDataSource.getSyncMeta()).cursor;
      var fullDownloads = 0;

      for (var pages = 0; pages < _maxPagesPerRun; pages++) {
        final page = await remote.fetchCatalogChangesPage(
          cursor: cursor,
          limit: _changesPageLimit,
        );

        if (page.bajarTodo) {
          // Dos «bajá todo» seguidos no tienen sentido: algo anda mal del
          // lado del servidor. Se corta y no se avanza nada.
          if (fullDownloads >= 2) {
            return const Result.failure(ServerFailure(
              message: 'El servidor pidió bajar todo más de una vez seguida',
              code: 'CATALOG_FULL_DOWNLOAD_LOOP',
            ));
          }
          fullDownloads++;
          _logger.info('sync: bajada completa', ctx: {'motivo': page.motivo});
          await _downloadAll(userId, page.cursor);
          cursor = page.cursor;
          continue;
        }

        try {
          await _applyPage(page, userId);
          await _localDataSource.setSyncMeta(
            cursor: page.cursor,
            ownerId: userId,
          );
        } on _UnreadableChange catch (e) {
          // Un cambio que no se puede leer no se saltea (se perdería): se baja
          // todo, que es la verdad del servidor, y se sigue desde este cursor.
          if (fullDownloads >= 2) rethrow;
          fullDownloads++;
          _logger.warn('sync: cambio ilegible, se baja todo', ctx: {
            'error': e.toString(),
          });
          await _downloadAll(userId, page.cursor);
        }
        cursor = page.cursor;
        if (!page.hayMas) break;
      }

      await _markSynced();
      _logger.info('sync: bajada de catálogos completada');
      return const Result.success(null);
    } catch (e, st) {
      return Result.failure(_failureFor(e, st));
    }
  }

  @override
  Future<Result<void, Failure>> syncCatalog(String catalogName) {
    return _exclusive(() async {
      if (!_catalogs.contains(catalogName)) {
        return Result.failure(ValidationFailure(
          message: 'Catálogo desconocido: $catalogName',
        ));
      }
      if (_remoteDataSource == null) {
        return const Result.failure(NetworkFailure(message: 'Sin conexión'));
      }
      final userId = _currentUserId;
      if (userId == null) {
        return const Result.failure(AuthFailure(
          message: 'No hay una sesión para sincronizar los catálogos',
          code: 'CATALOG_NO_SESSION',
        ));
      }
      try {
        await _discardIfOtherUser(userId);
        final snapshot = await _downloadSnapshot(userId, {catalogName});
        _ensureStillUser(userId);
        await _localDataSource.replaceCatalogs(snapshot);
        await _localDataSource.setLastSyncDate(catalogName, _now());
        return const Result.success(null);
      } catch (e, st) {
        return Result.failure(_failureFor(e, st));
      }
    }, joinRunning: false);
  }

  /// Baja todos los catálogos a memoria y, recién con todo en la mano, los
  /// reemplaza. Un fallo antes de reemplazar no toca nada. Cuando termina, el
  /// teléfono sigue desde [cursor].
  Future<void> _downloadAll(String userId, String cursor) async {
    final snapshot = await _downloadSnapshot(userId, _catalogs.toSet());
    _ensureStillUser(userId);

    // Sin cursor mientras se reemplaza: si la app muere en el medio, la
    // próxima bajada es completa y no sigue desde un punto que ya no vale.
    final previousOwner = (await _localDataSource.getSyncMeta()).ownerId;
    await _localDataSource.setSyncMeta(cursor: null, ownerId: previousOwner);
    await _localDataSource.replaceCatalogs(snapshot);
    await _localDataSource.setSyncMeta(cursor: cursor, ownerId: userId);
  }

  /// Descarga los catálogos [names] a memoria. Si algo falla lanza, y no se
  /// guardó nada.
  Future<CatalogSnapshot> _downloadSnapshot(
    String userId,
    Set<String> names,
  ) async {
    final remote = _remoteDataSource!;
    bool wants(String name) => names.contains(name);

    final cuentas = wants('cuentas') ? await remote.fetchCuentas(userId) : null;
    final propiedades =
        wants('propiedades') ? await remote.fetchPropiedades() : null;
    final medicionTipos =
        wants('medicion_tipos') ? await remote.fetchMedicionTipos() : null;
    final propiedadMediciones = wants('propiedad_mediciones')
        ? await remote.fetchPropiedadMediciones()
        : null;
    final piscinas =
        wants('piscinas') ? await remote.fetchPiscinas(userId) : null;
    final propiedadesPiscina = wants('propiedades_piscina')
        ? await remote.fetchAllPropiedadesPiscina()
        : null;
    final tareas = wants('tareas') ? await remote.fetchTareas() : null;
    final tareasPiscina =
        wants('tareas_piscina') ? await remote.fetchAllTareasPiscina() : null;
    // Los productos van con sus marcas.
    final marcas =
        wants('marcas') || wants('items') ? await remote.fetchMarcas() : null;
    final unidades =
        wants('unidades_medida') ? await remote.fetchUnidades() : null;
    final items = wants('items') ? await remote.fetchItems() : null;

    return CatalogSnapshot(
      cuentas: cuentas,
      piscinas: piscinas,
      propiedades: propiedades,
      propiedadesPiscina: propiedadesPiscina,
      tareas: tareas,
      tareasPiscina: tareasPiscina,
      marcas: marcas,
      items: items,
      unidades: unidades,
      medicionTipos: medicionTipos,
      propiedadMediciones: propiedadMediciones,
    );
  }

  /// Si la sesión cambió mientras se descargaba, lo descargado es de otro
  /// usuario: no se guarda.
  void _ensureStillUser(String userId) {
    if (_currentUserId != userId) {
      throw const _UserChangedDuringSync();
    }
  }

  /// Lo bajado es de un usuario. Si ahora hay otro, el catálogo anterior se
  /// descarta entero (con su cursor) y se baja el del nuevo. Un catálogo sin
  /// dueño registrado (de una versión vieja de la app) se conserva, pero sin
  /// cursor: la primera bajada es completa y lo reemplaza.
  Future<void> _discardIfOtherUser(String userId) async {
    final meta = await _localDataSource.getSyncMeta();
    final owner = meta.ownerId;
    if (owner != null && owner != userId) {
      _logger.info('sync: cambió el usuario, se descarta el catálogo anterior');
      await _localDataSource.clearAll();
      await _localDataSource.setSyncMeta(cursor: null, ownerId: userId);
    }
  }

  Future<void> _markSynced() async {
    final now = _now();
    for (final catalog in _catalogs) {
      await _localDataSource.setLastSyncDate(catalog, now);
    }
  }

  Failure _failureFor(Object error, StackTrace stackTrace) {
    if (error is SocketException ||
        error is ClientException ||
        error is TimeoutException) {
      _logger.warn('sync: error de red', ctx: {'error': error.toString()});
      return NetworkFailure(
        message: error.toString(),
        isTimeout: error is TimeoutException,
      );
    }
    if (error is PostgrestException) {
      final code = error.code ?? '';
      final isAuth = code == '42501' || code == 'PGRST301' || code == '401';
      _logger.error('sync: error del servidor', ctx: {
        'code': code,
        'error': error.message,
      });
      if (isAuth) {
        return AuthFailure(
          message: 'Sin permisos para sincronizar los catálogos ($code)',
          code: 'CATALOG_AUTH_ERROR',
          isExpiredToken: code == 'PGRST301' || code == '401',
        );
      }
      return ServerFailure(
        message: error.message,
        code: code.isEmpty ? null : code,
      );
    }
    if (error is _UserChangedDuringSync) {
      return const AuthFailure(
        message: 'Cambió el usuario durante la sincronización',
        code: 'CATALOG_USER_CHANGED',
      );
    }
    _logger.error('sync: error', exception: error, stackTrace: stackTrace);
    return UnexpectedFailure(message: error.toString());
  }

  // ── Aplicar cambios ────────────────────────────────────────────────────────

  /// Aplica todos los cambios de una página. Si algo falla lanza y el cursor
  /// no avanza: aplicar un cambio dos veces es inocuo.
  Future<void> _applyPage(CatalogChangesPage page, String userId) async {
    // Asignación o baja de un hotel: lo que cuelga de él se vuelve a bajar. Esa
    // bajada es la verdad del servidor de ahora, así que reemplaza a los
    // cambios de esos catálogos que trae la página (y si falla, esos cambios
    // tampoco quedan a medias).
    final refreshAssignments = page.cambios.any((change) {
      if (change.tipoEntidad != 'user_cuentas') return false;
      final who = change.datos?['user_id'] ?? change.entidadId?.split(':')[0];
      return who == null || who == userId;
    });

    for (final change in page.cambios) {
      if (change.tipoEntidad == 'user_cuentas') continue;
      if (refreshAssignments &&
          _assignmentDependents.contains(change.tipoEntidad)) {
        continue;
      }
      await _applyChange(change);
    }

    if (refreshAssignments) {
      final snapshot = await _downloadSnapshot(userId, _assignmentDependents);
      _ensureStillUser(userId);
      await _localDataSource.replaceCatalogs(snapshot);
    }
  }

  int _idOf(SyncChange change, String key) {
    final value = change.datos![key];
    final id = value is num ? value.toInt() : int.tryParse('$value');
    if (id == null) {
      throw FormatException('falta $key en los datos del cambio');
    }
    return id;
  }

  Future<void> _applyChange(SyncChange change) async {
    final catalog = change.tipoEntidad;
    final datos = change.datos;
    if (!_catalogs.contains(catalog) || datos == null) return;

    // Una baja, o dejar inactivo lo que la bajada completa solo trae activo,
    // saca el registro del teléfono.
    final remove = change.accion == 'D' ||
        (_activeOnly.contains(catalog) && datos['activo'] == false);

    try {
      switch (catalog) {
        case 'cuentas':
          if (remove) {
            await _localDataSource.deleteCuenta(datos['id'] as String);
          } else {
            await _localDataSource.saveCuentas([Cuenta.fromJson(datos)]);
          }
        case 'piscinas':
          if (remove) {
            await _localDataSource.deletePiscina(_idOf(change, 'id'));
          } else {
            await _localDataSource.savePiscinas([Piscina.fromJson(datos)]);
          }
        case 'propiedades_piscina':
          if (remove) {
            await _localDataSource.deletePropiedadPiscina(
              piscinaId: _idOf(change, 'piscina_id'),
              propiedadId: _idOf(change, 'propiedad_id'),
            );
          } else {
            await _localDataSource
                .savePropiedadesPiscina([PropiedadPiscina.fromJson(datos)]);
          }
        case 'propiedades':
          if (remove) {
            await _localDataSource.deletePropiedad(_idOf(change, 'id'));
          } else {
            await _localDataSource.savePropiedades([Propiedad.fromJson(datos)]);
          }
        case 'tareas':
          if (remove) {
            await _localDataSource.deleteTarea(_idOf(change, 'id'));
          } else {
            await _localDataSource.saveTareas([Tarea.fromJson(datos)]);
          }
        case 'tareas_piscina':
          if (remove) {
            await _localDataSource.deleteTareaPiscina(
              piscinaId: _idOf(change, 'piscina_id'),
              tareaId: _idOf(change, 'tarea_id'),
            );
          } else {
            await _localDataSource
                .saveTareasPiscina([TareaPiscina.fromJson(datos)]);
          }
        case 'marcas':
          if (remove) {
            await _localDataSource.deleteMarca(_idOf(change, 'id'));
          } else {
            await _localDataSource.saveMarcas([Marca.fromJson(datos)]);
          }
        case 'items':
          if (remove) {
            await _localDataSource.deleteItem(_idOf(change, 'id'));
          } else {
            await _localDataSource.saveItems([Item.fromJson(datos)]);
          }
        case 'unidades_medida':
          if (remove) {
            await _localDataSource.deleteUnidad(_idOf(change, 'id'));
          } else {
            await _localDataSource.saveUnidades([UnidadMedida.fromJson(datos)]);
          }
        case 'medicion_tipos':
          if (remove) {
            await _localDataSource.deleteMedicionTipo(_idOf(change, 'id'));
          } else {
            await _localDataSource.saveMedicionTipos([MedicionTipo.fromJson(datos)]);
          }
        case 'propiedad_mediciones':
          if (remove) {
            await _localDataSource.deletePropiedadMedicion(
              propiedadId: _idOf(change, 'propiedad_id'),
              medicionTipoId: _idOf(change, 'medicion_tipo_id'),
            );
          } else {
            await _localDataSource
                .savePropiedadMediciones([PropiedadMedicion.fromJson(datos)]);
          }
      }
    } on TypeError catch (e) {
      throw _UnreadableChange(change, e);
    } on FormatException catch (e) {
      throw _UnreadableChange(change, e);
    }
  }

  @override
  Future<DateTime?> getLastSyncDate(String catalogName) async {
    return _localDataSource.getLastSyncDate(catalogName);
  }

  @override
  Future<void> invalidateCatalog(String catalogName) async {
    await _localDataSource.clearCatalog(catalogName);
    // Lo borrado no vuelve por cambios: sin cursor, la próxima bajada es
    // completa.
    final owner = (await _localDataSource.getSyncMeta()).ownerId;
    await _localDataSource.setSyncMeta(cursor: null, ownerId: owner);
  }

  @override
  Future<bool> hasMinimalLocalData() async {
    // Si lo guardado es de otro usuario, para este no hay catálogo.
    final userId = _currentUserId;
    if (userId != null) await _discardIfOtherUser(userId);
    return _localDataSource.hasMinimalCatalog();
  }
}

/// La sesión cambió de usuario mientras se descargaba.
class _UserChangedDuringSync implements Exception {
  const _UserChangedDuringSync();
}
