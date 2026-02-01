# Sistema de Notificaciones InApp - GPG Mobile

## Resumen

Las notificaciones inapp permiten a los pileteros recibir alertas dentro de la app sobre tareas atrasadas, actualizaciones del sistema y mensajes importantes.

## Arquitectura

```
┌─────────────────────────────────────────────────────────────────┐
│                         GPG MOBILE                               │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌──────────────────┐    ┌──────────────────┐                   │
│  │ NotificationBadge│    │ NotificationsList │                   │
│  │ (AppBar icon)    │    │ (Full inbox)     │                   │
│  └────────┬─────────┘    └────────┬─────────┘                   │
│           │                       │                              │
│           └───────────┬───────────┘                              │
│                       ▼                                          │
│           ┌───────────────────────┐                              │
│           │ NotificationsProvider │ (Riverpod)                   │
│           └───────────┬───────────┘                              │
│                       │                                          │
│           ┌───────────┴───────────┐                              │
│           ▼                       ▼                              │
│  ┌─────────────────┐    ┌─────────────────┐                     │
│  │ InboxRepository │    │ RealtimeService │                     │
│  └────────┬────────┘    └────────┬────────┘                     │
│           │                      │                               │
└───────────┼──────────────────────┼───────────────────────────────┘
            │                      │
            ▼                      ▼
┌───────────────────────────────────────────────────────────────────┐
│                       SUPABASE                                     │
├───────────────────────────────────────────────────────────────────┤
│  Edge Function:                    Postgres:                       │
│  notifications-inbox               notifications.notifications     │
│                                                                    │
│  Realtime:                                                         │
│  channel: notifications:{user_id}                                  │
└───────────────────────────────────────────────────────────────────┘
```

## Implementación

### 1. Domain Layer

```dart
// domain/entities/notification.dart
class AppNotification {
  final int id;
  final String title;
  final String body;
  final NotificationPriority priority;
  final String? category;
  final String? actionUrl;
  final Map<String, dynamic> data;
  final DateTime? readAt;
  final DateTime createdAt;

  bool get isUnread => readAt == null;
  
  const AppNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.priority,
    this.category,
    this.actionUrl,
    this.data = const {},
    this.readAt,
    required this.createdAt,
  });
}

enum NotificationPriority { low, normal, high, critical }
```

```dart
// domain/repositories/notifications_repository.dart
abstract class NotificationsRepository {
  /// Obtiene notificaciones paginadas
  Future<Result<List<AppNotification>, Failure>> getNotifications({
    int limit = 20,
    int offset = 0,
    bool unreadOnly = false,
  });

  /// Cuenta no leídas (para badge)
  Future<Result<int, Failure>> getUnreadCount();

  /// Marca como leída(s)
  Future<Result<void, Failure>> markAsRead(List<int> ids);

  /// Marca todas como leídas
  Future<Result<void, Failure>> markAllAsRead();

  /// Elimina una notificación
  Future<Result<void, Failure>> delete(int id);

  /// Stream de notificaciones nuevas (realtime)
  Stream<AppNotification> get newNotifications;
}
```

### 2. Data Layer

