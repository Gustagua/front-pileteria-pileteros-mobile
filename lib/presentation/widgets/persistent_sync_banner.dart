// lib/presentation/widgets/persistent_sync_banner.dart
//
// Banner persistente que se muestra cuando el AuthRepository está en
// estado AuthState.unsynced. Permite al usuario reintentar manualmente.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:gustagua_ui/gustagua_ui.dart';

import '../../domain/repositories/auth_repository.dart';

/// Banner que aparece arriba de la pantalla cuando la app está en modo
/// offline (auth no sincronizado pero sesión local válida).
///
/// Al volver la señal (y al tocarlo) llama a
/// [AuthRepository.refreshSilently]. Si el teléfono ya no tiene una sesión que
/// renovar, pide iniciar sesión (mobile#146): el toque lleva al ingreso, sin
/// borrar nada.
const String kBannerNeedsLogin =
    'Iniciá sesión para terminar de enviar. Lo que cargaste sigue guardado.';

class PersistentSyncBanner extends StatefulWidget {
  const PersistentSyncBanner({
    super.key,
    required this.authRepository,
    this.onlineChanges,
    this.onLogin,
  });

  final AuthRepository authRepository;

  /// `true` cada vez que vuelve la señal.
  final Stream<bool>? onlineChanges;

  /// Lleva al ingreso. Sin él no se ofrece.
  final VoidCallback? onLogin;

  @override
  State<PersistentSyncBanner> createState() => _PersistentSyncBannerState();
}

class _PersistentSyncBannerState extends State<PersistentSyncBanner> {
  late AuthState _state = widget.authRepository.syncState;
  bool _retrying = false;
  bool _needsLogin = false;
  StreamSubscription<AuthState>? _syncStateSub;
  StreamSubscription<bool>? _onlineSub;

  @override
  void initState() {
    super.initState();
    _syncStateSub = widget.authRepository.watchSyncState().listen((state) {
      if (!mounted) return;
      setState(() {
        _state = state;
        if (state == AuthState.synced) _needsLogin = false;
      });
    });
    _onlineSub = widget.onlineChanges?.listen((isOnline) {
      if (isOnline && _state == AuthState.unsynced) unawaited(_retry());
    });
  }

  @override
  void dispose() {
    _syncStateSub?.cancel();
    _onlineSub?.cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    var needsLogin = false;
    try {
      needsLogin =
          !await widget.authRepository.refreshSilently() &&
          !await widget.authRepository.ensureValidSdkSession();
    } finally {
      if (mounted) {
        setState(() {
          _retrying = false;
          _needsLogin = needsLogin;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_state != AuthState.unsynced) return const SizedBox.shrink();

    final theme = Theme.of(context);
    // Sobre el ámbar claro, el ámbar oscuro no llega al contraste mínimo.
    final ink = Colors.brown.shade900;
    final asksLogin = _needsLogin && widget.onLogin != null;
    return Material(
      color: Colors.amber.shade100,
      child: InkWell(
        onTap: asksLogin ? widget.onLogin : _retry,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: GustaguaSpacing.md,
            vertical: GustaguaSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_outlined,
                color: ink,
                size: 20,
              ),
              const SizedBox(width: GustaguaSpacing.sm),
              Expanded(
                child: Text(
                  _retrying
                      ? 'Reintentando sincronización...'
                      : asksLogin
                      ? kBannerNeedsLogin
                      : 'Sin sincronización con el servidor. Tocá para reintentar.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              if (_retrying)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: ink,
                  ),
                )
              else
                Icon(
                  asksLogin ? Icons.login : Icons.refresh,
                  color: ink,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
