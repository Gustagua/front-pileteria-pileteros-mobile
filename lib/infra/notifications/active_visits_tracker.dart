import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart' show ConsoleLogger;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'visit_notification_service.dart';

/// Estado de una piscina durante una visita.
class PoolStatus {
  const PoolStatus({required this.nombre, required this.estado});

  final String nombre;

  /// Color: 'gris' | 'celeste' | 'verde' | 'amarillo' | 'rojo'
  final String estado;
}

/// Estado de una visita activa o recientemente completada.
class ActiveVisitState {
  ActiveVisitState({
    required this.visitaId,
    required this.cuentaId,
    required this.cuentaNombre,
    required this.pileteroId,
    required this.pileteroNombre,
    required this.entradaTimestamp,
    this.salidaTimestamp,
    this.pools = const [],
  });

  final String visitaId;
  final String cuentaId;
  final String cuentaNombre;
  final String pileteroId;
  final String pileteroNombre;
  final DateTime entradaTimestamp;
  DateTime? salidaTimestamp;
  List<PoolStatus> pools;

  bool get isActiva => salidaTimestamp == null;

  Duration? get duracion => salidaTimestamp?.difference(entradaTimestamp);

  String get horaEntrada =>
      '${entradaTimestamp.hour.toString().padLeft(2, '0')}:${entradaTimestamp.minute.toString().padLeft(2, '0')}';

  String? get horaSalida => salidaTimestamp != null
      ? '${salidaTimestamp!.hour.toString().padLeft(2, '0')}:${salidaTimestamp!.minute.toString().padLeft(2, '0')}'
      : null;

  String? get duracionFormateada {
    final d = duracion;
    if (d == null) return null;
    final h = d.inHours;
    final m = d.inMinutes % 60;
    if (h == 0) return '${m}m';
    if (m == 0) return '${h}h';
    return '${h}h ${m}m';
  }

  int get completedCount => pools.where((p) => p.estado != 'gris').length;
}

/// Mapea estado de reporte a color de cuadradito.
String _estadoToColor(String? estado) {
  switch (estado) {
    case 'excelente':
    case 'bueno':
      return 'verde';
    case 'regular':
      return 'amarillo';
    case 'malo':
    case 'muy_malo':
      return 'rojo';
    default:
      return 'gris';
  }
}

/// Tracker de visitas activas para supervisores.
///
/// Suscribe a Supabase Realtime en:
/// - `pileteria.ingresos` INSERT → detecta entrada/salida
/// - `pileteria.reportes` INSERT → detecta progreso de piletas
///
/// Mantiene un mapa de visitas activas y notifica cambios via [ChangeNotifier].
/// También actualiza la notificación push ongoing cuando cambia el estado.
///
/// Solo funciona en foreground (WebSocket no sobrevive background en Android).
class ActiveVisitsTracker extends ChangeNotifier {
  ActiveVisitsTracker({
    required this.supervisorId,
    required this.cuentaIds,
  });

  final String supervisorId;
  final List<String> cuentaIds;

  final _logger = ConsoleLogger(tag: 'VisitTracker');
  final Map<String, ActiveVisitState> _visits = {};

  RealtimeChannel? _ingresosChannel;
  RealtimeChannel? _reportesChannel;
  bool _disposed = false;
  bool _initialSubscribeSeen = false;

  /// Visitas activas (en curso).
  List<ActiveVisitState> get activeVisits => _visits.values
      .where((v) => v.isActiva)
      .toList()
    ..sort((a, b) => b.entradaTimestamp.compareTo(a.entradaTimestamp));

  /// Visitas completadas hace menos de 2 horas.
  List<ActiveVisitState> get recentlyCompleted => _visits.values
      .where((v) =>
          !v.isActiva &&
          DateTime.now().difference(v.salidaTimestamp!).inHours < 2)
      .toList()
    ..sort((a, b) =>
        b.salidaTimestamp!.compareTo(a.salidaTimestamp!));

  /// Todas las visitas del tracker.
  Map<String, ActiveVisitState> get allVisits =>
      Map.unmodifiable(_visits);

  /// Inicia las suscripciones Realtime y carga visitas activas del día.
  Future<void> start() async {
    if (cuentaIds.isEmpty) {
      _logger.debug('No cuentas assigned, skipping tracker');
      return;
    }

    _logger.info('Starting visit tracker', ctx: {
      'supervisor': supervisorId,
      'cuentas': cuentaIds.length,
    });

    // Cargar visitas activas del día
    await _loadTodayVisits();

    // Suscribir a cambios en tiempo real
    _subscribeToIngresos();
    _subscribeToReportes();
  }

