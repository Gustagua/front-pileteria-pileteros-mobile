import 'dart:io';

import 'package:gustagua_core/gustagua_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../report_datasource.dart';

/// Implementación de ReportRemoteDataSource usando Supabase.
///
/// Maneja:
/// - Fetch de reportes del servidor
/// - Upload de reportes a pileteria.reportes
/// - Upload de imágenes a Storage (R2 vía Supabase Storage)
class ReportRemoteDataSourceImpl implements ReportRemoteDataSource {
  ReportRemoteDataSourceImpl({
    SupabaseClient? supabaseClient,
  }) : _supabase = supabaseClient ?? Supabase.instance.client;

  final SupabaseClient _supabase;
  
  /// Bucket de Storage para imágenes de reportes.
  static const String _storageBucket = 'reportes';

  @override
  Future<List<Reporte>> fetchReportes({
    required String userId,
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
  }) async {
    var query = _supabase
        .from('reportes')
        .select()
        .eq('piletero_id', userId);

    if (desde != null) {
      query = query.gte('realizado_en', desde.toIso8601String());
    }
    if (hasta != null) {
      query = query.lte('realizado_en', hasta.toIso8601String());
    }
    if (estado != null) {
      query = query.eq('estado', estado.value);
    }

    final response = await query.order('realizado_en', ascending: false);
    
    return (response as List)
        .map((json) => Reporte.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Reporte?> fetchReporteById(String id) async {
    final intId = int.tryParse(id);
    if (intId == null) return null;

    final response = await _supabase
        .from('reportes')
        .select()
        .eq('id', intId)
        .maybeSingle();

    if (response == null) return null;
    return Reporte.fromJson(response);
  }

  @override
  Future<List<Reporte>> fetchReportesByPiscina(String piscinaId) async {
    final intId = int.tryParse(piscinaId);
    if (intId == null) return [];

    final response = await _supabase
        .from('reportes')
        .select()
        .eq('piscina_id', intId)
        .order('realizado_en', ascending: false);

    return (response as List)
        .map((json) => Reporte.fromJson(json as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<Reporte> uploadReporte(Reporte reporte, String localId) async {
    // Preparar payload con client_local_id para idempotencia
    final payload = {
      'piscina_id': reporte.piscinaId,
      'piletero_id': reporte.pileteroId,
      'estado': reporte.estado.value,
      'reactivo_ph': reporte.reactivoPh,
      'reactivo_cloro': reporte.reactivoCloro,
      'sal_ppm': reporte.salPpm,
      'temperatura': reporte.temperatura,
      'porcentaje_produccion': reporte.porcentajeProduccion,
      'observaciones': reporte.observaciones,
      'realizado_en': reporte.realizadoEn.toIso8601String(),
      'client_local_id': localId,
    };

    // Verificar idempotencia: si ya existe con ese client_local_id, retornar existente
    final existing = await _supabase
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
}
