// lib/infra/sync/queue_worker/connectivity_waiter.dart
//
// Módulo para esperar conectividad con backoff + jitter.

import 'dart:async';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../logging/worker_logger.dart';

const _logger = WorkerLogger(tag: 'ConnectivityWaiter');

/// Callback para notificar estado mientras espera conexión.
typedef OnWaitingCallback = void Function(int secondsWaited, int attempt);

/// Espera conectividad con backoff exponencial y jitter.
class ConnectivityWaiter {
  ConnectivityWaiter({
    Duration? maxWait,
    Duration? baseDelay,
    double? jitterPercent,
  })  : _maxWait = maxWait ?? const Duration(minutes: 5),
        _baseDelay = baseDelay ?? const Duration(seconds: 10),
        _jitterPercent = jitterPercent ?? 0.3;

  final Duration _maxWait;
  final Duration _baseDelay;
  final double _jitterPercent;
  final _random = Random();

  /// Espera hasta que haya conexión o se agote el tiempo.
  ///
  /// [onWaiting] se llama en cada intento con el tiempo esperado y número de intento.
  /// [timeout] permite sobreescribir el maxWait por defecto.
  /// Retorna true si hay conexión, false si se agotó el tiempo.
  Future<bool> waitForConnection({
    OnWaitingCallback? onWaiting,
    Duration? timeout,
  }) async {
    _logger.debug('Starting waitForConnection');
    
    final connectivity = Connectivity();
    final maxDuration = timeout ?? _maxWait;
    var totalWaited = Duration.zero;
    var attempt = 0;

    while (totalWaited < maxDuration) {
      // Verificar conectividad
      final results = await connectivity.checkConnectivity();
      final hasConnection = results.any((r) => r != ConnectivityResult.none);
      
      _logger.debug('Connectivity check', ctx: {
        'attempt': attempt,
        'results': results.toString(),
        'hasConnection': hasConnection,
      });

      if (hasConnection) {
        _logger.info('Connection found', ctx: {
          'totalWaitedSeconds': totalWaited.inSeconds,
        });
        return true;
      }

      // Calcular delay con backoff exponencial + jitter
      final delay = _calculateDelay(attempt);
      
      _logger.debug('No connection, waiting', ctx: {
        'delaySeconds': delay.inSeconds,
        'attempt': attempt,
        'totalWaitedSeconds': totalWaited.inSeconds,
      });

      // Notificar
      onWaiting?.call(totalWaited.inSeconds, attempt);

      // Esperar
      await Future.delayed(delay);
      totalWaited += delay;
      attempt++;
    }

    _logger.warn('Timeout waiting for connection', ctx: {
      'totalWaitedSeconds': totalWaited.inSeconds,
    });
    return false;
  }

  /// Verifica si hay conexión inmediatamente.
  Future<bool> hasConnection() async {
    final connectivity = Connectivity();
    final results = await connectivity.checkConnectivity();
    return results.any((r) => r != ConnectivityResult.none);
  }

  Duration _calculateDelay(int attempt) {
    // Backoff: 10s, 15s, 22s, 33s, 50s... (factor 1.5)
    final baseSeconds = _baseDelay.inSeconds * pow(1.5, attempt).toInt();
    
    // Jitter ±30%
    final jitter = (baseSeconds * _jitterPercent * (2 * _random.nextDouble() - 1)).toInt();
    
    // Cap a 60 segundos por intento
    final seconds = min(baseSeconds + jitter, 60);
    
    return Duration(seconds: max(seconds, 5)); // Mínimo 5 segundos
  }
}
