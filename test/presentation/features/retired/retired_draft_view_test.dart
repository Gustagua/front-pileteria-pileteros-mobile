// El borrador de algo «dado de baja» (mobile#146): el aviso, sus datos,
// «Exportar» y «Descartar»; y el envío rechazado en «Sincronización».

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/datasources/impl/catalog_retention.dart';
import 'package:gpg/data/services/retired_drafts.dart';
import 'package:gpg/infra/storage/adapters/report_draft_model.dart';
import 'package:gpg/presentation/features/retired/retired_draft_view.dart';
import 'package:gpg/presentation/features/retired/retired_drafts_section.dart';
import 'package:gpg/presentation/features/retired/retired_texts.dart';
import 'package:gpg/presentation/features/sync/sync_texts.dart';
import 'package:gpg/presentation/features/sync/widgets/sync_job_cards.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

ReportDraftModel _draft() => ReportDraftModel(
  localId: '7_1',
  piscinaId: '7',
  cuentaId: 'c1',
  fechaVisita: DateTime(2026, 12, 22, 10, 5),
  status: DraftStatus.inProgress,
  createdAt: DateTime(2026, 12, 22),
  updatedAt: DateTime(2026, 12, 22),
  observacionGeneral: 'agua turbia',
  estadoPiscina: 1,
);

const _retired = [
  RetiredItem(CatalogKind.piscinas, 'Piscina del parque'),
  RetiredItem(CatalogKind.items, 'Cloro'),
];

class _Drafts extends Fake implements RetiredDrafts {
  final changed = StreamController<void>.broadcast();
  bool hasDraft = true;
  int exports = 0;
  int discards = 0;
  Completer<void>? pending;
  bool fails = false;

  @override
  Stream<void> get changes => changed.stream;

  @override
  List<RetiredDraft> list() => hasDraft
      ? [RetiredDraft(draft: _draft(), retired: _retired)]
      : const [];

  @override
  Future<RetiredDraftDetails?> details(String draftKey) async => hasDraft
      ? RetiredDraftDetails(
          draft: _draft(),
          retired: _retired,
          cuentaName: 'Hotel Sol',
          piscinaName: 'Piscina del parque',
          mediciones: const [(name: 'pH', value: '7.4')],
          tareas: const ['Cepillado'],
          productos: const [(name: 'Cloro', cantidad: 2)],
          fotos: const ['/no/existe.jpg'],
        )
      : null;

  @override
  Future<void> export(String draftKey) async {
    exports++;
    if (fails) throw StateError('sin espacio');
    await pending?.future;
  }

  @override
  Future<void> discard(String draftKey) async {
    if (fails) throw StateError('disco');
    discards++;
    hasDraft = false;
    changed.add(null);
  }
}

Future<void> _phone(WidgetTester tester, Widget home, {double text = 1}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.scrollUntilVisible(
    find.text(label),
    200,
    scrollable: find.byType(Scrollable).last,
  );
  await tester.tap(find.text(label));
  await tester.pump();
}

