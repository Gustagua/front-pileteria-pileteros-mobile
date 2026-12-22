// lib/presentation/features/sync/sync_status_hub.dart
//
// El estado de la cola que comparten el indicador de Home, las listas de
// piletas y de reportes y la pantalla «Sincronización» (SYNC-32, mobile#73):
// un solo [SyncStatusController] por usuario de la sesión.
//
// - Lo arma la primera vez que alguien lo pide con una sesión abierta y el
//   motor arrancado; hasta entonces devuelve `null` (las pantallas se muestran
//   igual, sin el estado).
// - Si cambia el usuario, cierra el controlador del anterior y arma otro: la
//   cola de un usuario nunca se le muestra a otro.

import 'dart:async';

import 'viewmodels/sync_status_controller.dart';

class SyncStatusHub {
  SyncStatusHub({
    required SyncStatusController? Function(String ownerId) create,
    required String? Function() currentUserId,
  }) : _create = create,
       _currentUserId = currentUserId;

  final SyncStatusController? Function(String ownerId) _create;
  final String? Function() _currentUserId;

  SyncStatusController? _controller;
  String? _owner;

  /// El controlador del usuario de la sesión, ya escuchando al motor; `null`
  /// si no hay sesión o el motor todavía no arrancó.
  SyncStatusController? get controller {
    final user = _currentUserId();
    if (user == null || user.isEmpty) return null;
    if (_controller != null && _owner == user) return _controller;
    release();
    final created = _create(user);
    if (created == null) return null;
    _controller = created;
    _owner = user;
    unawaited(created.start());
    return created;
  }

  /// Cierra el controlador actual (cambió el usuario o se cierra la app).
  void release() {
    _controller?.dispose();
    _controller = null;
    _owner = null;
  }
}
