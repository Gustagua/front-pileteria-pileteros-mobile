// lib/data/repositories/visita_repository_impl.dart
//
// Implementación del repositorio de visitas usando Supabase.

import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo, Visita;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../domain/repositories/visita_repository.dart';
import '../../infra/logging/logger_port.dart';

/// Implementación de VisitaRepository usando Supabase.
class VisitaRepositoryImpl implements VisitaRepository {
  VisitaRepositoryImpl({
    required SupabaseClient supabase,
    LoggerPort? logger,
  })  : _supabase = supabase,
        _logger = logger ?? const NullLogger();

  final SupabaseClient _supabase;
  final LoggerPort _logger;
  static const _uuid = Uuid();

  @override
  Future<Visita?> getVisitaActiva(String pileteroId) async {
    _logger.debug('getVisitaActiva', ctx: {'pileteroId': pileteroId});

    try {
      // Buscar la entrada más reciente que no tenga salida correspondiente
      final response = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .eq('piletero_id', pileteroId)
          .eq('tipo', 'entrada')
          .order('timestamp', ascending: false)
          .limit(10); // Solo las últimas 10 para verificar

      final entradas = (response as List<dynamic>)
          .map((e) => Ingreso.fromJson(e as Map<String, dynamic>))
          .toList();

      // Para cada entrada, verificar si tiene salida
      for (final entrada in entradas) {
        final salidaResponse = await _supabase
            .schema('pileteria')
            .from('ingresos')
            .select()
            .eq('visita_id', entrada.visitaId)
            .eq('tipo', 'salida')
            .maybeSingle();

        if (salidaResponse == null) {
          // No tiene salida, es visita activa
          _logger.debug('Visita activa encontrada', ctx: {
            'visitaId': entrada.visitaId,
            'cuentaId': entrada.cuentaId,
          });
          return Visita(id: entrada.visitaId, entrada: entrada);
        }
      }

      _logger.debug('No hay visita activa');
      return null;
    } catch (e, stack) {
      _logger.error('Error obteniendo visita activa', exception: e, stackTrace: stack);
      rethrow;
    }
  }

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
    _logger.info('registrarEntrada', ctx: {
      'visitaId': visitaId,
      'pileteroId': pileteroId,
      'cuentaId': cuentaId,
    });

    try {
      final ingreso = Ingreso(
        id: _uuid.v4(),
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        tipo: IngresoTipo.entrada,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );

      await _supabase.schema('pileteria').from('ingresos').insert(ingreso.toJson());

      _logger.info('Entrada registrada exitosamente', ctx: {
        'ingresoId': ingreso.id,
        'visitaId': visitaId,
      });

      return ingreso;
    } catch (e, stack) {
      _logger.error('Error registrando entrada', exception: e, stackTrace: stack);
      rethrow;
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
    _logger.info('registrarSalida', ctx: {
      'visitaId': visitaId,
      'pileteroId': pileteroId,
    });

    try {
      // Obtener la entrada para saber la cuenta
      final entradaResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .eq('visita_id', visitaId)
          .eq('tipo', 'entrada')
          .single();

      final entrada = Ingreso.fromJson(entradaResponse);

      final ingreso = Ingreso(
        id: _uuid.v4(),
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: entrada.cuentaId,
        tipo: IngresoTipo.salida,
        timestamp: timestamp,
        latitud: latitud,
        longitud: longitud,
      );

      await _supabase.schema('pileteria').from('ingresos').insert(ingreso.toJson());

      _logger.info('Salida registrada exitosamente', ctx: {
        'ingresoId': ingreso.id,
        'visitaId': visitaId,
        'duracion': timestamp.difference(entrada.timestamp).inMinutes,
      });

      return ingreso;
    } catch (e, stack) {
      _logger.error('Error registrando salida', exception: e, stackTrace: stack);
      rethrow;
    }
  }

