// test/infra/sync/runtime/broadcast_sync_progress_test.dart
//
// El aviso de avance real cumple el contrato de SyncProgressPort (mobile#70).

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_progress.dart';
import 'package:sync_engine/sync_engine.dart';

void main() {
  const syncing = SyncProgress(phase: SyncPhase.syncing, pendingJobs: 2);

  test('el que se suscribe tarde recibe primero el último aviso', () async {
    final port = BroadcastSyncProgress();
    expect(port.latest, isNull);
    port.publish(syncing);

    final seen = <SyncProgress>[];
    final sub = port.updates.listen(seen.add);
    await Future<void>.delayed(Duration.zero);
    port.publish(const SyncProgress());
    await Future<void>.delayed(Duration.zero);

    expect(seen, [syncing, const SyncProgress()]);
    await sub.cancel();
    port.dispose();
  });

  test('un aviso igual al anterior no se repite; varios lectores', () async {
    final port = BroadcastSyncProgress();
    final a = <SyncProgress>[];
    final b = <SyncProgress>[];
    final subA = port.updates.listen(a.add);
    final subB = port.updates.listen(b.add);

    port.publish(syncing);
    port.publish(syncing);
    await Future<void>.delayed(Duration.zero);

    expect(a, [syncing]);
    expect(b, [syncing]);
    await subA.cancel();
    await subB.cancel();
    port.dispose();
  });

  test('después de dispose no se emite nada y publicar se ignora', () async {
    final port = BroadcastSyncProgress();
    final seen = <SyncProgress>[];
    var done = false;
    port.updates.listen(seen.add, onDone: () => done = true);
    port.dispose();
    port.publish(syncing);
    await Future<void>.delayed(Duration.zero);

    expect(seen, isEmpty);
    expect(done, isTrue);
    expect(port.latest, isNull);

    var lateDone = false;
    port.updates.listen((_) {}, onDone: () => lateDone = true);
    await Future<void>.delayed(Duration.zero);
    expect(lateDone, isTrue);
  });
}
