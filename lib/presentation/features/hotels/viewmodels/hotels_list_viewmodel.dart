import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/catalog_repository.dart';

/// Estado de carga.
enum HotelsState {
  initial,
  loading,
  loaded,
  error,
}

/// ViewModel para la lista de hoteles/cuentas.
class HotelsListViewModel extends ChangeNotifier {
  HotelsListViewModel({required CatalogRepository catalogRepository})
      : _catalogRepository = catalogRepository {
    loadHotels();
  }

  final CatalogRepository _catalogRepository;

  HotelsState _state = HotelsState.initial;
  List<Piscina> _piscinas = [];
  String? _errorMessage;
  String _searchQuery = '';

  /// Estado actual.
  HotelsState get state => _state;

  /// Piscinas agrupadas por cuenta.
  Map<String, List<Piscina>> get piscinasByCuenta {
    final filtered = _filteredPiscinas;
    final grouped = <String, List<Piscina>>{};

    for (final piscina in filtered) {
      grouped.putIfAbsent(piscina.cuentaId, () => []).add(piscina);
    }

    return grouped;
  }

  /// Lista de cuentas únicas (IDs).
  List<String> get cuentasUnicas {
    return _piscinas.map((p) => p.cuentaId).toSet().toList();
  }

  /// Cantidad de piscinas por cuenta.
  int piscinaCountByCuenta(String cuentaId) {
    return _piscinas.where((p) => p.cuentaId == cuentaId).length;
  }

  /// Piscinas filtradas por búsqueda.
  List<Piscina> get _filteredPiscinas {
    if (_searchQuery.isEmpty) return _piscinas;

    final query = _searchQuery.toLowerCase();
    return _piscinas.where((p) {
      return p.nombre.toLowerCase().contains(query) ||
          (p.ubicacion?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  /// Total de piscinas.
  int get totalPiscinas => _piscinas.length;

  /// Total de cuentas únicas.
  int get totalCuentas => _piscinas.map((p) => p.cuentaId).toSet().length;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Si está cargando.
  bool get isLoading => _state == HotelsState.loading;

  /// Query de búsqueda actual.
  String get searchQuery => _searchQuery;

  /// Carga los hoteles/piscinas.
  Future<void> loadHotels() async {
    _state = HotelsState.loading;
    _errorMessage = null;
    notifyListeners();

    final result = await _catalogRepository.getPiscinas();

    if (result.isSuccess) {
      _piscinas = result.value;
      _state = HotelsState.loaded;
    } else {
      _errorMessage = result.error.message;
      _state = HotelsState.error;
    }

    notifyListeners();
  }

  /// Filtra por búsqueda.
  void search(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  /// Limpia la búsqueda.
  void clearSearch() {
    _searchQuery = '';
    notifyListeners();
  }

  /// Refresca los datos.
  Future<void> refresh() async {
    await loadHotels();
  }
}
