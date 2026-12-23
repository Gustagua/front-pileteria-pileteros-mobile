import 'package:test/test.dart';

import '../model/job.dart';
import '../ports/job_store.dart';

/// Suite de contrato del almacén ([JobStore]).
///
/// La corren el [InMemoryJobStore] y el `HiveJobStore` de la app: los dos
/// tienen que dar exactamente los mismos resultados. Se llama desde un archivo
/// `_test.dart`:
///
/// ```dart
/// runJobStoreContract('en memoria', () async => InMemoryJobStore());
/// ```
///
/// [create] arma un almacén vacío y limpio (cada test pide uno nuevo).
/// [dispose] lo cierra, si hace falta. [reopen], si se da, cierra el almacén
/// recibido y abre **otro sobre los mismos datos**: con él se prueba que todo
/// sobrevive a reabrir (secuencia incluida). Un almacén que no persiste (el de
/// memoria) lo omite.
void runJobStoreContract(
  String name,
  Future<JobStore> Function() create, {
  Future<void> Function(JobStore store)? dispose,
  Future<JobStore> Function(JobStore store)? reopen,
}) {
  group('contrato del almacén: $name', () {
    late JobStore store;
    var clock = DateTime.utc(2026, 12, 20, 12);

    DateTime at([int seconds = 0]) => clock.add(Duration(seconds: seconds));

    NewJob newJob(
      String id, {
      JobType type = JobType.report,
      String owner = 'u1',
      List<String> dependsOn = const [],
      String? group,
      JobLane? lane,
      Map<String, Object?> payload = const {},
      DateTime? createdAt,
    }) =>
        NewJob(
          id: id,
          type: type,
          ownerId: owner,
          dependsOn: dependsOn,
          group: group,
          lane: lane,
          payload: payload,
          createdAt: createdAt ?? clock,
        );

    Future<List<String>> claimIds({
      String owner = 'u1',
      DateTime? now,
      JobLane? lane,
      int limit = 10,
    }) async => [
      for (final j in await store.claimReady(
        ownerId: owner,
        now: now ?? clock,
        lane: lane,
        limit: limit,
      ))
        j.id,
    ];

    Future<void> done(String id) async {
      final claimed = await store.claimReady(
        ownerId: 'u1',
        now: clock,
        limit: 100,
      );
      expect(claimed.map((j) => j.id), contains(id));
      await store.markDone(id, at: clock);
    }

    Matcher storeError(SyncStoreErrorKind kind) => throwsA(
      isA<SyncStoreError>().having((e) => e.kind, 'kind', kind),
    );

    setUp(() async {
      clock = DateTime.utc(2026, 12, 20, 12);
      store = await create();
    });

    tearDown(() async {
      await dispose?.call(store);
    });

    group('encolar', () {
      test('queda pendiente, sin intentos y con secuencia creciente', () async {
        final a = await store.enqueue(newJob('a'));
        final b = await store.enqueue(newJob('b'));

        expect(a.state, JobState.pending);
        expect(a.attempts, 0);
        expect(a.nextAttemptAt, isNull);
        expect(a.lastError, isNull);
        expect(a.result, isNull);
        expect(b.sequence, greaterThan(a.sequence));
      });

      test('el carril por defecto es el del tipo y se puede cambiar', () async {
        final report = await store.enqueue(newJob('r'));
        final photo = await store.enqueue(
          newJob('p', type: JobType.photo, dependsOn: ['r']),
        );
        final custom = await store.enqueue(
          newJob('c', type: JobType.product, lane: JobLane.photos),
        );

        expect(report.lane, JobLane.data);
        expect(photo.lane, JobLane.photos);
        expect(custom.lane, JobLane.photos);
      });

      test('guarda todos los campos que se le dieron', () async {
        final created = DateTime.utc(2026, 12, 19, 8, 30);
        await store.enqueue(newJob('r', group: 'g1', createdAt: created));
        final photo = await store.enqueue(
          newJob(
            'p',
            type: JobType.photo,
            owner: 'u1',
            dependsOn: ['r'],
            group: 'g1',
            payload: {
              'path': 'fotos/1.jpg',
              'bytes': 1234,
              'meta': {
                'tags': ['a', 'b'],
              },
            },
            createdAt: created,
          ),
        );

        final read = await store.get('p');
        expect(read, equals(photo));
        expect(read!.type, JobType.photo);
        expect(read.ownerId, 'u1');
        expect(read.dependsOn, ['r']);
        expect(read.group, 'g1');
        expect(read.createdAt, created);
        expect(read.payload, {
          'path': 'fotos/1.jpg',
          'bytes': 1234,
          'meta': {
            'tags': ['a', 'b'],
          },
        });
      });

      test('encolar dos veces el mismo id deja un solo trabajo', () async {
        final first = await store.enqueue(newJob('a', payload: {'v': 1}));
        final second = await store.enqueue(newJob('a', payload: {'v': 2}));

        expect(second, equals(first));
        expect(await store.list(), hasLength(1));
        expect((await store.get('a'))!.payload, {'v': 1});
      });

      test('el orden lo da la secuencia, no la hora de creación', () async {
        final late = DateTime.utc(2026, 12, 20, 18);
        final early = DateTime.utc(2026, 12, 20, 6);
        await store.enqueue(newJob('a', createdAt: late));
        await store.enqueue(newJob('b', createdAt: early));

        expect((await store.list()).map((j) => j.id), ['a', 'b']);
        expect(await claimIds(), ['a', 'b']);
      });

      test('un lote entra en una sola escritura y en orden', () async {
        final jobs = await store.enqueueAll([
          newJob('r'),
          newJob('p1', type: JobType.photo, dependsOn: ['r']),
          newJob('p2', type: JobType.photo, dependsOn: ['r']),
        ]);

        expect(jobs.map((j) => j.id), ['r', 'p1', 'p2']);
        expect(jobs[0].sequence, lessThan(jobs[1].sequence));
        expect(jobs[1].sequence, lessThan(jobs[2].sequence));
        expect(await store.list(), hasLength(3));
      });

      test('un lote con un error no encola nada', () async {
        await expectLater(
          store.enqueueAll([
            newJob('a'),
            newJob('b', dependsOn: ['no-existe']),
          ]),
          storeError(SyncStoreErrorKind.unknownDependency),
        );

        expect(await store.list(), isEmpty);
      });

      test('un lote con un id repetido o ya encolado no duplica', () async {
        await store.enqueue(newJob('a'));
        final jobs = await store.enqueueAll([
          newJob('a'),
          newJob('b'),
          newJob('b'),
        ]);

        expect(jobs.map((j) => j.id), ['a', 'b', 'b']);
        expect((await store.list()).map((j) => j.id), ['a', 'b']);
      });

      test('rechaza una dependencia que no existe', () async {
        await expectLater(
          store.enqueue(newJob('a', dependsOn: ['no-existe'])),
          storeError(SyncStoreErrorKind.unknownDependency),
        );
      });

      test('rechaza una dependencia que viene después en el lote', () async {
        await expectLater(
          store.enqueueAll([
            newJob('a', dependsOn: ['b']),
            newJob('b'),
          ]),
          storeError(SyncStoreErrorKind.unknownDependency),
        );
        expect(await store.list(), isEmpty);
      });

      test('rechaza depender de sí mismo y repetir una dependencia', () async {
        await store.enqueue(newJob('x'));

        await expectLater(
          store.enqueue(newJob('a', dependsOn: ['a'])),
          storeError(SyncStoreErrorKind.invalidJob),
        );
        await expectLater(
          store.enqueue(newJob('b', dependsOn: ['x', 'x'])),
          storeError(SyncStoreErrorKind.invalidJob),
        );
      });

      test('rechaza un id o un dueño vacíos', () async {
        await expectLater(
          store.enqueue(newJob('')),
          storeError(SyncStoreErrorKind.invalidJob),
        );
        await expectLater(
          store.enqueue(newJob('a', owner: '')),
          storeError(SyncStoreErrorKind.invalidJob),
        );
      });

      test('rechaza un payload que no es JSON', () async {
        await expectLater(
          store.enqueue(newJob('a', payload: {'when': DateTime.utc(2026)})),
          storeError(SyncStoreErrorKind.invalidJob),
        );
        expect(await store.list(), isEmpty);
      });

      test('no comparte memoria con quien lo encoló ni con quien lo lee', () async {
        final payload = <String, Object?>{
          'list': [1, 2],
        };
        await store.enqueue(newJob('a', payload: payload));

        (payload['list']! as List).add(3);
        final read = await store.get('a');
        (read!.payload['list']! as List).add(4);

        expect((await store.get('a'))!.payload, {
          'list': [1, 2],
        });
      });

      test('la secuencia no se reutiliza después de descartar', () async {
        final a = await store.enqueue(newJob('a'));
        await store.discard('a');
        final b = await store.enqueue(newJob('b'));

        expect(b.sequence, greaterThan(a.sequence));
      });
    });

    group('listar', () {
      test('filtra por estado, dueño, grupo y carril, en orden', () async {
        await store.enqueueAll([
          newJob('r1', group: 'g1'),
          newJob('p1', type: JobType.photo, dependsOn: ['r1'], group: 'g1'),
          newJob('r2', owner: 'u2', group: 'g2'),
          newJob('v1', type: JobType.visitEntry),
        ]);
        await store.claimReady(ownerId: 'u1', now: clock, limit: 1);

        ids(List<SyncJob> jobs) => jobs.map((j) => j.id).toList();
        expect(ids(await store.list()), ['r1', 'p1', 'r2', 'v1']);
        expect(ids(await store.list(ownerId: 'u2')), ['r2']);
        expect(ids(await store.list(group: 'g1')), ['r1', 'p1']);
        expect(ids(await store.list(lane: JobLane.photos)), ['p1']);
        expect(ids(await store.list(state: JobState.inFlight)), ['r1']);
        expect(
          ids(await store.list(ownerId: 'u1', state: JobState.pending)),
          ['p1', 'v1'],
        );
      });

      test('get devuelve null si no existe', () async {
        expect(await store.get('nada'), isNull);
      });
    });

    group('tomar trabajos listos', () {
      test('toma por secuencia hasta el límite y los pasa a en vuelo', () async {
        await store.enqueueAll([newJob('a'), newJob('b'), newJob('c')]);

        final claimed = await store.claimReady(
          ownerId: 'u1',
          now: at(5),
          limit: 2,
        );

        expect(claimed.map((j) => j.id), ['a', 'b']);
        expect(claimed.every((j) => j.state == JobState.inFlight), isTrue);
        expect(claimed.first.inFlightSince, at(5));
        expect((await store.get('c'))!.state, JobState.pending);
      });

      test('no vuelve a tomar lo que ya está en vuelo', () async {
        await store.enqueue(newJob('a'));
        await claimIds();

        expect(await claimIds(), isEmpty);
      });

      test('no toca los intentos', () async {
        await store.enqueue(newJob('a'));
        final claimed = await store.claimReady(ownerId: 'u1', now: clock);

        expect(claimed.single.attempts, 0);
      });

      test('solo toma los del dueño pedido', () async {
        await store.enqueueAll([newJob('a'), newJob('b', owner: 'u2')]);

        expect(await claimIds(owner: 'u2'), ['b']);
        expect((await store.get('a'))!.state, JobState.pending);
        expect(await claimIds(owner: 'nadie'), isEmpty);
      });

      test('con carril, solo toma ese carril', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p', type: JobType.photo),
        ]);

        expect(await claimIds(lane: JobLane.photos), ['p']);
        expect(await claimIds(lane: JobLane.data), ['r']);
      });

      test('espera a que sus dependencias estén hechas', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p', type: JobType.photo, dependsOn: ['r']),
        ]);

        expect(await claimIds(), ['r']);
        expect(await claimIds(), isEmpty);

        await store.markDone('r', at: clock);
        expect(await claimIds(), ['p']);
      });

      test('espera a todas sus dependencias, no a una', () async {
        await store.enqueueAll([
          newJob('p1', type: JobType.photo),
          newJob('p2', type: JobType.photo),
          newJob('r', dependsOn: ['p1', 'p2']),
        ]);
        await claimIds();
        await store.markDone('p1', at: clock);

        expect(await claimIds(), isEmpty);

        await store.markDone('p2', at: clock);
        expect(await claimIds(), ['r']);
      });

      test('un trabajo hermano inválido no frena a los demás', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p1', type: JobType.photo, dependsOn: ['r']),
          newJob('p2', type: JobType.photo, dependsOn: ['r']),
          newJob('n', type: JobType.product, dependsOn: ['r']),
        ]);
        await done('r');
        await claimIds(limit: 1);
        await store.markInvalid('p1', error: const JobError(code: 'x'));

        expect(await claimIds(), ['p2', 'n']);
      });

      test('un inválido deja esperando solo a los que dependen de él', () async {
        await store.enqueueAll([
          newJob('entry', type: JobType.visitEntry),
          newJob('exit', type: JobType.visitExit, dependsOn: ['entry']),
          newJob('other', type: JobType.visitEntry),
        ]);
        await claimIds(limit: 2);
        await store.markInvalid('entry', error: const JobError(code: 'x'));
        await store.markDone('other', at: clock);

        expect(await claimIds(), isEmpty);
        expect((await store.get('exit'))!.state, JobState.pending);
      });

      test('respeta la próxima espera', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        await store.markPending('a', nextAttemptAt: at(15));

        expect(await claimIds(now: at(14)), isEmpty);
        expect(await claimIds(now: at(15)), ['a']);
      });

      test('salta al que espera y toma al siguiente que está listo', () async {
        await store.enqueueAll([newJob('a'), newJob('b')]);
        await claimIds(limit: 1);
        await store.markPending('a', nextAttemptAt: at(60));

        expect(await claimIds(), ['b']);
      });

      group('ignorando las esperas', () {
        Future<List<String>> claimIgnoring({
          String owner = 'u1',
          DateTime? now,
          Set<String> except = const {},
          int limit = 10,
        }) async => [
          for (final j in await store.claimReady(
            ownerId: owner,
            now: now ?? clock,
            limit: limit,
            ignoreWaits: true,
            exceptIds: except,
          ))
            j.id,
        ];

        test('toma al que espera su próximo intento', () async {
          await store.enqueue(newJob('a'));
          await claimIds();
          await store.markPending('a', nextAttemptAt: at(300));

          expect(await claimIds(now: at(1)), isEmpty);
          expect(await claimIgnoring(now: at(1)), ['a']);
          expect((await store.get('a'))!.state, JobState.inFlight);
        });

        test('no cambia los intentos ni el error del que toma', () async {
          await store.enqueue(newJob('a'));
          await claimIds();
          await store.markPending(
            'a',
            nextAttemptAt: at(300),
            error: const JobError(code: 'http_503'),
          );

          final claimed = await store.claimReady(
            ownerId: 'u1',
            now: at(1),
            ignoreWaits: true,
          );

          expect(claimed.single.attempts, 1);
          expect(claimed.single.lastError, const JobError(code: 'http_503'));
        });

        test('sigue pidiendo el dueño, las dependencias y el carril', () async {
          await store.enqueueAll([
            newJob('r'),
            newJob('p', type: JobType.photo, dependsOn: ['r']),
            newJob('x', owner: 'u2'),
          ]);
          await claimIds(limit: 1);
          await store.markPending('r', nextAttemptAt: at(300));

          // La foto sigue esperando a su reporte; lo de otro dueño, a su dueño.
          expect(await claimIgnoring(now: at(1), limit: 1), ['r']);
          expect(await claimIgnoring(now: at(1)), isEmpty);
          expect(await claimIgnoring(owner: 'u2', now: at(1)), ['x']);
        });

        test('no toma un inválido ni un hecho', () async {
          await store.enqueueAll([newJob('a'), newJob('b')]);
          await claimIds();
          await store.markInvalid('a', error: const JobError(code: 'x'));
          await store.markDone('b', at: clock);

          expect(await claimIgnoring(), isEmpty);
        });

        test('deja afuera lo de exceptIds', () async {
          await store.enqueueAll([newJob('a'), newJob('b')]);
          await claimIds();
          await store.markPending('a', nextAttemptAt: at(300));
          await store.markPending('b', nextAttemptAt: at(300));

          expect(await claimIgnoring(now: at(1), except: {'a'}), ['b']);
          expect((await store.get('a'))!.state, JobState.pending);
        });

        test('sin la bandera, la espera se respeta como siempre', () async {
          await store.enqueue(newJob('a'));
          await claimIds();
          await store.markPending('a', nextAttemptAt: at(300));

          expect(await claimIds(now: at(299)), isEmpty);
        });
      });
    });

    group('resolver un trabajo en vuelo', () {
      test('hecho: guarda la hora y el resultado, y limpia lo demás', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        await store.markPending('a', nextAttemptAt: at(1));
        await claimIds(now: at(1));

        final job = await store.markDone(
          'a',
          at: at(2),
          result: {'reportId': 'srv-1'},
        );

        expect(job.state, JobState.done);
        expect(job.finishedAt, at(2));
        expect(job.result, {'reportId': 'srv-1'});
        expect(job.inFlightSince, isNull);
        expect(job.nextAttemptAt, isNull);
        expect(job.lastError, isNull);
        expect(await store.get('a'), equals(job));
      });

      test('pendiente: suma un intento, guarda la espera y el error', () async {
        await store.enqueue(newJob('a'));
        await claimIds();

        final job = await store.markPending(
          'a',
          nextAttemptAt: at(15),
          error: const JobError(code: 'net', message: 'sin red'),
        );

        expect(job.state, JobState.pending);
        expect(job.attempts, 1);
        expect(job.nextAttemptAt, at(15));
        expect(job.lastError, const JobError(code: 'net', message: 'sin red'));
        expect(job.inFlightSince, isNull);
      });

      test('pendiente sin contar intento (sin sesión, 429)', () async {
        await store.enqueue(newJob('a'));
        await claimIds();

        final job = await store.markPending('a', countAttempt: false);

        expect(job.attempts, 0);
        expect(job.nextAttemptAt, isNull);
        expect(job.state, JobState.pending);
      });

      test('pendiente sin espera borra la espera anterior', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        await store.markPending('a', nextAttemptAt: at(60));
        await claimIds(now: at(60));

        final job = await store.markPending('a');

        expect(job.nextAttemptAt, isNull);
        expect(job.attempts, 2);
      });

      test('inválido: guarda el error y no sale más', () async {
        await store.enqueue(newJob('a'));
        await claimIds();

        final job = await store.markInvalid(
          'a',
          error: const JobError(code: 'plazo_vencido', message: 'Vencido'),
        );

        expect(job.state, JobState.invalid);
        expect(job.lastError?.code, 'plazo_vencido');
        expect(job.inFlightSince, isNull);
        expect(await claimIds(now: at(1000)), isEmpty);
      });

      test('solo se resuelve lo que está en vuelo', () async {
        await store.enqueue(newJob('a'));

        await expectLater(
          store.markDone('a', at: clock),
          storeError(SyncStoreErrorKind.invalidTransition),
        );
        await expectLater(
          store.markPending('a'),
          storeError(SyncStoreErrorKind.invalidTransition),
        );
        await expectLater(
          store.markInvalid('a', error: const JobError(code: 'x')),
          storeError(SyncStoreErrorKind.invalidTransition),
        );
        expect((await store.get('a'))!.state, JobState.pending);
      });

      test('un trabajo que no existe es un error', () async {
        await expectLater(
          store.markDone('nada', at: clock),
          storeError(SyncStoreErrorKind.notFound),
        );
        await expectLater(
          store.requeue('nada'),
          storeError(SyncStoreErrorKind.notFound),
        );
      });
    });

    group('reintentar a pedido del usuario', () {
      test('un inválido vuelve a pendiente, sin error ni intentos', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        await store.markPending('a', nextAttemptAt: at(1));
        await claimIds(now: at(1));
        await store.markInvalid('a', error: const JobError(code: 'x'));

        final job = await store.requeue('a');

        expect(job.state, JobState.pending);
        expect(job.attempts, 0);
        expect(job.lastError, isNull);
        expect(job.nextAttemptAt, isNull);
        expect(await claimIds(), ['a']);
      });

      test('solo un inválido se reintenta', () async {
        await store.enqueue(newJob('a'));

        await expectLater(
          store.requeue('a'),
          storeError(SyncStoreErrorKind.invalidTransition),
        );
      });
    });

    group('descartar', () {
      test('borra el trabajo y todo lo que depende de él', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p', type: JobType.photo, dependsOn: ['r']),
          newJob('n', type: JobType.product, dependsOn: ['r']),
          newJob('deep', type: JobType.product, dependsOn: ['n']),
          newJob('other'),
        ]);

        final removed = await store.discard('r');

        expect(removed, ['r', 'p', 'n', 'deep']);
        expect((await store.list()).map((j) => j.id), ['other']);
      });

      test('descartar un dependiente no toca lo que él espera', () async {
        await store.enqueueAll([
          newJob('entry', type: JobType.visitEntry),
          newJob('exit', type: JobType.visitExit, dependsOn: ['entry']),
        ]);

        expect(await store.discard('exit'), ['exit']);
        expect((await store.list()).map((j) => j.id), ['entry']);
      });

      test('si algo afectado está en vuelo, no borra nada', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p', type: JobType.photo, dependsOn: ['r']),
        ]);
        await done('r');
        await claimIds(); // p queda en vuelo

        await expectLater(
          store.discard('r'),
          storeError(SyncStoreErrorKind.invalidTransition),
        );
        expect(await store.list(), hasLength(2));
      });

      test('un id que no existe devuelve una lista vacía', () async {
        await store.enqueue(newJob('a'));

        expect(await store.discard('nada'), isEmpty);
        expect(await store.list(), hasLength(1));
      });
    });

    group('rescatar lo que quedó en vuelo', () {
      test('sin antigüedad rescata todo, sin sumar intentos', () async {
        await store.enqueueAll([newJob('a'), newJob('b'), newJob('c')]);
        await claimIds(limit: 2);

        final count = await store.recoverInFlight(now: at(1));

        expect(count, 2);
        final jobs = await store.list();
        expect(jobs.every((j) => j.state == JobState.pending), isTrue);
        expect(jobs.every((j) => j.attempts == 0), isTrue);
        expect(jobs.every((j) => j.inFlightSince == null), isTrue);
      });

      test('con antigüedad rescata solo lo que lleva más que eso', () async {
        await store.enqueueAll([newJob('old'), newJob('new')]);
        await store.claimReady(ownerId: 'u1', now: at(0), limit: 1);
        await store.claimReady(ownerId: 'u1', now: at(590), limit: 1);

        final count = await store.recoverInFlight(
          now: at(700),
          olderThan: const Duration(minutes: 10),
        );

        expect(count, 1);
        expect((await store.get('old'))!.state, JobState.pending);
        expect((await store.get('new'))!.state, JobState.inFlight);
      });

      test('lo rescatado vuelve a poder salir', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        await store.recoverInFlight(now: at(1));

        expect(await claimIds(), ['a']);
      });
    });

    group('purgar lo hecho', () {
      test('borra lo hecho antes del corte y deja lo demás', () async {
        await store.enqueueAll([
          newJob('old'),
          newJob('recent'),
          newJob('pending'),
          newJob('invalid'),
        ]);
        await claimIds(limit: 4);
        await store.markDone('old', at: at(0));
        await store.markDone('recent', at: at(100));
        await store.markInvalid('invalid', error: const JobError(code: 'x'));
        await store.recoverInFlight(now: at(101));

        final purged = await store.purgeDone(before: at(50));

        expect(purged, 1);
        expect(
          (await store.list()).map((j) => j.id),
          ['recent', 'pending', 'invalid'],
        );
      });

      test('no purga lo hecho que otro todavía espera', () async {
        await store.enqueueAll([
          newJob('r'),
          newJob('p', type: JobType.photo, dependsOn: ['r']),
        ]);
        await done('r');

        expect(await store.purgeDone(before: at(1000)), 0);
        expect(await store.get('r'), isNotNull);

        await claimIds();
        await store.markDone('p', at: at(10));

        expect(await store.purgeDone(before: at(1000)), 2);
        expect(await store.list(), isEmpty);
      });

      test('no purga los que quien llama pide conservar', () async {
        await store.enqueueAll([newJob('a'), newJob('b')]);
        await claimIds(limit: 2);
        await store.markDone('a', at: at(0));
        await store.markDone('b', at: at(0));

        expect(await store.purgeDone(before: at(50), keep: {'a'}), 1);
        expect((await store.list()).map((j) => j.id), ['a']);

        expect(await store.purgeDone(before: at(50)), 1);
        expect(await store.list(), isEmpty);
      });

      test('la secuencia no se reutiliza después de purgar', () async {
        await store.enqueue(newJob('a'));
        await claimIds();
        final finished = await store.markDone('a', at: at(0));
        await store.purgeDone(before: at(10));

        final next = await store.enqueue(newJob('b'));

        expect(next.sequence, greaterThan(finished.sequence));
      });
    });

    group('acortar las esperas (reloj retrocedido)', () {
      Future<void> waiting(String id, DateTime until) async {
        await claimIds(limit: 100);
        await store.markPending(
          id,
          nextAttemptAt: until,
          error: const JobError(code: 'net'),
        );
      }

      test('acorta la espera que pasa del tope y deja lo demás igual', () async {
        await store.enqueueAll([newJob('far'), newJob('near'), newJob('none')]);
        await claimIds(limit: 100);
        await store.markPending('far', nextAttemptAt: at(2 * 86400));
        await store.markPending('near', nextAttemptAt: at(120));
        await store.markPending('none');

        final count = await store.clampWaits(
          now: at(0),
          atMost: const Duration(minutes: 5),
        );

        expect(count, 1);
        expect((await store.get('far'))!.nextAttemptAt, at(300));
        expect((await store.get('near'))!.nextAttemptAt, at(120));
        expect((await store.get('none'))!.nextAttemptAt, isNull);
      });

      test('una espera justo en el tope no se toca', () async {
        await store.enqueue(newJob('a'));
        await waiting('a', at(300));

        final count = await store.clampWaits(
          now: at(0),
          atMost: const Duration(minutes: 5),
        );

        expect(count, 0);
        expect((await store.get('a'))!.nextAttemptAt, at(300));
      });

      test('no cambia el estado, los intentos ni el error', () async {
        await store.enqueue(newJob('a'));
        await waiting('a', at(10 * 86400));
        final before = (await store.get('a'))!;

        await store.clampWaits(now: at(0), atMost: const Duration(minutes: 5));
        final after = (await store.get('a'))!;

        expect(after.state, JobState.pending);
        expect(after.attempts, before.attempts);
        expect(after.lastError, before.lastError);
        expect(after.sequence, before.sequence);
        expect(after.nextAttemptAt, at(300));
      });

      test('el trabajo acortado vuelve a poder salir al vencer el tope', () async {
        await store.enqueue(newJob('a'));
        await waiting('a', at(10 * 86400));
        await store.clampWaits(now: at(0), atMost: const Duration(minutes: 5));

        expect(await claimIds(now: at(299)), isEmpty);
        expect(await claimIds(now: at(300)), ['a']);
      });

      test('acorta también las de otro dueño', () async {
        await store.enqueue(newJob('a', owner: 'u2'));
        await claimIds(owner: 'u2');
        await store.markPending('a', nextAttemptAt: at(86400));

        final count = await store.clampWaits(
          now: at(0),
          atMost: const Duration(minutes: 5),
        );

        expect(count, 1);
        expect((await store.get('a'))!.nextAttemptAt, at(300));
      });

      test('sin trabajos con espera no hace nada', () async {
        await store.enqueueAll([newJob('a'), newJob('b')]);
        await claimIds(limit: 1);

        final count = await store.clampWaits(
          now: at(0),
          atMost: const Duration(minutes: 5),
        );

        expect(count, 0);
        expect(await store.list(), hasLength(2));
      });
    });

    if (reopen != null) {
      group('persistencia', () {
        test('todo sobrevive a reabrir el almacén', () async {
          await store.enqueueAll([
            newJob('r', group: 'g', payload: {'k': 'v'}),
            newJob('p', type: JobType.photo, dependsOn: ['r'], group: 'g'),
            newJob('x', owner: 'u2'),
          ]);
          await done('r');
          final before = await store.list();

          store = await reopen(store);

          expect(await store.list(), equals(before));
          expect(await store.get('r'), equals(before.first));
        });

        test('la secuencia sigue creciendo después de reabrir', () async {
          final a = await store.enqueue(newJob('a'));
          final b = await store.enqueue(newJob('b'));
          await store.discard('b');

          store = await reopen(store);
          final c = await store.enqueue(newJob('c'));

          expect(c.sequence, greaterThan(b.sequence));
          expect(c.sequence, greaterThan(a.sequence));
        });

        test('lo que estaba en vuelo se puede rescatar al arrancar', () async {
          await store.enqueueAll([newJob('a'), newJob('b')]);
          await claimIds(limit: 1);

          store = await reopen(store);
          final count = await store.recoverInFlight(now: at(5));

          expect(count, 1);
          expect(await claimIds(), ['a', 'b']);
        });

        test('una espera acortada sigue acortada después de reabrir', () async {
          await store.enqueue(newJob('a'));
          await claimIds();
          await store.markPending('a', nextAttemptAt: at(86400));
          await store.clampWaits(
            now: at(0),
            atMost: const Duration(minutes: 5),
          );

          store = await reopen(store);

          expect((await store.get('a'))!.nextAttemptAt, at(300));
        });

        test('los intentos, la espera y el error se conservan', () async {
          await store.enqueue(newJob('a'));
          await claimIds();
          await store.markPending(
            'a',
            nextAttemptAt: at(30),
            error: const JobError(code: 'net', message: 'sin red'),
          );

          store = await reopen(store);
          final job = (await store.get('a'))!;

          expect(job.attempts, 1);
          expect(job.nextAttemptAt, at(30));
          expect(job.lastError, const JobError(code: 'net', message: 'sin red'));
        });
      });
    }
  });
}
