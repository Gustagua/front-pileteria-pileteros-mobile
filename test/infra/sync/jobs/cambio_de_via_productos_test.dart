// test/infra/sync/jobs/cambio_de_via_productos_test.dart
//
// SYNC-25 (mobile#33): el cambio de vía de los productos agregados. Guardas de
// que no vuelvan a salir por dos vías (el worker no registra su procesador y
// nadie escribe la cola vieja) y de cómo cuentan para cerrar sesión.
//
// Los archivos que importan Workmanager no compilan en test: las guardas leen
// el código fuente.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';

String _source(String path) => File(path).readAsStringSync();

/// El código sin comentarios de línea ni de documentación.
String _code(String path) => _source(path)
    .split('\n')
    .where((line) => !line.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('el worker deja de registrar el procesador de productos', () {
    final worker = _code('lib/infra/sync/background_sync_service.dart');

    test('no lo importa ni lo construye', () {
      expect(worker, isNot(contains('AddProductProcessor')));
      expect(worker, isNot(contains('add_product_processor')));
    });

    test('ya no registra ningún procesador: el punto de entrada es inerte '
        '(SYNC-26, mobile#42)', () {
      expect(worker, isNot(contains('Processor(')));
      expect(worker, isNot(contains('QueueOrchestrator')));
    });
  });

  group('la cola vieja de productos deja de escribirse', () {
    test('el repositorio de reportes no toca la cola vieja ni el worker', () {
      final repo = _code('lib/data/repositories/report_repository_impl.dart');

      expect(repo, isNot(contains('AddProductQueueItem')));
      expect(repo, isNot(contains('addProductQueue')));
      expect(repo, isNot(contains('scheduleImmediateSync')));
      expect(repo, contains('_productEnqueuer.enqueue('));
    });

    test('la app no abre el box viejo ni lo cuenta como trabajo pendiente', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, isNot(contains('addProductQueue')));
      expect(locator, isNot(contains('AddProductQueueItem')));
    });

    test('se encola por el almacén que despierta al motor', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, contains('ProductJobEnqueuer('));
      expect(locator, contains('_syncRuntime?.jobStore'));
    });
  });

  group('cerrar sesión con productos sin enviar', () {
    test('el total y la suma incluyen los productos', () {
      const a = PendingUploads(reports: 1, photos: 2, products: 3);
      const b = PendingUploads(products: 1, needAttention: 1);

      expect(a.total, 6);
      expect((a + b).products, 4);
      expect((a + b).needAttention, 1);
      expect(const PendingUploads(products: 1).isNotEmpty, isTrue);
      expect(
        const PendingUploads(products: 1) == const PendingUploads(products: 2),
        isFalse,
      );
    });

    test('el aviso los nombra', () {
      expect(describePending(const PendingUploads(products: 1)), '1 producto');
      expect(
        describePending(const PendingUploads(products: 3)),
        '3 productos',
      );
      expect(
        describePending(const PendingUploads(reports: 1, products: 2)),
        '1 reporte y 2 productos',
      );
      expect(
        describePending(
          const PendingUploads(reports: 2, photos: 5, products: 1),
        ),
        '2 reportes, 5 fotos y 1 producto',
      );
    });

    test('el aviso sigue diciendo qué hacer', () {
      final body = signOutBlockedBody(
        const PendingUploads(products: 1, needAttention: 1),
      );

      expect(body, contains('Tenés 1 producto sin enviar.'));
      expect(body, contains('Conectate a internet'));
      expect(body, contains('«Reintentar»'));
    });
  });
}
