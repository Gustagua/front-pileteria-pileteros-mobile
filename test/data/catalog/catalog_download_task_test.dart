// La bajada de catálogos como tarea del ciclo del motor (SYNC-28, D-25).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/catalog/catalog_download_task.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

void main() {
  late FakeClock clock;
  late List<CatalogDownloadOutcome> outcomes;
  late int downloads;
  late CatalogDownloadTask task;

  SyncCycleContext ctx(SyncTriggerReason reason, {String owner = 'u1'}) =>
      SyncCycleContext(ownerId: owner, reason: reason);

  setUp(() {
    clock = FakeClock();
    outcomes = [];
    downloads = 0;
    task = CatalogDownloadTask(
      clock: clock,
      download: () async {
        downloads++;
        return outcomes.isEmpty
            ? CatalogDownloadOutcome.done
            : outcomes.removeAt(0);
      },
    );
  });

  test('la primera vez baja, con cualquier disparo', () async {
    await task.run(ctx(SyncTriggerReason.appStarted));

    expect(downloads, 1);
  });

  test('no vuelve a bajar dentro del intervalo mínimo, salvo que el '
      'piletero lo pida', () async {
    await task.run(ctx(SyncTriggerReason.appStarted));
    clock.advance(const Duration(minutes: 4));

    await task.run(ctx(SyncTriggerReason.appResumed));
    await task.run(ctx(SyncTriggerReason.jobEnqueued));
    await task.run(ctx(SyncTriggerReason.networkRestored));
    expect(downloads, 1);

    await task.run(ctx(SyncTriggerReason.manual));
    expect(downloads, 2);
  });

  test('pasado el intervalo, el siguiente disparo baja', () async {
    await task.run(ctx(SyncTriggerReason.appStarted));
    clock.advance(catalogDownloadMinInterval);

    await task.run(ctx(SyncTriggerReason.appResumed));

    expect(downloads, 2);
  });

  test('una bajada que falló se reintenta con el próximo disparo: no espera '
      'el intervalo (recuperar la red, volver a abrir)', () async {
    outcomes = [CatalogDownloadOutcome.failed];
    await task.run(ctx(SyncTriggerReason.appStarted));
    clock.advance(const Duration(seconds: 5));

    await task.run(ctx(SyncTriggerReason.networkRestored));

    expect(downloads, 2);
  });

  test('tras un fallo, los disparos muy seguidos (encolar, reintento) esperan '
      'unos segundos para no golpear al servidor', () async {
    outcomes = [CatalogDownloadOutcome.failed];
    await task.run(ctx(SyncTriggerReason.appStarted));

    clock.advance(const Duration(seconds: 5));
    await task.run(ctx(SyncTriggerReason.jobEnqueued));
    await task.run(ctx(SyncTriggerReason.retryTimer));
    expect(downloads, 1);

    clock.advance(catalogDownloadRetryAfterFailure);
    await task.run(ctx(SyncTriggerReason.jobEnqueued));
    expect(downloads, 2);
  });

  test(
    'un usuario nuevo baja enseguida, aunque la última bajada sea reciente',
    () async {
      await task.run(ctx(SyncTriggerReason.appStarted));
      clock.advance(const Duration(seconds: 10));

      await task.run(ctx(SyncTriggerReason.appResumed, owner: 'u2'));

      expect(downloads, 2);
    },
  );

  test(
    'si había otra bajada en curso no cuenta ni como éxito ni como fallo',
    () async {
      outcomes = [CatalogDownloadOutcome.skipped];
      await task.run(ctx(SyncTriggerReason.appStarted));

      await task.run(ctx(SyncTriggerReason.jobEnqueued));

      expect(downloads, 2);
    },
  );

  test('un pedido de sesión nueva no espera el intervalo', () async {
    await task.run(ctx(SyncTriggerReason.appStarted));

    await task.run(ctx(SyncTriggerReason.sessionChanged));

    expect(downloads, 2);
  });
}
