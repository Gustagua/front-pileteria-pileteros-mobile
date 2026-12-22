import 'package:gustagua_core/gustagua_core.dart'
    hide ConsoleLogger, LoggerPort, NullLogger;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../../infra/logging/logger_port.dart';
import '../catalog_changes_page.dart';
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

  /// Tiempo máximo de cada pedido (T-11): ninguna llamada queda colgada.
  static const _requestTimeout = Duration(seconds: 30);

  /// Filas que se piden por vez en las bajadas completas.
  static const _pageSize = 1000;

  /// Lee **todas** las filas de una consulta, de a páginas (D-23): el servidor
  /// corta cada respuesta en su `max_rows`, y una bajada completa que lee una
  /// sola vez se queda sin lo que sigue. Sigue hasta una página vacía y avanza
  /// por lo que recibió, no por lo que pidió, así que vale cualquier tope del
  /// servidor. La consulta tiene que traer un orden total (clave incluida).
  Future<List<Map<String, dynamic>>> _allRows(
    PostgrestTransformBuilder<PostgrestList> Function() query,
  ) async {
    final rows = <Map<String, dynamic>>[];
    while (true) {
      final page = await query()
          .range(rows.length, rows.length + _pageSize - 1)
          .timeout(_requestTimeout);
      if (page.isEmpty) break;
      rows.addAll(page);
    }
    return rows;
  }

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
      final userCuentas = await _allRows(() => _worker('user_cuentas')
          .select('cuenta_id')
          .eq('user_id', userId)
          .order('cuenta_id'));

      final cuentaIds =
          userCuentas.map((e) => e['cuenta_id'] as String).toList();

      if (cuentaIds.isEmpty) {
        _logger.debug('fetchPiscinas: sin cuentas asignadas');
        return [];
      }

      _logger.debug('fetchPiscinas: cuentas encontradas', ctx: {
        'count': cuentaIds.length,
      });

      // Obtener piscinas de esas cuentas (schema: pileteria)
      final response = await _allRows(() => _pileteria('piscinas')
          .select()
          .inFilter('cuenta_id', cuentaIds)
          .eq('activo', true)
          .order('nombre')
          .order('id'));

      final piscinas =
          response.map((json) => Piscina.fromJson(json)).toList();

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

    final response = await _allRows(() => _pileteria('propiedades')
        .select()
        .eq('activo', true)
        .order('nombre')
        .order('id'));

    final items = response.map((json) => Propiedad.fromJson(json)).toList();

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

    final response = await _allRows(() => _pileteria('propiedades_piscina')
        .select()
        .order('piscina_id')
        .order('propiedad_id'));

    final items =
        response.map((json) => PropiedadPiscina.fromJson(json)).toList();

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

    final response = await _allRows(() => _pileteria('tareas')
        .select()
        .eq('activo', true)
        .order('orden')
        .order('id'));

    final items = response.map((json) => Tarea.fromJson(json)).toList();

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

    final response = await _allRows(() => _pileteria('tareas_piscina')
        .select()
        .order('piscina_id')
        .order('tarea_id'));

    final items =
        response.map((json) => TareaPiscina.fromJson(json)).toList();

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

    final response = await _allRows(() => _stock('marcas')
        .select()
        .eq('activo', true)
        .order('nombre')
        .order('id'));

    final items = response.map((json) => Marca.fromJson(json)).toList();

    _logger.info('fetchMarcas: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<Item>> fetchItems() async {
    _logger.debug('fetchItems: iniciando');

    final response = await _allRows(() => _stock('items')
        .select()
        .eq('activo', true)
        .order('nombre')
        .order('id'));

    final items = response.map((json) => Item.fromJson(json)).toList();

    _logger.info('fetchItems: completado', ctx: {'count': items.length});
    return items;
  }

  @override
  Future<List<UnidadMedida>> fetchUnidades() async {
    _logger.debug('fetchUnidades: iniciando');

    final response = await _allRows(() => _stock('unidades_medida')
        .select()
        .eq('activo', true)
        .order('nombre')
        .order('id'));

    final items = response.map((json) => UnidadMedida.fromJson(json)).toList();

    _logger.info('fetchUnidades: completado', ctx: {'count': items.length});
    return items;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // MEDICIONES
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<MedicionTipo>> fetchMedicionTipos() async {
    _logger.debug('fetchMedicionTipos: iniciando');

    final response = await _allRows(
        () => _pileteria('medicion_tipos').select().order('orden').order('id'));

    final items = response.map((j) {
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

    final response = await _allRows(() => _pileteria('propiedad_mediciones')
        .select()
        .order('orden')
        .order('propiedad_id')
        .order('medicion_tipo_id'));

    final items = response.map((j) {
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
  Future<CatalogChangesPage> fetchCatalogChangesPage({
    String? cursor,
    int limit = 500,
  }) async {
    _logger.debug('fetchCatalogChangesPage: iniciando', ctx: {
      'hasCursor': cursor != null,
      'limit': limit,
    });

    // Sin try/catch: un error de red, de sesión o una respuesta ilegible se
    // propaga y el cursor no avanza (D-23). Nunca «lista vacía» por un error.
    final response = await _supabase
        .schema('pileteria')
        .rpc('get_catalog_changes', params: {
      'p_cursor': cursor,
      'p_limit': limit,
    }).timeout(_requestTimeout);
    final page = CatalogChangesPage.fromJson(response);

    _logger.info('fetchCatalogChangesPage: completado', ctx: {
      'bajarTodo': page.bajarTodo,
      'motivo': page.motivo,
      'cambios': page.cambios.length,
      'hayMas': page.hayMas,
    });
    return page;
  }

  // ══════════════════════════════════════════════════════════════════════════
  // CUENTAS (Hoteles/Clientes asignados al piletero)
  // ══════════════════════════════════════════════════════════════════════════

  @override
  Future<List<Cuenta>> fetchCuentas(String userId) async {
    _logger.debug('fetchCuentas: iniciando', ctx: {'userId': userId});

    try {
      // Obtener las cuentas asignadas al usuario (schema: worker)
      final userCuentas = await _allRows(() => _worker('user_cuentas')
          .select('cuenta_id')
          .eq('user_id', userId)
          .order('cuenta_id'));

      final cuentaIds =
          userCuentas.map((e) => e['cuenta_id'] as String).toList();

      if (cuentaIds.isEmpty) {
        _logger.debug('fetchCuentas: sin cuentas asignadas');
        return [];
      }

      _logger.debug('fetchCuentas: cuentas encontradas', ctx: {
        'count': cuentaIds.length,
      });

      // Obtener datos completos de las cuentas (schema: clients)
      final response = await _allRows(() => _clients('cuentas')
          .select()
          .inFilter('id', cuentaIds)
          .order('nombre')
          .order('id'));

      final cuentas = response.map((json) => Cuenta.fromJson(json)).toList();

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
