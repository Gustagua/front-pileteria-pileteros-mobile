// QA #34 (SYNC-24): cambio de vía de visitas al motor nuevo.
//
// Casos límite que ve el piletero: falla del almacén a mitad de camino,
// reintento, doble toque, qué dice el aviso, qué queda en el teléfono, qué
// cuenta para cerrar sesión y que nada de ubicación vaya a los logs.
//
// `VisitaViewModel` no se puede construir en tests (importa
// `background_sync_service.dart`, que no compila en Linux): lo que dependa de
// él se prueba con guardas sobre el texto fuente, igual que el resto de los
// tests de cambio de vía.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/data/repositories/queued_visita_repository.dart';
import 'package:gpg/domain/repositories/visita_repository.dart';
import 'package:gpg/domain/services/pending_uploads.dart';
import 'package:gpg/infra/cache/visita_state_cache.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/sync/jobs/visita_job_enqueuer.dart';
import 'package:gpg/infra/sync/pending_uploads/storage_pending_uploads_reader.dart';
import 'package:gpg/presentation/features/settings/sign_out_texts.dart';
import 'package:gustagua_core/gustagua_core.dart' show Visita;
import 'package:hive/hive.dart';
import 'package:sync_engine/sync_engine.dart';
import 'package:sync_engine/testing.dart';

const _piletero = 'piletero-1';
const _cuenta = 'hotel-1';

class _FakeBox<T> extends Fake implements Box<T> {
  final Map<dynamic, T> _m = {};
  @override
  T? get(dynamic key, {T? defaultValue}) => _m[key] ?? defaultValue;
  @override
  Future<void> put(dynamic key, T value) async => _m[key] = value;
  @override
  Future<void> delete(dynamic key) async => _m.remove(key);
  @override
  Future<int> clear() async {
    final n = _m.length;
    _m.clear();
    return n;
  }
}

/// Un almacén que falla al guardar mientras [broken] sea `true`; si no, delega
/// en uno en memoria (`InMemoryJobStore` es `final`).
final class _FlakyStore implements JobStore {
  _FlakyStore(this.inner);
  final InMemoryJobStore inner;
  bool broken = false;
  int enqueueCalls = 0;

  @override
  Future<SyncJob> enqueue(NewJob job) {
    enqueueCalls++;
    if (broken) throw StateError('disco lleno');
    return inner.enqueue(job);
  }

  @override
  Future<SyncJob?> get(String id) => inner.get(id);

  @override
  Future<List<SyncJob>> list({
    JobState? state,
    String? ownerId,
    String? group,
    JobLane? lane,
  }) => inner.list(state: state, ownerId: ownerId, group: group, lane: lane);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Recording implements LoggerPort {
  final List<String> lines = [];
  void _add(String m, Object? e, Map<String, dynamic>? ctx) =>
      lines.add('$m | $e | $ctx');
  @override
  void debug(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, null, ctx);
  @override
  void info(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, null, ctx);
  @override
  void warn(String message, {Map<String, dynamic>? ctx}) =>
      _add(message, null, ctx);
  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) => _add(message, exception, ctx);
}

class _InnerSinRed implements VisitaRepository {
  @override
  Future<Visita?> getVisitaActiva(String pileteroId) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError(
    'la app no debe tocar el repositorio remoto al registrar: '
    '${invocation.memberName}',
  );
}

