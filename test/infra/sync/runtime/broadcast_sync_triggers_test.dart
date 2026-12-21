// test/infra/sync/runtime/broadcast_sync_triggers_test.dart
//
// SYNC-22 (mobile#65): el contrato de `SyncTriggerPort` en los disparadores
// reales.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/runtime/broadcast_sync_triggers.dart';
import 'package:sync_engine/sync_engine.dart';

void main() {
  late BroadcastSyncTriggers triggers;

  setUp(() => triggers = BroadcastSyncTriggers());
  tearDown(() => triggers.dispose());

  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('entrega cada disparo a todos los oyentes, en orden', () async {
    final first = <SyncTriggerReason>[];
    final second = <SyncTriggerReason>[];
    triggers.triggers.listen(first.add);
    triggers.triggers.listen(second.add);

    triggers
      ..fire(SyncTriggerReason.appStarted)
      ..fire(SyncTriggerReason.networkRestored)
      ..fire(SyncTriggerReason.appResumed);
    await settle();

    const expected = [
      SyncTriggerReason.appStarted,
      SyncTriggerReason.networkRestored,
      SyncTriggerReason.appResumed,
    ];
    expect(first, expected);
    expect(second, expected);
  });

  test('no reproduce lo disparado antes de suscribirse', () async {
    triggers.fire(SyncTriggerReason.appStarted);
    final heard = <SyncTriggerReason>[];
    triggers.triggers.listen(heard.add);
    await settle();

    expect(heard, isEmpty);
  });

  test('disparar sin oyentes no falla', () {
    expect(() => triggers.fire(SyncTriggerReason.manual), returnsNormally);
  });

  test('después de dispose no emite y disparar se ignora', () async {
    final heard = <SyncTriggerReason>[];
    final done = triggers.triggers.listen(heard.add).asFuture<void>();

    triggers.dispose();
    triggers.fire(SyncTriggerReason.appStarted);
    triggers.dispose();
    await done;

    expect(heard, isEmpty);
  });
}
