// test/infra/sync/photo_cleanup/photo_reference_source_test.dart
//
// SYNC-23 (mobile#68, T-25): las fuentes que dicen qué archivos de fotos
// nombran los borradores y las colas viejas, y el barrido con ellas sobre
// boxes reales de Hive.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/queue_item_model.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/photo_job_payload.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_file_sweeper.dart';
import 'package:gpg/infra/sync/photo_cleanup/photo_reference_source.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late Directory dir;
  late Directory docs;
  final when = DateTime.utc(2026, 12, 1);

  setUpAll(() {
    void reg<T>(TypeAdapter<T> adapter) {
      if (!Hive.isAdapterRegistered(adapter.typeId)) {
        Hive.registerAdapter(adapter);
      }
    }

    reg(ReportDraftModelAdapter());
    reg(DraftPropiedadItemAdapter());
    reg(DraftTareaItemAdapter());
    reg(DraftProductoItemAdapter());
    reg(DraftMedicionItemAdapter());
    reg(DraftStatusAdapter());
    reg(QueueStatusAdapter());
    reg(ReportQueueItemAdapter());
    reg(QueueItemModelAdapter());
    reg(QueueItemStatusAdapter());
    reg(QueueItemTypeAdapter());
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('photo_refs_hive_');
    docs = await Directory.systemTemp.createTemp('photo_refs_docs_');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
    if (await docs.exists()) await docs.delete(recursive: true);
  });

  ReportDraftModel draft(String id, List<String> fotos) => ReportDraftModel(
    localId: id,
    piscinaId: 'p',
    cuentaId: 'c',
    fechaVisita: when,
    fotosPaths: fotos,
    status: DraftStatus.inProgress,
    createdAt: when,
    updatedAt: when,
  );

  group('BoxPhotoReferences', () {
    test('borradores: entrega las rutas de fotos de cada uno, en cualquier '
        'estado', () async {
      final box = await Hive.openBox<ReportDraftModel>('drafts');
      await box.put('a', draft('a', ['/x/report_photos/1.jpg']));
      await box.put('b', draft('b', ['/x/report_photos/2.jpg', 'c.jpg']));

      final texts = await BoxPhotoReferences.drafts(() => box).namedTexts();

      expect(
        texts,
        containsAll(['/x/report_photos/1.jpg', '/x/report_photos/2.jpg']),
      );
      expect(texts, hasLength(3));
    });

    test(
      'cola vieja de reportes: rutas por subir, faltantes y payload',
      () async {
        final box = await Hive.openBox<ReportQueueItem>('queue');
        final item = ReportQueueItem(
          clientLocalId: 'c1',
          reporteLocalId: 'r1',
          piscinaId: 'p',
          cuentaId: 'c',
          fechaVisita: when,
          payload: '{"fotos":["report_photos/p.jpg"]}',
          imagePaths: const ['/d/report_photos/i.jpg'],
          missingPhotoPaths: const ['/d/report_photos/m.jpg'],
          status: QueueStatus.completed,
        );
        await box.put('c1', item);

        final texts = await BoxPhotoReferences.legacyReportQueue(
          () => box,
        ).namedTexts();

        expect(texts, contains('/d/report_photos/i.jpg'));
        expect(texts, contains('/d/report_photos/m.jpg'));
        expect(texts.any((t) => t.contains('report_photos/p.jpg')), isTrue);
      },
    );

    test('cola vieja genérica: el payload de cada ítem', () async {
      final box = await Hive.openBox<QueueItemModel>('legacy');
      await box.put(
        'q',
        QueueItemModel(
          id: 'q',
          type: QueueItemType.photo,
          localId: 'l',
          payload: '{"path":"/d/report_photos/q.jpg"}',
          createdAt: when,
          updatedAt: when,
        ),
      );

      final texts = await BoxPhotoReferences.legacyQueue(
        () => box,
      ).namedTexts();

      expect(texts.single, contains('report_photos/q.jpg'));
    });

    test('un box cerrado o ausente es «no disponible», no «vacío»', () async {
      final box = await Hive.openBox<ReportDraftModel>('drafts');
      await box.close();

      expect(
        BoxPhotoReferences.drafts(() => box).namedTexts(),
        throwsA(isA<PhotoReferenceUnavailable>()),
      );
      expect(
        BoxPhotoReferences.drafts(() => null).namedTexts(),
        throwsA(isA<PhotoReferenceUnavailable>()),
      );
    });

    test(
      'una entrada de un tipo que no sabe leer es «no disponible»',
      () async {
        final box = await Hive.openBox<dynamic>('mezcla');
        await box.put('x', 'texto suelto');

        expect(
          BoxPhotoReferences.drafts(() => box).namedTexts(),
          throwsA(isA<PhotoReferenceUnavailable>()),
        );
      },
    );
  });

  group('el barrido con borradores y colas viejas reales', () {
    test('no borra la foto de un borrador, de la cola vieja de reportes ni '
        'de la cola vieja genérica; sí la que nadie nombra', () async {
      final drafts = await Hive.openBox<ReportDraftModel>('drafts');
      final reports = await Hive.openBox<ReportQueueItem>('reports');
      final legacy = await Hive.openBox<QueueItemModel>('legacy');
      await drafts.put('d', draft('d', ['${docs.path}/report_photos/d.jpg']));
      await reports.put(
        'r',
        ReportQueueItem(
          clientLocalId: 'r',
          reporteLocalId: 'rep',
          piscinaId: 'p',
          cuentaId: 'c',
          fechaVisita: when,
          payload: '{}',
          imagePaths: const ['/otro/contenedor/Documents/report_photos/r.jpg'],
        ),
      );
      await legacy.put(
        'q',
        QueueItemModel(
          id: 'q',
          type: QueueItemType.photo,
          localId: 'l',
          payload: '{"path":"report_photos/q.jpg"}',
          createdAt: when,
          updatedAt: when,
        ),
      );

      final store = InMemoryJobStore();
      final clock = FakeClock(DateTime.utc(2026, 12, 21, 12));
      final files = <String, File>{};
      for (final name in ['d', 'r', 'q', 'libre']) {
        final file = File('${docs.path}/report_photos/$name.jpg')
          ..createSync(recursive: true)
          ..writeAsBytesSync([1]);
        files[name] = file;
        final at = clock.now().subtract(const Duration(days: 5));
        await store.enqueue(
          NewJob(
            id: name,
            type: JobType.photo,
            ownerId: 'u1',
            createdAt: at,
            payload: PhotoJobPayload.forCapturedFile(
              photoId: name,
              reportLocalId: 'rep',
              relativePath: 'report_photos/$name.jpg',
              bytes: 1,
            ).toJson(),
          ),
        );
        await store.claimReady(ownerId: 'u1', now: at);
        await store.markDone(name, at: at, result: {'estado': 'vinculada'});
      }

      final report = await PhotoFileSweeper(
        store: store,
        paths: PhotoPaths(documentsDirectory: () async => docs.path),
        clock: clock,
        references: [
          BoxPhotoReferences.drafts(() => drafts),
          BoxPhotoReferences.legacyReportQueue(() => reports),
          BoxPhotoReferences.legacyQueue(() => legacy),
        ],
      ).sweep(ownerId: 'u1');

      expect(report.deleted, 1);
      expect(report.keptByReference, 3);
      expect(files['libre']!.existsSync(), isFalse);
      expect(files['d']!.existsSync(), isTrue);
      expect(files['r']!.existsSync(), isTrue);
      expect(files['q']!.existsSync(), isTrue);

      // Cuando el borrador se va, la próxima vez su foto sí se borra; las de
      // las colas viejas siguen protegidas.
      await drafts.delete('d');
      final later = await PhotoFileSweeper(
        store: store,
        paths: PhotoPaths(documentsDirectory: () async => docs.path),
        clock: clock,
        references: [
          BoxPhotoReferences.drafts(() => drafts),
          BoxPhotoReferences.legacyReportQueue(() => reports),
          BoxPhotoReferences.legacyQueue(() => legacy),
        ],
      ).sweep(ownerId: 'u1');
      expect(later.deleted, 1);
      expect(later.keptByReference, 2);
      expect(files['d']!.existsSync(), isFalse);
      expect(files['r']!.existsSync(), isTrue);
    });
  });
}
