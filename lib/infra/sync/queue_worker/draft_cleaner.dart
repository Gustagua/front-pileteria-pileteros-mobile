// lib/infra/sync/queue_worker/draft_cleaner.dart
//
// Limpieza de drafts después de subida exitosa.

import 'package:hive/hive.dart';

import '../../storage/adapters/adapters.dart';

/// Limpia drafts después de una subida exitosa.
class DraftCleaner {
  /// Elimina el draft asociado a un localId.
  ///
  /// Busca en todas las claves porque el draft puede estar
  /// guardado con una clave compuesta (piscinaId_fecha).
  static Future<bool> deleteDraft({
    required String localId,
    required Box<ReportDraftModel> draftsBox,
  }) async {
    try {
      final keysToDelete = <dynamic>[];

      for (final key in draftsBox.keys) {
        final draft = draftsBox.get(key);
        if (draft?.localId == localId) {
          keysToDelete.add(key);
        }
      }

      for (final key in keysToDelete) {
        await draftsBox.delete(key);
        // ignore: avoid_print
        print('[DraftCleaner] Draft eliminado: $key (localId: $localId)');
      }

      return keysToDelete.isNotEmpty;
    } catch (e) {
      // No es crítico, el cleanup task lo limpiará después
      // ignore: avoid_print
      print('[DraftCleaner] Error eliminando draft: $e');
      return false;
    }
  }

  /// Elimina múltiples drafts por sus localIds.
  static Future<int> deleteMultiple({
    required List<String> localIds,
    required Box<ReportDraftModel> draftsBox,
  }) async {
    var deletedCount = 0;

    for (final localId in localIds) {
      final deleted = await deleteDraft(
        localId: localId,
        draftsBox: draftsBox,
      );
      if (deleted) deletedCount++;
    }

    return deletedCount;
  }

  /// Elimina todos los drafts con status 'submitted'.
  static Future<int> deleteAllSubmitted({
    required Box<ReportDraftModel> draftsBox,
  }) async {
    final keysToDelete = <dynamic>[];

    for (final key in draftsBox.keys) {
      final draft = draftsBox.get(key);
      if (draft?.status == DraftStatus.submitted) {
        keysToDelete.add(key);
      }
    }

    for (final key in keysToDelete) {
      await draftsBox.delete(key);
    }

    return keysToDelete.length;
  }
}
