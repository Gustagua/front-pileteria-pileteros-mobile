import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../domain/entities/photo_item.dart';
import '../../../../domain/entities/producto_usado.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/report_repository.dart';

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
///
/// Maneja el ciclo de vida completo del formulario:
/// - Carga de datos de piscina/propiedades/tareas
/// - Estado de mediciones y tareas
/// - Fotos con cámara/galería
/// - Auto-guardado con debounce
/// - Envío a cola de upload
class ReportFormViewModel extends ChangeNotifier {
  ReportFormViewModel({
    required ReportRepository reportRepository,
    required CatalogRepository catalogRepository,
    required this.piscinaId,
    this.reporteId,
  })  : _reportRepository = reportRepository,
        _catalogRepository = catalogRepository {
    _init();
  }

  final ReportRepository _reportRepository;
  final CatalogRepository _catalogRepository;
  final ImagePicker _imagePicker = ImagePicker();
  
  final String piscinaId;
  final String? reporteId;

  ReportFormState _state = ReportFormState.initial;
  String? _errorMessage;

  Piscina? _piscina;
  Reporte? _reporte;
  List<PropiedadPiscina> _propiedades = [];
  List<TareaPiscina> _tareas = [];
  Map<int, Tarea> _tareasLookup = {};
  List<Item> _productos = [];
  List<Marca> _marcas = [];

  // Productos usados en el reporte
  final List<ProductoUsado> _productosUsados = [];

  // Estado del formulario
  final Map<String, double?> _propiedadValues = {};
  final Map<String, String?> _propiedadObservaciones = {};
  final Map<String, bool> _tareaCompletada = {};
  final Map<String, String?> _tareaObservaciones = {};
  String? _observacionGeneral;
  int? _estadoPiscina; // 0=Muy malo, 1=Malo, 2=Regular, 3=Bueno, 4=Excelente
  
  // Fotos
  final List<PhotoItem> _fotos = [];
  
  // Auto-save
  Timer? _autoSaveTimer;
  bool _hasUnsavedChanges = false;
  static const _autoSaveDelay = Duration(milliseconds: 800);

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

  /// Marcas disponibles.
  List<Marca> get marcas => _marcas;

  /// Productos usados en el reporte.
  List<ProductoUsado> get productosUsados => List.unmodifiable(_productosUsados);
  
  /// Fotos adjuntas.
  List<PhotoItem> get fotos => List.unmodifiable(_fotos);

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

  /// Estado de la piscina (0-4).
  int? get estadoPiscina => _estadoPiscina;

  /// Lista de estados de piscina.
  static const estadosPiscina = [
    'Muy malo',
    'Malo',
    'Regular',
    'Bueno',
    'Excelente',
  ];

