import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/report_repository.dart';

/// Estado de la lista de reportes.
enum ReportsState {
  initial,
  loading,
  loaded,
  error,
}

/// Filtro de reportes.
class ReportsFilter {
  const ReportsFilter({
    this.estado,
    this.desde,
    this.hasta,
  });

  final EstadoReporte? estado;
  final DateTime? desde;
  final DateTime? hasta;

  bool get isEmpty => estado == null && desde == null && hasta == null;

  ReportsFilter copyWith({
    EstadoReporte? estado,
    DateTime? desde,
    DateTime? hasta,
    bool clearEstado = false,
    bool clearDesde = false,
    bool clearHasta = false,
  }) {
    return ReportsFilter(
      estado: clearEstado ? null : (estado ?? this.estado),
      desde: clearDesde ? null : (desde ?? this.desde),
      hasta: clearHasta ? null : (hasta ?? this.hasta),
    );
  }
}

/// ViewModel para lista de reportes.
class ReportsListViewModel extends ChangeNotifier {
  ReportsListViewModel({required ReportRepository reportRepository})
      : _reportRepository = reportRepository {
    loadReports();
  }

  final ReportRepository _reportRepository;

  ReportsState _state = ReportsState.initial;
  List<Reporte> _reportes = [];
  String? _errorMessage;
  ReportsFilter _filter = const ReportsFilter();

  /// Estado actual.
  ReportsState get state => _state;

  /// Lista de reportes.
  List<Reporte> get reportes => _reportes;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Filtro actual.
  ReportsFilter get filter => _filter;

  /// Si está cargando.
  bool get isLoading => _state == ReportsState.loading;

  /// Si hay filtros activos.
  bool get hasActiveFilters => !_filter.isEmpty;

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
    
    // Ordenar por fecha descendente
    final sortedKeys = grouped.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    
    return {
      for (final key in sortedKeys) key: grouped[key]!,
    };
  }

  /// Carga los reportes.
  Future<void> loadReports() async {
    _state = ReportsState.loading;
    _errorMessage = null;
    notifyListeners();

    final result = await _reportRepository.getReportes(
      desde: _filter.desde,
      hasta: _filter.hasta,
      estado: _filter.estado,
    );

    if (result.isSuccess) {
      _reportes = result.value;
      // Ordenar por fecha descendente
      _reportes.sort((a, b) => b.realizadoEn.compareTo(a.realizadoEn));
      _state = ReportsState.loaded;
    } else {
      _errorMessage = result.error.message;
      _state = ReportsState.error;
    }

    notifyListeners();
  }

  /// Aplica un filtro.
  void applyFilter(ReportsFilter newFilter) {
    _filter = newFilter;
    loadReports();
  }

  /// Limpia los filtros.
  void clearFilters() {
    _filter = const ReportsFilter();
    loadReports();
  }

  /// Filtra por estado.
  void filterByEstado(EstadoReporte? estado) {
    _filter = _filter.copyWith(
      estado: estado,
      clearEstado: estado == null,
    );
    loadReports();
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadReports();
  }
}
