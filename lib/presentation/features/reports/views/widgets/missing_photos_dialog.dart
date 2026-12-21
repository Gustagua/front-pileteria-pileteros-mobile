// lib/presentation/features/reports/views/widgets/missing_photos_dialog.dart
//
// Qué hacer con las fotos del reporte que ya no están en el teléfono al enviar
// (SYNC-26, mobile#42). Decisión del orquestador, 21/12/2026, por «Foto
// dañada» y «Rep. y fotos» de Cristian: el piletero elige «Volver a sacarla» o
// «Enviar sin esa foto», con la constancia «1 foto no se pudo enviar» para el
// supervisor. Nunca en silencio.

import 'package:flutter/material.dart';

/// Lo que el piletero eligió.
enum MissingPhotosChoice {
  /// Quitar la foto del reporte para sacar otra.
  retake,

  /// Enviar el reporte sin esa foto, con constancia.
  sendWithout,
}

String missingPhotosTitle(int count) =>
    count == 1 ? 'Falta una foto' : 'Faltan $count fotos';

String missingPhotosMessage(int count) => count == 1
    ? 'Una de las fotos del reporte ya no está en el teléfono. Podés volver a '
          'sacarla o enviar el reporte sin esa foto: el supervisor va a ver '
          '«1 foto no se pudo enviar». Tu borrador sigue guardado.'
    : '$count de las fotos del reporte ya no están en el teléfono. Podés volver '
          'a sacarlas o enviar el reporte sin esas fotos: el supervisor va a '
          'ver «$count fotos no se pudieron enviar». Tu borrador sigue '
          'guardado.';

String missingPhotosRetakeLabel(int count) =>
    count == 1 ? 'Volver a sacarla' : 'Volver a sacarlas';

String missingPhotosSendWithoutLabel(int count) =>
    count == 1 ? 'Enviar sin esa foto' : 'Enviar sin esas fotos';

/// Pregunta qué hacer con [count] fotos sin archivo. `null` si el piletero cierra
/// el aviso sin elegir: el reporte no se envía y el borrador queda como está.
Future<MissingPhotosChoice?> showMissingPhotosDialog(
  BuildContext context, {
  required int count,
}) {
  return showDialog<MissingPhotosChoice>(
    context: context,
    builder: (dialogContext) {
      // El color primario sobre la superficie del diálogo no llega a 4,5:1 en
      // el tema claro: se usa el color de texto de la superficie.
      final style = TextButton.styleFrom(
        foregroundColor: Theme.of(dialogContext).colorScheme.onSurface,
      );
      return AlertDialog(
        scrollable: true,
        title: Text(missingPhotosTitle(count)),
        content: Text(missingPhotosMessage(count)),
        actions: [
          TextButton(
            style: style,
            onPressed: () =>
                Navigator.of(dialogContext).pop(MissingPhotosChoice.retake),
            child: Text(missingPhotosRetakeLabel(count)),
          ),
          TextButton(
            style: style,
            onPressed: () => Navigator.of(dialogContext)
                .pop(MissingPhotosChoice.sendWithout),
            child: Text(
              missingPhotosSendWithoutLabel(count),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      );
    },
  );
}
