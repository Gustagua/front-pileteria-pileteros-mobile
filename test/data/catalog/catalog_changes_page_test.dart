import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/catalog_changes_page.dart';

void main() {
  group('CatalogChangesPage.fromJson (contrato de get_catalog_changes)', () {
    test('lee una página con cambios', () {
      final page = CatalogChangesPage.fromJson({
        'bajar_todo': false,
        'hay_mas': true,
        'cursor': '812:34',
        'cambios': [
          {
            'id': 12,
            'tipo_entidad': 'user_cuentas',
            'entidad_id': 'u:c',
            'accion': 'I',
            'datos': {'user_id': 'u'},
            'cuenta_id': null,
            'created_at': '2026-12-20T10:00:00+00:00',
          },
        ],
      });

      expect(page.bajarTodo, isFalse);
      expect(page.hayMas, isTrue);
      expect(page.cursor, '812:34');
      expect(page.cambios.single.tipoEntidad, 'user_cuentas');
      expect(page.cambios.single.accion, 'I');
    });

    test('lee «bajá todo» con su motivo', () {
      final page = CatalogChangesPage.fromJson({
        'bajar_todo': true,
        'motivo': 'cursor_antiguo',
        'cambios': <Object>[],
        'hay_mas': false,
        'cursor': '900:0',
      });

      expect(page.bajarTodo, isTrue);
      expect(page.motivo, 'cursor_antiguo');
      expect(page.cambios, isEmpty);
    });

    test(
      'una respuesta sin cursor, que no es un objeto o con cambios '
      'ilegibles no se acepta: nunca se avanza con algo que no se entiende',
      () {
        expect(() => CatalogChangesPage.fromJson(null), throwsFormatException);
        expect(() => CatalogChangesPage.fromJson('x'), throwsFormatException);
        expect(
          () => CatalogChangesPage.fromJson({'cambios': <Object>[]}),
          throwsFormatException,
        );
        expect(
          () => CatalogChangesPage.fromJson({'cursor': '1:0', 'cambios': 'x'}),
          throwsFormatException,
        );
      },
    );
  });
}
