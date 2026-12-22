// test/infra/sync/photo_policy/fotos_solo_wifi_test.dart
//
// SYNC-33 (mobile#40): «Subir fotos solo con Wi-Fi». La preferencia guardada, la
// política que la cruza con la red y el motor armado de punta a punta con los
// disparadores reales: con datos móviles salen los datos del reporte y las
// visitas pero no las fotos; al llegar el Wi-Fi o al apagar la preferencia, las
// fotos salen solas.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/photo_policy/photo_upload_preference.dart';
import 'package:gpg/infra/sync/photo_policy/wifi_only_photo_policy.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:gpg/infra/sync/runtime/sync_runtime.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _MemoryPreference implements PhotoUploadPreference {
  _MemoryPreference([this.value = false]);

  bool value;
  Object? failWith;

  @override
  Future<bool> isWifiOnly() async {
    final error = failWith;
    if (error != null) throw error;
    return value;
  }

  @override
  Future<void> setWifiOnly(bool v) async => value = v;
}

class _BrokenConnectivity implements ConnectivityPort {
  @override
  Future<NetworkKind> check() => throw StateError('el plugin no contesta');

  @override
  Stream<NetworkKind> get changes => const Stream.empty();
}

const _user = 'u1';

void main() {
  group('la preferencia guardada', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test(
      'por defecto está apagada: las fotos suben con cualquier red',
      () async {
        expect(
          await const SharedPrefsPhotoUploadPreference().isWifiOnly(),
          isFalse,
        );
      },
    );

    test('lo que se guarda se lee, y se puede volver atrás', () async {
      const preference = SharedPrefsPhotoUploadPreference();
      await preference.setWifiOnly(true);
      expect(await preference.isWifiOnly(), isTrue);
      await preference.setWifiOnly(false);
      expect(await preference.isWifiOnly(), isFalse);
    });

    test('sobrevive a reiniciar la app (otra instancia lo lee)', () async {
      await const SharedPrefsPhotoUploadPreference().setWifiOnly(true);
      expect(
        await const SharedPrefsPhotoUploadPreference().isWifiOnly(),
        isTrue,
      );
    });
  });

  group('la política', () {
    late _MemoryPreference preference;
    late FakeConnectivity connectivity;
    late WifiOnlyPhotoPolicy policy;

    setUp(() {
      preference = _MemoryPreference();
      connectivity = FakeConnectivity();
      policy = WifiOnlyPhotoPolicy(
        preference: preference,
        connectivity: connectivity,
      );
    });

    tearDown(() => connectivity.dispose());

    test(
      'con la preferencia apagada, las fotos salen con cualquier red',
      () async {
        for (final kind in NetworkKind.values) {
          connectivity.setKind(kind);
          expect(
            await policy.check(),
            PhotoUploadVerdict.allowed,
            reason: '$kind',
          );
        }
      },
    );

    test(
      'con la preferencia activa, solo el Wi-Fi deja salir las fotos',
      () async {
        preference.value = true;
        final verdicts = <NetworkKind, PhotoUploadVerdict>{};
        for (final kind in NetworkKind.values) {
          connectivity.setKind(kind);
          verdicts[kind] = await policy.check();
        }
        expect(verdicts, {
          NetworkKind.wifi: PhotoUploadVerdict.allowed,
          NetworkKind.mobile: PhotoUploadVerdict.waitForWifi,
          NetworkKind.other: PhotoUploadVerdict.waitForWifi,
          NetworkKind.none: PhotoUploadVerdict.waitForWifi,
        });
      },
    );

    test(
      'lee la preferencia en cada consulta: un cambio rige al instante',
      () async {
        connectivity.setKind(NetworkKind.mobile);
        preference.value = true;
        expect(await policy.check(), PhotoUploadVerdict.waitForWifi);
        preference.value = false;
        expect(await policy.check(), PhotoUploadVerdict.allowed);
      },
    );

    test(
      'si no se puede leer la preferencia, la falla sube al motor',
      () async {
        preference.failWith = StateError('disco');
        expect(policy.check(), throwsStateError);
      },
    );

    test('con la preferencia apagada no mira la red', () async {
      final broken = WifiOnlyPhotoPolicy(
        preference: preference,
        connectivity: _BrokenConnectivity(),
      );
      expect(await broken.check(), PhotoUploadVerdict.allowed);
    });
  });

  group('el motor armado', () {
    late InMemoryJobStore store;
    late FakeClock clock;
    late FakeSession session;
    late FakeConnectivity connectivity;
    late FakeJobTransport transport;
    late InMemorySyncProgress progress;
    late _MemoryPreference preference;
    late SyncRuntime runtime;

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await Future<void>.delayed(Duration.zero);
        await runtime.engine.settled;
      }
    }

    Future<void> enqueue(
      String id, {
      JobType type = JobType.report,
      List<String> dependsOn = const [],
      int? bytes,
    }) => store.enqueue(
      NewJob(
        id: id,
        type: type,
        ownerId: _user,
        createdAt: clock.now(),
        dependsOn: dependsOn,
        payload: {'id': id, 'bytes': ?bytes},
      ),
    );

    Future<void> reportWithPhotos() async {
      await enqueue('reporte');
      await enqueue(
        'f1',
        type: JobType.photo,
        dependsOn: ['reporte'],
        bytes: 3 << 20,
      );
      await enqueue(
        'f2',
        type: JobType.photo,
        dependsOn: ['reporte'],
        bytes: 1 << 20,
      );
    }

    List<String> sent() => [for (final j in transport.sent) j.id];

    setUp(() async {
      store = InMemoryJobStore();
      clock = FakeClock();
      session = FakeSession(_user);
      connectivity = FakeConnectivity(NetworkKind.mobile);
      transport = FakeJobTransport();
      progress = InMemorySyncProgress();
      preference = _MemoryPreference(true);
      runtime = SyncRuntime(
        store: store,
        transport: transport,
        session: session,
        connectivity: connectivity,
        triggers: BroadcastSyncTriggers(),
        progress: progress,
        photoPolicy: WifiOnlyPhotoPolicy(
          preference: preference,
          connectivity: connectivity,
        ),
        clock: clock,
      );
      await runtime.start();
    });

    tearDown(() async {
      await runtime.dispose();
      session.dispose();
      connectivity.dispose();
    });

    test(
      'con datos móviles salen el reporte y la visita, no las fotos',
      () async {
        await reportWithPhotos();
        await enqueue('entrada', type: JobType.visitEntry);

        await runtime.engine.syncNow();

        expect(sent(), ['reporte', 'entrada']);
        expect(progress.latest!.photosWaitForWifi, isTrue);
        expect(progress.latest!.pendingBytes, 4 << 20);
      },
    );

    test('al conectarse al Wi-Fi, las fotos salen solas', () async {
      await reportWithPhotos();
      await runtime.engine.syncNow();
      expect(sent(), ['reporte']);

      connectivity.setKind(NetworkKind.wifi);
      await settle();

      expect(sent(), ['reporte', 'f1', 'f2']);
      expect(progress.latest!.photosWaitForWifi, isFalse);
      expect(progress.latest!.isAllSent, isTrue);
    });

    test(
      'al apagar la preferencia, las fotos salen aunque siga con datos',
      () async {
        await reportWithPhotos();
        await runtime.engine.syncNow();

        preference.value = false;
        runtime.preferenceChanged();
        await settle();

        expect(sent(), ['reporte', 'f1', 'f2']);
      },
    );

    test(
      'al encender la preferencia con fotos pendientes, se avisa que esperan',
      () async {
        preference.value = false;
        await reportWithPhotos();
        // Mientras sube el reporte el piletero aún no la había encendido.
        await store.claimReady(ownerId: _user, now: clock.now(), limit: 1);
        await store.markDone('reporte', at: clock.now());

        preference.value = true;
        runtime.preferenceChanged();
        await settle();

        expect(sent(), isEmpty);
        expect(progress.latest!.photosWaitForWifi, isTrue);
      },
    );

    test(
      'pasar de Wi-Fi a datos con la preferencia activa frena las fotos que faltan',
      () async {
        connectivity.setKind(NetworkKind.wifi);
        await reportWithPhotos();
        transport.hold('f1');

        final cycle = runtime.engine.syncNow();
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        connectivity.setKind(NetworkKind.mobile);
        transport.release('f1');
        await cycle;
        await settle();

        expect(sent(), ['reporte', 'f1']);
        expect(progress.latest!.photosWaitForWifi, isTrue);
      },
    );

    test('«Sincronizar ahora» respeta la preferencia', () async {
      await reportWithPhotos();
      await runtime.engine.syncNow();
      await runtime.engine.syncNow();

      expect(transport.sendsOf('f1'), 0);
    });
  });
}
