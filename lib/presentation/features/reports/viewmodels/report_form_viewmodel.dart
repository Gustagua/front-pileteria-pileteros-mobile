import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;

import '../../../../data/services/report_draft_service.dart';
import '../../../../domain/core/missing_photos_failure.dart';
import '../../../../domain/entities/photo_item.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/report_repository.dart';
import '../../../../domain/services/photo_capture_service.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../../../infra/logging/console_logger.dart';
import 'report_form_catalog_loader.dart';
import 'report_form_values.dart';
import 'task_schedule_presenter.dart';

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
    required ReportDraftService draftService,
    required this.piscinaId,
    required this.cuentaId,
    this.reporteId,
  })  : _reportRepository = reportRepository,
        _catalogRepository = catalogRepository,
        _draftService = draftService {
    _init();
  }

  final ReportRepository _reportRepository;
  final CatalogRepository _catalogRepository;
  final ReportDraftService _draftService;
  final PhotoCaptureService _photoCaptureService = PhotoCaptureService();
  final ConsoleLogger _logger = ConsoleLogger(tag: 'ReportFormVM');
  final TaskSchedulePresenter _schedulePresenter =
      const TaskSchedulePresenter();
  late final ReportFormCatalogLoader _catalogLoader = ReportFormCatalogLoader(
    catalogRepository: _catalogRepository,
    schedulePresenter: _schedulePresenter,
  );

  final String piscinaId;
  final String cuentaId;
  final String? reporteId;

  ReportFormState _state = ReportFormState.initial;
  String? _errorMessage;
  String? _loadingPhase;

  Piscina? _piscina;
  Reporte? _reporte;
  List<MedicionTipo> _medicionTipos =
      []; // Mediciones habilitadas para esta piscina
  Set<int> _medicionesObligatorias = {};
  List<TareaPiscina> _tareas = [];
  Map<int, Tarea> _tareasLookup = {};
  List<Item> _productos = [];
  List<Marca> _marcas = [];
  Map<int, UnidadMedida> _unidadesLookup = {};

  // Tareas agrupadas por clasificación de scheduling
  Map<TaskClassification, List<TareaPiscina>> _tareasAgrupadas = {};

  // Lo que cargó el piletero (mediciones, tareas, productos, fotos, estado)
  final ReportFormValues _values = ReportFormValues();

  // Auto-save
  Timer? _autoSaveTimer;
  bool _hasUnsavedChanges = false;
  static const _autoSaveDelay = Duration(milliseconds: 800);

  /// Estado actual.
  ReportFormState get state => _state;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Fase actual de carga (para mostrar en la UI durante loading).
  String? get loadingPhase => _loadingPhase;

  /// Piscina actual.
  Piscina? get piscina => _piscina;

  /// Reporte actual (si es edición).
  Reporte? get reporte => _reporte;

  /// Tipos de medición habilitados para esta piscina.
  List<MedicionTipo> get medicionTipos => _medicionTipos;

  /// Tareas a realizar (todas).
  List<TareaPiscina> get tareas => _tareas;

  /// Tareas atrasadas (deberían haberse hecho antes).
  List<TareaPiscina> get tareasAtrasadas =>
      _tareasAgrupadas[TaskClassification.overdue] ?? [];

  /// Tareas programadas para hoy (aún no realizadas).
  List<TareaPiscina> get tareasHoy =>
      _tareasAgrupadas[TaskClassification.today] ?? [];

  /// Tareas completadas hoy (mostrar en opcionales con checkmark).
  List<TareaPiscina> get tareasCompletadasHoy =>
      _tareasAgrupadas[TaskClassification.completedToday] ?? [];

  /// Tareas opcionales o próximas (incluyendo las completadas hoy al inicio).
  List<TareaPiscina> get tareasOpcionales {
    final completedToday =
        _tareasAgrupadas[TaskClassification.completedToday] ?? [];
    final upcoming = _tareasAgrupadas[TaskClassification.upcoming] ?? [];
    final optional = _tareasAgrupadas[TaskClassification.optional] ?? [];
    return [...completedToday, ...upcoming, ...optional];
  }

  /// True si hay tareas atrasadas.
  bool get tieneTareasAtrasadas => tareasAtrasadas.isNotEmpty;

  /// Servicio de scheduling para obtener info de fechas.
  TaskSchedulePresenter get schedulePresenter => _schedulePresenter;

  /// Productos disponibles.
  List<Item> get productos => _productos;

  /// Marcas disponibles.
  List<Marca> get marcas => _marcas;

  /// Obtiene la unidad de medida por su ID.
  UnidadMedida? getUnidadById(int unidadId) {
    return _unidadesLookup[unidadId];
  }

  /// Productos usados en el reporte.
  List<ProductoUsado> get productosUsados =>
      List.unmodifiable(_values.productosUsados);

  /// Fotos adjuntas.
  List<PhotoItem> get fotos => List.unmodifiable(_values.fotos);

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
  String? get observacionGeneral => _values.observacionGeneral;

  /// Estado de la piscina (0-4).
  int? get estadoPiscina => _values.estadoPiscina;

  /// Lista de estados de piscina (usa enum de core).
  static List<String> get estadosPiscina => EstadoReporte.allLabels;

  /// Establece el estado de la piscina.
  void setEstadoPiscina(int? value) {
    _values.estadoPiscina = value;
    _markChanged();
    notifyListeners();
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PRODUCTOS USADOS
  // ══════════════════════════════════════════════════════════════════════════

  /// Agrega un producto usado al reporte.
  void agregarProducto(Item producto, Marca marca, double cantidad) {
    _values.addProducto(producto, marca, cantidad);
    _markChanged();
    notifyListeners();
  }

  /// Elimina un producto usado del reporte.
  void eliminarProducto(int index) {
    if (_values.removeProductoAt(index)) {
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
  // MEDICIONES Y TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el valor de una medición por su tipo ID.
  double? getMedicionValue(int medicionTipoId) {
    return _values.medicionValues[medicionTipoId.toString()];
  }

  /// Obtiene la observación de una medición.
  String? getMedicionObservacion(int medicionTipoId) {
    return _values.medicionObservaciones[medicionTipoId.toString()];
  }

  /// Verifica si una tarea está completada.
  bool isTareaCompletada(int tareaId) {
    return _values.tareaCompletada[tareaId.toString()] ?? false;
  }

  /// Obtiene la tarea del catálogo por su ID.
  Tarea? getTareaById(int tareaId) {
    return _tareasLookup[tareaId];
  }

  /// Obtiene la observación de una tarea.
  String? getTareaObservacion(String tareaPiscinaId) {
    return _values.tareaObservaciones[tareaPiscinaId];
  }

  /// Verifica si el formulario tiene cambios sin guardar.
  bool get hasChanges => _hasUnsavedChanges;

  /// Verifica si el formulario tiene datos ingresados.
  /// Similar a _confirmarCancelar del legacy.
  bool get hasData => _values.hasData;

  /// Verifica si el formulario es válido para enviar.
  /// Requisitos:
  /// - Estado de piscina seleccionado (obligatorio)
  /// - Al menos una medición, tarea completada o foto
  bool get canSubmit {
    // Estado de piscina es obligatorio
    if (_values.estadoPiscina == null) return false;

    // Si hay mediciones obligatorias configuradas, deben estar completas.
    final faltantes = _getMissingRequiredMedicionTipos();
    if (faltantes.isNotEmpty) return false;

    // Debe tener al menos una medición, tarea completada o foto
    return _values.hasAnyMedicion ||
        _values.hasAnyTareaCompletada ||
        _values.fotos.isNotEmpty;
  }

  List<MedicionTipo> _getMissingRequiredMedicionTipos() {
    if (_medicionesObligatorias.isEmpty) return const [];

    return _medicionTipos
        .where((tipo) => _medicionesObligatorias.contains(tipo.id))
        .where((tipo) => _values.medicionValues[tipo.id.toString()] == null)
        .toList();
  }

  /// Elimina el borrador actual.
  Future<void> deleteDraft() async {
    if (_currentDraftKey != null) {
      await _draftService.deleteDraft(_currentDraftKey!);
      _currentDraftKey = null;
    }
  }

  /// Actualiza la fase de carga visible al usuario y notifica a la UI.
  void _setPhase(String phase) {
    _loadingPhase = phase;
    notifyListeners();
  }

  Future<void> _init() async {
    _state = ReportFormState.loading;
    _setPhase('Descargando catálogos...');

    try {
      // ── Gate: esperar a que los catálogos estén sincronizados ──
      // Los catálogos se descargan en background desde el login para
      // aprovechar el tiempo mientras el usuario ingresa credenciales.
      // Si ya terminaron, retorna inmediato. Si están en progreso, espera.
      await appInit.ensureCatalogsForReportForm();

      // ── Cargar datos específicos del formulario desde Hive ──
      final catalogs = await _catalogLoader.load(
        piscinaId: piscinaId,
        cuentaId: cuentaId,
        onPhase: _setPhase,
      );
      _piscina = catalogs.piscina;
      _medicionTipos = catalogs.medicionTipos;
      _medicionesObligatorias = catalogs.medicionesObligatorias;
      _tareas = catalogs.tareas;
      _tareasAgrupadas = catalogs.tareasAgrupadas;
      _tareasLookup = catalogs.tareasLookup;
      _productos = catalogs.productos;
      _marcas = catalogs.marcas;
      _unidadesLookup = catalogs.unidadesLookup;

      // Si es edición explícita, cargar reporte existente
      if (reporteId != null) {
        final reporteResult =
            await _reportRepository.getReporteById(reporteId!);
        if (reporteResult.isSuccess) {
          _reporte = reporteResult.value;
          _loadFromReporte(_reporte!);
          await _loadTareasFromDraft(reporteId!);
        }
      } else {
        // Usar DraftService para obtener o crear el draft de hoy
        // Key pattern: piscinaId_YYYYMMDD - siempre el mismo draft por día
        // IMPORTANTE: Pasar cuentaId para que funcione clearCuentaDrafts
        final draft = _draftService.getOrCreateDraft(piscinaId, cuentaId);
        _currentDraftKey = draft.localId;
        _values.restoreFromDraft(draft, productos: _productos, marcas: _marcas);
      }

      _loadingPhase = null;
      _state = ReportFormState.ready;
    } on ReportFormLoadException catch (e) {
      // El formulario no se puede abrir (sin piscina, hotel inactivo, etc.).
      _errorMessage = e.message;
      _state = ReportFormState.error;
    } catch (e) {
      _loadingPhase = null;
      _errorMessage = 'Error inicializando formulario: $e';
      _state = ReportFormState.error;
    }

    notifyListeners();
  }

  /// Key del draft actual para guardados
  String? _currentDraftKey;

  void _loadFromReporte(Reporte reporte) {
    // TODO: Cargar mediciones desde reporte_mediciones cuando se implemente
    // edición de reportes existentes (hoy los reportes nuevos usan medicionTipos
    // dinámicos; mapear los datos legacy requeriría conocer los IDs desde la DB).
    _values.observacionGeneral = reporte.observaciones;
  }

  /// Carga las tareas guardadas en el draft.
  Future<void> _loadTareasFromDraft(String draftId) async {
    final tareasResult = await _reportRepository.getReporteTareas(draftId);
    if (tareasResult.isSuccess) {
      for (final tarea in tareasResult.value) {
        _values.tareaCompletada[tarea.tareaId.toString()] = true;
      }
    }
  }

  /// Actualiza el valor de una medición.
  void setMedicionValue(int medicionTipoId, double? value) {
    _logger.debug('setMedicionValue', ctx: {
      'medicionTipoId': medicionTipoId,
      'value': value,
    });
    _values.medicionValues[medicionTipoId.toString()] = value;
    _markChanged();
  }

  /// Actualiza la observación de una medición.
  void setMedicionObservacion(int medicionTipoId, String? observacion) {
    _values.medicionObservaciones[medicionTipoId.toString()] = observacion;
    _markChanged();
  }

  /// Marca/desmarca una tarea como completada.
  void toggleTarea(String tareaPiscinaId) {
    _values.tareaCompletada[tareaPiscinaId] =
        !(_values.tareaCompletada[tareaPiscinaId] ?? false);
    _markChanged();
  }

  /// Actualiza la observación de una tarea.
  void setTareaObservacion(String tareaPiscinaId, String? observacion) {
    _values.tareaObservaciones[tareaPiscinaId] = observacion;
    _markChanged();
  }

  /// Actualiza la observación general.
  void setObservacionGeneral(String? observacion) {
    _values.observacionGeneral = observacion;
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
    final result = await _photoCaptureService.takePhoto(
      reportId: reporteId ?? 'draft_$piscinaId',
    );
    _handlePhotoCaptureResult(result);
  }

  /// Selecciona una foto de la galería.
  Future<void> pickPhoto() async {
    final result = await _photoCaptureService.pickFromGallery(
      reportId: reporteId ?? 'draft_$piscinaId',
    );
    _handlePhotoCaptureResult(result);
  }

  /// Maneja el resultado de captura de foto.
  void _handlePhotoCaptureResult(PhotoCaptureResult result) {
    switch (result) {
      case PhotoCaptureSuccess(:final photo):
        _values.fotos.add(photo);
        _markChanged();
      case PhotoCaptureCancelled():
        // Usuario canceló, no hacer nada
        break;
      case PhotoCaptureError(:final message):
        _errorMessage = message;
        notifyListeners();
    }
  }

  /// Elimina una foto.
  void removePhoto(int index) {
    if (_values.removeFotoAt(index)) _markChanged();
  }

  /// Actualiza una foto (ej. después de editar/rotar).
  void updatePhoto(int index, File newFile) {
    if (_values.replaceFoto(index, newFile)) notifyListeners();
  }

  /// Guarda el reporte como borrador usando el DraftService.
  Future<bool> saveDraft() async {
    if (!_hasUnsavedChanges && _currentDraftKey != null) return true;

    _state = ReportFormState.saving;
    _errorMessage = null;
    notifyListeners();

    try {
      // DEBUG: Log raw values
      _logger.debug('saveDraft: raw values', ctx: {
        'medicionValues': _values.medicionValues.toString(),
        'tareaCompletada': _values.tareaCompletada.toString(),
      });

      // Guardar usando el servicio (listas de items armadas desde los valores)
      // IMPORTANTE: Capturar el draft retornado para obtener el localId real
      // (el DraftService puede generar un key diferente si no encuentra existente)
      final savedDraft = await _draftService.saveDraft(
        piscinaId: piscinaId,
        cuentaId: cuentaId,
        mediciones: _values.toDraftMediciones(),
        tareas: _values.toDraftTareas(),
        productos: _values.toDraftProductos(),
        observacionGeneral: _values.observacionGeneral,
        estadoPiscina: _values.estadoPiscina,
        fotosPaths: _values.fotosPaths,
      );

      // Actualizar _currentDraftKey con el localId real del draft guardado
      _currentDraftKey = savedDraft.localId;
      _logger.debug('saveDraft: saved with key',
          ctx: {'localId': savedDraft.localId});

      _hasUnsavedChanges = false;
      _state = ReportFormState.ready;
      notifyListeners();
      return true;
    } catch (e) {
      return _fail('Error guardando: $e');
    }
  }

  /// Fotos sin archivo que frenaron el último envío (la pantalla pregunta).
  List<String> get missingPhotos => _missingPhotos;
  List<String> _missingPhotos = const [];

  /// «Volver a sacarla»: quita del reporte las fotos sin archivo.
  void removeMissingPhotos() {
    if (_values.removeFotosByPath(_missingPhotos.toSet()) > 0) _markChanged();
    _missingPhotos = const [];
  }

  /// Envía el reporte. Con [withoutPhotos] (rutas de [missingPhotos]) va sin
  /// esas fotos, con constancia. Fotos sin archivo y sin elección: `false`, con
  /// [missingPhotos] y sin error.
  Future<bool> submit({Set<String> withoutPhotos = const {}}) async {
    _missingPhotos = const [];
    if (!canSubmit) {
      final faltantes = _getMissingRequiredMedicionTipos();
      if (faltantes.isNotEmpty) {
        final nombres = faltantes.map((m) => m.nombre).join(', ');
        return _fail('Faltan mediciones obligatorias: $nombres');
      }
      return _fail('El reporte debe tener al menos una medición, tarea o foto');
    }

    if (!await saveDraft()) return false; // primero guardar

    _state = ReportFormState.submitting;
    notifyListeners();

    try {
      // El borrador ya está guardado: su clave es el id del reporte.
      final targetId = _currentDraftKey;
      if (targetId == null) {
        return _fail('Error: no se pudo determinar el ID del reporte');
      }

      final result = await _reportRepository.submitReporte(
        targetId,
        withoutPhotos: withoutPhotos,
      );

      if (result.isFailure) {
        final error = result.error;
        if (error is! MissingPhotosFailure) return _fail(error.message);
        _missingPhotos = error.paths;
        _state = ReportFormState.ready;
        notifyListeners();
        return false;
      }

      // No llamar markCompleted: submitReporte ya marca el borrador.
      _state = ReportFormState.submitted;
      notifyListeners();
      return true;
    } catch (e) {
      return _fail('Error enviando: $e');
    }
  }

  /// Pasa el formulario a estado de error con [message]; devuelve `false`.
  bool _fail(String message) {
    _errorMessage = message;
    _state = ReportFormState.error;
    notifyListeners();
    return false;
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
