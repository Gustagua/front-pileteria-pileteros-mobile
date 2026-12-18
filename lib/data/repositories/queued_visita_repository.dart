// lib/data/repositories/queued_visita_repository.dart
//
// Decorator que añade cola offline y cache local al repositorio de visitas.
// Permite check-in/check-out sin conexión.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo, Visita;
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/repositories/visita_repository.dart';
import '../../infra/cache/visita_state_cache.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/sync/queue/models/visita_queue_item.dart';
import '../../infra/sync/queue/queue_status.dart';

/// Repositorio de visitas con soporte offline completo.
///
/// Este decorator envuelve un [VisitaRepository] y añade:
/// - Cache local de visita activa (ver estado sin conexión)
/// - Cola para registro offline de entrada/salida
/// - UI optimista (la UI refleja el cambio inmediatamente)
///
/// Flujo offline:
/// 1. Usuario hace check-in sin conexión
/// 2. Se guarda en cache local + se encola para sync
/// 3. UI muestra visita activa desde cache
/// 4. Cuando hay conexión, se sincroniza
/// 5. Cache se actualiza con datos del servidor
class QueuedVisitaRepository implements VisitaRepository {
  QueuedVisitaRepository({
    required VisitaRepository inner,
    required Box<VisitaQueueItem> queueBox,
    required VisitaStateCache localCache,
    required LoggerPort logger,
    required String Function() getPileteroId,
  })  : _inner = inner,
        _queueBox = queueBox,
        _localCache = localCache,
        _logger = logger,
        _getPileteroId = getPileteroId;

  final VisitaRepository _inner;
  final Box<VisitaQueueItem> _queueBox;
  final VisitaStateCache _localCache;
  final LoggerPort _logger;
  // ignore: unused_field
  final String Function() _getPileteroId;
  static const _uuid = Uuid();

  // ===========================================================================
  // Consultas (combinan datos remotos + cache local)
  // ===========================================================================

  @override
  Future<Visita?> getVisitaActiva(String pileteroId) async {
    // Primero verificar cache local (puede haber una entrada offline)
    if (_localCache.hasVisitaActiva) {
      final cached = _localCache.visitaActiva!;
      if (cached.pileteroId == pileteroId) {
        // Trust-but-verify: si hay conexión, validar que el remoto coincida.
        // Previene cache fantasma cuando un admin/supervisor cerró la visita
        // manualmente o cuando el procesamiento offline ya finalizó la visita.
        try {
          final remote = await _inner.getVisitaActiva(pileteroId);
          if (remote == null || remote.id != cached.visitaId) {
            _logger.warn('Cache desincronizado con remoto; limpiando', ctx: {
              'cachedVisitaId': cached.visitaId,
              'remoteVisitaId': remote?.id,
            });
            await _localCache.registrarSalida();
            return remote;
          }
          return remote;
        } on SocketException catch (e) {
          // Error de red: confiar en cache (modo offline).
          _logger.debug('Visita activa desde cache local (offline)', ctx: {
            'visitaId': cached.visitaId,
            'cuentaNombre': cached.cuentaNombre,
            'networkError': e.message,
          });
          return Visita(
            id: cached.visitaId,
            entrada: Ingreso(
              id: cached.visitaId,
              visitaId: cached.visitaId,
              pileteroId: cached.pileteroId,
              cuentaId: cached.cuentaId,
              tipo: IngresoTipo.entrada,
              timestamp: cached.entradaTimestamp,
              registradoOffline: true,
            ),
          );
        } on TimeoutException catch (e) {
          // Timeout de red: confiar en cache (modo offline).
          _logger.debug('Visita activa desde cache local (timeout)', ctx: {
            'visitaId': cached.visitaId,
            'cuentaNombre': cached.cuentaNombre,
          });
          return Visita(
            id: cached.visitaId,
            entrada: Ingreso(
              id: cached.visitaId,
              visitaId: cached.visitaId,
              pileteroId: cached.pileteroId,
              cuentaId: cached.cuentaId,
              tipo: IngresoTipo.entrada,
              timestamp: cached.entradaTimestamp,
              registradoOffline: true,
            ),
          );
        } on AuthException catch (e) {
          // AuthException = sesión inválida o expirada (SDK rechazó el token).
          // No tiene sentido devolver cache: la sesión es irrecuperable aquí.
          // Limpiar cache para evitar fantasma y propagar para que el caller
          // pueda manejar el error de auth apropiadamente.
          _logger.warn('AuthException obteniendo visita activa; limpiando cache', ctx: {
            'error': e.message,
          });
          await _localCache.registrarSalida();
          rethrow;
        } on PostgrestException catch (e) {
          // Error de Supabase: distinguir autenticación/RLS de otros errores
          final code = e.code ?? '';
          if (code == '401' || code == 'PGRST301' || code.contains('auth')) {
            // Error de autenticación: cache puede ser inválido, limpiar y propagar
            _logger.warn('Error de autenticación; limpiando cache', ctx: {
              'error': e.message,
              'code': code,
            });
            await _localCache.registrarSalida();
            rethrow;
          }
          // Otros errores de Supabase: podría ser RLS u otros problemas del servidor
          // En este caso, es más seguro confiar en el cache
          _logger.warn('Error Supabase; usando cache', ctx: {
            'error': e.message,
            'code': code,
          });
          return Visita(
            id: cached.visitaId,
            entrada: Ingreso(
              id: cached.visitaId,
              visitaId: cached.visitaId,
              pileteroId: cached.pileteroId,
              cuentaId: cached.cuentaId,
              tipo: IngresoTipo.entrada,
              timestamp: cached.entradaTimestamp,
              registradoOffline: true,
            ),
          );
        } catch (e) {
          // Otros errores: confiar en cache por defecto.
          _logger.warn('Error desconocido obteniendo visita activa; usando cache', ctx: {
            'error': e.toString(),
          });
          return Visita(
            id: cached.visitaId,
            entrada: Ingreso(
              id: cached.visitaId,
              visitaId: cached.visitaId,
              pileteroId: cached.pileteroId,
              cuentaId: cached.cuentaId,
              tipo: IngresoTipo.entrada,
              timestamp: cached.entradaTimestamp,
              registradoOffline: true,
            ),
          );
        }
      }
    }

    // Si no hay cache, consultar remoto
    try {
      return await _inner.getVisitaActiva(pileteroId);
    } catch (e) {
      _logger.warn('Error obteniendo visita activa remota, usando cache', ctx: {
        'error': e.toString(),
      });
      // En caso de error de red, retornar null si no hay cache
      return null;
    }
  }

