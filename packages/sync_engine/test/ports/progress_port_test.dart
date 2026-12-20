import 'dart:async';

import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  late InMemorySyncProgress progress;

  setUp(() => progress = InMemorySyncProgress());
  tearDown(() => progress.dispose());

  const syncing = SyncProgress(phase: SyncPhase.syncing, pendingJobs: 3);
  const offline = SyncProgress(phase: SyncPhase.offline, pendingJobs: 3);

  group('contrato de los avisos de avance', () {
    test('sin avisos, latest es null', () {
      expect(progress.latest, isNull);
    });

    test('latest es el último aviso publicado', () {
      progress
        ..publish(syncing)
        ..publish(offline);

      expect(progress.latest, offline);
    });

    test('un lector recibe los avisos en el orden en que se publican', () async {
      final seen = <SyncProgress>[];
      final sub = progress.updates.listen(seen.add);

      progress
        ..publish(syncing)
        ..publish(offline);
      await pumpEventQueue();

      expect(seen, [syncing, offline]);
      await sub.cancel();
    });

    test('un lector nuevo recibe primero el último aviso', () async {
      progress
        ..publish(syncing)
        ..publish(offline);

      final seen = <SyncProgress>[];
      final sub = progress.updates.listen(seen.add);
      await pumpEventQueue();
      progress.publish(syncing);
      await pumpEventQueue();

      expect(seen, [offline, syncing]);
      await sub.cancel();
    });

    test('un lector nuevo sin avisos previos no recibe nada de entrada', () async {
      final seen = <SyncProgress>[];
      final sub = progress.updates.listen(seen.add);
      await pumpEventQueue();

      expect(seen, isEmpty);
      await sub.cancel();
    });

    test('la pantalla y lo nativo leen a la vez, cada uno lo suyo', () async {
      final screen = <SyncProgress>[];
      final native = <SyncProgress>[];
      final a = progress.updates.listen(screen.add);
      final b = progress.updates.listen(native.add);

      progress.publish(syncing);
      await pumpEventQueue();
      await a.cancel();
      progress.publish(offline);
      await pumpEventQueue();

      expect(screen, [syncing]);
      expect(native, [syncing, offline]);
      await b.cancel();
    });

    test('un aviso igual al anterior no se vuelve a emitir', () async {
      final seen = <SyncProgress>[];
      final sub = progress.updates.listen(seen.add);

      progress
        ..publish(syncing)
        ..publish(const SyncProgress(phase: SyncPhase.syncing, pendingJobs: 3))
        ..publish(offline)
        ..publish(syncing);
      await pumpEventQueue();

      expect(seen, [syncing, offline, syncing]);
      await sub.cancel();
    });

    test('lleva la transferencia en curso', () async {
      const withTransfer = SyncProgress(
        phase: SyncPhase.syncing,
        pendingJobs: 8,
        pendingBytes: 40 * 1024 * 1024,
        active: ActiveTransfer(
          jobId: 'photo-3',
          type: JobType.photo,
          group: 'report-1',
          sentBytes: 1024,
          totalBytes: 4096,
        ),
      );

      progress.publish(withTransfer);

      expect(progress.latest!.active!.jobId, 'photo-3');
      expect(progress.latest!.isAllSent, isFalse);
      expect(const SyncProgress().isAllSent, isTrue);
      expect(const SyncProgress(invalidJobs: 1).isAllSent, isFalse);
    });

    test('después de dispose cierra los streams y se ignora lo publicado', () async {
      progress.publish(syncing);
      final done = Completer<void>();
      progress.updates.listen((_) {}, onDone: done.complete);

      progress.dispose();
      progress.publish(offline);
      await done.future;

      expect(progress.latest, syncing);
      expect(await progress.updates.isEmpty, isTrue);
    });
  });
}
