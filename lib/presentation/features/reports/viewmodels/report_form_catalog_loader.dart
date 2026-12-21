import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../domain/services/task_scheduling_service.dart';

/// El formulario no puede abrirse: lo que falta o lo que impide continuar.
///
/// El [message] es el aviso que ve el piletero.
class ReportFormLoadException implements Exception {
  const ReportFormLoadException(this.message);

  final String message;

  @override
  String toString() => 'ReportFormLoadException: $message';
}

/// Catálogos que el formulario de reporte necesita para una piscina.
class ReportFormCatalogs {
  const ReportFormCatalogs({
    required this.piscina,
    this.medicionTipos = const [],
    this.medicionesObligatorias = const {},
    this.tareas = const [],
    this.tareasAgrupadas = const {},
    this.tareasLookup = const {},
    this.productos = const [],
    this.marcas = const [],
    this.unidadesLookup = const {},
  });

  final Piscina piscina;

  /// Mediciones habilitadas para la piscina.
  final List<MedicionTipo> medicionTipos;

  /// IDs de las mediciones que son obligatorias (subconjunto de las habilitadas).
  final Set<int> medicionesObligatorias;

  final List<TareaPiscina> tareas;

  /// Tareas agrupadas por clasificación de scheduling.
  final Map<TaskClassification, List<TareaPiscina>> tareasAgrupadas;

  /// Catálogo de tareas por ID, para resolver nombres.
  final Map<int, Tarea> tareasLookup;

  final List<Item> productos;
  final List<Marca> marcas;
  final Map<int, UnidadMedida> unidadesLookup;
}

/// Lee de los catálogos locales (Hive) lo que necesita el formulario de reporte.
///
/// Valida que la piscina exista y que el hotel siga activo; todo lo demás es
/// opcional: si un catálogo no se puede leer, el formulario abre sin él.
class ReportFormCatalogLoader {
  ReportFormCatalogLoader({
    required CatalogRepository catalogRepository,
    required TaskSchedulingService schedulingService,
  }) : _catalogRepository = catalogRepository,
       _schedulingService = schedulingService;

  final CatalogRepository _catalogRepository;
  final TaskSchedulingService _schedulingService;

  /// Carga los catálogos. [onPhase] avisa la etapa en curso para mostrarla.
  ///
  /// Lanza [ReportFormLoadException] si no hay piscina o el hotel no permite
  /// crear reportes.
  Future<ReportFormCatalogs> load({
    required String piscinaId,
    required String cuentaId,
    void Function(String phase)? onPhase,
    DateTime? now,
  }) async {
    onPhase?.call('Cargando datos de piscina...');
    final piscinaResult = await _catalogRepository.getPiscinaById(piscinaId);
    if (piscinaResult.isFailure) {
      throw const ReportFormLoadException('Error cargando piscina');
    }

    // Validar que la cuenta/hotel siga activa antes de permitir crear/editar reporte.
    final cuentaResult = await _catalogRepository.getCuentaById(cuentaId);
    if (cuentaResult.isFailure) {
      throw const ReportFormLoadException(
        'No se pudo validar el estado del hotel',
      );
    }
    if (!cuentaResult.value.activo) {
      throw const ReportFormLoadException(
        'Este hotel está inactivo. No se pueden crear reportes.',
      );
    }

    // Tipos de medición habilitados para esta piscina
    // (basado en las propiedades de la piscina via propiedad_mediciones)
    final medicionesResult = await _catalogRepository.getMedicionesByPiscina(
      piscinaId,
    );
    final medicionTipos = medicionesResult.isSuccess
        ? medicionesResult.value
        : <MedicionTipo>[];

    final obligatorias = await _loadMedicionesObligatorias(
      piscinaId,
      medicionTipos,
    );

    // Tareas de la piscina
    onPhase?.call('Cargando tareas...');
    final tareasResult = await _catalogRepository.getTareasByPiscina(piscinaId);
    final tareas = tareasResult.isSuccess
        ? tareasResult.value
        : <TareaPiscina>[];
    final tareasAgrupadas = tareasResult.isSuccess
        ? _schedulingService.groupByClassification(
            tareas,
            now ?? DateTime.now(),
          )
        : <TaskClassification, List<TareaPiscina>>{};

    // Catálogo de tareas para lookup de nombres
    final tareasLookupResult = await _catalogRepository.getTareas();

    // Productos, marcas y unidades
    onPhase?.call('Cargando productos...');
    final prodResult = await _catalogRepository.getItems();
    final marcasResult = await _catalogRepository.getMarcas();
    // Unidades de medida para mostrar junto a cantidades
    final unidadesResult = await _catalogRepository.getUnidades();

    return ReportFormCatalogs(
      piscina: piscinaResult.value,
      medicionTipos: medicionTipos,
      medicionesObligatorias: obligatorias,
      tareas: tareas,
      tareasAgrupadas: tareasAgrupadas,
      tareasLookup: tareasLookupResult.isSuccess
          ? {for (final t in tareasLookupResult.value) t.id: t}
          : const {},
      productos: prodResult.isSuccess ? prodResult.value : const [],
      marcas: marcasResult.isSuccess ? marcasResult.value : const [],
      unidadesLookup: unidadesResult.isSuccess
          ? {for (final u in unidadesResult.value) u.id: u}
          : const {},
    );
  }

  /// IDs de las mediciones obligatorias de la piscina (solo entre las habilitadas).
  Future<Set<int>> _loadMedicionesObligatorias(
    String piscinaId,
    List<MedicionTipo> medicionTipos,
  ) async {
    final propiedadesPiscinaResult = await _catalogRepository
        .getPropiedadesByPiscina(piscinaId);
    final propiedadMedicionesResult = await _catalogRepository
        .getPropiedadMediciones();

    if (!propiedadesPiscinaResult.isSuccess ||
        !propiedadMedicionesResult.isSuccess) {
      return {};
    }

    final propiedadIds = propiedadesPiscinaResult.value
        .map((p) => p.propiedadId)
        .toSet();
    final habilitadas = medicionTipos.map((m) => m.id).toSet();

    return propiedadMedicionesResult.value
        .where((pm) => pm.obligatoria)
        .where((pm) => propiedadIds.contains(pm.propiedadId))
        .map((pm) => pm.medicionTipoId)
        .where(habilitadas.contains)
        .toSet();
  }
}
