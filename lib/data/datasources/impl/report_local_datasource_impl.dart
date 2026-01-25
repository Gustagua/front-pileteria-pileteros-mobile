import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive/hive.dart';

import '../../../infra/storage/adapters/adapters.dart';
import '../report_datasource.dart';

/// Implementación de ReportLocalDataSource usando Hive.
///
/// NOTA: Esta implementación almacena drafts localmente. Las entidades Reporte
/// del core tienen estructura diferente (mediciones directas en el reporte).
/// Los drafts se convierten a Reporte al momento de enviar al servidor.
class ReportLocalDataSourceImpl implements ReportLocalDataSource {
  ReportLocalDataSourceImpl({
    required Box<ReportDraftModel> draftsBox,
    required Box<dynamic> mappingsBox,
  })  : _draftsBox = draftsBox,
        _mappingsBox = mappingsBox;

  final Box<ReportDraftModel> _draftsBox;
  final Box<dynamic> _mappingsBox;

  // Prefijo para IDs locales
  static const _localIdPrefix = 'local_';

  @override
  bool isLocalId(String id) => id.startsWith(_localIdPrefix);

  // ══════════════════════════════════════════════════════════════════════════
  // REPORTES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveReporte(Reporte reporte, [String? localId]) async {
    // Convertir Reporte del core a draft local
    final now = DateTime.now();
    final effectiveLocalId = localId ?? reporte.clientLocalId ?? '$_localIdPrefix${now.millisecondsSinceEpoch}';
    final model = ReportDraftModel(
      localId: effectiveLocalId,
      piscinaId: reporte.piscinaId.toString(),
      cuentaId: '', // Se obtiene de la piscina
      fechaVisita: reporte.realizadoEn,
      propiedades: _createPropiedadesFromReporte(reporte),
      observacionGeneral: reporte.observaciones,
      status: _mapEstadoToStatus(reporte.estado),
      createdAt: reporte.createdAt,
      updatedAt: now,
    );
    await _draftsBox.put(model.localId, model);
  }

  @override
  Future<void> updateDraftStatus(String id, EstadoReporte estado) async {
    final existing = _draftsBox.get(id);
    if (existing == null) {
      throw StateError('Draft not found: $id');
    }
    
    final updated = existing.copyWith(
      status: _mapEstadoToStatus(estado),
      updatedAt: DateTime.now(),
    );
    await _draftsBox.put(id, updated);
    await _draftsBox.flush();
  }

  List<DraftPropiedadItem> _createPropiedadesFromReporte(Reporte reporte) {
    final items = <DraftPropiedadItem>[];
    
    // Mapear mediciones del sistema flexible a propiedades legacy del draft
    if (reporte.mediciones != null) {
      for (final m in reporte.mediciones!) {
        final codigo = m.tipoCodigo ?? m.medicionTipoId.toString();
        items.add(DraftPropiedadItem(
          propiedadId: codigo,
          valor: m.valorNumerico,
        ));
      }
    }
    
    return items;
  }

  DraftStatus _mapEstadoToStatus(EstadoReporte estado) {
    return switch (estado) {
      EstadoReporte.borrador => DraftStatus.inProgress,
      EstadoReporte.enviado => DraftStatus.complete,
      EstadoReporte.observado => DraftStatus.inProgress,
      EstadoReporte.aprobado => DraftStatus.complete,
    };
  }

  @override
  Future<Reporte?> getReporteById(String id) async {
    final model = _draftsBox.get(id);
    if (model == null) return null;
    return _draftToReporte(model);
  }

  Reporte _draftToReporte(ReportDraftModel draft) {
    // Convertir mediciones del draft al formato del modelo Reporte
    List<ReporteMedicion>? mediciones;
    
    if (draft.mediciones.isNotEmpty) {
      // Nuevo sistema: usar draft.mediciones directamente
      mediciones = draft.mediciones.map((m) => ReporteMedicion(
        reporteId: 0, // Se asigna al subir
        medicionTipoId: m.medicionTipoId,
        valorDecimal: m.valorNumerico,
        valorEnum: m.valorEnum,
      )).toList();
    } else if (draft.propiedades.isNotEmpty) {
      // Legacy fallback: convertir propiedades a mediciones
      mediciones = draft.propiedades.map((p) {
        // Mapear código legacy a medicionTipoId
        final tipoId = _propiedadIdToMedicionTipoId(p.propiedadId);
        return ReporteMedicion(
          reporteId: 0,
          medicionTipoId: tipoId,
          valorDecimal: p.valor,
          tipoCodigo: p.propiedadId,
        );
      }).toList();
    }

    return Reporte(
      id: 0, // ID temporal, se asigna al subir
      piscinaId: int.tryParse(draft.piscinaId) ?? 0,
      pileteroId: '', // Se obtiene del auth
      estado: _mapStatusToEstado(draft.status),
      observaciones: draft.observacionGeneral,
      realizadoEn: draft.fechaVisita,
      clientLocalId: draft.localId,
      createdAt: draft.createdAt,
      updatedAt: draft.updatedAt,
      mediciones: mediciones,
    );
  }

  /// Mapea código de propiedad legacy a medicionTipoId.
  int _propiedadIdToMedicionTipoId(String propiedadId) {
    return switch (propiedadId) {
      'ph' || '1' => 1,
      'cloro' || 'cloro_libre' || '2' => 2,
      'sal' || 'sal_ppm' || '3' => 3,
      'produccion' || 'produccion_cloro' || '4' => 4,
      'temperatura' || '5' => 5,
      'estado_piscina' || '6' => 6,
      _ => int.tryParse(propiedadId) ?? 0,
    };
  }

  EstadoReporte _mapStatusToEstado(DraftStatus status) {
    return switch (status) {
      DraftStatus.empty => EstadoReporte.borrador,
      DraftStatus.inProgress => EstadoReporte.borrador,
      DraftStatus.complete => EstadoReporte.enviado,
      DraftStatus.submitted => EstadoReporte.enviado, // Legacy
    };
  }

  @override
  Future<List<Reporte>> getLocalReportes() async {
    return _draftsBox.values.map((m) => _draftToReporte(m)).toList();
  }

  @override
  Future<List<Reporte>> getDrafts() async {
    return _draftsBox.values
        .where((m) => m.status != DraftStatus.submitted)
        .map((m) => _draftToReporte(m))
        .toList();
  }

  @override
  Future<Reporte?> getDraftByPiscina(String piscinaId) async {
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    
    // Buscar borrador no enviado para esta piscina del día actual
    final draft = _draftsBox.values.where(
      (m) => m.piscinaId == piscinaId && 
             m.status != DraftStatus.submitted &&
             m.fechaVisita.isAfter(todayStart.subtract(const Duration(seconds: 1))),
    ).firstOrNull;
    
    if (draft == null) return null;
    return _draftToReporte(draft);
  }

  @override
  Future<void> deleteReporte(String id) async {
    await _draftsBox.delete(id);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // ITEMS (productos usados)
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveReporteItem(String reporteId, ReporteItem item) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final productos = List<DraftProductoItem>.from(draft.productos);
    final index = productos.indexWhere((i) => i.productoId == item.itemId.toString());

    final newItem = DraftProductoItem(
      productoId: item.itemId.toString(),
      cantidad: item.cantidadUsada ?? 0,
    );

    if (index >= 0) {
      productos[index] = newItem;
    } else {
      productos.add(newItem);
    }

    await _draftsBox.put(
      reporteId,
      draft.copyWith(productos: productos),
    );
  }

  @override
  Future<List<ReporteItem>> getReporteItems(String reporteId) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return [];

    final reporteIdInt = int.tryParse(reporteId) ?? 0;
    return draft.productos
        .map(
          (p) => ReporteItem(
            reporteId: reporteIdInt,
            itemId: int.tryParse(p.productoId) ?? 0,
            cantidadUsada: p.cantidad,
          ),
        )
        .toList();
  }

  @override
  Future<void> deleteReporteItem(String reporteId, String itemId) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final productos = List<DraftProductoItem>.from(draft.productos)
      ..removeWhere((p) => p.productoId == itemId);

    await _draftsBox.put(
      reporteId,
      draft.copyWith(productos: productos),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveReporteTarea(String reporteId, ReporteTarea tarea) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final tareas = List<DraftTareaItem>.from(draft.tareas);
    final index = tareas.indexWhere((t) => t.tareaId == tarea.tareaId.toString());

    final newTarea = DraftTareaItem(
      tareaId: tarea.tareaId.toString(),
      completada: true,
      observacion: tarea.observacion,
    );

    if (index >= 0) {
      tareas[index] = newTarea;
    } else {
      tareas.add(newTarea);
    }

    await _draftsBox.put(
      reporteId,
      draft.copyWith(tareas: tareas),
    );
  }

  @override
  Future<List<ReporteTarea>> getReporteTareas(String reporteId) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return [];

    final reporteIdInt = int.tryParse(reporteId) ?? 0;
    return draft.tareas
        .where((t) => t.completada)
        .map(
          (t) => ReporteTarea(
            reporteId: reporteIdInt,
            tareaId: int.tryParse(t.tareaId) ?? 0,
            observacion: t.observacion,
          ),
        )
        .toList();
  }

  @override
  Future<void> deleteReporteTarea(String reporteId, String tareaId) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final tareas = List<DraftTareaItem>.from(draft.tareas)
      ..removeWhere((t) => t.tareaId == tareaId);

    await _draftsBox.put(
      reporteId,
      draft.copyWith(tareas: tareas),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // IMÁGENES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveReporteImagen(String reporteId, ReporteImagen imagen) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final fotos = List<String>.from(draft.fotosPaths);
    // Usar la URL como path local
    if (!fotos.contains(imagen.url)) {
      fotos.add(imagen.url);
    }

    await _draftsBox.put(
      reporteId,
      draft.copyWith(fotosPaths: fotos),
    );
  }

  @override
  Future<List<ReporteImagen>> getReporteImagenes(String reporteId) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return [];

    final reporteIdInt = int.tryParse(reporteId) ?? 0;
    final now = DateTime.now();
    
    return draft.fotosPaths
        .asMap()
        .entries
        .map(
          (e) => ReporteImagen(
            id: e.key,
            reporteId: reporteIdInt,
            url: e.value,
            createdAt: now,
          ),
        )
        .toList();
  }

  @override
  Future<void> deleteReporteImagen(String reporteId, String imagenPath) async {
    final draft = _draftsBox.get(reporteId);
    if (draft == null) return;

    final fotos = List<String>.from(draft.fotosPaths)
      ..remove(imagenPath);

    await _draftsBox.put(
      reporteId,
      draft.copyWith(fotosPaths: fotos),
    );
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MAPPING LOCAL <-> SERVER
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<void> saveIdMapping(String localId, String serverId) async {
    await _mappingsBox.put('map_$localId', serverId);
  }

  @override
  Future<String?> getServerIdForLocal(String localId) async {
    return _mappingsBox.get('map_$localId') as String?;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // LIMPIEZA
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<int> cleanOldDrafts(int ttlDays) async {
    final cutoff = DateTime.now().subtract(Duration(days: ttlDays));
    var count = 0;

    final keysToDelete = <String>[];
    for (final entry in _draftsBox.toMap().entries) {
      if (entry.value.createdAt.isBefore(cutoff) &&
          entry.value.status != DraftStatus.submitted) {
        keysToDelete.add(entry.key);
        count++;
      }
    }

    await _draftsBox.deleteAll(keysToDelete);
    return count;
  }

  @override
  Future<void> clearAll() async {
    await _draftsBox.clear();
    // Limpiar solo las claves de mapeo
    final mapKeys =
        _mappingsBox.keys.where((k) => k.toString().startsWith('map_'));
    await _mappingsBox.deleteAll(mapKeys);
  }
}
