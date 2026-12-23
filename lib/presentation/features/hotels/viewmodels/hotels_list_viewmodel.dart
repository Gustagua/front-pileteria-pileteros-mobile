import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../data/services/report_draft_service.dart';
import '../../../../domain/core/result.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../infra/cache/visita_state_cache.dart';
import '../../../../infra/sync/sync_engine.dart';
import '../../sync/queued_reports.dart';
import '../../sync/viewmodels/sync_status_controller.dart';

/// Estado de carga.
enum HotelsState {
  initial,
  loading,
  loaded,
  error,
}

/// ViewModel para la lista de hoteles/cuentas.
class HotelsListViewModel extends ChangeNotifier {
  HotelsListViewModel({
    required CatalogRepository catalogRepository,
    required ReportDraftService draftService,
    required Future<void> Function() ensureCatalogs,
    required VisitaActiva? Function() openVisit,
    Future<void>? Function()? catalogSync,
    Stream<SyncEngineState>? catalogSyncStates,
    SyncStatusController? syncStatus,
    DateTime Function()? now,
  })  : _catalogRepository = catalogRepository,
        _draftService = draftService,
        _ensureCatalogs = ensureCatalogs,
        _openVisit = openVisit,
        _catalogSync = catalogSync,
        _syncStatus = syncStatus,
        _now = now ?? DateTime.now {
    _syncStatus?.addListener(_onQueueChanged);
    loadHotels();
    // La bajada de catálogos corre dentro del ciclo del motor (SYNC-28): si
    // termina con la lista abierta (un hotel recién asignado, una baja), se
    // recarga sola.
    _catalogSyncSub = catalogSyncStates?.listen((state) {
      if (state == SyncEngineState.idle) unawaited(refreshFromLocal());
    });
  }

  final CatalogRepository _catalogRepository;
  final ReportDraftService _draftService;

  /// Espera a que haya catálogo para mostrar la lista.
  final Future<void> Function() _ensureCatalogs;

  /// La bajada de catálogos que ya esté corriendo, si hay una.
  final Future<void>? Function()? _catalogSync;

  /// La visita abierta del piletero.
  final VisitaActiva? Function() _openVisit;

  /// El estado de la cola de envío (SYNC-32). Sin él, el hotel no sabe si algún
  /// reporte necesita atención.
  final SyncStatusController? _syncStatus;
  final DateTime Function() _now;

  void _onQueueChanged() {
    if (!_disposed) notifyListeners();
  }

  HotelsState _state = HotelsState.initial;
  String? _loadingPhase;
  List<Cuenta> _cuentas = [];
  List<Piscina> _piscinas = [];
  String? _errorMessage;
  String _searchQuery = '';

  // Estados de drafts por cuenta
  final Map<String, int> _inProgressCountByCuenta = {};
  final Map<String, int> _completedCountByCuenta = {};
  int _totalInProgress = 0;

  final _logger = ConsoleLogger(tag: 'HotelsListVM');

  bool _disposed = false;
  Future<void>? _watchedSyncFuture;
  StreamSubscription<SyncEngineState>? _catalogSyncSub;

  /// Estado actual.
  HotelsState get state => _state;

  /// Fase actual de carga (para mostrar en la UI durante loading).
  String? get loadingPhase => _loadingPhase;

  /// Lista de cuentas/hoteles.
  List<Cuenta> get cuentas => _filteredCuentas;

  /// Piscinas agrupadas por cuenta.
  Map<String, List<Piscina>> get piscinasByCuenta {
    final grouped = <String, List<Piscina>>{};
    for (final piscina in _piscinas) {
      grouped.putIfAbsent(piscina.cuentaId, () => []).add(piscina);
    }
    return grouped;
  }

  /// Obtiene una cuenta por ID.
  Cuenta? getCuentaById(String id) {
    return _cuentas.where((c) => c.id == id).firstOrNull;
  }

  /// La visita abierta del piletero, si hay una.
  VisitaActiva? get openVisit => _openVisit();

