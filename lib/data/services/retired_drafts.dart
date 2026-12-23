// Los borradores y envíos que nombran algo «dado de baja» (mobile#146): qué se
// dio de baja, con qué datos quedó el borrador, y sus dos salidas, «Exportar» y
// «Descartar».

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:sync_engine/sync_engine.dart' show SyncJob;

import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/jobs/report_markers.dart';
import '../datasources/impl/catalog_local_datasource_impl.dart';
import '../datasources/impl/catalog_retention.dart';
import 'catalog_reference_reader.dart';
import 'report_draft_service.dart';

/// Algo dado de baja que un borrador o un envío nombra.
final class RetiredItem {
  const RetiredItem(this.kind, this.name);

  final CatalogKind kind;

  /// El nombre guardado en el teléfono; `null` si no se conoce.
  final String? name;

  @override
  bool operator ==(Object other) =>
      other is RetiredItem && other.kind == kind && other.name == name;

  @override
  int get hashCode => Object.hash(kind, name);

  @override
  String toString() => 'RetiredItem(${kind.name}, $name)';
}

/// Un borrador sin enviar que nombra algo dado de baja.
final class RetiredDraft {
  const RetiredDraft({required this.draft, required this.retired});

  final ReportDraftModel draft;
  final List<RetiredItem> retired;
}

/// Lo que el piletero cargó en el borrador, con los nombres de hoy.
final class RetiredDraftDetails {
  const RetiredDraftDetails({
    required this.draft,
    required this.retired,
    this.cuentaName,
    this.piscinaName,
    this.mediciones = const [],
    this.tareas = const [],
    this.productos = const [],
    this.fotos = const [],
  });

  final ReportDraftModel draft;
  final List<RetiredItem> retired;
  final String? cuentaName;
  final String? piscinaName;
  final List<({String name, String value})> mediciones;
  final List<String> tareas;
  final List<({String name, double cantidad})> productos;

  /// Rutas de las fotos, resueltas en la carpeta de hoy.
  final List<String> fotos;
}

class RetiredDrafts {
  RetiredDrafts({
    required CatalogLocalDataSourceImpl catalog,
    required CatalogRetention retention,
    required ReportDraftService drafts,
    required ReportMarkers markers,
    required Future<String> Function(String storedPath) resolvePhoto,
    required Future<String> Function() exportDirectory,
    required Future<void> Function(String zipPath, String subject) share,
    DateTime Function()? now,
  }) : _catalog = catalog,
       _retention = retention,
       _drafts = drafts,
       _markers = markers,
       _resolvePhoto = resolvePhoto,
       _exportDirectory = exportDirectory,
       _share = share,
       _now = now ?? DateTime.now;

  final CatalogLocalDataSourceImpl _catalog;
  final CatalogRetention _retention;
  final ReportDraftService _drafts;
  final ReportMarkers _markers;
  final Future<String> Function(String storedPath) _resolvePhoto;
  final Future<String> Function() _exportDirectory;
  final Future<void> Function(String zipPath, String subject) _share;
  final DateTime Function() _now;

  /// Cambia cuando algo se da de baja o vuelve.
  Stream<void> get changes => _retention.changes;

  /// Si el hotel está dado de baja: sigue en el teléfono porque algo lo nombra
  /// (un borrador, un envío o una visita abierta), pero ya no se ofrece.
  bool isHotelRetired(String cuentaId) =>
      _retention.isRetired(CatalogKind.cuentas, cuentaId);

  /// Lo dado de baja que nombra [draft]: hotel, piscina, tareas y productos.
  List<RetiredItem> retiredIn(ReportDraftModel draft) {
    if (_retention.isEmpty) return const [];
    return _retiredAmong([
      (CatalogKind.cuentas, draft.cuentaId),
      (CatalogKind.piscinas, draft.piscinaId),
      for (final t in draft.tareas) (CatalogKind.tareas, t.tareaId),
      for (final p in draft.productos) (CatalogKind.items, p.productoId),
    ]);
  }

  /// Lo dado de baja que nombra un trabajo de la cola.
  List<RetiredItem> retiredInJob(SyncJob job) {
    if (_retention.isEmpty) return const [];
    final refs = jobCatalogIds(job);
    return _retiredAmong([
      for (final id in refs.piscinas)
        if (_catalog.cuentaIdOfPiscina(id) case final cuentaId?)
          (CatalogKind.cuentas, cuentaId),
      for (final id in refs.cuentas) (CatalogKind.cuentas, id),
      for (final id in refs.piscinas) (CatalogKind.piscinas, id),
      for (final id in refs.tareas) (CatalogKind.tareas, id),
      for (final id in refs.items) (CatalogKind.items, id),
    ]);
  }

