// lib/infra/sync/jobs/report_markers.dart
//
// Marcas duraderas del paso de un reporte por el motor nuevo (SYNC-26,
// mobile#42; T-09 de sync-mobile.md). Viven en el box de mapeos
// (`HiveBoxes.mappings`), que ya guardaba `report_<localId>` cuando el servidor
// confirmaba un reporte.
//
// Sirven para que la reconciliación al arrancar sepa, cuando a un borrador
// `complete` le falta su trabajo en el almacén, **por qué** le falta:
//
// | Marca | Quién la escribe | Qué dice |
// |---|---|---|
// | `report_enqueued_<id>` | quien encola, **después** de guardar los trabajos | Este usuario encoló este reporte. Sin ella un borrador `complete` nunca se vuelve a encolar (puede ser de otro usuario o de la cola vieja) |
// | `report_<id>` | la limpieza del ciclo, cuando el reporte y todas sus fotos están `done` | El servidor lo confirmó. El trabajo se puede purgar y el borrador limpiar |
// | `report_discarded_<id>` | el almacén, cuando se descarta el trabajo del reporte | El piletero lo descartó: no se vuelve a encolar |
//
// Un borrador `complete` con `report_enqueued_<id>` del usuario actual y sin
// ninguna de las otras dos, sin trabajo en el almacén, es un envío que se perdió
// (por ejemplo, porque el box del almacén se dañó y se apartó): se vuelve a
// encolar desde el borrador. Como los ids salen del borrador, no se duplica nada.

import 'package:hive_ce/hive.dart';

/// Lee y escribe las marcas de un reporte en el box de mapeos.
final class ReportMarkers {
  ReportMarkers(this._box);

  final Box<dynamic> _box;

  static String confirmedKey(String reportLocalId) => 'report_$reportLocalId';
  static String enqueuedKey(String reportLocalId) =>
      'report_enqueued_$reportLocalId';
  static String discardedKey(String reportLocalId) =>
      'report_discarded_$reportLocalId';

  /// El servidor confirmó el reporte y todas sus fotos. Guarda su id (texto).
  bool isConfirmed(String reportLocalId) =>
      _box.containsKey(confirmedKey(reportLocalId));

  Future<void> markConfirmed(String reportLocalId, String serverReportId) =>
      _box.put(confirmedKey(reportLocalId), serverReportId);

  /// El piletero descartó el reporte.
  bool isDiscarded(String reportLocalId) =>
      _box.containsKey(discardedKey(reportLocalId));

  Future<void> markDiscarded(String reportLocalId) =>
      _box.put(discardedKey(reportLocalId), true);

  /// Quién encoló el reporte (id de usuario), o `null` si nadie lo hizo con el
  /// motor nuevo.
  String? enqueuedBy(String reportLocalId) {
    final value = _box.get(enqueuedKey(reportLocalId));
    return value is String ? value : null;
  }

  /// Los reportes que [ownerId] encoló en este teléfono. Las marcas no se
  /// borran, así que quedan aunque el borrador y el trabajo ya no estén.
  Iterable<String> enqueuedIdsOf(String ownerId) {
    const prefix = 'report_enqueued_';
    return [
      for (final key in _box.keys)
        if (key is String && key.startsWith(prefix) && _box.get(key) == ownerId)
          key.substring(prefix.length),
    ];
  }

  Future<void> markEnqueued(String reportLocalId, String ownerId) =>
      _box.put(enqueuedKey(reportLocalId), ownerId);
}
