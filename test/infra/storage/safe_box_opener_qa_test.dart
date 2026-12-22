// test/infra/storage/safe_box_opener_qa_test.dart
//
// QA #23 (SYNC-05, D-20): casos límite de la apertura que no borra el box.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/storage/safe_box_opener.dart';
import 'package:gustagua_core/gustagua_core.dart' show LoggerPort;
import 'package:hive_ce/hive.dart';

ReportDraftModel _draft(String id, {String observacion = ''}) =>
    ReportDraftModel(
      localId: id,
      piscinaId: 'p1',
      cuentaId: 'c1',
      fechaVisita: DateTime(2026, 12, 18),
      status: DraftStatus.inProgress,
      createdAt: DateTime(2026, 12, 18),
      updatedAt: DateTime(2026, 12, 18),
      observacionGeneral: observacion,
    );

class _RecordingLogger implements LoggerPort {
  final entries = <String>[];

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      entries.add('$message $ctx');

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      entries.add('$message $ctx');

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      entries.add('$message $ctx');

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => entries.add('$message $exception $ctx');
}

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
    dir = await Directory.systemTemp.createTemp('safe_box_qa_');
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
      .where((f) => f.path.contains('.corrupto-'))
      .toList();

  test('un archivo vacío (0 bytes) abre sin apartar nada', () async {
    await boxFile.writeAsBytes(const []);

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.wasQuarantined, isFalse);
    expect(aside(), isEmpty);
  });

  test('con bytes danados en el medio el original apartado queda idéntico y '
      'el box nuevo persiste', () async {
    final first = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    for (final id in ['a', 'b', 'c']) {
      await first.put(id, _draft(id, observacion: 'obs-$id' * 20));
    }
    await first.close();
    final original = await boxFile.readAsBytes();
    final danado = List<int>.from(original);
    for (var i = original.length ~/ 3; i < original.length ~/ 3 + 40; i++) {
      danado[i] = 0xFF;
    }
    await boxFile.writeAsBytes(danado);

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.box.isOpen, isTrue);
    // Sea cual sea el rescate, el original apartado no pierde un solo byte.
    if (result.wasQuarantined) {
      expect(await File(result.quarantinedPath!).readAsBytes(), danado);
    }
    // El box entregado es usable y lo escrito sobrevive a un reinicio.
    await result.box.put('nuevo', _draft('nuevo'));
    await result.box.close();
    final reopened = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );
    expect(reopened.wasQuarantined, isFalse);
    expect(reopened.box.get('nuevo')?.localId, 'nuevo');
  });

  test('nunca borra: tras N arranques con archivo danado hay N archivos '
      'apartados', () async {
    for (var i = 0; i < 3; i++) {
      await boxFile.writeAsBytes(List<int>.filled(400, 20 + i));
      final result = await openBoxPreservingCorrupt<ReportDraftModel>(
        HiveBoxes.drafts,
        directoryPath: dir.path,
      );
      expect(result.wasQuarantined, isTrue);
      await result.box.close();
    }
    expect(aside(), hasLength(3));
  });

  test(
    'el log del apartado no incluye el contenido de los borradores',
    () async {
      final first = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
      await first.put('a', _draft('a', observacion: 'DATO-SENSIBLE-CLIENTE'));
      await first.close();
      final bytes = await boxFile.readAsBytes();
      await boxFile.writeAsBytes(
        List<int>.from(bytes)..setRange(0, 8, List<int>.filled(8, 0xFF)),
      );
      final logger = _RecordingLogger();

      await openBoxPreservingCorrupt<ReportDraftModel>(
        HiveBoxes.drafts,
        directoryPath: dir.path,
        logger: logger,
      );

      expect(
        logger.entries.join('\n'),
        isNot(contains('DATO-SENSIBLE-CLIENTE')),
      );
    },
  );
}
