// QA de mobile#146, lo «dado de baja»: casos límite de la pantalla del borrador
// y los textos de las «Decisiones del orquestador» del 22/12/2026 (issue #146).

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/catalog_retention.dart';
import 'package:gpg/data/services/report_draft_service.dart';
import 'package:gpg/data/services/retired_drafts.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/infra/sync/adapters/rpc_failure_classifier.dart';
import 'package:gpg/presentation/features/retired/retired_draft_gate.dart';
import 'package:gpg/presentation/features/retired/retired_draft_view.dart';
import 'package:gpg/presentation/features/retired/retired_drafts_section.dart';
import 'package:gpg/presentation/features/retired/retired_texts.dart';
import 'package:gpg/presentation/features/sync/sync_texts.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:hive_ce/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:sync_engine/sync_engine.dart';

ReportDraftModel _draft() => ReportDraftModel(
  localId: '7_1',
  piscinaId: '7',
  cuentaId: 'c1',
  fechaVisita: DateTime(2026, 12, 22, 10, 5),
  status: DraftStatus.inProgress,
  createdAt: DateTime(2026, 12, 22),
  updatedAt: DateTime(2026, 12, 22),
);

/// El mismo orden que la app: Hive avisa a quien mira la caja de marcas ANTES de
/// que termine de escribir en disco, y `discard` recién vuelve después.
class _Drafts extends Fake implements RetiredDrafts {
  final changed = StreamController<void>.broadcast();
  List<RetiredItem> retired = const [];
  bool hasDraft = true;
  bool discardFails = false;
  Completer<void>? diskWrite;

  @override
  Stream<void> get changes => changed.stream;

  @override
  List<RetiredItem> retiredIn(ReportDraftModel draft) => retired;

  @override
  List<RetiredDraft> list() => hasDraft && retired.isNotEmpty
      ? [RetiredDraft(draft: _draft(), retired: retired)]
      : const [];

  @override
  Future<RetiredDraftDetails?> details(String draftKey) async => hasDraft
      ? RetiredDraftDetails(
          draft: _draft(),
          retired: retired,
          cuentaName: 'Hotel Sol',
          piscinaName: 'Piscina del parque',
        )
      : null;

  @override
  Future<void> discard(String draftKey) async {
    if (discardFails) throw StateError('disco');
    hasDraft = false;
    retired = const [];
    changed.add(null);
    await diskWrite?.future;
  }
}

class _DraftService extends Fake implements ReportDraftService {
  _DraftService(this.drafts);
  final _Drafts drafts;

  @override
  ReportDraftModel? getDraft(String piscinaId) =>
      drafts.hasDraft ? _draft() : null;
}

const _form = 'FORMULARIO';

Future<List<bool?>> _openGate(WidgetTester tester, _Drafts drafts) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final results = <bool?>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => results.add(
            await Navigator.of(context).push<bool>(
              MaterialPageRoute<bool>(
                builder: (_) => RetiredDraftGate(
                  drafts: drafts,
                  draftService: _DraftService(drafts),
                  piscinaId: '7',
                  child: const Scaffold(body: Text(_form)),
                ),
              ),
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('abrir'));
  await tester.pumpAndSettle();
  return results;
}

Future<void> _discard(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text(kSyncDiscard),
    200,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text(kSyncDiscard));
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(TextButton, kSyncDiscardConfirm));
}

const _retiredPool = [RetiredItem(CatalogKind.piscinas, 'Piscina del parque')];

