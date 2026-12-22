// test/infra/sync/draft_cleanup_test.dart
//
// SYNC-05 (D-12): la limpieza de borradores de más de 7 días no borra un
// borrador cuyo reporte el servidor no haya confirmado (marca `report_<id>` del
// box de mapeos, que escribe la limpieza del ciclo).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/sync/draft_cleanup.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:hive_ce/hive.dart';

void main() {
  late Directory dir;
  late Box<ReportDraftModel> drafts;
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
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('draft_cleanup_test_');
    Hive.init(dir.path);
    drafts = await Hive.openBox<ReportDraftModel>('drafts');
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

  Future<int> run() => cleanupOldDrafts(
    draftsBox: drafts,
    mappingsBox: mappings,
    logger: const NullLogger(),
    now: now,
  );

  test('borra un borrador viejo cuyo reporte el servidor confirmó', () async {
    await addDraft('a', DraftStatus.complete);
    await mappings.put('report_a', '123');

    expect(await run(), 1);
    expect(drafts.containsKey('a'), isFalse);
  });

  test(
    'conserva un borrador viejo sin la marca del servidor (no se confirmó)',
    () async {
      await addDraft('a', DraftStatus.complete);

      expect(await run(), 0);
      expect(drafts.containsKey('a'), isTrue);
    },
  );

  test('la marca de otro reporte no confirma a este', () async {
    await addDraft('a', DraftStatus.complete);
    await mappings.put('report_b', '123');

    expect(await run(), 0);
    expect(drafts.containsKey('a'), isTrue);
  });

  test('borra un borrador viejo que el piletero descartó (isSettled)', () async {
    await addDraft('a', DraftStatus.complete);

    final deleted = await cleanupOldDrafts(
      draftsBox: drafts,
      mappingsBox: mappings,
      logger: const NullLogger(),
      isSettled: (id) => id == 'a',
      now: now,
    );

    expect(deleted, 1);
    expect(drafts.containsKey('a'), isFalse);
  });

  test('no toca borradores de 7 días o menos', () async {
    await addDraft(
      'a',
      DraftStatus.complete,
      createdAt: now.subtract(const Duration(days: 7)),
    );
    await mappings.put('report_a', '123');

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
