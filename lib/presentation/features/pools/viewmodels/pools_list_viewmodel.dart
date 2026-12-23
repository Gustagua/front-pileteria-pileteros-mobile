import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../data/services/report_draft_service.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../infra/sync/sync_engine.dart';
import '../../sync/queued_reports.dart';
import '../../sync/sync_overview.dart';
import '../../sync/viewmodels/sync_status_controller.dart';

/// Estado de la lista de piscinas.
enum PoolsState {
  initial,
  loading,
  loaded,
  error,
}

/// Estado de reporte de una piscina.
enum PiscinaReportState {
  /// Sin reporte iniciado hoy.
  notStarted,
  
  /// Reporte en progreso (borrador guardado).
  inProgress,
  
  /// Reporte enviado/completado hoy.
  completed,
}

/// ViewModel para lista de piscinas de una cuenta.
class PoolsListViewModel extends ChangeNotifier {
  PoolsListViewModel({
    required CatalogRepository catalogRepository,
    required ReportDraftService draftService,
    required this.cuentaId,
    SyncStatusController? syncStatus,
    DateTime Function()? now,
    bool Function()? isHotelRetired,
    Stream<void>? catalogChanges,
    Stream<SyncEngineState>? catalogSyncStates,
  })  : _catalogRepository = catalogRepository,
        _draftService = draftService,
        _syncStatus = syncStatus,
        _now = now ?? DateTime.now,
        _isHotelRetired = isHotelRetired {
    _syncStatus?.addListener(_onQueueChanged);
    // La bajada de catálogos puede dar de baja el hotel con esta lista abierta
    // (mobile#149).
    _catalogChangesSub = catalogChanges?.listen((_) {
      unawaited(_refreshFromLocal());
    });
    _catalogSyncSub = catalogSyncStates?.listen((state) {
      if (state == SyncEngineState.idle) unawaited(_refreshFromLocal());
    });
    loadPools();
  }

  final bool Function()? _isHotelRetired;
  StreamSubscription<void>? _catalogChangesSub;
  StreamSubscription<SyncEngineState>? _catalogSyncSub;
  bool _isHotelUnavailable = false;

  /// El hotel ya no está disponible (borrado, desasignado o inactivo): no se
  /// inician reportes y solo queda registrar la salida (mobile#149).
  bool get isHotelUnavailable => _isHotelUnavailable;

  /// El estado de la cola de envío (SYNC-32). Sin él, la lista dice solo
  /// «Reporte completado».
  final SyncStatusController? _syncStatus;
  final DateTime Function() _now;
  bool _disposed = false;

