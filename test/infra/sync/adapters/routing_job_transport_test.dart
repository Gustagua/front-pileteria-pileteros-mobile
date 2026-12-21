// test/infra/sync/adapters/routing_job_transport_test.dart
//
// SYNC-22 (mobile#65): las fotos van al subidor y todo lo demás a las RPC.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/routing_job_transport.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

SyncJob _job(JobType type) => SyncJob(
  id: 'j-${type.name}',
  type: type,
  lane: type.defaultLane,
  ownerId: 'u1',
  sequence: 1,
  createdAt: DateTime.utc(2026, 12, 21, 12),
);

void main() {
  late FakeJobTransport data;
  late FakeJobTransport photos;
  late RoutingJobTransport transport;

  setUp(() {
    data = FakeJobTransport();
    photos = FakeJobTransport();
    transport = RoutingJobTransport(data: data, photos: photos);
  });

  test('una foto va al subidor', () async {
    await transport.send(_job(JobType.photo));

    expect(photos.sent.map((j) => j.type), [JobType.photo]);
    expect(data.sent, isEmpty);
  });

  for (final type in [
    JobType.report,
    JobType.product,
    JobType.visitEntry,
    JobType.visitExit,
  ]) {
    test('${type.name} va a las RPC', () async {
      await transport.send(_job(type));

      expect(data.sent.map((j) => j.type), [type]);
      expect(photos.sent, isEmpty);
    });
  }

  test('devuelve tal cual lo que contesta el transporte elegido', () async {
    const retry = JobRetry(
      error: JobError(code: 'red', message: 'sin red'),
      networkDown: true,
    );
    photos.defaultResult = retry;
    data.defaultResult = const JobDone();

    expect(await transport.send(_job(JobType.photo)), same(retry));
    expect(await transport.send(_job(JobType.report)), isA<JobDone>());
  });

  test('pasa el aviso de avance al transporte elegido', () async {
    final seen = <(int, int)>[];
    photos.progressFor('j-photo', [(10, 100), (100, 100)]);

    await transport.send(
      _job(JobType.photo),
      onProgress: (sent, total) => seen.add((sent, total)),
    );

    expect(seen, [(10, 100), (100, 100)]);
  });
}
