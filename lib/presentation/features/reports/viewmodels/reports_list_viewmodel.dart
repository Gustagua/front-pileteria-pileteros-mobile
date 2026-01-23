import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/report_repository.dart';

/// Estado de la lista de reportes.
enum ReportsState {
  initial,
  loading,
  loaded,
  loadingMore,
  error,
}

/// ViewModel para lista de reportes con filtros y paginación.
///
/// NOTA IMPORTANTE: El filtrado se realiza en el servidor, no en datos locales.
/// Cuando se aplica un filtro, se hace una nueva request desde cero.
/// La paginación carga más datos incrementalmente al hacer scroll.
class ReportsListViewModel extends ChangeNotifier {
  ReportsListViewModel({required ReportRepository reportRepository})
      : _reportRepository = reportRepository {
    loadReports();
  }

  final ReportRepository _reportRepository;

  ReportsState _state = ReportsState.initial;
  List<Reporte> _reportes = [];
  String? _errorMessage;
  FilterState _filterState = const FilterState();
  bool _hasMorePages = true;
  
  static const int _pageSize = 20;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  /// Estado actual.
  ReportsState get state => _state;

  /// Lista de reportes.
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
  
  /// Si hay más páginas disponibles.
  bool get hasMorePages => _hasMorePages;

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
    // Construir parámetros de query a partir del FilterState
    final queryParams = FilterQueryBuilder.build(_filterState);
    final filters = queryParams['filters'] as Map<String, dynamic>;
    final (orderField, ascending) = queryParams['order'] as (String, bool);
    final (from, to) = queryParams['range'] as (int, int);
    
    // Extraer filtros específicos para la API
    EstadoReporte? estadoFilter;
    DateTime? desde;
    DateTime? hasta;
    
    // Convertir filtros genéricos a parámetros específicos del repositorio
    for (final filter in _filterState.activeFilters) {
      switch (filter.option.type) {
        case FilterType.estado:
          estadoFilter = _mapEstadoValue(filter.option.value);
          break;
        case FilterType.fecha:
          final dateFilter = filters['fecha_creado'];
          if (dateFilter != null) {
            if (dateFilter['gte'] != null) {
              desde = DateTime.parse(dateFilter['gte'] as String);
            }
            if (dateFilter['lt'] != null) {
              hasta = DateTime.parse(dateFilter['lt'] as String);
            }
          }
          break;
        default:
          // Otros filtros se manejan en el servidor
          break;
      }
    }

    final result = await _reportRepository.getReportes(
      desde: desde,
      hasta: hasta,
      estado: estadoFilter,
      offset: from,
      limit: to - from + 1,
      orderBy: orderField,
      ascending: ascending,
    );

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
      _state = isInitial ? ReportsState.error : ReportsState.loaded;
    }

    notifyListeners();
  }

  EstadoReporte? _mapEstadoValue(dynamic value) {
    if (value is int) {
      return switch (value) {
        0 => EstadoReporte.borrador,
        1 => EstadoReporte.enviado,
        2 => EstadoReporte.observado,
        3 => EstadoReporte.aprobado,
        _ => null,
      };
    }
    return null;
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

