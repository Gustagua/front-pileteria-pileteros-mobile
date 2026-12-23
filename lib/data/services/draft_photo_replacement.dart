// lib/data/services/draft_photo_replacement.dart
//
// «Sacar de nuevo» (mobile#147): el borrador del reporte pasa a nombrar la foto
// nueva en el lugar de la vieja. Con eso el detalle, el exportador y la
// reconciliación ven la foto que de verdad se va a enviar, y la limpieza puede
// borrar la vieja cuando el servidor confirma el reemplazo.

import 'package:hive_ce/hive.dart';

import '../../infra/storage/adapters/report_draft_model.dart';

/// Cambia en el borrador [reportLocalId] la foto [oldRelativePath] por
/// [newPath] (la ruta absoluta de la foto nueva), en el mismo lugar. No hace
/// nada si no hay borrador o no la nombra.
///
/// Los borradores guardan rutas absolutas (en iOS pueden ser de un contenedor
/// anterior), así que la vieja se reconoce por su final relativo.
Future<void> replaceDraftPhoto({
  required Box<ReportDraftModel> drafts,
  required String reportLocalId,
  required String oldRelativePath,
  required String newPath,
}) async {
  final draft = drafts.get(reportLocalId);
  if (draft == null) return;

  bool isOld(String path) {
    final normalized = path.replaceAll(r'\', '/');
    return normalized == oldRelativePath ||
        normalized.endsWith('/$oldRelativePath');
  }

  if (!draft.fotosPaths.any(isOld)) return;
  await drafts.put(
    reportLocalId,
    draft.copyWith(
      fotosPaths: [
        for (final path in draft.fotosPaths) isOld(path) ? newPath : path,
      ],
    ),
  );
}
