import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/catalog_repository.dart';

/// Estado de la lista de piscinas.
enum PoolsState {
  initial,
  loading,
  loaded,
  error,
}

/// ViewModel para lista de piscinas de una cuenta.
class PoolsListViewModel extends ChangeNotifier {
  PoolsListViewModel({
    required CatalogRepository catalogRepository,
    required this.cuentaId,
  }) : _catalogRepository = catalogRepository {
    loadPools();
  }

  final CatalogRepository _catalogRepository;
  final String cuentaId;

  PoolsState _state = PoolsState.initial;
  List<Piscina> _piscinas = [];
  String? _errorMessage;

  /// Estado actual.
  PoolsState get state => _state;

  /// Lista de piscinas.
  List<Piscina> get piscinas => _piscinas;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Si está cargando.
  bool get isLoading => _state == PoolsState.loading;

  /// Carga las piscinas de la cuenta.
  Future<void> loadPools() async {
    _state = PoolsState.loading;
    _errorMessage = null;
    notifyListeners();

    final result = await _catalogRepository.getPiscinas();

    if (result.isSuccess) {
      // Filtrar por cuenta
      _piscinas = result.value
          .where((p) => p.cuentaId == cuentaId)
          .toList();
      _state = PoolsState.loaded;
    } else {
      _errorMessage = result.error.message;
      _state = PoolsState.error;
    }

    notifyListeners();
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadPools();
  }
}
