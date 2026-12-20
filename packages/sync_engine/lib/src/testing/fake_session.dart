import 'dart:async';

import '../ports/session.dart';

/// [SessionPort] de tests: el test decide quién tiene sesión.
final class FakeSession implements SessionPort {
  FakeSession([String? userId]) : _userId = userId;

  String? _userId;
  final StreamController<String?> _changes = StreamController.broadcast();

  @override
  String? get currentUserId => _userId;

  @override
  Stream<String?> get changes => _changes.stream;

  /// Cambia de usuario (o cierra la sesión con `null`) y avisa, salvo que no
  /// cambie nada.
  void setUser(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    _changes.add(userId);
  }

  void dispose() => _changes.close();
}
