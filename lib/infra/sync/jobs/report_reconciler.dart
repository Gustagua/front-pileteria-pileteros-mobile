// lib/infra/sync/jobs/report_reconciler.dart
//
// Reconciliación de los borradores con el almacén del motor (SYNC-26,
// mobile#42; D-12 y T-09 de sync-mobile.md §5.4; decisión del orquestador del
// 21/12/2026, P2).
//
// Hive no tiene transacciones: pasar un reporte del borrador a la cola son dos
// escrituras. El orden es **primero se guardan los trabajos y después se marca
// el borrador como enviado** (`enqueueThenMarkComplete`). Si la app muere en el
// medio, o si el box del almacén se daña y se aparta, los dos lados quedan
// distintos. Al arrancar se comparan por los ids, que salen del borrador:
//
// 1. Hay trabajo del reporte y el borrador no está marcado: se completa la
//    marca. El reporte salía igual; solo faltaba la marca.
// 2. El borrador está marcado, el trabajo falta y **este usuario lo encoló**
//    (`report_enqueued_<id>`), sin que el servidor lo haya confirmado
//    (`report_<id>`) ni que el piletero lo haya descartado
//    (`report_discarded_<id>`): se vuelve a encolar desde el borrador. Como los
//    ids salen del borrador, no se duplica nada: el servidor responde «ya
//    estaba» y, si una foto ya llegó, «ya subida».

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../../storage/adapters/report_draft_model.dart';
import 'report_job_enqueuer.dart';
import 'report_markers.dart';

/// Lo que hizo una reconciliación.
final class ReportReconciliation {
  const ReportReconciliation({
    this.markedComplete = 0,
    this.requeued = 0,
    this.failed = 0,
  });

  /// Borradores a los que se les completó la marca de enviado.
  final int markedComplete;

  /// Reportes que se volvieron a encolar desde su borrador.
  final int requeued;

  /// Reportes que había que reparar y no se pudo.
  final int failed;

  @override
  String toString() =>
      'ReportReconciliation(marcados=$markedComplete, '
      'reencolados=$requeued, fallaron=$failed)';
}

final class ReportReconciler {
  ReportReconciler({
    required Iterable<ReportDraftModel> Function() drafts,
    required Future<void> Function(String reportLocalId) markDraftComplete,
    required JobStore store,
    required ReportJobEnqueuer enqueuer,
    required ReportMarkers markers,
    LoggerPort logger = const NullLogger(),
  }) : _drafts = drafts,
       _markDraftComplete = markDraftComplete,
       _store = store,
       _enqueuer = enqueuer,
       _markers = markers,
       _logger = logger;

  final Iterable<ReportDraftModel> Function() _drafts;
  final Future<void> Function(String reportLocalId) _markDraftComplete;
  final JobStore _store;
  final ReportJobEnqueuer _enqueuer;
  final ReportMarkers _markers;
  final LoggerPort _logger;

  /// Compara los borradores con el almacén y repara lo que falte, solo para los
  /// reportes de [ownerId] (el usuario de la sesión). Nunca lanza: cada reporte
  /// se repara por separado y un fallo queda en el log y en la cuenta.
  Future<ReportReconciliation> reconcile({required String ownerId}) async {
    var markedComplete = 0;
    var requeued = 0;
    var failed = 0;

    final List<ReportDraftModel> drafts;
    try {
      drafts = _drafts().toList();
    } on Object catch (error) {
      _logger.warn(
        'Reconciliación: no se pudieron leer los borradores',
        ctx: {'event': 'report_reconcile_drafts_failed', 'error': '$error'},
      );
      return const ReportReconciliation(failed: 1);
    }

    for (final draft in drafts) {
      final id = draft.localId;
      try {
        final job = await _store.get(id);
        if (job != null) {
          if (job.type == JobType.report &&
              job.ownerId == ownerId &&
              draft.status != DraftStatus.complete) {
            await _markDraftComplete(id);
            markedComplete++;
            _logger.info(
              'Reconciliación: borrador marcado como enviado',
              ctx: {'event': 'report_reconcile_marked', 'reporteId': id},
            );
          }
          continue;
        }

        // Sin trabajo: solo se repara un envío que este usuario encoló.
        if (draft.status != DraftStatus.complete) continue;
        if (_markers.enqueuedBy(id) != ownerId) continue;
        if (_markers.isConfirmed(id) || _markers.isDiscarded(id)) continue;

        // Reparar un envío perdido nunca se frena por una foto cuyo archivo ya no
        // está: el reporte sale y la foto queda inválida y visible.
        final result = await _enqueuer.enqueue(
          draft,
          ownerId: ownerId,
          requireFiles: false,
        );
        if (result.isSuccess) {
          requeued++;
          _logger.warn(
            'Reconciliación: reporte vuelto a encolar desde su borrador',
            ctx: {'event': 'report_reconcile_requeued', 'reporteId': id},
          );
        } else {
          failed++;
        }
      } on Object catch (error) {
        failed++;
        _logger.error(
          'Reconciliación: no se pudo reparar un reporte',
          ctx: {
            'event': 'report_reconcile_failed',
            'reporteId': id,
            'error': '$error',
          },
        );
      }
    }

    return ReportReconciliation(
      markedComplete: markedComplete,
      requeued: requeued,
      failed: failed,
    );
  }

  /// Deja constancia (`report_<id>`) de los reportes que el servidor confirmó
  /// con todas sus fotos: el trabajo del reporte y el de cada foto están
  /// `done`. Mira los de **todos** los usuarios del teléfono, porque la purga
  /// que viene después también es de todos. Devuelve cuántas marcas escribió.
  ///
  /// Tiene que correr **antes** de purgar los trabajos hechos: después ya no hay
  /// de dónde saber que el reporte llegó.
  Future<int> recordConfirmed() async {
    var written = 0;
    final done = await _store.list(state: JobState.done);
    for (final job in done) {
      if (job.type != JobType.report || _markers.isConfirmed(job.id)) continue;
      final group = await _store.list(group: job.group ?? job.id);
      if (group.any((j) => j.state != JobState.done)) continue;
      await _markers.markConfirmed(
        job.id,
        job.result?['reporte_id']?.toString() ?? '',
      );
      written++;
    }
    return written;
  }
}
