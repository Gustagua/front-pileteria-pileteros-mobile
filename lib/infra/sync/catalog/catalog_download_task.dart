// lib/infra/sync/catalog/catalog_download_task.dart
//
// La bajada de catálogos dentro del ciclo del motor (SYNC-28, D-25).
//
// El motor corre esta tarea después de subir, con los mismos disparadores que la
// subida: abrir la app, volver a primer plano, recuperar la red, iniciar sesión,
// encolar y «Sincronizar ahora». Antes la bajada corría una sola vez por
// arranque, y si en ese momento no había sesión no volvía a intentarse.

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

/// Cuánto se tarda como mínimo entre dos bajadas exitosas disparadas por el
/// ciclo (salvo que el piletero la pida o cambie el usuario).
const catalogDownloadMinInterval = Duration(minutes: 5);

/// Después de una bajada que falló, cuánto se espera antes de volver a
/// intentarla cuando el disparo es el de encolar algo o el del temporizador de
/// reintento (disparos que pueden llegar muy seguido). Cualquier otro disparo
/// (volver a abrir la app, recuperar la red) reintenta enseguida.
const catalogDownloadRetryAfterFailure = Duration(seconds: 30);

/// El resultado de intentar bajar, según quien lo hace.
enum CatalogDownloadOutcome {
  /// Bajó (o confirmó que no hay nada nuevo).
  done,

  /// No pudo (sin red, sin sesión, servidor).
  failed,

  /// No se hizo nada porque ya había otra bajada en curso.
  skipped,
}

/// Baja los catálogos en cada ciclo del motor, como máximo una vez cada
/// [minInterval] (el pedido del piletero y el cambio de usuario se saltean esa
/// espera).
///
/// No decide qué se baja ni cómo: eso lo hace [download] (la fachada de
/// catálogos), que tampoco lanza: un fallo vuelve como
/// [CatalogDownloadOutcome.failed] y se reintenta con el próximo disparo.
final class CatalogDownloadTask implements SyncCycleTask {
  CatalogDownloadTask({
    required Future<CatalogDownloadOutcome> Function() download,
    SyncClock clock = const SystemClock(),
    LoggerPort logger = const NullLogger(),
    this.minInterval = catalogDownloadMinInterval,
    this.retryAfterFailure = catalogDownloadRetryAfterFailure,
  }) : _download = download,
       _clock = clock,
       _logger = logger;

  final Future<CatalogDownloadOutcome> Function() _download;
  final SyncClock _clock;
  final LoggerPort _logger;
  final Duration minInterval;
  final Duration retryAfterFailure;

  DateTime? _lastSuccessAt;
  DateTime? _lastFailureAt;
  String? _lastOwnerId;

  @override
  Future<void> run(SyncCycleContext context) async {
    final now = _clock.now();

    // Otro usuario: lo del anterior no cuenta. Se baja enseguida.
    if (_lastOwnerId != context.ownerId) {
      _lastOwnerId = context.ownerId;
      _lastSuccessAt = null;
      _lastFailureAt = null;
    }

    if (!context.isUrgent) {
      final success = _lastSuccessAt;
      if (success != null && now.difference(success) < minInterval) return;

      final failure = _lastFailureAt;
      if (failure != null &&
          _isFrequent(context.reason) &&
          now.difference(failure) < retryAfterFailure) {
        return;
      }
    }

    final outcome = await _download();
    switch (outcome) {
      case CatalogDownloadOutcome.done:
        _lastSuccessAt = _clock.now();
        _lastFailureAt = null;
      case CatalogDownloadOutcome.failed:
        _lastFailureAt = _clock.now();
        _logger.warn(
          'Catalog download in cycle failed',
          ctx: {
            'event': 'catalog_download_cycle_failed',
            'reason': context.reason.name,
          },
        );
      case CatalogDownloadOutcome.skipped:
        break;
    }
  }

  bool _isFrequent(SyncTriggerReason reason) =>
      reason == SyncTriggerReason.jobEnqueued ||
      reason == SyncTriggerReason.retryTimer;
}
