import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:gustagua_core/gustagua_core.dart';

import '../../../../domain/repositories/auth_repository.dart';
import '../../../../domain/repositories/catalog_repository.dart';
import '../../../../infra/sync/sync_engine.dart';

/// ViewModel para la vista de home.
class HomeViewModel extends ChangeNotifier {
  HomeViewModel({
    required AuthRepository authRepository,
    required CatalogRepository catalogRepository,
    required SyncEngine syncEngine,
  })  : _authRepository = authRepository,
        _catalogRepository = catalogRepository,
        _syncEngine = syncEngine {
    _init();
  }

  final AuthRepository _authRepository;
  final CatalogRepository _catalogRepository;
  final SyncEngine _syncEngine;

  AuthUser? _user;
  List<Piscina> _piscinas = [];
  bool _isLoading = true;
  bool _isSyncing = false;
  String? _errorMessage;

  StreamSubscription<SyncEngineState>? _syncSubscription;

  /// Usuario actual.
  AuthUser? get user => _user;

  /// Nombre del usuario.
  String? get userName => _user?.nombreCompleto;

  /// Lista de piscinas.
  List<Piscina> get piscinas => _piscinas;

  /// Si está cargando.
  bool get isLoading => _isLoading;

  /// Si está sincronizando.
  bool get isSyncing => _isSyncing;

  /// Mensaje de error.
  String? get errorMessage => _errorMessage;

  void _init() {
    _loadUser();
    loadPiscinas();
    _listenToSync();
  }

  Future<void> _loadUser() async {
    final result = await _authRepository.getCurrentUser();
    if (result.isSuccess) {
      _user = result.value;
      notifyListeners();
    }
  }

  Future<void> loadPiscinas() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final result = await _catalogRepository.getPiscinas();

    if (result.isSuccess) {
      _piscinas = result.value!;
      _errorMessage = null;
    } else {
      _errorMessage = result.error?.message ?? 'Error desconocido';
    }

    _isLoading = false;
    notifyListeners();
  }

  void _listenToSync() {
    _syncSubscription = _syncEngine.stateChanges.listen((state) {
      _isSyncing = state != SyncEngineState.idle;
      notifyListeners();

      // Recargar piscinas cuando termine sync de catálogos
      if (state == SyncEngineState.idle) {
        loadPiscinas();
      }
    });
  }

  /// Ejecuta sincronización manual.
  Future<void> sync() async {
    if (_isSyncing) return;
    await _syncEngine.syncAll();
  }

  /// Cierra sesión.
  Future<void> signOut() async {
    await _authRepository.signOut();
  }

  @override
  void dispose() {
    _syncSubscription?.cancel();
    super.dispose();
  }
}
