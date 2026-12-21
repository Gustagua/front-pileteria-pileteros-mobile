// lib/presentation/widgets/sync_store_notice_dialog.dart
//
// Aviso al piletero cuando el almacén de lo pendiente de envío se apartó o
// tiene entradas ilegibles (SYNC-26, mobile#42; decisión del orquestador del
// 21/12/2026, P1). Misma forma que `drafts_recovery_dialog.dart`.

import 'package:flutter/material.dart';

import '../../infra/storage/sync_store_notice.dart';

/// Textos decididos por el orquestador (21/12/2026, P1).
const String kSyncStoreNoticeTitle = 'No pudimos leer lo pendiente de envío';
const String kSyncStoreNoticeMessage =
    'Una parte de lo que la app tenía para enviar no se pudo leer. Guardamos '
    'una copia para no perder nada y volvemos a preparar el envío desde tus '
    'borradores. Si te falta algún reporte, no desinstales la app y avisá a '
    'tu supervisor.';

/// Muestra el aviso. Devuelve true si el piletero tocó «Entendido» (y no lo
/// cerró de otra forma).
Future<bool> showSyncStoreNoticeDialog(BuildContext context) async {
  final acknowledged = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // Con texto grande o pantalla chica todo el diálogo (título, cuerpo y
      // botón) scrollea: el botón siempre se alcanza.
      scrollable: true,
      title: const Text(kSyncStoreNoticeTitle),
      content: const Text(kSyncStoreNoticeMessage),
      actions: [
        TextButton(
          // El color primario sobre la superficie del diálogo no llega a 4,5:1
          // en el tema claro: se usa el color de texto de la superficie.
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

/// Muestra el aviso pendiente de [store], si lo hay, y borra la marca solo
/// cuando el piletero toca «Entendido»: si cierra el aviso de otra forma o la
/// app se cierra antes, vuelve a aparecer en el próximo arranque.
Future<void> showPendingSyncStoreNotice(
  BuildContext context,
  SyncStoreNoticeStore store,
) async {
  if (!store.hasPending) return;
  final acknowledged = await showSyncStoreNoticeDialog(context);
  if (acknowledged) await store.clear();
}
