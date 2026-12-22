// lib/data/repositories/job_queue_repository.dart
//
// La cola de reportes sobre el motor nuevo (SYNC-26, mobile#42). Reemplaza a
// `QueueRepositoryImpl`, que leía y escribía `report_queue_modular_box` (la cola
// vieja, que deja de escribirse). Mantiene la interfaz [QueueRepository] para
// que Ajustes, el banner de envío, el exportador de reportes fallidos y el
// borrado de reportes sigan funcionando sin cambios.
//
// Un «ítem de la cola» es un **reporte con sus fotos**: el trabajo del reporte
// y los trabajos de sus fotos (mismo `group`). Su estado combina los de todos:
//
// | Trabajos del reporte | Estado |
// |---|---|
// | alguno `invalid` | `failed` (hay algo que el servidor no acepta: «Reintentar» o descartar) |
// | todos `done` | `completed` |
// | alguno `inFlight` | `uploading` |
// | el resto (incluye lo que espera su próximo intento) | `pending` |
//
// Sin plataforma ni ServiceLocator: se prueba en un test normal.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:hive_ce/hive.dart';
import 'package:sync_engine/sync_engine.dart';

import '../../domain/core/result.dart';
import '../../domain/repositories/queue_repository.dart';
import '../../infra/storage/adapters/report_draft_model.dart';
import '../../infra/sync/jobs/report_job_enqueuer.dart';
import '../../infra/sync/jobs/report_markers.dart';

/// Aviso cuando el reporte se está enviando justo ahora y no se puede cancelar.
const String reportBeingSentMessage =
    'El reporte se está enviando en este momento. Esperá unos segundos y '
    'probá de nuevo.';

class JobQueueRepository implements QueueRepository {
  JobQueueRepository({
    required Box<ReportDraftModel> draftsBox,
    required ReportJobEnqueuer enqueuer,
    required ReportMarkers markers,
    required JobStore? Function() jobStore,
    required String? Function() currentUserId,
    SyncEngine? Function()? engine,
    LoggerPort? logger,
  }) : _draftsBox = draftsBox,
       _enqueuer = enqueuer,
       _markers = markers,
       _jobStore = jobStore,
       _currentUserId = currentUserId,
       _engine = engine,
       _logger = logger ?? const NullLogger();

  final Box<ReportDraftModel> _draftsBox;
  final ReportJobEnqueuer _enqueuer;
  final ReportMarkers _markers;

  /// Se lee en cada llamada: el motor puede no haber arrancado todavía.
  final JobStore? Function() _jobStore;
  final String? Function() _currentUserId;
  final SyncEngine? Function()? _engine;
  final LoggerPort _logger;

  final _queueController = StreamController<List<QueueItem>>.broadcast();
  final _completedController = StreamController<QueueItem>.broadcast();

