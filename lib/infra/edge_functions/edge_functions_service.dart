// lib/infra/edge_functions/edge_functions_service.dart
//
// Servicio para invocar Edge Functions de Supabase.

import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../logging/logger_port.dart';

/// Descriptor de URL firmada para upload a R2.
class SignedUploadDescriptor {
  const SignedUploadDescriptor({
    required this.fileName,
    required this.uploadUrl,
    required this.publicUrl,
    required this.headers,
  });

  final String fileName;
  final String uploadUrl;
  final String publicUrl;
  final Map<String, String> headers;
}

/// Servicio para invocar Edge Functions de Supabase.
///
/// Actualmente soporta:
/// - sign-upload: Generar URLs firmadas para subir a Cloudflare R2
class EdgeFunctionsService {
  EdgeFunctionsService({
    SupabaseClient? supabase,
    LoggerPort? logger,
  })  : _supabase = supabase,
        _logger = logger;

  SupabaseClient? _supabase;
  final LoggerPort? _logger;

  SupabaseClient get _client {
    _supabase ??= Supabase.instance.client;
    return _supabase!;
  }

  /// Solicita URLs firmadas para subir archivos a R2.
  ///
  /// [fileNames] - Lista de nombres de archivo (ej: ['img1.jpg', 'img2.png'])
  /// [reportId] - ID del reporte (para organizar en carpetas)
  /// [contentType] - Tipo MIME de los archivos (default: image/jpeg)
  ///
  /// Retorna una lista de descriptores con las URLs firmadas.
  Future<List<SignedUploadDescriptor>> signUpload({
    required List<String> fileNames,
    String? reportId,
    String contentType = 'image/jpeg',
  }) async {
    _logger?.debug('Solicitando URLs firmadas', ctx: {
      'event': 'sign_upload_start',
      'file_count': fileNames.length,
      'files': fileNames.take(3).toList(),
    });

    final body = {
      'files': fileNames,
      if (reportId != null) 'report_id': reportId,
      'content_type': contentType,
    };

    try {
      final resp = await _client.functions.invoke(
        'sign-upload',
        body: body,
      );

      _logger?.debug('Respuesta sign-upload', ctx: {
        'event': 'sign_upload_response',
        'status': resp.status,
      });

      if (resp.data == null) {
        throw const EdgeFunctionException('Respuesta sign-upload vacía');
      }

      return _parseResponse(resp.data);
    } on FunctionException catch (e) {
      _logger?.error('Error invocando sign-upload', ctx: {
        'event': 'sign_upload_error',
        'error': e.toString(),
        'status': e.status,
      });
      rethrow;
    } catch (e, st) {
      _logger?.error('Error en sign-upload', ctx: {
        'event': 'sign_upload_exception',
        'error': e.toString(),
        'stacktrace': st.toString().split('\n').take(5).join('\n'),
      });
      rethrow;
    }
  }

  /// Parsea la respuesta de sign-upload.
  List<SignedUploadDescriptor> _parseResponse(dynamic raw) {
    late final List list;

    if (raw is Map) {
      // Formato: { uploads: [...] }
      if (raw['uploads'] is List) {
        list = raw['uploads'] as List;
      } else {
        throw EdgeFunctionException(
          'Formato inesperado sign-upload: ${raw.keys}',
        );
      }
    } else if (raw is List) {
      list = raw;
    } else {
      // Intentar decodificar si es string
      try {
        final decoded = jsonDecode(jsonEncode(raw));
        if (decoded is Map && decoded['uploads'] is List) {
          list = decoded['uploads'] as List;
        } else if (decoded is List) {
          list = decoded;
        } else {
          throw EdgeFunctionException('Formato no soportado: ${raw.runtimeType}');
        }
      } catch (e) {
        throw EdgeFunctionException('Error parseando respuesta: $e');
      }
    }

    return list.map((e) {
      final m = (e as Map).cast<String, dynamic>();
      return SignedUploadDescriptor(
        fileName: m['fileName'] ?? m['file'] ?? m['name'] ?? 'file',
        uploadUrl: m['uploadUrl'] ?? m['url'] ?? '',
        publicUrl: m['publicUrl'] ?? m['public_url'] ?? '',
        headers: (m['headers'] as Map?)?.cast<String, String>() ?? {},
      );
    }).toList();
  }
}

/// Excepción específica de Edge Functions.
class EdgeFunctionException implements Exception {
  const EdgeFunctionException(this.message);
  final String message;

  @override
  String toString() => 'EdgeFunctionException: $message';
}
