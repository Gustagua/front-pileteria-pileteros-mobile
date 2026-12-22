// test/infra/sync/jobs/visita_job_enqueuer_test.dart
//
// SYNC-24 (mobile#34): la entrada y la salida de una visita se encolan en el
// motor nuevo y salen por su transporte. Cubre D-17 (la entrada hecha sin señal
// conserva su identificador y su hora), D-18 (la salida espera a su entrada) y
// D-29 (una visita nunca se abandona por errores).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/infra/sync/adapters/supabase_job_transport.dart';
import 'package:gpg/infra/sync/jobs/visita_job_enqueuer.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _user = 'piletero-1';
const _visita = 'visita-aaaa';
const _hotel = 'hotel-1';

class _Calls {
  final List<({String function, Map<String, Object?> params})> list = [];

  Iterable<String> get tipos => list.map((c) => '${c.params['p_tipo']}');
}

/// Un almacén cuyo disco falla al guardar. `InMemoryJobStore` es `final`: se
/// implementa la interfaz y no se usa nada más que lo que se declara.
final class _ThrowingStore implements JobStore {
  @override
  Future<SyncJob> enqueue(NewJob job) => throw StateError('disco lleno');

  @override
  Future<SyncJob?> get(String id) => throw StateError('disco ilegible');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingLogger extends NullLogger {
  final List<String> errors = [];

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => errors.add('${ctx?['event']}');
}

void main() {
  late InMemoryJobStore store;
  late _RecordingLogger logger;
  // Hora local de la pantalla, con zona distinta de UTC si la máquina la tiene.
  final horaEntrada = DateTime.utc(2026, 12, 21, 13, 5);
  final horaSalida = DateTime.utc(2026, 12, 21, 15, 40);

  VisitaJobEnqueuer build({
    JobStore? Function()? jobStore,
    Future<bool> Function()? isOffline,
  }) => VisitaJobEnqueuer(
    jobStore: jobStore ?? () => store,
    isOffline: isOffline,
    logger: logger,
  );

  Future<Result<bool, Failure>> entrada(
    VisitaJobEnqueuer e, {
    String visita = _visita,
  }) => e.enqueueEntry(
    visitaId: visita,
    ownerId: _user,
    cuentaId: _hotel,
    timestamp: horaEntrada,
  );

  Future<Result<bool, Failure>> salida(
    VisitaJobEnqueuer e, {
    String visita = _visita,
  }) => e.enqueueExit(
    visitaId: visita,
    ownerId: _user,
    cuentaId: _hotel,
    timestamp: horaSalida,
  );

  setUp(() {
    store = InMemoryJobStore();
    logger = _RecordingLogger();
  });

  group('encolado', () {
    test(
      'la entrada es un trabajo de visita con los parámetros de la RPC',
      () async {
        final result = await entrada(build());

        expect(result.isSuccess, isTrue);
        final job = (await store.list()).single;
        expect(job.id, visitEntryJobId(_visita));
        expect(job.type, JobType.visitEntry);
        expect(job.lane, JobLane.data);
        expect(job.ownerId, _user);
        expect(job.group, _visita);
        expect(job.state, JobState.pending);
        expect(job.dependsOn, isEmpty);
        expect(job.payload, {
          'p_visita_id': _visita,
          'p_cuenta_id': _hotel,
          'p_timestamp': '2026-12-21T13:05:00.000Z',
          'p_registrado_offline': false,
        });
      },
    );

    test(
      'D-17: la hora y el identificador son los que registró la pantalla',
      () async {
        await entrada(build());

        final job = (await store.list()).single;
        expect(job.payload['p_visita_id'], _visita);
        expect(
          DateTime.parse(job.payload['p_timestamp']! as String),
          horaEntrada,
        );
      },
    );

    test(
      'la hora viaja con zona (UTC), también si la pantalla la dio local',
      () async {
        await build().enqueueEntry(
          visitaId: _visita,
          ownerId: _user,
          cuentaId: _hotel,
          timestamp: DateTime(2026, 12, 21, 10, 5),
        );

        final stamp =
            (await store.list()).single.payload['p_timestamp']! as String;
        expect(stamp, endsWith('Z'));
        expect(
          DateTime.parse(stamp).isAtSameMomentAs(DateTime(2026, 12, 21, 10, 5)),
          isTrue,
        );
      },
    );

    test('la ubicación viaja solo si hay', () async {
      await build().enqueueEntry(
        visitaId: _visita,
        ownerId: _user,
        cuentaId: _hotel,
        timestamp: horaEntrada,
        latitud: -34.6,
        longitud: -58.4,
      );

      final payload = (await store.list()).single.payload;
      expect(payload['p_latitud'], -34.6);
      expect(payload['p_longitud'], -58.4);
    });

    test('sin red al encolar: marca «registrado sin conexión»', () async {
      final result = await entrada(build(isOffline: () async => true));

      expect(result.value, isTrue);
      expect(
        (await store.list()).single.payload['p_registrado_offline'],
        isTrue,
      );
    });

    test(
      'si no se puede saber si hay red, manda false y encola igual',
      () async {
        final result = await entrada(
          build(isOffline: () async => throw StateError('plugin')),
        );

        expect(result.value, isFalse);
        expect(
          (await store.list()).single.payload['p_registrado_offline'],
          isFalse,
        );
      },
    );

    test(
      'la salida espera a su entrada mientras siga en el almacén (D-18)',
      () async {
        final e = build();
        await entrada(e);
        await salida(e);

        final jobs = await store.list();
        final exit = jobs.singleWhere((j) => j.type == JobType.visitExit);
        expect(exit.id, visitExitJobId(_visita));
        expect(exit.dependsOn, [visitEntryJobId(_visita)]);
        expect(exit.group, _visita);
        expect(exit.payload['p_visita_id'], _visita);
      },
    );

    test('sin la entrada en el almacén (ya salió y se purgó), la salida no '
        'espera a nadie', () async {
      await salida(build());

      final exit = (await store.list()).single;
      expect(exit.dependsOn, isEmpty);
    });

    test('doble toque: encolar dos veces la misma entrada deja un solo '
        'trabajo', () async {
      final e = build();

      await Future.wait([entrada(e), entrada(e)]);

      expect(await store.list(), hasLength(1));
    });

    test('doble toque en la salida: un solo trabajo', () async {
      final e = build();
      await entrada(e);

      await Future.wait([salida(e), salida(e)]);

      expect(
        (await store.list()).where((j) => j.type == JobType.visitExit),
        hasLength(1),
      );
    });

    test('dos visitas distintas son trabajos distintos', () async {
      final e = build();
      await entrada(e);
      await entrada(e, visita: 'visita-bbbb');

      expect(await store.list(), hasLength(2));
    });
  });

  group('si no se puede guardar, no se pierde en silencio', () {
    test(
      'sin almacén (el motor no arrancó): la entrada falla con un aviso',
      () async {
        final result = await entrada(build(jobStore: () => null));

        expect(result.isFailure, isTrue);
        expect(result.error.message, visitEntryNotSavedMessage);
        expect(logger.errors, ['visit_entry_enqueue_no_store']);
      },
    );

    test('sin almacén: la salida falla con su aviso', () async {
      final result = await salida(build(jobStore: () => null));

      expect(result.isFailure, isTrue);
      expect(result.error.message, visitExitNotSavedMessage);
      expect(logger.errors, ['visit_exit_enqueue_no_store']);
    });

    test('el almacén falla: devuelve la falla y no lanza', () async {
      final e = build(jobStore: _ThrowingStore.new);

      final inResult = await entrada(e);
      final outResult = await salida(e);

      expect(inResult.isFailure, isTrue);
      expect(outResult.isFailure, isTrue);
      expect(inResult.error.message, visitEntryNotSavedMessage);
      expect(outResult.error.message, visitExitNotSavedMessage);
      expect(
        logger.errors,
        containsAll([
          'visit_entry_enqueue_failed',
          'visit_exit_enqueue_failed',
        ]),
      );
    });

    test('los avisos dicen qué pasa y qué hacer', () {
      for (final text in [
        visitEntryNotSavedMessage,
        visitExitNotSavedMessage,
      ]) {
        expect(text, contains('No pudimos guardar'));
        expect(text, contains('volvé a abrir la app'));
      }
    });
  });

  group('consultas de lo que falta confirmar', () {
    test('entrada pendiente: sin confirmar; hecha: confirmada', () async {
      final e = build();
      expect(await e.hasUnconfirmedEntry(_visita), isFalse);

      await entrada(e);
      expect(await e.hasUnconfirmedEntry(_visita), isTrue);

      await store.claimReady(ownerId: _user, now: horaEntrada);
      await store.markDone(visitEntryJobId(_visita), at: horaEntrada);
      expect(await e.hasUnconfirmedEntry(_visita), isFalse);
    });

    test('una entrada rechazada sigue sin confirmar', () async {
      final e = build();
      await entrada(e);
      await store.claimReady(ownerId: _user, now: horaEntrada);
      await store.markInvalid(
        visitEntryJobId(_visita),
        error: const JobError(code: 'hotel_no_asignado'),
      );

      expect(await e.hasUnconfirmedEntry(_visita), isTrue);
    });

    test('la salida se mira aparte de la entrada', () async {
      final e = build();
      await entrada(e);

      expect(await e.hasUnconfirmedExit(_visita), isFalse);
      await salida(e);
      expect(await e.hasUnconfirmedExit(_visita), isTrue);
    });

    test('sin almacén o con el almacén ilegible dice que no', () async {
      expect(
        await build(jobStore: () => null).hasUnconfirmedEntry(_visita),
        isFalse,
      );
      expect(
        await build(jobStore: _ThrowingStore.new).hasUnconfirmedExit(_visita),
        isFalse,
      );
    });
  });

  group('de punta a punta con el motor y el transporte reales', () {
    late FakeClock clock;
    late FakeSession session;
    late SyncEngine engine;
    late _Calls calls;
    late Future<Object?> Function(Map<String, Object?> params) respond;

    Map<String, Object?> ok(Map<String, Object?> params) => {
      'estado': 'registrado',
      'ya_estaba': false,
      'ingreso_id': 'ing-${params['p_tipo']}',
    };

    setUp(() {
      clock = FakeClock();
      session = FakeSession(_user);
      calls = _Calls();
      respond = (params) async => ok(params);
      engine = SyncEngine(
        store: store,
        transport: SupabaseJobTransport(
          invoke: (schema, function, params) {
            expect(schema, 'pileteria');
            calls.list.add((function: function, params: params));
            return respond(params);
          },
          session: session,
          lookup: store.get,
        ),
        session: session,
        clock: clock,
      );
    });

    tearDown(() async {
      await engine.dispose();
      session.dispose();
    });

    Future<void> pasar(Duration d) async {
      clock.advance(d);
      await Future<void>.delayed(Duration.zero);
      await engine.settled;
    }

    test('sale por registrar_ingreso con el identificador y la hora de la '
        'pantalla', () async {
      await entrada(build());

      await engine.syncNow();

      expect((await store.list()).single.state, JobState.done);
      expect(calls.list.single.function, 'registrar_ingreso');
      expect(calls.list.single.params, {
        'p_visita_id': _visita,
        'p_cuenta_id': _hotel,
        'p_timestamp': '2026-12-21T13:05:00.000Z',
        'p_registrado_offline': false,
        'p_tipo': 'entrada',
      });
    });

    test('entrada y salida hechas sin señal: salen juntas, en orden y con el '
        'mismo identificador (D-17, D-18)', () async {
      final e = build(isOffline: () async => true);
      await entrada(e);
      await salida(e);
      respond = (params) async => throw const SocketException('sin señal');
      await engine.syncNow();
      expect(calls.tipos, ['entrada']);

      respond = (params) async => ok(params);
      await pasar(const Duration(minutes: 6));

      expect(calls.tipos, ['entrada', 'entrada', 'salida']);
      expect(calls.list.map((c) => c.params['p_visita_id']).toSet(), {_visita});
      expect(calls.list.last.params['p_timestamp'], '2026-12-21T15:40:00.000Z');
      expect(
        (await store.list()).every((j) => j.state == JobState.done),
        isTrue,
      );
    });

    test(
      'la salida no sale mientras su entrada esté pendiente de reintento',
      () async {
        final e = build();
        await entrada(e);
        await salida(e);
        respond = (params) async => throw const SocketException('sin señal');

        await engine.syncNow();
        await pasar(const Duration(seconds: 20));

        expect(calls.tipos.toSet(), {'entrada'});
      },
    );

    test(
      'D-29: tras 7 errores de red sigue pendiente y no se abandona',
      () async {
        var attempts = 0;
        respond = (params) async {
          attempts++;
          if (attempts <= 7) throw const SocketException('sin señal');
          return ok(params);
        };
        await entrada(build());

        await engine.syncNow();
        for (var i = 0; i < 12 && attempts <= 7; i++) {
          await pasar(const Duration(minutes: 6));
        }

        expect(attempts, 8);
        expect((await store.list()).single.state, JobState.done);
      },
    );

    test('D-29: un error del servidor que no es de red (conflicto de '
        'serialización) tampoco la abandona', () async {
      var attempts = 0;
      respond = (params) async {
        attempts++;
        if (attempts <= 6) {
          throw const PostgrestException(
            message: 'could not serialize',
            code: '40001',
          );
        }
        return ok(params);
      };
      await entrada(build());

      await engine.syncNow();
      for (var i = 0; i < 12 && attempts <= 6; i++) {
        await pasar(const Duration(minutes: 6));
      }

      expect((await store.list()).single.state, JobState.done);
    });

    test('«entrada pendiente» del servidor se reintenta; no se pierde la '
        'salida', () async {
      // Entrada ya purgada del almacén (la salida no espera a nadie) pero el
      // servidor todavía no la tiene.
      var attempts = 0;
      respond = (params) async {
        attempts++;
        if (attempts < 3) {
          throw const PostgrestException(
            message: 'entrada_pendiente',
            code: 'PT409',
          );
        }
        return ok(params);
      };
      await salida(build());

      await engine.syncNow();
      for (var i = 0; i < 6 && attempts < 3; i++) {
        await pasar(const Duration(minutes: 6));
      }

      expect((await store.list()).single.state, JobState.done);
    });

    test(
      'un hotel no asignado queda inválido y visible, sin reintentar',
      () async {
        respond = (params) async => throw const PostgrestException(
          message: 'hotel_no_asignado',
          code: 'PT422',
          hint: 'Este hotel no está asignado a tu usuario.',
        );
        final e = build();
        await entrada(e);
        await salida(e);

        await engine.syncNow();
        await pasar(const Duration(minutes: 30));

        final jobs = await store.list();
        final entry = jobs.singleWhere((j) => j.type == JobType.visitEntry);
        final exit = jobs.singleWhere((j) => j.type == JobType.visitExit);
        expect(entry.state, JobState.invalid);
        expect(entry.lastError?.code, 'hotel_no_asignado');
        expect(exit.state, JobState.pending);
        expect(calls.list, hasLength(1));
      },
    );

    test(
      '«ya estaba» del servidor cuenta como hecho (respuesta perdida)',
      () async {
        respond = (params) async => {
          'estado': 'ya_estaba',
          'ya_estaba': true,
          'ingreso_id': 'ing-1',
        };
        await entrada(build());

        await engine.syncNow();

        expect((await store.list()).single.state, JobState.done);
      },
    );

    test('otro usuario no envía la visita de este', () async {
      await entrada(build());
      session.setUser('piletero-2');

      await engine.syncNow();

      expect(calls.list, isEmpty);
      expect((await store.list()).single.state, JobState.pending);
    });
  });
}
