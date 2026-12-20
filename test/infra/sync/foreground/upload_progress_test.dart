// test/infra/sync/foreground/upload_progress_test.dart
//
// M-37a: el texto y la barra de la notificación (reporte, foto y progreso).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';

void main() {
  group('UploadProgress.toContent', () {
    test('reporte, foto y progreso', () {
      final c = const UploadProgress(
        reportLabel: 'Pileta Norte',
        photoNumber: 3,
        photoTotal: 8,
        photoFraction: 0.5,
      ).toContent();
      expect(c.title, 'Enviando reporte de Pileta Norte');
      expect(c.body, 'Foto 3 de 8');
      // (2 fotos completas + media) / 8 = 31,25 %
      expect(c.percent, 31);
    });

    test('sin avance de la foto en curso, cuenta solo las anteriores', () {
      final c = const UploadProgress(
        reportLabel: 'X',
        photoNumber: 3,
        photoTotal: 8,
      ).toContent();
      expect(c.percent, 25);
    });

    test('primera foto sin avance: barra en 0', () {
      final c = const UploadProgress(
        reportLabel: 'X',
        photoNumber: 1,
        photoTotal: 4,
      ).toContent();
      expect(c.percent, 0);
    });

    test('solo datos (sin fotos): sin barra medible', () {
      final c = const UploadProgress(reportLabel: 'Pileta Sur').toContent();
      expect(c.title, 'Enviando reporte de Pileta Sur');
      expect(c.body, 'Enviando los datos');
      expect(c.percent, isNull);
    });

    test('sin nombre de reporte (vacío o solo espacios)', () {
      expect(const UploadProgress().toContent().title, 'Enviando reporte');
      expect(
        const UploadProgress(reportLabel: '   ').toContent().title,
        'Enviando reporte',
      );
    });

    test('nombre largo se conserva entero (lo recorta el sistema)', () {
      final label = 'Pileta ' * 40;
      final c = UploadProgress(
        reportLabel: label,
        photoNumber: 1,
        photoTotal: 1,
      ).toContent();
      expect(c.title, 'Enviando reporte de ${label.trim()}');
    });

    test('valores fuera de rango se acotan: la barra nunca se rompe', () {
      final over = const UploadProgress(
        reportLabel: 'X',
        photoNumber: 99,
        photoTotal: 8,
        photoFraction: 7,
      ).toContent();
      expect(over.body, 'Foto 8 de 8');
      expect(over.percent, 100);

      final under = const UploadProgress(
        reportLabel: 'X',
        photoNumber: -3,
        photoTotal: 8,
        photoFraction: -1,
      ).toContent();
      expect(under.body, 'Foto 1 de 8');
      expect(under.percent, 0);

      final negativeTotal = const UploadProgress(
        reportLabel: 'X',
        photoNumber: 2,
        photoTotal: -5,
      ).toContent();
      expect(negativeTotal.percent, isNull);
    });

    test('igualdad por valor', () {
      const a = UploadProgress(reportLabel: 'X', photoNumber: 1, photoTotal: 2);
      const b = UploadProgress(reportLabel: 'X', photoNumber: 1, photoTotal: 2);
      expect(a, b);
      expect(a.toContent(), b.toContent());
      expect(a.hashCode, b.hashCode);
    });
  });
}
