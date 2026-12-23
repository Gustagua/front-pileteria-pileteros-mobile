// lib/presentation/widgets/original_photo_notice_dialog.dart
//
// Aviso al piletero de que la foto que sacó de nuevo no se envió porque la
// original ya había llegado (mobile#147). Misma forma que
// `sync_store_notice_dialog.dart`.

import 'package:flutter/material.dart';

import '../../infra/storage/original_photo_notice.dart';

/// Texto decidido por el orquestador (23/12/2026).
const String kOriginalPhotoNoticeMessage =
    'La foto original ya había llegado, así que la nueva no se envió.';

/// Muestra el aviso. Devuelve true si el piletero tocó «Entendido».
Future<bool> showOriginalPhotoNoticeDialog(BuildContext context) async {
  final acknowledged = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // Con texto grande o pantalla chica todo el diálogo scrollea: el botón
      // siempre se alcanza.
      scrollable: true,
      content: const Text(kOriginalPhotoNoticeMessage),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(dialogContext).colorScheme.onSurface,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text(
            'Entendido',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
  return acknowledged ?? false;
}

/// Las marcas que ya tienen su aviso en pantalla: dos fotos resueltas seguidas
/// no apilan dos diálogos iguales.
final Set<OriginalPhotoNoticeStore> _showing = {};

/// Muestra el aviso pendiente de [ownerId], si lo hay, y borra la marca solo
/// cuando toca «Entendido».
Future<void> showPendingOriginalPhotoNotice(
  BuildContext context,
  OriginalPhotoNoticeStore store,
  String ownerId,
) async {
  if (!store.hasPendingFor(ownerId) || !_showing.add(store)) return;
  try {
    final acknowledged = await showOriginalPhotoNoticeDialog(context);
    if (acknowledged) await store.clear(ownerId);
  } finally {
    _showing.remove(store);
  }
}
