import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

void main() {
  test(
    'sesión vencida: el trabajo vuelve a pendiente sin gastar intentos',
    () async {
      final session = FakeSession('u1');
      final store = InMemoryJobStore();
      final transport = FakeJobTransport()
        ..defaultResult = const JobNeedsSession();
      final now = DateTime.utc(2026, 12, 20, 12);
      await store.enqueue(
        NewJob(id: 'r1', type: JobType.report, ownerId: 'u1', createdAt: now),
      );

      final [job] = await store.claimReady(
        ownerId: session.currentUserId!,
        now: now,
      );
      final result = await transport.send(job);
      expect(result, isA<JobNeedsSession>());
      final back = await store.markPending('r1', countAttempt: false);

      expect(back.state, JobState.pending);
      expect(back.attempts, 0);
      // La sesión se perdió: no hay usuario cuyos trabajos enviar.
      session.setUser(null);
      expect(session.currentUserId, isNull);
      session.dispose();
    },
  );
}