  /// La visita abierta en un hotel que ya no se ofrece (borrado, desasignado o
  /// inactivo): el hotel sigue en la lista para registrar la salida
  /// (mobile#149). Sale de la visita guardada, así que se muestra aunque el
  /// hotel ya no esté en el catálogo del teléfono.
  VisitaActiva? get unavailableVisit {
    final visit = openVisit;
    if (visit == null || getCuentaById(visit.cuentaId) != null) return null;
    return visit;
  }

  /// Cantidad de piscinas por cuenta.
  int piscinaCountByCuenta(String cuentaId) {
    return _piscinas.where((p) => p.cuentaId == cuentaId).length;
  }

  /// Cantidad de reportes en progreso por cuenta.
  int inProgressCountByCuenta(String cuentaId) {
    return _inProgressCountByCuenta[cuentaId] ?? 0;
  }

  /// Cantidad de reportes completados por cuenta.
  int completedCountByCuenta(String cuentaId) {
    return _completedCountByCuenta[cuentaId] ?? 0;
  }

  /// Cuántas piscinas del hotel tienen hoy un reporte cuyo envío «Necesita
  /// atención». Con alguna, la tarjeta del hotel no dice «todo completado»
  /// (mobile#125).
  int needsAttentionCountByCuenta(String cuentaId) {
    return poolsNeedingAttentionToday(
      _syncStatus?.overview,
      [
        for (final p in _piscinas)
          if (p.cuentaId == cuentaId) p.id,
      ],
      _now(),
    );
  }

  /// Si una cuenta tiene drafts en progreso.
  bool hasInProgressDrafts(String cuentaId) {
    return (_inProgressCountByCuenta[cuentaId] ?? 0) > 0;
  }

  /// Total de drafts en progreso (todos los hoteles).
  int get totalInProgress => _totalInProgress;

  /// Si hay algún draft en progreso.
  bool get hasAnyInProgress => _totalInProgress > 0;

