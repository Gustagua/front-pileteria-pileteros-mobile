// La tarjeta del hotel y el estado real de los envíos (mobile#125, seguimiento
// del QA de #118): con todas las piletas cargadas pero un envío en «Necesita
// atención», el hotel no muestra el tilde verde de «todo completado»; dice el
// mismo estado que la pileta. Lo demás de la tarjeta no cambia.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/hotels/widgets/hotel_card.dart';
import 'package:gpg/presentation/features/sync/sync.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:sync_engine/sync_engine.dart';

import '../sync/fake_sync_engine.dart';

final _ts = DateTime(2026, 12, 22);

Cuenta _cuenta({String nombre = 'Hotel Sol'}) => Cuenta(
  id: 'c1',
  tipo: TipoCuenta.empresa,
  nombre: nombre,
  activo: true,
  createdAt: _ts,
  updatedAt: _ts,
);

Future<void> _pump(
  WidgetTester tester,
  Widget card, {
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: SingleChildScrollView(child: card)),
      ),
    ),
  );
}

HotelCard _card({
  int piscinas = 3,
  int completed = 3,
  int inProgress = 0,
  int attention = 0,
  bool active = false,
  String nombre = 'Hotel Sol',
  VoidCallback? onTap,
}) => HotelCard(
  cuenta: _cuenta(nombre: nombre),
  piscinasCount: piscinas,
  completedCount: completed,
  inProgressCount: inProgress,
  needsAttentionCount: attention,
  hasActiveSession: active,
  onTap: onTap ?? () {},
);

