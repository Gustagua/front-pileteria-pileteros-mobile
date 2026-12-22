// lib/infra/sync/foreground/sync_foreground_bridge.dart
//
// Une el motor de sincronización con el servicio en primer plano de Android
// (M-37b, mobile#70): lee los avisos de avance del motor y, con subidas en
// curso, enciende el servicio y mantiene su notificación; sin subidas lo apaga
// y la notificación desaparece.
//
// Reglas:
//  - «subida en curso» = hay un ciclo corriendo, quedan trabajos pendientes y
//    hay una transferencia andando. Entre un trabajo y el siguiente (sin
//    transferencia por un instante) el servicio sigue encendido, para no
//    parpadear la notificación ni pedirle al sistema arrancar el servicio
//    desde segundo plano (Android 12+ no lo permite);
//  - un ciclo que no tiene nada que enviar (todo espera su turno de reintento)
//    no enciende nada;
//  - es configurable (`BackgroundUploadPreference`): sin segundo plano no se
//    enciende nada y la subida corre solo con la app abierta;
//  - si el servicio falla `maxConsecutiveFailures` veces seguidas (el sistema
//    no lo deja iniciar con la app a la vista, o se corta solo sin avance), la
//    app lo apaga sola, deja la preferencia en «sin segundo plano», lo registra
//    y deja el aviso pendiente. La subida nunca depende del servicio.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;
import 'package:sync_engine/sync_engine.dart';

import 'background_upload_preference.dart';
import 'upload_foreground_service.dart';
import 'upload_progress.dart';

class SyncForegroundBridge {
  SyncForegroundBridge({
    required SyncProgressPort progress,
    required UploadForegroundService service,
    required BackgroundUploadPreference preference,
    bool Function()? isAppInForeground,
    LoggerPort logger = const NullLogger(),
    this.maxConsecutiveFailures = defaultMaxFailures,
  }) : _progress = progress,
       _service = service,
       _preference = preference,
       _isAppInForeground = isAppInForeground ?? _alwaysForeground,
       _logger = logger;

  /// «Varias veces seguidas»: tres.
  static const int defaultMaxFailures = 3;

  static bool _alwaysForeground() => true;

  /// La app está a la vista (o todavía no se sabe): el sistema sí deja iniciar
  /// el servicio. En segundo plano, no.
  static bool appInForeground() {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null ||
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
  }

  final SyncProgressPort _progress;
  final UploadForegroundService _service;
  final BackgroundUploadPreference _preference;
  final bool Function() _isAppInForeground;
  final LoggerPort _logger;
  final int maxConsecutiveFailures;

  final ValueNotifier<bool> _running = ValueNotifier<bool>(false);
  final StreamController<BackgroundUploadFailure> _fallbacks =
      StreamController<BackgroundUploadFailure>.broadcast();

  StreamSubscription<SyncProgress>? _progressSub;
  StreamSubscription<UploadServiceStopReason>? _stopsSub;
  Future<void> _tail = Future<void>.value();
  bool _started = false;
  bool _disposed = false;

  SyncProgress? _last;
  int _failures = 0;

  /// Tras un fallo en este ciclo no se vuelve a probar hasta que termine: un
  /// aviso de avance llega muchas veces por segundo y cada uno reintentaría.
  bool _suppressedThisCycle = false;

  /// Fotos que ya terminaron (o salieron de la cola) desde que empezó esta
  /// tanda, contadas por lo que bajó la cola de fotos entre un aviso y otro.
  /// Solo sube.
  int _photosLeft = 0;

  /// Las fotos distintas que ya estuvieron subiendo en esta tanda. Corrige a
  /// [_photosLeft] cuando entra una foto en el mismo intervalo en que otra
  /// terminó (la cola queda igual de larga y no se nota que una salió).
  final Set<String> _photosStarted = <String>{};

  /// Fotos pendientes del último aviso de la tanda, para saber cuántas
  /// terminaron entre un aviso y el siguiente. null = todavía no hubo aviso.
  int? _lastPendingPhotos;

  /// true mientras el servicio está encendido. La pantalla principal lo mira
  /// para que Atrás deje la app en segundo plano en vez de cerrarla.
  ValueListenable<bool> get isServiceRunning => _running;

  /// Se emite cuando la app apagó sola la subida en segundo plano.
  Stream<BackgroundUploadFailure> get fallbacks => _fallbacks.stream;

