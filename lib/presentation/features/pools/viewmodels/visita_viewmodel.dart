import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../../../domain/repositories/visita_repository.dart';
import '../../../../infra/cache/visita_state_cache.dart';
import '../../../../infra/logging/logger_port.dart';
import '../../../../infra/sync/background_sync_service.dart';

/// Estado de la visita para la UI.
enum VisitaUiState {
  /// No hay visita activa para esta cuenta.
  sinVisita,

  /// Hay una visita activa (entrada registrada, salida pendiente).
  visitaActiva,

  /// Procesando entrada o salida.
  procesando,

  /// Error al registrar.
  error,

  /// Sesión expirada o no disponible — requiere re-login.
  sessionExpired,
}

/// ViewModel para manejar el flujo de entrada/salida del piletero.
///
/// Controla el estado de la visita activa y coordina con el
/// [QueuedVisitaRepository] para soporte offline.
class VisitaViewModel extends ChangeNotifier {
  VisitaViewModel({
    required VisitaRepository visitaRepository,
    required VisitaStateCache visitaStateCache,
    required BackgroundSyncService backgroundSyncService,
    required LoggerPort logger,
    required String Function() getPileteroId,
    required String cuentaId,
    required String cuentaNombre,
  })  : _visitaRepository = visitaRepository,
        _visitaStateCache = visitaStateCache,
        _backgroundSyncService = backgroundSyncService,
        _logger = logger,
        _getPileteroId = getPileteroId,
        _cuentaId = cuentaId,
        _cuentaNombre = cuentaNombre {
    _checkVisitaActiva();
  }

  final VisitaRepository _visitaRepository;
  final VisitaStateCache _visitaStateCache;
  final BackgroundSyncService _backgroundSyncService;
  final LoggerPort _logger;
  final String Function() _getPileteroId;
  final String _cuentaId;
  final String _cuentaNombre;
  static const _uuid = Uuid();

  VisitaUiState _state = VisitaUiState.sinVisita;
  String? _errorMessage;
  DateTime? _entradaTimestamp;
  String? _visitaId;

  /// Estado actual de la visita.
  VisitaUiState get state => _state;

  /// Mensaje de error (si hay).
  String? get errorMessage => _errorMessage;

  /// Timestamp de entrada (si hay visita activa).
  DateTime? get entradaTimestamp => _entradaTimestamp;

  /// ID de la visita activa.
  String? get visitaId => _visitaId;

  /// Nombre de la cuenta/hotel.
  String get cuentaNombre => _cuentaNombre;

  /// Si hay una visita activa para esta cuenta.
  bool get hasVisitaActiva => _state == VisitaUiState.visitaActiva;

  /// Si la visita activa es para ESTA cuenta específica.
  bool get isVisitaParaEstaCuenta {
    return _visitaStateCache.hasVisitaActiva &&
        _visitaStateCache.cuentaActivaId == _cuentaId;
  }

  /// Si hay una visita activa para OTRA cuenta.
  bool get hasVisitaEnOtraCuenta {
    return _visitaStateCache.hasVisitaActiva &&
        _visitaStateCache.cuentaActivaId != _cuentaId;
  }

  /// Nombre de la otra cuenta con visita activa.
  String? get otraCuentaNombre {
    if (hasVisitaEnOtraCuenta) {
      return _visitaStateCache.cuentaActivaNombre;
    }
    return null;
  }

  /// Duración formateada desde la entrada.
  String get duracionFormateada {
    if (_entradaTimestamp == null) return '';
    final duracion = DateTime.now().difference(_entradaTimestamp!);
    if (duracion.inHours > 0) {
      return '${duracion.inHours}h ${duracion.inMinutes.remainder(60)}m';
    }
    return '${duracion.inMinutes}m';
  }