  // ══════════════════════════════════════════════════════════════════════════
  // CONSULTAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async {
    try {
      return Result.success(await _items());
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<List<QueueItem>, Failure>> getPendingItems() async {
    try {
      final items = await _items();
      return Result.success([
        for (final item in items)
          if (item.status == QueueItemStatus.pending) item,
      ]);
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
    String reporteId,
  ) async {
    try {
      final store = _jobStore();
      if (store == null) return const Result.success(null);
      final report = await store.get(reporteId);
      if (report == null || report.type != JobType.report) {
        return const Result.success(null);
      }
      final photos = await store.list(group: reporteId, lane: JobLane.photos);
      return Result.success(_toItem(report, photos));
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  @override
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats() async {
    try {
      final stats = <QueueItemStatus, int>{
        QueueItemStatus.pending: 0,
        QueueItemStatus.uploading: 0,
        QueueItemStatus.failed: 0,
        QueueItemStatus.completed: 0,
      };
      for (final item in await _items()) {
        stats[item.status] = (stats[item.status] ?? 0) + 1;
      }
      return Result.success(stats);
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // OPERACIONES
  // ══════════════════════════════════════════════════════════════════════════

  /// Encola el reporte [reporteId] y sus fotos en el motor, a nombre del
  /// usuario de la sesión. **No marca el borrador**: eso lo hace quien llama,
  /// después de que esto salió bien (`enqueueThenMarkComplete`, D-12).
  @override
  Future<Result<QueueItem, Failure>> enqueue(
    String reporteId, {
    Set<String> withoutPhotos = const {},
  }) async {
    try {
      final owner = _currentUserId();
      if (owner == null || owner.isEmpty) {
        return const Result.failure(
          UnexpectedFailure(message: reportWithoutSessionMessage),
        );
      }

      // Forzar lectura fresca desde disco.
      await _draftsBox.flush();
      final draft = _draftsBox.get(reporteId);
      if (draft == null) {
        return Result.failure(
          NotFoundFailure(message: 'Draft no encontrado: $reporteId'),
        );
      }

      // Nunca se envía nada a nombre de otro usuario (mobile#102): un borrador
      // con dueño distinto del de la sesión se trata como si no existiera.
      if (draft.ownerId != null && draft.ownerId != owner) {
        _logger.warn(
          'Se pidió enviar un borrador de otro usuario',
          ctx: {'event': 'report_enqueue_not_owner', 'reporteId': reporteId},
        );
        return Result.failure(
          NotFoundFailure(message: 'Draft no encontrado: $reporteId'),
        );
      }

      final result = await _enqueuer.enqueue(
        draft,
        ownerId: owner,
        withoutPhotos: withoutPhotos,
      );
      if (result.isFailure) return Result.failure(result.error);

      // La marca va DESPUÉS de guardar los trabajos. Si falla, el reporte ya
      // está encolado y sale igual: lo único que se pierde es poder repararlo
      // si el almacén se daña.
      try {
        await _markers.markEnqueued(reporteId, owner);
      } on Object catch (e) {
        _logger.warn(
          'No se pudo dejar la marca de reporte encolado',
          ctx: {
            'event': 'report_enqueued_marker_failed',
            'reporteId': reporteId,
            'error': e.toString(),
          },
        );
      }

      unawaited(_notify());
      final item = await getQueueItemByReporte(reporteId);
      final queued = item.isSuccess ? item.value : null;
      if (queued == null) {
        return const Result.failure(
          UnexpectedFailure(message: reportNotQueuedMessage),
        );
      }
      return Result.success(queued);
    } on Object catch (e) {
      _logger.error(
        'Failed to enqueue report',
        ctx: {'reporteId': reporteId, 'error': e.toString()},
      );
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// «Reintentar»: vuelve a la cola lo que el servidor rechazó del reporte y de
  /// sus fotos, y pide un ciclo ya.
  @override
  Future<Result<void, Failure>> retry(String queueItemId) async {
    try {
      final store = _jobStore();
      final report = await store?.get(queueItemId);
      if (store == null || report == null || report.type != JobType.report) {
        return const Result.failure(
          NotFoundFailure(message: 'Item no encontrado'),
        );
      }
      final owner = _currentUserId();
      final engine = _engine?.call();
      for (final job in await store.list(group: queueItemId)) {
        if (job.state != JobState.invalid) continue;
        if (owner != null && job.ownerId != owner) continue;
        if (engine != null) {
          await engine.requeue(job.id);
        } else {
          await store.requeue(job.id);
        }
      }
      if (engine != null) unawaited(_syncNow(engine));
      unawaited(_notify());
      _logger.info(
        'Reporte vuelto a la cola por el piletero',
        ctx: {'event': 'report_retry', 'reporteId': queueItemId},
      );
      return const Result.success(null);
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// Descarta el reporte con sus fotos (lo que depende de él). No se puede si
  /// alguno de sus trabajos se está enviando justo ahora.
  @override
  Future<Result<void, Failure>> cancel(String queueItemId) async {
    try {
      final store = _jobStore();
      final report = await store?.get(queueItemId);
      if (store == null || report == null || report.type != JobType.report) {
        return const Result.failure(
          NotFoundFailure(message: 'Item no encontrado'),
        );
      }
      try {
        await store.discard(queueItemId);
      } on SyncStoreError {
        return const Result.failure(
          ValidationFailure(message: reportBeingSentMessage),
        );
      }
      unawaited(_notify());
      _logger.info(
        'Reporte descartado por el piletero',
        ctx: {'event': 'report_cancelled', 'reporteId': queueItemId},
      );
      return const Result.success(null);
    } on Object catch (e) {
      return Result.failure(UnexpectedFailure(message: e.toString()));
    }
  }

  /// No hace nada: los trabajos hechos se purgan solos pasados 7 días (el
  /// barrido de fotos los necesita para saber qué archivo borrar). Devuelve 0.
  @override
  Future<Result<int, Failure>> clearCompleted() async =>
      const Result.success(0);

  /// No hace nada: el almacén del motor vive en el proceso principal y no hay
  /// otro proceso que lo escriba (ya no hay tarea de fondo).
  @override
  Future<Result<void, Failure>> refreshFromDisk() async =>
      const Result.success(null);

  // ══════════════════════════════════════════════════════════════════════════
  // STREAMS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Stream<List<QueueItem>> watchQueue() => _queueController.stream;

  @override
  Stream<QueueItem> watchCompleted() => _completedController.stream;

  // ══════════════════════════════════════════════════════════════════════════
  // INTERNOS
  // ══════════════════════════════════════════════════════════════════════════

  Future<void> _syncNow(SyncEngine engine) async {
    try {
      await engine.syncNow();
    } on Object catch (e) {
      _logger.warn(
        'No se pudo pedir un ciclo del motor',
        ctx: {'event': 'report_retry_sync_failed', 'error': e.toString()},
      );
    }
  }

  Future<void> _notify() async {
    if (!_queueController.hasListener) return;
    try {
      _queueController.add(await _items());
    } on Object catch (_) {
      // El aviso a quien mira es accesorio: no rompe lo que ya se hizo.
    }
  }

  /// Los reportes del usuario de la sesión, del más viejo al más nuevo. Sin
  /// usuario conocido se muestran todos.
  Future<List<QueueItem>> _items() async {
    final store = _jobStore();
    if (store == null) return const [];
    final jobs = await store.list(ownerId: _currentUserId());
    final photosByReport = <String, List<SyncJob>>{};
    for (final job in jobs) {
      if (job.type != JobType.photo) continue;
      final group = job.group;
      if (group != null) (photosByReport[group] ??= []).add(job);
    }
    return [
      for (final job in jobs)
        if (job.type == JobType.report)
          _toItem(job, photosByReport[job.group ?? job.id] ?? const []),
    ];
  }

  QueueItem _toItem(SyncJob report, List<SyncJob> photos) {
    final all = [report, ...photos];
    final invalid = [
      for (final job in all)
        if (job.state == JobState.invalid) job,
    ];

    final QueueItemStatus status;
    if (invalid.isNotEmpty) {
      status = QueueItemStatus.failed;
    } else if (all.every((job) => job.state == JobState.done)) {
      status = QueueItemStatus.completed;
    } else if (all.any((job) => job.state == JobState.inFlight)) {
      status = QueueItemStatus.uploading;
    } else {
      status = QueueItemStatus.pending;
    }

    // El motivo que ve el piletero: el del trabajo que el servidor rechazó o,
    // si no hay, el del último intento que falló.
    final withError = [
      ...invalid,
      for (final job in all)
        if (job.state != JobState.invalid && job.lastError != null) job,
    ];
    final error = withError.isEmpty ? null : withError.first.lastError;
    final errorMessage = error == null
        ? null
        : (error.message.isEmpty ? error.code : error.message);

    DateTime? lastAttemptAt;
    for (final job in all) {
      for (final at in [job.inFlightSince, job.finishedAt]) {
        if (at != null && (lastAttemptAt == null || at.isAfter(lastAttemptAt))) {
          lastAttemptAt = at;
        }
      }
    }

    return QueueItem(
      id: report.id,
      reporteId: report.id,
      status: status,
      createdAt: report.createdAt,
      lastAttemptAt: lastAttemptAt,
      attemptCount: all.fold<int>(
        0,
        (max, job) => job.attempts > max ? job.attempts : max,
      ),
      errorMessage: errorMessage,
    );
  }
}