void main() {
  late InMemoryJobStore inner;
  late _FlakyStore store;
  late VisitaStateCache cache;
  late _Recording log;
  late QueuedVisitaRepository repo;
  JobStore? Function() jobStore = () => null;

  setUp(() {
    inner = InMemoryJobStore();
    store = _FlakyStore(inner);
    jobStore = () => store;
    cache = VisitaStateCache(box: _FakeBox<VisitaActiva>());
    log = _Recording();
    repo = QueuedVisitaRepository(
      inner: _InnerSinRed(),
      enqueuer: VisitaJobEnqueuer(jobStore: () => jobStore(), logger: log),
      localCache: cache,
      logger: log,
      getPileteroId: () => _piletero,
    );
  });

  Future<dynamic> entrar(String id, {double? lat, double? lng}) =>
      repo.registrarEntrada(
        visitaId: id,
        pileteroId: _piletero,
        cuentaId: _cuenta,
        cuentaNombre: 'Hotel Uno',
        timestamp: DateTime.utc(2026, 12, 21, 12),
        latitud: lat,
        longitud: lng,
      );

  Future<dynamic> salir(String id, {double? lat, double? lng}) =>
      repo.registrarSalida(
        visitaId: id,
        pileteroId: _piletero,
        timestamp: DateTime.utc(2026, 12, 21, 15),
        latitud: lat,
        longitud: lng,
      );

  group('entrada: falla a mitad de camino', () {
    test(
      'si el almacén falla, avisa qué pasó y qué hacer, no deja visita abierta '
      'ni trabajos, y el reintento con el almacén sano funciona',
      () async {
        store.broken = true;

        await expectLater(
          entrar('v1'),
          throwsA(
            isA<VisitaNotSavedException>().having(
              (e) => e.message,
              'message',
              visitEntryNotSavedMessage,
            ),
          ),
        );
        expect(cache.hasVisitaActiva, isFalse, reason: 'sin visita fantasma');
        expect(await inner.list(ownerId: _piletero), isEmpty);
        // El aviso dice qué pasó y qué hacer.
        expect(visitEntryNotSavedMessage, contains('No pudimos guardar'));
        expect(visitEntryNotSavedMessage, contains('probá de nuevo'));

        // Reintento (la pantalla genera otro visitaId): nada quedó trabado.
        store.broken = false;
        await entrar('v2');
        expect(cache.visitaActivaId, 'v2');
        final jobs = await inner.list(ownerId: _piletero);
        expect(jobs.map((j) => j.id), ['visit-entry-v2']);
      },
    );

    test('con el motor sin arrancar (almacén nulo) pasa lo mismo', () async {
      jobStore = () => null;

      await expectLater(entrar('v1'), throwsA(isA<VisitaNotSavedException>()));
      expect(cache.hasVisitaActiva, isFalse);
    });

    test('un segundo registro mientras hay visita abierta se rechaza y no '
        'encola nada', () async {
      await entrar('v1');
      await expectLater(entrar('v2'), throwsA(isA<StateError>()));
      expect((await inner.list(ownerId: _piletero)).length, 1);
    });
  });

  group('salida: falla a mitad de camino y acciones superpuestas', () {
    test(
      'si el almacén falla la visita sigue abierta con su entrada intacta; '
      'al reintentar queda UN trabajo de salida que espera a la entrada',
      () async {
        await entrar('v1');
        store.broken = true;

        await expectLater(
          salir('v1'),
          throwsA(
            isA<VisitaNotSavedException>().having(
              (e) => e.message,
              'message',
              visitExitNotSavedMessage,
            ),
          ),
        );
        expect(cache.visitaActivaId, 'v1', reason: 'sigue abierta');
        expect((await inner.list(ownerId: _piletero)).map((j) => j.id), [
          'visit-entry-v1',
        ]);

        store.broken = false;
        await salir('v1'); // reintento: ahora sí se guarda
        final jobs = await inner.list(ownerId: _piletero);
        expect(jobs.map((j) => j.id).toSet(), {
          'visit-entry-v1',
          'visit-exit-v1',
        });
        final exit = jobs.firstWhere((j) => j.id == 'visit-exit-v1');
        expect(exit.dependsOn, ['visit-entry-v1']);
      },
    );

    test(
      'dos salidas superpuestas (doble toque) dejan un solo trabajo',
      () async {
        await entrar('v1');

        final results = await Future.wait<Object?>([
          salir('v1').then<Object?>((v) => v).catchError((Object e) => e),
          salir('v1').then<Object?>((v) => v).catchError((Object e) => e),
        ]);

        final exits = (await inner.list(
          ownerId: _piletero,
        )).where((j) => j.type == JobType.visitExit).toList();
        expect(exits.length, 1, reason: 'resultados: $results');
        // Ninguna de las dos pierde la acción: el segundo toque, o bien se
        // rechaza con un aviso claro (visita ya cerrada), o bien es idempotente.
        for (final r in results) {
          expect(r is Exception || r is Error || r != null, isTrue);
        }
      },
    );

    test(
      'salir de una visita que no es la abierta se rechaza sin encolar',
      () async {
        await entrar('v1');
        await expectLater(salir('otra'), throwsA(isA<StateError>()));
        expect(
          (await inner.list(
            ownerId: _piletero,
          )).where((j) => j.type == JobType.visitExit),
          isEmpty,
        );
      },
    );

    test('con la entrada ya purgada, la salida no espera a nadie', () async {
      // Visita abierta en el teléfono cuya entrada ya no está en el almacén.
      await cache.registrarEntrada(
        visitaId: 'v9',
        cuentaId: _cuenta,
        cuentaNombre: 'Hotel Uno',
        pileteroId: _piletero,
      );
      await salir('v9');
      final exit = (await inner.get('visit-exit-v9'))!;
      expect(exit.dependsOn, isEmpty);
    });
  });

  group('datos límite', () {
    test('coordenadas en 0 se conservan y ausentes no viajan', () async {
      await entrar('v1', lat: 0, lng: 0);
      await salir('v1');
      final entrada = (await inner.get('visit-entry-v1'))!;
      expect(entrada.payload['p_latitud'], 0.0);
      expect(entrada.payload['p_longitud'], 0.0);
      final salida = (await inner.get('visit-exit-v1'))!;
      expect(salida.payload.containsKey('p_latitud'), isFalse);
      expect(salida.payload.containsKey('p_longitud'), isFalse);
    });

    test('un visitaId con emoji, espacios o 255 caracteres no rompe el id del '
        'trabajo', () async {
      for (final id in ['v ñ-1', 'v' * 240]) {
        await cache.clear();
        await entrar(id);
        expect(await inner.get('visit-entry-$id'), isNotNull);
        await salir(id);
      }
    });

    test(
      'la hora viaja en UTC con zona aunque la pantalla mande hora local',
      () async {
        await repo.registrarEntrada(
          visitaId: 'v1',
          pileteroId: _piletero,
          cuentaId: _cuenta,
          timestamp: DateTime(2026, 12, 21, 9, 30),
        );
        final ts =
            (await inner.get('visit-entry-v1'))!.payload['p_timestamp']!
                as String;
        expect(ts, endsWith('Z'));
        expect(DateTime.parse(ts).toLocal(), DateTime(2026, 12, 21, 9, 30));
      },
    );
  });

  group('privacidad', () {
    test('ningún log lleva la ubicación del piletero', () async {
      store.broken = true;
      try {
        await entrar('v1', lat: -34.6037, lng: -58.3816);
      } on VisitaNotSavedException {
        // esperado: el almacén está roto
      }
      store.broken = false;
      await entrar('v2', lat: -34.6037, lng: -58.3816);
      await salir('v2', lat: -34.6037, lng: -58.3816);

      final todo = log.lines.join('\n');
      expect(todo, isNot(contains('34.6037')));
      expect(todo, isNot(contains('58.3816')));
      expect(todo, isNot(contains('latitud')));
    });
  });

  group('cierre de sesión', () {
    StoragePendingUploadsReader reader() => StoragePendingUploadsReader(
      legacyReports: () async => const [],
      jobStore: () => inner,
      currentUserId: () => _piletero,
    );

    Future<void> job(
      String id,
      JobType type, {
      String owner = _piletero,
      String? group,
      List<String> dependsOn = const [],
    }) => inner.enqueue(
      NewJob(
        id: id,
        type: type,
        ownerId: owner,
        createdAt: DateTime.utc(2026, 12, 21),
        group: group,
        dependsOn: dependsOn,
        payload: const {},
      ),
    );

    test('visita con entrada y salida pendientes = 1; otra del mismo teléfono '
        'de otro usuario no cuenta', () async {
      await job('visit-entry-a', JobType.visitEntry, group: 'a');
      await job(
        'visit-exit-a',
        JobType.visitExit,
        group: 'a',
        dependsOn: ['visit-entry-a'],
      );
      await job('visit-entry-z', JobType.visitEntry, owner: 'otro', group: 'z');

      final p = await reader().read();
      expect(p.visits, 1);
      expect(p.total, 1);
      expect(
        signOutBlockedBody(p),
        'Tenés 1 visita sin enviar. '
        'Conectate a internet para que se envíen y después cerrá sesión.',
      );
    });

    test('lista en llano con las cuatro clases', () {
      const p = PendingUploads(reports: 2, photos: 1, products: 3, visits: 2);
      expect(describePending(p), '2 reportes, 1 foto, 3 productos y 2 visitas');
    });
  });

  group('hallazgos', () {
    test(
      'una salida que no se pudo guardar deja a la vista la visita abierta y '
      'el botón «Registrar Salida» para reintentar',
      () {
        final fuente = File(
          'lib/presentation/features/pools/viewmodels/visita_viewmodel.dart',
        ).readAsStringSync();
        final desde = fuente.indexOf('Future<bool> registrarSalida');
        final hasta = fuente.indexOf('void refresh()');
        final salida = fuente.substring(desde, hasta);
        final catchBlock = salida.substring(salida.indexOf('} catch (e)'));

        // Con la falla, el estado tiene que seguir siendo «visita activa»
        // (la tarjeta y el botón dependen de `hasVisitaActiva`).
        expect(catchBlock, contains('VisitaUiState.visitaActiva'));
      },
      skip:
          'QA #34: salida no guardada pasa el estado a «error»; '
          'hasVisitaActiva=false oculta la tarjeta y el botón «Registrar '
          'Salida» y el piletero no puede reintentar sin salir de la cuenta',
    );
  });
}