  void _onQueueChanged() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncStatus?.removeListener(_onQueueChanged);
    unawaited(_catalogChangesSub?.cancel());
    unawaited(_catalogSyncSub?.cancel());
    super.dispose();
  }

  /// El estado real de envío del reporte de hoy de una piscina, o `null` si ya
  /// llegó completo (o no se mandó nada): «En el teléfono», «Enviando»,
  /// «Enviado, faltan 2 fotos» o «Necesita atención».
  SyncGroup? syncGroupOfToday(String piscinaId) {
    final id = int.tryParse(piscinaId);
    if (id == null) return null;
    return queuedReportOfPoolToday(_syncStatus?.overview, id, _now());
  }

  final CatalogRepository _catalogRepository;
  final ReportDraftService _draftService;
  final String cuentaId;

  PoolsState _state = PoolsState.initial;
  List<Piscina> _piscinas = [];
  String? _errorMessage;
  
  // Estados de reportes por piscina
  final Map<String, PiscinaReportState> _reportStates = {};
  int _completedCount = 0;
  int _inProgressCount = 0;

  /// Estado actual.
  PoolsState get state => _state;

  /// Lista de piscinas.
  List<Piscina> get piscinas => _piscinas;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Si está cargando.
  bool get isLoading => _state == PoolsState.loading;

  /// Cantidad de piscinas con reporte completado.
  int get completedCount => _completedCount;

  /// Cantidad de piscinas con reporte en progreso.
  int get inProgressCount => _inProgressCount;

  /// Las piscinas con un borrador sin terminar, en el orden de la lista.
  List<Piscina> get inProgressPiscinas => [
    for (final piscina in _piscinas)
      if (isInProgress(piscina.id.toString())) piscina,
  ];

  /// Si la piscina tiene un borrador sin terminar.
  bool isInProgress(String piscinaId) =>
      _reportStates[piscinaId] == PiscinaReportState.inProgress;

  /// Si hay reportes pendientes (en progreso o no iniciados).
  bool get hasPendingReports => 
      _piscinas.length > _completedCount;

  /// Obtiene el estado de reporte de una piscina.
  PiscinaReportState getReportState(String piscinaId) {
    return _reportStates[piscinaId] ?? PiscinaReportState.notStarted;
  }

  /// Carga las piscinas de la cuenta.
  Future<void> loadPools() async {
    _state = PoolsState.loading;
    _errorMessage = null;
    _isHotelUnavailable = _isHotelRetired?.call() ?? false;
    notifyListeners();

    final result = await _catalogRepository.getPiscinas();

    if (result.isSuccess) {
      // Filtrar por cuenta
      _piscinas = result.value
          .where((p) => p.cuentaId == cuentaId)
          .toList();
      
      // Cargar estados de reportes (síncrono, usa datos en memoria de Hive)
      _loadReportStates();
      
      _state = PoolsState.loaded;
    } else {
      _errorMessage = result.error.message;
      _state = PoolsState.error;
    }

    notifyListeners();
  }

  /// Vuelve a mirar el hotel y sus piscinas sin mostrar la carga.
  Future<void> _refreshFromLocal() async {
    if (_disposed) return;
    final unavailable = _isHotelRetired?.call() ?? false;
    if (unavailable != _isHotelUnavailable) {
      _isHotelUnavailable = unavailable;
      notifyListeners();
    }
    // Mientras carga por primera vez, esa carga ya lee lo último.
    if (_state != PoolsState.loaded) return;
    final result = await _catalogRepository.getPiscinas();
    // Si falla, quedan las que se ven.
    if (_disposed || result.isFailure) return;
    _piscinas = result.value.where((p) => p.cuentaId == cuentaId).toList();
    _loadReportStates();
    notifyListeners();
  }

  /// Carga los estados de reportes para las piscinas usando DraftService.
  void _loadReportStates() {
    _reportStates.clear();
    _completedCount = 0;
    _inProgressCount = 0;

    // Obtener IDs de piscinas
    final piscinaIds = _piscinas.map((p) => p.id.toString()).toList();
    
    // Obtener estados de todas las piscinas de una vez
    final states = _draftService.getPoolStates(piscinaIds);
    
    for (final entry in states.entries) {
      final reportState = entry.value;
      
      // Mapear ReportState del servicio a PiscinaReportState del viewmodel
      switch (reportState) {
        case ReportState.notStarted:
          _reportStates[entry.key] = PiscinaReportState.notStarted;
        case ReportState.inProgress:
          _reportStates[entry.key] = PiscinaReportState.inProgress;
          _inProgressCount++;
        case ReportState.completed:
          _reportStates[entry.key] = PiscinaReportState.completed;
          _completedCount++;
      }
    }
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadPools();
  }

  /// Limpia los drafts completados de la cuenta actual.
  /// 
  /// Se llama cuando todas las piscinas tienen reporte completado
  /// y se va a navegar al home.
  Future<void> clearCompletedDrafts() async {
    await _draftService.clearCompletedDrafts(cuentaId);
  }

  /// Limpia TODOS los drafts de la cuenta actual.
  /// 
  /// Se llama cuando el usuario descarta los reportes en progreso
  /// o decide salir sin terminar.
  Future<void> clearAllDrafts() async {
    await _draftService.clearCuentaDrafts(cuentaId);
  }
}
