// lib/presentation/widgets/drafts_recovery_dialog.dart
//
// Aviso al usuario cuando el archivo de borradores no se pudo abrir y quedó
// apartado (D-20).

import 'package:flutter/material.dart';

/// Texto del aviso: qué pasó y qué hacer.
const String kDraftsRecoveryTitle = 'No pudimos abrir tus borradores';
const String kDraftsRecoveryMessage =
    'Los borradores guardados en el teléfono no se pudieron leer. '
    'Guardamos una copia del archivo para no perder nada y la app empezó con '
    'la lista de borradores vacía. Los reportes que ya estaban en la cola de '
    'envío siguen ahí y se enviarán igual.\n\n'
    'Si te falta algún borrador, no desinstales la app y avisá a tu '
    'supervisor.';

/// Muestra el aviso. Se cierra con «Entendido».
Future<void> showDraftsRecoveryDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text(kDraftsRecoveryTitle),
      content: const SingleChildScrollView(child: Text(kDraftsRecoveryMessage)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Entendido'),
        ),
      ],
    ),
  );
}
