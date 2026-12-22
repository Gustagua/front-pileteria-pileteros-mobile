// lib/infra/cache/notification_local_cache.dart
//
// Cache local de estado de notificaciones para UI optimista.
// Permite que la UI refleje acciones (leer/borrar) aunque no haya sync.

import 'package:hive_ce/hive.dart';

part 'notification_local_cache.g.dart';

/// Estado local de una notificación.
///
/// Almacena si fue marcada como leída o eliminada localmente,
/// independiente de si ya se sincronizó con el servidor.
@HiveType(typeId: 66)
class NotificationLocalState extends HiveObject {
  NotificationLocalState({
    required this.notificationId,
    this.isReadLocally = false,
    this.isDeletedLocally = false,
    DateTime? lastModified,
  }) : lastModified = lastModified ?? DateTime.now();

  /// ID de la notificación (del servidor).
  @HiveField(0)
  final int notificationId;

  /// Si fue marcada como leída localmente.
  @HiveField(1)
  bool isReadLocally;

  /// Si fue eliminada localmente (ocultar de UI).
  @HiveField(2)
  bool isDeletedLocally;

  /// Última modificación local.
  @HiveField(3)
  DateTime lastModified;

  /// Crea una copia con campos actualizados.
  NotificationLocalState copyWith({
    bool? isReadLocally,
    bool? isDeletedLocally,
  }) {
    return NotificationLocalState(
      notificationId: notificationId,
      isReadLocally: isReadLocally ?? this.isReadLocally,
      isDeletedLocally: isDeletedLocally ?? this.isDeletedLocally,
      lastModified: DateTime.now(),
    );
  }
}

