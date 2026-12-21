// lib/infra/sync/draft_cleanup.dart
//
// Limpieza de borradores antiguos (D-12): un borrador `complete` solo se borra
// si su reporte ya llegó al servidor. Nada se borra del teléfono hasta que el
// servidor confirma.

import 'package:hive/hive.dart';

import '../logging/logger_port.dart';
import '../storage/adapters/report_draft_model.dart';
import '../storage/hive_config.dart';
import '../storage/safe_box_opener.dart';
import 'queue/models/report_queue_item.dart';
import 'queue/queue_status.dart';

/// Días a partir de los cuales un borrador sin trabajo pendiente se limpia.
const int kDraftCleanupMaxAgeDays = 7;

/// Abre el box de borradores para la limpieza SIN la recuperación automática
/// de Hive: ante un archivo dañado esa recuperación lo trunca sin apartarlo ni
/// avisar (D-20). Si no abre, lanza y la tarea termina sin tocar el archivo; la
/// app lo aparta y avisa al usuario en el próximo arranque.
Future<Box<ReportDraftModel>> openDraftsBoxForCleanup() {
  return openBoxGuarded<ReportDraftModel>(
    HiveBoxes.drafts,
    crashRecovery: false,
  );
}

/// Indica si el reporte del borrador [localId] ya fue confirmado por el
/// servidor.
///
/// - Si hay un ítem de cola para el reporte, solo cuenta `completed`.
/// - Si no hay ítem (la cola descarta los completados), cuenta el mapeo
///   `report_<localId>` que escribe el procesador al confirmar el servidor.
///   Un borrador sin ítem y sin mapeo nunca se encoló bien: se conserva.
bool isReportConfirmedByServer({
  required String localId,
  required Iterable<ReportQueueItem> queueItems,
  required Box<dynamic>? mappingsBox,
}) {
  var hasQueueItem = false;
  for (final item in queueItems) {
    if (item.reporteLocalId != localId) continue;
    hasQueueItem = true;
    if (item.status == QueueStatus.completed) return true;
  }
  if (hasQueueItem) return false;
  return mappingsBox?.containsKey('report_$localId') ?? false;
}

/// Borra los borradores de más de [maxAgeDays] días: los `empty` siempre y los
/// `complete` solo si su reporte está confirmado por el servidor.
///
/// [isSettled] (opcional) dice que un reporte ya no tiene nada que enviar aunque
/// el servidor no lo haya confirmado: el piletero lo descartó (SYNC-26, mobile#42).
///
/// Devuelve cuántos borró.
Future<int> cleanupOldDrafts({
  required Box<ReportDraftModel> draftsBox,
  required Box<ReportQueueItem> queueBox,
  required Box<dynamic>? mappingsBox,
  required LoggerPort logger,
  bool Function(String localId)? isSettled,
  DateTime? now,
  int maxAgeDays = kDraftCleanupMaxAgeDays,
}) async {
  final reference = now ?? DateTime.now();
  final keysToDelete = <dynamic>[];
  var keptPending = 0;

  for (final key in draftsBox.keys) {
    final draft = draftsBox.get(key);
    if (draft == null) continue;

    final isOld = reference.difference(draft.createdAt).inDays > maxAgeDays;
    if (!isOld) continue;

    if (draft.status == DraftStatus.complete) {
      final confirmed = isReportConfirmedByServer(
        localId: draft.localId,
        queueItems: queueBox.values,
        mappingsBox: mappingsBox,
      );
      if (confirmed || (isSettled?.call(draft.localId) ?? false)) {
        keysToDelete.add(key);
      } else {
        keptPending++;
      }
    } else if (draft.status == DraftStatus.empty) {
      keysToDelete.add(key);
    }
  }

  for (final key in keysToDelete) {
    await draftsBox.delete(key);
  }

  if (keptPending > 0) {
    logger.warn(
      'Draft cleanup kept drafts with unconfirmed reports',
      ctx: {'event': 'draft_cleanup_kept_pending', 'kept_count': keptPending},
    );
  }
  return keysToDelete.length;
}
