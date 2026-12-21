// lib/domain/repositories/visita_repository.dart
//
// Repositorio de visitas (check-in/check-out) del piletero.

import 'package:gustagua_core/gustagua_core.dart' show Ingreso, Visita;

/// La entrada o la salida no se pudo guardar en el teléfono: no quedó
/// registrada y no se muestra como hecha. [message] dice qué pasó y qué hacer.
class VisitaNotSavedException implements Exception {
  const VisitaNotSavedException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Repositorio para gestionar visitas del piletero.
///
/// Las visitas representan el registro de entrada/salida a una cuenta (hotel).
/// Cada visita tiene un ID único compartido entre entrada y salida.
abstract interface class VisitaRepository {
  /// Obtiene la visita activa del piletero actual (entrada sin salida).
  ///
  /// Retorna `null` si no hay visita activa.
  Future<Visita?> getVisitaActiva(String pileteroId);

  /// Registra una entrada (check-in) a una cuenta.
  ///
  /// - [visitaId] ID único de la visita (UUID generado por el cliente).
  /// - [pileteroId] ID del piletero.
  /// - [cuentaId] ID de la cuenta/hotel.
  /// - [timestamp] Momento del check-in.
  /// - [latitud], [longitud] Ubicación GPS opcional.
  ///
  /// Retorna el [Ingreso] creado.
  Future<Ingreso> registrarEntrada({
    required String visitaId,
    required String pileteroId,
    required String cuentaId,
    required DateTime timestamp,
    String? cuentaNombre,
    double? latitud,
    double? longitud,
  });

  /// Registra una salida (check-out) de la visita activa.
  ///
  /// - [visitaId] ID de la visita (debe coincidir con la entrada).
  /// - [pileteroId] ID del piletero.
  /// - [timestamp] Momento del check-out.
  /// - [latitud], [longitud] Ubicación GPS opcional.
  ///
  /// Retorna el [Ingreso] de salida creado.
  Future<Ingreso> registrarSalida({
    required String visitaId,
    required String pileteroId,
    required DateTime timestamp,
    double? latitud,
    double? longitud,
  });

  /// Obtiene el historial de visitas del piletero.
  ///
  /// [limit] Número máximo de visitas a obtener.
  /// [offset] Para paginación.
  /// 
  /// Retorna lista ordenada por fecha descendente.
  Future<List<Visita>> getHistorialVisitas({
    required String pileteroId,
    int limit = 20,
    int offset = 0,
  });

  /// Obtiene las visitas de un piletero en un rango de fechas.
  Future<List<Visita>> getVisitasPorRango({
    required String pileteroId,
    required DateTime desde,
    required DateTime hasta,
  });

  /// Obtiene las visitas a una cuenta específica.
  Future<List<Visita>> getVisitasPorCuenta({
    required String cuentaId,
    int limit = 20,
    int offset = 0,
  });
}