  @override
  Future<List<Visita>> getHistorialVisitas({
    required String pileteroId,
    int limit = 20,
    int offset = 0,
  }) async {
    _logger.debug('getHistorialVisitas', ctx: {
      'pileteroId': pileteroId,
      'limit': limit,
      'offset': offset,
    });

    try {
      // Obtener todas las entradas del piletero
      final entradasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .eq('piletero_id', pileteroId)
          .eq('tipo', 'entrada')
          .order('timestamp', ascending: false)
          .range(offset, offset + limit - 1);

      final entradas = (entradasResponse as List<dynamic>)
          .map((e) => Ingreso.fromJson(e as Map<String, dynamic>))
          .toList();

      if (entradas.isEmpty) return [];

      // Obtener las salidas correspondientes
      final visitaIds = entradas.map((e) => e.visitaId).toList();
      final salidasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .inFilter('visita_id', visitaIds)
          .eq('tipo', 'salida');

      final salidasMap = <String, Ingreso>{};
      for (final s in (salidasResponse as List<dynamic>)) {
        final salida = Ingreso.fromJson(s as Map<String, dynamic>);
        salidasMap[salida.visitaId] = salida;
      }

      // Combinar en visitas
      return entradas.map((entrada) {
        return Visita(
          id: entrada.visitaId,
          entrada: entrada,
          salida: salidasMap[entrada.visitaId],
        );
      }).toList();
    } catch (e, stack) {
      _logger.error('Error obteniendo historial', exception: e, stackTrace: stack);
      rethrow;
    }
  }

  @override
  Future<List<Visita>> getVisitasPorRango({
    required String pileteroId,
    required DateTime desde,
    required DateTime hasta,
  }) async {
    _logger.debug('getVisitasPorRango', ctx: {
      'pileteroId': pileteroId,
      'desde': desde.toIso8601String(),
      'hasta': hasta.toIso8601String(),
    });

    try {
      final entradasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .eq('piletero_id', pileteroId)
          .eq('tipo', 'entrada')
          .gte('timestamp', desde.toIso8601String())
          .lte('timestamp', hasta.toIso8601String())
          .order('timestamp', ascending: false);

      final entradas = (entradasResponse as List<dynamic>)
          .map((e) => Ingreso.fromJson(e as Map<String, dynamic>))
          .toList();

      if (entradas.isEmpty) return [];

      final visitaIds = entradas.map((e) => e.visitaId).toList();
      final salidasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .inFilter('visita_id', visitaIds)
          .eq('tipo', 'salida');

      final salidasMap = <String, Ingreso>{};
      for (final s in (salidasResponse as List<dynamic>)) {
        final salida = Ingreso.fromJson(s as Map<String, dynamic>);
        salidasMap[salida.visitaId] = salida;
      }

      return entradas.map((entrada) {
        return Visita(
          id: entrada.visitaId,
          entrada: entrada,
          salida: salidasMap[entrada.visitaId],
        );
      }).toList();
    } catch (e, stack) {
      _logger.error('Error obteniendo visitas por rango', exception: e, stackTrace: stack);
      rethrow;
    }
  }

  @override
  Future<List<Visita>> getVisitasPorCuenta({
    required String cuentaId,
    int limit = 20,
    int offset = 0,
  }) async {
    _logger.debug('getVisitasPorCuenta', ctx: {
      'cuentaId': cuentaId,
      'limit': limit,
      'offset': offset,
    });

    try {
      final entradasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .eq('cuenta_id', cuentaId)
          .eq('tipo', 'entrada')
          .order('timestamp', ascending: false)
          .range(offset, offset + limit - 1);

      final entradas = (entradasResponse as List<dynamic>)
          .map((e) => Ingreso.fromJson(e as Map<String, dynamic>))
          .toList();

      if (entradas.isEmpty) return [];

      final visitaIds = entradas.map((e) => e.visitaId).toList();
      final salidasResponse = await _supabase
          .schema('pileteria')
          .from('ingresos')
          .select()
          .inFilter('visita_id', visitaIds)
          .eq('tipo', 'salida');

      final salidasMap = <String, Ingreso>{};
      for (final s in (salidasResponse as List<dynamic>)) {
        final salida = Ingreso.fromJson(s as Map<String, dynamic>);
        salidasMap[salida.visitaId] = salida;
      }

      return entradas.map((entrada) {
        return Visita(
          id: entrada.visitaId,
          entrada: entrada,
          salida: salidasMap[entrada.visitaId],
        );
      }).toList();
    } catch (e, stack) {
      _logger.error('Error obteniendo visitas por cuenta', exception: e, stackTrace: stack);
      rethrow;
    }
  }
}
