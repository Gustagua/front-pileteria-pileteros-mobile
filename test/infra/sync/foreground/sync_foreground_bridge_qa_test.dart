// test/infra/sync/foreground/sync_foreground_bridge_qa_test.dart
//
// QA de mobile#70 (PR #105): casos límite del puente motor <-> servicio en
// primer plano y del texto que ve el piletero en la notificación.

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
import 'package:sync_engine/testing.dart';

class _Gateway implements UploadServiceGateway {
  final List<String> calls = [];
  final List<UploadNotificationContent> shown = [];

  /// Si no es null, `stop` espera a que se complete (parada lenta).
  Completer<void>? stopGate;

  @override
  Future<void> start(UploadNotificationContent content) async {
    calls.add('start');
    shown.add(content);
  }

  @override
  Future<void> update(UploadNotificationContent content) async {
    calls.add('update');
    shown.add(content);
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    final gate = stopGate;
    if (gate != null) await gate.future;
  }
}

class _Preference implements BackgroundUploadPreference {
  bool enabled = true;

  @override
  Future<bool> isEnabled() async => enabled;

  @override
  Future<void> setEnabled(bool value) async => enabled = value;

  @override
  Future<void> disableAfterFailure(BackgroundUploadFailure reason) async =>
      enabled = false;

  @override
  Future<BackgroundUploadFailure?> takePendingNotice() async => null;
}

class _Recording extends NullLogger {
  final List<Map<String, dynamic>> ctxs = [];

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      ctxs.add({'msg': message, ...?ctx});

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => ctxs.add({'msg': message, ...?ctx});

  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      ctxs.add({'msg': message, ...?ctx});
}

SyncProgress _syncing({
  required int pending,
  JobType type = JobType.photo,
  String id = 'j',
  int sent = 0,
  int total = 100,
  int? photos,
}) => SyncProgress(
  phase: SyncPhase.syncing,
  pendingJobs: pending,
  pendingPhotos: photos ?? pending,
  active: ActiveTransfer(
    jobId: id,
    type: type,
    sentBytes: sent,
    totalBytes: total,
  ),
);

