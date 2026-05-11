import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../data/services/report_draft_service.dart';
import '../../../../domain/entities/photo_item.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/repositories/report_repository.dart';
import '../../../../domain/services/photo_capture_service.dart';
import '../../../../domain/services/task_scheduling_service.dart';
import '../../../../infra/bootstrap/app_initialization_service.dart';
import '../../../../infra/logging/console_logger.dart';
import '../../../../infra/storage/adapters/report_draft_model.dart';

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
  final TaskSchedulingService _schedulingService = TaskSchedulingService();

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

  // Productos usados en el reporte
  final List<ProductoUsado> _productosUsados = [];

  // Estado del formulario - keyed by medicionTipoId
  final Map<String, double?> _medicionValues = {};
  final Map<String, String?> _medicionObservaciones = {};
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
  TaskSchedulingService get schedulingService => _schedulingService;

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
      List.unmodifiable(_productosUsados);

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

  /// Lista de estados de piscina (usa enum de core).
  static List<String> get estadosPiscina => EstadoReporte.allLabels;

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
  // MEDICIONES Y TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  /// Obtiene el valor de una medición por su tipo ID.
  double? getMedicionValue(int medicionTipoId) {
    return _medicionValues[medicionTipoId.toString()];
  }

  /// Obtiene la observación de una medición.
  String? getMedicionObservacion(int medicionTipoId) {
    return _medicionObservaciones[medicionTipoId.toString()];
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

  /// Verifica si el formulario tiene datos ingresados.
  /// Similar a _confirmarCancelar del legacy.
  bool get hasData {
    return _medicionValues.values.any((v) => v != null) ||
        _tareaCompletada.values.any((v) => v) ||
        (_observacionGeneral?.isNotEmpty ?? false) ||
        _productosUsados.isNotEmpty ||
        _fotos.isNotEmpty ||
        _estadoPiscina != null;
  }

  /// Verifica si el formulario es válido para enviar.
  /// Requisitos:
  /// - Estado de piscina seleccionado (obligatorio)
  /// - Al menos una medición, tarea completada o foto
  bool get canSubmit {
    // Estado de piscina es obligatorio
    if (_estadoPiscina == null) return false;

    // Si hay mediciones obligatorias configuradas, deben estar completas.
    final faltantes = _getMissingRequiredMedicionTipos();
    if (faltantes.isNotEmpty) return false;

    // Debe tener al menos una medición, tarea completada o foto
    return _medicionValues.values.any((v) => v != null) ||
        _tareaCompletada.values.any((v) => v) ||
        _fotos.isNotEmpty;
  }

  List<MedicionTipo> _getMissingRequiredMedicionTipos() {
    if (_medicionesObligatorias.isEmpty) return const [];

    return _medicionTipos
        .where((tipo) => _medicionesObligatorias.contains(tipo.id))
        .where((tipo) => _medicionValues[tipo.id.toString()] == null)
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
      _setPhase('Cargando datos de piscina...');
      final piscinaResult = await _catalogRepository.getPiscinaById(piscinaId);
      if (piscinaResult.isFailure) {
        _errorMessage = 'Error cargando piscina';
        _state = ReportFormState.error;
        notifyListeners();
        return;
      }
      _piscina = piscinaResult.value;

      // Validar que la cuenta/hotel siga activa antes de permitir crear/editar reporte.
      final cuentaResult = await _catalogRepository.getCuentaById(cuentaId);
      if (cuentaResult.isFailure) {
        _errorMessage = 'No se pudo validar el estado del hotel';
        _state = ReportFormState.error;
        notifyListeners();
        return;
      }

      if (!cuentaResult.value.activo) {
        _errorMessage =
            'Este hotel está inactivo. No se pueden crear reportes.';
        _state = ReportFormState.error;
        notifyListeners();
        return;
      }

      // Cargar tipos de medición habilitados para esta piscina
      // (basado en las propiedades de la piscina via propiedad_mediciones)
      final medicionesResult =
          await _catalogRepository.getMedicionesByPiscina(piscinaId);
      if (medicionesResult.isSuccess) {
        _medicionTipos = medicionesResult.value;
      }

      // Cargar qué mediciones son obligatorias para esta piscina.
      final propiedadesPiscinaResult =
          await _catalogRepository.getPropiedadesByPiscina(piscinaId);
      final propiedadMedicionesResult =
          await _catalogRepository.getPropiedadMediciones();

      if (propiedadesPiscinaResult.isSuccess &&
          propiedadMedicionesResult.isSuccess) {
        final propiedadIds =
            propiedadesPiscinaResult.value.map((p) => p.propiedadId).toSet();

        final medicionesHabilitadasIds =
            _medicionTipos.map((m) => m.id).toSet();

        _medicionesObligatorias = propiedadMedicionesResult.value
            .where((pm) => pm.obligatoria)
            .where((pm) => propiedadIds.contains(pm.propiedadId))
            .map((pm) => pm.medicionTipoId)
            .where(medicionesHabilitadasIds.contains)
            .toSet();
      } else {
        _medicionesObligatorias = {};
      }

      // Cargar tareas de la piscina
      _setPhase('Cargando tareas...');
      final tareasResult =
          await _catalogRepository.getTareasByPiscina(piscinaId);
      if (tareasResult.isSuccess) {
        _tareas = tareasResult.value;
        // Agrupar tareas por clasificación de scheduling
        _tareasAgrupadas = _schedulingService.groupByClassification(
          _tareas,
          DateTime.now(),
        );
      }

      // Cargar catálogo de tareas para lookup de nombres
      final tareasLookupResult = await _catalogRepository.getTareas();
      if (tareasLookupResult.isSuccess) {
        _tareasLookup = {
          for (final t in tareasLookupResult.value) t.id: t,
        };
      }

      // Cargar productos
      _setPhase('Cargando productos...');
      final prodResult = await _catalogRepository.getItems();
      if (prodResult.isSuccess) {
        _productos = prodResult.value;
      }

      // Cargar marcas
      final marcasResult = await _catalogRepository.getMarcas();
      if (marcasResult.isSuccess) {
        _marcas = marcasResult.value;
      }

      // Cargar unidades de medida para mostrar junto a cantidades
      final unidadesResult = await _catalogRepository.getUnidades();
      if (unidadesResult.isSuccess) {
        _unidadesLookup = {
          for (final u in unidadesResult.value) u.id: u,
        };
      }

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
        _loadFromDraftModel(draft);
      }

      _loadingPhase = null;
      _state = ReportFormState.ready;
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
    // edición de reportes existentes. Por ahora los reportes nuevos usan
    // el sistema de medicionTipos dinámico.
    //
    // Para retrocompatibilidad, si el reporte tiene datos legacy flat,
    // se podrían mapear usando el código de medicion_tipos, pero esto
    // requeriría conocer los IDs dinámicamente desde la DB.

    // Restaurar observaciones
    _observacionGeneral = reporte.observaciones;
  }

  /// Carga los datos desde el ReportDraftModel del DraftService.
  void _loadFromDraftModel(ReportDraftModel draft) {
    // Restaurar mediciones (nuevo sistema v2 - usa medicionTipoId)
    for (final medicion in draft.mediciones) {
      final key = medicion.medicionTipoId.toString();
      _medicionValues[key] = medicion.valorNumerico;
      if (medicion.observacion != null) {
        _medicionObservaciones[key] = medicion.observacion;
      }
    }

    // Restaurar tareas
    for (final tarea in draft.tareas) {
      _tareaCompletada[tarea.tareaId] = tarea.completada;
      if (tarea.observacion != null) {
        _tareaObservaciones[tarea.tareaId] = tarea.observacion;
      }
    }

    // Restaurar observación general
    _observacionGeneral = draft.observacionGeneral;

    // Restaurar estado de piscina
    _estadoPiscina = draft.estadoPiscina;

    // Restaurar fotos (paths)
    for (final path in draft.fotosPaths) {
      final file = File(path);
      if (file.existsSync()) {
        _fotos.add(PhotoItem.create(
          file: file,
          reportId: draft.localId,
        ));
      }
    }

    // Restaurar productos usados
    // Nota: Necesitamos buscar el Item y Marca por ID en los catálogos
    // Por ahora guardamos los IDs y cantidades para reconstruir después
    for (final producto in draft.productos) {
      final item = _productos
          .where((p) => p.id.toString() == producto.productoId)
          .firstOrNull;
      if (item != null) {
        // Buscar marca (usamos la primera disponible si no tenemos la original)
        final marca = _marcas.isNotEmpty ? _marcas.first : null;
        if (marca != null) {
          _productosUsados.add(ProductoUsado(
            producto: item,
            marca: marca,
            cantidad: producto.cantidad,
          ));
        }
      }
    }
  }

  /// Carga las tareas guardadas en el draft.
  Future<void> _loadTareasFromDraft(String draftId) async {
    final tareasResult = await _reportRepository.getReporteTareas(draftId);
    if (tareasResult.isSuccess) {
      for (final tarea in tareasResult.value) {
        _tareaCompletada[tarea.tareaId.toString()] = true;
      }
    }
  }

  /// Actualiza el valor de una medición.
  void setMedicionValue(int medicionTipoId, double? value) {
    _logger.debug('setMedicionValue', ctx: {
      'medicionTipoId': medicionTipoId,
      'value': value,
    });
    _medicionValues[medicionTipoId.toString()] = value;
    _markChanged();
  }

  /// Actualiza la observación de una medición.
  void setMedicionObservacion(int medicionTipoId, String? observacion) {
    _medicionObservaciones[medicionTipoId.toString()] = observacion;
    _markChanged();
  }

  /// Marca/desmarca una tarea como completada.
  void toggleTarea(String tareaPiscinaId) {
    _tareaCompletada[tareaPiscinaId] =
        !(_tareaCompletada[tareaPiscinaId] ?? false);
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
        _fotos.add(photo);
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

  /// Guarda el reporte como borrador usando el DraftService.
  Future<bool> saveDraft() async {
    if (!_hasUnsavedChanges && _currentDraftKey != null) return true;

    _state = ReportFormState.saving;
    _errorMessage = null;
    notifyListeners();

    try {
      // DEBUG: Log raw values
      _logger.debug('saveDraft: raw values', ctx: {
        'medicionValues': _medicionValues.toString(),
        'tareaCompletada': _tareaCompletada.toString(),
      });

      // Construir listas de items actualizados
      final mediciones = _medicionValues.entries
          .where((e) => e.value != null)
          .map((e) => DraftMedicionItem(
                medicionTipoId: int.tryParse(e.key) ?? 0,
                valorNumerico: e.value,
                observacion: _medicionObservaciones[e.key],
                medidoAt: DateTime.now(),
              ))
          .toList();

      _logger.debug('saveDraft: mediciones built', ctx: {
        'count': mediciones.length,
      });

      final tareas = _tareaCompletada.entries
          .map((e) => DraftTareaItem(
                tareaId: e.key,
                completada: e.value,
                observacion: _tareaObservaciones[e.key],
                realizadaAt: e.value ? DateTime.now() : null,
              ))
          .toList();

      // Construir lista de productos usados
      final productos = _productosUsados
          .map((p) => DraftProductoItem(
                productoId: p.producto.id.toString(),
                cantidad: p.cantidad,
              ))
          .toList();

      final fotosPaths = _fotos.map((f) => f.path).toList();

      // Guardar usando el servicio
      // IMPORTANTE: Capturar el draft retornado para obtener el localId real
      // (el DraftService puede generar un key diferente si no encuentra existente)
      final savedDraft = await _draftService.saveDraft(
        piscinaId: piscinaId,
        cuentaId: cuentaId,
        mediciones: mediciones,
        tareas: tareas,
        productos: productos,
        observacionGeneral: _observacionGeneral,
        estadoPiscina: _estadoPiscina,
        fotosPaths: fotosPaths,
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
      _errorMessage = 'Error guardando: $e';
      _state = ReportFormState.error;
      notifyListeners();
      return false;
    }
  }

  /// Envía el reporte para upload.
  Future<bool> submit() async {
    _logger.debug('submit() called', ctx: {
      'canSubmit': canSubmit,
      'medicionValues': _medicionValues.toString(),
    });

    if (!canSubmit) {
      final faltantes = _getMissingRequiredMedicionTipos();
      if (faltantes.isNotEmpty) {
        final nombres = faltantes.map((m) => m.nombre).join(', ');
        _errorMessage = 'Faltan mediciones obligatorias: $nombres';
      } else {
        _errorMessage =
            'El reporte debe tener al menos una medición, tarea o foto';
      }
      _state = ReportFormState.error;
      notifyListeners();
      return false;
    }

    // Primero guardar
    _logger.debug('submit: calling saveDraft');
    final saved = await saveDraft();
    _logger.debug('submit: saveDraft completed', ctx: {'saved': saved});
    if (!saved) return false;

    _state = ReportFormState.submitting;
    notifyListeners();

    try {
      // Usar el key del draft actual (piscinaId_YYYYMMDD) como ID
      // El draft ya está guardado en el mismo box que usa ReportLocalDataSource
      final targetId = _currentDraftKey;
      _logger
          .debug('submit: determined target ID', ctx: {'targetId': targetId});
      if (targetId == null) {
        _errorMessage = 'Error: no se pudo determinar el ID del reporte';
        _state = ReportFormState.error;
        notifyListeners();
        return false;
      }

      // Usar submitReporte que marca como enviado y encola
      _logger
          .debug('submit: calling submitReporte', ctx: {'targetId': targetId});
      final result = await _reportRepository.submitReporte(targetId);

      if (result.isFailure) {
        _errorMessage = result.error.message;
        _state = ReportFormState.error;
        notifyListeners();
        return false;
      }

      // NOTA: NO llamar markCompleted aquí - submitReporte ya marca como 'submitted'
      // y ese status es necesario para que clearCuentaDrafts no lo elimine
      // mientras está en cola de subida.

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
