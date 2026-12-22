// test/data/repositories/visita_repository_test.dart
//
// Tests para QueuedVisitaRepository.
//
// Nota: Estos tests verifican el decorator de visitas (SYNC-24, mobile#34):
// la entrada y la salida se encolan siempre en el motor nuevo, sin inserción
// directa, y el cache local manda mientras el servidor no las confirme.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart' show Ingreso, IngresoTipo, Visita;
import 'package:hive_ce/hive.dart';
import 'package:mocktail/mocktail.dart';

import 'package:gpg/data/repositories/queued_visita_repository.dart';
import 'package:gpg/domain/repositories/visita_repository.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/jobs/visita_job_enqueuer.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

// Mocks
class MockVisitaRepository extends Mock implements VisitaRepository {}

class MockLoggerPort extends Mock implements LoggerPort {}

/// Box fake in-memory para tests.
class FakeBox<T> extends Fake implements Box<T> {
  final Map<dynamic, T> _store = {};
  int _autoKey = 0;

  @override
  Iterable<T> get values => _store.values;

  @override
  int get length => _store.length;

  @override
  bool get isEmpty => _store.isEmpty;

  @override
  bool containsKey(dynamic key) => _store.containsKey(key);

  @override
  T? get(dynamic key, {T? defaultValue}) => _store[key] ?? defaultValue;

  @override
  Future<int> add(T value) async {
    final key = _autoKey++;
    _store[key] = value;
    return key;
  }

  @override
  Future<void> put(dynamic key, T value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(dynamic key) async {
    _store.remove(key);
  }

  @override
  Future<int> clear() async {
    final count = _store.length;
    _store.clear();
    return count;
  }
}

/// Un almacén cuyo disco falla al guardar (`InMemoryJobStore` es `final`).
final class _ThrowingStore implements JobStore {
  @override
  Future<SyncJob> enqueue(NewJob job) => throw StateError('disco lleno');