  /// Empieza a escuchar los avisos del motor y del servicio. Idempotente.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _progressSub = _progress.updates.listen(
      (p) => _enqueue(() => _onProgress(p)),
    );
    _stopsSub = _service.stops.listen(
      (reason) => _enqueue(() => _onServiceStopped(reason)),
    );
  }

  /// Los avisos se procesan de a uno y en orden: dos seguidos no se pisan.
  void _enqueue(Future<void> Function() op) {
    _tail = _tail.then((_) async {
      if (_disposed) return;
      try {
        await op();
      } on Object catch (error, stackTrace) {
        // Nada de acá puede romper la subida: en el peor caso la notificación
        // queda vieja.
        _logger.warn(
          'Servicio en primer plano: falló un aviso de avance',
          ctx: {
            'event': 'sync_foreground_bridge_failed',
            'error': error.toString(),
            'stack': stackTrace.toString().split('\n').first,
          },
        );
      }
    });
  }

  bool _wantsRunning(SyncProgress p) =>
      p.phase == SyncPhase.syncing && p.pendingJobs > 0;

  Future<void> _onProgress(SyncProgress p) async {
    _last = p;

    if (!_wantsRunning(p)) {
      // Sin subidas: se apaga y la notificación desaparece.
      _suppressedThisCycle = false;
      _photosLeft = 0;
      _photosStarted.clear();
      _lastPendingPhotos = null;
      if (_service.isRunning) {
        await _service.stop();
        _failures = 0; // una tanda que terminó bien corta la racha de fallos
      }
      _running.value = _service.isRunning;
      return;
    }

    _trackPhotos(p);

    if (_suppressedThisCycle) return;

    // El piletero lo pudo apagar a mitad de la subida: se respeta ya.
    if (!await _preference.isEnabled()) {
      if (_service.isRunning) await _service.stop();
      _running.value = _service.isRunning;
      return;
    }

    // Entre dos trabajos no hay transferencia: se deja la notificación como
    // está (y no se enciende nada si todavía no había servicio).
    final active = p.active;
    if (active == null) return;

    final progress = _toUploadProgress(p, active);

    if (_service.isRunning) {
      await _service.update(progress);
      return;
    }

    final started = await _service.start(progress);
    _running.value = _service.isRunning;
    if (!started) await _onStartRefused();
  }

  Future<void> _onStartRefused() async {
    _suppressedThisCycle = true;
    if (!_isAppInForeground()) {
      // Con la app en segundo plano Android no deja iniciar el servicio: no es
      // una falla del servicio, la subida sigue como puede.
      _logger.info(
        'No se inició el servicio en primer plano: la app está en segundo plano',
        ctx: {'event': 'sync_foreground_start_skipped_background'},
      );
      return;
    }
    await _registerFailure(BackgroundUploadFailure.startRefused);
  }

  Future<void> _onServiceStopped(UploadServiceStopReason reason) async {
    _running.value = _service.isRunning;
    if (reason != UploadServiceStopReason.idle) return;
    // Se cortó solo por falta de avance. Si la cola seguía subiendo, el
    // servicio no estaba cumpliendo: cuenta como falla.
    final last = _last;
    if (last == null || !_wantsRunning(last)) return;
    _suppressedThisCycle = true;
    await _registerFailure(BackgroundUploadFailure.cutOff);
  }

  Future<void> _registerFailure(BackgroundUploadFailure reason) async {
    _failures++;
    _logger.warn(
      'El servicio en primer plano falló ($_failures de $maxConsecutiveFailures)',
      ctx: {
        'event': 'sync_foreground_failure',
        'reason': reason.name,
        'failures': _failures,
      },
    );
    if (_failures < maxConsecutiveFailures) return;
    _failures = 0;
    try {
      await _preference.disableAfterFailure(reason);
    } on Object catch (error) {
      _logger.error(
        'No se pudo guardar el apagado del servicio en primer plano',
        exception: error,
        ctx: {'event': 'sync_foreground_disable_save_failed'},
      );
    }
    await _service.stop();
    _running.value = false;
    _logger.error(
      'La subida en segundo plano se apagó sola: vuelve a «sin segundo plano»',
      ctx: {'event': 'sync_foreground_fallback', 'reason': reason.name},
    );
    if (!_fallbacks.isClosed) _fallbacks.add(reason);
  }

  /// Lleva la cuenta de las fotos de la tanda. Si las pendientes bajan entre
  /// un aviso y el siguiente, esa diferencia terminó; si suben (se guardó otro
  /// reporte a mitad de la subida), el total crece y lo hecho se conserva.
  void _trackPhotos(SyncProgress p) {
    final last = _lastPendingPhotos;
    if (last != null && p.pendingPhotos < last) {
      _photosLeft += last - p.pendingPhotos;
    }
    _lastPendingPhotos = p.pendingPhotos;
    final active = p.active;
    if (active != null && active.type == JobType.photo) {
      _photosStarted.add(active.jobId);
    }
  }

  /// Fotos de la tanda que ya no están en la cola. Cada foto que empezó antes
  /// de la que sube ahora terminó o espera su reintento, y en ambos casos ya
  /// ocupó un número: nunca se vuelve a él.
  int get _photosDone {
    final startedBefore = _photosStarted.length - 1;
    return startedBefore > _photosLeft ? startedBefore : _photosLeft;
  }

  /// Texto y barra de la notificación. «Foto N de M» cuenta solo fotos: las
  /// ya terminadas en la tanda más las que faltan (la que sube, incluida), así
  /// que N nunca baja y M solo crece. Mientras viaja un dato (reporte, visita
  /// o producto) dice «Enviando datos…», sin número. El motor no sabe el
  /// nombre del reporte, por eso el título es genérico.
  UploadProgress _toUploadProgress(SyncProgress p, ActiveTransfer active) {
    if (active.type != JobType.photo) return const UploadProgress();
    // La que viaja ahora es una foto: al menos una falta, aunque el aviso no
    // la haya contado.
    final remaining = p.pendingPhotos < 1 ? 1 : p.pendingPhotos;
    final fraction = active.totalBytes > 0
        ? active.sentBytes / active.totalBytes
        : null;
    return UploadProgress(
      photoNumber: _photosDone + 1,
      photoTotal: _photosDone + remaining,
      photoFraction: fraction,
    );
  }

  /// Deja de escuchar y apaga el servicio.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _progressSub?.cancel();
    await _stopsSub?.cancel();
    await _tail;
    await _service.stop();
    _running.value = false;
    _running.dispose();
    await _fallbacks.close();
  }
}
