// lib/infra/cache/visita_state_cache.dart
//
// Cache local del estado de visita activa del piletero.
// Permite saber si hay una visita en curso aunque no haya conexión.

import 'package:hive/hive.dart';

part 'visita_state_cache.g.dart';

/// Duración máxima de una visita activa antes de auto-expirar.
///
/// Si el piletero no registra salida en este tiempo, la visita se
/// considera expirada y se limpia del cache automáticamente.
const _maxVisitaDuration = Duration(hours: 24);

/// Estado de la visita activa guardado localmente.
///
/// Esto es INDEPENDIENTE de la cola de sync. La cola maneja la subida
/// a Supabase, mientras este cache mantiene el estado local para la UI.
@HiveType(typeId: 65)
class VisitaActiva extends HiveObject {
  VisitaActiva({
    required this.visitaId,
    required this.cuentaId,
    required this.cuentaNombre,
    required this.pileteroId,
    required this.entradaTimestamp,
  });

  /// ID único de la visita (UUID, compartido con la cola).
  @HiveField(0)
  final String visitaId;

  /// ID de la cuenta/hotel donde está el piletero.
  @HiveField(1)
  final String cuentaId;

  /// Nombre del hotel (para mostrar en UI sin necesidad de catálogo).
  @HiveField(2)
  final String cuentaNombre;

  /// ID del piletero.
  @HiveField(3)
  final String pileteroId;

  /// Timestamp de entrada.
  @HiveField(4)
  final DateTime entradaTimestamp;

  /// HiveField(5) reservado (antes: observacionEntrada, eliminado).
  /// Se mantiene para no romper deserialización de datos existentes.
  @HiveField(5)
  final String? observacionEntrada;

  /// Duración desde la entrada hasta ahora.
  Duration get duracion => DateTime.now().difference(entradaTimestamp);

  /// Duración formateada (ej: "2h 30m").
  String get duracionFormateada {
    final d = duracion;
    if (d.inHours > 0) {
      return '${d.inHours}h ${d.inMinutes.remainder(60)}m';
    }
    return '${d.inMinutes}m';
  }

  @override
  String toString() =>
      'VisitaActiva(cuentaNombre: $cuentaNombre, entrada: $entradaTimestamp)';
}

/// Servicio para manejar el cache de visita activa.
///
/// Uso:
/// ```dart
/// final cache = VisitaStateCache(box: hiveConfig.visitaStateBox);
/// 
/// // Registrar entrada
/// cache.registrarEntrada(
///   visitaId: uuid,
///   cuentaId: '123',
///   cuentaNombre: 'Hotel Paraíso',
///   pileteroId: 'p-456',
/// );
/// 
/// // Consultar
/// if (cache.hasVisitaActiva) {
///   print('En: ${cache.visitaActiva!.cuentaNombre}');
/// }
/// 
/// // Registrar salida
/// cache.registrarSalida();
/// ```
class VisitaStateCache {
  VisitaStateCache({required Box<VisitaActiva> box}) : _box = box;

  final Box<VisitaActiva> _box;
  static const _key = 'visita_activa';

  /// Obtiene la visita activa actual, si existe.
  ///
  /// Auto-expira visitas de más de 24h: si la entrada fue hace
  /// más de [_maxVisitaDuration], se limpia automáticamente.
  VisitaActiva? get visitaActiva {
    final v = _box.get(_key);
    if (v != null && v.duracion > _maxVisitaDuration) {
      // Expirada: limpiar silenciosamente
      _box.delete(_key);
      return null;
    }
    return v;
  }

  /// Verifica si hay una visita activa (no expirada).
  bool get hasVisitaActiva => visitaActiva != null;

  /// ID de la visita activa (para vincular con la cola).
  String? get visitaActivaId => visitaActiva?.visitaId;

  /// Cuenta donde está el piletero actualmente.
  String? get cuentaActivaId => visitaActiva?.cuentaId;

  /// Nombre del hotel actual (para UI).
  String? get cuentaActivaNombre => visitaActiva?.cuentaNombre;

  /// Registra una nueva entrada.
  ///
  /// Throws si ya hay una visita activa (debe cerrar primero).
  Future<void> registrarEntrada({
    required String visitaId,
    required String cuentaId,
    required String cuentaNombre,
    required String pileteroId,
  }) async {
    if (hasVisitaActiva) {
      throw StateError(
        'Ya hay una visita activa en ${visitaActiva!.cuentaNombre}. '
        'Debe registrar salida antes de una nueva entrada.',
      );
    }

    final visita = VisitaActiva(
      visitaId: visitaId,
      cuentaId: cuentaId,
      cuentaNombre: cuentaNombre,
      pileteroId: pileteroId,
      entradaTimestamp: DateTime.now(),
    );

    await _box.put(_key, visita);
  }

  /// Registra la salida y limpia el estado.
  ///
  /// Retorna la visita que estaba activa (para logging/analytics).
  Future<VisitaActiva?> registrarSalida() async {
    final visita = visitaActiva;
    await _box.delete(_key);
    return visita;
  }

  /// Limpia el estado (para logout o reset).
  Future<void> clear() async {
    await _box.clear();
  }
}
