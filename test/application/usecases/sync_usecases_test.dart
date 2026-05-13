// test/application/usecases/sync_usecases_test.dart
//
// Tests unitarios para los use cases de sincronización.
// Verifica validaciones y lógica del FullSyncUseCase.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gpg/application/usecases/sync/sync_usecases.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/infra/sync/background_sync_service.dart';
import 'package:gpg/infra/logging/logger_port.dart';
import 'package:gpg/infra/network/connectivity_service.dart';

// ════════════════════════════════════════════════════════════════════════════
// Mock del QueueRepository
// ════════════════════════════════════════════════════════════════════════════

class _FakeQueueRepository implements QueueRepository {
  Result<Map<QueueItemStatus, int>, Failure>? statsResult;
  Result<void, Failure>? retryResult;

  int getStatsCallCount = 0;
  int retryCallCount = 0;
  String? lastRetryId;

  @override
  Future<Result<Map<QueueItemStatus, int>, Failure>> getQueueStats() async {
    getStatsCallCount++;
    return statsResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> retry(String queueItemId) async {
    retryCallCount++;
    lastRetryId = queueItemId;
    return retryResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  // No relevantes para los tests actuales
  @override
  Future<Result<List<QueueItem>, Failure>> getQueueItems() async =>
      const Result.success([]);

  @override
  Future<Result<List<QueueItem>, Failure>> getPendingItems() async =>
      const Result.success([]);

  @override
  Future<Result<QueueItem?, Failure>> getQueueItemByReporte(
          String reporteId) async =>
      const Result.success(null);

  @override
  Future<Result<QueueItem, Failure>> enqueue(String reporteId) async =>
      const Result.failure(UnexpectedFailure());

  @override
  Future<Result<void, Failure>> cancel(String queueItemId) async =>
      const Result.success(null);

  @override
  Future<Result<int, Failure>> clearCompleted() async =>
      const Result.success(0);

  @override
  Stream<List<QueueItem>> watchQueue() => const Stream.empty();

  @override
  Stream<QueueItem> watchCompleted() => const Stream.empty();
}

// ════════════════════════════════════════════════════════════════════════════
// Mock del CatalogRepository
// ════════════════════════════════════════════════════════════════════════════

class _FakeCatalogRepository implements CatalogRepository {
  Result<void, Failure>? syncAllResult;
  int syncAllCallCount = 0;

  @override
  Future<Result<void, Failure>> syncAll() async {
    syncAllCallCount++;
    return syncAllResult ?? const Result.success(null);
  }

  @override
  Future<Result<void, Failure>> syncCatalog(String catalogName) async =>
      const Result.success(null);

  @override
  Future<void> invalidateCatalog(String catalogName) async {}

  @override
  Future<Result<List<Piscina>, Failure>> getPiscinas() async =>
      const Result.success([]);

  @override
  Future<Result<Piscina, Failure>> getPiscinaById(String id) async =>
      const Result.failure(NotFoundFailure());

  @override
  Future<Result<List<Cuenta>, Failure>> getCuentas() async =>
      const Result.success([]);

  @override
  Future<Result<Cuenta, Failure>> getCuentaById(String id) async =>
      const Result.failure(NotFoundFailure());

  @override
  Future<Result<List<Propiedad>, Failure>> getPropiedades() async =>
      const Result.success([]);

  @override
  Future<Result<List<PropiedadPiscina>, Failure>> getPropiedadesByPiscina(
          String piscinaId) async =>
      const Result.success([]);

  @override
  Future<Result<List<Tarea>, Failure>> getTareas() async =>
      const Result.success([]);

  @override
  Future<Result<List<TareaPiscina>, Failure>> getTareasByPiscina(
          String piscinaId) async =>
      const Result.success([]);

  @override
  Future<Result<List<MedicionTipo>, Failure>> getMedicionTipos() async =>
      const Result.success([]);

  @override
  Future<Result<MedicionTipo, Failure>> getMedicionTipoById(int id) async =>
      const Result.failure(NotFoundFailure());

  @override
  Future<Result<List<MedicionTipo>, Failure>> getMedicionesByPiscina(
          String piscinaId) async =>
      const Result.success([]);

  @override
  Future<Result<List<PropiedadMedicion>, Failure>>
      getPropiedadMediciones() async => const Result.success([]);

  @override
  Future<Result<List<Marca>, Failure>> getMarcas() async =>
      const Result.success([]);

  @override
  Future<Result<List<Item>, Failure>> getItems() async =>
      const Result.success([]);

  @override
  Future<Result<List<UnidadMedida>, Failure>> getUnidades() async =>
      const Result.success([]);

  @override
  Future<DateTime?> getLastSyncDate(String catalogName) async => null;
}

// ════════════════════════════════════════════════════════════════════════════
// Mock del Logger y ConnectivityService para BackgroundSyncService
// ════════════════════════════════════════════════════════════════════════════

class _NoopLogger implements LoggerPort {
  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {}
  @override
  void info(String message, {Map<String, dynamic>? ctx}) {}
  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {}
  @override
  void error(String message,
      {Object? exception,
      StackTrace? stackTrace,
      Map<String, dynamic>? ctx}) {}
}

class _FakeConnectivityService implements ConnectivityService {
  @override
  ConnectivityState get currentState => const ConnectivityState(
        type: ConnectionType.wifi,
        isOnline: true,
      );

  @override
  bool get isOnline => true;

  @override
  bool get isWifi => true;

  @override
  Stream<ConnectivityState> get stateChanges => const Stream.empty();

  @override
  Future<ConnectivityState> checkConnectivity() async =>
      const ConnectivityState(type: ConnectionType.wifi, isOnline: true);

  @override
  void dispose() {}
}

// ════════════════════════════════════════════════════════════════════════════
// Spy del BackgroundSyncService - intercepta scheduleImmediateSync
// ════════════════════════════════════════════════════════════════════════════

class _SpyBackgroundSyncService extends BackgroundSyncService {
  _SpyBackgroundSyncService()
      : super(
          logger: _NoopLogger(),
          connectivityService: _FakeConnectivityService(),
        );

  int scheduleImmediateSyncCallCount = 0;

  @override
  Future<void> scheduleImmediateSync() async {
    scheduleImmediateSyncCallCount++;
    // No inicializa Workmanager real
  }

  @override
  Future<void> initialize() async {
    // No inicializa Workmanager real
  }
}

void main() {
  late _FakeQueueRepository queueRepo;
  late _FakeCatalogRepository catalogRepo;
  late _SpyBackgroundSyncService bgSyncService;

  setUp(() {
    queueRepo = _FakeQueueRepository();
    catalogRepo = _FakeCatalogRepository();
    bgSyncService = _SpyBackgroundSyncService();
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetQueueStatsUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetQueueStatsUseCase', () {
    late GetQueueStatsUseCase useCase;
    setUp(() => useCase = GetQueueStatsUseCase(queueRepo));

    test('delega al repositorio y retorna stats', () async {
      queueRepo.statsResult = Result.success({
        QueueItemStatus.pending: 2,
        QueueItemStatus.completed: 5,
        QueueItemStatus.failed: 1,
      });
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(result.value[QueueItemStatus.pending], equals(2));
      expect(result.value[QueueItemStatus.completed], equals(5));
      expect(queueRepo.getStatsCallCount, equals(1));
    });

    test('propaga fallo del repositorio', () async {
      queueRepo.statsResult = const Result.failure(CacheFailure());
      final result = await useCase();
      expect(result.isFailure, isTrue);
      expect(result.error, isA<CacheFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // RetryQueueItemUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] RetryQueueItemUseCase', () {
    late RetryQueueItemUseCase useCase;
    setUp(() => useCase = RetryQueueItemUseCase(queueRepo));

    test('falla con ValidationFailure si queueItemId es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(queueRepo.retryCallCount, equals(0));
    });

    test('delega al repositorio con id válido', () async {
      queueRepo.retryResult = const Result.success(null);
      final result = await useCase('queue-item-1');
      expect(result.isSuccess, isTrue);
      expect(queueRepo.retryCallCount, equals(1));
      expect(queueRepo.lastRetryId, equals('queue-item-1'));
    });

    test('propaga fallo del repositorio', () async {
      queueRepo.retryResult = const Result.failure(
        NotFoundFailure(message: 'Item no encontrado'),
      );
      final result = await useCase('queue-item-1');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NotFoundFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // FullSyncUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] FullSyncUseCase', () {
    late FullSyncUseCase useCase;
    setUp(() => useCase = FullSyncUseCase(catalogRepo, bgSyncService));

    test('retorna éxito cuando sincronización de catálogos es exitosa', () async {
      catalogRepo.syncAllResult = const Result.success(null);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      final syncResult = result.value;
      expect(syncResult.catalogSynced, isTrue);
      expect(syncResult.queueScheduled, isTrue);
      expect(syncResult.hasErrors, isFalse);
    });

    test('siempre agenda la cola (queueScheduled=true)', () async {
      catalogRepo.syncAllResult = const Result.success(null);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(result.value.queueScheduled, isTrue);
      expect(bgSyncService.scheduleImmediateSyncCallCount, equals(1));
    });

    test('reporta error de catálogo sin fallar el uso case', () async {
      catalogRepo.syncAllResult =
          const Result.failure(NetworkFailure(message: 'Sin conexión'));
      final result = await useCase();
      // El use case SIEMPRE retorna success (es una operación best-effort)
      expect(result.isSuccess, isTrue);
      final syncResult = result.value;
      expect(syncResult.catalogSynced, isFalse);
      expect(syncResult.hasErrors, isTrue);
      // La cola igual se agenda
      expect(syncResult.queueScheduled, isTrue);
    });

    test('igual agenda la cola aunque catálogos fallen', () async {
      catalogRepo.syncAllResult = const Result.failure(NetworkFailure());
      await useCase();
      expect(bgSyncService.scheduleImmediateSyncCallCount, equals(1));
    });

    test('sincroniza catálogos una vez por llamada', () async {
      catalogRepo.syncAllResult = const Result.success(null);
      await useCase();
      expect(catalogRepo.syncAllCallCount, equals(1));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // SyncResult
  // ══════════════════════════════════════════════════════════════════════════

  group('[VO] SyncResult', () {
    test('propiedades son accesibles', () {
      const result = SyncResult(
        catalogSynced: true,
        queueScheduled: true,
        hasErrors: false,
      );
      expect(result.catalogSynced, isTrue);
      expect(result.queueScheduled, isTrue);
      expect(result.hasErrors, isFalse);
    });

    test('SyncResult con errores reporta hasErrors=true', () {
      const result = SyncResult(
        catalogSynced: false,
        queueScheduled: true,
        hasErrors: true,
      );
      expect(result.hasErrors, isTrue);
      expect(result.catalogSynced, isFalse);
    });
  });
}
