// test/infra/sync/draft_cleanup_test.dart
//
// SYNC-05 (D-12): la limpieza de borradores de más de 7 días no borra un
// borrador cuyo ítem de cola no esté completado.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_config.dart';
import 'package:gpg/infra/sync/draft_cleanup.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:hive/hive.dart';

void main() {
  late Directory dir;
  late Box<ReportDraftModel> drafts;
  late Box<ReportQueueItem> queue;
  late Box<dynamic> mappings;
  final now = DateTime(2026, 12, 18, 12);
  final old = now.subtract(const Duration(days: 10));

  setUpAll(() {
    if (!Hive.isAdapterRegistered(10)) {
      Hive.registerAdapter(ReportDraftModelAdapter());
    }
    if (!Hive.isAdapterRegistered(11)) {
      Hive.registerAdapter(DraftPropiedadItemAdapter());
    }
    if (!Hive.isAdapterRegistered(12)) {
      Hive.registerAdapter(DraftTareaItemAdapter());
    }
    if (!Hive.isAdapterRegistered(13)) {
      Hive.registerAdapter(DraftProductoItemAdapter());
    }
    if (!Hive.isAdapterRegistered(14)) {
      Hive.registerAdapter(DraftMedicionItemAdapter());
    }
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('draft_cleanup_test_');
    Hive.init(dir.path);
    drafts = await Hive.openBox<ReportDraftModel>('drafts');
    queue = await Hive.openBox<ReportQueueItem>('queue');
    mappings = await Hive.openBox<dynamic>('mappings');
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Future<void> addDraft(
    String id,
    DraftStatus status, {
    DateTime? createdAt,
  }) async {
    await drafts.put(
      id,
      ReportDraftModel(
        localId: id,
        piscinaId: 'p1',
        cuentaId: 'c1',
        fechaVisita: old,
        status: status,
        createdAt: createdAt ?? old,
        updatedAt: old,
      ),
    );
  }

  Future<void> addQueueItem(String reporteId, QueueStatus status) async {
    final item = ReportQueueItem.fromDraft(
      reporteLocalId: reporteId,
      piscinaId: 'p1',
      cuentaId: 'c1',
      fechaVisita: old,
      payload: '{}',
      imagePaths: const [],
    )..status = status;
    await queue.put(item.clientLocalId, item);
  }

  Future<int> run() => cleanupOldDrafts(
    draftsBox: drafts,
    queueBox: queue,
    mappingsBox: mappings,
    logger: const NullLogger(),
    now: now,
  );

  test('borra un borrador viejo cuyo ítem de cola está completado', () async {
    await addDraft('a', DraftStatus.complete);
    await addQueueItem('a', QueueStatus.completed);

    expect(await run(), 1);
    expect(drafts.containsKey('a'), isFalse);
  });

  for (final status in [
    QueueStatus.pending,
    QueueStatus.processing,
    QueueStatus.retrying,
    QueueStatus.failed,
  ]) {
    test(
      'conserva un borrador viejo con ítem de cola ${status.name}',
      () async {
        await addDraft('a', DraftStatus.complete);
        await addQueueItem('a', status);

        expect(await run(), 0);
        expect(drafts.containsKey('a'), isTrue);
      },
    );
  }

  test(
    'conserva un borrador viejo sin ítem de cola ni mapeo (no se encoló)',
    () async {
      await addDraft('a', DraftStatus.complete);

      expect(await run(), 0);
      expect(drafts.containsKey('a'), isTrue);
    },
  );

  test(
    'borra un borrador viejo sin ítem (ya descartado) con mapeo del servidor',
    () async {
      await addDraft('a', DraftStatus.complete);
      await mappings.put('report_a', '123');

      expect(await run(), 1);
      expect(drafts.containsKey('a'), isFalse);
    },
  );

  test('con ítem pendiente el mapeo de otro reporte no cuenta', () async {
    await addDraft('a', DraftStatus.complete);
    await addQueueItem('a', QueueStatus.pending);
    await mappings.put('report_a', '123');

    expect(await run(), 0);
  });

  test('no toca borradores de 7 días o menos', () async {
    await addDraft(
      'a',
      DraftStatus.complete,
      createdAt: now.subtract(const Duration(days: 7)),
    );
    await addQueueItem('a', QueueStatus.completed);

    expect(await run(), 0);
    expect(drafts.containsKey('a'), isTrue);
  });

  test(
    'sigue limpiando borradores vacíos viejos y conserva los en progreso',
    () async {
      await addDraft('vacio', DraftStatus.empty);
      await addDraft('progreso', DraftStatus.inProgress);

      expect(await run(), 1);
      expect(drafts.containsKey('vacio'), isFalse);
      expect(drafts.containsKey('progreso'), isTrue);
    },
  );

  test('abrir el box para la limpieza no trunca un archivo dañado', () async {
    await drafts.close();
    final file = File('${dir.path}/${HiveBoxes.drafts}.hive');
    final garbage = List<int>.generate(232, (i) => (i * 37 + 11) % 256);
    await file.writeAsBytes(garbage);

    await expectLater(openDraftsBoxForCleanup(), throwsA(isA<HiveError>()));

    expect(await file.readAsBytes(), garbage);
  });
}