void main() {
  late BroadcastSyncProgress progress;
  late _Gateway gateway;
  late _Preference preference;
  late _Recording logger;
  late UploadForegroundService service;
  late SyncForegroundBridge bridge;

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> publish(SyncProgress p) async {
    progress.publish(p);
    await settle();
  }

  int photoNumber(String body) =>
      int.parse(RegExp(r'Foto (\d+) de').firstMatch(body)!.group(1)!);

  setUp(() {
    progress = BroadcastSyncProgress();
    gateway = _Gateway();
    preference = _Preference();
    logger = _Recording();
    service = UploadForegroundService(
      gateway: gateway,
      logger: logger,
      timerFactory: (d, cb) => Timer(const Duration(days: 1), cb),
    );
    bridge = SyncForegroundBridge(
      progress: progress,
      service: service,
      preference: preference,
      logger: logger,
    )..start();
  });

  tearDown(() async {
    await bridge.dispose();
    progress.dispose();
  });

  group('texto de la notificación', () {
    test(
      'un reporte con 3 fotos dice «Foto N de 3», no cuenta el envío de datos',
      () async {
        final store = InMemoryJobStore();
        final clock = FakeClock();
        final session = FakeSession('u1');
        final transport = FakeJobTransport();
        final engine = SyncEngine(
          store: store,
          transport: transport,
          session: session,
          clock: clock,
          progress: progress,
        );
        addTearDown(() async {
          await engine.dispose();
          session.dispose();
        });
        Future<void> enqueue(String id, JobType type) => store.enqueue(
          NewJob(
            id: id,
            type: type,
            ownerId: 'u1',
            createdAt: clock.now(),
            payload: {'id': id, 'bytes': 100},
          ),
        );
        await enqueue('r1', JobType.report);
        await enqueue('f1', JobType.photo);
        await enqueue('f2', JobType.photo);
        await enqueue('f3', JobType.photo);

        await engine.syncNow();
        await settle();

        final photoBodies = gateway.shown
            .map((c) => c.body)
            .where((b) => b.startsWith('Foto'))
            .toSet();
        expect(photoBodies, containsAll(['Foto 1 de 3', 'Foto 3 de 3']));
        expect(photoBodies.any((b) => b.endsWith('de 4')), isFalse);
      },
    );

    test(
      'el número de foto no retrocede si entra un trabajo a mitad de la '
      'tanda',
      () async {
        await publish(_syncing(pending: 3, id: 'f1'));
        await publish(_syncing(pending: 2, id: 'f2'));
        // Mientras sube la segunda, el piletero guarda otro reporte con foto.
        await publish(_syncing(pending: 3, id: 'f2', sent: 50));

        final numbers = gateway.shown.map((c) => photoNumber(c.body)).toList();
        for (var i = 1; i < numbers.length; i++) {
          expect(
            numbers[i],
            greaterThanOrEqualTo(numbers[i - 1]),
            reason: 'la notificación retrocedió: $numbers',
          );
        }
      },
    );
  });

  group('encolado a mitad de la tanda, con el motor real', () {
    test('una foto nueva mientras sube otra: el número no retrocede ni se '
        'repite y el total crece', () async {
      final store = InMemoryJobStore();
      final clock = FakeClock();
      final session = FakeSession('u1');
      final transport = FakeJobTransport();
      final engine = SyncEngine(
        store: store,
        transport: transport,
        session: session,
        clock: clock,
        progress: progress,
      );
      addTearDown(() async {
        await engine.dispose();
        session.dispose();
      });
      Future<void> enqueue(String id, JobType type) => store.enqueue(
        NewJob(
          id: id,
          type: type,
          ownerId: 'u1',
          createdAt: clock.now(),
          payload: {'id': id, 'bytes': 100},
        ),
      );
      await enqueue('f1', JobType.photo);
      await enqueue('f2', JobType.photo);
      await enqueue('f3', JobType.photo);
      transport.hold('f2');

      final run = engine.syncNow();
      await settle();
      // Mientras sube la segunda, el piletero guarda otro reporte con una foto.
      await enqueue('f4', JobType.photo);
      transport.release('f2');
      await run;
      await settle();

      final bodies = <String>[];
      for (final c in gateway.shown) {
        if (bodies.isEmpty || bodies.last != c.body) bodies.add(c.body);
      }
      expect(bodies, ['Foto 1 de 3', 'Foto 2 de 3', 'Foto 3 de 4', 'Foto 4 de 4']);
    });
  });

  group('casos límite del encendido', () {
    test('apagar lento y volver a subir enseguida: queda encendido una vez '
        'y en orden', () async {
      await publish(_syncing(pending: 1, id: 'f1'));
      gateway.stopGate = Completer<void>();

      // Termina la tanda (la parada tarda) y entra otra enseguida.
      progress.publish(const SyncProgress());
      progress.publish(_syncing(pending: 1, id: 'f2'));
      await settle();
      gateway.stopGate!.complete();
      await settle();

      expect(gateway.calls, ['start', 'stop', 'start']);
      expect(bridge.isServiceRunning.value, isTrue);
      expect(service.isRunning, isTrue);
    });

    test('el piletero apaga «segundo plano» a mitad de la subida: se quita la '
        'notificación y la próxima tanda no la enciende', () async {
      await publish(_syncing(pending: 2, id: 'f1'));
      expect(bridge.isServiceRunning.value, isTrue);

      preference.enabled = false;
      await publish(_syncing(pending: 2, id: 'f1', sent: 10));
      expect(bridge.isServiceRunning.value, isFalse);
      expect(gateway.calls.last, 'stop');

      await publish(const SyncProgress());
      await publish(_syncing(pending: 1, id: 'f2'));
      expect(gateway.calls.where((c) => c == 'start'), hasLength(1));
    });

    test('un aviso con total 0 bytes o de más no rompe la barra', () async {
      await publish(_syncing(pending: 1, id: 'f1', sent: 500, total: 0));
      await publish(_syncing(pending: 1, id: 'f1', sent: 500, total: 100));

      for (final c in gateway.shown) {
        expect(c.percent, anyOf(isNull, inInclusiveRange(0, 100)));
      }
    });

    test('el aviso de «sin sesión» con pendientes apaga y no cuenta como '
        'falla del servicio', () async {
      await publish(_syncing(pending: 2, id: 'f1'));
      await publish(
        const SyncProgress(phase: SyncPhase.needsSession, pendingJobs: 2),
      );
      expect(bridge.isServiceRunning.value, isFalse);
      expect(preference.enabled, isTrue);
    });
  });
}
