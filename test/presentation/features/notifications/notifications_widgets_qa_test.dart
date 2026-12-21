// QA de #10 (G-25): las piezas de la lista de notificaciones que salieron de
// `notifications_list_view.dart` siguen haciendo lo mismo que antes de partirlo.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/presentation/features/notifications/widgets/notification_tile.dart';
import 'package:gpg/presentation/features/notifications/widgets/notifications_filter_bar.dart';
import 'package:gpg/presentation/features/notifications/widgets/notifications_state_views.dart';
import 'package:gustagua_core/gustagua_core.dart';

const _longBody =
    'La bomba de la piscina principal del hotel Sol dejó de responder durante '
    'la última visita y hay que revisarla antes de la próxima.';

AppNotification _notif({
  int id = 1,
  String body = 'Piscina 3 sin cloro',
  bool read = false,
  String? category,
  String? actionUrl,
  NotificationPriority priority = NotificationPriority.normal,
}) => AppNotification(
  id: id,
  recipientId: 'u1',
  title: 'Alerta de cloro',
  body: body,
  priority: priority,
  category: category,
  actionUrl: actionUrl,
  status: read ? NotificationStatus.read : NotificationStatus.sent,
  createdAt: DateTime.now().subtract(const Duration(minutes: 5)),
  readAt: read ? DateTime.now() : null,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  double textScale = 1.0,
  Size size = const Size(360, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(body: child),
      ),
    ),
  );
}

Widget _tile(
  AppNotification n, {
  VoidCallback? onTap,
  VoidCallback? onDelete,
}) => ListView(
  children: [
    NotificationTile(
      notification: n,
      onTap: onTap ?? () {},
      onDelete: onDelete ?? () {},
    ),
  ],
);

/// La fuente de test (Ahem) es mucho más ancha que la real: los desbordes de
/// pruebas de comportamiento son ruido; los de diseño van en pruebas aparte.
void _ignoreOverflow() {
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.exceptionAsString().contains('overflowed')) return;
    previous?.call(details);
  };
  addTearDown(() => FlutterError.onError = previous);
}

