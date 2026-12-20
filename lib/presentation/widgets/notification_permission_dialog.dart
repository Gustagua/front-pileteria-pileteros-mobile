// lib/presentation/widgets/notification_permission_dialog.dart
//
// Explicación previa al permiso de notificaciones: se muestra una sola vez,
// antes del diálogo del sistema (sync-mobile.md §5.11).

import 'package:flutter/material.dart';

const String kNotificationPermissionTitle = 'Avisos del envío';
const String kNotificationPermissionMessage =
    'Mientras se envían tus reportes y fotos, la app muestra un aviso fijo '
    'con el avance. Así podés usar otras apps sin que se corte el envío.\n\n'
    'Si no lo permitís, los reportes se envían igual, pero no vas a ver el '
    'avance cuando salgas de la app. Podés cambiarlo cuando quieras desde los '
    'ajustes del teléfono.';
const String kNotificationPermissionAccept = 'Continuar';
const String kNotificationPermissionDecline = 'Ahora no';

/// Muestra la explicación. Devuelve true si el piletero toca «Continuar».
Future<bool> showNotificationPermissionExplanation(BuildContext context) async {
  final accepted = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      final onSurface = Theme.of(dialogContext).colorScheme.onSurface;
      return AlertDialog(
        title: const Text(kNotificationPermissionTitle),
        content: const SingleChildScrollView(
          child: Text(kNotificationPermissionMessage),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: onSurface),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text(kNotificationPermissionDecline),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: onSurface),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text(
              kNotificationPermissionAccept,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    },
  );
  return accepted ?? false;
}