```dart
// data/repositories/notifications_repository_impl.dart
class NotificationsRepositoryImpl implements NotificationsRepository {
  final SupabaseClient _supabase;
  final _newNotificationsController = StreamController<AppNotification>.broadcast();

  NotificationsRepositoryImpl(this._supabase) {
    _setupRealtimeSubscription();
  }

  void _setupRealtimeSubscription() {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) return;

    _supabase
      .channel('notifications:$userId')
      .onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'notifications',
        table: 'notifications',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'recipient_id',
          value: userId,
        ),
        callback: (payload) {
          final notification = _mapToEntity(payload.newRecord);
          _newNotificationsController.add(notification);
        },
      )
      .subscribe();
  }

  @override
  Future<Result<List<AppNotification>, Failure>> getNotifications({
    int limit = 20,
    int offset = 0,
    bool unreadOnly = false,
  }) async {
    try {
      final response = await _supabase.functions.invoke(
        'notifications-inbox',
        method: HttpMethod.get,
        queryParameters: {
          'limit': limit.toString(),
          'offset': offset.toString(),
          if (unreadOnly) 'unread_only': 'true',
        },
      );

      if (response.status != 200) {
        return Result.failure(ServerFailure(response.data['error']));
      }

      final notifications = (response.data['notifications'] as List)
          .map((json) => _mapToEntity(json))
          .toList();

      return Result.success(notifications);
    } catch (e) {
      return Result.failure(NetworkFailure(e.toString()));
    }
  }

  @override
  Future<Result<int, Failure>> getUnreadCount() async {
    try {
      final response = await _supabase.functions.invoke(
        'notifications-inbox/unread',
        method: HttpMethod.get,
      );

      return Result.success(response.data['unread_count'] as int);
    } catch (e) {
      return Result.failure(NetworkFailure(e.toString()));
    }
  }

  @override
  Future<Result<void, Failure>> markAsRead(List<int> ids) async {
    try {
      await _supabase.functions.invoke(
        'notifications-inbox/read',
        body: {'ids': ids},
      );
      return Result.success(null);
    } catch (e) {
      return Result.failure(NetworkFailure(e.toString()));
    }
  }

  @override
  Stream<AppNotification> get newNotifications => 
      _newNotificationsController.stream;

  AppNotification _mapToEntity(Map<String, dynamic> json) {
    return AppNotification(
      id: json['id'],
      title: json['title'],
      body: json['body'],
      priority: NotificationPriority.values.firstWhere(
        (p) => p.name == json['priority'],
        orElse: () => NotificationPriority.normal,
      ),
      category: json['category'],
      actionUrl: json['action_url'],
      data: json['data'] ?? {},
      readAt: json['read_at'] != null 
          ? DateTime.parse(json['read_at']) 
          : null,
      createdAt: DateTime.parse(json['created_at']),
    );
  }
}
```

### 3. Presentation Layer

```dart
// presentation/providers/notifications_provider.dart
@riverpod
class NotificationsNotifier extends _$NotificationsNotifier {
  @override
  AsyncValue<NotificationsState> build() {
    _listenToNewNotifications();
    return const AsyncValue.loading();
  }

  void _listenToNewNotifications() {
    final repo = ref.read(notificationsRepositoryProvider);
    repo.newNotifications.listen((notification) {
      // Agregar al inicio de la lista
      state.whenData((current) {
        state = AsyncValue.data(current.copyWith(
          notifications: [notification, ...current.notifications],
          unreadCount: current.unreadCount + 1,
        ));
      });
    });
  }

  Future<void> loadNotifications({bool refresh = false}) async {
    if (refresh) {
      state = const AsyncValue.loading();
    }

    final repo = ref.read(notificationsRepositoryProvider);
    final result = await repo.getNotifications();

    result.fold(
      (notifications) {
        state = AsyncValue.data(NotificationsState(
          notifications: notifications,
          unreadCount: notifications.where((n) => n.isUnread).length,
        ));
      },
      (failure) {
        state = AsyncValue.error(failure, StackTrace.current);
      },
    );
  }

  Future<void> markAsRead(int id) async {
    final repo = ref.read(notificationsRepositoryProvider);
    await repo.markAsRead([id]);
    
    state.whenData((current) {
      final updated = current.notifications.map((n) {
        if (n.id == id) {
          return n.copyWith(readAt: DateTime.now());
        }
        return n;
      }).toList();
      
      state = AsyncValue.data(current.copyWith(
        notifications: updated,
        unreadCount: current.unreadCount - 1,
      ));
    });
  }
}

class NotificationsState {
  final List<AppNotification> notifications;
  final int unreadCount;
  final bool hasMore;

  const NotificationsState({
    this.notifications = const [],
    this.unreadCount = 0,
    this.hasMore = true,
  });
}
```

### 4. UI Components

```dart
// presentation/widgets/notification_badge.dart
class NotificationBadge extends ConsumerWidget {
  const NotificationBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unreadCount = ref.watch(
      notificationsNotifierProvider.select(
        (state) => state.valueOrNull?.unreadCount ?? 0,
      ),
    );

    return IconButton(
      icon: Badge(
        isLabelVisible: unreadCount > 0,
        label: Text(unreadCount > 99 ? '99+' : unreadCount.toString()),
        child: const Icon(Icons.notifications_outlined),
      ),
      onPressed: () => context.push('/notifications'),
    );
  }
}
```

