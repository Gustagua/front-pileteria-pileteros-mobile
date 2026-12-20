// El detalle trae estado_archivo de cada foto (backend-supabase#66) y se
// conserva en el Reporte (gustagua_core lo descarta al parsear).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/report_remote_datasource_impl.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gustagua_core/gustagua_core.dart';

Map<String, dynamic> _json(List<Map<String, dynamic>>? imagenes) => {
  'id': 1,
  'piscina_id': 2,
  'piletero_id': 'a1b2c3d4',
  'estado': 'bueno',
  'realizado_en': '2026-12-01T10:00:00Z',
  'created_at': '2026-12-01T10:00:00Z',
  'updated_at': '2026-12-01T10:00:00Z',
  'observaciones': 'ok',
  if (imagenes != null) 'reporte_imagenes': imagenes,
};

void main() {
  test('conserva el estado de archivo de cada foto, en orden', () {
    final json = _json([
      {
        'id': 1,
        'reporte_id': 1,
        'url': 'https://x.test/1.jpg',
        'estado_archivo': 'activa',
      },
      {
        'id': 2,
        'reporte_id': 1,
        'url': 'https://x.test/2.jpg',
        'estado_archivo': 'archivada',
      },
      {
        'id': 3,
        'reporte_id': 1,
        'url': 'https://x.test/3.jpg',
        'estado_archivo': 'recomprimida',
      },
    ]);

    final reporte = ReportRemoteDataSourceImpl.withArchiveStates(
      Reporte.fromJson(json),
      json,
    );

    final imagenes = reporte.imagenes!;
    expect(imagenes.map((i) => i.id), [1, 2, 3]);
    expect(imagenes.map(isReportPhotoArchived), [false, true, false]);
    expect(reporte.observaciones, 'ok');
    expect(reporte.piscinaId, 2);
  });

  test('sin la columna (backend viejo) todas quedan activas', () {
    final json = _json([
      {'id': 1, 'reporte_id': 1, 'url': 'https://x.test/1.jpg'},
    ]);
    final reporte = ReportRemoteDataSourceImpl.withArchiveStates(
      Reporte.fromJson(json),
      json,
    );
    expect(reporte.imagenes!.single, isA<ArchivableReportPhoto>());
    expect(isReportPhotoArchived(reporte.imagenes!.single), isFalse);
  });

  test('un reporte sin fotos queda igual', () {
    final json = _json(null);
    final base = Reporte.fromJson(json);
    final reporte = ReportRemoteDataSourceImpl.withArchiveStates(base, json);
    expect(identical(reporte, base), isTrue);

    final vacio = _json(const []);
    expect(
      ReportRemoteDataSourceImpl.withArchiveStates(
        Reporte.fromJson(vacio),
        vacio,
      ).imagenes,
      isEmpty,
    );
  });
}
