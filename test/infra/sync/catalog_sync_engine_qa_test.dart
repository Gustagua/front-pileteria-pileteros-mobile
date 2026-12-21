// QA #36 (SYNC-28): lo que el piletero ve al tocar «Forzar resincronización»
// (HU-M-17). El texto del aviso sale de la fachada `SyncEngine`; la pantalla de
// Configuración lo muestra tal cual en un SnackBar.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/network/connectivity_service.dart';
import 'package:gpg/infra/sync/sync_engine.dart';

class _Repo implements CatalogRepository {
  int forceCalls = 0;
  Object? throwOnForce;
  Result<void, Failure> result = const Result.success(null);
  Completer<void>? hold;

  @override
  Future<Result<void, Failure>> syncAll() async => result;

  @override
  Future<Result<void, Failure>> forceResync() async {
    forceCalls++;
    await hold?.future;
    final error = throwOnForce;
    if (error != null) throw error;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Connectivity implements ConnectivityService {
  bool online = true;

  @override
  Stream<ConnectivityState> get stateChanges => const Stream.empty();

  @override
  Future<ConnectivityState> checkConnectivity() async => ConnectivityState(
    type: online ? ConnectionType.wifi : ConnectionType.none,
    isOnline: online,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

/// Un aviso es accionable si dice qué hacer (probar de nuevo, conectarse,
/// volver a entrar).
final _diceQueHacer = RegExp(
  r'prob[aá]|conect|reintent|volv[eé]|inici[aá]|ingres[aá]',
  caseSensitive: false,
);

void main() {
  late _Repo repo;
  late _Connectivity connectivity;
  late bool hasSession;
  late SyncEngine engine;

  setUp(() {
    repo = _Repo();
    connectivity = _Connectivity();
    hasSession = true;
    engine = SyncEngine(
      catalogRepository: repo,
      connectivityService: connectivity,
      logger: const NullLogger(),
      ensureSession: () async => hasSession,
    );
  });

  tearDown(() => engine.dispose());

  group('avisos de «Forzar resincronización» (checklist 3)', () {
    test(
      'sin red (el caso de la HU): el aviso dice qué hacer y que el catálogo '
      'se conserva',
      () async {
        connectivity.online = false;

        final result = await engine.forceResync();

        expect(result.success, isFalse);
        expect(repo.forceCalls, 0);
        expect(result.errorMessage, matches(_diceQueHacer));
        expect(result.errorMessage, contains('catálogo'));
      },
      skip:
          'QA #36: sin red el aviso es solo «Sin conexión a internet» (sin qué '
          'hacer ni que el catálogo se conserva), contra lo que promete el '
          'comentario de _forceResync y docs/bajada-de-catalogos.md',
    );

    test(
      'sin sesión válida: el aviso dice qué hacer',
      () async {
        hasSession = false;

        final result = await engine.forceResync();

        expect(result.success, isFalse);
        expect(result.errorMessage, matches(_diceQueHacer));
      },
      skip:
          'QA #36: sin sesión el aviso es solo «Sin sesión válida», sin salida '
          '(volver a iniciar sesión)',
    );

    test(
      'una excepción inesperada no le muestra al piletero el texto crudo de '
      'la excepción',
      () async {
        repo.throwOnForce = StateError('PostgrestException(code: 42P01, '
            'details: relation "pileteria.cuentas" does not exist)');

        final result = await engine.forceResync();

        expect(result.success, isFalse);
        expect(result.errorMessage, isNot(contains('PostgrestException')));
        expect(result.errorMessage, isNot(contains('StateError')));
      },
      skip:
          'QA #36 (menor): SyncEngine._run devuelve e.toString() como '
          'errorMessage y la pantalla lo muestra en el SnackBar',
    );

    test('un fallo de red del repositorio: conserva el catálogo y dice qué '
        'hacer', () async {
      repo.result = const Result.failure(NetworkFailure(message: 'x'));

      final result = await engine.forceResync();

      expect(result.errorMessage, contains('Se conserva el catálogo'));
      expect(result.errorMessage, matches(_diceQueHacer));
    });

    test('un fallo que no es de red también dice qué hacer', () async {
      repo.result = const Result.failure(ServerFailure(message: 'x'));

      final result = await engine.forceResync();

      expect(result.errorMessage, contains('Se conserva el catálogo'));
      expect(result.errorMessage, matches(_diceQueHacer));
    });

    test('el aviso no filtra el mensaje técnico del fallo', () async {
      repo.result = const Result.failure(
        ServerFailure(message: 'user_id=7c1e0f ana@ejemplo.com JWT expired'),
      );

      final result = await engine.forceResync();

      expect(result.errorMessage, isNot(contains('ana@ejemplo.com')));
      expect(result.errorMessage, isNot(contains('JWT')));
    });
  });

  group('casos límite (checklist 6)', () {
    test('un fallo no deja la fachada trabada: el reintento baja', () async {
      repo.result = const Result.failure(NetworkFailure(message: 'x'));
      final first = await engine.forceResync();
      expect(first.success, isFalse);

      repo.result = const Result.success(null);
      final second = await engine.forceResync();

      expect(second.success, isTrue);
      expect(second.skipped, isFalse);
      expect(repo.forceCalls, 2);
    });

    test('una excepción tampoco la deja trabada', () async {
      repo.throwOnForce = StateError('boom');
      await engine.forceResync();

      repo.throwOnForce = null;
      final again = await engine.forceResync();

      expect(again.success, isTrue);
    });

    test('doble toque: el segundo se salta, no se pierde ni se duplica, y '
        'después se puede volver a forzar', () async {
      repo.hold = Completer<void>();
      final first = engine.forceResync();
      await Future<void>.delayed(Duration.zero);

      final second = await engine.forceResync();
      expect(second.skipped, isTrue);
      expect(second.errorMessage, isNotNull);

      repo.hold!.complete();
      final firstResult = await first;
      expect(firstResult.success, isTrue);
      expect(repo.forceCalls, 1);

      repo.hold = null;
      expect((await engine.forceResync()).success, isTrue);
      expect(repo.forceCalls, 2);
    });

    test('al terminar con fallo el estado vuelve a idle (las listas se '
        'refrescan y nada queda en «sincronizando»)', () async {
      final states = <SyncEngineState>[];
      engine.stateChanges.listen(states.add);
      repo.result = const Result.failure(NetworkFailure(message: 'x'));

      await engine.forceResync();
      await Future<void>.delayed(Duration.zero);

      expect(states.last, SyncEngineState.idle);
    });
  });
}
