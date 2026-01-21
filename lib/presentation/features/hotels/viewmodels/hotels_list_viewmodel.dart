import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/core/result.dart';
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
  List<Cuenta> _cuentas = [];
  List<Piscina> _piscinas = [];
  String? _errorMessage;
  String _searchQuery = '';

  /// Estado actual.
  HotelsState get state => _state;

  /// Lista de cuentas/hoteles.
  List<Cuenta> get cuentas => _filteredCuentas;

  /// Piscinas agrupadas por cuenta.
  Map<String, List<Piscina>> get piscinasByCuenta {
    final grouped = <String, List<Piscina>>{};
    for (final piscina in _piscinas) {
      grouped.putIfAbsent(piscina.cuentaId, () => []).add(piscina);
    }
    return grouped;
  }

  /// Obtiene una cuenta por ID.
  Cuenta? getCuentaById(String id) {
    try {
      return _cuentas.firstWhere((c) => c.id == id);
    } catch (_) {
      return null;
    }
  }

  /// Cantidad de piscinas por cuenta.
  int piscinaCountByCuenta(String cuentaId) {
    return _piscinas.where((p) => p.cuentaId == cuentaId).length;
  }

  /// Cuentas filtradas por búsqueda.
  List<Cuenta> get _filteredCuentas {
    if (_searchQuery.isEmpty) return _cuentas;

    final query = _searchQuery.toLowerCase();
    return _cuentas.where((c) {
      return c.nombre.toLowerCase().contains(query) ||
          (c.direccion?.toLowerCase().contains(query) ?? false);
    }).toList();
  }

  /// Total de piscinas.
  int get totalPiscinas => _piscinas.length;

  /// Total de cuentas.
  int get totalCuentas => _cuentas.length;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  /// Si está cargando.
  bool get isLoading => _state == HotelsState.loading;

  /// Query de búsqueda actual.
  String get searchQuery => _searchQuery;

  /// Carga los hoteles/cuentas y piscinas.
  Future<void> loadHotels() async {
    _state = HotelsState.loading;
    _errorMessage = null;
    notifyListeners();

    // Cargar cuentas y piscinas en paralelo
    final results = await Future.wait([
      _catalogRepository.getCuentas(),
      _catalogRepository.getPiscinas(),
    ]);

    final cuentasResult = results[0] as Result<List<Cuenta>, Failure>;
    final piscinasResult = results[1] as Result<List<Piscina>, Failure>;

    if (cuentasResult.isSuccess && piscinasResult.isSuccess) {
      _cuentas = cuentasResult.value;
      _piscinas = piscinasResult.value;
      _state = HotelsState.loaded;
    } else {
      _errorMessage = cuentasResult.isFailure 
          ? cuentasResult.error.message 
          : piscinasResult.error.message;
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