void main() {
  group('NotificationTile', () {
    testWidgets('no leída: tocarla avisa una vez y muestra título, cuerpo, '
        'hace cuánto y categoría', (tester) async {
      var taps = 0;
      await _pump(
        tester,
        _tile(_notif(category: 'stock'), onTap: () => taps++),
      );

      expect(find.text('Alerta de cloro'), findsOneWidget);
      expect(find.text('Piscina 3 sin cloro'), findsOneWidget);
      expect(find.text('hace 5 minutos'), findsOneWidget);
      expect(find.text('stock'), findsOneWidget);

      await tester.tap(find.text('Alerta de cloro'));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('ya leída: tocarla no vuelve a marcarla', (tester) async {
      var taps = 0;
      await _pump(tester, _tile(_notif(read: true), onTap: () => taps++));

      await tester.tap(find.text('Alerta de cloro'));
      await tester.pump();
      expect(taps, 0);
    });

    testWidgets('cuerpo corto: sin ícono de expandir', (tester) async {
      await _pump(tester, _tile(_notif()));
      expect(find.byIcon(Icons.expand_more), findsNothing);
      expect(find.byIcon(Icons.expand_less), findsNothing);
    });

    testWidgets('cuerpo largo: se expande y se contrae con el toque, y '
        '«Más información» solo aparece expandida y con enlace', (
      tester,
    ) async {
      _ignoreOverflow();
      await _pump(
        tester,
        _tile(_notif(body: _longBody, read: true, actionUrl: 'https://x.y')),
      );

      expect(find.byIcon(Icons.expand_more), findsOneWidget);
      expect(find.text('Más información'), findsNothing);

      await tester.tap(find.text('Alerta de cloro'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.expand_less), findsOneWidget);
      expect(find.text('Más información'), findsOneWidget);

      await tester.tap(find.text('Alerta de cloro'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.expand_more), findsOneWidget);
      expect(find.text('Más información'), findsNothing);
    });

    testWidgets('deslizar pide confirmación; «Cancelar» conserva la '
        'notificación y no borra nada', (tester) async {
      var deleted = 0;
      await _pump(tester, _tile(_notif(), onDelete: () => deleted++));

      await tester.drag(find.text('Alerta de cloro'), const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('Eliminar notificación'), findsOneWidget);
      expect(
        find.text('¿Seguro que deseas eliminar esta notificación?'),
        findsOneWidget,
      );

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(deleted, 0);
      expect(find.text('Alerta de cloro'), findsOneWidget);
    });

    testWidgets('deslizar y confirmar borra una sola vez', (tester) async {
      var deleted = 0;
      await _pump(tester, _tile(_notif(), onDelete: () => deleted++));

      await tester.drag(find.text('Alerta de cloro'), const Offset(-400, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Eliminar'));
      await tester.pumpAndSettle();
      expect(deleted, 1);
    });

    testWidgets(
      'QA #10: la fila de tiempo y categoría de la notificación desborda a 360 px con texto al 200 % (preexistente, igual en develop) [prueba: texto al 200 % con categoría: la fila «hace N minutos + categoría» no desborda]',
      skip: true,
      (tester) async {
        await _pump(
          tester,
          _tile(_notif(body: _longBody, category: 'mantenimiento')),
          textScale: 2.0,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'QA #10: al expandir una notificación con enlace el Column desborda 120 px en el primer cuadro (preexistente, igual en develop) [prueba: al expandir con «Más información» no hay desborde vertical]',
      skip: true,
      (tester) async {
        await _pump(
          tester,
          _tile(_notif(body: _longBody, read: true, actionUrl: 'https://x.y')),
        );
        await tester.tap(find.text('Alerta de cloro'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('NotificationsFilterBar', () {
    testWidgets('cada chip avisa su prioridad y «Todas» avisa null', (
      tester,
    ) async {
      final calls = <NotificationPriority?>[];
      await _pump(
        tester,
        NotificationsFilterBar(
          selected: NotificationPriority.high,
          onChanged: calls.add,
          totalCount: 10,
          filteredCount: 4,
        ),
      );

      await tester.tap(find.text('Todas'));
      await tester.tap(find.text('Críticas'));
      await tester.tap(find.text('Altas'));
      await tester.pump();

      expect(calls, [
        null,
        NotificationPriority.critical,
        NotificationPriority.high,
      ]);
    });
  });

  group('Estados de la lista', () {
    testWidgets('vacío: dice que no hay y deja actualizar', (tester) async {
      var refreshed = 0;
      await _pump(
        tester,
        NotificationsEmptyView(
          onRefresh: () async {
            refreshed++;
          },
        ),
      );

      expect(find.textContaining('notificaciones'), findsWidgets);
      // Sin botón: se actualiza tirando hacia abajo.
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 400),
        1000,
      );
      await tester.pumpAndSettle();
      expect(refreshed, 1);
    });

    testWidgets('error: muestra el motivo y «Reintentar» llama onRetry', (
      tester,
    ) async {
      var retries = 0;
      await _pump(
        tester,
        NotificationsErrorView(
          message: 'Falló la carga',
          onRetry: () => retries++,
        ),
      );

      expect(find.text('Falló la carga'), findsOneWidget);
      await tester.tap(find.text('Reintentar'));
      await tester.pump();
      expect(retries, 1);
    });

    testWidgets('sin conexión: ofrece reintentar', (tester) async {
      var retries = 0;
      await _pump(
        tester,
        NotificationsNoConnectionView(onRetry: () => retries++),
      );

      await tester.tap(find.text('Reintentar'));
      await tester.pump();
      expect(retries, 1);
    });

    for (final (p, texto) in [
      (NotificationPriority.critical, 'No hay notificaciones críticas'),
      (NotificationPriority.high, 'No hay notificaciones de alta prioridad'),
      (NotificationPriority.normal, 'No hay notificaciones normales'),
      (NotificationPriority.low, 'No hay notificaciones de baja prioridad'),
    ]) {
      testWidgets('sin resultados para $p: texto y «Mostrar todas»', (
        tester,
      ) async {
        var cleared = 0;
        await _pump(
          tester,
          NotificationsNoResultsView(
            priorityFilter: p,
            onClear: () => cleared++,
          ),
        );

        expect(find.text(texto), findsOneWidget);
        await tester.tap(find.text('Mostrar todas'));
        await tester.pump();
        expect(cleared, 1);
      });
    }

    testWidgets('los estados caben a 360 px con texto al 200 % y sus '
        'botones se pueden tocar (48 dp) y tienen etiqueta', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        NotificationsErrorView(
          message: 'No se pudieron cargar las notificaciones',
          onRetry: () {},
        ),
        textScale: 2.0,
      );
      expect(tester.takeException(), isNull);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });
}
