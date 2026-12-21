// test/infra/sync/jobs/cambio_de_via_visitas_test.dart
//
// SYNC-24 (mobile#34): el cambio de vía de las visitas. Guardas de que no
// vuelvan a salir por dos vías (el worker no registra su procesador y nadie
// escribe la cola vieja) y de cómo cuentan para cerrar sesión.
//
// Los archivos que importan Workmanager no compilan en test: las guardas leen
// el código fuente.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';

String _source(String path) => File(path).readAsStringSync();

/// El código sin comentarios de línea ni de documentación.
String _code(String path) => _source(
  path,
).split('\n').where((line) => !line.trimLeft().startsWith('//')).join('\n');

void main() {
  group('el worker deja de registrar el procesador de visitas', () {
    final worker = _code('lib/infra/sync/background_sync_service.dart');

    test('no lo importa ni lo construye', () {
      expect(worker, isNot(contains('VisitaProcessor')));
      expect(worker, isNot(contains('visita_processor')));
    });

    test('ya no registra ningún procesador: el punto de entrada es inerte '
        '(SYNC-26, mobile#42)', () {
      expect(worker, isNot(contains('Processor(')));
      expect(worker, isNot(contains('QueueOrchestrator')));
    });

    test(
      'la clase retirada queda marcada hasta que #44 retire la cola vieja',
      () {
        expect(
          _source('lib/infra/sync/queue/processors/visita_processor.dart'),
          contains('RETIRADO (SYNC-24'),
        );
      },
    );
  });

  group('la cola vieja de visitas deja de escribirse', () {
    test('el repositorio de visitas no toca la cola vieja ni la inserción '
        'directa', () {
      final repo = _code('lib/data/repositories/queued_visita_repository.dart');

      expect(repo, isNot(contains('VisitaQueueItem')));
      expect(repo, isNot(contains('visita_queue_item')));
      expect(repo, isNot(contains('Box<')));
      expect(repo, isNot(contains('_inner.registrarEntrada')));
      expect(repo, isNot(contains('_inner.registrarSalida')));
      expect(repo, contains('_enqueuer.enqueueEntry('));
      expect(repo, contains('_enqueuer.enqueueExit('));
    });

    test('la app no abre el box viejo ni lo cuenta como trabajo pendiente', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, isNot(contains('visitaQueue')));
      expect(locator, isNot(contains('VisitaQueueItem')));
      expect(locator, isNot(contains('_visitaQueueBox')));
    });

    test('se encola por el almacén que despierta al motor', () {
      final locator = _code('lib/core/service_locator.dart');

      expect(locator, contains('VisitaJobEnqueuer('));
      expect(locator, contains('_syncRuntime?.jobStore'));
    });

    test('nadie más abre visita_queue_box ni encola ítems viejos', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        // La cola vieja sigue declarada, sin uso, hasta que #44 la retire.
        if (entity.path.contains('/infra/sync/queue/') ||
            entity.path.endsWith('hive_config.dart')) {
          continue;
        }
        final code = _code(entity.path);
        if (code.contains('HiveBoxes.visitaQueue') ||
            code.contains('VisitaQueueItem.entrada') ||
            code.contains('VisitaQueueItem.salida')) {
          offenders.add(entity.path);
        }
      }

      expect(offenders, isEmpty);
    });
  });

  group('cerrar sesión con visitas sin enviar', () {
    test('el total y la suma incluyen las visitas', () {
      const a = PendingUploads(reports: 1, photos: 2, visits: 3);
      const b = PendingUploads(visits: 1, needAttention: 1);

      expect(a.total, 6);
      expect((a + b).visits, 4);
      expect((a + b).needAttention, 1);
      expect(const PendingUploads(visits: 1).isNotEmpty, isTrue);
      expect(
        const PendingUploads(visits: 1) == const PendingUploads(visits: 2),
        isFalse,
      );
    });

    test('el aviso las nombra', () {
      expect(describePending(const PendingUploads(visits: 1)), '1 visita');
      expect(describePending(const PendingUploads(visits: 3)), '3 visitas');
      expect(
        describePending(const PendingUploads(reports: 1, visits: 2)),
        '1 reporte y 2 visitas',
      );
      expect(
        describePending(
          const PendingUploads(reports: 2, photos: 5, products: 1, visits: 1),
        ),
        '2 reportes, 5 fotos, 1 producto y 1 visita',
      );
    });

    test('el aviso sigue diciendo qué hacer', () {
      final body = signOutBlockedBody(
        const PendingUploads(visits: 1, needAttention: 1),
      );

      expect(body, contains('Tenés 1 visita sin enviar.'));
      expect(body, contains('Conectate a internet'));
      expect(body, contains('«Reintentar»'));
    });
  });
}
