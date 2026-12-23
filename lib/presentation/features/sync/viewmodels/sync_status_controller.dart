// lib/presentation/features/sync/viewmodels/sync_status_controller.dart
//
// Une los avisos del motor (SyncProgressPort) con la cola (JobStore) y las
// acciones del piletero (SyncActions) para la pantalla «Sincronización» y el
// indicador global (SYNC-32). Una instancia sirve a los dos.
//
// Reglas:
// - Cada aviso del motor actualiza el indicador al instante y vuelve a leer la
//   cola; una lectura vieja nunca pisa a una más nueva.
// - Las acciones se ejecutan de a una, en el orden en que se pidieron: dos
//   seguidas antes de que termine la primera no se pisan ni se pierden.
// - Una acción en curso sobre un trabajo ignora el segundo toque (doble clic).
//   Pase lo que pase (incluso una excepción), el control vuelve a habilitarse.
// - Nunca se propaga una excepción cruda a la pantalla: cada acción devuelve un
//   [SyncActionOutcome].

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync_actions.dart';
import '../sync_overview.dart';
import '../sync_texts.dart';

/// Cómo terminó una acción del piletero.
enum SyncActionOutcome {
  /// Se hizo.
  done,

  /// Se descartó la foto sacada de nuevo, pero la original ya había llegado y
  /// sigue en el reporte.
  doneOriginalStays,

  /// No se hizo y hay que avisarlo.
  failed,

  /// Ya había una igual en curso, o el piletero la canceló: no se avisa nada.
  ignored,
}

enum SyncLoadStatus { loading, ready, failed }

class SyncStatusController extends ChangeNotifier {
  SyncStatusController({
    required JobStore store,
    required SyncProgressPort progress,
    required SyncActions actions,
    required String ownerId,
    String? Function(SyncGroupKind kind, List<SyncJob> jobs)? groupTitle,
    this.retiredReason,
    Stream<void>? catalogChanges,
  }) : _catalogChanges = catalogChanges,
       _store = store,
       _progressPort = progress,
       _actions = actions,
       _ownerId = ownerId,
       _groupTitle = groupTitle,
       _progress = progress.latest ?? const SyncProgress(),
       _hasProgress = progress.latest != null;

  final JobStore _store;
  final SyncProgressPort _progressPort;
  final SyncActions _actions;
  final String _ownerId;
  final String? Function(SyncGroupKind kind, List<SyncJob> jobs)? _groupTitle;

  StreamSubscription<SyncProgress>? _sub;

  /// El motivo de un envío que el servidor rechazó por algo «dado de baja»
  /// (mobile#146), o `null` si es por otra cosa.
  final String? Function(SyncJob job)? retiredReason;
  final Stream<void>? _catalogChanges;
  StreamSubscription<void>? _catalogSub;
  SyncProgress _progress;
  bool _hasProgress;
  List<SyncJob> _jobs = const [];
  SyncOverview? _overview;
  SyncLoadStatus _status = SyncLoadStatus.loading;
  bool _staleList = false;
  bool _started = false;
  bool _disposed = false;
  int _loadToken = 0;
  Future<void> _actionTail = Future.value();
  final Set<String> _busy = {};
  bool _syncingNow = false;

  SyncLoadStatus get status => _status;

  /// Lo calculado de la cola, o `null` hasta la primera lectura (o si falló).
  SyncOverview? get overview => _overview;

  SyncProgress get progress => _progress;

  /// La última lectura de la cola falló, pero hay una anterior que se sigue
  /// mostrando.
  bool get isListStale => _staleList;

  /// «Sincronizar ahora» está corriendo.
  bool get isSyncingNow => _syncingNow;

  /// ¿Hay una acción en curso sobre este trabajo?
  bool isBusy(String jobId) => _busy.contains(jobId);

  /// El indicador global. Mientras no se leyó la cola dice «Revisando…»; si la
  /// lectura falló, usa solo el último aviso del motor.
  SyncIndicatorState get indicator {
    final overview = _overview;
    if (overview != null) return overview.indicator;
    if (_status == SyncLoadStatus.failed) {
      // Sin la cola ni un aviso del motor no se sabe qué hay pendiente: no se
      // puede decir «Todo enviado».
      if (!_hasProgress) {
        return const SyncIndicatorState(
          kind: SyncIndicatorKind.unknown,
          label: kSyncLoadErrorTitle,
        );
      }
      return computeSyncIndicator(_progress, const []);
    }
    return const SyncIndicatorState(
      kind: SyncIndicatorKind.loading,
      label: kSyncLoading,
    );
  }

