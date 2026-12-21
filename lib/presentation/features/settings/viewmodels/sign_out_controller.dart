// lib/presentation/features/settings/viewmodels/sign_out_controller.dart
//
// Estado del botón «Cerrar sesión» (SYNC-27): un solo pedido a la vez, y el
// botón siempre vuelve a quedar habilitado, falle lo que falle.

import 'package:flutter/foundation.dart';

import '../../../../application/usecases/auth/request_sign_out_use_case.dart';

class SignOutController extends ChangeNotifier {
  SignOutController(this._useCase);

  final RequestSignOutUseCase _useCase;

  bool _isBusy = false;
  bool _disposed = false;

  /// Hay un pedido en curso: el botón queda apagado.
  bool get isBusy => _isBusy;

  /// Pregunta si se puede cerrar sesión, sin cerrarla. `null` si ya hay un
  /// pedido en curso (un doble toque no abre dos avisos).
  Future<SignOutOutcome?> check() => _run(_useCase.check);

  /// Cierra la sesión si no queda nada sin enviar. `null` si ya hay un pedido
  /// en curso. Si el cierre lanza, el botón igual se vuelve a habilitar.
  Future<SignOutOutcome?> signOut() => _run(_useCase.call);

  Future<SignOutOutcome?> _run(Future<SignOutOutcome> Function() action) async {
    if (_isBusy) return null;
    _isBusy = true;
    notifyListeners();
    try {
      return await action();
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
