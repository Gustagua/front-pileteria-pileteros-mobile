import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/report_repository.dart';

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
    required ReportRepository reportRepository,
    required this.cuentaId,
  })  : _catalogRepository = catalogRepository,
        _reportRepository = reportRepository {
    loadPools();
  }

  final CatalogRepository _catalogRepository;
  final ReportRepository _reportRepository;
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
    notifyListeners();

    final result = await _catalogRepository.getPiscinas();

    if (result.isSuccess) {
      // Filtrar por cuenta
      _piscinas = result.value
          .where((p) => p.cuentaId == cuentaId)
          .toList();
      
      // Cargar estados de reportes
      await _loadReportStates();
      
      _state = PoolsState.loaded;
    } else {
      _errorMessage = result.error.message;
      _state = PoolsState.error;
    }

    notifyListeners();
  }

  /// Carga los estados de reportes para las piscinas.
  Future<void> _loadReportStates() async {
    _reportStates.clear();
    _completedCount = 0;
    _inProgressCount = 0;

    for (final piscina in _piscinas) {
      final piscinaId = piscina.id.toString();
      
      // Buscar borrador existente para esta piscina
      final draftResult = await _reportRepository.getDraftByPiscina(piscinaId);
      
      if (draftResult.isSuccess && draftResult.value != null) {
        final draft = draftResult.value!;
        
        // Verificar si el draft es de hoy
        final now = DateTime.now();
        final draftDate = draft.realizadoEn;
        final isToday = draftDate.year == now.year && 
                        draftDate.month == now.month && 
                        draftDate.day == now.day;
        
        if (isToday) {
          if (draft.estado == EstadoReporte.enviado) {
            _reportStates[piscinaId] = PiscinaReportState.completed;
            _completedCount++;
          } else {
            _reportStates[piscinaId] = PiscinaReportState.inProgress;
            _inProgressCount++;
          }
        } else {
          _reportStates[piscinaId] = PiscinaReportState.notStarted;
        }
      } else {
        _reportStates[piscinaId] = PiscinaReportState.notStarted;
      }
    }
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadPools();
  }
}