  /// Carga las visitas del día actual.
  Future<void> _loadTodayVisits() async {
    try {
      final supabase = Supabase.instance.client;
      final today = DateTime.now();
      final todayStart = DateTime(today.year, today.month, today.day);

      // Obtener ingresos de hoy para las cuentas del supervisor
      final response = await supabase
          .schema('pileteria')
          .from('ingresos')
          .select('visita_id, piletero_id, cuenta_id, tipo, timestamp')
          .inFilter('cuenta_id', cuentaIds)
          .gte('timestamp', todayStart.toIso8601String())
          .order('timestamp');

      // Obtener nombres de pileteros y cuentas
      final profiles = <String, String>{};
      final cuentas = <String, String>{};

      final pileteroIds = (response as List)
          .map((r) => r['piletero_id'] as String)
          .toSet();
      final cuentaIdsFromData = (response)
          .map((r) => r['cuenta_id'] as String)
          .toSet();

      if (pileteroIds.isNotEmpty) {
        final profilesData = await supabase
            .schema('worker')
            .from('profiles')
            .select('id, nombre, apellido')
            .inFilter('id', pileteroIds.toList());

        for (final p in profilesData as List) {
          final nombre = p['nombre'] as String? ?? '';
          final apellido = p['apellido'] as String? ?? '';
          profiles[p['id'] as String] = '$nombre $apellido'.trim();
        }
      }

      if (cuentaIdsFromData.isNotEmpty) {
        final cuentasData = await supabase
            .schema('clients')
            .from('cuentas')
            .select('id, nombre')
            .inFilter('id', cuentaIdsFromData.toList());

        for (final c in cuentasData as List) {
          cuentas[c['id'] as String] = c['nombre'] as String? ?? '';
        }
      }

      // Construir estado de visitas
      for (final ingreso in response) {
        final visitaId = ingreso['visita_id'] as String;
        final tipo = ingreso['tipo'] as String;
        final timestamp = DateTime.parse(ingreso['timestamp'] as String);
        final pileteroId = ingreso['piletero_id'] as String;
        final cuentaId = ingreso['cuenta_id'] as String;

        if (tipo == 'entrada') {
          _visits[visitaId] = ActiveVisitState(
            visitaId: visitaId,
            cuentaId: cuentaId,
            cuentaNombre: cuentas[cuentaId] ?? '',
            pileteroId: pileteroId,
            pileteroNombre: profiles[pileteroId] ?? '',
            entradaTimestamp: timestamp,
          );
        } else if (tipo == 'salida' && _visits.containsKey(visitaId)) {
          _visits[visitaId]!.salidaTimestamp = timestamp;
        }
      }

      // Cargar pool status para visitas activas
      for (final visit in _visits.values.where((v) => v.isActiva)) {
        await _loadPoolStatus(visit);
      }

      if (!_disposed) notifyListeners();
      _logger.info('Loaded ${_visits.length} visits for today');
    } catch (e) {
      _logger.error('Error loading today visits', ctx: {
        'error': e.toString(),
      });
    }
  }

  /// Carga el estado de las piletas para una visita.
  Future<void> _loadPoolStatus(ActiveVisitState visit) async {
    try {
      final supabase = Supabase.instance.client;

      // Piscinas activas de la cuenta
      final piscinas = await supabase
          .schema('pileteria')
          .from('piscinas')
          .select('id, nombre')
          .eq('cuenta_id', visit.cuentaId)
          .eq('activo', true)
          .order('nombre');

      // Reportes de esta visita
      final reportes = await supabase
          .schema('pileteria')
          .from('reportes')
          .select('piscina_id, estado')
          .eq('piletero_id', visit.pileteroId)
          .gte('realizado_en', visit.entradaTimestamp.toIso8601String());

      final reporteMap = <int, String>{};
      for (final r in reportes as List) {
        reporteMap[r['piscina_id'] as int] = r['estado'] as String;
      }

      visit.pools = (piscinas as List).map((p) {
        final estado = reporteMap[p['id'] as int];
        return PoolStatus(
          nombre: p['nombre'] as String,
          estado: _estadoToColor(estado),
        );
      }).toList();
    } catch (e) {
      _logger.error('Error loading pool status', ctx: {
        'visita_id': visit.visitaId,
        'error': e.toString(),
      });
    }
  }

  /// Suscribe a INSERT en pileteria.ingresos para las cuentas del supervisor.
  void _subscribeToIngresos() {
    final supabase = Supabase.instance.client;

    _ingresosChannel = supabase
        .channel('visit-tracker-ingresos:$supervisorId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'pileteria',
          table: 'ingresos',
          callback: (payload) {
            _handleNewIngreso(payload.newRecord);
          },
        )
        .subscribe((status, [error]) {
      _logger.debug('Ingresos realtime: $status', ctx: {
        'error': error?.toString(),
      });
      // Full-sync al reconectar: el WebSocket puede haber perdido eventos
      // mientras estaba desconectado (ej. cambio WiFi ↔ 4G).
      // Saltear el primer evento subscribed para evitar resync duplicado.
      if (status == RealtimeSubscribeStatus.subscribed) {
        if (!_initialSubscribeSeen) {
          _initialSubscribeSeen = true;
        } else {
          unawaited(_resyncOnReconnect());
        }
      }
    });
  }

