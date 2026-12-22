// lib/infra/edge_functions/edge_functions_service.dart
//
// Servicio para invocar Edge Functions de Supabase.

import 'dart:convert';

import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:supabase_flutter/supabase_flutter.dart';

class SignedUploadAttemptDescriptor {
  const SignedUploadAttemptDescriptor({
    required this.provider,
    required this.method,
    required this.uploadUrl,
    required this.publicUrl,
    required this.headers,
  });

  final String provider;
  final String method;
  final String uploadUrl;
  final String publicUrl;
  final Map<String, String> headers;
}

/// Descriptor unificado para upload firmado (v1 y v2).
class SignedUploadDescriptor {
  const SignedUploadDescriptor({
    required this.fileName,
    required this.attempts,
  });

  final String fileName;
  final List<SignedUploadAttemptDescriptor> attempts;
}

/// Servicio para invocar Edge Functions de Supabase.
///
/// Actualmente soporta:
/// - sign-upload: Generar descriptores firmados de upload provider-agnóstico
class EdgeFunctionsService {
  EdgeFunctionsService({
    SupabaseClient? supabase,
    LoggerPort? logger,
  })  : _supabase = supabase,
        _logger = logger;

  SupabaseClient? _supabase;
  final LoggerPort? _logger;

  SupabaseClient get _client {
    if (_supabase != null) return _supabase!;
    // En el main isolate, usar Supabase.instance.client como fallback.
    // En worker isolates, el cliente debe inyectarse via constructor.
    try {
      _supabase = Supabase.instance.client;
      return _supabase!;
    } catch (e) {
      throw StateError(
        'EdgeFunctionsService: SupabaseClient no fue inyectado y '
        'Supabase.instance no está inicializado. '
        'En workers, pasar supabase: client al constructor.',
      );
    }
  }

  /// Solicita descriptores de upload firmados.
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
      'report_id': ?reportId,
      'content_type': contentType,
      'response_version': 2,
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

      final attemptsRaw = m['attempts'];
      final attempts = <SignedUploadAttemptDescriptor>[];

      if (attemptsRaw is List) {
        for (final attemptEntry in attemptsRaw) {
          final attemptMap = (attemptEntry as Map).cast<String, dynamic>();
          final upload = (attemptMap['upload'] as Map?)?.cast<String, dynamic>() ?? {};

          attempts.add(SignedUploadAttemptDescriptor(
            provider: (attemptMap['provider'] ?? m['provider'] ?? 'unknown').toString(),
            method: (upload['method'] ?? 'PUT').toString(),
            uploadUrl: (upload['url'] ?? '').toString(),
            publicUrl: (attemptMap['publicUrl'] ?? m['publicUrl'] ?? '').toString(),
            headers: (upload['headers'] as Map?)?.map(
                  (key, value) => MapEntry(key.toString(), value.toString()),
                ) ??
                const {},
          ));
        }
      }

      // Compatibilidad v1 y respuestas legacy.
      if (attempts.isEmpty) {
        attempts.add(SignedUploadAttemptDescriptor(
          provider: (m['provider'] ?? 'legacy').toString(),
          method: 'PUT',
          uploadUrl: (m['uploadUrl'] ?? m['url'] ?? '').toString(),
          publicUrl: (m['publicUrl'] ?? m['public_url'] ?? '').toString(),
          headers: (m['headers'] as Map?)?.map(
                (key, value) => MapEntry(key.toString(), value.toString()),
              ) ??
              const {},
        ));
      }

      return SignedUploadDescriptor(
        fileName: (m['fileName'] ?? m['file'] ?? m['name'] ?? 'file').toString(),
        attempts: attempts,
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
