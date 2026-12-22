// lib/presentation/widgets/background_upload_notice_dialog.dart
//
// Aviso al piletero de que la app apagó sola la subida en segundo plano y
// volvió a «sin segundo plano» (decisión de Cristian, 21/12/2026, mobile#90).
// Misma forma que `sync_store_notice_dialog.dart`.

import 'package:flutter/material.dart';

import '../../infra/sync/foreground/background_upload_preference.dart';
import '../features/settings/background_upload_texts.dart';

/// Muestra el aviso por [reason].
Future<void> showBackgroundUploadNoticeDialog(
  BuildContext context,
  BackgroundUploadFailure reason,
) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      // Con texto grande o pantalla chica todo el diálogo scrollea: el botón
      // siempre se alcanza.
      scrollable: true,
      title: const Text(kBackgroundUploadNoticeTitle),
      content: Text(backgroundUploadNoticeMessage(reason)),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(dialogContext).colorScheme.onSurface,
          ),
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text(
            kBackgroundUploadNoticeButton,
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// Muestra el aviso pendiente de [preference], si lo hay. Se lee una vez (la
/// marca se borra al leerla).
Future<void> showPendingBackgroundUploadNotice(
  BuildContext context,
  BackgroundUploadPreference preference,
) async {
  final BackgroundUploadFailure? reason;
  try {
    reason = await preference.takePendingNotice();
  } on Object {
    return; // sin aviso: la preferencia ya quedó en «sin segundo plano»
  }
  if (reason == null || !context.mounted) return;
  await showBackgroundUploadNoticeDialog(context, reason);
}
