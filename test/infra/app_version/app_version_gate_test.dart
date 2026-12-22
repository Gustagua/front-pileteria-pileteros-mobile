// Versión mínima obligatoria: cuándo se bloquea y cuándo no (SYNC-42).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/app_version/app_version_gate.dart';
import 'package:gpg/infra/app_version/version_requirement.dart';

class _Rig {
  _Rig({this.installed = '2.1.5'});

  String installed;
  Future<VersionRequirement?> Function() read = () async => null;
  int reads = 0;
  DateTime clock = DateTime(2026, 12, 21, 9);
  final ignored = <String>[];

  late final AppVersionGate gate = AppVersionGate(
    installedVersion: () async => installed,
    source: () {
      reads++;
      return read();
    },
    now: () => clock,
    onIgnored: (event, error) => ignored.add(event),
  );
}

VersionRequirement min(String v, {String? url}) => VersionRequirement(
  minVersion: v,
  updateUrl: url == null ? null : Uri.parse(url),
);

void main() {
  test('versión menor a la mínima: pide actualizar', () async {
    final rig = _Rig(installed: '2.1.5')..read = () async => min('2.2.0');
    var notified = 0;
    rig.gate.addListener(() => notified++);

    await rig.gate.check();

    expect(rig.gate.isUpdateRequired, isTrue);
    expect(rig.gate.requirement!.minVersion, '2.2.0');
    expect(rig.gate.installedVersion, '2.1.5');
    expect(notified, 1);
  });

  test('versión igual o mayor a la mínima: no bloquea', () async {
    for (final installed in ['2.2.0', '2.2.1', '3.0.0', '2.2.0+1']) {
      final rig = _Rig(installed: installed)..read = () async => min('2.2.0');
      await rig.gate.check();
      expect(rig.gate.isUpdateRequired, isFalse, reason: installed);
    }
  });

  test('la compilación (+N) de la versión instalada no cuenta', () async {
    final rig = _Rig(installed: '2.1.5+99')..read = () async => min('2.1.5');
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isFalse);
  });

  test('sin red (la lectura falla): no bloquea', () async {
    final rig = _Rig(installed: '1.0.0')
      ..read = () async => throw const SocketException('sin red');
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isFalse);
    expect(rig.ignored, ['app_version_check']);
  });

  test('la lectura que no responde a tiempo no bloquea', () async {
    final rig = _Rig(installed: '1.0.0')
      ..read = () =>
          Future<VersionRequirement?>.error(TimeoutException('lento'));
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isFalse);
  });

  test('sin fila para esta app: no bloquea', () async {
    final rig = _Rig(installed: '1.0.0')..read = () async => null;
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isFalse);
  });

  test('versión instalada ilegible: no bloquea y no consulta', () async {
    final rig = _Rig(installed: '')..read = () async => min('2.2.0');
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isFalse);
    expect(rig.reads, 0);
    expect(rig.ignored, ['app_version_installed_unreadable']);
  });

  test('si el servidor falla estando bloqueado, sigue bloqueado', () async {
    final rig = _Rig(installed: '2.1.5')..read = () async => min('2.2.0');
    await rig.gate.check();
    rig.read = () async => throw const SocketException('sin red');
    await rig.gate.check();
    expect(rig.gate.isUpdateRequired, isTrue);
  });

  test('si el servidor baja la mínima, se desbloquea', () async {
    final rig = _Rig(installed: '2.1.5')..read = () async => min('2.2.0');
    await rig.gate.check();
    var notified = 0;
    rig.gate.addListener(() => notified++);

    rig.read = () async => min('2.1.0');
    await rig.gate.check();

    expect(rig.gate.isUpdateRequired, isFalse);
    expect(notified, 1);
  });

  test('una lectura igual a la anterior no vuelve a avisar', () async {
    final rig = _Rig(installed: '2.1.5')..read = () async => min('2.2.0');
    await rig.gate.check();
    var notified = 0;
    rig.gate.addListener(() => notified++);
    await rig.gate.check();
    expect(notified, 0);
  });

  test('dos pedidos a la vez comparten una sola lectura', () async {
    final rig = _Rig(installed: '2.1.5');
    final reply = Completer<VersionRequirement?>();
    rig.read = () => reply.future;

    final a = rig.gate.check();
    final b = rig.gate.check();
    reply.complete(min('2.2.0'));
    await Future.wait([a, b]);

    expect(rig.reads, 1);
    expect(rig.gate.isUpdateRequired, isTrue);

    // Terminada la primera, una nueva lectura sí se hace.
    rig.read = () async => min('2.2.0');
    await rig.gate.check();
    expect(rig.reads, 2);
  });

  group('checkIfStale (volver de segundo plano)', () {
    test('no vuelve a leer antes de la hora', () async {
      final rig = _Rig()..read = () async => min('2.0.0');
      await rig.gate.check();
      rig.clock = rig.clock.add(const Duration(minutes: 59));
      await rig.gate.checkIfStale();
      expect(rig.reads, 1);
    });

    test('lee de nuevo pasada la hora', () async {
      final rig = _Rig(installed: '2.1.5')..read = () async => min('2.0.0');
      await rig.gate.check();
      rig.clock = rig.clock.add(const Duration(hours: 1, minutes: 1));
      rig.read = () async => min('2.2.0');
      await rig.gate.checkIfStale();
      expect(rig.reads, 2);
      expect(rig.gate.isUpdateRequired, isTrue);
    });

    test('lee si nunca se leyó o si la última lectura falló', () async {
      final rig = _Rig()
        ..read = () async => throw const SocketException('sin red');
      await rig.gate.checkIfStale();
      await rig.gate.checkIfStale();
      expect(rig.reads, 2);
    });
  });
}