  @override
  Future<SyncJob?> get(String id) async => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('[REPO] QueuedVisitaRepository', () {
    late MockVisitaRepository mockInner;
    late InMemoryJobStore store;
    late FakeBox<VisitaActiva> fakeCacheBox;
    late VisitaStateCache cache;
    late MockLoggerPort mockLogger;
    late QueuedVisitaRepository repository;
    JobStore? Function() jobStore = () => null;

    const pileteroId = 'piletero-123';
    const cuentaId = 'cuenta-456';
    const cuentaNombre = 'Hotel Test';

    QueuedVisitaRepository build({bool Function()? offline}) =>
        QueuedVisitaRepository(
          inner: mockInner,
          enqueuer: VisitaJobEnqueuer(
            jobStore: () => jobStore(),
            isOffline: offline == null ? null : () async => offline(),
            logger: mockLogger,
          ),
          localCache: cache,
          logger: mockLogger,
          getPileteroId: () => pileteroId,
        );

    Visita remota(String visitaId) => Visita(
      id: visitaId,
      entrada: Ingreso(
        id: 'ingreso-$visitaId',
        visitaId: visitaId,
        pileteroId: pileteroId,
        cuentaId: cuentaId,
        tipo: IngresoTipo.entrada,
        timestamp: DateTime(2025, 1, 20, 9, 0),
      ),
    );

    Future<void> cachear(String visitaId) => cache.registrarEntrada(
      visitaId: visitaId,
      cuentaId: cuentaId,
      cuentaNombre: cuentaNombre,
      pileteroId: pileteroId,
    );

    Future<void> terminar(String jobId) async {
      await store.claimReady(ownerId: pileteroId, now: DateTime.now());
      await store.markDone(jobId, at: DateTime.now());
    }

    setUp(() {
      mockInner = MockVisitaRepository();
      store = InMemoryJobStore();
      jobStore = () => store;
      fakeCacheBox = FakeBox<VisitaActiva>();
      cache = VisitaStateCache(box: fakeCacheBox);
      mockLogger = MockLoggerPort();

      // Configurar logger para ignorar llamadas
      when(() => mockLogger.debug(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.info(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.warn(any(), ctx: any(named: 'ctx'))).thenReturn(null);
      when(() => mockLogger.error(
            any(),
            ctx: any(named: 'ctx'),
            exception: any(named: 'exception'),
            stackTrace: any(named: 'stackTrace'),
          )).thenReturn(null);

      repository = build();
    });

    group('getVisitaActiva', () {
      test('trust-but-verify: cache coincide con remoto → retorna remoto', () async {
        await cachear('visita-local');
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => remota('visita-local'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNotNull);
        expect(result!.id, equals('visita-local'));
        expect(cache.hasVisitaActiva, isTrue);
      });

      test('trust-but-verify: remoto no coincide → limpia cache fantasma', () async {
        await cachear('visita-fantasma');
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNull);
        expect(cache.hasVisitaActiva, isFalse, reason: 'Cache debe limpiarse');
      });

      test(
          'la entrada todavía está en el motor: el servidor no la ve y el '
          'cache NO es un fantasma', () async {
        await repository.registrarEntrada(
          visitaId: 'visita-nueva',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result?.id, equals('visita-nueva'));
        expect(cache.hasVisitaActiva, isTrue);
      });

      test('la entrada ya se confirmó y el servidor no la ve: sí es un '
          'fantasma (la cerró un supervisor)', () async {
        await repository.registrarEntrada(
          visitaId: 'visita-nueva',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        await terminar(visitEntryJobId('visita-nueva'));
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNull);
        expect(cache.hasVisitaActiva, isFalse);
      });

      test('el servidor ve otra visita abierta y la entrada nueva sigue en el '
          'motor: manda el cache', () async {
        await repository.registrarEntrada(
          visitaId: 'visita-nueva',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => remota('visita-vieja'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result?.id, equals('visita-nueva'));
        expect(cache.hasVisitaActiva, isTrue);
      });

      test('cache fallback: remoto falla → usa cache (modo offline)', () async {
        await cachear('visita-offline');
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenThrow(Exception('Network error'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNotNull);
        expect(result!.id, equals('visita-offline'));
        expect(result.entrada.registradoOffline, isTrue);
      });

      test('consulta remoto si cache está vacío', () async {
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => null);

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNull);
        verify(() => mockInner.getVisitaActiva(pileteroId)).called(1);
      });

      test('retorna null si remoto falla y no hay cache', () async {
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenThrow(Exception('Network error'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNull);
      });

      test('ya salió pero la salida todavía está en el motor: el servidor la '
          've abierta y no se muestra otra vez como activa', () async {
        await repository.registrarEntrada(
          visitaId: 'visita-1',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        await repository.registrarSalida(
          visitaId: 'visita-1',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 10, 0),
        );
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => remota('visita-1'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result, isNull);
      });

      test('la salida ya se confirmó: lo que diga el servidor se respeta',
          () async {
        await repository.registrarEntrada(
          visitaId: 'visita-1',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime(2025, 1, 20, 9, 0),
        );
        await repository.registrarSalida(
          visitaId: 'visita-1',
          pileteroId: pileteroId,
          timestamp: DateTime(2025, 1, 20, 10, 0),
        );
        await terminar(visitEntryJobId('visita-1'));
        await terminar(visitExitJobId('visita-1'));
        when(() => mockInner.getVisitaActiva(pileteroId))
            .thenAnswer((_) async => remota('visita-1'));

        final result = await repository.getVisitaActiva(pileteroId);

        expect(result?.id, equals('visita-1'));
      });
    });

    group('registrarEntrada', () {
      test('encola en el motor, actualiza el cache y NO inserta directo',
          () async {
        final result = await repository.registrarEntrada(
          visitaId: 'visita-new',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          cuentaNombre: cuentaNombre,
          timestamp: DateTime.utc(2025, 1, 20, 9, 0),
        );

        expect(result.tipo, equals(IngresoTipo.entrada));
        expect(result.visitaId, equals('visita-new'));
        expect(result.registradoOffline, isFalse);
        expect(cache.hasVisitaActiva, isTrue);
        expect(cache.visitaActivaId, equals('visita-new'));
        final job = (await store.list()).single;
        expect(job.type, JobType.visitEntry);
        expect(job.payload['p_visita_id'], 'visita-new');
        verifyNever(() => mockInner.registrarEntrada(
              visitaId: any(named: 'visitaId'),
              pileteroId: any(named: 'pileteroId'),
              cuentaId: any(named: 'cuentaId'),
              timestamp: any(named: 'timestamp'),
              latitud: any(named: 'latitud'),
              longitud: any(named: 'longitud'),
            ));
      });

      test('D-17: sin señal conserva el identificador y la hora de la pantalla',
          () async {
        repository = build(offline: () => true);
        final hora = DateTime.utc(2025, 1, 20, 9, 0);

        final result = await repository.registrarEntrada(
          visitaId: 'visita-offline',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: hora,
        );

        expect(result.registradoOffline, isTrue);
        expect(cache.visitaActivaId, equals('visita-offline'));
        final job = (await store.list()).single;
        expect(job.payload['p_visita_id'], 'visita-offline');
        expect(DateTime.parse(job.payload['p_timestamp']! as String), hora);
        expect(job.payload['p_registrado_offline'], isTrue);
      });

      test('falla si ya hay visita activa', () async {
        await cachear('visita-existente');

        expect(
          () => repository.registrarEntrada(
            visitaId: 'visita-nueva',
            pileteroId: pileteroId,
            cuentaId: 'otra-cuenta',
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
        expect(await store.list(), isEmpty);
      });

      test('si el motor no arrancó: avisa qué hacer y no deja la visita '
          'abierta', () async {
        jobStore = () => null;

        await expectLater(
          repository.registrarEntrada(
            visitaId: 'visita-x',
            pileteroId: pileteroId,
            cuentaId: cuentaId,
            timestamp: DateTime.now(),
          ),
          throwsA(
            isA<VisitaNotSavedException>().having(
              (e) => e.message,
              'message',
              visitEntryNotSavedMessage,
            ),
          ),
        );
        expect(cache.hasVisitaActiva, isFalse);
      });

      test('si el almacén falla al guardar: avisa y la visita no queda '
          'abierta', () async {
        jobStore = _ThrowingStore.new;

        await expectLater(
          repository.registrarEntrada(
            visitaId: 'visita-x',
            pileteroId: pileteroId,
            cuentaId: cuentaId,
            timestamp: DateTime.now(),
          ),
          throwsA(isA<VisitaNotSavedException>()),
        );
        expect(cache.hasVisitaActiva, isFalse);
      });

      test('el aviso al piletero sale del texto de la excepción', () {
        expect(
          const VisitaNotSavedException('Texto claro').toString(),
          'Texto claro',
        );
      });

      test('doble envío de la misma entrada: un solo trabajo', () async {
        final first = repository.registrarEntrada(
          visitaId: 'visita-1',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: DateTime.utc(2025, 1, 20, 9, 0),
        );
        await first;
        // La segunda ya ve la visita activa: no encola nada más.
        await expectLater(
          repository.registrarEntrada(
            visitaId: 'visita-1',
            pileteroId: pileteroId,
            cuentaId: cuentaId,
            timestamp: DateTime.utc(2025, 1, 20, 9, 0),
          ),
          throwsA(isA<StateError>()),
        );

        expect(await store.list(), hasLength(1));
      });
    });

    group('registrarSalida', () {
      test('encola en el motor, limpia el cache y NO inserta directo',
          () async {
        await cachear('visita-activa');

        final result = await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime.utc(2025, 1, 20, 17, 0),
        );

        expect(result.tipo, equals(IngresoTipo.salida));
        expect(result.registradoOffline, isFalse);
        expect(cache.hasVisitaActiva, isFalse);
        final job = (await store.list()).single;
        expect(job.type, JobType.visitExit);
        expect(job.payload['p_visita_id'], 'visita-activa');
        expect(job.payload['p_cuenta_id'], cuentaId);
        expect(
          DateTime.parse(job.payload['p_timestamp']! as String),
          DateTime.utc(2025, 1, 20, 17, 0),
        );
        verifyNever(() => mockInner.registrarSalida(
              visitaId: any(named: 'visitaId'),
              pileteroId: any(named: 'pileteroId'),
              timestamp: any(named: 'timestamp'),
              latitud: any(named: 'latitud'),
              longitud: any(named: 'longitud'),
            ));
      });

      test(
          'T-16 / D-18: entrada y salida hechas sin señal llegan con el mismo '
          'visitaId, la hora de la pantalla y la salida espera a su entrada',
          () async {
        repository = build(offline: () => true);
        final horaEntrada = DateTime.utc(2025, 1, 20, 9, 0);
        final horaSalida = DateTime.utc(2025, 1, 20, 9, 45);

        await repository.registrarEntrada(
          visitaId: 'visita-pantalla',
          pileteroId: pileteroId,
          cuentaId: cuentaId,
          timestamp: horaEntrada,
        );
        await repository.registrarSalida(
          visitaId: 'visita-pantalla',
          pileteroId: pileteroId,
          timestamp: horaSalida,
        );

        final jobs = await store.list();
        expect(jobs, hasLength(2));
        final entrada = jobs.firstWhere((j) => j.type == JobType.visitEntry);
        final salida = jobs.firstWhere((j) => j.type == JobType.visitExit);
        expect(entrada.payload['p_visita_id'], equals('visita-pantalla'));
        expect(salida.payload['p_visita_id'], equals('visita-pantalla'));
        expect(
          DateTime.parse(entrada.payload['p_timestamp']! as String),
          horaEntrada,
        );
        expect(
          DateTime.parse(salida.payload['p_timestamp']! as String),
          horaSalida,
        );
        expect(salida.dependsOn, [entrada.id]);
        expect(salida.group, entrada.group);
      });

      test('si el motor no arrancó: avisa y la visita sigue abierta para '
          'reintentar', () async {
        await cachear('visita-activa');
        jobStore = () => null;

        await expectLater(
          repository.registrarSalida(
            visitaId: 'visita-activa',
            pileteroId: pileteroId,
            timestamp: DateTime.now(),
          ),
          throwsA(
            isA<VisitaNotSavedException>().having(
              (e) => e.message,
              'message',
              visitExitNotSavedMessage,
            ),
          ),
        );
        expect(cache.hasVisitaActiva, isTrue);

        // Cuando el motor arranca, el mismo gesto funciona.
        jobStore = () => store;
        await repository.registrarSalida(
          visitaId: 'visita-activa',
          pileteroId: pileteroId,
          timestamp: DateTime.now(),
        );
        expect(cache.hasVisitaActiva, isFalse);
        expect(await store.list(), hasLength(1));
      });

      test('falla si no hay visita activa', () async {
        expect(
          () => repository.registrarSalida(
            visitaId: 'visita-inexistente',
            pileteroId: pileteroId,
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
      });

      test('falla si visita activa no coincide', () async {
        await cachear('visita-A');

        expect(
          () => repository.registrarSalida(
            visitaId: 'visita-B', // Diferente
            pileteroId: pileteroId,
            timestamp: DateTime.now(),
          ),
          throwsA(isA<StateError>()),
        );
        expect(await store.list(), isEmpty);
      });

      test('volver a entrar y salir: cada visita tiene sus dos trabajos',
          () async {
        for (final id in ['visita-1', 'visita-2']) {
          await repository.registrarEntrada(
            visitaId: id,
            pileteroId: pileteroId,
            cuentaId: cuentaId,
            timestamp: DateTime.utc(2025, 1, 20, 9, 0),
          );
          await repository.registrarSalida(
            visitaId: id,
            pileteroId: pileteroId,
            timestamp: DateTime.utc(2025, 1, 20, 10, 0),
          );
        }

        final jobs = await store.list();
        expect(jobs, hasLength(4));
        expect(jobs.map((j) => j.group).toSet(), {'visita-1', 'visita-2'});
      });
    });

    group('utilidades', () {
      test('visitaActivaLocal retorna visita del cache', () async {
        await cachear('visita-local');

        expect(repository.hasVisitaActivaLocal, isTrue);
        expect(repository.visitaActivaLocal?.visitaId, equals('visita-local'));
      });
    });
  });
}
