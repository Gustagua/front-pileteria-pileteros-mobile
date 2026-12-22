// test/infra/sync/foreground/sync_foreground_bridge_test.dart
//
// M-37b (mobile#70): el motor enciende, actualiza y apaga el servicio en primer
// plano según sus avisos de avance, con la preferencia «segundo plano / sin
// segundo plano» y la vuelta automática a lo seguro si el servicio falla.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/foreground/background_upload_preference.dart';
import 'package:gpg/infra/sync/foreground/sync_foreground_bridge.dart';
import 'package:gpg/infra/sync/foreground/upload_foreground_service.dart';
import 'package:gpg/infra/sync/foreground/upload_progress.dart';
import 'package:gpg/infra/sync/foreground/upload_service_gateway.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_progress.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:sync_engine/sync_engine.dart';

class _FakeGateway implements UploadServiceGateway {
  final List<String> calls = [];
  final List<UploadNotificationContent> shown = [];
  Object? startError;
  Object? updateError;

  int count(String call) => calls.where((c) => c == call).length;

  @override
  Future<void> start(UploadNotificationContent content) async {
    calls.add('start');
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
  Future<void> stop() async => calls.add('stop');
}

class _FakePreference implements BackgroundUploadPreference {
  bool enabled = true;
  BackgroundUploadFailure? notice;
  Object? saveError;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<void> setEnabled(bool value) async {
    enabled = value;
    if (value) notice = null;
  }

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async {
    if (saveError != null) throw saveError!;
    enabled = false;
    notice = reason;
  }

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async {
    final n = notice;
    notice = null;
    return n;
  }
}

class _ManualTimer implements Timer {
  _ManualTimer(this.callback);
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

class _Recording extends NullLogger {
  final List<String> events = [];

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      events.add('${ctx?['event']}');

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => events.add('${ctx?['event']}');
}

SyncProgress _syncing({
  int pending = 1,
  JobType? type = JobType.photo,
  int sent = 0,
  int total = 0,
  int? photos,
}) => SyncProgress(
  phase: SyncPhase.syncing,
  pendingJobs: pending,
  // Por defecto, todo lo pendiente son fotos.
  pendingPhotos: photos ?? pending,
  active: type == null
      ? null
      : ActiveTransfer(
          jobId: 'j$pending',
          type: type,
          sentBytes: sent,
          totalBytes: total,
        ),
);

const _idle = SyncProgress();

void main() {
  late BroadcastSyncProgress progress;
  late _FakeGateway gateway;
  late _FakePreference preference;
  late _Recording logger;
  late List<_ManualTimer> timers;
  late UploadForegroundService service;
  late SyncForegroundBridge bridge;
  late bool inForeground;
  late List<BackgroundUploadFailure> fallbacks;

  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> publish(SyncProgress p) async {
    progress.publish(p);
    await settle();
  }

  /// Un ciclo completo: arranca una transferencia y termina.
  Future<void> cycle() async {
    await publish(_syncing(pending: 1, sent: 1, total: 10));
    await publish(_idle);
  }

  setUp(() {
    progress = BroadcastSyncProgress();
    gateway = _FakeGateway();
    preference = _FakePreference();
    logger = _Recording();
    timers = [];
    inForeground = true;
    fallbacks = [];
    service = UploadForegroundService(
      gateway: gateway,
      logger: logger,
      timerFactory: (d, cb) {
        final t = _ManualTimer(cb);
        timers.add(t);
        return t;
      },
    );
    bridge = SyncForegroundBridge(
      progress: progress,
      service: service,
      preference: preference,
      isAppInForeground: () => inForeground,
      logger: logger,
    );
    bridge.fallbacks.listen(fallbacks.add);
    bridge.start();
  });

  tearDown(() async {
    await bridge.dispose();
    progress.dispose();
  });

  group('encender, actualizar y apagar', () {
    test('sin subidas no se enciende nada', () async {
      await publish(_idle);
      await publish(
        const SyncProgress(phase: SyncPhase.offline, pendingJobs: 2),
      );

      expect(gateway.calls, isEmpty);
      expect(bridge.isServiceRunning.value, isFalse);
    });

    test('con una subida en curso se enciende con su notificación', () async {
      await publish(_syncing(pending: 3, sent: 5, total: 10));

      expect(gateway.calls, ['start']);
      expect(gateway.shown.single.title, 'Enviando reporte');
      expect(gateway.shown.single.body, 'Foto 1 de 3');
      expect(gateway.shown.single.percent, 17);
      expect(bridge.isServiceRunning.value, isTrue);
    });

    test('un dato (no una foto) dice «Enviando datos…»', () async {
      await publish(_syncing(pending: 2, type: JobType.report));

      expect(gateway.shown.single.body, 'Enviando datos…');
      expect(gateway.shown.single.percent, isNull);
    });

    test('cuenta solo fotos: los datos pendientes no suman al total', () async {
      // 1 reporte + 3 fotos pendientes: 4 trabajos, 3 fotos.
      await publish(_syncing(pending: 4, photos: 3, sent: 0, total: 10));

      expect(gateway.shown.single.body, 'Foto 1 de 3');
    });

    test('mientras sube el dato de una tanda con fotos dice «Enviando datos…» '
        'y después cuenta las fotos', () async {
      await publish(_syncing(pending: 4, photos: 3, type: JobType.report));
      await publish(_syncing(pending: 3, photos: 3, total: 10));
      await publish(_syncing(pending: 2, photos: 2, total: 10));

      expect(gateway.shown.map((c) => c.body), [
        'Enviando datos…',
        'Foto 1 de 3',
        'Foto 2 de 3',
      ]);
    });

    test('una tanda sin fotos (visita y producto) no habla de fotos', () async {
      await publish(_syncing(pending: 2, photos: 0, type: JobType.visitEntry));
      await publish(_syncing(pending: 1, photos: 0, type: JobType.product));

      expect(gateway.shown.map((c) => c.body), everyElement('Enviando datos…'));
      expect(gateway.shown.map((c) => c.percent), everyElement(isNull));
    });

    test('si entra una foto a mitad de la tanda el total crece y el número no '
        'retrocede', () async {
      await publish(_syncing(pending: 3, total: 10));
      await publish(_syncing(pending: 2, total: 10));
      // Mientras sube la segunda se guarda otro reporte con una foto.
      await publish(_syncing(pending: 3, sent: 5, total: 10));
      await publish(_syncing(pending: 2, total: 10));
      await publish(_syncing(pending: 1, total: 10));

      expect(gateway.shown.map((c) => c.body), [
        'Foto 1 de 3',
        'Foto 2 de 3',
        'Foto 2 de 4',
        'Foto 3 de 4',
        'Foto 4 de 4',
      ]);
    });

    test('al encolar entre dos fotos (sin transferencia) tampoco retrocede', () async {
      await publish(_syncing(pending: 2, total: 10));
      // La primera terminó: entre trabajos no hay transferencia y entra otra.
      await publish(_syncing(pending: 1, type: null));
      await publish(_syncing(pending: 2, type: null));
      await publish(_syncing(pending: 2, total: 10));

      expect(gateway.shown.map((c) => c.body), ['Foto 1 de 2', 'Foto 2 de 3']);
    });

    test('una tanda nueva, después de apagarse, vuelve a «Foto 1»', () async {
      await publish(_syncing(pending: 2, total: 10));
      await publish(_syncing(pending: 1, total: 10));
      await publish(_idle);
      await publish(_syncing(pending: 2, total: 10));

      expect(gateway.shown.map((c) => c.body), [
        'Foto 1 de 2',
        'Foto 2 de 2',
        'Foto 1 de 2',
      ]);
    });

    test('un aviso que no cuenta la foto que viaja no deja «0 de 0»', () async {
      await publish(_syncing(pending: 1, photos: 0, total: 10));

      expect(gateway.shown.single.body, 'Foto 1 de 1');
    });

    test('actualiza con cada foto y el avance de la foto', () async {
      await publish(_syncing(pending: 3, sent: 0, total: 10));
      await publish(_syncing(pending: 3, sent: 10, total: 10));
      await publish(_syncing(pending: 2, sent: 0, total: 10));
      await publish(_syncing(pending: 1, sent: 5, total: 10));

      expect(gateway.calls, ['start', 'update', 'update', 'update']);
      expect(gateway.shown.map((c) => c.body), [
        'Foto 1 de 3',
        'Foto 1 de 3',
        'Foto 2 de 3',
        'Foto 3 de 3',
      ]);
      expect(gateway.shown.map((c) => c.percent), [0, 33, 33, 83]);
    });

    test(
      'entre un trabajo y el siguiente el servicio sigue encendido',
      () async {
        await publish(_syncing(pending: 2, total: 10));
        // El motor avisa después de cada trabajo, sin transferencia por un rato.
        await publish(_syncing(pending: 1, type: null));

        expect(gateway.calls, ['start']);
        expect(bridge.isServiceRunning.value, isTrue);
      },
    );

    test(
      'al terminar la última subida se apaga y quita la notificación',
      () async {
        await publish(_syncing(pending: 1, sent: 9, total: 10));
        await publish(_idle);

        expect(gateway.calls, ['start', 'stop']);
        expect(bridge.isServiceRunning.value, isFalse);
        expect(service.isRunning, isFalse);
      },
    );

    test(
      'un ciclo sin nada que enviar (todo espera) no enciende nada',
      () async {
        await publish(_syncing(pending: 2, type: null));
        await publish(_idle);

        expect(gateway.calls, isEmpty);
      },
    );

    test('sin conexión o sin sesión con pendientes, se apaga', () async {
      await publish(_syncing(pending: 2, total: 10));
      await publish(
        const SyncProgress(phase: SyncPhase.offline, pendingJobs: 2),
      );

      expect(gateway.calls, ['start', 'stop']);
    });

    test('volver a subir después de terminar lo enciende otra vez', () async {
      await publish(_syncing(pending: 1, total: 10));
      await publish(_idle);
      await publish(_syncing(pending: 1, total: 10));

      expect(gateway.calls, ['start', 'stop', 'start']);
      expect(bridge.isServiceRunning.value, isTrue);
    });

    test('dos avisos seguidos sin esperar no se pisan ni se pierden', () async {
      progress.publish(_syncing(pending: 2, sent: 1, total: 10));
      progress.publish(_syncing(pending: 2, sent: 9, total: 10));
      progress.publish(_idle);
      await settle();

      expect(gateway.calls, ['start', 'update', 'stop']);
      expect(bridge.isServiceRunning.value, isFalse);
    });

    test('la notificación vieja no resucita tras apagarse', () async {
      await publish(_syncing(pending: 1, total: 10));
      await publish(_idle);
      await publish(_idle); // idéntico: no se emite

      expect(gateway.count('start'), 1);
      expect(gateway.count('stop'), 1);
    });

    test(
      'si el servicio ya estaba andando al conectarse, se actualiza',
      () async {
        // El motor ya publicó antes de que el puente escuchara: llega el último.
        final late = BroadcastSyncProgress()
          ..publish(_syncing(pending: 2, total: 10));
        final lateBridge = SyncForegroundBridge(
          progress: late,
          service: service,
          preference: preference,
        )..start();
        await settle();

        expect(gateway.calls, ['start']);
        await lateBridge.dispose();
        late.dispose();
      },
    );
  });

  group('configurable (segundo plano / sin segundo plano)', () {
    test('sin segundo plano no se enciende nada', () async {
      preference.enabled = false;

      await publish(_syncing(pending: 2, total: 10));

      expect(gateway.calls, isEmpty);
      expect(bridge.isServiceRunning.value, isFalse);
    });

    test(
      'si lo apagan a mitad de la subida, se apaga en el próximo aviso',
      () async {
        await publish(_syncing(pending: 2, sent: 1, total: 10));
        preference.enabled = false;
        await publish(_syncing(pending: 2, sent: 2, total: 10));

        expect(gateway.calls, ['start', 'stop']);
        expect(bridge.isServiceRunning.value, isFalse);
      },
    );

    test('si lo vuelven a encender, el próximo ciclo lo usa', () async {
      preference.enabled = false;
      await publish(_syncing(pending: 1, total: 10));
      await publish(_idle);
      preference.enabled = true;
      await publish(_syncing(pending: 1, total: 10));

      expect(gateway.calls, ['start']);
    });
  });

  group('si el servicio falla, vuelve a lo seguro', () {
    test(
      'el sistema no lo deja iniciar: no se reintenta en el mismo ciclo',
      () async {
        gateway.startError = StateError('no se puede');

        await publish(_syncing(pending: 2, sent: 1, total: 10));
        await publish(_syncing(pending: 2, sent: 2, total: 10));
        await publish(_syncing(pending: 2, sent: 3, total: 10));

        expect(gateway.count('start'), 1);
        expect(preference.enabled, isTrue); // una sola falla no alcanza
        expect(bridge.isServiceRunning.value, isFalse);
      },
    );

    test('tres ciclos seguidos sin poder iniciarlo lo apagan solo', () async {
      gateway.startError = StateError('no se puede');

      await cycle();
      await cycle();
      expect(preference.enabled, isTrue);
      await cycle();

      expect(preference.enabled, isFalse);
      expect(preference.notice, BackgroundUploadFailure.startRefused);
      expect(fallbacks, [BackgroundUploadFailure.startRefused]);
      expect(logger.events, contains('sync_foreground_fallback'));

      // Ya no lo intenta más: queda en «sin segundo plano».
      gateway.calls.clear();
      await publish(_syncing(pending: 1, total: 10));
      expect(gateway.calls, isEmpty);
    });

    test('con la app en segundo plano, no poder iniciarlo no cuenta', () async {
      gateway.startError = StateError('Android 12+: no desde segundo plano');
      inForeground = false;

      for (var i = 0; i < 5; i++) {
        await cycle();
      }

      expect(preference.enabled, isTrue);
      expect(fallbacks, isEmpty);
    });

    test('se corta solo sin avance tres veces: se apaga solo', () async {
      for (var i = 0; i < 3; i++) {
        await publish(_syncing(pending: 1, sent: 1, total: 10));
        // Pasan 5 minutos sin un aviso distinto: el servicio se corta solo.
        timers.last.fire();
        await settle();
        expect(service.isRunning, isFalse);
        await publish(_idle);
      }

      expect(preference.enabled, isFalse);
      expect(preference.notice, BackgroundUploadFailure.cutOff);
      expect(fallbacks, [BackgroundUploadFailure.cutOff]);
    });

    test('tras un corte no se reinicia hasta el próximo ciclo', () async {
      await publish(_syncing(pending: 1, sent: 1, total: 10));
      timers.last.fire();
      await settle();
      await publish(_syncing(pending: 1, sent: 2, total: 10));

      expect(gateway.count('start'), 1);
    });

    test('una tanda que termina bien corta la racha de fallos', () async {
      gateway.startError = StateError('no se puede');
      await cycle();
      await cycle();

      gateway.startError = null;
      await cycle(); // arranca bien y termina

      gateway.startError = StateError('no se puede');
      await cycle();
      await cycle();

      expect(preference.enabled, isTrue);
      expect(fallbacks, isEmpty);
    });

    test(
      'si no se puede guardar el apagado, igual se apaga y se avisa',
      () async {
        preference.saveError = StateError('disco lleno');
        gateway.startError = StateError('no se puede');

        for (var i = 0; i < 3; i++) {
          await cycle();
        }

        expect(fallbacks, [BackgroundUploadFailure.startRefused]);
        expect(logger.events, contains('sync_foreground_disable_save_failed'));
      },
    );

    test('actualizar la notificación falla: la subida no se entera', () async {
      await publish(_syncing(pending: 2, sent: 1, total: 10));
      gateway.updateError = StateError('notificación rota');
      await publish(_syncing(pending: 2, sent: 5, total: 10));
      await publish(_idle);

      expect(preference.enabled, isTrue);
      expect(bridge.isServiceRunning.value, isFalse);
    });
  });

  test('después de dispose apaga el servicio y no reacciona más', () async {
    await publish(_syncing(pending: 1, total: 10));
    await bridge.dispose();

    expect(service.isRunning, isFalse);
    gateway.calls.clear();
    progress.publish(_syncing(pending: 2, total: 10));
    await settle();
    expect(gateway.calls, isEmpty);
  });
}