/// Acciones batch sobre notificaciones.
@HiveType(typeId: 67)
class NotificationBatchAction extends HiveObject {
  NotificationBatchAction({
    required this.action,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  /// Tipo de acción batch.
  @HiveField(0)
  final NotificationBatchActionType action;

  /// Cuándo se ejecutó.
  @HiveField(1)
  final DateTime timestamp;
}

/// Tipos de acciones batch.
@HiveType(typeId: 68)
enum NotificationBatchActionType {
  @HiveField(0)
  markAllAsRead,

  @HiveField(1)
  deleteAll,

  @HiveField(2)
  deleteRead,
}

/// Cache local para estado de notificaciones.
///
/// Flujo:
/// 1. Usuario marca notificación como leída
/// 2. Se guarda en este cache + se encola para sync
/// 3. UI lee de este cache para mostrar estado optimista
/// 4. Cuando sync exitoso, opcionalmente se limpia el cache
///
/// Uso:
/// ```dart
/// final cache = NotificationLocalCache(box: hiveConfig.notificationCacheBox);
/// 
/// // Marcar como leída localmente
/// cache.markAsReadLocally(123);
/// 
/// // La UI consulta el estado combinado
/// final isRead = serverNotification.isRead || cache.isReadLocally(123);
/// final isDeleted = cache.isDeletedLocally(123);
/// ```
class NotificationLocalCache {
  NotificationLocalCache({
    required Box<NotificationLocalState> stateBox,
    required Box<NotificationBatchAction> batchBox,
  })  : _stateBox = stateBox,
        _batchBox = batchBox;

  final Box<NotificationLocalState> _stateBox;
  final Box<NotificationBatchAction> _batchBox;
  static const _batchKey = 'last_batch';

  // ===========================================================================
  // Estado individual
  // ===========================================================================

  /// Obtiene el estado local de una notificación.
  NotificationLocalState? getState(int notificationId) {
    return _stateBox.get(notificationId.toString());
  }

  /// Verifica si una notificación está marcada como leída localmente.
  bool isReadLocally(int notificationId) {
    return getState(notificationId)?.isReadLocally ?? false;
  }

  /// Verifica si una notificación está eliminada localmente.
  bool isDeletedLocally(int notificationId) {
    return getState(notificationId)?.isDeletedLocally ?? false;
  }

  /// Marca una notificación como leída localmente.
  Future<void> markAsReadLocally(int notificationId) async {
    final existing = getState(notificationId);
    final state = existing?.copyWith(isReadLocally: true) ??
        NotificationLocalState(
          notificationId: notificationId,
          isReadLocally: true,
        );
    await _stateBox.put(notificationId.toString(), state);
  }

  /// Marca una notificación como eliminada localmente.
  Future<void> deleteLocally(int notificationId) async {
    final existing = getState(notificationId);
    final state = existing?.copyWith(isDeletedLocally: true) ??
        NotificationLocalState(
          notificationId: notificationId,
          isDeletedLocally: true,
        );
    await _stateBox.put(notificationId.toString(), state);
  }

  // ===========================================================================
  // Acciones batch
  // ===========================================================================

  /// Obtiene la última acción batch.
  NotificationBatchAction? get lastBatchAction => _batchBox.get(_batchKey);

  /// Registra una acción batch (markAllAsRead, deleteAll, deleteRead).
  Future<void> registerBatchAction(NotificationBatchActionType action) async {
    await _batchBox.put(
      _batchKey,
      NotificationBatchAction(action: action),
    );
  }

  /// Verifica si hay una acción batch pendiente.
  bool get hasPendingBatchAction => _batchBox.containsKey(_batchKey);

  /// Limpia la acción batch (después de sync exitoso).
  Future<void> clearBatchAction() async {
    await _batchBox.delete(_batchKey);
  }

  // ===========================================================================
  // Filtrado de listas
  // ===========================================================================

  /// Filtra una lista de notificaciones aplicando el estado local.
  ///
  /// - Excluye las eliminadas localmente
  /// - Marca como leídas las que tienen estado local de leídas
  List<T> applyLocalState<T>(
    List<T> notifications, {
    required int Function(T) getId,
    required bool Function(T) getIsRead,
    required T Function(T, {required bool isRead}) copyWithRead,
  }) {
    // Verificar acciones batch
    final batch = lastBatchAction;

    return notifications
        .where((n) {
          final id = getId(n);
          // Excluir si está eliminada localmente
          if (isDeletedLocally(id)) return false;
          // Excluir si hubo deleteAll después de la notificación
          if (batch?.action == NotificationBatchActionType.deleteAll) {
            return false;
          }
          // Excluir si hubo deleteRead y está leída
          if (batch?.action == NotificationBatchActionType.deleteRead &&
              (getIsRead(n) || isReadLocally(id))) {
            return false;
          }
          return true;
        })
        .map((n) {
          final id = getId(n);
          // Aplicar estado de lectura local
          if (isReadLocally(id) && !getIsRead(n)) {
            return copyWithRead(n, isRead: true);
          }
          // Si hubo markAllAsRead, marcar todas como leídas
          if (batch?.action == NotificationBatchActionType.markAllAsRead &&
              !getIsRead(n)) {
            return copyWithRead(n, isRead: true);
          }
          return n;
        })
        .toList();
  }

  // ===========================================================================
  // Limpieza
  // ===========================================================================

  /// Limpia el estado local de una notificación específica.
  Future<void> clearState(int notificationId) async {
    await _stateBox.delete(notificationId.toString());
  }

  /// Limpia todo el cache (para logout o después de sync completo).
  Future<void> clearAll() async {
    await _stateBox.clear();
    await _batchBox.clear();
  }

  /// Limpia estados antiguos (más de X días).
  Future<int> cleanupOldStates({int daysOld = 7}) async {
    final threshold = DateTime.now().subtract(Duration(days: daysOld));
    final keysToDelete = <String>[];

    for (final entry in _stateBox.toMap().entries) {
      if (entry.value.lastModified.isBefore(threshold)) {
        keysToDelete.add(entry.key);
      }
    }

    for (final key in keysToDelete) {
      await _stateBox.delete(key);
    }

    return keysToDelete.length;
  }

  // ===========================================================================
  // Estadísticas
  // ===========================================================================

  /// Número de estados locales almacenados.
  int get stateCount => _stateBox.length;

  /// Número de notificaciones marcadas como leídas localmente.
  int get readLocallyCount =>
      _stateBox.values.where((s) => s.isReadLocally).length;

  /// Número de notificaciones eliminadas localmente.
  int get deletedLocallyCount =>
      _stateBox.values.where((s) => s.isDeletedLocally).length;
}
