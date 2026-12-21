// Los avisos de avance (SYNC-20c): lo que lee la pantalla y la notificación.
//
// El motor publica al empezar, después de cada trabajo y al terminar. Trae
// cuántos faltan, cuántos bytes de fotos faltan y qué se está enviando ahora
// con su avance.

import 'package:sync_engine/sync_engine.dart';
import 'package:test/test.dart';

import 'rig.dart';

const _mb = 1024 * 1024;

void main() {
  late EngineRig rig;

  setUp(() => rig = EngineRig());
  tearDown(() => rig.dispose());

  Future<void> photo(String id, {int bytes = 4 * _mb, String? group}) =>
      rig.store.enqueue(
        NewJob(
          id: id,
          type: JobType.photo,
          ownerId: kUser,
          createdAt: rig.clock.now(),
          group: group,
          payload: {SyncJob.payloadBytesKey: bytes},
        ),
      );

  group('bytes por subir', () {
    test('suman lo que pesan las fotos que faltan, y solo las fotos', () async {
      await photo('f1', bytes: 3 * _mb);
      await photo('f2', bytes: 5 * _mb);
      await rig.enqueue('rep');

      final snapshot = await rig.engine.progressNow();

      expect(snapshot.pendingJobs, 3);
      expect(snapshot.pendingBytes, 8 * _mb);
    });

    test('bajan a medida que salen las fotos', () async {
      await photo('f1', bytes: 3 * _mb);
      await photo('f2', bytes: 5 * _mb);

      await rig.engine.syncNow();

      final bytes = [for (final p in rig.progress.published) p.pendingBytes];
      expect(bytes.first, 8 * _mb);
      expect(bytes.last, 0);
      expect(
        bytes,
        orderedEquals([...bytes]..sort((a, b) => b.compareTo(a))),
        reason: 'lo que falta nunca sube durante un ciclo',
      );
      expect(bytes, contains(5 * _mb), reason: 'tras la primera foto');
    });

    test('una foto sin tamaño declarado cuenta 0 y no rompe nada', () async {
      await rig.enqueue('f1', type: JobType.photo);

      final snapshot = await rig.engine.progressNow();

      expect(snapshot.pendingJobs, 1);
      expect(snapshot.pendingBytes, 0);
    });

    test(
      'lo que ya viajó de la foto en curso no se cuenta como faltante',
      () async {
        await photo('f1', bytes: 10 * _mb);
        await photo('f2', bytes: 4 * _mb);
        rig.transport.progressFor('f1', [(0, 10 * _mb), (6 * _mb, 10 * _mb)]);
        rig.transport.hold('f1');

        final cycle = rig.engine.syncNow();
        await Future<void>.delayed(Duration.zero);

        final latest = rig.progress.latest!;
        expect(latest.pendingBytes, 8 * _mb, reason: '4 de f1 + 4 de f2');
        rig.transport.release('f1');
        await cycle;
      },
    );

    test('los trabajos de otro usuario no cuentan', () async {
      await photo('f1', bytes: 2 * _mb);
      await rig.store.enqueue(
        NewJob(
          id: 'ajena',
          type: JobType.photo,
          ownerId: 'otro',
          createdAt: rig.clock.now(),
          payload: {SyncJob.payloadBytesKey: 9 * _mb},
        ),
      );

      final snapshot = await rig.engine.progressNow();

      expect(snapshot.pendingBytes, 2 * _mb);
      expect(snapshot.pendingJobs, 1);
    });
  });

  group('la transferencia en curso', () {
    test('trae el trabajo, su grupo y el avance de la foto', () async {
      await photo('f1', bytes: 10 * _mb, group: 'rep-1');
      rig.transport.progressFor('f1', [
        (0, 10 * _mb),
        (4 * _mb, 10 * _mb),
        (10 * _mb, 10 * _mb),
      ]);

      await rig.engine.syncNow();

      final transfers = [
        for (final p in rig.progress.published)
          if (p.active != null) p.active!,
      ];
      expect(transfers, isNotEmpty);
      expect(transfers.every((t) => t.jobId == 'f1'), isTrue);
      expect(transfers.every((t) => t.type == JobType.photo), isTrue);
      expect(transfers.every((t) => t.group == 'rep-1'), isTrue);
      expect(transfers.every((t) => t.totalBytes == 10 * _mb), isTrue);
      expect([for (final t in transfers) t.sentBytes], contains(4 * _mb));
      expect(transfers.last.sentBytes, 10 * _mb);
    });

    test('el avance no retrocede', () async {
      await photo('f1', bytes: 10 * _mb);
      rig.transport.progressFor('f1', [
        for (var i = 0; i <= 10; i++) (i * _mb, 10 * _mb),
      ]);

      await rig.engine.syncNow();

      final sent = [
        for (final p in rig.progress.published)
          if (p.active != null) p.active!.sentBytes,
      ];
      expect(sent, orderedEquals([...sent]..sort()));
      expect(sent.last, 10 * _mb);
    });

    test(
      'mientras la foto sube, el aviso la nombra; al terminar, ya no',
      () async {
        await photo('f1', bytes: 2 * _mb);
        rig.transport.hold('f1');

        final cycle = rig.engine.syncNow();
        await Future<void>.delayed(Duration.zero);
        expect(rig.progress.latest!.active?.jobId, 'f1');
        expect(rig.progress.latest!.phase, SyncPhase.syncing);

        rig.transport.release('f1');
        await cycle;
        expect(rig.progress.latest!.active, isNull);
        expect(rig.progress.latest!.phase, SyncPhase.idle);
      },
    );

    test('un dato también se avisa como lo que se está enviando', () async {
      await rig.enqueue('rep');
      rig.transport.hold('rep');

      final cycle = rig.engine.syncNow();
      await Future<void>.delayed(Duration.zero);
      final active = rig.progress.latest!.active;
      expect(active?.jobId, 'rep');
      expect(active?.type, JobType.report);
      expect(active?.totalBytes, 0, reason: 'un dato no tiene tamaño');

      rig.transport.release('rep');
      await cycle;
    });

    test('si la foto falla, no queda una transferencia colgada', () async {
      await photo('f1');
      rig.transport.script('f1', [
        const JobRetry(error: JobError(code: 'sin_red'), networkDown: true),
      ]);
      rig.transport.progressFor('f1', [(1 * _mb, 4 * _mb)]);

      await rig.engine.syncNow();

      expect(rig.progress.latest!.active, isNull);
      expect(rig.progress.latest!.phase, SyncPhase.offline);
      expect(rig.progress.latest!.pendingBytes, 4 * _mb);
    });

    test('si el transporte explota, tampoco', () async {
      final store = rig.store;
      final progress = rig.progress;
      final engine = SyncEngine(
        store: store,
        transport: _Exploding(),
        session: rig.session,
        clock: rig.clock,
        progress: progress,
      );
      await photo('f1');

      await expectLater(engine.syncNow(), throwsStateError);

      expect(progress.latest!.active, isNull);
      await engine.dispose();
    });

    test('un aviso tardío de un envío que ya terminó se ignora', () async {
      await photo('f1', bytes: 4 * _mb);
      await photo('f2', bytes: 4 * _mb);
      final engine = SyncEngine(
        store: rig.store,
        transport: _LateTransport(),
        session: rig.session,
        clock: rig.clock,
        progress: rig.progress,
      );

      await engine.syncNow();

      final lastWithActive = rig.progress.published.lastWhere(
        (p) => p.active != null,
      );
      expect(
        lastWithActive.active!.jobId,
        'f2',
        reason: 'el aviso tardío de f1 no pisa a f2',
      );
      expect(rig.progress.latest!.active, isNull);
      await engine.dispose();
    });
  });

  group('avisos a lo largo del ciclo', () {
    test('avisa después de cada trabajo cuántos faltan', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      await rig.enqueue('c');

      await rig.engine.syncNow();

      final pendings = [
        for (final p in rig.progress.published)
          if (p.active == null) p.pendingJobs,
      ];
      expect(pendings, [3, 2, 1, 0, 0]);
      expect(rig.progress.latest!.phase, SyncPhase.idle);
    });

    test('un aviso igual al anterior no se vuelve a emitir', () async {
      await rig.enqueue('a');

      await rig.engine.syncNow();
      final count = rig.progress.published.length;
      await rig.engine.syncNow();

      // Un ciclo sin nada que enviar cambia a «sincronizando» y vuelve, pero no
      // repite avisos idénticos seguidos.
      final published = rig.progress.published;
      for (var i = 1; i < published.length; i++) {
        expect(published[i], isNot(published[i - 1]));
      }
      expect(published.length, lessThanOrEqualTo(count + 2));
    });

    test(
      'un trabajo rechazado se cuenta como inválido, no como pendiente',
      () async {
        await rig.enqueue('a');
        await rig.enqueue('b');
        rig.transport.script('a', [
          const JobInvalid(error: JobError(code: 'X')),
        ]);

        await rig.engine.syncNow();

        final last = rig.progress.latest!;
        expect(last.pendingJobs, 0);
        expect(last.invalidJobs, 1);
      },
    );

    test('«Todo enviado» recién cuando la cola quedó vacía', () async {
      await rig.enqueue('a');
      await rig.enqueue('b');
      rig.transport.script('a', [
        const JobRetry(error: JobError(code: 'http_503')),
      ]);

      await rig.engine.syncNow();
      expect(rig.progress.latest!.isAllSent, isFalse);
      expect(rig.progress.latest!.lastFullSyncAt, isNull);

      await rig.advance(const Duration(seconds: 15));
      expect(rig.progress.latest!.isAllSent, isTrue);
      expect(rig.progress.latest!.lastFullSyncAt, isNotNull);
    });
  });
}

final class _Exploding implements JobTransport {
  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    onProgress?.call(1, 2);
    throw StateError('el adaptador explotó');
  }
}

/// Avisa el avance de la foto anterior DESPUÉS de haber contestado, como un
/// adaptador con un callback que se atrasa.
final class _LateTransport implements JobTransport {
  TransferProgress? _previous;

  @override
  Future<JobResult> send(SyncJob job, {TransferProgress? onProgress}) async {
    // El aviso atrasado del envío anterior llega con el siguiente en marcha.
    _previous?.call(1, 2);
    _previous = onProgress;
    onProgress?.call(2 * 1024 * 1024, 4 * 1024 * 1024);
    return const JobDone();
  }
}
