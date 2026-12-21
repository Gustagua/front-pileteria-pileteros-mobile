// lib/presentation/widgets/drafts_recovery_dialog.dart
//
// Aviso al usuario cuando el archivo de borradores no se pudo abrir y quedó
// apartado (D-20).

import 'package:flutter/material.dart';

import '../../infra/storage/drafts_recovery_notice.dart';

/// Aviso cuando no se recuperó ningún borrador.
const String kDraftsRecoveryTitle = 'No pudimos abrir tus borradores';
const String kDraftsRecoveryMessage =
    'Los borradores guardados en el teléfono no se pudieron leer. '
    'Guardamos una copia del archivo para no perder nada y la app empezó con '
    'la lista de borradores vacía. Los reportes que ya estaban en la cola de '
    'envío siguen ahí y se enviarán igual.\n\n'
    'Si te falta algún borrador, no desinstales la app y avisá a tu '
    'supervisor.';

/// Aviso cuando se recuperó parte de los borradores.
const String kDraftsPartialRecoveryTitle =
    'Recuperamos parte de tus borradores';

/// Mensaje cuando se recuperaron [recoveredCount] borradores (1 o más).
String draftsPartialRecoveryMessage(int recoveredCount) {
  final cantidad = recoveredCount == 1
      ? '1 borrador'
      : '$recoveredCount borradores';
  return 'Algunos borradores guardados en el teléfono no se pudieron leer. '
      'Recuperamos $cantidad y guardamos una copia del archivo para no perder '
      'nada. Los reportes que ya estaban en la cola de envío siguen ahí y se '
      'enviarán igual.\n\n'
      'Revisá tus borradores. Si te falta alguno, no desinstales la app y '
      'avisá a tu supervisor.';
}

/// Muestra el aviso, con el texto que corresponde a [recoveredCount]. Devuelve
/// true si el piletero tocó «Entendido» (y no lo cerró de otra forma).
Future<bool> showDraftsRecoveryDialog(
  BuildContext context, {
  int recoveredCount = 0,
}) async {
  final partial = recoveredCount > 0;
  final acknowledged = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // Con texto grande o pantalla chica todo el diálogo (título, cuerpo y
      // botón) scrollea: el botón siempre se alcanza.
      scrollable: true,
      title: Text(partial ? kDraftsPartialRecoveryTitle : kDraftsRecoveryTitle),
      content: Text(
        partial
            ? draftsPartialRecoveryMessage(recoveredCount)
            : kDraftsRecoveryMessage,
      ),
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
Future<void> showPendingDraftsRecoveryNotice(
  BuildContext context,
  DraftsRecoveryNoticeStore store,
) async {
  final notice = store.read();
  if (notice == null) return;
  final acknowledged = await showDraftsRecoveryDialog(
    context,
    recoveredCount: notice.recoveredCount,
  );
  if (acknowledged) await store.clear();
}
