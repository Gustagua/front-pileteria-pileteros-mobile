// QA de mobile#125 (PR #127): la tarjeta del hotel con un envío en «Necesita
// atención»: contraste, toque sobre la insignia, temas, anchos chicos y la
// regla del conteo con la cola (otro dueño, hora local, descartar y reintentar).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/hotels/widgets/hotel_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync/fake_sync_engine.dart';

final _ts = DateTime(2026, 12, 22);

HotelCard _card({
  int attention = 1,
  String nombre = 'Hotel Sol',
  VoidCallback? onTap,
}) => HotelCard(
  cuenta: Cuenta(
    id: 'c1',
    tipo: TipoCuenta.empresa,
    nombre: nombre,
    activo: true,
    createdAt: _ts,
    updatedAt: _ts,
  ),
  piscinasCount: 3,
  completedCount: 3,
  needsAttentionCount: attention,
  onTap: onTap ?? () {},
);

Future<void> _pump(
  WidgetTester tester,
  Widget card, {
  double width = 360,
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: SingleChildScrollView(child: card)),
      ),
    ),
  );
}

double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('QA #125 · la insignia «Necesita atención» del hotel', () {
    for (final entry in {
      'claro': GustaguaTheme.light,
      'oscuro': GustaguaTheme.dark,
    }.entries) {
      testWidgets(
        'tema ${entry.key}: texto con contraste AA (4,5:1) sobre su fondo',
        (tester) async {
          await _pump(tester, _card(), theme: entry.value);

          final context = tester.element(find.byType(HotelCard));
          final scheme = Theme.of(context).colorScheme;
          final text = tester.widget<Text>(find.text('Necesita atención'));
          expect(text.style?.color, scheme.error);
          expect(
            _contrast(scheme.error, scheme.surface),
            greaterThanOrEqualTo(4.5),
          );
          expect(find.byIcon(Icons.check), findsNothing);
        },
      );
    }

    testWidgets('tocar la insignia abre el hotel (no intercepta el toque)', (
      tester,
    ) async {
      var toques = 0;
      await _pump(tester, _card(onTap: () => toques++));

      await tester.tap(find.text('Necesita atención'));
      expect(toques, 1);
    });

    testWidgets('el estado se anuncia una sola vez a un lector de pantalla', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _card(attention: 3));

      expect(
        find.bySemanticsLabel(RegExp('Necesita atención')),
        findsOneWidget,
      );
      handle.dispose();
    });

    for (final width in [320.0, 360.0]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets(
          'ancho $width y texto x$scale: la insignia queda dentro de la tarjeta '
          'y de la imagen superior',
          (tester) async {
            await _pump(
              tester,
              _card(
                nombre: 'Gran Hotel Costanera del Sol y de las Playas del Sur',
              ),
              width: width,
              textScale: scale,
            );
            tester
                .takeException(); // la fuente de prueba es más ancha que la real

            final card = tester.getRect(find.byType(HotelCard));
            final badge = tester.getRect(find.text('Necesita atención'));
            expect(badge.left, greaterThanOrEqualTo(card.left));
            expect(badge.right, lessThanOrEqualTo(card.right));
            // La imagen placeholder mide 120 de alto: la insignia no pisa el nombre.
            final name = tester.getRect(
              find.textContaining('Gran Hotel Costanera'),
            );
            expect(badge.bottom, lessThanOrEqualTo(name.top));
          },
        );
      }
    }
  });

  group('QA #125 · la regla del conteo con la cola', () {
    late SyncRig rig;
    late SyncStatusController controller;
    // Hora local construida con el constructor local: vale en cualquier huso.
    final now = DateTime(2026, 12, 22, 23, 59);

    setUp(() {
      rig = SyncRig();
      controller = rig.controller();
    });
    tearDown(() => controller.dispose());

    Future<void> enqueue(
      String id, {
      required int pool,
      required DateTime at,
    }) => rig.store.enqueueAll([
      NewJob(
        id: id,
        type: JobType.report,
        ownerId: 'u1',
        createdAt: at.toUtc(),
        group: id,
        payload: {'p_piscina_id': pool},
      ),
      NewJob(
        id: '$id-f1',
        type: JobType.photo,
        ownerId: 'u1',
        createdAt: at.toUtc(),
        group: id,
        dependsOn: [id],
        payload: const {'bytes': 100},
      ),
    ]);

    Future<void> failPhoto(String id) async {
      await rig.markDone([id]);
      await rig.makeInvalid('$id-f1', 'tipo_no_permitido');
    }

    test(
      'un reporte hecho a las 23:30 hora local cuenta como de hoy',
      () async {
        await enqueue('r1', pool: 1, at: DateTime(2026, 12, 22, 23, 30));
        await failPhoto('r1');
        await controller.start();

        expect(poolsNeedingAttentionToday(controller.overview, [1], now), 1);
      },
    );

    test('un reporte de anoche a las 23:59 no cuenta como de hoy', () async {
      await enqueue('r1', pool: 1, at: DateTime(2026, 12, 21, 23, 59));
      await failPhoto('r1');
      await controller.start();

      expect(poolsNeedingAttentionToday(controller.overview, [1], now), 0);
    });

    test('el reporte de otro usuario del teléfono no cuenta', () async {
      final otro = SyncRig(ownerId: 'otro');
      await otro.store.enqueueAll([
        NewJob(
          id: 'r1',
          type: JobType.report,
          ownerId: 'otro',
          createdAt: DateTime(2026, 12, 22, 10).toUtc(),
          group: 'r1',
          payload: const {'p_piscina_id': 1},
        ),
        NewJob(
          id: 'r1-f1',
          type: JobType.photo,
          ownerId: 'otro',
          createdAt: DateTime(2026, 12, 22, 10).toUtc(),
          group: 'r1',
          dependsOn: const ['r1'],
          payload: const {'bytes': 100},
        ),
      ]);
      await otro.markDone(['r1']);
      await otro.makeInvalid('r1-f1', 'tipo_no_permitido');
      // El controlador es el de la sesión actual ('u1'), sobre el mismo almacén.
      final mio = SyncStatusController(
        store: otro.store,
        progress: otro.progress,
        actions: otro.actions,
        ownerId: 'u1',
      );
      addTearDown(mio.dispose);
      await mio.start();

      expect(poolsNeedingAttentionToday(mio.overview, [1], now), 0);
    });

    test('dos piletas en atención suman dos', () async {
      await enqueue('r1', pool: 1, at: DateTime(2026, 12, 22, 9));
      await failPhoto('r1');
      await enqueue('r2', pool: 2, at: DateTime(2026, 12, 22, 10));
      await failPhoto('r2');
      await controller.start();

      expect(poolsNeedingAttentionToday(controller.overview, [1, 2], now), 2);
    });

    test(
      'al reintentar la foto la pileta sale de «Necesita atención»',
      () async {
        await enqueue('r1', pool: 1, at: DateTime(2026, 12, 22, 9));
        await failPhoto('r1');
        await controller.start();
        expect(poolsNeedingAttentionToday(controller.overview, [1], now), 1);

        await rig.store.requeue('r1-f1');
        await controller.refresh();

        expect(poolsNeedingAttentionToday(controller.overview, [1], now), 0);
      },
    );

    test(
      'al descartar la foto inválida la pileta sale de «Necesita atención»',
      () async {
        await enqueue('r1', pool: 1, at: DateTime(2026, 12, 22, 9));
        await failPhoto('r1');
        await controller.start();
        expect(poolsNeedingAttentionToday(controller.overview, [1], now), 1);

        await rig.store.discard('r1-f1');
        await controller.refresh();

        expect(poolsNeedingAttentionToday(controller.overview, [1], now), 0);
      },
    );
  });
}
