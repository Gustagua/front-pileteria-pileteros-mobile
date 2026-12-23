// lib/infra/sync/jobs/report_housekeeping_task.dart
//
// Lo que el ciclo del motor hace después de subir con los reportes y sus fotos
// (SYNC-26, mobile#42). Corre como [SyncCycleTask], con los mismos
// disparadores que la subida, y hace estos pasos **en este orden**:
//
// 1. Deja constancia de los reportes que el servidor confirmó con todas sus
//    fotos (`ReportMarkers.markConfirmed`). Va primero: después de purgar ya no
//    hay de dónde saber que el reporte llegó.
// 2. Barre las fotos del teléfono (`PhotoFileSweeper`): las que el servidor
//    informó vinculadas hace más de 72 h, aunque las nombre el borrador de un
//    reporte ya enviado (T-25, mobile#152).
// 3. Resuelve las fotos que quedaron en el teléfono sin que se sepa si llegaron
//    (`StuckPhotoSweeper`): se le pregunta al servidor.
// 4. Purga los trabajos hechos hace más de 7 días (más que el plazo de las 72 h
//    del barrido, que necesita el trabajo `done` para saber qué archivo es),
//    salvo los que todavía tengan su archivo en el teléfono.
// 5. Limpia los borradores viejos cuyo reporte ya llegó (o se descartó): antes
//    lo hacía una tarea de fondo en otro proceso (D-03); ahora, acá.
//
// Cada paso se aísla: que falle uno no impide los demás ni corta el ciclo.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../photo_cleanup/photo_file_sweeper.dart';
import '../photo_cleanup/stuck_photo_sweeper.dart';
import 'report_reconciler.dart';

/// Cuánto se tarda como mínimo entre dos limpiezas disparadas por el ciclo
/// (salvo que el piletero pida sincronizar o inicie sesión).
const reportHousekeepingMinInterval = Duration(minutes: 15);

/// Cuánto se conserva un trabajo hecho antes de purgarlo. Tiene que ser mayor
/// que `kPhotoGracePeriod` (72 h).
const reportJobRetention = Duration(days: 7);

final class ReportHousekeepingTask implements SyncCycleTask {
  ReportHousekeepingTask({
    required ReportReconciler reconciler,
    required PhotoFileSweeper sweeper,
    required JobStore store,
    StuckPhotoSweeper? stuckSweeper,
    Future<int> Function()? cleanupDrafts,
    SyncClock clock = const SystemClock(),
    LoggerPort logger = const NullLogger(),
    this.minInterval = reportHousekeepingMinInterval,
    this.retention = reportJobRetention,
  }) : assert(
         retention > kPhotoGracePeriod,
         'purgar antes del plazo del barrido deja fotos sin dueño',
       ),
       _reconciler = reconciler,
       _sweeper = sweeper,
       _store = store,
       _stuckSweeper = stuckSweeper,
       _cleanupDrafts = cleanupDrafts,
       _clock = clock,
       _logger = logger;

  final ReportReconciler _reconciler;
  final PhotoFileSweeper _sweeper;
  final JobStore _store;
  final StuckPhotoSweeper? _stuckSweeper;
  final Future<int> Function()? _cleanupDrafts;
  final SyncClock _clock;
  final LoggerPort _logger;
  final Duration minInterval;
  final Duration retention;

  DateTime? _lastRunAt;

  @override
  Future<void> run(SyncCycleContext context) async {
    final now = _clock.now();
    final last = _lastRunAt;
    if (!context.isUrgent && last != null && now.difference(last) < minInterval) {
      return;
    }
    _lastRunAt = now;

    await _step('confirmed', () => _reconciler.recordConfirmed());
    await _step('sweep', () => _sweeper.sweep(ownerId: context.ownerId));
    final stuck = _stuckSweeper;
    if (stuck != null) {
      await _step('stuck', () => stuck.sweep(ownerId: context.ownerId));
    }
    // Si no se puede saber qué trabajos tienen archivo, este paso falla entero:
    // no se purga nada.
    await _step(
      'purge',
      () async => _store.purgeDone(
        before: now.subtract(retention),
        keep: await _sweeper.jobsHoldingFiles(),
      ),
    );
    final cleanup = _cleanupDrafts;
    if (cleanup != null) await _step('drafts', cleanup);
  }

  Future<void> _step(String name, Future<Object?> Function() action) async {
    try {
      await action();
    } on Object catch (error, stackTrace) {
      _logger.error(
        'Limpieza de reportes: falló un paso',
        exception: error,
        stackTrace: stackTrace,
        ctx: {'event': 'report_housekeeping_failed', 'step': name},
      );
    }
  }
}
