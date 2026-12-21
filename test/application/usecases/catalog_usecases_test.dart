// test/application/usecases/catalog_usecases_test.dart
//
// Tests unitarios para los use cases de catálogo.
// Verifica validaciones de IDs vacíos y delegación al repositorio.

import 'package:flutter_test/flutter_test.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gpg/application/usecases/catalog/catalog_usecases.dart';
import 'package:gpg/domain/core/result.dart';
import 'package:gpg/domain/repositories/catalog_repository.dart';

// ════════════════════════════════════════════════════════════════════════════
// Mock del repositorio
// ════════════════════════════════════════════════════════════════════════════

class _FakeCatalogRepository implements CatalogRepository {
  // Respuestas configurables
  Result<List<Piscina>, Failure>? piscinasResult;
  Result<Piscina, Failure>? piscinaByIdResult;
  Result<List<PropiedadPiscina>, Failure>? propiedadesResult;
  Result<List<TareaPiscina>, Failure>? tareasResult;
  Result<List<Item>, Failure>? itemsResult;
  Result<List<Marca>, Failure>? marcasResult;
  Result<void, Failure>? syncAllResult;
  Result<void, Failure>? syncCatalogResult;

  // Conteo de llamadas
  int getPiscinasCallCount = 0;
  int getPiscinaByIdCallCount = 0;
  int getPropiedadesCallCount = 0;
  int getTareasCallCount = 0;
  int getItemsCallCount = 0;
  int getMarcasCallCount = 0;
  int syncAllCallCount = 0;
  int syncCatalogCallCount = 0;
  int invalidateCatalogCallCount = 0;

  String? lastGetPiscinaId;
  String? lastGetPropiedadesPiscinaId;
  String? lastGetTareasPiscinaId;
  String? lastSyncCatalogName;
  String? lastInvalidateCatalogName;

