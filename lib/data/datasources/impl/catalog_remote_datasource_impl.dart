import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:http/http.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../infra/logging/logger_port.dart';
import '../catalog_datasource.dart';

/// Implementación de CatalogRemoteDataSource usando Supabase.
///
/// Maneja la comunicación con el servidor para obtener datos de catálogos.
/// Utiliza los schemas correctos de Supabase (pileteria, stock, worker).
class CatalogRemoteDataSourceImpl implements CatalogRemoteDataSource {
  CatalogRemoteDataSourceImpl({
    SupabaseClient? supabaseClient,
    LoggerPort? logger,
  })  : _explicitClient = supabaseClient,
        _logger = logger ?? const NullLogger();

  /// Cliente pasado explícitamente (para testing).
  final SupabaseClient? _explicitClient;
  final LoggerPort _logger;

  /// Obtiene el cliente de Supabase de forma lazy.
  /// Esto evita el error de acceder a Supabase.instance antes de inicializar.
  SupabaseClient get _supabase => _explicitClient ?? Supabase.instance.client;

  // Helpers para acceder a schemas específicos
  SupabaseQueryBuilder _pileteria(String table) =>
      _supabase.schema('pileteria').from(table);
  SupabaseQueryBuilder _stock(String table) =>
      _supabase.schema('stock').from(table);
  SupabaseQueryBuilder _worker(String table) =>
      _supabase.schema('worker').from(table);
  SupabaseQueryBuilder _clients(String table) =>
      _supabase.schema('clients').from(table);

  // ══════════════════════════════════════════════════════════════════════════
  // PISCINAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Piscina>> fetchPiscinas(String userId) async {
    _logger.debug('fetchPiscinas: iniciando', ctx: {'userId': userId});

