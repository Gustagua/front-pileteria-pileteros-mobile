// test/infra/sync/adapters/supabase_job_transport_test.dart
//
// SYNC-22 (mobile#63): el transporte de comandos. Qué RPC llama cada tipo y
// con qué parámetros, que toda llamada tenga tiempo máximo (T-11, D-14) y que
// un «duplicado» solo sea éxito si el servidor lo confirma (D-10).

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/infra/sync/adapters/rpc_failure_classifier.dart';
import 'package:gpg/infra/sync/adapters/supabase_job_transport.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

class _Call {
  _Call(this.schema, this.function, this.params);

  final String schema;
  final String function;
  final Map<String, Object?> params;
}

SyncJob _job(
  JobType type, {
  String id = 'job-1',
  Map<String, Object?> payload = const {},
  JobState state = JobState.pending,
  Map<String, Object?>? result,
}) => SyncJob(
  id: id,
  type: type,
  lane: type.defaultLane,
  ownerId: 'u1',
  sequence: 1,
  createdAt: DateTime.utc(2026, 12, 20),
  payload: payload,
  state: state,
  result: result,
);

void main() {
  late List<_Call> calls;
  late FakeSession session;
  late Future<Object?> Function(_Call call) respond;
  late Map<String, SyncJob> store;

  SupabaseJobTransport build({
    Duration timeout = const Duration(seconds: 5),
    bool withLookup = true,
    void Function(PostgrestException)? onPermissionDenied,
  }) => SupabaseJobTransport(
    invoke: (schema, function, params) {
      final call = _Call(schema, function, params);
      calls.add(call);
      return respond(call);
    },
    session: session,
    lookup: withLookup ? (id) async => store[id] : null,
    timeout: timeout,
    onPermissionDenied: onPermissionDenied,
  );

  setUp(() {
    calls = [];
    store = {};
    session = FakeSession('u1');
    respond = (_) async => {'reporte_id': 7, 'estado': 'registrado'};
  });

  tearDown(() => session.dispose());

  group('qué RPC llama cada tipo', () {
    test(
      'reporte: submit_reporte_v2, con el id del trabajo como clave',
      () async {
        final result = await build().send(
          _job(
            JobType.report,
            id: 'rep-1',
            payload: {'p_piscina_id': 4, 'p_estado': 'regular'},
          ),
        );

        expect(result, isA<JobDone>());
        expect(calls, hasLength(1));
        expect(calls.single.schema, 'pileteria');
        expect(calls.single.function, 'submit_reporte_v2');
        expect(calls.single.params, {
          'p_piscina_id': 4,
          'p_estado': 'regular',
          'p_client_local_id': 'rep-1',
        });
      },
    );

    test(
      'la clave de idempotencia es la del trabajo, aunque el payload traiga otra',
      () async {
        await build().send(
          _job(
            JobType.report,
            id: 'rep-1',
            payload: {'p_client_local_id': 'otra'},
          ),
        );

        expect(calls.single.params['p_client_local_id'], 'rep-1');
      },
    );

    test('entrada: registrar_ingreso con p_tipo = entrada', () async {
      respond = (_) async => {'ingreso_id': 'i1', 'estado': 'registrado'};

      await build().send(
        _job(JobType.visitEntry, payload: {'p_visita_id': 'v1'}),
      );

      expect(calls.single.function, 'registrar_ingreso');
      expect(calls.single.params, {'p_visita_id': 'v1', 'p_tipo': 'entrada'});
    });

    test('salida: registrar_ingreso con p_tipo = salida', () async {
      respond = (_) async => {'ingreso_id': 'i2', 'estado': 'registrado'};

      await build().send(
        _job(
          JobType.visitExit,
          payload: {'p_visita_id': 'v1', 'p_tipo': 'entrada'},
        ),
      );

      expect(calls.single.params['p_tipo'], 'salida');
    });

    test(
      'producto con el id del servidor ya conocido: lo manda tal cual',
      () async {
        respond = (_) async => {'success': true, 'idempotent': false};

        final result = await build().send(
          _job(
            JobType.product,
            id: 'prod-1',
            payload: {'p_reporte_id': 55, 'p_item_id': 3},
          ),
        );

        expect(result, isA<JobDone>());
        expect(calls.single.function, 'add_product_to_report');
        expect(calls.single.params, {
          'p_reporte_id': 55,
          'p_item_id': 3,
          'p_client_local_id': 'prod-1',
        });
      },
    );

    test('foto: no es de este transporte (la envía el subidor)', () {
      expect(
        () => build().send(_job(JobType.photo)),
        throwsA(isA<ArgumentError>()),
      );
      expect(calls, isEmpty);
    });
  });

  group('producto cuyo reporte estaba en la cola', () {
    final productJob = _job(
      JobType.product,
      id: 'prod-1',
      payload: {'reporteJobId': 'rep-1', 'p_item_id': 3},
    );

    test('toma el id del servidor del resultado del reporte', () async {
      store['rep-1'] = _job(
        JobType.report,
        id: 'rep-1',
        state: JobState.done,
        result: {'reporte_id': 91},
      );
      respond = (_) async => {'success': true, 'idempotent': false};

      final result = await build().send(productJob);

      expect(result, isA<JobDone>());
      expect(calls.single.params, {
        'p_reporte_id': 91,
        'p_item_id': 3,
        'p_client_local_id': 'prod-1',
      });
    });

    test('si el reporte no está hecho, no llama y reintenta', () async {
      store['rep-1'] = _job(JobType.report, id: 'rep-1');

      final result = await build().send(productJob);

      expect(result, isA<JobRetry>());
      expect((result as JobRetry).error.code, 'reporte_sin_id');
      expect(calls, isEmpty);
    });

    test(
      'si el reporte no existe en el almacén, no llama y reintenta',
      () async {
        final result = await build().send(productJob);

        expect((result as JobRetry).error.code, 'reporte_sin_id');
        expect(calls, isEmpty);
      },
    );

    test('si el reporte hecho no guardó su número, no llama', () async {
      store['rep-1'] = _job(
        JobType.report,
        id: 'rep-1',
        state: JobState.done,
        result: {},
      );

      final result = await build().send(productJob);

      expect((result as JobRetry).error.code, 'reporte_sin_id');
      expect(calls, isEmpty);
    });

    test('sin forma de leer el almacén, no llama', () async {
      final result = await build(withLookup: false).send(productJob);

      expect((result as JobRetry).error.code, 'reporte_sin_id');
      expect(calls, isEmpty);
    });

    test('un producto sin reporte alguno, no llama', () async {
      final result = await build().send(
        _job(JobType.product, payload: {'p_item_id': 3}),
      );

      expect((result as JobRetry).error.code, 'reporte_sin_id');
      expect(calls, isEmpty);
    });
  });

  group('tiempo máximo en toda llamada (T-11, D-14)', () {
    for (final type in const [
      JobType.report,
      JobType.product,
      JobType.visitEntry,
      JobType.visitExit,
    ]) {
      test(
        '${type.wireName}: una llamada colgada vuelve como red caída',
        () async {
          final never = Completer<Object?>();
          respond = (_) => never.future;

          final stopwatch = Stopwatch()..start();
          final result = await build(
            timeout: const Duration(milliseconds: 40),
          ).send(_job(type, payload: {'p_reporte_id': 1}));

          expect(result, isA<JobRetry>());
          expect((result as JobRetry).error.code, timeoutErrorCode);
          expect(result.networkDown, isTrue);
          expect(stopwatch.elapsed, lessThan(const Duration(seconds: 3)));
        },
      );
    }

    test('una llamada que responde a tiempo no se corta', () async {
      respond = (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return {'reporte_id': 7, 'estado': 'registrado'};
      };

      final result = await build(
        timeout: const Duration(seconds: 2),
      ).send(_job(JobType.report));

      expect(result, isA<JobDone>());
    });

    test('el tiempo máximo por defecto existe y es finito', () {
      expect(defaultRpcTimeout, greaterThan(Duration.zero));
      expect(defaultRpcTimeout, lessThanOrEqualTo(const Duration(minutes: 2)));
    });

    test('un tiempo máximo en cero no se acepta', () {
      expect(
        () => SupabaseJobTransport(
          invoke: (_, __, ___) async => null,
          session: session,
          timeout: Duration.zero,
        ),
        throwsA(isA<AssertionError>()),
      );
    });

    test(
      'la única llamada a la red del transporte pasa por el tiempo máximo',
      () {
        final source = File(
          'lib/infra/sync/adapters/supabase_job_transport.dart',
        ).readAsStringSync();

        // Una sola salida a la red (`_invoke(`), y siempre con `.timeout(`.
        final invokes = RegExp(r'await _invoke\(').allMatches(source).length;
        final guarded = RegExp(
          r'await _invoke\([^;]*\)\.timeout\(',
          dotAll: true,
        ).allMatches(source).length;
        expect(invokes, 1);
        expect(guarded, 1);
        // Y el cliente real solo entra por `fromClient`, que arma ese `_invoke`.
        expect('.rpc('.allMatches(source).length, 1);
      },
    );
  });

  group('un «duplicado» solo es éxito si el servidor lo confirma (D-10)', () {
    test('el servidor dice ya_estaba: hecho con «ya estaba»', () async {
      respond = (_) async => {
        'estado': 'ya_estaba',
        'ya_estaba': true,
        'reporte_id': 7,
      };

      final result = await build().send(_job(JobType.report));

      expect(result, isA<JobDone>());
      expect((result as JobDone).alreadyExisted, isTrue);
    });

    test('clave duplicada de la base (23505): inválido, nunca hecho', () async {
      respond = (_) async => throw const PostgrestException(
        message: 'duplicate key value violates unique constraint "x_pkey"',
        code: '23505',
      );

      final result = await build().send(_job(JobType.report));

      expect(result, isA<JobInvalid>());
      expect((result as JobInvalid).error.code, 'dato_repetido');
    });

    test(
      '«Producto ya agregado» en el texto, sin success: no es hecho',
      () async {
        respond = (_) async => {
          'message': 'Producto ya agregado (idempotente)',
        };

        final result = await build().send(
          _job(JobType.product, payload: {'p_reporte_id': 1}),
        );

        expect(result, isNot(isA<JobDone>()));
      },
    );
  });

  group('clasificación de las fallas de la llamada', () {
    Future<JobResult> sendFailing(
      Object error, {
      void Function(PostgrestException)? onPermissionDenied,
    }) {
      respond = (_) async => throw error;
      return build(
        onPermissionDenied: onPermissionDenied,
      ).send(_job(JobType.report));
    }

    test(
      'rechazo del contrato: inválido, con el hint para el piletero',
      () async {
        final result = await sendFailing(
          const PostgrestException(
            message: 'pileta_no_asignada',
            code: 'PT422',
            hint: 'Esta pileta ya no es tuya.',
          ),
        );

        expect(result, isA<JobInvalid>());
        expect(
          (result as JobInvalid).error.message,
          'Esta pileta ya no es tuya.',
        );
      },
    );

    test('sin red: reintentar y cortar el ciclo', () async {
      final result = await sendFailing(const SocketException('sin red'));

      expect((result as JobRetry).networkDown, isTrue);
    });

    test('token vencido: sin sesión', () async {
      final result = await sendFailing(
        const PostgrestException(message: 'JWT expired', code: 'PGRST303'),
      );

      expect(result, isA<JobNeedsSession>());
    });

    test(
      '42501 con la sesión del teléfono abierta: inválido e informado',
      () async {
        final reported = <PostgrestException>[];

        final result = await sendFailing(
          const PostgrestException(message: 'permission denied', code: '42501'),
          onPermissionDenied: reported.add,
        );

        expect(result, isA<JobInvalid>());
        expect(reported, hasLength(1));
      },
    );

    test('42501 con la sesión cerrada: sin sesión', () async {
      session.setUser(null);

      final result = await sendFailing(
        const PostgrestException(message: 'permission denied', code: '42501'),
      );

      expect(result, isA<JobNeedsSession>());
    });

    test('429: frenar', () async {
      final result = await sendFailing(
        const PostgrestException(message: 'Too Many Requests', code: '429'),
      );

      expect(result, isA<JobThrottled>());
    });

    test('el transporte nunca lanza por una falla esperada', () async {
      for (final error in <Object>[
        const SocketException('x'),
        TimeoutException('x'),
        const PostgrestException(message: 'x', code: '500'),
        StateError('bug'),
      ]) {
        await expectLater(sendFailing(error), completion(isA<JobResult>()));
      }
    });
  });
}
