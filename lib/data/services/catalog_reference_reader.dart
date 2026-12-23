// Qué pileta, hotel, tarea y producto nombran hoy un borrador o un envío sin
// confirmar (mobile#146), y qué hotel tiene una visita abierta (mobile#149).
// Mira los de **todos** los usuarios del teléfono: lo de uno no se borra porque
// haya entrado otro.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/jobs/report_markers.dart';
import '../datasources/impl/catalog_retention.dart';

/// Si el borrador guarda algo que el piletero cargó. Uno recién abierto y sin
/// datos no retiene nada.
bool draftHasContent(ReportDraftModel draft) =>
    draft.status != DraftStatus.empty ||
    draft.mediciones.isNotEmpty ||
    draft.tareas.isNotEmpty ||
    draft.productos.isNotEmpty ||
    draft.fotosPaths.isNotEmpty ||
    (draft.observacionGeneral?.isNotEmpty ?? false);

/// Si el borrador todavía puede hacer falta: tiene datos y su reporte no está
/// confirmado por el servidor ni descartado.
bool draftIsUnsettled(ReportDraftModel draft, ReportMarkers markers) =>
    draftHasContent(draft) &&
    !markers.isConfirmed(draft.localId) &&
    !markers.isDiscarded(draft.localId);

final class CatalogReferenceReader {
  CatalogReferenceReader({
    required Box<ReportDraftModel> draftsBox,
    required ReportMarkers markers,
    required JobStore? Function() jobStore,
    required String? Function(String piscinaId) cuentaIdOfPiscina,
    required Iterable<String> Function() openVisitCuentaIds,
    LoggerPort logger = const NullLogger(),
  }) : _draftsBox = draftsBox,
       _openVisitCuentaIds = openVisitCuentaIds,
       _markers = markers,
       _jobStore = jobStore,
       _cuentaIdOfPiscina = cuentaIdOfPiscina,
       _logger = logger;

  final Box<ReportDraftModel> _draftsBox;
  final ReportMarkers _markers;
  final JobStore? Function() _jobStore;
  final String? Function(String piscinaId) _cuentaIdOfPiscina;

  /// Los hoteles con una visita abierta: hasta registrar la salida no se borran.
  final Iterable<String> Function() _openVisitCuentaIds;
  final LoggerPort _logger;

  /// `null` si no se pudo leer todo (sin almacén de envíos o una lectura que
  /// falló): quien pregunta no borra nada.
  Future<CatalogReferences?> read() async {
    final store = _jobStore();
    if (store == null) return null;
    try {
      final cuentas = <String>{};
      final piscinas = <String>{};
      final tareas = <String>{};
      final items = <String>{};

      for (final draft in _draftsBox.values) {
        if (!draftIsUnsettled(draft, _markers)) continue;
        cuentas.add(draft.cuentaId);
        piscinas.add(draft.piscinaId);
        tareas.addAll(draft.tareas.map((t) => t.tareaId));
        items.addAll(draft.productos.map((p) => p.productoId));
      }

      for (final job in await store.list()) {
        if (job.state == JobState.done) continue;
        final refs = jobCatalogIds(job);
        cuentas.addAll(refs.cuentas);
        piscinas.addAll(refs.piscinas);
        tareas.addAll(refs.tareas);
        items.addAll(refs.items);
      }

      cuentas.addAll(_openVisitCuentaIds());

      // Una pileta nombrada nombra también a su hotel.
      for (final id in piscinas) {
        final cuentaId = _cuentaIdOfPiscina(id);
        if (cuentaId != null) cuentas.add(cuentaId);
      }

      return CatalogReferences(
        cuentas: cuentas,
        piscinas: piscinas,
        tareas: tareas,
        items: items,
      );
    } on Object catch (error, stackTrace) {
      _logger.error(
        'No se pudo leer qué nombran los borradores y la cola',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'catalog_references_failed'},
      );
      return null;
    }
  }
}

/// Lo que nombra el payload de un trabajo de la cola.
CatalogReferences jobCatalogIds(SyncJob job) {
  final payload = job.payload;
  Set<String> one(Object? value) => value == null ? const {} : {'$value'};
  Set<String> many(Object? list, String key) => {
    if (list is List)
      for (final entry in list)
        if (entry is Map && entry[key] != null) '${entry[key]}',
  };
  return switch (job.type) {
    JobType.report => CatalogReferences(
      piscinas: one(payload['p_piscina_id']),
      tareas: many(payload['p_tareas'], 'tarea_id'),
      items: many(payload['p_items'], 'item_id'),
    ),
    JobType.product => CatalogReferences(items: one(payload['p_item_id'])),
    JobType.visitEntry ||
    JobType.visitExit => CatalogReferences(cuentas: one(payload['p_cuenta_id'])),
    JobType.photo => const CatalogReferences(),
  };
}
