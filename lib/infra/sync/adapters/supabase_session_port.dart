// lib/infra/sync/adapters/supabase_session_port.dart
//
// Adaptador de sesión del motor nuevo (SYNC-22, mobile#64): le dice al motor
// quién tiene sesión y avisa cuando cambia. Solo MIRA el cliente de auth del
// SDK: nunca llama a `setSession` ni a `refreshSession` (de renovar se ocupa
// el SDK; D-11).

import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthState, GoTrueClient, Session;
import 'package:sync_engine/sync_engine.dart';

/// [SessionPort] sobre el cliente de auth de Supabase.
///
/// Qué cuenta como «sesión vigente»:
/// - Hay sesión en el SDK y se puede renovar (tiene token de renovación). Un
///   token de acceso vencido NO la invalida: el SDK lo renueva solo cuando hay
///   red, y mientras tanto lo pendiente espera. Sin red no se pierde sesión
///   (D-30).
/// - Sin sesión (cierre, renovación rechazada por el servidor) o sin token de
///   renovación (no hay forma de renovarla): no hay sesión. Es el mismo criterio
///   que ya usa `AuthRemoteDataSourceImpl.getCurrentSession`.
///
/// Una renovación que falla por falta de red llega al stream de auth como un
/// error, no como un cierre: se ignora y el usuario sigue igual.
///
/// Cuando el servidor acepta un inicio o una renovación de sesión, dispara
/// [SyncTriggerReason.sessionChanged] (si se dio [triggers]): es lo que
/// despierta al motor después de un «necesita iniciar sesión».
final class SupabaseSessionPort implements SessionPort {
  SupabaseSessionPort({required GoTrueClient auth, SyncTriggerPort? triggers})
    : _auth = auth,
      _triggers = triggers {
    _knownUserId = currentUserId;
    _subscription = _auth.onAuthStateChange.listen(
      _onAuthState,
      // Falla de red al renovar: no es un cierre de sesión.
      onError: (Object _) {},
    );
  }

  final GoTrueClient _auth;
  final SyncTriggerPort? _triggers;
  final StreamController<String?> _changes = StreamController.broadcast();
  late final StreamSubscription<AuthState> _subscription;
  String? _knownUserId;
  bool _disposed = false;

  @override
  String? get currentUserId => _userIdOf(_auth.currentSession);

  @override
  Stream<String?> get changes => _changes.stream;

  void _onAuthState(AuthState state) {
    if (_disposed) return;
    final userId = state.event == AuthChangeEvent.signedOut
        ? null
        : _userIdOf(state.session);

    if (userId != _knownUserId) {
      _knownUserId = userId;
      _changes.add(userId);
    }

    final renewed =
        state.event == AuthChangeEvent.signedIn ||
        state.event == AuthChangeEvent.tokenRefreshed;
    if (renewed && userId != null) {
      _triggers?.fire(SyncTriggerReason.sessionChanged);
    }
  }

  static String? _userIdOf(Session? session) {
    if (session == null) return null;
    final refreshToken = session.refreshToken;
    if (refreshToken == null || refreshToken.isEmpty) return null;
    return session.user.id;
  }

  /// Deja de escuchar al SDK y cierra [changes].
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _subscription.cancel();
    await _changes.close();
  }
}
