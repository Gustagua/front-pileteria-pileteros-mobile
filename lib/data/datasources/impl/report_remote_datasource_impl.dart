import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../domain/entities/report_photo.dart';
import '../../../infra/logging/console_logger.dart';
import '../report_datasource.dart';

/// Implementación de ReportRemoteDataSource usando Supabase.
///
/// Maneja:
/// - Fetch de reportes del servidor con filtros avanzados
/// - Upload de reportes a pileteria.reportes
/// - Upload de imágenes a Storage (R2 vía Supabase Storage)
class ReportRemoteDataSourceImpl implements ReportRemoteDataSource {
  ReportRemoteDataSourceImpl({
    SupabaseClient? supabaseClient,
  }) : _supabase = supabaseClient ?? Supabase.instance.client;

  final _logger = ConsoleLogger(tag: 'RemoteDS');
  final SupabaseClient _supabase;

  /// Columnas base a seleccionar (sin datos relacionados).
  static const String _baseCols =
      'id,piscina_id,piletero_id,estado,observaciones,realizado_en,'
      'created_at,updated_at,revisor_id,revisado_en,client_local_id';

  /// Columnas con datos relacionados para vista de lista.
  /// 
  /// NOTA: NO se hace JOIN con piscinas->cuentas porque están en schemas
  /// diferentes (pileteria vs clients). Los nombres se resuelven localmente
  /// usando los catálogos cacheados en Hive.
  /// 
  /// Incluye mediciones con su tipo para mostrar valores.
  static const String _listCols =
      '$_baseCols,'
      'reporte_mediciones(reporte_id,medicion_tipo_id,valor_decimal,valor_entero,valor_enum,estado,'
      'medicion_tipos(codigo,nombre,unidad))';

  /// Columnas completas para vista de detalle.
  /// 
  /// NOTA: Tampoco hace JOIN cross-schema. Nombres se resuelven localmente.
  /// Incluye mediciones, imágenes, items, tareas.
  static const String _detailCols =
      '$_baseCols,'
      'reporte_mediciones(reporte_id,id,medicion_tipo_id,valor_decimal,valor_entero,valor_enum,estado,'
      'medicion_tipos(codigo,nombre,unidad)),'
      'reporte_imagenes(id,reporte_id,url,created_at,estado_archivo,estado_foto,foto_id),'
      'reporte_items(reporte_id,item_id,cantidad_usada,nombre_snapshot,marca_snapshot),'
      'reporte_tareas(reporte_id,tarea_id)';

  /// Bucket de Storage para imágenes de reportes.
  static const String _storageBucket = 'reportes';