void main() {
  Widget view(_Drafts drafts) =>
      Scaffold(body: RetiredDraftView(drafts: drafts, draftKey: '7_1'));

  testWidgets('muestra cada aviso con su nombre y los datos', (tester) async {
    await _phone(tester, view(_Drafts()));

    expect(find.text('Esta piscina ya no está disponible'), findsOneWidget);
    expect(
      find.text(
        'Se borró del sistema o ya no está asignada a tu usuario. Podés '
        'exportar lo que cargaste o descartarlo. Si no lo esperabas, avisá a '
        'tu supervisor.',
      ),
      findsOneWidget,
    );
    expect(find.text('Este producto ya no está en el sistema'), findsOneWidget);
    expect(find.text('Piscina del parque'), findsOneWidget);
    for (final line in ['Hotel: Hotel Sol', 'pH: 7.4', 'Cepillado']) {
      await tester.scrollUntilVisible(
        find.text(line),
        100,
        scrollable: find.byType(Scrollable).last,
      );
    }
    await tester.scrollUntilVisible(
      find.text(kSyncDiscard),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text(kSyncExport), findsOneWidget);
  });

  testWidgets('un doble toque en «Exportar» exporta una vez', (tester) async {
    final drafts = _Drafts()..pending = Completer<void>();
    await _phone(tester, view(drafts));

    await _tap(tester, kSyncExport);
    await tester.tap(find.text(kSyncExport), warnIfMissed: false);
    drafts.pending!.complete();
    await tester.pumpAndSettle();

    expect(drafts.exports, 1);
  });

  testWidgets('si exportar falla avisa y el botón vuelve a andar', (
    tester,
  ) async {
    final drafts = _Drafts()..fails = true;
    await _phone(tester, view(drafts));

    await _tap(tester, kSyncExport);
    await tester.pumpAndSettle();
    expect(find.text(kSyncExportFailed), findsOneWidget);

    drafts.fails = false;
    await _tap(tester, kSyncExport);
    await tester.pumpAndSettle();
    expect(drafts.exports, 2);
  });

  testWidgets('«Descartar» pide confirmación', (tester) async {
    final drafts = _Drafts();
    var discarded = 0;
    await _phone(
      tester,
      RetiredDraftView(
        drafts: drafts,
        draftKey: '7_1',
        onDiscarded: () => discarded++,
      ),
    );

    await _tap(tester, kSyncDiscard);
    await tester.pumpAndSettle();
    expect(find.text(kSyncDiscardTitle), findsOneWidget);
    await tester.tap(find.text(kSyncDiscardCancel));
    await tester.pumpAndSettle();
    expect(drafts.discards, 0);

    await _tap(tester, kSyncDiscard);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, kSyncDiscardConfirm));
    await tester.pumpAndSettle();
    expect(drafts.discards, 1);
    expect(discarded, 1);
  });

  testWidgets('el aviso de arriba abre el borrador y se va al descartarlo', (
    tester,
  ) async {
    final drafts = _Drafts();
    await _phone(tester, Scaffold(body: RetiredDraftsSection(drafts: drafts)));
    final title = _retired.map(retiredMessage).join('\n');

    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(find.text(kRetiredDraftTitle), findsOneWidget);
    // Volver y reentrar.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();

    await _tap(tester, kSyncDiscard);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, kSyncDiscardConfirm));
    await tester.pumpAndSettle();

    expect(find.text(title), findsNothing);
  });

  testWidgets('con texto al 200 % no se rompe', (tester) async {
    final drafts = _Drafts();
    await _phone(tester, view(drafts), text: 2);
    await tester.scrollUntilVisible(
      find.text(kSyncDiscard),
      200,
      scrollable: find.byType(Scrollable).last,
    );

    await _phone(
      tester,
      Scaffold(body: RetiredDraftsSection(drafts: drafts)),
      text: 2,
    );

    expect(tester.takeException(), isNull);
  });

  test('si el servidor dice el motivo exacto, se muestra ese', () {
    expect(
      retiredSyncReason('pileta_no_asignada', _retired),
      syncErrorText('pileta_no_asignada', isInvalid: true),
    );
    // Sin nada dado de baja no cambia nada.
    expect(retiredSyncReason('pileta_no_asignada', const []), isNull);
  });

  test('la cuenta desactivada tiene su aviso', () {
    expect(
      syncErrorText('cuenta_desactivada', isInvalid: true),
      'Tu cuenta está desactivada, así que no se puede enviar. Lo que '
      'cargaste sigue en este teléfono. Avisá a tu supervisor.',
    );
  });

  testWidgets('el envío rechazado dice el motivo y deja dos acciones', (
    tester,
  ) async {
    final store = InMemoryJobStore();
    await store.enqueue(
      NewJob(
        id: 'r1',
        type: JobType.report,
        ownerId: 'u1',
        createdAt: DateTime(2026, 12, 22),
        payload: const {'p_piscina_id': 7},
      ),
    );
    final job = (await store.get('r1'))!;
    final reason = retiredSyncReason('producto_inexistente', _retired)!;

    await _phone(
      tester,
      Scaffold(
        body: SyncInvalidJob(
          label: 'Reporte',
          job: job,
          busy: false,
          onRetry: () {},
          onExport: () {},
          onDiscard: () {},
          retiredReason: reason,
        ),
      ),
    );

    expect(
      find.text('Este producto ya no está en el sistema: Cloro'),
      findsOneWidget,
    );
    expect(find.text(kSyncExport), findsOneWidget);
    expect(find.text(kSyncDiscard), findsOneWidget);
    expect(find.text(kSyncRetry), findsNothing);
  });
}