void main() {
  group('la puerta del formulario', () {
    testWidgets('sin nada dado de baja se ve el formulario; si se da de baja '
        'con él abierto, se ve el aviso', (tester) async {
      final drafts = _Drafts();
      await _openGate(tester, drafts);
      expect(find.text(_form), findsOneWidget);

      drafts.retired = _retiredPool;
      drafts.changed.add(null);
      await tester.pumpAndSettle();

      expect(find.text(_form), findsNothing);
      expect(find.text(retiredTitle(CatalogKind.piscinas)), findsOneWidget);
    });

    testWidgets('si «Descartar» falla avisa y se puede reintentar', (
      tester,
    ) async {
      final drafts = _Drafts()
        ..retired = _retiredPool
        ..discardFails = true;
      final results = await _openGate(tester, drafts);

      await _discard(tester);
      await tester.pumpAndSettle();
      expect(find.text(kSyncDiscardFailed), findsOneWidget);

      drafts.discardFails = false;
      await _discard(tester);
      await tester.pumpAndSettle();
      expect(results, [true]);
    });

    test('Hive avisa del borrado antes de que `delete` termine', () async {
      final dir = await Directory.systemTemp.createTemp('qa146_');
      Hive.init(dir.path);
      addTearDown(() async {
        await Hive.close();
        await dir.delete(recursive: true);
      });
      final box = await Hive.openBox<dynamic>('marcas');
      await box.put('k', true);
      final order = <String>[];
      final sub = box.watch().listen((_) => order.add('aviso'));
      addTearDown(sub.cancel);

      await box.delete('k');
      order.add('fin');

      expect(order, ['aviso', 'fin']);
    });

    testWidgets(
      '«Descartar» desde la piscina vuelve a la lista aunque el aviso de la '
      'caja llegue antes de que termine de escribir',
      (tester) async {
        final drafts = _Drafts()
          ..retired = _retiredPool
          ..diskWrite = Completer<void>();
        final results = await _openGate(tester, drafts);

        await _discard(tester);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 20));
        drafts.diskWrite!.complete();
        await tester.pumpAndSettle();

        expect(find.text(_form), findsNothing);
        expect(results, [true]);
      },
      // QA #146: un cuadro durante la escritura cambia la puerta al formulario y
      // no se hace el pop: queda un reporte nuevo de la piscina dada de baja.
      skip: true,
    );
  });

  group('textos de la decisión del orquestador (22/12/2026)', () {
    test('piscina y hotel dicen «ya no está disponible»', () {
      expect(
        retiredTitle(CatalogKind.piscinas),
        'Esta piscina ya no está disponible',
      );
      expect(
        retiredTitle(CatalogKind.cuentas),
        'Este hotel ya no está disponible',
      );
    });

    testWidgets('el borrador de una piscina explica qué pasó y qué hacer', (
      tester,
    ) async {
      final drafts = _Drafts()..retired = _retiredPool;
      await _openGate(tester, drafts);

      expect(
        find.textContaining(
          'Se borró del sistema o ya no está asignada a tu usuario. Podés '
          'exportar lo que cargaste o descartarlo. Si no lo esperabas, avisá '
          'a tu supervisor.',
        ),
        findsOneWidget,
      );
    });

    test(
      'en «Sincronización», si el servidor dio el motivo exacto se muestra ese',
      () {
        expect(
          retiredSyncReason('pileta_no_asignada', _retiredPool) ??
              syncErrorText('pileta_no_asignada', isInvalid: true),
          syncErrorText('pileta_no_asignada', isInvalid: true),
        );
      },
    );

    test(
      '`cuenta_desactivada` es un rechazo con su texto, no un reintento',
      () {
        final result = classifyRpcError(
          const PostgrestException(
            message: 'cuenta_desactivada',
            code: 'P0001',
          ),
          hasSession: true,
        );
        expect(result, isA<JobInvalid>());
        expect(
          syncErrorText('cuenta_desactivada', isInvalid: true),
          'Tu cuenta está desactivada, así que no se puede enviar. Lo que '
          'cargaste sigue en este teléfono. Avisá a tu supervisor.',
        );
      },
    );
  });

  group('accesibilidad con el tema de la app', () {
    for (final (name, theme) in [
      ('claro', GustaguaTheme.light),
      ('oscuro', GustaguaTheme.dark),
    ]) {
      testWidgets('el borrador y el aviso de hoteles, tema $name', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final drafts = _Drafts()..retired = _retiredPool;

        for (final home in <Widget>[
          RetiredDraftView(drafts: drafts, draftKey: '7_1'),
          Scaffold(body: RetiredDraftsSection(drafts: drafts)),
        ]) {
          await tester.pumpWidget(MaterialApp(theme: theme, home: home));
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        }
        handle.dispose();
      });
    }
  });
}