  /// Establece el estado de la piscina.
  void setEstadoPiscina(int? value) {
    _estadoPiscina = value;
    _markChanged();
    notifyListeners();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PRODUCTOS USADOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega un producto usado al reporte.
  void agregarProducto(Item producto, Marca marca, double cantidad) {
    final productoUsado = ProductoUsado(
      producto: producto,
      marca: marca,
      cantidad: cantidad,
    );

    // Si ya existe el mismo producto+marca, actualizar cantidad
    final existingIndex = _productosUsados.indexWhere(
      (p) => p.producto.id == producto.id && p.marca.id == marca.id,
    );

    if (existingIndex >= 0) {
      _productosUsados[existingIndex] = productoUsado.copyWith(
        cantidad: _productosUsados[existingIndex].cantidad + cantidad,
      );
    } else {
      _productosUsados.add(productoUsado);
    }

    _markChanged();
    notifyListeners();
  }

  /// Elimina un producto usado del reporte.
  void eliminarProducto(int index) {
    if (index >= 0 && index < _productosUsados.length) {
      _productosUsados.removeAt(index);
      _markChanged();
      notifyListeners();
    }
  }

  /// Obtiene los productos filtrados por categoría.
  List<Item> getProductosByCategoria(int categoriaId) {
    return _productos.where((p) => p.categoriaId == categoriaId).toList();
  }

  /// Obtiene las categorías únicas de los productos.
  List<int> get categoriasUnicas {
    return _productos.map((p) => p.categoriaId).toSet().toList()..sort();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROPIEDADES Y TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el valor de una propiedad.
  double? getPropiedadValue(String propiedadPiscinaId) {
    return _propiedadValues[propiedadPiscinaId];
  }

  /// Obtiene la observación de una propiedad.
  String? getPropiedadObservacion(String propiedadPiscinaId) {
    return _propiedadObservaciones[propiedadPiscinaId];
  }

  /// Verifica si una tarea está completada.
  bool isTareaCompletada(int tareaId) {
    return _tareaCompletada[tareaId.toString()] ?? false;
  }

  /// Obtiene la tarea del catálogo por su ID.
  Tarea? getTareaById(int tareaId) {
    return _tareasLookup[tareaId];
  }

  /// Obtiene la observación de una tarea.
  String? getTareaObservacion(String tareaPiscinaId) {
    return _tareaObservaciones[tareaPiscinaId];
  }

  /// Verifica si el formulario tiene cambios sin guardar.
  bool get hasChanges => _hasUnsavedChanges;

  /// Verifica si el formulario es válido para enviar.
  bool get canSubmit {
    // Debe tener al menos una medición, tarea completada o foto
    return _propiedadValues.values.any((v) => v != null) ||
        _tareaCompletada.values.any((v) => v) ||
        _fotos.isNotEmpty;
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

      // Cargar catálogo de tareas para lookup de nombres
      final tareasLookupResult = await _catalogRepository.getTareas();
      if (tareasLookupResult.isSuccess) {
        _tareasLookup = {
          for (final t in tareasLookupResult.value) t.id: t,
        };
      }

      // Cargar productos
      final prodResult = await _catalogRepository.getItems();
      if (prodResult.isSuccess) {
        _productos = prodResult.value;
      }

      // Cargar marcas
      final marcasResult = await _catalogRepository.getMarcas();
      if (marcasResult.isSuccess) {
        _marcas = marcasResult.value;
      }

      // Si es edición explícita, cargar reporte existente
      if (reporteId != null) {
        final reporteResult = await _reportRepository.getReporteById(reporteId!);
        if (reporteResult.isSuccess) {
          _reporte = reporteResult.value;
          _loadFromReporte(_reporte!);
        }
      } else {
        // Si es nuevo, buscar si hay un borrador existente para esta piscina
        final draftResult = await _reportRepository.getDraftByPiscina(piscinaId);
        if (draftResult.isSuccess && draftResult.value != null) {
          _reporte = draftResult.value;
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
    _markChanged();
  }

  /// Actualiza la observación de una propiedad.
  void setPropiedadObservacion(String propiedadPiscinaId, String? observacion) {
    _propiedadObservaciones[propiedadPiscinaId] = observacion;
    _markChanged();
  }

  /// Marca/desmarca una tarea como completada.
  void toggleTarea(String tareaPiscinaId) {
    _tareaCompletada[tareaPiscinaId] = !(_tareaCompletada[tareaPiscinaId] ?? false);
    _markChanged();
  }

  /// Actualiza la observación de una tarea.
  void setTareaObservacion(String tareaPiscinaId, String? observacion) {
    _tareaObservaciones[tareaPiscinaId] = observacion;
    _markChanged();
  }

  /// Actualiza la observación general.
  void setObservacionGeneral(String? observacion) {
    _observacionGeneral = observacion;
    _markChanged();
  }
  
  /// Marca el formulario como modificado y programa auto-save.
  void _markChanged() {
    _hasUnsavedChanges = true;
    notifyListeners();
    _scheduleAutoSave();
  }
  
  /// Programa el auto-guardado con debounce.
  void _scheduleAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(_autoSaveDelay, () {
      if (_hasUnsavedChanges && _state == ReportFormState.ready) {
        saveDraft();
      }
    });
  }
  
  // ══════════════════════════════════════════════════════════════════════════
  // FOTOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Toma una foto con la cámara.
  Future<void> takePhoto() async {
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.camera,
        preferredCameraDevice: CameraDevice.rear,
        imageQuality: 85,
      );
      
      if (photo != null) {
        final photoItem = PhotoItem.create(
          file: File(photo.path),
          reportId: reporteId ?? 'draft_$piscinaId',
        );
        _fotos.add(photoItem);
        _markChanged();
      }
    } catch (e) {
      _errorMessage = 'Error al tomar foto: $e';
      notifyListeners();
    }
  }

  /// Selecciona una foto de la galería.
  Future<void> pickPhoto() async {
    try {
      final XFile? photo = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 85,
      );
      
      if (photo != null) {
        final photoItem = PhotoItem.create(
          file: File(photo.path),
          reportId: reporteId ?? 'draft_$piscinaId',
        );
        _fotos.add(photoItem);
        _markChanged();
      }
    } catch (e) {
      _errorMessage = 'Error al seleccionar foto: $e';
      notifyListeners();
    }
  }

  /// Elimina una foto.
  void removePhoto(int index) {
    if (index >= 0 && index < _fotos.length) {
      _fotos.removeAt(index);
      _markChanged();
    }
  }

  /// Actualiza una foto (ej. después de editar/rotar).
  void updatePhoto(int index, File newFile) {
    if (index >= 0 && index < _fotos.length) {
      final current = _fotos[index];
      _fotos[index] = current.copyWith(
        file: newFile,
        version: current.version + 1,
      );
      notifyListeners();
    }
  }

  /// Guarda el reporte como borrador.
  Future<bool> saveDraft() async {
    if (!_hasUnsavedChanges && _reporte != null) return true;

    _state = ReportFormState.saving;
    _errorMessage = null;
    notifyListeners();

    try {
      String currentReporteId;
      
      if (isNew && _reporte == null) {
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
        final targetId = reporteId ?? _reporte!.id.toString();
        await _reportRepository.updateReporte(
          ReporteUpdate(
            id: targetId,
            notas: _observacionGeneral,
          ),
        );
        currentReporteId = targetId;
      }
      
      // Guardar items
      await _saveItems(currentReporteId);
      
      // Guardar fotos
      await _savePhotos(currentReporteId);

      _hasUnsavedChanges = false;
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
  
  Future<void> _savePhotos(String reporteId) async {
    // Guardar paths de fotos al draft local
    // Las fotos reales se subirán al hacer submit
    for (final foto in _fotos) {
      await _reportRepository.addImage(reporteId, foto.path);
    }
  }

  /// Envía el reporte para upload.
  Future<bool> submit() async {
    if (!canSubmit) {
      _errorMessage = 'El reporte debe tener al menos una medición, tarea o foto';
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
  
  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    super.dispose();
  }
}
