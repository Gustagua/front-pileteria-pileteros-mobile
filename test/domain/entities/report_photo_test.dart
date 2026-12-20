// estado_archivo de las fotos del servidor (backend-supabase#66).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/report_photo.dart';
import 'package:gustagua_core/gustagua_core.dart' show ReporteImagen;

void main() {
  group('PhotoArchiveState.fromColumn', () {
    test('reconoce los tres valores de la columna', () {
      expect(PhotoArchiveState.fromColumn('activa'), PhotoArchiveState.activa);
      expect(
        PhotoArchiveState.fromColumn('recomprimida'),
        PhotoArchiveState.recomprimida,
      );
      expect(
        PhotoArchiveState.fromColumn('archivada'),
        PhotoArchiveState.archivada,
      );
    });

    test('null o un valor desconocido cuentan como activa', () {
      expect(PhotoArchiveState.fromColumn(null), PhotoArchiveState.activa);
      expect(PhotoArchiveState.fromColumn('borrada'), PhotoArchiveState.activa);
      expect(PhotoArchiveState.fromColumn(7), PhotoArchiveState.activa);
    });
  });

  group('ArchivableReportPhoto.fromJson', () {
    test('lee estado_archivo y conserva el resto de las columnas', () {
      final photo = ArchivableReportPhoto.fromJson({
        'id': 5,
        'reporte_id': 9,
        'url': 'https://x.test/a.jpg',
        'created_at': '2026-12-01T10:00:00Z',
        'estado_archivo': 'archivada',
      });

      expect(photo.id, 5);
      expect(photo.reporteId, 9);
      expect(photo.url, 'https://x.test/a.jpg');
      expect(photo.createdAt, DateTime.utc(2026, 12, 1, 10));
      expect(photo.archiveState, PhotoArchiveState.archivada);
    });

    test('sin estado_archivo (backend viejo) es activa', () {
      final photo = ArchivableReportPhoto.fromJson({
        'id': 5,
        'url': 'https://x.test/a.jpg',
      });
      expect(photo.archiveState, PhotoArchiveState.activa);
    });
  });

  group('isReportPhotoArchived', () {
    test('solo es true para una foto archivada', () {
      ArchivableReportPhoto con(PhotoArchiveState s) =>
          ArchivableReportPhoto(url: 'u', archiveState: s);

      expect(isReportPhotoArchived(con(PhotoArchiveState.archivada)), isTrue);
      expect(isReportPhotoArchived(con(PhotoArchiveState.activa)), isFalse);
      expect(
        isReportPhotoArchived(con(PhotoArchiveState.recomprimida)),
        isFalse,
      );
    });

    test('una ReporteImagen común (borrador o cola) no está archivada', () {
      expect(isReportPhotoArchived(ReporteImagen(url: 'u')), isFalse);
    });
  });
}