  /// Re-carga visitas del día tras reconexión para recuperar eventos perdidos.
  Future<void> _resyncOnReconnect() async {
    if (_disposed) return;
    try {
      await _loadTodayVisits();
    } catch (e) {
      _logger.error('Error en resync tras reconexión', ctx: {
        'error': e.toString(),
      });
    }
  }

  /// Suscribe a INSERT en pileteria.reportes para detectar progreso.
  void _subscribeToReportes() {
    final supabase = Supabase.instance.client;

    _reportesChannel = supabase
        .channel('visit-tracker-reportes:$supervisorId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'pileteria',
          table: 'reportes',
          callback: (payload) {
            _handleNewReporte(payload.newRecord);
          },
        )
        .subscribe((status, [error]) {
      _logger.debug('Reportes realtime: $status', ctx: {
        'error': error?.toString(),
      });
    });
  }

  /// Procesa un nuevo ingreso recibido via Realtime.
  Future<void> _handleNewIngreso(Map<String, dynamic> record) async {
    final cuentaId = record['cuenta_id'] as String?;
    if (cuentaId == null || !cuentaIds.contains(cuentaId)) return;

    // No procesar los ingresos del propio supervisor
    final pileteroId = record['piletero_id'] as String?;
    if (pileteroId == supervisorId) return;

    final visitaId = record['visita_id'] as String? ?? '';
    final tipo = record['tipo'] as String? ?? '';
    final timestamp = DateTime.tryParse(record['timestamp'] as String? ?? '') ??
        DateTime.now();

    if (tipo == 'entrada') {
      // Obtener nombre del piletero y cuenta
      final supabase = Supabase.instance.client;
      String pileteroNombre = '';
      String cuentaNombre = '';

      try {
        final profile = await supabase
            .schema('worker')
            .from('profiles')
            .select('nombre, apellido')
            .eq('id', pileteroId!)
            .single();
        pileteroNombre =
            '${profile['nombre'] ?? ''} ${profile['apellido'] ?? ''}'.trim();
      } catch (e) {
        // El nombre es decorativo: la visita se muestra igual sin él.
        _logger.warn('Could not load piletero name', ctx: {'error': e.toString()});
      }

      try {
        final cuenta = await supabase
            .schema('clients')
            .from('cuentas')
            .select('nombre')
            .eq('id', cuentaId)
            .single();
        cuentaNombre = cuenta['nombre'] as String? ?? '';
      } catch (e) {
        // Igual que el nombre del piletero: se muestra la visita sin él.
        _logger.warn('Could not load cuenta name', ctx: {'error': e.toString()});
      }

      final visit = ActiveVisitState(
        visitaId: visitaId,
        cuentaId: cuentaId,
        cuentaNombre: cuentaNombre,
        pileteroId: pileteroId!,
        pileteroNombre: pileteroNombre,
        entradaTimestamp: timestamp,
      );

      // Cargar pool status inicial
      await _loadPoolStatus(visit);
      _visits[visitaId] = visit;
    } else if (tipo == 'salida' && _visits.containsKey(visitaId)) {
      _visits[visitaId]!.salidaTimestamp = timestamp;
    }

    if (!_disposed) notifyListeners();
  }

  /// Procesa un nuevo reporte recibido via Realtime.
  Future<void> _handleNewReporte(Map<String, dynamic> record) async {
    final pileteroId = record['piletero_id'] as String?;
    if (pileteroId == null) return;

    // Buscar la visita activa de este piletero
    final visit = _visits.values.where((v) =>
        v.isActiva && v.pileteroId == pileteroId).firstOrNull;

    if (visit == null) return;

    // Recargar todo el pool status
    await _loadPoolStatus(visit);

    if (!_disposed) notifyListeners();

    // Actualizar la notificación push ongoing con el progreso
    _updateVisitNotification(visit);
  }

  /// Actualiza la notificación push ongoing de una visita con nuevo progreso.
  void _updateVisitNotification(ActiveVisitState visit) {
    final emojis = visit.pools.map((p) {
      switch (p.estado) {
        case 'verde':
          return '🟢';
        case 'amarillo':
          return '🟡';
        case 'rojo':
          return '🔴';
        default:
          return '⬜';
      }
    }).join('');

    final body =
        'Ingresó a las ${visit.horaEntrada}\n$emojis  ${visit.completedCount}/${visit.pools.length} piletas';

    VisitNotificationService.showOrUpdate(VisitNotificationData(
      visitaId: visit.visitaId,
      cuentaNombre: visit.cuentaNombre,
      pileteroNombre: visit.pileteroNombre,
      title: '${visit.cuentaNombre} · ${visit.pileteroNombre}',
      body: body,
      isActiva: true,
      isFirstShow: false,
    ));
  }

  @override
  void dispose() {
    _disposed = true;
    _ingresosChannel?.unsubscribe();
    _reportesChannel?.unsubscribe();
    _visits.clear();
    super.dispose();
  }
}