  List<RetiredItem> _retiredAmong(List<(CatalogKind, String)> named) => [
    for (final (kind, id) in named)
      if (_retention.isRetired(kind, id))
        RetiredItem(kind, _catalog.nameOf(kind, id)),
  ];

  /// Los borradores propios sin enviar que nombran algo dado de baja, del más
  /// nuevo al más viejo. Los ya encolados se ven en «Sincronización».
  List<RetiredDraft> list() {
    if (_retention.isEmpty) return const [];
    final result = [
      for (final draft in _drafts.getAllDrafts())
        if (draft.status != DraftStatus.complete &&
            draftIsUnsettled(draft, _markers))
          if (retiredIn(draft) case final retired when retired.isNotEmpty)
            RetiredDraft(draft: draft, retired: retired),
    ];
    result.sort((a, b) => b.draft.updatedAt.compareTo(a.draft.updatedAt));
    return result;
  }

  /// `null` si el borrador ya no está (o es de otro usuario).
  Future<RetiredDraftDetails?> details(String draftKey) async {
    final draft = _drafts.getDraftByKey(draftKey);
    if (draft == null) return null;
    final types = {
      for (final t in await _catalog.getMedicionTipos()) t.id: t.nombre,
    };
    return RetiredDraftDetails(
      draft: draft,
      retired: retiredIn(draft),
      cuentaName: _catalog.nameOf(CatalogKind.cuentas, draft.cuentaId),
      piscinaName: _catalog.nameOf(CatalogKind.piscinas, draft.piscinaId),
      mediciones: [
        for (final m in draft.mediciones)
          if (m.valorString case final value?)
            (
              name: types[m.medicionTipoId] ?? 'Medición ${m.medicionTipoId}',
              value: value,
            ),
      ],
      tareas: [
        for (final t in draft.tareas)
          if (t.completada)
            _catalog.nameOf(CatalogKind.tareas, t.tareaId) ??
                'Tarea ${t.tareaId}',
      ],
      productos: [
        for (final item in draft.productos)
          (
            name:
                _catalog.nameOf(CatalogKind.items, item.productoId) ??
                'Producto ${item.productoId}',
            cantidad: item.cantidad,
          ),
      ],
      fotos: [
        for (final path in draft.fotosPaths) await _resolvePhoto(path),
      ],
    );
  }

  /// Arma un ZIP con los datos y las fotos del borrador y abre la hoja de
  /// compartir. Lanza si no se pudo.
  Future<void> export(String draftKey) async {
    final data = await details(draftKey);
    if (data == null) throw StateError('el borrador ya no está');
    final draft = data.draft;

    final archive = Archive();
    final missing = <String>[];
    for (var i = 0; i < data.fotos.length; i++) {
      final file = File(data.fotos[i]);
      if (!await file.exists()) {
        missing.add(p.basename(data.fotos[i]));
        continue;
      }
      final bytes = await file.readAsBytes();
      final extension = p.extension(file.path);
      archive.addFile(
        ArchiveFile(
          'borrador/fotos/foto_$i${extension.isEmpty ? '.jpg' : extension}',
          bytes.length,
          bytes,
        ),
      );
    }
    final json = const JsonEncoder.withIndent('  ').convert({
      'borrador': draft.localId,
      'hotel': {'id': draft.cuentaId, 'nombre': data.cuentaName},
      'piscina': {'id': draft.piscinaId, 'nombre': data.piscinaName},
      'fecha_visita': draft.fechaVisita.toIso8601String(),
      'estado_piscina': draft.estadoPiscina,
      'observaciones': draft.observacionGeneral,
      'mediciones': [
        for (final m in data.mediciones) {'nombre': m.name, 'valor': m.value},
      ],
      'tareas': data.tareas,
      'productos': [
        for (final item in data.productos)
          {'nombre': item.name, 'cantidad': item.cantidad},
      ],
      'dado_de_baja': [
        for (final r in data.retired)
          {'catalogo': r.kind.name, 'nombre': r.name},
      ],
      if (missing.isNotEmpty) 'fotos_que_faltan': missing,
    });
    final bytes = utf8.encode(json);
    archive.addFile(ArchiveFile('borrador/datos.json', bytes.length, bytes));

    final zip = ZipEncoder().encode(archive);
    if (zip == null) throw StateError('no se pudo crear el ZIP');
    final stamp = _now().millisecondsSinceEpoch;
    final file = File(p.join(await _exportDirectory(), 'borrador_$stamp.zip'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(zip);
    await _share(file.path, 'Borrador de reporte GPG');
  }

  /// Borra el borrador (ya confirmado por el piletero) y lo dado de baja que
  /// con eso deja de nombrarse.
  Future<void> discard(String draftKey) async {
    await _drafts.deleteDraft(draftKey);
    if (_drafts.getDraftByKey(draftKey) != null) {
      throw StateError('no se pudo descartar el borrador');
    }
    await _catalog.releaseRetired();
  }
}
