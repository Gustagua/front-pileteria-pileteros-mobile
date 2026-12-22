// test/infra/sync/foreground/upload_foreground_service_test.dart
//
// M-37a: API Dart del servicio en primer plano (iniciar, actualizar, detener),
// probada con un emisor de avance falso y un gateway de mentira.
//  - si el sistema no deja iniciar el servicio, la app sigue sin él y no falla;
//  - sin avance durante unos minutos, el servicio se detiene solo;
//  - al arrancar se limpia cualquier servicio de una corrida anterior;
//  - casos límite: doble inicio, falla a mitad, acciones seguidas, reentrada.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/upload_foreground_service.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';
import 'package:gpg/infra/sync/foreground/upload_service_gateway.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;

class _FakeGateway implements UploadServiceGateway {
  final List<String> calls = [];
  final List<UploadNotificationContent> shown = [];
  Object? startError;
  Object? updateError;
  Object? stopError;
  Completer<void>? startGate;

  @override
  Future<void> start(UploadNotificationContent content) async {
    calls.add('start');
    if (startGate != null) await startGate!.future;
    if (startError != null) throw startError!;
    shown.add(content);
  }

  @override
  Future<void> update(UploadNotificationContent content) async {
    calls.add('update');
    if (updateError != null) throw updateError!;
    shown.add(content);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    if (stopError != null) throw stopError!;
  }
}

/// Timer que no corre solo: el test lo dispara a mano.
class _ManualTimer implements Timer {
  _ManualTimer(this.duration, this.callback);
  final Duration duration;
  final void Function() callback;
  bool cancelled = false;
  bool fired = false;

  void fire() {
    if (cancelled || fired) return;
    fired = true;
    callback();
  }

  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled && !fired;
  @override
  int get tick => fired ? 1 : 0;
}

class _RecordingLogger extends NullLogger {
  _RecordingLogger();
  final List<String> warnings = [];
  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      warnings.add(message);
}

/// Emisor de avance falso: hace de motor de subida (que es otro issue).
class _FakeProgressEmitter {
  _FakeProgressEmitter(this.service);
  final UploadForegroundService service;

  Future<void> upload({required String label, required int photos}) async {
    await service.start(
      UploadProgress(reportLabel: label, photoNumber: 1, photoTotal: photos),
    );
    for (var n = 1; n <= photos; n++) {
      await service.update(
        UploadProgress(
          reportLabel: label,
          photoNumber: n,
          photoTotal: photos,
          photoFraction: 0.5,
        ),
      );
    }
    await service.stop();
  }
}

