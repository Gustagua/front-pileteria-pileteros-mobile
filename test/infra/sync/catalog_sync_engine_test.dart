// La fachada de la bajada de catálogos: pide por el repositorio, avisa el
// estado y no se despierta sola (la bajada corre dentro del ciclo del motor).

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/infra/network/connectivity_service.dart';
import 'package:gpg/infra/sync/sync_engine.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;

class _Repo implements CatalogRepository {
  int syncAllCalls = 0;
  int forceCalls = 0;
  Result<void, Failure> result = const Result.success(null);
  Completer<void>? hold;

  @override
  Future<Result<void, Failure>> syncAll() async {
    syncAllCalls++;
    await hold?.future;
    return result;
  }

  @override
  Future<Result<void, Failure>> forceResync() async {
    forceCalls++;
    await hold?.future;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Connectivity implements ConnectivityService {
  bool online = true;
  int listens = 0;

  @override
  Stream<ConnectivityState> get stateChanges {
    listens++;
    return const Stream.empty();
  }

  @override
  Future<ConnectivityState> checkConnectivity() async => ConnectivityState(
    type: online ? ConnectionType.wifi : ConnectionType.none,
    isOnline: online,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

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

  test('start() no arranca ninguna bajada ni escucha la red: eso lo hace el '
      'ciclo del motor', () async {
    engine.start();
    await Future<void>.delayed(Duration.zero);

    expect(repo.syncAllCalls, 0);
    expect(connectivity.listens, 0);
  });

  test('syncCatalogs baja y avisa el estado', () async {
    final states = <SyncEngineState>[];
    engine.stateChanges.listen(states.add);

    final result = await engine.syncCatalogs();
    await Future<void>.delayed(Duration.zero);

    expect(result.success, isTrue);
    expect(repo.syncAllCalls, 1);
    expect(states, [SyncEngineState.syncingCatalogs, SyncEngineState.idle]);
  });

  test('forceResync usa la bajada forzada del repositorio', () async {
    final result = await engine.forceResync();

    expect(result.success, isTrue);
    expect(repo.forceCalls, 1);
    expect(repo.syncAllCalls, 0);
  });

  test(
    'forzar sin red no llama al repositorio y dice que no hay conexión',
    () async {
      connectivity.online = false;

      final result = await engine.forceResync();

      expect(result.success, isFalse);
      expect(repo.forceCalls, 0);
      expect(result.errorMessage, contains('Sin conexión'));
    },
  );

  test('un fallo de red del repositorio avisa que se conserva el catálogo y '
      'qué hacer', () async {
    repo.result = const Result.failure(NetworkFailure(message: 'x'));

    final result = await engine.forceResync();

    expect(result.success, isFalse);
    expect(result.errorMessage, contains('Se conserva el catálogo'));
    expect(result.errorMessage, contains('probá de nuevo'));
  });

  test('sin sesión no baja', () async {
    hasSession = false;

    final result = await engine.syncCatalogs();

    expect(result.success, isFalse);
    expect(repo.syncAllCalls, 0);
  });

  test(
    'un pedido mientras hay otra bajada en curso no hace nada y lo dice',
    () async {
      repo.hold = Completer<void>();
      final first = engine.syncCatalogs();
      await Future<void>.delayed(Duration.zero);

      final second = await engine.syncCatalogs();
      final forced = await engine.forceResync();

      expect(second.skipped, isTrue);
      expect(forced.skipped, isTrue);
      expect(repo.syncAllCalls, 1);

      repo.hold!.complete();
      await first;
    },
  );

  test('dos pedidos que llegan a la vez, antes de revisar la red, hacen una '
      'sola bajada', () async {
    final results = await Future.wait([
      engine.syncCatalogs(),
      engine.syncCatalogs(),
    ]);

    expect(repo.syncAllCalls, 1);
    expect(results.where((r) => r.skipped), hasLength(1));
  });
}