  /// Verifica si hay una visita activa en cache.
  void _checkVisitaActiva() {
    if (_visitaStateCache.hasVisitaActiva &&
        _visitaStateCache.cuentaActivaId == _cuentaId) {
      final visita = _visitaStateCache.visitaActiva!;
      _visitaId = visita.visitaId;
      _entradaTimestamp = visita.entradaTimestamp;
      _state = VisitaUiState.visitaActiva;
    } else {
      _state = VisitaUiState.sinVisita;
    }
    notifyListeners();
  }

  /// Registra la entrada (check-in) al hotel.
  ///
  /// [timestamp] Momento del check-in (por defecto `DateTime.now()`).
  Future<bool> registrarEntrada({DateTime? timestamp}) async {
    if (_state == VisitaUiState.procesando) return false;

    _state = VisitaUiState.procesando;
    _errorMessage = null;
    notifyListeners();

    try {
      final pileteroId = _getPileteroId();
      if (pileteroId.isEmpty) {
        _state = VisitaUiState.sessionExpired;
        notifyListeners();
        return false;
      }

      final visitaId = _uuid.v4();
      final ts = timestamp ?? DateTime.now();

      await _visitaRepository.registrarEntrada(
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: _cuentaId,
        cuentaNombre: _cuentaNombre,
        timestamp: ts,
      );

      _visitaId = visitaId;
      _entradaTimestamp = ts;
      _state = VisitaUiState.visitaActiva;

      _logger.info('Entrada registrada', ctx: {
        'event': 'check_in',
        'visitaId': visitaId,
        'cuentaId': _cuentaId,
        'cuentaNombre': _cuentaNombre,
      });

      // Disparar sync para que suba la entrada (no es un pedido del piletero:
      // respeta la espera de lo que falló hace poco).
      unawaited(_backgroundSyncService.notifyJobEnqueued());

      notifyListeners();
      return true;
    } catch (e) {
      _logger.error('Error registrando entrada', exception: e, ctx: {
        'event': 'check_in_error',
        'cuentaId': _cuentaId,
      });
      _errorMessage = 'Error al registrar entrada: $e';
      _state = VisitaUiState.error;
      notifyListeners();
      return false;
    }
  }

  /// Registra la salida (check-out) del hotel.
  ///
  /// [timestamp] Momento del check-out (por defecto `DateTime.now()`).
  Future<bool> registrarSalida({DateTime? timestamp}) async {
    if (_state == VisitaUiState.procesando) return false;
    if (_visitaId == null) return false;

    _state = VisitaUiState.procesando;
    _errorMessage = null;
    notifyListeners();

    try {
      final pileteroId = _getPileteroId();
      if (pileteroId.isEmpty) {
        _state = VisitaUiState.sessionExpired;
        notifyListeners();
        return false;
      }

      await _visitaRepository.registrarSalida(
        visitaId: _visitaId!,
        pileteroId: pileteroId,
        timestamp: timestamp ?? DateTime.now(),
      );

      _logger.info('Salida registrada', ctx: {
        'event': 'check_out',
        'visitaId': _visitaId,
        'cuentaId': _cuentaId,
        'duracion': duracionFormateada,
      });

      // Disparar sync para que suba la salida (respeta la espera de lo que
      // falló hace poco).
      unawaited(_backgroundSyncService.notifyJobEnqueued());

      _visitaId = null;
      _entradaTimestamp = null;
      _state = VisitaUiState.sinVisita;
      notifyListeners();
      return true;
    } catch (e) {
      _logger.error('Error registrando salida', exception: e, ctx: {
        'event': 'check_out_error',
        'visitaId': _visitaId,
      });
      _errorMessage = 'Error al registrar salida: $e';
      // Si la salida no se guardó, la visita sigue abierta: la tarjeta y el
      // botón «Registrar Salida» tienen que seguir a la vista para reintentar.
      // El aviso se muestra aparte, por [errorMessage].
      _state = _visitaStateCache.visitaActivaId == _visitaId
          ? VisitaUiState.visitaActiva
          : VisitaUiState.error;
      notifyListeners();
      return false;
    }
  }

  /// Refresca el estado desde el cache.
  void refresh() {
    _checkVisitaActiva();
  }
}
