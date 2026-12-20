// test/infra/sync/sync_trigger_test.dart
//
// T-18 (SYNC-07, D-02): con un ítem pendiente y la sesión viva, abrir la app en
// frío o volver a primer plano registra la tarea de subida inmediata. Sin
// pendientes o sin sesión, no. Y el paso de la sesión de la app al worker deja
// el token de acceso vigente sin tocar nada más.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/storage/worker_auth_storage.dart';
import 'package:gpg/infra/sync/queue/models/add_product_queue_item.dart';
import 'package:gpg/infra/sync/queue/models/report_queue_item.dart';
import 'package:gpg/infra/sync/queue/queue_status.dart';
import 'package:gpg/infra/sync/sync_trigger.dart';
import 'package:hive/hive.dart';

ReportQueueItem _report(QueueStatus status, {String id = 'r1'}) =>
    ReportQueueItem(
      clientLocalId: id,
      reporteLocalId: 'local-$id',
      piscinaId: '1',
      cuentaId: '1',
      fechaVisita: DateTime(2026, 12, 20),
      payload: '{}',
      imagePaths: const [],
      status: status,
    );

void main() {
  group('T-18: la app pide la subida al abrir y al volver', () {
    late int scheduled;
    late bool pending;
    late bool session;

    SyncTrigger trigger({
      Future<void> Function()? onSchedule,
      Future<bool> Function()? pendingProbe,
    }) => SyncTrigger(
      hasPendingWork: pendingProbe ?? () async => pending,
      hasLiveSession: () async => session,
      scheduleImmediateSync:
          onSchedule ??
          () async {
            scheduled++;
          },
      logger: const NullLogger(),
    );

    setUp(() {
      scheduled = 0;
      pending = true;
      session = true;
    });

    test(
      'con un pendiente y la sesión viva registra la tarea inmediata',
      () async {
        final t = trigger();

        expect(await t.requestIfPending('cold_start'), isTrue);
        expect(scheduled, 1);
      },
    );

    test('al volver a primer plano también (segunda llamada, ya terminada la '
        'primera)', () async {
      final t = trigger();

      await t.requestIfPending('cold_start');
      await t.requestIfPending('app_resumed');

      expect(scheduled, 2);
    });

    test('sin pendientes no registra nada', () async {
      pending = false;

      expect(await trigger().requestIfPending('cold_start'), isFalse);
      expect(scheduled, 0);
    });

    test('con pendientes pero sin sesión viva no registra nada', () async {
      session = false;

      expect(await trigger().requestIfPending('cold_start'), isFalse);
      expect(scheduled, 0);
    });

    test(
      'dos pedidos seguidos antes de que termine el primero: una sola tarea',
      () async {
        final gate = Completer<void>();
        final t = trigger(
          onSchedule: () async {
            scheduled++;
            await gate.future;
          },
        );

        final first = t.requestIfPending('cold_start');
        final second = t.requestIfPending('app_resumed');
        await Future<void>.delayed(Duration.zero);
        gate.complete();

        expect(await first, isTrue);
        expect(await second, isTrue);
        expect(scheduled, 1);
      },
    );

    test(
      'si registrar la tarea falla, no lanza y el siguiente pedido reintenta',
      () async {
        var fail = true;
        final t = trigger(
          onSchedule: () async {
            scheduled++;
            if (fail) throw StateError('workmanager no disponible');
          },
        );

        expect(await t.requestIfPending('cold_start'), isFalse);
        fail = false;
        expect(await t.requestIfPending('app_resumed'), isTrue);
        expect(scheduled, 2);
      },
    );

    test('si mirar los pendientes falla, no lanza y no registra', () async {
      final t = trigger(
        pendingProbe: () async => throw const FileSystemException('box'),
      );

      expect(await t.requestIfPending('cold_start'), isFalse);
      expect(scheduled, 0);
    });
  });

  group('qué cuenta como pendiente', () {
    test('pending, retrying y processing cuentan; completed y failed no', () {
      expect(isQueueItemOutstanding(_report(QueueStatus.pending)), isTrue);
      expect(isQueueItemOutstanding(_report(QueueStatus.retrying)), isTrue);
      expect(isQueueItemOutstanding(_report(QueueStatus.processing)), isTrue);
      expect(isQueueItemOutstanding(_report(QueueStatus.completed)), isFalse);
      expect(isQueueItemOutstanding(_report(QueueStatus.failed)), isFalse);
    });

    test('vacío: nada pendiente', () {
      expect(anyQueueItemOutstanding(const <ReportQueueItem>[]), isFalse);
    });

    test('alcanza con uno entre muchos', () {
      final items = [
        for (var i = 0; i < 200; i++) _report(QueueStatus.failed, id: 'f$i'),
        _report(QueueStatus.retrying, id: 'x'),
      ];
      expect(anyQueueItemOutstanding(items), isTrue);
    });

    test('AddProductQueueItem también', () {
      final item = AddProductQueueItem(
        clientLocalId: 'p1',
        reporteId: 1,
        itemId: 2,
        cantidadUsada: 1,
        nombreSnapshot: 'Cloro',
        marcaSnapshot: 'Acme',
        addedAt: DateTime(2026, 12, 20),
        pileteroId: 'u',
      );
      expect(anyQueueItemOutstanding([item]), isTrue);
    });
  });

  group('handOffSessionToWorker', () {
    late Directory tmp;

    setUpAll(() async {
      tmp = await Directory.systemTemp.createTemp('sync_trigger_test_');
      Hive.init('${tmp.path}/hive');
    });

    tearDown(() async {
      await WorkerAuthStorage.clearCredentials();
      await WorkerAuthStorage.close();
    });

    tearDownAll(() async {
      await Hive.close();
      await tmp.delete(recursive: true);
    });

    Future<void> saveCreds() => WorkerAuthStorage.saveCredentials(
      accessToken: 'viejo',
      refreshToken: 'refresh-guardado',
      userId: 'u1',
      expiresAt: DateTime(2020),
      supabaseUrl: 'http://localhost:54321',
      supabaseAnonKey: 'anon',
    );

    test('deja el token de acceso vigente y conserva lo demás', () async {
      await saveCreds();
      final expiresAt = DateTime.now().add(const Duration(minutes: 50));

      final ok = await handOffSessionToWorker(
        accessToken: 'nuevo',
        refreshToken: null,
        expiresAt: expiresAt,
      );

      expect(ok, isTrue);
      final creds = (await WorkerAuthStorage.getCredentials())!;
      expect(creds.accessToken, 'nuevo');
      expect(creds.refreshToken, 'refresh-guardado');
      expect(creds.userId, 'u1');
      expect(creds.hasValidAccessToken, isTrue);
    });

    test('si la app tiene un token de renovación, lo copia tal cual', () async {
      await saveCreds();

      await handOffSessionToWorker(
        accessToken: 'nuevo',
        refreshToken: 'refresh-de-la-app',
        expiresAt: DateTime.now().add(const Duration(minutes: 50)),
      );

      expect(
        (await WorkerAuthStorage.getCredentials())!.refreshToken,
        'refresh-de-la-app',
      );
    });

    test('token vencido: no escribe y dice que no hay sesión viva', () async {
      await saveCreds();

      final ok = await handOffSessionToWorker(
        accessToken: 'vencido',
        refreshToken: 'r',
        expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );

      expect(ok, isFalse);
      expect((await WorkerAuthStorage.getCredentials())!.accessToken, 'viejo');
    });

    test('sin sesión en el SDK: false', () async {
      await saveCreds();

      expect(
        await handOffSessionToWorker(
          accessToken: null,
          refreshToken: null,
          expiresAt: null,
        ),
        isFalse,
      );
    });

    test(
      'sin credenciales guardadas (nadie inició sesión): false y no crea nada',
      () async {
        final ok = await handOffSessionToWorker(
          accessToken: 'nuevo',
          refreshToken: 'r',
          expiresAt: DateTime.now().add(const Duration(minutes: 50)),
        );

        expect(ok, isFalse);
        expect(await WorkerAuthStorage.getCredentials(), isNull);
      },
    );
  });
}
