// test/domain/entities/report_medicion_item_test.dart
//
// Tests unitarios para ReportMedicionItem.
// Verifica hasValue y displayValue.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/report_medicion_item.dart';
import 'package:gustagua_core/gustagua_core.dart';

void main() {
  // ══════════════════════════════════════════════════════════════════════════
  // hasValue
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] ReportMedicionItem.hasValue', () {
    test('retorna true cuando hay valorNumerico', () {
      const item = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.2,
      );
      expect(item.hasValue, isTrue);
    });

    test('retorna true cuando hay valorEnum', () {
      const item = ReportMedicionItem(
        medicionTipoId: 2,
        medicionNombre: 'Estado',
        valorEnum: 'bueno',
      );
      expect(item.hasValue, isTrue);
    });

    test('retorna false cuando no hay ningún valor', () {
      const item = ReportMedicionItem(
        medicionTipoId: 3,
        medicionNombre: 'Cloro',
      );
      expect(item.hasValue, isFalse);
    });

    test('retorna true cuando hay ambos valorNumerico y valorEnum', () {
      const item = ReportMedicionItem(
        medicionTipoId: 4,
        medicionNombre: 'Mixto',
        valorNumerico: 1.5,
        valorEnum: 'alto',
      );
      expect(item.hasValue, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // displayValue
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] ReportMedicionItem.displayValue', () {
    test('retorna "-" cuando sin valor', () {
      const item = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
      );
      expect(item.displayValue, equals('-'));
    });

    test('muestra entero sin decimales para valor exacto', () {
      const item = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.0,
      );
      expect(item.displayValue, equals('7'));
    });

    test('muestra dos decimales para valor con fracción', () {
      const item = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.25,
      );
      expect(item.displayValue, equals('7.25'));
    });

    test('incluye unidad en el display si está disponible', () {
      const item = ReportMedicionItem(
        medicionTipoId: 2,
        medicionNombre: 'Cloro',
        unidad: 'ppm',
        valorNumerico: 1.5,
      );
      expect(item.displayValue, equals('1.50 ppm'));
    });

    test('sin unidad no agrega espacio ni texto extra', () {
      const item = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.2,
      );
      expect(item.displayValue, equals('7.20'));
    });

    test('valorEnum se muestra directamente', () {
      const item = ReportMedicionItem(
        medicionTipoId: 3,
        medicionNombre: 'Estado',
        valorEnum: 'excelente',
      );
      expect(item.displayValue, equals('excelente'));
    });

    test('valorNumerico tiene prioridad sobre valorEnum en display', () {
      const item = ReportMedicionItem(
        medicionTipoId: 4,
        medicionNombre: 'Mixto',
        valorNumerico: 3.0,
        valorEnum: 'valor_enum',
      );
      // valorNumerico se muestra primero
      expect(item.displayValue, equals('3'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // props / equality
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] ReportMedicionItem equality', () {
    test('items con mismo tipoId y valor son iguales', () {
      const a = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.2,
        estado: MedicionEstado.ideal,
      );
      const b = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH diferente', // nombre no está en props
        valorNumerico: 7.2,
        estado: MedicionEstado.ideal,
      );
      expect(a, equals(b));
    });

    test('items con diferente valor numérico no son iguales', () {
      const a = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.2,
      );
      const b = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 6.8,
      );
      expect(a, isNot(equals(b)));
    });

    test('items con diferente tipoId no son iguales', () {
      const a = ReportMedicionItem(
        medicionTipoId: 1,
        medicionNombre: 'pH',
        valorNumerico: 7.2,
      );
      const b = ReportMedicionItem(
        medicionTipoId: 2,
        medicionNombre: 'Cloro',
        valorNumerico: 7.2,
      );
      expect(a, isNot(equals(b)));
    });
  });
}
