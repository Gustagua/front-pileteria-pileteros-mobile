// lib/infra/sync/runtime/sync_exit_grace.dart
//
// Lo que hace el motor cuando el piletero SALE de la app (M-38b, SYNC-31,
// sync-mobile.md §5.11): pide la prórroga de iOS, deja que el motor mande
// primero los datos y siga con la foto, y si la prórroga está por vencer corta
// limpio y deja el trabajo `pendiente` (nunca `en vuelo`).
//
// No sabe de plugins: habla con el motor y con la API Dart
// de la prórroga (`BackgroundGrace`), así que se prueba con dobles.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import '../background_grace/background_grace.dart';
import '../background_grace/background_grace_gateway.dart';

/// Lo que falta enviar del usuario actual.
final class PendingWork {
  const PendingWork({this.jobs = 0, this.photos = 0});

  /// Trabajos sin enviar (pendientes o en vuelo), de cualquier carril.
  final int jobs;

  /// De esos, los del carril de fotos.
  final int photos;
}

/// Coordina motor y prórroga al salir de la app y al volver.
///
/// - **Salir** ([leave]): pide la prórroga con la cuenta de fotos, deja correr
///   el motor (`flush`: el carril de datos va antes que cada foto) y, cuando
///   no queda nada corriendo, suelta la prórroga con las fotos que quedaron
///   (si quedan, el nativo avisa «quedan N fotos»).
/// - **Casi vence / venció**: corta el motor ([SyncEngine.interrupt]). El
///   trabajo en el aire vuelve a `pendiente` sin gastar intento y no sale
///   nada más hasta volver.
/// - **Volver** ([comeBack]): el motor deja de estar cortado y se suelta la
///   prórroga. Lo pendiente sale con el disparo de «volvió a primer plano».
///
/// Si el sistema no da la prórroga (o no es iOS), la subida sigue igual, sin
/// corte: es el mismo `flush` de siempre.
final class SyncExitGrace {
  SyncExitGrace({
    required SyncEngine engine,
    required BackgroundGrace grace,
    required Future<PendingWork> Function() pendingWork,
    SyncProgressPort? progress,
    LoggerPort logger = const NullLogger(),
  }) : _engine = engine,
       _grace = grace,
       _pendingWork = pendingWork,
       _progress = progress,
       _logger = logger;

  final SyncEngine _engine;
  final BackgroundGrace _grace;
  final Future<PendingWork> Function() _pendingWork;
  final SyncProgressPort? _progress;
  final LoggerPort _logger;

  StreamSubscription<BackgroundGraceSignal>? _signals;
  StreamSubscription<SyncProgress>? _progressSub;
  Future<void>? _leaving;
  bool _isLeaving = false;
  int _generation = 0;
  int _lastPendingJobs = -1;
  bool _disposed = false;

  /// Empieza a escuchar los avisos de la prórroga.
  void start() {
    _signals ??= _grace.signals.listen(_onSignal);
  }

  void _onSignal(BackgroundGraceSignal signal) {
    // Un aviso que llega después de volver no corta nada: el motor ya sigue.
    if (_disposed || !_isLeaving) return;
    _logger.info(
      'Prórroga de iOS por vencer: se corta el motor y lo que viaja queda '
      'pendiente',
      ctx: {'event': 'sync_exit_grace_interrupt', 'signal': signal.name},
    );
    _engine.interrupt();
  }

  /// La app salió. Devuelve cuando el motor quedó quieto y la prórroga
  /// soltada. Dos salidas seguidas (sin volver en el medio) comparten la misma
  /// espera. Nunca lanza.
  Future<void> leave() {
    if (_disposed) return Future<void>.value();
    if (_isLeaving) return _leaving ?? Future<void>.value();
    final generation = ++_generation;
    _isLeaving = true;
    final run = _leave(generation);
    _leaving = run;
    return run.whenComplete(() {
      if (generation != _generation) return;
      _isLeaving = false;
      _leaving = null;
    });
  }

  Future<void> _leave(int generation) async {
    try {
      final work = await _safeWork();
      if (!_isLeaving) return;
      // Sin nada que enviar no hay nada que prorrogar.
      if (work.jobs > 0) {
        await _grace.request(remainingPhotos: work.photos);
      }
      _lastPendingJobs = work.jobs;
      _progressSub ??= _progress?.updates.listen(_onProgress);
      // Lo que espera (la ventana de agrupar, o lo que quedó sin red) sale ya,
      // datos primero y después las fotos, y se espera a que no quede nada
      // corriendo. Sin trabajo pendiente el disparo no hace nada.
      await _engine.trigger(SyncTriggerReason.jobEnqueued);
      await _engine.flush();
    } on Object catch (error, stackTrace) {
      _logger.warn(
        'Salir de la app: no se pudo terminar de enviar',
        ctx: {
          'event': 'sync_exit_grace_failed',
          'error': error.toString(),
          'stack': stackTrace.toString(),
        },
      );
    } finally {
      // Si el piletero ya salió otra vez, la prórroga es de esa salida.
      if (generation == _generation) {
        await _progressSub?.cancel();
        _progressSub = null;
        final left = await _safeWork();
        // Con la app ya de vuelta no hay nada que avisar: soltar sin fotos.
        await _grace.release(remainingPhotos: _isLeaving ? left.photos : 0);
      }
    }
  }

  /// Cada vez que baja lo que falta, el aviso nativo recibe la cuenta nueva: si
  /// la prórroga vence ahora, dice las fotos que de verdad quedan.
  void _onProgress(SyncProgress progress) {
    if (!_isLeaving || progress.pendingJobs == _lastPendingJobs) return;
    _lastPendingJobs = progress.pendingJobs;
    unawaited(_refreshRemaining());
  }

  Future<void> _refreshRemaining() async {
    final work = await _safeWork();
    if (!_isLeaving) return;
    await _grace.updateRemaining(work.photos);
  }

  /// La app volvió a primer plano. Sincrónico en lo que importa (el motor deja
  /// de estar cortado antes de que llegue el disparo de «volvió»); la prórroga
  /// se suelta aparte.
  void comeBack() {
    if (_disposed) return;
    _isLeaving = false;
    _engine.resume();
    unawaited(_grace.release());
  }

  Future<PendingWork> _safeWork() async {
    try {
      return await _pendingWork();
    } on Object catch (error) {
      _logger.warn(
        'No se pudo contar lo que falta enviar',
        ctx: {'event': 'sync_exit_grace_count_failed', 'error': error.toString()},
      );
      return const PendingWork();
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _signals?.cancel();
    _signals = null;
    await _progressSub?.cancel();
    _progressSub = null;
  }
}