  /// Cuentas filtradas por búsqueda.
  List<Cuenta> get _filteredCuentas {
    if (_searchQuery.isEmpty) return _cuentas;

    final query = _searchQuery.toLowerCase();
    return _cuentas.where((c) {
      return c.nombre.toLowerCase().contains(query) ||
          (c.direccion?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  /// Total de piscinas.
  int get totalPiscinas => _piscinas.length;

  /// Total de cuentas.
  int get totalCuentas => _cuentas.length;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Si está cargando.
  bool get isLoading => _state == HotelsState.loading;

  /// Query de búsqueda actual.
  String get searchQuery => _searchQuery;

  /// Actualiza la fase de carga visible al usuario y notifica a la UI.
  void _setPhase(String phase) {
    _loadingPhase = phase;
    notifyListeners();
  }

  /// Carga los hoteles/cuentas y piscinas.
  Future<void> loadHotels() async {
    _state = HotelsState.loading;
    _errorMessage = null;
    _setPhase('Descargando catálogos...');

    try {
      // Esperar a que los catálogos estén sincronizados
      await _ensureCatalogs();

      // Cargar cuentas y piscinas en paralelo
      _setPhase('Cargando hoteles...');
      final results = await Future.wait([
        _catalogRepository.getCuentas(),
        _catalogRepository.getPiscinas(),
      ]);

      final cuentasResult = results[0] as Result<List<Cuenta>, Failure>;
      final piscinasResult = results[1] as Result<List<Piscina>, Failure>;

      if (cuentasResult.isSuccess && piscinasResult.isSuccess) {
        _cuentas = cuentasResult.value.where((c) => c.activo).toList();
        _piscinas = piscinasResult.value;

        // Cargar estados de drafts
        _setPhase('Cargando estados de reportes...');
        _loadDraftStates();

        _loadingPhase = null;
        _state = HotelsState.loaded;

        // Si AppInit lanzó un delta-sync en background (caso local-first),
        // esperar a que termine y refrescar la lista silenciosamente.
        _scheduleBackgroundRefresh();
      } else {
        _loadingPhase = null;
        _errorMessage = cuentasResult.isFailure
            ? cuentasResult.error.message
            : piscinasResult.error.message;
        _state = HotelsState.error;
      }
    } catch (e) {
      _loadingPhase = null;
      _errorMessage = 'Error inicializando hoteles: $e';
      _state = HotelsState.error;
    }

    notifyListeners();
  }

  /// Si `AppInitializationService` está corriendo un sync de catálogos en
  /// background, espera a que termine y recarga la lista desde Hive.
  /// Si los datos no cambiaron, `notifyListeners` solo es un no-op visual.
  void _scheduleBackgroundRefresh() {
    final bgSync = _catalogSync?.call();
    if (bgSync == null) return;
    // Evitar suscribirse dos veces al mismo Future.
    if (identical(bgSync, _watchedSyncFuture)) return;
    _watchedSyncFuture = bgSync;

    unawaited(bgSync.then((_) async {
      if (_disposed) return;
      if (!identical(bgSync, _watchedSyncFuture)) return;
      await refreshFromLocal();
    }).catchError((Object e) {
      // El sync falló: el caché local sigue siendo válido.
      _logger.warn('Catalog sync failed', ctx: {'error': e.toString()});
    }));
  }

  /// Vuelve a leer hoteles y piscinas del caché local sin mostrar la carga.
  Future<void> refreshFromLocal() async {
    // Mientras carga por primera vez, esa carga ya lee lo último.
    if (_disposed || _state != HotelsState.loaded) return;
    try {
      final results = await Future.wait([
        _catalogRepository.getCuentas(),
        _catalogRepository.getPiscinas(),
      ]);
      if (_disposed) return;
      final cuentasResult = results[0] as Result<List<Cuenta>, Failure>;
      final piscinasResult = results[1] as Result<List<Piscina>, Failure>;
      if (cuentasResult.isFailure || piscinasResult.isFailure) return;
      _cuentas = cuentasResult.value.where((c) => c.activo).toList();
      _piscinas = piscinasResult.value;
      _loadDraftStates();
      notifyListeners();
    } catch (e) {
      // Refresh silencioso: si falla, mantener los datos locales mostrados.
      _logger.warn('Background refresh failed', ctx: {'error': e.toString()});
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _syncStatus?.removeListener(_onQueueChanged);
    unawaited(_catalogSyncSub?.cancel());
    super.dispose();
  }

  /// Carga los estados de drafts por cuenta.
  void _loadDraftStates() {
    _inProgressCountByCuenta.clear();
    _completedCountByCuenta.clear();
    _totalInProgress = 0;

    // Agrupar piscinas por cuenta
    for (final cuenta in _cuentas) {
      final piscinasDeCuenta = _piscinas
          .where((p) => p.cuentaId == cuenta.id)
          .map((p) => p.id.toString())
          .toList();

      if (piscinasDeCuenta.isEmpty) continue;

      // Obtener estados de las piscinas de esta cuenta
      final states = _draftService.getPoolStates(piscinasDeCuenta);

      var inProgress = 0;
      var completed = 0;

      for (final state in states.values) {
        switch (state) {
          case ReportState.inProgress:
            inProgress++;
          case ReportState.completed:
            completed++;
          case ReportState.notStarted:
            break;
        }
      }

      if (inProgress > 0) {
        _inProgressCountByCuenta[cuenta.id] = inProgress;
        _totalInProgress += inProgress;
      }
      if (completed > 0) {
        _completedCountByCuenta[cuenta.id] = completed;
      }
    }
  }

  /// Refresca solo los estados de drafts (sin recargar catálogos).
  void refreshDraftStates() {
    if (_state == HotelsState.loaded) {
      _loadDraftStates();
      notifyListeners();
    }
  }

  /// Filtra por búsqueda.
  void search(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  /// Limpia la búsqueda.
  void clearSearch() {
    _searchQuery = '';
    notifyListeners();
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadHotels();
  }
}
