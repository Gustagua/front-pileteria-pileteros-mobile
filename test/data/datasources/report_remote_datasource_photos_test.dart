// El detalle de un reporte con fotos sin URL (pendiente, descartada), por el
// camino real: `fetchReporteById` contra un PostgREST falso (mobile#135).

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/report_remote_datasource_impl.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test(
    'fotos pendiente y descartada: el reporte se lee con sus fotos',
    () async {
      final row = {
        'id': 7,
        'piscina_id': 1,
        'piletero_id': 'p',
        'estado': 'bueno',
        'realizado_en': '2026-12-22T10:00:00Z',
        'created_at': '2026-12-22T10:00:00Z',
        'updated_at': '2026-12-22T10:00:00Z',
        'reporte_imagenes': [
          {
            'id': 1,
            'reporte_id': 7,
            'url': 'https://publica.test/1.jpg',
            'estado_foto': 'vinculada',
            'foto_id': 'u1',
          },
          {
            'id': 2,
            'reporte_id': 7,
            'url': null,
            'estado_foto': 'pendiente',
            'foto_id': 'u2',
          },
          {
            'id': 3,
            'reporte_id': 7,
            'url': null,
            'estado_foto': 'descartada',
            'foto_id': 'u3',
          },
        ],
      };
      String? select;
      final client = SupabaseClient(
        'http://servidor.test',
        'anon',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          select = request.url.queryParameters['select'];
          return http.Response(
            jsonEncode([row]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final reporte = await ReportRemoteDataSourceImpl(
        supabaseClient: client,
      ).fetchReporteById('7');

      expect(select, contains('estado_foto,foto_id'));
      final photos = reporte!.imagenes!.cast<ArchivableReportPhoto>();
      expect(photos.map((p) => p.uploadState), [
        PhotoUploadState.vinculada,
        PhotoUploadState.pendiente,
        PhotoUploadState.descartada,
      ]);
      expect(photos.map((p) => p.fotoId), ['u1', 'u2', 'u3']);
      expect(photos.map((p) => p.url), ['https://publica.test/1.jpg', '', '']);
    },
  );
}
