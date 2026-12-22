// QA #44 (SYNC-40): lo que ve el piletero en Ajustes ahora que «Sincronizar
// todo» y «Procesar cola» piden el ciclo al motor (antes, a Workmanager).
//
// HU-M-17 «Ver y forzar la sincronización»: los botones no se traban, no se
// pisan entre sí y un fallo del pedido vuelve a habilitarlos con el motivo a la
// vista. `SettingsViewModel` ya no arrastra `workmanager`, así que se arma en un
// test normal.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/application/usecases/auth/request_sign_out_use_case.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/auth_repository.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';
import 'package:gpg/domain/repositories/queue_repository.dart';
import 'package:gpg/infra/sync/sync_engine.dart';
import 'package:gpg/infra/sync/sync_requester.dart';
import 'package:gpg/presentation/features/settings/viewmodels/settings_viewmodel.dart';
import 'package:gustagua_core/gustagua_core.dart' show NullLogger;
import 'package:mocktail/mocktail.dart';

class _MockAuth extends Mock implements AuthRepository {}

class _MockCatalogs extends Mock implements CatalogRepository {}

class _MockQueue extends Mock implements QueueRepository {}

class _MockEngine extends Mock implements SyncEngine {}

class _MockSignOut extends Mock implements RequestSignOutUseCase {}

void main() {
  late _MockAuth auth;
  late _MockCatalogs catalogs;
  late _MockQueue queue;
  late _MockEngine engine;
  late int uploadCycles;
  Future<void> Function() requestSync = () async {};

  SettingsViewModel build() => SettingsViewModel(
    authRepository: auth,
    catalogRepository: catalogs,
    queueRepository: queue,
    syncEngine: engine,
    syncRequester: SyncRequester(
      logger: const NullLogger(),
      requestSync: () => requestSync(),
    ),
    requestSignOut: _MockSignOut(),
  );

  setUp(() {
    auth = _MockAuth();
    catalogs = _MockCatalogs();
    queue = _MockQueue();
    engine = _MockEngine();
    uploadCycles = 0;
    requestSync = () async => uploadCycles++;

    when(
      () => auth.getCurrentUser(),
    ).thenAnswer((_) async => const Result<AuthUser?, Failure>.success(null));
    when(() => queue.getQueueStats()).thenAnswer(
      (_) async => const Result<Map<QueueItemStatus, int>, Failure>.success({}),
    );
    when(
      () => queue.refreshFromDisk(),
    ).thenAnswer((_) async => const Result<void, Failure>.success(null));
    when(() => catalogs.getLastSyncDate(any())).thenAnswer((_) async => null);
    when(
      () => engine.syncAll(),
    ).thenAnswer((_) async => const SyncEngineResult(success: true));
  });

  Future<SettingsViewModel> ready() async {
    final vm = build();
    // `_loadData()` corre en el constructor: esperar a que termine.
    while (vm.isLoading) {
      await Future<void>.delayed(Duration.zero);
    }
    return vm;
  }

  group('«Sincronizar todo» (HU-M-17)', () {
    test('baja los catálogos y le pide un ciclo de subida al motor', () async {
      final vm = await ready();

      await vm.syncAll();

      verify(() => engine.syncAll()).called(1);
      expect(uploadCycles, 1);
      expect(vm.isSyncing, isFalse);
      expect(vm.syncError, isNull);
    });

    test('un segundo toque mientras corre no pide otro ciclo', () async {
      final vm = await ready();
      final gate = Completer<SyncEngineResult>();
      when(() => engine.syncAll()).thenAnswer((_) => gate.future);

      final first = vm.syncAll();
      await Future<void>.delayed(Duration.zero);
      expect(vm.isSyncing, isTrue);
      await vm.syncAll();
      await vm.processQueue();
      gate.complete(const SyncEngineResult(success: true));
      await first;

      verify(() => engine.syncAll()).called(1);
      expect(uploadCycles, 1);
      expect(vm.isSyncing, isFalse);
    });

    test('si la bajada de catálogos falla a mitad, el botón vuelve a '
        'habilitarse y el motivo queda a la vista', () async {
      final vm = await ready();
      when(() => engine.syncAll()).thenThrow(StateError('sin red'));

      await vm.syncAll();

      expect(vm.isSyncing, isFalse);
      expect(vm.syncError, contains('sin red'));

      // Se puede reintentar: el error anterior se limpia y la subida sale.
      when(
        () => engine.syncAll(),
      ).thenAnswer((_) async => const SyncEngineResult(success: true));
      await vm.syncAll();
      expect(vm.syncError, isNull);
      expect(uploadCycles, 1);
    });
  });

  group('«Procesar cola» (HU-M-17)', () {
    test('pide un ciclo al motor, sin tocar los catálogos', () async {
      final vm = await ready();

      await vm.processQueue();

      expect(uploadCycles, 1);
      verifyNever(() => engine.syncAll());
      expect(vm.isSyncing, isFalse);
    });

    test('doble toque: un solo pedido', () async {
      final vm = await ready();
      final gate = Completer<void>();
      requestSync = () async {
        uploadCycles++;
        await gate.future;
      };

      final first = vm.processQueue();
      await Future<void>.delayed(Duration.zero);
      await vm.processQueue();
      gate.complete();
      await first;

      expect(uploadCycles, 1);
      expect(vm.isSyncing, isFalse);
    });

    test('si el motor no responde con un error, el pedido no lo propaga y el '
        'botón no queda «ocupado»', () async {
      final vm = await ready();
      requestSync = () async => throw StateError('motor caído');

      await vm.processQueue();

      expect(vm.isSyncing, isFalse);
      // Reintento posible.
      var calls = 0;
      requestSync = () async => calls++;
      await vm.processQueue();
      expect(calls, 1);
    });

    test('se puede pedir otra vez después de terminar (reentrada)', () async {
      final vm = await ready();

      await vm.processQueue();
      await vm.processQueue();
      await vm.processQueue();

      expect(uploadCycles, 3);
    });
  });
}
