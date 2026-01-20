import 'package:flutter/foundation.dart';

import '../../../../domain/repositories/auth_repository.dart';

/// Estado del login.
enum LoginState {
  initial,
  loading,
  success,
  error,
}

/// ViewModel para la vista de login.
class LoginViewModel extends ChangeNotifier {
  LoginViewModel({required AuthRepository authRepository})
      : _authRepository = authRepository;

  final AuthRepository _authRepository;

  LoginState _state = LoginState.initial;
  String? _errorMessage;
  AuthUser? _user;
  bool _obscurePassword = true;

  /// Estado actual del login.
  LoginState get state => _state;

  /// Mensaje de error (si hay).
  String? get errorMessage => _errorMessage;

  /// Usuario autenticado (si hay).
  AuthUser? get user => _user;

  /// Si la contraseña está oculta.
  bool get obscurePassword => _obscurePassword;

  /// Si está cargando.
  bool get isLoading => _state == LoginState.loading;

  /// Alterna visibilidad de contraseña.
  void togglePasswordVisibility() {
    _obscurePassword = !_obscurePassword;
    notifyListeners();
  }

  /// Intenta iniciar sesión.
  Future<bool> signIn({
    required String email,
    required String password,
  }) async {
    if (email.isEmpty || password.isEmpty) {
      _errorMessage = 'Email y contraseña son requeridos';
      _state = LoginState.error;
      notifyListeners();
      return false;
    }

    _state = LoginState.loading;
    _errorMessage = null;
    notifyListeners();

    final result = await _authRepository.signInWithEmail(
      email: email,
      password: password,
    );

    if (result.isSuccess) {
      _user = result.value;
      _state = LoginState.success;
      notifyListeners();
      return true;
    } else {
      _errorMessage = result.error.message;
      _state = LoginState.error;
      notifyListeners();
      return false;
    }
  }

  /// Verifica si hay sesión activa.
  Future<bool> checkExistingSession() async {
    final result = await _authRepository.getCurrentUser();
    if (result.isSuccess && result.value != null) {
      _user = result.value;
      _state = LoginState.success;
      notifyListeners();
      return true;
    }
    return false;
  }

  /// Limpia el estado de error.
  void clearError() {
    _errorMessage = null;
    if (_state == LoginState.error) {
      _state = LoginState.initial;
    }
    notifyListeners();
  }
}
