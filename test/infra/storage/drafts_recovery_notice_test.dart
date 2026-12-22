// test/infra/storage/drafts_recovery_notice_test.dart
//
// SYNC-05 (D-20), decisión del orquestador (QA P1/P2): la marca del aviso se
// guarda en el box de ajustes con la cantidad rescatada y sobrevive a un
// reinicio hasta que el piletero toca «Entendido».

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/storage/drafts_recovery_notice.dart';
import 'package:gpg/infra/storage/hive_boxes.dart';
import 'package:gpg/infra/storage/safe_box_opener.dart';
import 'package:gpg/presentation/widgets/drafts_recovery_dialog.dart';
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
    dir = await Directory.systemTemp.createTemp('drafts_notice_test_');
    Hive.init(dir.path);
  });

  tearDown(() async {
    await Hive.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  /// Simula un reinicio de la app: cierra los boxes y los reabre.
  Future<DraftsRecoveryNoticeStore> reiniciar() async {
    await Hive.close();
    final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
    return DraftsRecoveryNoticeStore(settings);
  }

  test('sin marca no hay aviso', () async {
    final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
    expect(DraftsRecoveryNoticeStore(settings).read(), isNull);
  });

  test('la marca con la cantidad sobrevive a un reinicio y se borra', () async {
    final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
    await DraftsRecoveryNoticeStore(settings).save(recoveredCount: 3);

    final store = await reiniciar();
    expect(store.read()?.recoveredCount, 3);

    await store.clear();
    expect((await reiniciar()).read(), isNull);
  });

  test('el rescate parcial informa cuántos borradores recuperó', () async {
    final first = await Hive.openBox<ReportDraftModel>(HiveBoxes.drafts);
    await first.put('a', _draft('a'));
    await first.put('b', _draft('b'));
    await first.close();
    final file = File('${dir.path}/${HiveBoxes.drafts}.hive');
    final bytes = await file.readAsBytes();
    await file.writeAsBytes(bytes.sublist(0, bytes.length - 10));

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.wasQuarantined, isTrue);
    expect(result.recoveredCount, 1);
  });

  test('si no se rescata nada, recoveredCount es 0', () async {
    await File(
      '${dir.path}/${HiveBoxes.drafts}.hive',
    ).writeAsBytes(List<int>.generate(256, (i) => (i * 37 + 11) % 256));

    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
    );

    expect(result.wasQuarantined, isTrue);
    expect(result.recoveredCount, 0);
  });

  group('aviso en pantalla', () {
    Future<void> pump(
      WidgetTester tester,
      DraftsRecoveryNoticeStore store,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () =>
                    showPendingDraftsRecoveryNotice(context, store),
                child: const Text('home'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('home'));
      await tester.pumpAndSettle();
    }

    /// Guarda la marca en disco, reinicia y devuelve lo que se lee al volver a
    /// arrancar. El disco real se toca fuera del reloj falso del test.
    Future<_MemoryStore> marcaTrasReinicio(
      WidgetTester tester,
      int recovered,
    ) async {
      final notice = await tester.runAsync(() async {
        final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
        await DraftsRecoveryNoticeStore(
          settings,
        ).save(recoveredCount: recovered);
        return (await reiniciar()).read();
      });
      return _MemoryStore(notice);
    }

    testWidgets(
      'reinicio antes de Home: el aviso aparece después con la cantidad y '
      'se borra al tocar Entendido',
      (tester) async {
        final store = await marcaTrasReinicio(tester, 2);
        expect(store.notice?.recoveredCount, 2);

        await pump(tester, store);
        expect(find.text(kDraftsPartialRecoveryTitle), findsOneWidget);
        expect(find.textContaining('Recuperamos 2 borradores'), findsOneWidget);
        expect(store.cleared, isFalse);

        await tester.tap(find.text('Entendido'));
        await tester.pumpAndSettle();
        expect(find.text(kDraftsPartialRecoveryTitle), findsNothing);
        expect(store.cleared, isTrue);
      },
    );

    testWidgets('cerrar con atrás no borra la marca: vuelve a aparecer', (
      tester,
    ) async {
      final store = await marcaTrasReinicio(tester, 0);

      await pump(tester, store);
      expect(find.text(kDraftsRecoveryTitle), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(kDraftsRecoveryTitle), findsNothing);
      expect(store.cleared, isFalse);

      await tester.tap(find.text('home'));
      await tester.pumpAndSettle();
      expect(find.text(kDraftsRecoveryTitle), findsOneWidget);
    });

    testWidgets('singular: «1 borrador»', (tester) async {
      final store = await marcaTrasReinicio(tester, 1);

      await pump(tester, store);
      expect(find.textContaining('Recuperamos 1 borrador y'), findsOneWidget);
    });
  });
}

/// Marca en memoria: el widget no toca el disco (el disco se prueba arriba).
class _MemoryStore implements DraftsRecoveryNoticeStore {
  _MemoryStore(this.notice);

  DraftsRecoveryNotice? notice;
  bool cleared = false;

  @override
  DraftsRecoveryNotice? read() => notice;

  @override
  Future<void> clear() async {
    cleared = true;
    notice = null;
  }

  @override
  Future<void> save({required int recoveredCount}) async {
    notice = DraftsRecoveryNotice(recoveredCount: recoveredCount);
  }
}