void main() {
  group('la tarjeta del hotel', () {
    testWidgets('todo cargado y sin atención muestra el tilde verde', (
      tester,
    ) async {
      await _pump(tester, _card());

      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text(kSyncStatusNeedsAttention), findsNothing);
    });

    testWidgets(
      'todo cargado con una pileta en «Necesita atención»: sin tilde, con el estado',
      (tester) async {
        await _pump(tester, _card(attention: 1));

        expect(find.byIcon(Icons.check), findsNothing);
        expect(find.text('Necesita atención'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline), findsOneWidget);
      },
    );

    testWidgets('el estado va en el mismo color y con el mismo ícono que en la pileta', (
      tester,
    ) async {
      await _pump(tester, _card(attention: 2));

      final scheme = Theme.of(tester.element(find.byType(HotelCard))).colorScheme;
      final text = tester.widget<Text>(find.text('Necesita atención'));
      expect(text.style?.color, scheme.error);
      expect(text.style?.fontWeight, FontWeight.bold);
      expect(tester.widget<Icon>(find.byIcon(Icons.error_outline)).color, scheme.error);
      // El mismo texto que usa la fila de envío de la pileta.
      expect(kSyncStatusNeedsAttention, 'Necesita atención');
    });

    testWidgets('el nombre accesible dice el estado del envío', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, _card(attention: 1));

      expect(
        find.bySemanticsLabel('Estado del envío: Necesita atención'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('el contador de piscinas y «Ver piscinas» no cambian', (
      tester,
    ) async {
      await _pump(tester, _card(attention: 1));

      expect(find.text('3 piscinas'), findsOneWidget);
      expect(find.text('Ver piscinas'), findsOneWidget);
    });

    testWidgets('con piletas todavía sin cargar sigue el contador N/M', (
      tester,
    ) async {
      await _pump(tester, _card(piscinas: 4, completed: 2, attention: 1));

      expect(find.text('2/4'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.text('Necesita atención'), findsNothing);
    });

    testWidgets('un borrador en curso o la visita activa siguen mandando', (
      tester,
    ) async {
      await _pump(tester, _card(inProgress: 1, attention: 1));
      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.text('Necesita atención'), findsNothing);

      await _pump(tester, _card(active: true, attention: 1));
      expect(find.byIcon(Icons.edit), findsOneWidget);
      expect(find.text('Necesita atención'), findsNothing);
    });

    testWidgets('sin piscinas no hay insignia aunque llegue un conteo', (
      tester,
    ) async {
      await _pump(tester, _card(piscinas: 0, completed: 0, attention: 1));

      expect(find.byIcon(Icons.check), findsNothing);
      expect(find.text('Necesita atención'), findsNothing);
    });

    testWidgets('al pasar de «Necesita atención» a resuelto vuelve el tilde', (
      tester,
    ) async {
      await _pump(tester, _card(attention: 1));
      expect(find.byIcon(Icons.check), findsNothing);

      await _pump(tester, _card());
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text('Necesita atención'), findsNothing);
    });

    testWidgets('tocar la tarjeta dos veces seguidas avisa dos veces', (
      tester,
    ) async {
      var toques = 0;
      await _pump(tester, _card(attention: 1, onTap: () => toques++));

      await tester.tap(find.text('Hotel Sol'));
      await tester.tap(find.text('Hotel Sol'));
      expect(toques, 2);
    });

    testWidgets('texto al 200 % y nombre largo: el estado cabe en la tarjeta', (
      tester,
    ) async {
      await _pump(
        tester,
        _card(
          attention: 1,
          nombre: 'Gran Hotel Costanera del Sol y de las Playas del Sur',
        ),
        textScale: 2,
      );
      // La fuente de prueba es mucho más ancha que la real: la fila «Ver
      // piscinas» (previa a esto) puede desbordar acá. Lo que se mira es que el
      // estado no se salga de la tarjeta.
      tester.takeException();

      final card = tester.getRect(find.byType(HotelCard));
      final text = tester.getRect(find.text('Necesita atención'));
      expect(text.left, greaterThanOrEqualTo(card.left));
      expect(text.right, lessThanOrEqualTo(card.right));
      expect(find.text('Necesita atención'), findsOneWidget);
    });

    testWidgets('texto al 200 % con el tilde: el tilde se ve', (tester) async {
      await _pump(tester, _card(), textScale: 2);
      tester.takeException(); // ver arriba: fuente de prueba ancha

      final card = tester.getRect(find.byType(HotelCard));
      final check = tester.getRect(find.byIcon(Icons.check));
      expect(check.right, lessThanOrEqualTo(card.right));
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  });

  group('cuántas piletas del hotel necesitan atención', () {
    late SyncRig rig;
    late SyncStatusController controller;
    final today = DateTime(2026, 12, 22, 12);

    setUp(() {
      rig = SyncRig();
      controller = rig.controller();
    });
    tearDown(() => controller.dispose());

    // Un reporte `<id>` de la pileta [pool] con una foto.
    Future<void> enqueue(String id, {required int pool, DateTime? at}) =>
        rig.store.enqueueAll([
          NewJob(
            id: id,
            type: JobType.report,
            ownerId: 'u1',
            // La hora en UTC: «hoy» se mide en hora local.
            createdAt: (at ?? today).toUtc(),
            group: id,
            payload: {'p_piscina_id': pool},
          ),
          NewJob(
            id: '$id-f1',
            type: JobType.photo,
            ownerId: 'u1',
            createdAt: (at ?? today).toUtc(),
            group: id,
            dependsOn: [id],
            payload: const {'bytes': 100},
          ),
        ]);

    test('sin cola no hay ninguna', () {
      expect(poolsNeedingAttentionToday(null, [1, 2], today), 0);
    });

    test('cuenta solo las piletas pedidas con un envío en «Necesita atención»', () async {
      await enqueue('r1', pool: 1);
      await enqueue('r2', pool: 2);
      await enqueue('r3', pool: 3);
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await rig.markDone(['r2']);
      await rig.makeInvalid('r2-f1', 'tipo_no_permitido');
      await controller.start();

      final overview = controller.overview;
      expect(poolsNeedingAttentionToday(overview, [1, 2, 3], today), 2);
      // Un hotel que no tiene esas piletas no se entera.
      expect(poolsNeedingAttentionToday(overview, [3, 4], today), 0);
      expect(poolsNeedingAttentionToday(overview, const [], today), 0);
    });

    test('un reporte que solo está en el teléfono o enviándose no cuenta', () async {
      await enqueue('r1', pool: 1);
      await controller.start();

      expect(poolsNeedingAttentionToday(controller.overview, [1], today), 0);
    });

    test('un reporte de otro día no cuenta', () async {
      await enqueue(
        'r1',
        pool: 1,
        at: today.subtract(const Duration(days: 1)),
      );
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await controller.start();

      expect(poolsNeedingAttentionToday(controller.overview, [1], today), 0);
    });

    test('dos reportes de hoy de la misma pileta: manda el más nuevo', () async {
      await enqueue('r1', pool: 1);
      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await enqueue('r2', pool: 1);
      await controller.start();

      // El más nuevo (r2) sigue en el teléfono: la pileta no necesita atención.
      expect(poolsNeedingAttentionToday(controller.overview, [1], today), 0);
    });

    test('cuando un envío falla con la lista abierta, el conteo sube', () async {
      await enqueue('r1', pool: 1);
      await controller.start();
      expect(poolsNeedingAttentionToday(controller.overview, [1], today), 0);

      await rig.markDone(['r1']);
      await rig.makeInvalid('r1-f1', 'tipo_no_permitido');
      await Future<void>.delayed(Duration.zero);
      await controller.start();

      expect(poolsNeedingAttentionToday(controller.overview, [1], today), 1);
    });
  });

  group('el cableado de la lista de hoteles', () {
    // `HotelsListViewModel` arma el catálogo de la app al crearse y no se puede
    // construir en un test: se guarda por el texto de la fuente.
    final root = Directory.current.path;
    String read(String path) => File('$root/$path').readAsStringSync();

    test('la vista le da la cola al modelo y el conteo a la tarjeta', () {
      final view = read('lib/presentation/features/hotels/views/hotels_list_view.dart');
      expect(view, contains('syncStatus: safeSyncStatus()'));
      final screen = read('lib/presentation/features/hotels/views/hotels_list_screen.dart');
      expect(screen, contains('needsAttentionCount: viewModel.needsAttentionCountByCuenta('));
    });

    test('el modelo se repinta con la cola y la suelta al cerrarse', () {
      final vm = read('lib/presentation/features/hotels/viewmodels/hotels_list_viewmodel.dart');
      expect(vm, contains('_syncStatus?.addListener(_onQueueChanged)'));
      expect(vm, contains('_syncStatus?.removeListener(_onQueueChanged)'));
      expect(vm, contains('poolsNeedingAttentionToday('));
    });

    test('el cierre de la visita no cambia: la tarjeta no toca allCompleted', () {
      final pools = read('lib/presentation/features/pools/views/pools_list_view.dart');
      expect(pools, isNot(contains('needsAttention')));
    });
  });
}
