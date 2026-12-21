// lib/data/repositories/queued_visita_repository.dart
//
// Decorator que añade cola offline y cache local al repositorio de visitas.
// Permite check-in/check-out sin conexión.

import 'dart:async';
import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo, Visita;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/repositories/visita_repository.dart';
import '../../infra/cache/visita_state_cache.dart';
import '../../infra/logging/logger_port.dart';
import '../../infra/sync/jobs/visita_job_enqueuer.dart';

/// Repositorio de visitas con soporte offline completo.
///
/// Este decorator envuelve un [VisitaRepository] y añade:
/// - Cache local de visita activa (ver estado sin conexión)
/// - Registro de entrada/salida por el motor de sincronización nuevo
/// - UI optimista (la UI refleja el cambio inmediatamente)
///
/// Flujo (SYNC-24, mobile#34):
/// 1. El piletero hace check-in, con o sin conexión
/// 2. Se encola en el motor (siempre; ya no hay inserción directa) y se guarda
///    en el cache local
/// 3. UI muestra visita activa desde cache
/// 4. El motor la envía en cuanto hay red, con reintento sin límite; la salida
///    espera a su entrada
/// 5. Mientras la entrada o la salida sigan sin confirmar, el cache manda sobre
///    lo que diga el servidor
class QueuedVisitaRepository implements VisitaRepository {
  QueuedVisitaRepository({
    required VisitaRepository inner,
    required VisitaJobEnqueuer enqueuer,
    required VisitaStateCache localCache,
    required LoggerPort logger,
    required String Function() getPileteroId,
  })  : _inner = inner,
        _enqueuer = enqueuer,
        _localCache = localCache,
        _logger = logger,
        _getPileteroId = getPileteroId;

  final VisitaRepository _inner;
  final VisitaJobEnqueuer _enqueuer;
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
            // La entrada todavía está en el motor: el servidor aún no la
            // tiene y eso no es un cache fantasma.
            if (await _enqueuer.hasUnconfirmedEntry(cached.visitaId)) {
              _logger.debug('Visita activa desde cache: entrada sin enviar',
                  ctx: {'visitaId': cached.visitaId});
              return _fromCache(cached);
            }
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
        } on TimeoutException {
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
      final remote = await _inner.getVisitaActiva(pileteroId);
      // Si el piletero ya salió y la salida todavía está en el motor, el
      // servidor la ve abierta: no se muestra otra vez como activa.
      if (remote != null && await _enqueuer.hasUnconfirmedExit(remote.id)) {
        return null;
      }
      return remote;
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
  // Operaciones (siempre por el motor de sincronización)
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

    _logger.info('registrarEntrada (motor)', ctx: {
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

    // 2. Encolar en el motor, con el identificador y la hora de la pantalla.
    //    Si no se pudo guardar, la visita no queda abierta en el teléfono.
    final result = await _enqueuer.enqueueEntry(
      visitaId: visitaId,
      ownerId: pileteroId,
      cuentaId: cuentaId,
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
    );
    if (result.isFailure) {
      await _localCache.registrarSalida();
      throw VisitaNotSavedException(result.error.message);
    }

    return Ingreso(
      id: _uuid.v4(),
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: IngresoTipo.entrada,
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
      registradoOffline: result.value,
    );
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

    _logger.info('registrarSalida (motor)', ctx: {
      'visitaId': visitaId,
      'cuentaId': cuentaId,
    });

    // 1. Encolar en el motor. Si no se pudo guardar, la visita sigue abierta y
    //    el piletero puede volver a intentar (encolar dos veces es inocuo).
    final result = await _enqueuer.enqueueExit(
      visitaId: visitaId,
      ownerId: pileteroId,
      cuentaId: cuentaId,
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
    );
    if (result.isFailure) {
      throw VisitaNotSavedException(result.error.message);
    }

    // 2. Limpiar cache local (UI optimista)
    final visitaAnterior = await _localCache.registrarSalida();
    _logger.info('Salida encolada', ctx: {
      'duracion': visitaAnterior?.duracionFormateada,
    });

    return Ingreso(
      id: _uuid.v4(),
      visitaId: visitaId,
      pileteroId: pileteroId,
      cuentaId: cuentaId,
      tipo: IngresoTipo.salida,
      timestamp: timestamp,
      latitud: latitud,
      longitud: longitud,
      registradoOffline: result.value,
    );
  }

  // ===========================================================================
  // Utilidades
  // ===========================================================================

  /// Obtiene la visita activa desde el cache local (sin consultar remoto).
  VisitaActiva? get visitaActivaLocal => _localCache.visitaActiva;

  /// Verifica si hay visita activa en cache local.
  bool get hasVisitaActivaLocal => _localCache.hasVisitaActiva;

  /// La visita activa tal como la dice el cache local.
  Visita _fromCache(VisitaActiva cached) => Visita(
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