  @override
  Future<List<Visita>> getHistorialVisitas({
    required String pileteroId,
    int limit = 20,
    int offset = 0,
  }) =>
      _inner.getHistorialVisitas(
        pileteroId: pileteroId,
        limit: limit,
        offset: offset,
      );

  @override
  Future<List<Visita>> getVisitasPorRango({
    required String pileteroId,
    required DateTime desde,
    required DateTime hasta,
  }) =>
      _inner.getVisitasPorRango(
        pileteroId: pileteroId,
        desde: desde,
        hasta: hasta,
      );

  @override
  Future<List<Visita>> getVisitasPorCuenta({
    required String cuentaId,
    int limit = 20,
    int offset = 0,
  }) =>
      _inner.getVisitasPorCuenta(
        cuentaId: cuentaId,
        limit: limit,
        offset: offset,
      );

  // ===========================================================================
  // Operaciones con soporte offline
  // ===========================================================================

  @override
  Future<Ingreso> registrarEntrada({
    required String visitaId,
    required String pileteroId,
    required String cuentaId,
    required DateTime timestamp,
    String? cuentaNombre,
    double? latitud,
    double? longitud,
  }) async {
    // Verificar que no hay visita activa
    if (_localCache.hasVisitaActiva) {
      throw StateError(
        'Ya hay una visita activa en ${_localCache.cuentaActivaNombre}. '
        'Debe registrar salida antes de una nueva entrada.',
      );
    }

    _logger.info('registrarEntrada (queued)', ctx: {
      'visitaId': visitaId,
      'cuentaId': cuentaId,
    });

    // 1. Guardar en cache local (UI optimista)
    await _localCache.registrarEntrada(
      visitaId: visitaId,
      cuentaId: cuentaId,
      cuentaNombre: cuentaNombre ?? cuentaId,
      pileteroId: pileteroId,
    );

    // 2. Intentar registrar en remoto
    try {
      final ingreso = await _inner.registrarEntrada(
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        cuentaNombre: cuentaNombre,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );

      _logger.info('Entrada registrada exitosamente en servidor');
      return ingreso;
    } catch (e) {
      _logger.warn('Error registrando entrada, encolando para sync', ctx: {
        'error': e.toString(),
      });

      // 3. Encolar para sync posterior
      final queueItem = VisitaQueueItem.entrada(
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );
      await _queueBox.put(queueItem.clientLocalId, queueItem);

      // Retornar ingreso sintético
      return Ingreso(
        id: _uuid.v4(),
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        tipo: IngresoTipo.entrada,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
        registradoOffline: true,
      );
    }
  }

  @override
  Future<Ingreso> registrarSalida({
    required String visitaId,
    required String pileteroId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
  }) async {
    // Verificar que hay visita activa con ese ID
    if (!_localCache.hasVisitaActiva ||
        _localCache.visitaActivaId != visitaId) {
      throw StateError(
        'No hay visita activa con ID $visitaId. '
        'Debe registrar entrada primero.',
      );
    }

    final cuentaId = _localCache.cuentaActivaId!;

    _logger.info('registrarSalida (queued)', ctx: {
      'visitaId': visitaId,
      'cuentaId': cuentaId,
    });

    // 1. Limpiar cache local (UI optimista)
    final visitaAnterior = await _localCache.registrarSalida();

    // 2. Intentar registrar en remoto
    try {
      final ingreso = await _inner.registrarSalida(
        visitaId: visitaId,
        pileteroId: pileteroId,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );

      _logger.info('Salida registrada exitosamente en servidor', ctx: {
        'duracion': visitaAnterior?.duracionFormateada,
      });
      return ingreso;
    } catch (e) {
      _logger.warn('Error registrando salida, encolando para sync', ctx: {
        'error': e.toString(),
      });

      // 3. Encolar para sync posterior
      final queueItem = VisitaQueueItem.salida(
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );
      await _queueBox.put(queueItem.clientLocalId, queueItem);

      // Retornar ingreso sintético
      return Ingreso(
        id: _uuid.v4(),
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        tipo: IngresoTipo.salida,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
        registradoOffline: true,
      );
    }
  }

  // ===========================================================================
  // Utilidades de cola
  // ===========================================================================

  /// Número de operaciones pendientes en la cola.
  int get pendingCount => _queueBox.values
      .where((item) =>
          item.status == QueueStatus.pending ||
          item.status == QueueStatus.retrying)
      .length;

  /// Verifica si hay operaciones pendientes.
  bool get hasPending => pendingCount > 0;

  /// Obtiene la visita activa desde el cache local (sin consultar remoto).
  VisitaActiva? get visitaActivaLocal => _localCache.visitaActiva;

  /// Verifica si hay visita activa en cache local.
  bool get hasVisitaActivaLocal => _localCache.hasVisitaActiva;
}
