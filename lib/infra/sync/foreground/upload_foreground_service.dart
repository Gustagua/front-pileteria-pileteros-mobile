// lib/infra/sync/foreground/upload_foreground_service.dart
//
// API Dart mínima del servicio en primer plano de Android: iniciar, actualizar
// y detener. No depende del motor de subida: lo maneja quien reciba sus avisos
// de avance (otro issue) y se prueba con un emisor falso.
//
// Reglas (sync-mobile.md §5.11):
//  - si el sistema no deja iniciar el servicio, la app sigue sin él y no falla;
//  - si pasan unos minutos sin avance, el servicio se detiene solo;
//  - al arrancar la app se detiene cualquier servicio de una corrida anterior;
//  - si el motor de Flutter se destruye, el lado nativo (MainActivity) lo
//    detiene: Dart ya no está para hacerlo.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import 'upload_progress.dart';
import 'upload_service_gateway.dart';

/// Por qué se detuvo el servicio.
enum UploadServiceStopReason {
  /// Lo pidió el motor (terminó la subida).
  requested,

  /// Pasó [UploadForegroundService.idleTimeout] sin avance.
  idle,
}

typedef UploadTimerFactory = Timer Function(Duration d, void Function() cb);

class UploadForegroundService {
  UploadForegroundService({
    required UploadServiceGateway gateway,
    LoggerPort logger = const NullLogger(),
    this.idleTimeout = defaultIdleTimeout,
    UploadTimerFactory timerFactory = Timer.new,
  }) : _gateway = gateway,
       _logger = logger,
       _timerFactory = timerFactory;

  /// «Unos minutos sin avance»: una foto grande en una red mala puede tardar,
  /// pero un servicio vivo sin trabajo es un servicio que Android 15 corta.
  static const Duration defaultIdleTimeout = Duration(minutes: 5);

  final UploadServiceGateway _gateway;
  final LoggerPort _logger;
  final UploadTimerFactory _timerFactory;
  final Duration idleTimeout;

  final StreamController<UploadServiceStopReason> _stops =
      StreamController<UploadServiceStopReason>.broadcast();

  bool _running = false;
  UploadNotificationContent? _last;
  Timer? _idleTimer;

  /// Las operaciones se hacen de a una, en el orden en que se pidieron: dos
  /// avisos seguidos no se pisan ni se pierden.
  Future<void> _tail = Future<void>.value();

  /// true si el servicio está vivo (el sistema lo dejó iniciar y nadie lo
  /// detuvo todavía).
  bool get isRunning => _running;

  /// Se emite cada vez que el servicio se detiene por su cuenta o por pedido.
  Stream<UploadServiceStopReason> get stops => _stops.stream;

  Future<T> _enqueue<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Inicia el servicio con la notificación de [progress]. Devuelve false si
  /// el sistema no lo dejó iniciar: la subida sigue igual, sin servicio.
  /// Si ya estaba vivo (doble toque, dos ciclos seguidos) solo actualiza.
  Future<bool> start(UploadProgress progress) => _enqueue(() async {
    final content = progress.toContent();
    if (_running) {
      await _applyUpdate(content);
      return true;
    }
    try {
      await _gateway.start(content);
    } catch (e, st) {
      _logger.warn(
        'No se pudo iniciar el servicio en primer plano; sigo sin él',
        ctx: {
          'event': 'upload_service_start_failed',
          'error': e.toString(),
          'stack': st.toString().split('\n').first,
        },
      );
      _running = false;
      return false;
    }
    _running = true;
    _last = content;
    _armIdleTimer();
    return true;
  });

  /// Cambia la notificación. Sin servicio vivo no hace nada. Un aviso idéntico
  /// al anterior no cuenta como avance (no reinicia el corte por inactividad).
  Future<void> update(UploadProgress progress) => _enqueue(() async {
    if (!_running) return;
    await _applyUpdate(progress.toContent());
  });

  Future<void> _applyUpdate(UploadNotificationContent content) async {
    if (content == _last) return;
    _last = content;
    _armIdleTimer();
    try {
      await _gateway.update(content);
    } catch (e) {
      // La notificación quedó vieja, pero la subida no depende de ella.
      _logger.warn(
        'No se pudo actualizar la notificación del servicio',
        ctx: {'event': 'upload_service_update_failed', 'error': e.toString()},
      );
    }
  }

  /// Detiene el servicio y quita la notificación. Es idempotente.
  Future<void> stop() =>
      _enqueue(() => _stopNow(UploadServiceStopReason.requested));

  /// Al arrancar la app: detiene cualquier servicio que haya quedado de una
  /// corrida anterior, aunque esta instancia no lo haya iniciado.
  Future<void> stopLeftover() => _enqueue(() async {
    _cancelIdleTimer();
    _running = false;
    _last = null;
    try {
      await _gateway.stop();
    } catch (e) {
      _logger.warn(
        'No se pudo limpiar un servicio de una corrida anterior',
        ctx: {'event': 'upload_service_cleanup_failed', 'error': e.toString()},
      );
    }
  });

  Future<void> _stopNow(UploadServiceStopReason reason) async {
    final wasRunning = _running;
    _cancelIdleTimer();
    _running = false;
    _last = null;
    if (!wasRunning) return;
    try {
      await _gateway.stop();
    } catch (e) {
      _logger.warn(
        'No se pudo detener el servicio en primer plano',
        ctx: {'event': 'upload_service_stop_failed', 'error': e.toString()},
      );
    }
    if (!_stops.isClosed) _stops.add(reason);
  }

  void _armIdleTimer() {
    _cancelIdleTimer();
    _idleTimer = _timerFactory(idleTimeout, () {
      _logger.info(
        'El servicio en primer plano se detiene: sin avance',
        ctx: {
          'event': 'upload_service_idle_stop',
          'minutes': idleTimeout.inMinutes,
        },
      );
      unawaited(_enqueue(() => _stopNow(UploadServiceStopReason.idle)));
    });
  }

  void _cancelIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
  }

  /// Detiene el servicio y libera el flujo de avisos de parada.
  Future<void> dispose() async {
    await stop();
    await _stops.close();
  }
}
