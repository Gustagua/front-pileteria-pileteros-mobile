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
/// Tap → llama a [AuthRepository.refreshSilently]. Mientras se intenta,
/// muestra un loader; al terminar el banner se oculta automáticamente
/// si recuperó, o se mantiene si sigue unsynced.
class PersistentSyncBanner extends StatefulWidget {
  const PersistentSyncBanner({
    super.key,
    required this.authRepository,
  });

  final AuthRepository authRepository;

  @override
  State<PersistentSyncBanner> createState() => _PersistentSyncBannerState();
}

class _PersistentSyncBannerState extends State<PersistentSyncBanner> {
  late AuthState _state = widget.authRepository.syncState;
  bool _retrying = false;
  StreamSubscription<AuthState>? _syncStateSub;

  @override
  void initState() {
    super.initState();
    _syncStateSub = widget.authRepository.watchSyncState().listen((state) {
      if (mounted) setState(() => _state = state);
    });
  }

  @override
  void dispose() {
    _syncStateSub?.cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await widget.authRepository.refreshSilently();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_state != AuthState.unsynced) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Material(
      color: Colors.amber.shade100,
      child: InkWell(
        onTap: _retry,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GustaguaSpacing.md,
            vertical: GustaguaSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_outlined,
                color: Colors.amber.shade900,
                size: 20,
              ),
              const SizedBox(width: GustaguaSpacing.sm),
              Expanded(
                child: Text(
                  _retrying
                      ? 'Reintentando sincronización...'
                      : 'Sin sincronización con el servidor. Tocá para reintentar.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.amber.shade900,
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
                    color: Colors.amber.shade900,
                  ),
                )
              else
                Icon(
                  Icons.refresh,
                  color: Colors.amber.shade900,
                  size: 18,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
