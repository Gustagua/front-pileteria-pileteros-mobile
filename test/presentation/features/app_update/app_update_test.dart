// Pantalla «Actualizá la app» y su guarda (SYNC-42): estados, casos límite y
// que lo de abajo no se pierda ni reciba toques mientras está bloqueado.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/app_version/app_version_gate.dart';
import 'package:gpg/infra/app_version/version_requirement.dart';
import 'package:gpg/presentation/features/app_update/app_update.dart';

final _store = Uri.parse('https://play.google.com/store/apps/details?id=x');

class _Rig {
  _Rig({String installed = '2.1.5'}) : _installed = installed;

  final String _installed;
  VersionRequirement? serverRow;
  late final AppVersionGate gate = AppVersionGate(
    installedVersion: () async => _installed,
    source: () async => serverRow,
  );
  final opened = <Uri>[];
  Future<bool> Function(Uri) openStore = (_) async => true;
}

/// Una app mínima con la guarda en el `builder`, como en `GpgApp`.
class _Counter extends StatefulWidget {
  const _Counter();
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Toques: $taps'),
          TextButton(
            onPressed: () => setState(() => taps++),
            child: const Text('Tocar'),
          ),
          const TextField(key: Key('campo')),
        ],
      ),
    ),
  );
}

Future<void> _pump(WidgetTester tester, _Rig rig, {double? textScale}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) {
        final guard = AppUpdateGuard(
          gate: rig.gate,
          openStore: (url) {
            rig.opened.add(url);
            return rig.openStore(url);
          },
          child: child!,
        );
        if (textScale == null) return guard;
        return MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: guard,
        );
      },
      home: const _Counter(),
    ),
  );
}

Future<void> _block(WidgetTester tester, _Rig rig) async {
  rig.serverRow = VersionRequirement(minVersion: '2.2.0', updateUrl: _store);
  await tester.runAsync(rig.gate.check);
  await tester.pump();
}

void main() {
  testWidgets('sin bloqueo se ve la app y no la pantalla de actualizar', (
    tester,
  ) async {
    final rig = _Rig();
    await _pump(tester, rig);
    expect(find.text('Toques: 0'), findsOneWidget);
    expect(find.text(kUpdateRequiredTitle), findsNothing);
  });

  testWidgets('versión menor: muestra «Actualizá la app» y oculta la app', (
    tester,
  ) async {
    final rig = _Rig();
    await _pump(tester, rig);
    await _block(tester, rig);

    expect(find.text(kUpdateRequiredTitle), findsOneWidget);
    expect(find.text(kUpdateRequiredMessage), findsOneWidget);
    expect(find.text('Tu versión: 2.1.5 · Mínima: 2.2.0'), findsOneWidget);
    expect(find.text(kUpdateRequiredButton), findsOneWidget);
    // Lo de abajo no se ve ni se puede tocar.
    expect(find.text('Tocar'), findsNothing);
    expect(find.byKey(const Key('campo')), findsNothing);
  });

  testWidgets('lo de abajo conserva su estado mientras está bloqueado', (
    tester,
  ) async {
    final rig = _Rig();
    await _pump(tester, rig);
    await tester.tap(find.text('Tocar'));
    await tester.tap(find.text('Tocar'));
    await tester.enterText(find.byKey(const Key('campo')), 'a medio escribir');
    await tester.pump();

    await _block(tester, rig);
    expect(find.text('Toques: 2', skipOffstage: false), findsOneWidget);

    // La mínima se baja: vuelve la app tal como estaba.
    rig.serverRow = const VersionRequirement(minVersion: '2.0.0');
    await tester.runAsync(rig.gate.check);
    await tester.pump();

    expect(find.text(kUpdateRequiredTitle), findsNothing);
    expect(find.text('Toques: 2'), findsOneWidget);
    expect(find.text('a medio escribir'), findsOneWidget);
  });

  testWidgets('«Actualizar» abre el enlace de la tienda', (tester) async {
    final rig = _Rig();
    await _pump(tester, rig);
    await _block(tester, rig);

    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();

    expect(rig.opened, [_store]);
    expect(find.byKey(const Key('update_required_open_failed')), findsNothing);
  });

  testWidgets('doble toque en «Actualizar»: una sola apertura', (tester) async {
    final rig = _Rig();
    final pending = Completer<bool>();
    rig.openStore = (_) => pending.future;
    await _pump(tester, rig);
    await _block(tester, rig);

    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();
    await tester.tap(find.text(kUpdateRequiredButton), warnIfMissed: false);
    await tester.pump();
    expect(rig.opened, hasLength(1));

    pending.complete(true);
    await tester.pump();
    // Terminó: el botón vuelve a estar disponible.
    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();
    expect(rig.opened, hasLength(2));
  });

  testWidgets('si no se puede abrir la tienda: avisa y el botón sigue', (
    tester,
  ) async {
    final rig = _Rig();
    rig.openStore = (_) async => false;
    await _pump(tester, rig);
    await _block(tester, rig);

    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();

    expect(find.text(kUpdateRequiredOpenFailed), findsOneWidget);
    // Reintentar es posible y limpia el aviso mientras abre.
    rig.openStore = (_) async => true;
    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();
    expect(rig.opened, hasLength(2));
    expect(find.text(kUpdateRequiredOpenFailed), findsNothing);
  });

  testWidgets('si abrir la tienda lanza una excepción: no queda trabado', (
    tester,
  ) async {
    final rig = _Rig();
    rig.openStore = (_) async => throw StateError('sin navegador');
    await _pump(tester, rig);
    await _block(tester, rig);

    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();

    expect(find.text(kUpdateRequiredOpenFailed), findsOneWidget);
    await tester.tap(find.text(kUpdateRequiredButton));
    await tester.pump();
    expect(rig.opened, hasLength(2));
  });

  testWidgets('sin enlace de tienda: dice dónde buscar y no hay botón', (
    tester,
  ) async {
    final rig = _Rig();
    await _pump(tester, rig);
    rig.serverRow = const VersionRequirement(minVersion: '2.2.0');
    await tester.runAsync(rig.gate.check);
    await tester.pump();

    expect(find.text(kUpdateRequiredTitle), findsOneWidget);
    expect(find.text(kUpdateRequiredButton), findsNothing);
    expect(find.text(kUpdateRequiredNoLink), findsOneWidget);
  });

  testWidgets('texto al 200 % en un teléfono chico: se puede desplazar', (
    tester,
  ) async {
    final rig = _Rig();
    await _pump(tester, rig, textScale: 2.0);
    await _block(tester, rig);

    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text(kUpdateRequiredButton));
    await tester.pump();
    expect(find.text(kUpdateRequiredButton), findsOneWidget);
  });

  testWidgets('versión mínima muy larga no desborda', (tester) async {
    final rig = _Rig();
    await _pump(tester, rig, textScale: 2.0);
    rig.serverRow = VersionRequirement(
      minVersion: '2.2.0-${'beta.' * 20}1',
      updateUrl: _store,
    );
    await tester.runAsync(rig.gate.check);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text(kUpdateRequiredTitle), findsOneWidget);
  });
}
