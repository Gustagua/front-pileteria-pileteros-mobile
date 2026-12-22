// test/infra/storage/safe_box_opener_test.dart
//
// T-22 (SYNC-05, D-20): un box dañado no se borra: se aparta y se avisa.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/storage/safe_box_opener.dart';
import 'package:hive_ce/hive.dart';

ReportDraftModel _draft(String id) => ReportDraftModel(
  localId: id,
  piscinaId: 'p1',
  cuentaId: 'c1',
  fechaVisita: DateTime(2026, 12, 18),
  status: DraftStatus.inProgress,
  createdAt: DateTime(2026, 12, 18),
  updatedAt: DateTime(2026, 12, 18),
);

void main() {
  late Directory dir;
  late File boxFile;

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
    dir = await Directory.systemTemp.createTemp('safe_box_test_');
    Hive.init(dir.path);
    boxFile = File('${dir.path}/${HiveBoxes.drafts}.hive');
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  List<File> aside() => dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path.contains('.hive.corrupto-'))
      .toList();

  test('un box sano abre normal y no se aparta nada', () async {
    final first = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    await first.put('a', _draft('a'));
    await first.close();

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.wasQuarantined, isFalse);
    expect(result.box.get('a')?.localId, 'a');
    expect(aside(), isEmpty);
  });

  test(
    'T-22: con bytes inválidos el original queda al lado y la app arranca',
    () async {
      final garbage = List<int>.generate(512, (i) => (i * 37 + 11) % 256);
      await boxFile.writeAsBytes(garbage);

      final result = await openBoxPreservingCorrupt<ReportDraftModel>(
        HiveBoxes.drafts,
        directoryPath: dir.path,
      );

      expect(result.wasQuarantined, isTrue);
      expect(result.box.isOpen, isTrue);
      expect(result.box.isEmpty, isTrue);

      final apartados = aside();
      expect(apartados, hasLength(1));
      expect(apartados.single.path, result.quarantinedPath);
      expect(
        await apartados.single.readAsBytes(),
        garbage,
        reason: 'el archivo original se conserva intacto',
      );

      // El box nuevo es usable.
      await result.box.put('nuevo', _draft('nuevo'));
      expect(result.box.get('nuevo')?.localId, 'nuevo');
    },
  );

  test('un archivo cortado a mitad rescata los borradores legibles', () async {
    final first = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    await first.put('a', _draft('a'));
    await first.put('b', _draft('b'));
    await first.close();
    final bytes = await boxFile.readAsBytes();
    // Corta el último registro.
    await boxFile.writeAsBytes(bytes.sublist(0, bytes.length - 10));

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.wasQuarantined, isTrue);
    expect(result.box.get('a')?.localId, 'a');
    expect(
      await File(result.quarantinedPath!).length(),
      bytes.length - 10,
      reason: 'el original apartado no se trunca',
    );
  });

  test('dos recuperaciones seguidas no pisan el archivo apartado', () async {
    final when = DateTime.utc(2026, 12, 18, 12);
    for (var i = 0; i < 2; i++) {
      await boxFile.writeAsBytes(List<int>.filled(300, 7 + i));
      final result = await openBoxPreservingCorrupt<ReportDraftModel>(
        HiveBoxes.drafts,
        directoryPath: dir.path,
        now: when,
      );
      expect(result.wasQuarantined, isTrue);
      await result.box.close();
    }
    expect(aside(), hasLength(2));
  });
}
