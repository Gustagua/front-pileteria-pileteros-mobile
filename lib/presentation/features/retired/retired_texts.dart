// Textos de lo «dado de baja» (mobile#146).

import '../../../data/datasources/impl/catalog_retention.dart';
import '../../../data/services/retired_drafts.dart';

/// El aviso, sin el nombre.
String retiredTitle(CatalogKind kind) => switch (kind) {
  CatalogKind.piscinas => 'Esta piscina ya no está en el sistema',
  CatalogKind.cuentas => 'Este hotel ya no está en el sistema',
  CatalogKind.tareas => 'Esta tarea ya no está en el sistema',
  CatalogKind.items => 'Este producto ya no está en el sistema',
};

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

/// El motivo de un envío rechazado con [code] que nombra [retired], o `null` si
/// el rechazo no es por algo dado de baja.
String? retiredSyncReason(String? code, List<RetiredItem> retired) {
  final kinds = _kindsByRejection[code];
  if (kinds == null) return null;
  final messages = [
    for (final item in retired)
      if (kinds.contains(item.kind)) retiredMessage(item),
  ];
  return messages.isEmpty ? null : messages.join('\n');
}

const String kRetiredDraftTitle = 'Borrador';
const String kRetiredDraftGone = 'Este borrador ya no está en el teléfono.';
const String kRetiredDraftLoadFailed =
    'No pudimos abrir el borrador. Sigue guardado en el teléfono: volvé a '
    'entrar.';