```dart
// presentation/views/notifications_list_view.dart
class NotificationsListView extends ConsumerWidget {
  const NotificationsListView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(notificationsNotifierProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notificaciones'),
        actions: [
          TextButton(
            onPressed: () => ref
                .read(notificationsNotifierProvider.notifier)
                .markAllAsRead(),
            child: const Text('Marcar todas leídas'),
          ),
        ],
      ),
      body: state.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (data) => RefreshIndicator(
          onRefresh: () => ref
              .read(notificationsNotifierProvider.notifier)
              .loadNotifications(refresh: true),
          child: ListView.builder(
            itemCount: data.notifications.length,
            itemBuilder: (context, index) {
              final notification = data.notifications[index];
              return NotificationTile(
                notification: notification,
                onTap: () => _handleTap(context, ref, notification),
              );
            },
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context, WidgetRef ref, AppNotification notification) {
    // Marcar como leída
    if (notification.isUnread) {
      ref.read(notificationsNotifierProvider.notifier).markAsRead(notification.id);
    }

    // Navegar si tiene action_url
    if (notification.actionUrl != null) {
      context.push(notification.actionUrl!);
    }
  }
}
```

```dart
// presentation/widgets/notification_tile.dart
class NotificationTile extends StatelessWidget {
  final AppNotification notification;
  final VoidCallback onTap;

  const NotificationTile({
    required this.notification,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    
    return ListTile(
      leading: _buildPriorityIcon(),
      title: Text(
        notification.title,
        style: notification.isUnread 
            ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)
            : theme.textTheme.titleMedium,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            notification.body,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          Text(
            _formatTime(notification.createdAt),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
      ),
      trailing: notification.isUnread
          ? Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
            )
          : null,
      onTap: onTap,
    );
  }

  Widget _buildPriorityIcon() {
    final (icon, color) = switch (notification.priority) {
      NotificationPriority.critical => (Icons.error, Colors.red),
      NotificationPriority.high => (Icons.warning, Colors.orange),
      NotificationPriority.normal => (Icons.info, Colors.blue),
      NotificationPriority.low => (Icons.info_outline, Colors.grey),
    };

    return Icon(icon, color: color);
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    final diff = now.difference(time);

    if (diff.inMinutes < 60) {
      return 'Hace ${diff.inMinutes} min';
    } else if (diff.inHours < 24) {
      return 'Hace ${diff.inHours} horas';
    } else if (diff.inDays < 7) {
      return 'Hace ${diff.inDays} días';
    } else {
      return DateFormat('dd/MM/yyyy').format(time);
    }
  }
}
```

## Deep Linking

Cuando una notificación tiene `action_url`, la app navega a esa ruta:

| action_url | Destino |
|------------|---------|
| `/piscinas/123/reportar` | Pantalla de nuevo reporte para piscina 123 |
| `/reportes/456` | Detalle del reporte 456 |
| `/piscinas` | Lista de piscinas |

## Push Notifications (Futuro)

Para notificaciones push cuando la app está cerrada:

1. Integrar Firebase Cloud Messaging
2. Enviar FCM token al backend
3. El canal `push` en `notify` enviará a FCM
4. Manejar notificaciones en `FirebaseMessaging.onMessage`

## Archivos a Crear

```
lib/
├── domain/
│   ├── entities/
│   │   └── notification.dart
│   └── repositories/
│       └── notifications_repository.dart
├── data/
│   └── repositories/
│       └── notifications_repository_impl.dart
└── presentation/
    ├── providers/
    │   └── notifications_provider.dart
    ├── views/
    │   └── notifications_list_view.dart
    └── widgets/
        ├── notification_badge.dart
        └── notification_tile.dart
```

## TODO

- [ ] Crear entidad `AppNotification`
- [ ] Implementar `NotificationsRepository`
- [ ] Crear provider con Riverpod
- [ ] Widget `NotificationBadge` para AppBar
- [ ] Pantalla `NotificationsListView`
- [ ] Suscripción Realtime para nuevas notificaciones
- [ ] Deep linking desde notificaciones
- [ ] Integración FCM para push (fase 2)
- [ ] Sonido/vibración para notificaciones críticas