  @override
  Future<Result<List<Piscina>, Failure>> getPiscinas() async {
    getPiscinasCallCount++;
    return piscinasResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<Piscina, Failure>> getPiscinaById(String id) async {
    getPiscinaByIdCallCount++;
    lastGetPiscinaId = id;
    return piscinaByIdResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<PropiedadPiscina>, Failure>> getPropiedadesByPiscina(
      String piscinaId) async {
    getPropiedadesCallCount++;
    lastGetPropiedadesPiscinaId = piscinaId;
    return propiedadesResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<TareaPiscina>, Failure>> getTareasByPiscina(
      String piscinaId) async {
    getTareasCallCount++;
    lastGetTareasPiscinaId = piscinaId;
    return tareasResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<Item>, Failure>> getItems() async {
    getItemsCallCount++;
    return itemsResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<List<Marca>, Failure>> getMarcas() async {
    getMarcasCallCount++;
    return marcasResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<Result<void, Failure>> syncAll() async {
    syncAllCallCount++;
    return syncAllResult ?? const Result.success(null);
  }

  @override
  Future<Result<void, Failure>> forceResync() async =>
      const Result.success(null);

  @override
  Future<Result<void, Failure>> syncCatalog(String catalogName) async {
    syncCatalogCallCount++;
    lastSyncCatalogName = catalogName;
    return syncCatalogResult ??
        const Result.failure(UnexpectedFailure(message: 'no configurado'));
  }

  @override
  Future<void> invalidateCatalog(String catalogName) async {
    invalidateCatalogCallCount++;
    lastInvalidateCatalogName = catalogName;
  }

  // Not relevant for current use case tests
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
  Future<Result<List<Tarea>, Failure>> getTareas() async =>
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
  Future<Result<List<UnidadMedida>, Failure>> getUnidades() async =>
      const Result.success([]);

  @override
  Future<DateTime?> getLastSyncDate(String catalogName) async => null;

  @override
  Future<bool> hasMinimalLocalData() async => true;
}

// ════════════════════════════════════════════════════════════════════════════
// Helpers para construir objetos de dominio de prueba
// ════════════════════════════════════════════════════════════════════════════

Piscina _buildPiscina() => Piscina(
      id: 1,
      cuentaId: 'cuenta-1',
      nombre: 'Piscina Principal',
      activo: true,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Item _buildItem() => Item(
      id: 1,
      categoriaId: 1,
      nombre: 'Cloro',
      tipo: 'producto',
      activo: true,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

Marca _buildMarca() => Marca(
      id: 1,
      nombre: 'BioClor',
      activo: true,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  late _FakeCatalogRepository repo;

  setUp(() {
    repo = _FakeCatalogRepository();
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetPiscinasUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetPiscinasUseCase', () {
    late GetPiscinasUseCase useCase;
    setUp(() => useCase = GetPiscinasUseCase(repo));

    test('delega al repositorio y retorna la lista', () async {
      repo.piscinasResult = Result.success([_buildPiscina()]);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(repo.getPiscinasCallCount, equals(1));
    });

    test('propaga el fallo del repositorio', () async {
      repo.piscinasResult = const Result.failure(NetworkFailure());
      final result = await useCase();
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NetworkFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetPiscinaByIdUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetPiscinaByIdUseCase', () {
    late GetPiscinaByIdUseCase useCase;
    setUp(() => useCase = GetPiscinaByIdUseCase(repo));

    test('falla con ValidationFailure si piscinaId es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.getPiscinaByIdCallCount, equals(0));
    });

    test('delega al repositorio con id válido', () async {
      repo.piscinaByIdResult = Result.success(_buildPiscina());
      final result = await useCase('piscina-1');
      expect(result.isSuccess, isTrue);
      expect(repo.getPiscinaByIdCallCount, equals(1));
      expect(repo.lastGetPiscinaId, equals('piscina-1'));
    });

    test('propaga el fallo del repositorio', () async {
      repo.piscinaByIdResult = const Result.failure(
        NotFoundFailure(message: 'Piscina no encontrada'),
      );
      final result = await useCase('piscina-99');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NotFoundFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetPropiedadesByPiscinaUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetPropiedadesByPiscinaUseCase', () {
    late GetPropiedadesByPiscinaUseCase useCase;
    setUp(() => useCase = GetPropiedadesByPiscinaUseCase(repo));

    test('falla con ValidationFailure si piscinaId es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.getPropiedadesCallCount, equals(0));
    });

    test('delega al repositorio con piscinaId válido', () async {
      repo.propiedadesResult = const Result.success([]);
      final result = await useCase('piscina-1');
      expect(result.isSuccess, isTrue);
      expect(repo.getPropiedadesCallCount, equals(1));
      expect(repo.lastGetPropiedadesPiscinaId, equals('piscina-1'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetTareasByPiscinaUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetTareasByPiscinaUseCase', () {
    late GetTareasByPiscinaUseCase useCase;
    setUp(() => useCase = GetTareasByPiscinaUseCase(repo));

    test('falla con ValidationFailure si piscinaId es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.getTareasCallCount, equals(0));
    });

    test('delega al repositorio con piscinaId válido', () async {
      repo.tareasResult = const Result.success([]);
      final result = await useCase('piscina-1');
      expect(result.isSuccess, isTrue);
      expect(repo.getTareasCallCount, equals(1));
      expect(repo.lastGetTareasPiscinaId, equals('piscina-1'));
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetProductosUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetProductosUseCase', () {
    late GetProductosUseCase useCase;
    setUp(() => useCase = GetProductosUseCase(repo));

    test('delega al repositorio y retorna la lista', () async {
      repo.itemsResult = Result.success([_buildItem()]);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(repo.getItemsCallCount, equals(1));
    });

    test('propaga el fallo del repositorio', () async {
      repo.itemsResult = const Result.failure(NetworkFailure());
      final result = await useCase();
      expect(result.isFailure, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // GetMarcasUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] GetMarcasUseCase', () {
    late GetMarcasUseCase useCase;
    setUp(() => useCase = GetMarcasUseCase(repo));

    test('delega al repositorio y retorna la lista', () async {
      repo.marcasResult = Result.success([_buildMarca()]);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(result.value, hasLength(1));
      expect(repo.getMarcasCallCount, equals(1));
    });

    test('propaga el fallo del repositorio', () async {
      repo.marcasResult = const Result.failure(NetworkFailure());
      final result = await useCase();
      expect(result.isFailure, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // SyncCatalogsUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] SyncCatalogsUseCase', () {
    late SyncCatalogsUseCase useCase;
    setUp(() => useCase = SyncCatalogsUseCase(repo));

    test('delega syncAll al repositorio', () async {
      repo.syncAllResult = const Result.success(null);
      final result = await useCase();
      expect(result.isSuccess, isTrue);
      expect(repo.syncAllCallCount, equals(1));
    });

    test('propaga fallo del repositorio', () async {
      repo.syncAllResult = const Result.failure(NetworkFailure());
      final result = await useCase();
      expect(result.isFailure, isTrue);
      expect(result.error, isA<NetworkFailure>());
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // SyncCatalogUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] SyncCatalogUseCase', () {
    late SyncCatalogUseCase useCase;
    setUp(() => useCase = SyncCatalogUseCase(repo));

    test('falla con ValidationFailure si catalogName es vacío', () async {
      final result = await useCase('');
      expect(result.isFailure, isTrue);
      expect(result.error, isA<ValidationFailure>());
      expect(repo.syncCatalogCallCount, equals(0));
    });

    test('delega al repositorio con catalogName válido', () async {
      repo.syncCatalogResult = const Result.success(null);
      final result = await useCase('piscinas');
      expect(result.isSuccess, isTrue);
      expect(repo.syncCatalogCallCount, equals(1));
      expect(repo.lastSyncCatalogName, equals('piscinas'));
    });

    test('propaga fallo del repositorio', () async {
      repo.syncCatalogResult = const Result.failure(NetworkFailure());
      final result = await useCase('piscinas');
      expect(result.isFailure, isTrue);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // InvalidateCatalogUseCase
  // ══════════════════════════════════════════════════════════════════════════

  group('[UC] InvalidateCatalogUseCase', () {
    late InvalidateCatalogUseCase useCase;
    setUp(() => useCase = InvalidateCatalogUseCase(repo));

    test('delega al repositorio con catalogName correcto', () async {
      await useCase('marcas');
      expect(repo.invalidateCatalogCallCount, equals(1));
      expect(repo.lastInvalidateCatalogName, equals('marcas'));
    });

    test('llama correctamente con diferentes nombres de catálogo', () async {
      await useCase('piscinas');
      await useCase('tareas');
      expect(repo.invalidateCatalogCallCount, equals(2));
    });
  });
}
