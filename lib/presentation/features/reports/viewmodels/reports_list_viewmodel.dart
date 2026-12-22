import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/core/result.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/report_repository.dart';
import '../../sync/queued_reports.dart';
import '../../sync/sync_overview.dart';
import '../../sync/viewmodels/sync_status_controller.dart';

/// Estado de la lista de reportes.
enum ReportsState {
  initial,
  loading,
  loaded,
  loadingMore,
  error,
  /// Sin conexión a internet.
  noConnection,
}

/// Un reporte que todavía no terminó de llegar al servidor, con su estado real.
class QueuedReportEntry {
  const QueuedReportEntry({required this.reporte, required this.group});

  /// El reporte armado desde lo que se manda (sin número: no tiene el del
  /// servidor).
  final Reporte reporte;

  /// Su lugar en la cola: de ahí sale «En el teléfono», «Enviando»…
  final SyncGroup group;
}

/// ViewModel para lista de reportes con filtros y paginación.
///
/// NOTA IMPORTANTE: El filtrado se realiza en el servidor, no en datos locales.
/// Cuando se aplica un filtro, se hace una nueva request desde cero.
/// La paginación carga más datos incrementalmente al hacer scroll.
class ReportsListViewModel extends ChangeNotifier {
  ReportsListViewModel({
    required ReportRepository reportRepository,
    required CatalogRepository catalogRepository,
    SyncStatusController? syncStatus,
  })  : _reportRepository = reportRepository,
        _catalogRepository = catalogRepository,
        _syncStatus = syncStatus {
    _syncStatus?.addListener(_onQueueChanged);
    _queuedKeys = queuedReportGroups(_syncStatus?.overview).keys.toSet();
    _loadCatalogs().then((_) => loadReports());
  }

  final ReportRepository _reportRepository;
  final CatalogRepository _catalogRepository;

  /// El estado de la cola de envío (SYNC-32). Sin él, la lista muestra solo lo
  /// que trae el servidor.
  final SyncStatusController? _syncStatus;

  /// Los reportes que estaban en la cola la última vez que se miró.
  Set<String> _queuedKeys = {};
  bool _disposed = false;

  ReportsState _state = ReportsState.initial;
  List<Reporte> _reportes = [];
  String? _errorMessage;
  FilterState _filterState = const FilterState();
  bool _hasMorePages = true;
  
  // Cache de catálogos para nombres y filtros
  Map<String, Cuenta> _cuentasMap = {};
  Map<int, Piscina> _piscinasMap = {};
  
  static const int _pageSize = 20;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  /// Estado actual.
  ReportsState get state => _state;

  /// Lista de reportes (filtrados server-side).
  List<Reporte> get reportes => _reportes;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Estado de filtros.
  FilterState get filterState => _filterState;

  /// Si está cargando inicial.
  bool get isLoading => _state == ReportsState.loading;
  
  /// Si está cargando más páginas.
  bool get isLoadingMore => _state == ReportsState.loadingMore;

  /// Si hay filtros activos.
  bool get hasActiveFilters => _filterState.hasActiveFilters;
  
  /// Filtros activos.
  List<ActiveFilter> get activeFilters => _filterState.activeFilters;
  
  /// Opción de ordenamiento actual.
  SortOption get sortOption => _filterState.sortOption;
  
  /// Cuentas (hoteles) disponibles para filtros.
  List<Cuenta> get cuentas => _cuentasMap.values.toList();
  
  /// Piscinas disponibles para lookup.
  Map<int, Piscina> get piscinasMap => _piscinasMap;
  
  /// Cuentas map para lookup.
  Map<String, Cuenta> get cuentasMap => _cuentasMap;
  
  /// Si hay más páginas disponibles.
  bool get hasMorePages => _hasMorePages;

  /// Los reportes de la cola, por `client_local_id`, con su estado real.
  Map<String, SyncGroup> get queuedGroups =>
      queuedReportGroups(_syncStatus?.overview);