  @override
  Future<List<Reporte>> fetchReportesFiltered(ReporteQueryParams params) async {
    // Usar _listCols para traer nombres de piscina/cuenta.
    // Si hay filtros de productos, ajustar el join.
    String selectCols = _listCols;
    if (params.conProductos == true && params.sinProductos != true) {
      // Solo reportes con productos: inner join
      selectCols = '$_listCols,reporte_items!inner(reporte_id)';
    } else if (params.sinProductos == true && params.conProductos != true) {
      // Solo reportes sin productos: left join para filtrar
      selectCols = '$_listCols,reporte_items!left(reporte_id)';
    }

    PostgrestFilterBuilder<List<Map<String, dynamic>>> filterQuery =
        _supabase.schema('pileteria').from('reportes').select(selectCols);

    // Aplicar filtros
    filterQuery = _applyFilters(filterQuery, params);

    // Aplicar orden y paginación
    final from = params.offset;
    final to = params.offset + params.limit - 1;

    final List<dynamic> response = await filterQuery
        .order(params.orderBy, ascending: params.ascending)
        .range(from, to);

    return response
        .map((json) => Reporte.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  /// Aplica todos los filtros a la query.
  PostgrestFilterBuilder<List<Map<String, dynamic>>> _applyFilters(
    PostgrestFilterBuilder<List<Map<String, dynamic>>> query,
    ReporteQueryParams params,
  ) {
    // Piscinas (ya traducido desde hotel/cuenta por el translator)
    if (params.piscinaIds != null && params.piscinaIds!.isNotEmpty) {
      if (params.piscinaIds!.length == 1) {
        query = query.eq('piscina_id', params.piscinaIds!.first);
      } else {
        query = query.inFilter('piscina_id', params.piscinaIds!);
      }
    }

    // Pileteros
    if (params.pileteroIds != null && params.pileteroIds!.isNotEmpty) {
      if (params.pileteroIds!.length == 1) {
        query = query.eq('piletero_id', params.pileteroIds!.first);
      } else {
        query = query.inFilter('piletero_id', params.pileteroIds!);
      }
    }

    // Estados
    if (params.estados != null && params.estados!.isNotEmpty) {
      if (params.estados!.length == 1) {
        query = query.eq('estado', params.estados!.first);
      } else {
        query = query.inFilter('estado', params.estados!);
      }
    }

    // Fechas
    if (params.fechaDesde != null) {
      query = query.gte('realizado_en', params.fechaDesde!.toIso8601String());
    }
    if (params.fechaHasta != null) {
      query = query.lte('realizado_en', params.fechaHasta!.toIso8601String());
    }

    // NOTA: Los filtros numéricos de mediciones (pH, cloro, sal) ahora requieren
    // un JOIN con reporte_mediciones. Por ahora se desactivan hasta implementar
    // la lógica de filtrado en tabla relacionada.
    // TODO: Implementar filtros de mediciones via reporte_mediciones

    // Revisión
    if (params.soloRevisados == true) {
      query = query.not('revisor_id', 'is', null);
    } else if (params.soloRevisados == false) {
      query = query.isFilter('revisor_id', null);
    }

    // Observaciones
    if (params.soloConObservaciones == true) {
      query = query.not('observaciones', 'is', null).neq('observaciones', '');
    }

    // Productos (solo si usamos left join)
    if (params.sinProductos == true && params.conProductos != true) {
      query = query.isFilter('reporte_items.reporte_id', null);
    }

    return query;
  }

  @override
  Future<Reporte?> fetchReporteById(String id) async {
    final intId = int.tryParse(id);
    if (intId == null) {
      _logger.warn('fetchReporteById: id is not an integer', ctx: {'id': id});
      return null;
    }

    _logger.debug('fetchReporteById', ctx: {'id': intId, 'cols': _detailCols});
    
    try {
      // Usar _detailCols para traer todos los datos relacionados
      final response = await _supabase
          .schema('pileteria')
          .from('reportes')
          .select(_detailCols)
          .eq('id', intId)
          .maybeSingle();

      _logger.debug('Response received', ctx: {'found': response != null});
      
      if (response == null) return null;
      
      _logger.debug('Raw response', ctx: {
        'keys': response.keys.toList(),
        'piscinas': response['piscinas'],
        'reporte_imagenes': response['reporte_imagenes'],
        'reporte_items': response['reporte_items'],
      });
      
      final reporte = _parseDetail(response);
      _logger.debug('Parsed reporte', ctx: {'piscinaNombre': reporte.piscinaNombre});
      
      return reporte;
    } catch (e, st) {
      _logger.error('Error in fetchReporteById', exception: e, stackTrace: st);
      rethrow;
    }
  }

  /// El reporte del detalle. Las fotos no pasan por `Reporte.fromJson`
  /// (gustagua_core): exige `url` y una foto pendiente o descartada no tiene.
  static Reporte _parseDetail(Map<String, dynamic> json) => withArchiveStates(
    Reporte.fromJson({...json}..remove('reporte_imagenes')),
    json,
  );

  /// Vuelve a armar las fotos del [reporte] con su `estado_archivo`.
  ///
  /// `Reporte.fromJson` (gustagua_core) descarta esa columna. Si el JSON no
  /// trae fotos, devuelve el reporte tal cual.
  static Reporte withArchiveStates(Reporte reporte, Map<String, dynamic> json) {
    final raw = json['reporte_imagenes'];
    if (raw is! List) return reporte;
    final photos = <ReporteImagen>[
      for (final item in raw)
        if (item is Map<String, dynamic>) ArchivableReportPhoto.fromJson(item),
    ];
    return reporte.copyWithRelated(imagenes: photos);
  }

  @override
  Future<List<Reporte>> fetchReportesByPiscina(String piscinaId) async {
    final intId = int.tryParse(piscinaId);
    if (intId == null) return [];

    // Usar _listCols para traer nombres
    final response = await _supabase
        .schema('pileteria')
        .from('reportes')
        .select(_listCols)
        .eq('piscina_id', intId)
        .order('realizado_en', ascending: false);

    return (response as List)
        .map((json) => Reporte.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Reporte> uploadReporte(Reporte reporte, String localId) async {
    // NOTA: Este método es legacy y no debería usarse para nuevos reportes.
    // Los reportes nuevos deben usar la RPC submit_reporte que maneja
    // mediciones, tareas, items e imágenes atómicamente.
    // Se mantiene solo para compatibilidad.
    final payload = {
      'piscina_id': reporte.piscinaId,
      'piletero_id': reporte.pileteroId,
      'estado': reporte.estado.value,
      'observaciones': reporte.observaciones,
      'realizado_en': reporte.realizadoEn.toIso8601String(),
      'client_local_id': localId,
    };

    // Verificar idempotencia: si ya existe con ese client_local_id, retornar existente
    final existing = await _supabase
        .schema('pileteria')
        .from('reportes')
        .select()
        .eq('client_local_id', localId)
        .maybeSingle();

    if (existing != null) {
      // Ya fue subido previamente (idempotente)
      return Reporte.fromJson(existing);
    }

    // Insertar nuevo
    final inserted = await _supabase
        .schema('pileteria')
        .from('reportes')
        .insert(payload)
        .select()
        .single();

    return Reporte.fromJson(inserted);
  }

  @override
  Future<String> uploadImage(String reporteId, String localPath) async {
    final file = File(localPath);
    if (!await file.exists()) {
      throw Exception('Image file not found: $localPath');
    }

    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final extension = localPath.split('.').last.toLowerCase();
    final remotePath = 'reportes/$reporteId/${timestamp}_foto.$extension';

    // Upload a Supabase Storage
    await _supabase.storage.from(_storageBucket).upload(
      remotePath,
      file,
      fileOptions: const FileOptions(
        cacheControl: '3600',
        upsert: false,
      ),
    );

    // Obtener URL pública
    final publicUrl = _supabase.storage
        .from(_storageBucket)
        .getPublicUrl(remotePath);

    return publicUrl;
  }

  @override
  Future<Map<String, dynamic>> canAddProductToReport(int reporteId) async {
    final response = await _supabase.schema('pileteria').rpc(
      'can_add_product_to_report',
      params: {'p_reporte_id': reporteId},
    );
    
    return response as Map<String, dynamic>;
  }
}