void main() {
  late _FakeGateway gateway;
  late _RecordingLogger logger;
  late List<_ManualTimer> timers;
  late UploadForegroundService service;

  const p1 = UploadProgress(
    reportLabel: 'Norte',
    photoNumber: 1,
    photoTotal: 3,
  );
  const p2 = UploadProgress(
    reportLabel: 'Norte',
    photoNumber: 2,
    photoTotal: 3,
  );

  setUp(() {
    gateway = _FakeGateway();
    logger = _RecordingLogger();
    timers = [];
    service = UploadForegroundService(
      gateway: gateway,
      logger: logger,
      timerFactory: (d, cb) {
        final t = _ManualTimer(d, cb);
        timers.add(t);
        return t;
      },
    );
  });

  _ManualTimer activeTimer() => timers.lastWhere((t) => t.isActive);

  group('iniciar, actualizar y detener', () {
    test('el ciclo completo con un emisor falso', () async {
      await _FakeProgressEmitter(service).upload(label: 'Norte', photos: 3);

      expect(gateway.calls.first, 'start');
      expect(gateway.calls.last, 'stop');
      expect(gateway.shown.first.body, 'Foto 1 de 3');
      expect(gateway.shown.last.body, 'Foto 3 de 3');
      expect(service.isRunning, isFalse);
      expect(timers.where((t) => t.isActive), isEmpty);
    });

    test('start devuelve true y deja el servicio vivo', () async {
      expect(await service.start(p1), isTrue);
      expect(service.isRunning, isTrue);
      expect(gateway.shown.single.title, 'Enviando reporte de Norte');
    });

    test('update cambia la notificación', () async {
      await service.start(p1);
      await service.update(p2);
      expect(gateway.calls, ['start', 'update']);
      expect(gateway.shown.last.body, 'Foto 2 de 3');
    });

    test('update sin servicio vivo no hace nada', () async {
      await service.update(p2);
      expect(gateway.calls, isEmpty);
    });

    test('stop sin servicio vivo no hace nada (idempotente)', () async {
      await service.stop();
      await service.stop();
      expect(gateway.calls, isEmpty);
    });

    test(
      'stop detiene, quita el corte por inactividad y avisa por qué',
      () async {
        final reasons = <UploadServiceStopReason>[];
        service.stops.listen(reasons.add);
        await service.start(p1);
        await service.stop();
        await Future<void>.delayed(Duration.zero);
        expect(gateway.calls, ['start', 'stop']);
        expect(service.isRunning, isFalse);
        expect(timers.where((t) => t.isActive), isEmpty);
        expect(reasons, [UploadServiceStopReason.requested]);
      },
    );

    test('reentrar: iniciar de nuevo después de detener funciona', () async {
      await service.start(p1);
      await service.stop();
      expect(await service.start(p2), isTrue);
      expect(gateway.calls, ['start', 'stop', 'start']);
      expect(service.isRunning, isTrue);
    });
  });

  group('si el sistema no deja iniciar el servicio', () {
    test(
      'start devuelve false, no lanza y la app sigue sin servicio',
      () async {
        gateway.startError = StateError('ForegroundServiceStartNotAllowed');
        expect(await service.start(p1), isFalse);
        expect(service.isRunning, isFalse);
        expect(logger.warnings, isNotEmpty);

        // Los avisos siguientes no fallan ni intentan nada.
        await service.update(p2);
        await service.stop();
        expect(gateway.calls, ['start']);
        expect(timers, isEmpty);
      },
    );

    test(
      'un intento fallido no impide el siguiente (volvió a primer plano)',
      () async {
        gateway.startError = StateError('no permitido');
        await service.start(p1);
        gateway.startError = null;
        expect(await service.start(p1), isTrue);
        expect(service.isRunning, isTrue);
      },
    );

    test('el emisor sigue entero aunque el servicio no arranque', () async {
      gateway.startError = StateError('no permitido');
      await expectLater(
        _FakeProgressEmitter(service).upload(label: 'Norte', photos: 4),
        completes,
      );
    });
  });

  group('fallas a mitad de la acción', () {
    test('falla al actualizar: no lanza y el servicio sigue vivo', () async {
      await service.start(p1);
      gateway.updateError = StateError('notificación rota');
      await expectLater(service.update(p2), completes);
      expect(service.isRunning, isTrue);
      // La siguiente actualización, ya sana, llega.
      gateway.updateError = null;
      await service.update(
        const UploadProgress(
          reportLabel: 'Norte',
          photoNumber: 3,
          photoTotal: 3,
        ),
      );
      expect(gateway.shown.last.body, 'Foto 3 de 3');
    });

    test('falla al detener: no lanza y queda detenido para la app', () async {
      await service.start(p1);
      gateway.stopError = StateError('ya estaba detenido');
      await expectLater(service.stop(), completes);
      expect(service.isRunning, isFalse);
      expect(timers.where((t) => t.isActive), isEmpty);
    });
  });

  group('doble acción y acciones seguidas', () {
    test('doble inicio (doble toque): un solo servicio', () async {
      final a = service.start(p1);
      final b = service.start(p1);
      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(gateway.calls.where((c) => c == 'start'), hasLength(1));
    });

    test(
      'inicio, aviso y fin sin esperar: se ejecutan en orden y sin pisarse',
      () async {
        gateway.startGate = Completer<void>();
        final start = service.start(p1);
        final update = service.update(p2);
        final stop = service.stop();
        await Future<void>.delayed(Duration.zero);
        // El aviso y la parada esperan a que termine el inicio.
        expect(gateway.calls, ['start']);
        gateway.startGate!.complete();
        await Future.wait([start, update, stop]);
        expect(gateway.calls, ['start', 'update', 'stop']);
        expect(service.isRunning, isFalse);
      },
    );

    test(
      'parada mientras el inicio sigue en vuelo: no queda servicio colgado',
      () async {
        gateway.startGate = Completer<void>();
        final start = service.start(p1);
        final stop = service.stop();
        gateway.startGate!.complete();
        await Future.wait([start, stop]);
        expect(gateway.calls.last, 'stop');
        expect(service.isRunning, isFalse);
      },
    );

    test('muchos avisos seguidos: llegan todos y en orden', () async {
      await service.start(
        const UploadProgress(
          reportLabel: 'Norte',
          photoNumber: 1,
          photoTotal: 6,
        ),
      );
      final futures = [
        for (var n = 2; n <= 6; n++)
          service.update(
            UploadProgress(reportLabel: 'Norte', photoNumber: n, photoTotal: 6),
          ),
      ];
      await Future.wait(futures);
      expect(gateway.shown.map((c) => c.body), [
        for (var n = 1; n <= 6; n++) 'Foto $n de 6',
      ]);
    });
  });

  group('sin avance, el servicio se detiene solo', () {
    test('el corte por inactividad es de unos minutos', () {
      expect(
        UploadForegroundService.defaultIdleTimeout,
        const Duration(minutes: 5),
      );
    });

    test('al vencer el plazo sin avance se detiene y avisa', () async {
      final reasons = <UploadServiceStopReason>[];
      service.stops.listen(reasons.add);
      await service.start(p1);
      expect(activeTimer().duration, service.idleTimeout);

      activeTimer().fire();
      await Future<void>.delayed(Duration.zero);

      expect(gateway.calls, ['start', 'stop']);
      expect(service.isRunning, isFalse);
      expect(reasons, [UploadServiceStopReason.idle]);
    });

    test('un aviso con avance reinicia el plazo', () async {
      await service.start(p1);
      final first = activeTimer();
      await service.update(p2);
      expect(first.cancelled, isTrue);
      expect(activeTimer(), isNot(same(first)));
    });

    test('un aviso idéntico no cuenta como avance', () async {
      await service.start(p1);
      final first = activeTimer();
      await service.update(p1);
      await service.update(p1);
      expect(activeTimer(), same(first));
      expect(gateway.calls, ['start']);
    });

    test(
      'después del corte, los avisos viejos no reviven el servicio',
      () async {
        await service.start(p1);
        activeTimer().fire();
        await Future<void>.delayed(Duration.zero);
        await service.update(p2);
        expect(gateway.calls, ['start', 'stop']);
      },
    );

    test(
      'se puede iniciar otra vez después de un corte por inactividad',
      () async {
        await service.start(p1);
        activeTimer().fire();
        await Future<void>.delayed(Duration.zero);
        expect(await service.start(p2), isTrue);
        expect(service.isRunning, isTrue);
      },
    );
  });

  group('al arrancar no queda ningún servicio de una corrida anterior', () {
    test(
      'stopLeftover detiene aunque esta instancia no lo haya iniciado',
      () async {
        await service.stopLeftover();
        expect(gateway.calls, ['stop']);
        expect(service.isRunning, isFalse);
      },
    );

    test('si la limpieza falla, no lanza', () async {
      gateway.stopError = StateError('nada que detener');
      await expectLater(service.stopLeftover(), completes);
      expect(logger.warnings, isNotEmpty);
    });
  });

  test('dispose detiene el servicio y cierra los avisos de parada', () async {
    await service.start(p1);
    await service.dispose();
    expect(gateway.calls, ['start', 'stop']);
  });
}