    try {
      // Obtener las cuentas asignadas al usuario (schema: worker)
      final userCuentas = await _worker('user_cuentas')
          .select('cuenta_id')
          .eq('user_id', userId);

      final cuentaIds =
          (userCuentas as List).map((e) => e['cuenta_id'] as String).toList();

      if (cuentaIds.isEmpty) {
        _logger.debug('fetchPiscinas: sin cuentas asignadas');
        return [];
      }

      _logger.debug('fetchPiscinas: cuentas encontradas', ctx: {
        'count': cuentaIds.length,
      });

      // Obtener piscinas de esas cuentas (schema: pileteria)
      final response = await _pileteria('piscinas')
          .select()
          .inFilter('cuenta_id', cuentaIds)
          .eq('activo', true)
          .order('nombre');

      final piscinas = (response as List)
          .map((json) => Piscina.fromJson(json as Map<String, dynamic>))
          .toList();

      _logger.info('fetchPiscinas: completado', ctx: {
        'count': piscinas.length,
      });

      return piscinas;
    } catch (e) {
      _logger.error('fetchPiscinas: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }

  @override
  Future<Piscina?> fetchPiscinaById(String id) async {
    final intId = int.tryParse(id);
    if (intId == null) return null;

    final response =
        await _pileteria('piscinas').select().eq('id', intId).maybeSingle();

    if (response == null) return null;
    return Piscina.fromJson(response);
  }

  // ══════════════════════════════════════════════════════════════════════════
  // PROPIEDADES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Propiedad>> fetchPropiedades() async {
    _logger.debug('fetchPropiedades: iniciando');

    final response = await _pileteria('propiedades')
        .select()
        .eq('activo', true)
        .order('nombre');

    final items = (response as List)
        .map((json) => Propiedad.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchPropiedades: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<PropiedadPiscina>> fetchPropiedadesByPiscina(
    String piscinaId,
  ) async {
    final intId = int.tryParse(piscinaId);
    if (intId == null) return [];

    final response = await _pileteria('propiedades_piscina')
        .select()
        .eq('piscina_id', intId);

    return (response as List)
        .map((json) => PropiedadPiscina.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<PropiedadPiscina>> fetchAllPropiedadesPiscina() async {
    _logger.debug('fetchAllPropiedadesPiscina: iniciando');

    final response = await _pileteria('propiedades_piscina').select();

    final items = (response as List)
        .map((json) => PropiedadPiscina.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchAllPropiedadesPiscina: completado',
        ctx: {'count': items.length});
    return items;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // TAREAS
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Tarea>> fetchTareas() async {
    _logger.debug('fetchTareas: iniciando');

    final response =
        await _pileteria('tareas').select().eq('activo', true).order('orden');

    final items = (response as List)
        .map((json) => Tarea.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchTareas: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<TareaPiscina>> fetchTareasByPiscina(String piscinaId) async {
    final intId = int.tryParse(piscinaId);
    if (intId == null) return [];

    final response =
        await _pileteria('tareas_piscina').select().eq('piscina_id', intId);

    return (response as List)
        .map((json) => TareaPiscina.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<List<TareaPiscina>> fetchAllTareasPiscina() async {
    _logger.debug('fetchAllTareasPiscina: iniciando');

    final response = await _pileteria('tareas_piscina').select();

    final items = (response as List)
        .map((json) => TareaPiscina.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchAllTareasPiscina: completado',
        ctx: {'count': items.length});
    return items;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // STOCK (MARCAS E ITEMS)
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Marca>> fetchMarcas() async {
    _logger.debug('fetchMarcas: iniciando');

    final response =
        await _stock('marcas').select().eq('activo', true).order('nombre');

    final items = (response as List)
        .map((json) => Marca.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchMarcas: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<Item>> fetchItems() async {
    _logger.debug('fetchItems: iniciando');

    final response =
        await _stock('items').select().eq('activo', true).order('nombre');

    final items = (response as List)
        .map((json) => Item.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchItems: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<UnidadMedida>> fetchUnidades() async {
    _logger.debug('fetchUnidades: iniciando');

    final response = await _stock('unidades_medida')
        .select()
        .eq('activo', true)
        .order('nombre');

    final items = (response as List)
        .map((json) => UnidadMedida.fromJson(json as Map<String, dynamic>))
        .toList();

    _logger.info('fetchUnidades: completado', ctx: {'count': items.length});
    return items;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<MedicionTipo>> fetchMedicionTipos() async {
    _logger.debug('fetchMedicionTipos: iniciando');

    final response = await _pileteria('medicion_tipos').select().order('orden');

    final items = (response as List).map((json) {
      final j = json as Map<String, dynamic>;
      return MedicionTipo(
        id: j['id'] as int,
        codigo: j['codigo'] as String,
        nombre: j['nombre'] as String,
        unidad: j['unidad'] as String?,
        tipoValor: j['tipo_dato'] as String,
        enumValores: j['opciones_enum'] != null
            ? (j['opciones_enum'] as List).cast<String>()
            : null,
        valorMin: (j['valor_min'] as num?)?.toDouble(),
        valorMax: (j['valor_max'] as num?)?.toDouble(),
        rangos: MedicionRangos(
          rangoCriticoBajo: (j['rango_critico_bajo'] as num?)?.toDouble(),
          rangoWarningBajo: (j['rango_warning_bajo'] as num?)?.toDouble(),
          rangoIdealMin: (j['rango_ideal_min'] as num?)?.toDouble(),
          rangoIdealMax: (j['rango_ideal_max'] as num?)?.toDouble(),
          rangoWarningAlto: (j['rango_warning_alto'] as num?)?.toDouble(),
          rangoCriticoAlto: (j['rango_critico_alto'] as num?)?.toDouble(),
        ),
        icono: j['icono'] as String?,
        orden: j['orden'] as int? ?? 0,
        activo: j['activo'] as bool? ?? true,
        createdAt: DateTime.parse(j['created_at'] as String),
        updatedAt: DateTime.parse(j['updated_at'] as String),
      );
    }).toList();

    _logger
        .info('fetchMedicionTipos: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<PropiedadMedicion>> fetchPropiedadMediciones() async {
    _logger.debug('fetchPropiedadMediciones: iniciando');

    final response =
        await _pileteria('propiedad_mediciones').select().order('orden');

    final items = (response as List).map((json) {
      final j = json as Map<String, dynamic>;
      return PropiedadMedicion(
        propiedadId: j['propiedad_id'] as int,
        medicionTipoId: j['medicion_tipo_id'] as int,
        obligatoria: j['obligatoria'] as bool? ?? false,
        orden: j['orden'] as int? ?? 0,
      );
    }).toList();

    _logger.info('fetchPropiedadMediciones: completado', ctx: {
      'count': items.length,
    });
    return items;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<SyncChange>> fetchChanges(String catalog, DateTime since) async {
    _logger.debug('fetchChanges: iniciando', ctx: {
      'catalog': catalog,
      'since': since.toIso8601String(),
    });

    try {
      final response = await _pileteria('sync_changes')
          .select()
          .eq('tipo_entidad', catalog)
          .gt('created_at', since.toIso8601String())
          .order('created_at');

      final changes = (response as List)
          .map((json) => SyncChange.fromJson(json as Map<String, dynamic>))
          .toList();

      _logger.info('fetchChanges: completado', ctx: {
        'catalog': catalog,
        'changesCount': changes.length,
      });

      return changes;
    } catch (e) {
      _logger.error('fetchChanges: error', ctx: {
        'catalog': catalog,
        'error': e.toString(),
      });
      return [];
    }
  }

  @override
  Future<CatalogVersion?> fetchCatalogVersion(String catalog) async {
    try {
      final response = await _pileteria('catalog_versions')
          .select()
          .eq('catalog', catalog)
          .maybeSingle();

      if (response == null) return null;
      return CatalogVersion.fromJson(response);
    } on PostgrestException catch (e) {
      final code = e.code ?? '';
      // Errores de auth/permisos (42501, 401) → rethrow para que el caller
      // pueda distinguir entre "no hay row" y "no hay sesión válida"
      if (code == '42501' || code == 'PGRST301' || code == '401') {
        _logger.error('fetchCatalogVersion: error de auth/permisos', ctx: {
          'catalog': catalog,
          'code': code,
          'error': e.message,
        });
        rethrow;
      }
      _logger.error('fetchCatalogVersion: error', ctx: {
        'catalog': catalog,
        'code': code,
        'error': e.toString(),
      });
      return null;
    } on SocketException catch (e) {
      _logger.warn('fetchCatalogVersion: error de red', ctx: {
        'catalog': catalog,
        'error': e.toString(),
      });
      rethrow;
    } on ClientException catch (e) {
      _logger.warn('fetchCatalogVersion: error de red', ctx: {
        'catalog': catalog,
        'error': e.toString(),
      });
      rethrow;
    } catch (e) {
      _logger.error('fetchCatalogVersion: error inesperado', ctx: {
        'catalog': catalog,
        'error': e.toString(),
      });
      return null;
    }
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS (Hoteles/Clientes asignados al piletero)
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Cuenta>> fetchCuentas(String userId) async {
    _logger.debug('fetchCuentas: iniciando', ctx: {'userId': userId});

    try {
      // Obtener las cuentas asignadas al usuario (schema: worker)
      final userCuentas = await _worker('user_cuentas')
          .select('cuenta_id')
          .eq('user_id', userId);

      final cuentaIds =
          (userCuentas as List).map((e) => e['cuenta_id'] as String).toList();

      if (cuentaIds.isEmpty) {
        _logger.debug('fetchCuentas: sin cuentas asignadas');
        return [];
      }

      _logger.debug('fetchCuentas: cuentas encontradas', ctx: {
        'count': cuentaIds.length,
      });

      // Obtener datos completos de las cuentas (schema: clients)
      final response = await _clients('cuentas')
          .select()
          .inFilter('id', cuentaIds)
          .order('nombre');

      final cuentas = (response as List)
          .map((json) => Cuenta.fromJson(json as Map<String, dynamic>))
          .toList();

      _logger.info('fetchCuentas: completado', ctx: {
        'count': cuentas.length,
      });

      return cuentas;
    } catch (e) {
      _logger.error('fetchCuentas: error', ctx: {'error': e.toString()});
      rethrow;
    }
  }
}