  /// Empieza a escuchar al motor y lee la cola. Se puede llamar más de una vez.
  Future<void> start() {
    if (_started || _disposed) return refresh();
    _started = true;
    _sub = _progressPort.updates.listen(_onProgress);
    // La marca llega con la bajada, después de que el envío ya se rechazó.
    _catalogSub = _catalogChanges?.listen((_) {
      if (!_disposed) notifyListeners();
    });
    return refresh();
  }

  void _onProgress(SyncProgress progress) {
    if (_disposed) return;
    _progress = progress;
    _hasProgress = true;
    _rebuild();
    notifyListeners();
    unawaited(refresh());
  }

  /// Vuelve a leer la cola. Una falla no tira la lista que ya se mostraba.
  Future<void> refresh() async {
    if (_disposed) return;
    final token = ++_loadToken;
    try {
      final jobs = await _store.list(ownerId: _ownerId);
      if (_disposed || token != _loadToken) return;
      _jobs = jobs;
      _staleList = false;
      _status = SyncLoadStatus.ready;
      _rebuild();
    } on Object {
      if (_disposed || token != _loadToken) return;
      if (_overview != null) {
        _staleList = true;
      } else {
        _status = SyncLoadStatus.failed;
      }
    }
    notifyListeners();
  }

  void _rebuild() {
    if (_status != SyncLoadStatus.ready) return;
    _overview = SyncOverview.build(
      jobs: _jobs,
      progress: _progress,
      groupTitle: _groupTitle,
    );
  }

  /// El trabajo [jobId] en la última lectura de la cola, también si ya está
  /// hecho; `null` si no está (o si la cola todavía no se leyó).
  SyncJob? job(String jobId) {
    for (final job in _jobs) {
      if (job.id == jobId) return job;
    }
    return null;
  }

  /// Todo lo que se descarta junto con [job].
  List<SyncJob> dependentsOf(SyncJob job) =>
      _overview?.dependentsOf(job) ?? const [];

  // -------------------------------------------------------------------------
  // Acciones
  // -------------------------------------------------------------------------

  /// «Sincronizar ahora». Mientras corre, un segundo toque no hace nada.
  Future<SyncActionOutcome> syncNow() async {
    if (_syncingNow || _disposed) return SyncActionOutcome.ignored;
    _syncingNow = true;
    notifyListeners();
    try {
      return await _enqueueAction(() async {
        await _actions.syncNow();
        return SyncActionOutcome.done;
      });
    } finally {
      _syncingNow = false;
      if (!_disposed) {
        notifyListeners();
        unawaited(refresh());
      }
    }
  }

  Future<SyncActionOutcome> retry(String jobId) => _onJob(jobId, () async {
    await _actions.retry(jobId);
  });

  Future<SyncActionOutcome> export(String jobId) => _onJob(jobId, () async {
    await _actions.export(jobId);
  });

  Future<SyncActionOutcome> discard(String jobId) async {
    var originalStays = false;
    final outcome = await _onJob(jobId, () async {
      originalStays = (await _actions.discard(jobId)).originalStays;
    });
    return outcome == SyncActionOutcome.done && originalStays
        ? SyncActionOutcome.doneOriginalStays
        : outcome;
  }

  Future<SyncActionOutcome> retakePhoto(String jobId) {
    return _onJob(jobId, () async {
      final retaken = await _actions.retakePhoto(jobId);
      if (!retaken) throw const _Cancelled();
    });
  }

  Future<SyncActionOutcome> _onJob(
    String jobId,
    Future<void> Function() action,
  ) async {
    if (_busy.contains(jobId) || _disposed) return SyncActionOutcome.ignored;
    _busy.add(jobId);
    notifyListeners();
    try {
      return await _enqueueAction(() async {
        try {
          await action();
          return SyncActionOutcome.done;
        } on _Cancelled {
          return SyncActionOutcome.ignored;
        }
      });
    } finally {
      _busy.remove(jobId);
      if (!_disposed) {
        notifyListeners();
        unawaited(refresh());
      }
    }
  }

  /// Corre [action] después de las que ya estaban pedidas. Una excepción de la
  /// acción se vuelve `failed`; no corta a las que siguen.
  Future<SyncActionOutcome> _enqueueAction(
    Future<SyncActionOutcome> Function() action,
  ) {
    final result = _actionTail.then((_) async {
      try {
        return await action();
      } on Object {
        return SyncActionOutcome.failed;
      }
    });
    _actionTail = result.then((_) {});
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(_catalogSub?.cancel());
    _catalogSub = null;
    super.dispose();
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}
