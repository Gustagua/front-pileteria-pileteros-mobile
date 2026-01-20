import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/report_repository.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/queue_repository.dart';

/// Estado del formulario de reporte.
enum ReportFormState {
  initial,
  loading,
  ready,
  saving,
  submitting,
  submitted,
  error,
}

/// ViewModel para el formulario de reporte.
class ReportFormViewModel extends ChangeNotifier {
  ReportFormViewModel({
    required ReportRepository reportRepository,
    required CatalogRepository catalogRepository,
    required QueueRepository queueRepository,
    required this.piscinaId,
    this.reporteId,
  })  : _reportRepository = reportRepository,
        _catalogRepository = catalogRepository,
        _queueRepository = queueRepository {
    _init();
  }

  final ReportRepository _reportRepository;
  final CatalogRepository _catalogRepository;
  final QueueRepository _queueRepository;
  
  final String piscinaId;
  final String? reporteId;

  ReportFormState _state = ReportFormState.initial;
  String? _errorMessage;

  Piscina? _piscina;
  Reporte? _reporte;
  List<PropiedadPiscina> _propiedades = [];
  List<TareaPiscina> _tareas = [];
  List<Item> _productos = [];

  // Estado del formulario
  final Map<String, double?> _propiedadValues = {};
  final Map<String, String?> _propiedadObservaciones = {};
  final Map<String, bool> _tareaCompletada = {};
  final Map<String, String?> _tareaObservaciones = {};
  String? _observacionGeneral;

  /// Estado actual.
  ReportFormState get state => _state;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Piscina actual.
  Piscina? get piscina => _piscina;

  /// Reporte actual (si es edición).
  Reporte? get reporte => _reporte;

  /// Propiedades a medir.
  List<PropiedadPiscina> get propiedades => _propiedades;

  /// Tareas a realizar.
  List<TareaPiscina> get tareas => _tareas;

  /// Productos disponibles.
  List<Item> get productos => _productos;

  /// Si está cargando datos iniciales.
  bool get isLoading => _state == ReportFormState.loading;

  /// Si está guardando.
  bool get isSaving => _state == ReportFormState.saving;

  /// Si está enviando.
  bool get isSubmitting => _state == ReportFormState.submitting;

  /// Si el formulario está listo.
  bool get isReady => _state == ReportFormState.ready;

  /// Si es un nuevo reporte (no edición).
  bool get isNew => reporteId == null;

  /// Observación general.
  String? get observacionGeneral => _observacionGeneral;

  /// Obtiene el valor de una propiedad.
  double? getPropiedadValue(String propiedadPiscinaId) {
    return _propiedadValues[propiedadPiscinaId];
  }

  /// Obtiene la observación de una propiedad.
  String? getPropiedadObservacion(String propiedadPiscinaId) {
    return _propiedadObservaciones[propiedadPiscinaId];
  }

  /// Verifica si una tarea está completada.
  bool isTareaCompletada(String tareaPiscinaId) {
    return _tareaCompletada[tareaPiscinaId] ?? false;
  }

  /// Obtiene la observación de una tarea.
  String? getTareaObservacion(String tareaPiscinaId) {
    return _tareaObservaciones[tareaPiscinaId];
  }

  /// Verifica si el formulario tiene cambios.
  bool get hasChanges {
    return _propiedadValues.isNotEmpty ||
        _tareaCompletada.values.any((v) => v) ||
        _observacionGeneral != null;
  }

  /// Verifica si el formulario es válido para enviar.
  bool get canSubmit {
    // Debe tener al menos una medición o tarea completada
    return _propiedadValues.values.any((v) => v != null) ||
        _tareaCompletada.values.any((v) => v);
  }

  Future<void> _init() async {
    _state = ReportFormState.loading;
    notifyListeners();

    try {
      // Cargar piscina
      final piscinaResult = await _catalogRepository.getPiscinaById(piscinaId);
      if (piscinaResult.isFailure) {
        _errorMessage = 'Error cargando piscina';
        _state = ReportFormState.error;
        notifyListeners();
        return;
      }
      _piscina = piscinaResult.value;

      // Cargar propiedades
      final propResult = await _catalogRepository.getPropiedadesByPiscina(piscinaId);
      if (propResult.isSuccess) {
        _propiedades = propResult.value;
      }

      // Cargar tareas
      final tareasResult = await _catalogRepository.getTareasByPiscina(piscinaId);
      if (tareasResult.isSuccess) {
        _tareas = tareasResult.value;
      }

      // Cargar productos
      final prodResult = await _catalogRepository.getItems();
      if (prodResult.isSuccess) {
        _productos = prodResult.value;
      }

      // Si es edición, cargar reporte existente
      if (reporteId != null) {
        final reporteResult = await _reportRepository.getReporteById(reporteId!);
        if (reporteResult.isSuccess) {
          _reporte = reporteResult.value;
          _loadFromReporte(_reporte!);
        }
      }

      _state = ReportFormState.ready;
    } catch (e) {
      _errorMessage = 'Error inicializando formulario: $e';
      _state = ReportFormState.error;
    }

    notifyListeners();
  }