  /// Los reportes que solo están en el teléfono (el servidor todavía no los
  /// tiene), del más nuevo al más viejo. Se muestran arriba de los del
  /// servidor y solo sin filtros: un filtro se resuelve en el servidor y no
  /// sabe de lo que todavía no llegó.
  List<QueuedReportEntry> get queuedOnly {
    if (hasActiveFilters) return const [];
    final onServer = {
      for (final r in _reportes)
        if (r.clientLocalId != null) r.clientLocalId!,
    };
    final entries = <QueuedReportEntry>[];
    for (final group in queuedGroups.values) {
      if (onServer.contains(group.key)) continue;
      final job = reportJobOf(group);
      if (job == null) continue;
      entries.add(
        QueuedReportEntry(reporte: reporteFromQueuedJob(job), group: group),
      );
    }
    return entries.reversed.toList();
  }

  /// El estado real de un reporte del servidor que todavía tiene algo por
  /// enviar (fotos, por ejemplo), o `null` si ya llegó completo.
  SyncGroup? queuedGroupOf(Reporte reporte) {
    final key = reporte.clientLocalId;
    return key == null ? null : queuedGroups[key];
  }

  /// Reportes agrupados por fecha.
  Map<DateTime, List<Reporte>> get reportesByDate {
    final grouped = <DateTime, List<Reporte>>{};
    
    for (final reporte in _reportes) {
      final date = DateTime(
        reporte.realizadoEn.year,
        reporte.realizadoEn.month,
        reporte.realizadoEn.day,
      );
      grouped.putIfAbsent(date, () => []).add(reporte);
    }
    
    // Ordenar por fecha según opción actual
    final sortedKeys = grouped.keys.toList();
    if (_filterState.sortOption.isByDate) {
      if (_filterState.sortOption.isAscending) {
        sortedKeys.sort((a, b) => a.compareTo(b));
      } else {
        sortedKeys.sort((a, b) => b.compareTo(a));
      }
    }
    
    return {
      for (final key in sortedKeys) key: grouped[key]!,
    };
  }

  // ══════════════════════════════════════════════════════════════════════════
  // COLA DE ENVÍO
  // ══════════════════════════════════════════════════════════════════════════

  /// La cola cambió: la lista se vuelve a pintar. Si un reporte terminó de
  /// llegar (ya no está en la cola), se vuelve a leer la primera página para
  /// que aparezca con su número, sin tocar lo que el piletero ya recorrió.
  void _onQueueChanged() {
    if (_disposed) return;
    final now = queuedReportGroups(_syncStatus?.overview).keys.toSet();
    final arrived = _queuedKeys.difference(now).isNotEmpty;
    _queuedKeys = now;
    notifyListeners();
    if (arrived &&
        _state == ReportsState.loaded &&
        !hasActiveFilters &&
        _reportes.length <= _pageSize) {
      unawaited(_refreshFirstPage());
    }
  }

