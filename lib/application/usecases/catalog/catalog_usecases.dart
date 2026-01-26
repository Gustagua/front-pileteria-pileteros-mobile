import 'package:gustagua_core/gustagua_core.dart';

import '../../../domain/core/result.dart';
import '../../../domain/repositories/catalog_repository.dart';

/// Use case para obtener las piscinas del piletero.
class GetPiscinasUseCase {
  GetPiscinasUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene todas las piscinas asignadas al piletero.
  Future<Result<List<Piscina>, Failure>> call() {
    return _catalogRepository.getPiscinas();
  }
}

/// Use case para obtener una piscina por ID.
class GetPiscinaByIdUseCase {
  GetPiscinaByIdUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene una piscina por su ID.
  Future<Result<Piscina, Failure>> call(String piscinaId) {
    if (piscinaId.isEmpty) {
      return Future.value(
        const Result.failure(ValidationFailure(message: 'ID de piscina requerido')),
      );
    }
    return _catalogRepository.getPiscinaById(piscinaId);
  }
}

/// Use case para obtener propiedades de una piscina.
class GetPropiedadesByPiscinaUseCase {
  GetPropiedadesByPiscinaUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene las propiedades configuradas para una piscina.
  Future<Result<List<PropiedadPiscina>, Failure>> call(String piscinaId) {
    if (piscinaId.isEmpty) {
      return Future.value(
        const Result.failure(ValidationFailure(message: 'ID de piscina requerido')),
      );
    }
    return _catalogRepository.getPropiedadesByPiscina(piscinaId);
  }
}

/// Use case para obtener tareas de una piscina.
class GetTareasByPiscinaUseCase {
  GetTareasByPiscinaUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene las tareas configuradas para una piscina.
  Future<Result<List<TareaPiscina>, Failure>> call(String piscinaId) {
    if (piscinaId.isEmpty) {
      return Future.value(
        const Result.failure(ValidationFailure(message: 'ID de piscina requerido')),
      );
    }
    return _catalogRepository.getTareasByPiscina(piscinaId);
  }
}

/// Use case para obtener productos (items) disponibles.
class GetProductosUseCase {
  GetProductosUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene todos los productos disponibles.
  Future<Result<List<Item>, Failure>> call() {
    return _catalogRepository.getItems();
  }
}

/// Use case para obtener marcas disponibles.
class GetMarcasUseCase {
  GetMarcasUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Obtiene todas las marcas disponibles.
  Future<Result<List<Marca>, Failure>> call() {
    return _catalogRepository.getMarcas();
  }
}

/// Use case para sincronizar todos los catálogos.
class SyncCatalogsUseCase {
  SyncCatalogsUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Sincroniza todos los catálogos con delta sync.
  Future<Result<void, Failure>> call() {
    return _catalogRepository.syncAll();
  }
}

/// Use case para sincronizar un catálogo específico.
class SyncCatalogUseCase {
  SyncCatalogUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Sincroniza un catálogo específico.
  Future<Result<void, Failure>> call(String catalogName) {
    if (catalogName.isEmpty) {
      return Future.value(
        const Result.failure(ValidationFailure(message: 'Nombre de catálogo requerido')),
      );
    }
    return _catalogRepository.syncCatalog(catalogName);
  }
}

/// Use case para invalidar un catálogo.
class InvalidateCatalogUseCase {
  InvalidateCatalogUseCase(this._catalogRepository);

  final CatalogRepository _catalogRepository;

  /// Invalida el caché de un catálogo.
  Future<void> call(String catalogName) {
    return _catalogRepository.invalidateCatalog(catalogName);
  }
}
