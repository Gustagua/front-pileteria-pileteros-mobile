// test/presentation/features/sync/sync_waiting_countdown_test.dart
//
// «Sincronizar ahora» no se saltea la espera de un 429 (mobile#94): mientras el
// servidor pidió esperar, el indicador de la pantalla dice cuánto falta para el
// próximo intento y baja la cuenta solo, para que el botón no parezca muerto.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:sync_engine/sync_engine.dart';

import 'fake_sync_engine.dart';

void main() {
  final until = DateTime.utc(2026, 12, 21, 12, 0, 30);

  group('los textos', () {
    test('segundos que faltan: redondea hacia arriba y nunca pasa de cero', () {
      expect(syncSecondsLeft(until, until.subtract(const Duration(seconds: 12))),
          12);
      expect(
        syncSecondsLeft(until, until.subtract(const Duration(milliseconds: 1))),
        1,
      );
      expect(syncSecondsLeft(until, until), 0);
      expect(syncSecondsLeft(until, until.add(const Duration(seconds: 5))), 0);
    });

    test('«Próximo intento en N s»', () {
      expect(syncNextAttemptLabel(12), 'Próximo intento en 12 s');
    });
  });

  group('el indicador global', () {
    test('lleva hasta cuándo pidió esperar el servidor', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      final overview = SyncOverview.build(
        jobs: await rig.store.list(ownerId: rig.ownerId),
        progress: SyncProgress(
          phase: SyncPhase.waiting,
          pendingJobs: 1,
          waitingUntil: until,
        ),
      );
      expect(overview.indicator.kind, SyncIndicatorKind.waiting);
      expect(overview.indicator.waitingUntil, until);
      expect(overview.indicator.label, kSyncWaiting);
    });

    test('con algo que necesita atención no cambia el texto ni la prioridad '
        'y suma la hora de espera (mobile#94, P1)', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 1);
      await rig.makeInvalid('r1', 'pileta_no_asignada');
      await rig.enqueueReport('r2');
      final overview = SyncOverview.build(
        jobs: await rig.store.list(ownerId: rig.ownerId),
        progress: SyncProgress(
          phase: SyncPhase.waiting,
          pendingJobs: 1,
          invalidJobs: 1,
          waitingUntil: until,
        ),
      );
      expect(overview.indicator.kind, SyncIndicatorKind.needsAttention);
      expect(overview.indicator.label, kSyncNeedsAttention);
      expect(overview.indicator.waitingUntil, until);
    });

    test('sin espera del servidor no hay hora de espera, ni con la cola '
        'vacía', () async {
      final rig = SyncRig();
      await rig.enqueueReport('r1');
      for (final progress in [
        const SyncProgress(pendingJobs: 1),
        SyncProgress(waitingUntil: until),
        SyncProgress(phase: SyncPhase.waiting, waitingUntil: until),
      ]) {
        final overview = SyncOverview.build(
          jobs: progress.pendingJobs == 0
              ? const []
              : await rig.store.list(ownerId: rig.ownerId),
          progress: progress,
        );
        final shouldCount =
            progress.phase == SyncPhase.waiting && progress.pendingJobs > 0;
        expect(
          overview.indicator.waitingUntil,
          shouldCount ? until : isNull,
          reason: '$progress',
        );
      }
    });

    test('un aviso con otra hora de espera es otro estado del indicador', () {
      const a = SyncIndicatorState(kind: SyncIndicatorKind.waiting, label: 'x');
      final b = SyncIndicatorState(
        kind: SyncIndicatorKind.waiting,
        label: 'x',
        waitingUntil: until,
      );
      expect(a == b, isFalse);
    });
  });

  group('la barra', () {
    late DateTime clock;

    setUp(() => clock = until.subtract(const Duration(seconds: 12)));

    Future<void> open(
      WidgetTester tester, {
      DateTime? waitingUntil,
      double textScale = 1,
    }) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SyncIndicatorBar(
                now: () => clock,
                state: SyncIndicatorState(
                  kind: SyncIndicatorKind.waiting,
                  label: kSyncWaiting,
                  count: 3,
                  waitingUntil: waitingUntil,
                ),
              ),
            ),
          ),
        ),
      );
    }

    Future<void> pass(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        clock = clock.add(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('dice cuánto falta y baja la cuenta cada segundo', (
      tester,
    ) async {
      await open(tester, waitingUntil: until);
      expect(find.text(kSyncWaiting), findsOneWidget);
      expect(find.text('Próximo intento en 12 s'), findsOneWidget);

      await pass(tester, 1);
      expect(find.text('Próximo intento en 11 s'), findsOneWidget);

      await pass(tester, 10);
      expect(find.text('Próximo intento en 1 s'), findsOneWidget);
    });

    testWidgets('con algo que necesita atención, el texto principal no cambia '
        'y la cuenta se ve debajo', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SyncIndicatorBar(
              now: () => clock,
              state: SyncIndicatorState(
                kind: SyncIndicatorKind.needsAttention,
                label: kSyncNeedsAttention,
                count: 1,
                waitingUntil: until,
              ),
            ),
          ),
        ),
      );

      expect(find.text(kSyncNeedsAttention), findsOneWidget);
      expect(find.text('Próximo intento en 12 s'), findsOneWidget);
      await pass(tester, 2);
      expect(find.text('Próximo intento en 10 s'), findsOneWidget);
    });

    testWidgets('al llegar a cero vuelve al texto sin cuenta y deja de contar', (
      tester,
    ) async {
      await open(tester, waitingUntil: until);

      await pass(tester, 12);

      expect(find.text(kSyncWaiting), findsOneWidget);
      expect(find.textContaining('Próximo intento'), findsNothing);
      // Sin segundero: no queda ningún temporizador vivo.
      await tester.pump(const Duration(seconds: 5));
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('sin hora de espera dice el texto de siempre', (tester) async {
      await open(tester);
      expect(find.text(kSyncWaiting), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(kSyncWaiting), findsOneWidget);
    });

    testWidgets('una espera nueva reinicia la cuenta', (tester) async {
      await open(tester, waitingUntil: until);
      await pass(tester, 2);

      await open(tester, waitingUntil: until.add(const Duration(seconds: 20)));

      expect(find.text('Próximo intento en 30 s'), findsOneWidget);
    });

    testWidgets('el lector de pantalla oye la cuenta', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester, waitingUntil: until);
      expect(
        find.bySemanticsLabel(
          RegExp(r'Próximo intento en 12 s\. 3'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('con el texto al 200 % no se desborda', (tester) async {
      await open(tester, waitingUntil: until, textScale: 2);
      expect(tester.takeException(), isNull);
      expect(find.textContaining('Próximo intento en 12 s'), findsOneWidget);
    });

    testWidgets('al salir de la pantalla no queda el temporizador', (
      tester,
    ) async {
      await open(tester, waitingUntil: until);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
      expect(tester.takeException(), isNull);
    });
  });

  group('con el controlador', () {
    testWidgets('el aviso del motor con espera llega al indicador', (
      tester,
    ) async {
      final rig = SyncRig();
      await rig.enqueueReport('r1', photos: 1);
      final controller = rig.controller();
      addTearDown(controller.dispose);
      await controller.start();

      rig.progress.publish(
        SyncProgress(
          phase: SyncPhase.waiting,
          pendingJobs: 2,
          waitingUntil: until,
        ),
      );
      await tester.pump(const Duration(milliseconds: 10));

      expect(controller.indicator.kind, SyncIndicatorKind.waiting);
      expect(controller.indicator.waitingUntil, until);
    });
  });
}
