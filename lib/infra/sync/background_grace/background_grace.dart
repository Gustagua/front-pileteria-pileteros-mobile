// lib/infra/sync/background_grace/background_grace.dart
//
// API Dart mínima de la prórroga de iOS al salir de la app: pedirla y soltarla.
// No depende del motor de subida: lo maneja quien reciba sus avisos de avance
// (M-38b) y se prueba con un emisor falso.
//
// Reglas (sync-mobile.md §5.11):
//  - la prórroga son unos 30 segundos que da el sistema, sin garantía;
//  - el vencimiento se atiende en código nativo (`BackgroundGrace.swift`), que
//    cierra la prórroga sin esperar a Dart: si no se cierra a tiempo, iOS mata
//    la app. Dart solo recibe un aviso para cortar limpio;
//  - si quedan fotos, una notificación local lo avisa, una sola por salida (la
//    muestra el nativo);
//  - si el sistema no da la prórroga, la app sigue sin ella y no falla.

import 'dart:async';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort, NullLogger;

import 'background_grace_gateway.dart';
import 'pending_photos_notice.dart';

class BackgroundGrace {
  BackgroundGrace({
    required BackgroundGraceGateway gateway,
    LoggerPort logger = const NullLogger(),
  }) : _gateway = gateway,
       _logger = logger {
    _subscription = _gateway.signals.listen(_onSignal);
  }

  final BackgroundGraceGateway _gateway;
  final LoggerPort _logger;
  late final StreamSubscription<BackgroundGraceSignal> _subscription;

  final StreamController<BackgroundGraceSignal> _signals =
      StreamController<BackgroundGraceSignal>.broadcast();

  bool _active = false;
  PendingPhotosNotice? _lastNotice;

  /// Las operaciones se hacen de a una, en el orden en que se pidieron: dos
  /// pedidos seguidos no se pisan ni se pierden.
  Future<void> _tail = Future<void>.value();

  /// true si hay una prórroga en curso (el sistema la dio y nadie la soltó ni
  /// venció todavía).
  bool get isActive => _active;

  /// «Ya casi vence» (hay que cortar limpio) y «venció» (el nativo ya la
  /// cerró). Quien corre la cola escucha esto para dejar el trabajo en curso
  /// como pendiente.
  Stream<BackgroundGraceSignal> get signals => _signals.stream;

  Future<T> _enqueue<T>(Future<T> Function() op) {
    final result = _tail.then((_) => op());
    _tail = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  void _onSignal(BackgroundGraceSignal signal) {
    if (signal == BackgroundGraceSignal.expired) {
      // El nativo ya la cerró y mostró el aviso: no hay nada que soltar.
      _active = false;
      _lastNotice = null;
    }
    if (!_signals.isClosed) _signals.add(signal);
  }

  /// Pide la prórroga al salir de la app, con [remainingPhotos] fotos aún por
  /// enviar. Devuelve false si el sistema no la dio: la subida sigue igual,
  /// sin prórroga. Si ya había una en curso (doble toque, dos salidas
  /// seguidas) solo actualiza la cuenta. Nunca lanza.
  Future<bool> request({required int remainingPhotos}) => _enqueue(() async {
    final notice = PendingPhotosNotice.forRemaining(remainingPhotos);
    try {
      final granted = await _gateway.begin(notice);
      _active = granted;
      _lastNotice = granted ? notice : null;
      if (!granted) {
        _logger.warn(
          'El sistema no dio la prórroga de iOS; sigo sin ella',
          ctx: const {'event': 'background_grace_denied'},
        );
      }
      return granted;
    } catch (e) {
      _logger.warn(
        'No se pudo pedir la prórroga de iOS; sigo sin ella',
        ctx: {'event': 'background_grace_begin_failed', 'error': e.toString()},
      );
      _active = false;
      _lastNotice = null;
      return false;
    }
  });

  /// Cambia la cuenta de fotos pendientes (terminó una foto, por ejemplo). Sin
  /// prórroga en curso no hace nada; con la misma cuenta, tampoco.
  Future<void> updateRemaining(int remainingPhotos) => _enqueue(() async {
    if (!_active) return;
    final notice = PendingPhotosNotice.forRemaining(remainingPhotos);
    if (notice == _lastNotice) return;
    _lastNotice = notice;
    try {
      await _gateway.updateNotice(notice);
    } catch (e) {
      // El aviso nativo quedó con la cuenta vieja; la subida no depende de él.
      _logger.warn(
        'No se pudo actualizar el aviso de la prórroga',
        ctx: {'event': 'background_grace_update_failed', 'error': e.toString()},
      );
    }
  });

  /// Suelta la prórroga, con [remainingPhotos] fotos que quedaron sin enviar.
  /// Si quedan fotos y la app sigue fuera de pantalla, el nativo muestra el
  /// aviso «quedan N fotos» (una sola vez por salida). Es idempotente: sin
  /// prórroga en curso (o ya vencida) no hace nada.
  Future<void> release({int remainingPhotos = 0}) => _enqueue(() async {
    if (!_active) return;
    _active = false;
    _lastNotice = null;
    try {
      await _gateway.end(PendingPhotosNotice.forRemaining(remainingPhotos));
    } catch (e) {
      _logger.warn(
        'No se pudo soltar la prórroga de iOS',
        ctx: {'event': 'background_grace_end_failed', 'error': e.toString()},
      );
    }
  });

  /// Suelta la prórroga y libera el flujo de avisos.
  Future<void> dispose() async {
    await release();
    await _subscription.cancel();
    await _signals.close();
  }
}
