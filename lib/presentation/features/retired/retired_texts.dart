// Textos de lo «dado de baja» (mobile#146).

import '../../../data/datasources/impl/catalog_retention.dart';
import '../../../data/services/retired_drafts.dart';
import '../sync/sync_texts.dart';

/// El aviso, sin el nombre. De una pileta o un hotel el teléfono no sabe si se
/// borraron o se los sacaron al piletero: el texto vale para los dos casos.
String retiredTitle(CatalogKind kind) => switch (kind) {
  CatalogKind.piscinas => 'Esta piscina ya no está disponible',
  CatalogKind.cuentas => 'Este hotel ya no está disponible',
  CatalogKind.tareas => 'Esta tarea ya no está en el sistema',
  CatalogKind.items => 'Este producto ya no está en el sistema',
};

/// Lo que acompaña al título de una pileta o un hotel; `null` para el resto.
String? retiredBody(CatalogKind kind) {
  final assigned = switch (kind) {
    CatalogKind.piscinas => 'asignada',
    CatalogKind.cuentas => 'asignado',
    CatalogKind.tareas || CatalogKind.items => null,
  };
  if (assigned == null) return null;
  return 'Se borró del sistema o ya no está $assigned a tu usuario. Podés '
      'exportar lo que cargaste o descartarlo. Si no lo esperabas, avisá a tu '
      'supervisor.';
}

/// El aviso con su nombre: «Este producto ya no está en el sistema: Cloro».
String retiredMessage(RetiredItem item) {
  final name = item.name;
  return name == null
      ? retiredTitle(item.kind)
      : '${retiredTitle(item.kind)}: $name';
}

/// Qué puede estar dado de baja detrás de cada rechazo del servidor.
const Map<String, Set<CatalogKind>> _kindsByRejection = {
  'pileta_no_asignada': {CatalogKind.piscinas, CatalogKind.cuentas},
  'hotel_no_asignado': {CatalogKind.cuentas},
  'producto_inexistente': {CatalogKind.items},
  'INVALID_ITEM': {CatalogKind.items},
  'tarea_inexistente': {CatalogKind.tareas},
};

/// Rechazos en los que el servidor ya dice el motivo exacto («ya no está
/// asignada a tu usuario»): se muestra ese.
const Set<String> _serverSaysWhy = {'pileta_no_asignada', 'hotel_no_asignado'};

/// El motivo de un envío rechazado con [code] que nombra [retired], o `null` si
/// el rechazo no es por algo dado de baja.
String? retiredSyncReason(String? code, List<RetiredItem> retired) {
  final kinds = _kindsByRejection[code];
  if (kinds == null) return null;
  final messages = [
    for (final item in retired)
      if (kinds.contains(item.kind)) retiredMessage(item),
  ];
  if (messages.isEmpty) return null;
  if (_serverSaysWhy.contains(code)) {
    return syncErrorText(code, isInvalid: true);
  }
  return messages.join('\n');
}

const String kRetiredDraftTitle = 'Borrador';
const String kRetiredDraftGone = 'Este borrador ya no está en el teléfono.';
const String kRetiredDraftLoadFailed =
    'No pudimos abrir el borrador. Sigue guardado en el teléfono: volvé a '
    'entrar.';