  void _loadFromReporte(Reporte reporte) {
    // El modelo Reporte no tiene items/tareas embebidos directamente.
    // Las mediciones están en campos directos: reactivoPh, reactivoCloro, etc.
    // Por ahora dejamos el estado vacío y las mediciones se cargarían por separado
    // si se implementa el endpoint correspondiente.
    _observacionGeneral = reporte.observaciones;
  }

  /// Actualiza el valor de una propiedad.
  void setPropiedadValue(String propiedadPiscinaId, double? value) {
    _propiedadValues[propiedadPiscinaId] = value;
    notifyListeners();
  }

  /// Actualiza la observación de una propiedad.
  void setPropiedadObservacion(String propiedadPiscinaId, String? observacion) {
    _propiedadObservaciones[propiedadPiscinaId] = observacion;
    notifyListeners();
  }

  /// Marca/desmarca una tarea como completada.
  void toggleTarea(String tareaPiscinaId) {
    _tareaCompletada[tareaPiscinaId] = !(_tareaCompletada[tareaPiscinaId] ?? false);
    notifyListeners();
  }

  /// Actualiza la observación de una tarea.
  void setTareaObservacion(String tareaPiscinaId, String? observacion) {
    _tareaObservaciones[tareaPiscinaId] = observacion;
    notifyListeners();
  }

  /// Actualiza la observación general.
  void setObservacionGeneral(String? observacion) {
    _observacionGeneral = observacion;
    notifyListeners();
  }

  /// Guarda el reporte como borrador.
  Future<bool> saveDraft() async {
    if (!hasChanges) return true;

    _state = ReportFormState.saving;
    _errorMessage = null;
    notifyListeners();

    try {
      String currentReporteId;
      
      if (isNew) {
        // Crear nuevo reporte
        final result = await _reportRepository.createReporte(
          ReporteCreate(
            piscinaId: piscinaId,
            notas: _observacionGeneral,
          ),
        );

        if (result.isFailure) {
          _errorMessage = result.error.message;
          _state = ReportFormState.error;
          notifyListeners();
          return false;
        }

        _reporte = result.value;
        currentReporteId = result.value.id.toString();
      } else {
        // Actualizar reporte existente
        await _reportRepository.updateReporte(
          ReporteUpdate(
            id: reporteId!,
            notas: _observacionGeneral,
          ),
        );
        currentReporteId = reporteId!;
      }
      
      // Guardar items
      await _saveItems(currentReporteId);

      _state = ReportFormState.ready;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = 'Error guardando: $e';
      _state = ReportFormState.error;
      notifyListeners();
      return false;
    }
  }

  Future<void> _saveItems(String reporteId) async {
    // Guardar propiedades usando saveReporteItem
    for (final entry in _propiedadValues.entries) {
      if (entry.value != null) {
        await _reportRepository.saveReporteItem(
          reporteId,
          ReporteItemData(
            propiedadId: entry.key,
            valor: entry.value!,
          ),
        );
      }
    }

    // Guardar tareas usando saveReporteTarea
    for (final entry in _tareaCompletada.entries) {
      await _reportRepository.saveReporteTarea(
        reporteId,
        ReporteTareaData(
          tareaId: entry.key,
          completada: entry.value,
          notas: _tareaObservaciones[entry.key],
        ),
      );
    }
  }

  /// Envía el reporte para upload.
  Future<bool> submit() async {
    if (!canSubmit) {
      _errorMessage = 'El reporte debe tener al menos una medición o tarea';
      _state = ReportFormState.error;
      notifyListeners();
      return false;
    }

    // Primero guardar
    final saved = await saveDraft();
    if (!saved) return false;

    _state = ReportFormState.submitting;
    notifyListeners();

    try {
      final targetId = reporteId ?? _reporte?.id.toString();
      if (targetId == null) {
        _errorMessage = 'Error: no se pudo determinar el ID del reporte';
        _state = ReportFormState.error;
        notifyListeners();
        return false;
      }

      // Usar submitReporte que marca como enviado y encola
      final result = await _reportRepository.submitReporte(targetId);
      
      if (result.isFailure) {
        _errorMessage = result.error.message;
        _state = ReportFormState.error;
        notifyListeners();
        return false;
      }

      _state = ReportFormState.submitted;
      notifyListeners();
      return true;
    } catch (e) {
      _errorMessage = 'Error enviando: $e';
      _state = ReportFormState.error;
      notifyListeners();
      return false;
    }
  }

  /// Limpia el error.
  void clearError() {
    _errorMessage = null;
    if (_state == ReportFormState.error) {
      _state = ReportFormState.ready;
    }
    notifyListeners();
  }
}
