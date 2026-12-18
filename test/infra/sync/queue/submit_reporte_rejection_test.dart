// test/infra/sync/queue/submit_reporte_rejection_test.dart
//
// SYNC-03 (D-07): clasificación de `success:false` de submit_reporte por SQLSTATE.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/queue/submit_reporte_rejection.dart';

SubmitReporteRejectionKind kindOf(Object? detail, [String? error]) =>
    SubmitReporteRejection.fromResponse({
      'success': false,
      'error': error,
      'detail': detail,
    }).kind;

void main() {
  group('definitivo', () {
    for (final code in [
      '22023',
      '22P02',
      '22001',
      '23503',
      '23514',
      '23502',
      '42501',
    ]) {
      test(
        code,
        () => expect(kindOf(code), SubmitReporteRejectionKind.definitive),
      );
    }

    test('23505 sobre otra restricción (p. ej. producto repetido)', () {
      expect(
        kindOf(
          '23505',
          'duplicate key value violates unique constraint '
              '"reporte_items_pkey"',
        ),
        SubmitReporteRejectionKind.definitive,
      );
    });
  });

  group('conflicto de clave del reporte', () {
    for (final nombre in [
      'pileteria_reportes_piletero_local_id_idx',
      'pileteria_reportes_local_id_idx',
    ]) {
      test(nombre, () {
        expect(
          kindOf(
            '23505',
            'duplicate key value violates unique constraint '
                '"$nombre"',
          ),
          SubmitReporteRejectionKind.keyConflict,
        );
      });
    }
  });

  group('transitorio', () {
    for (final code in [
      '40001',
      '40P01',
      '55P03',
      '57014',
      '53300',
      '08006',
      '42P01',
      'XX000',
    ]) {
      test(
        code,
        () => expect(kindOf(code), SubmitReporteRejectionKind.transient),
      );
    }
    test(
      'sin SQLSTATE',
      () => expect(kindOf(null), SubmitReporteRejectionKind.transient),
    );
    test('SQLSTATE mal formado', () {
      expect(kindOf('23'), SubmitReporteRejectionKind.transient);
      expect(kindOf(2305), SubmitReporteRejectionKind.transient);
      expect(kindOf('42501 '), SubmitReporteRejectionKind.definitive);
    });
  });

  test(
    'el aviso dice qué pasa y qué hacer, sin filtrar el texto del servidor',
    () {
      final r = SubmitReporteRejection.fromResponse({
        'success': false,
        'error':
            'insert or update on table "reporte_items" violates foreign key',
        'detail': '23503',
      });

      expect(r.userMessage, contains('rechazó este reporte'));
      expect(r.userMessage, contains('Avisale a tu supervisor'));
      expect(r.userMessage, contains('guardado en el teléfono'));
      expect(r.userMessage, isNot(contains('reporte_items')));
    },
  );
}
