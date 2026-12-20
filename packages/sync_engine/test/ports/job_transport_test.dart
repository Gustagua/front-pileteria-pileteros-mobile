import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';
import 'package:test/test.dart';

SyncJob _job(String id, {JobType type = JobType.report}) => SyncJob(
  id: id,
  type: type,
  lane: type.defaultLane,
  ownerId: 'u1',
  sequence: 1,
  createdAt: DateTime.utc(2026),
);

void main() {
  late FakeJobTransport transport;

  setUp(() => transport = FakeJobTransport());

  group('FakeJobTransport', () {
    test('por defecto confirma todo y anota cada envío', () async {
      final result = await transport.send(_job('a'));

      expect(result, isA<JobDone>());
      expect(transport.sent.map((j) => j.id), ['a']);
      expect(transport.sendsOf('a'), 1);
    });

    test('devuelve las respuestas guionadas, una por envío', () async {
      transport.script('a', [
        const JobRetry(error: JobError(code: 'net'), networkDown: true),
        const JobNeedsSession(),
        const JobThrottled(retryAfter: Duration(seconds: 20)),
        const JobInvalid(error: JobError(code: 'plazo_vencido')),
        const JobDone(result: {'id': 'srv'}, alreadyExisted: true),
      ]);

      final results = [for (var i = 0; i < 6; i++) await transport.send(_job('a'))];

      expect(results[0], isA<JobRetry>());
      expect((results[0] as JobRetry).networkDown, isTrue);
      expect(results[1], isA<JobNeedsSession>());
      expect((results[2] as JobThrottled).retryAfter, const Duration(seconds: 20));
      expect((results[3] as JobInvalid).error.code, 'plazo_vencido');
      expect((results[4] as JobDone).alreadyExisted, isTrue);
      expect((results[4] as JobDone).result, {'id': 'srv'});
      // Se acabó el guion: vuelve a la respuesta por defecto.
      expect(results[5], isA<JobDone>());
      expect(transport.sendsOf('a'), 6);
    });

    test('responde con la regla general a lo que no tiene guion', () async {
      transport.respondWith(
        (job) => job.type == JobType.photo
            ? const JobRetry(error: JobError(code: 'net'))
            : const JobDone(),
      );
      transport.script('r', [const JobNeedsSession()]);

      expect(await transport.send(_job('r')), isA<JobNeedsSession>());
      expect(await transport.send(_job('r')), isA<JobDone>());
      expect(
        await transport.send(_job('p', type: JobType.photo)),
        isA<JobRetry>(),
      );
    });

    test('avisa el avance de una transferencia', () async {
      final seen = <(int, int)>[];
      transport.progressFor('p', [(0, 100), (50, 100), (100, 100)]);

      await transport.send(
        _job('p', type: JobType.photo),
        onProgress: (sent, total) => seen.add((sent, total)),
      );

      expect(seen, [(0, 100), (50, 100), (100, 100)]);
    });

    test('un envío colgado espera hasta que se lo suelta', () async {
      transport.hold('a');
      var finished = false;
      final future = transport.send(_job('a')).then((r) {
        finished = true;
        return r;
      });

      await pumpEventQueue();
      expect(finished, isFalse);

      transport.release('a');
      expect(await future, isA<JobDone>());
      expect(finished, isTrue);
    });
  });
}