  /// Vuelve a leer la primera página sin vaciar la lista ni mostrar la rueda.
  Future<void> _refreshFirstPage() async {
    final params = ReporteFilterTranslator.translate(
      filterState: _filterState.resetPagination(),
      piscinasMap: _piscinasMap,
    );
    final result = await _reportRepository.getReportesFiltered(params);
    if (_disposed || !result.isSuccess || hasActiveFilters) return;
    _reportes = result.value;
    _hasMorePages = result.value.length >= _pageSize;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _syncStatus?.removeListener(_onQueueChanged);
    super.dispose();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CARGA DE CATÁLOGOS
  // ══════════════════════════════════════════════════════════════════════════
  
  /// Carga catálogos para nombres y filtros.
  Future<void> _loadCatalogs() async {
    // Cargar cuentas (hoteles)
    final cuentasResult = await _catalogRepository.getCuentas();
    if (cuentasResult.isSuccess) {
      _cuentasMap = {for (final c in cuentasResult.value) c.id: c};
    }
    
    // Cargar piscinas
    final piscinasResult = await _catalogRepository.getPiscinas();
    if (piscinasResult.isSuccess) {
      _piscinasMap = {for (final p in piscinasResult.value) p.id: p};
    }
  }
  
  /// Obtiene nombre de hotel para una piscina.
  String getHotelNombre(String cuentaId) {
    return _cuentasMap[cuentaId]?.nombre ?? 'Hotel $cuentaId';
  }
  
  /// Obtiene nombre de piscina.
  String getPiscinaNombre(int piscinaId) {
    return _piscinasMap[piscinaId]?.nombre ?? 'Pileta $piscinaId';
  }
  
  /// Obtiene cuenta ID de una piscina.
  String? getCuentaIdForPiscina(int piscinaId) {
    return _piscinasMap[piscinaId]?.cuentaId;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CARGA DE DATOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Carga los reportes (reset de paginación).
  Future<void> loadReports() async {
    _state = ReportsState.loading;
    _errorMessage = null;
    _reportes = [];
    _hasMorePages = true;
    _filterState = _filterState.resetPagination();
    notifyListeners();

    await _fetchReports(isInitial: true);
  }

  /// Carga más reportes (siguiente página).
  Future<void> loadMore() async {
    if (_state == ReportsState.loadingMore || !_hasMorePages) return;
    
    _state = ReportsState.loadingMore;
    notifyListeners();
    
    _filterState = _filterState.nextPage();
    await _fetchReports(isInitial: false);
  }

  Future<void> _fetchReports({required bool isInitial}) async {
    // Traducir FilterState a ReporteQueryParams (desacoplado)
    // El translator resuelve hotel → piscina_ids usando el mapa de piscinas
    final queryParams = ReporteFilterTranslator.translate(
      filterState: _filterState,
      piscinasMap: _piscinasMap,
    );

    final result = await _reportRepository.getReportesFiltered(queryParams);

    if (result.isSuccess) {
      final newReportes = result.value;
      
      if (isInitial) {
        _reportes = newReportes;
      } else {
        _reportes = [..._reportes, ...newReportes];
      }
      
      // Si recibimos menos de lo esperado, no hay más páginas
      _hasMorePages = newReportes.length >= _pageSize;
      _state = ReportsState.loaded;
    } else {
      _errorMessage = result.error.message;
      // Distinguir error de conexión de otros errores
      if (result.error is NetworkFailure) {
        _state = isInitial ? ReportsState.noConnection : ReportsState.loaded;
      } else {
        _state = isInitial ? ReportsState.error : ReportsState.loaded;
      }
    }

    notifyListeners();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // FILTROS
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega un filtro (hace nueva request desde cero).
  void addFilter(FilterOption option) {
    _filterState = _filterState.addFilter(option);
    loadReports();
  }

  /// Remueve un filtro (hace nueva request desde cero).
  void removeFilter(ActiveFilter filter) {
    _filterState = _filterState.removeFilter(filter);
    loadReports();
  }

  /// Limpia todos los filtros (hace nueva request desde cero).
  void clearFilters() {
    _filterState = _filterState.clearFilters();
    loadReports();
  }

  /// Limpia filtros de un tipo específico (hace nueva request desde cero).
  void clearFiltersOfType(FilterType type) {
    final filtersToRemove = _filterState.getFiltersOfType(type);
    if (filtersToRemove.isEmpty) return;
    
    var newState = _filterState;
    for (final filter in filtersToRemove) {
      newState = newState.removeFilter(filter);
    }
    _filterState = newState;
    loadReports();
  }

  /// Filtra por estado (legacy, para compatibilidad).
  void filterByEstado(EstadoReporte? estado) {
    if (estado == null) {
      // Remover filtro de estado si existe
      final estadoFilter = _filterState.activeFilters
          .where((f) => f.option.type == FilterType.estado)
          .firstOrNull;
      if (estadoFilter != null) {
        removeFilter(estadoFilter);
      }
    } else {
      // Agregar filtro de estado
      final option = FilterOption(
        id: 'estado_${estado.name}',
        label: estado.name,
        type: FilterType.estado,
        value: estado.index,
      );
      addFilter(option);
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ORDENAMIENTO
  // ══════════════════════════════════════════════════════════════════════════

  /// Cambia el ordenamiento (hace nueva request desde cero).
  void changeSort(SortOption newSort) {
    _filterState = _filterState.changeSort(newSort);
    loadReports();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // REFRESH
  // ══════════════════════════════════════════════════════════════════════════

  /// Refresca los datos (mantiene filtros, reset paginación).
  Future<void> refresh() async {
    await loadReports();
  }
}

