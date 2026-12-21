// test/presentation/notifications/notifications_viewmodel_test.dart
//
// Tests unitarios para NotificationsViewModel.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/entities.dart';
import 'package:gpg/domain/repositories/notification_repository.dart';
import 'package:gpg/infra/notifications/notification_sync_service.dart';
import 'package:gpg/presentation/features/notifications/viewmodels/notifications_viewmodel.dart';

// Mock del repositorio
class MockNotificationRepository implements NotificationRepository {
  List<AppNotification> notificationsToReturn = [];
  int unreadCountToReturn = 0;
  bool shouldThrow = false;
  int markAsReadCallCount = 0;
  int markAllAsReadCallCount = 0;

  @override
  Future<List<AppNotification>> getUnreadNotifications({int limit = 50}) async {
    if (shouldThrow) throw Exception('Mock error');
    return notificationsToReturn.where((n) => !n.isRead).take(limit).toList();
  }

  @override
  Future<List<AppNotification>> getAllNotifications({
    int limit = 50,
    int offset = 0,
  }) async {
    if (shouldThrow) throw Exception('Mock error');
    return notificationsToReturn.skip(offset).take(limit).toList();
  }

  @override
  Future<int> getUnreadCount() async {
    if (shouldThrow) throw Exception('Mock error');
    return unreadCountToReturn;
  }

  @override
  Future<bool> markAsRead(int notificationId) async {
    markAsReadCallCount++;
    if (shouldThrow) throw Exception('Mock error');
    return true;
  }

  @override
  Future<int> markAllAsRead() async {
    markAllAsReadCallCount++;
    if (shouldThrow) throw Exception('Mock error');
    return notificationsToReturn.where((n) => !n.isRead).length;
  }

  @override
  Stream<AppNotification> watchNotifications() => const Stream.empty();

  @override
  Stream<int> watchUnreadCount() => Stream.value(unreadCountToReturn);

  @override
  Future<bool> deleteNotification(int notificationId) async {
    if (shouldThrow) throw Exception('Mock error');
    return true;
  }

  @override
  Future<int> deleteAllNotifications() async {
    if (shouldThrow) throw Exception('Mock error');
    final count = notificationsToReturn.length;
    notificationsToReturn.clear();
    return count;
  }

  @override
  Future<int> deleteReadNotifications() async {
    if (shouldThrow) throw Exception('Mock error');
    final readCount = notificationsToReturn.where((n) => n.isRead).length;
    notificationsToReturn.removeWhere((n) => n.isRead);
    return readCount;
  }

  @override
  Future<void> dispose() async {}
}

// Mock del sync service
class MockNotificationSyncService implements NotificationSyncService {
  int _unreadCount = 0;
  final _unreadCountController = StreamController<int>.broadcast();
  final _newNotificationController = StreamController<AppNotification>.broadcast();

  @override
  int get unreadCount => _unreadCount;

  @override
  Stream<int> get unreadCountStream => _unreadCountController.stream;

  @override
  Stream<AppNotification> get newNotificationStream =>
      _newNotificationController.stream;

  @override
  bool get isActive => true;

  void setUnreadCount(int count) {
    _unreadCount = count;
    _unreadCountController.add(count);
  }

  void emitNewNotification(AppNotification notification) {
    _newNotificationController.add(notification);
  }

  @override
  void decrementUnreadCount([int by = 1]) {
    _unreadCount = (_unreadCount - by).clamp(0, 999);
    _unreadCountController.add(_unreadCount);
  }

  @override
  void incrementUnreadCount([int by = 1]) {
    _unreadCount = (_unreadCount + by).clamp(0, 999);
    _unreadCountController.add(_unreadCount);
  }

  @override
  void markAllAsReadLocally() {
    _unreadCount = 0;
    _unreadCountController.add(0);
  }

  @override
  Future<void> initialize(String userId) async {}

  @override
  Future<void> refresh() async {}

  @override
  void pause() {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> dispose() async {
    await _unreadCountController.close();
    await _newNotificationController.close();
  }
}

void main() {
  group('[VM] NotificationsViewModel', () {
    late MockNotificationRepository repository;
    late MockNotificationSyncService syncService;
    late NotificationsViewModel viewModel;

    final testNotifications = List.generate(
      25,
      (i) => AppNotification(
        id: i + 1,
        recipientId: 'user-123',
        title: 'Notification ${i + 1}',
        body: 'Body ${i + 1}',
        priority: i % 4 == 0
            ? NotificationPriority.high
            : NotificationPriority.normal,
        category: i % 2 == 0 ? 'tareas' : 'reportes',
        actionUrl: null,
        data: null,
        status: i < 5 ? NotificationStatus.sent : NotificationStatus.read,
        createdAt: DateTime.now().subtract(Duration(hours: i)),
        readAt: i < 5 ? null : DateTime.now(),
      ),
    );

    setUp(() {
      repository = MockNotificationRepository();
      syncService = MockNotificationSyncService();
      viewModel = NotificationsViewModel(
        repository: repository,
        syncService: syncService,
      );
    });

    tearDown(() {
      viewModel.dispose();
      syncService.dispose();
    });

    group('initial state', () {
      test('starts with initial load state', () {
        expect(viewModel.loadState, equals(NotificationsLoadState.initial));
        expect(viewModel.notifications, isEmpty);
        expect(viewModel.hasMore, isTrue);
      });
    });

    group('init', () {
      test('loads initial notifications', () async {
        repository.notificationsToReturn = testNotifications;
        syncService.setUnreadCount(5);

        await viewModel.init();

        expect(viewModel.loadState, equals(NotificationsLoadState.loaded));
        expect(viewModel.notifications.length, equals(20)); // pageSize
        expect(viewModel.unreadCount, equals(5));
        expect(viewModel.hasMore, isTrue);
      });

      test('sets hasMore to false when less than pageSize returned', () async {
        repository.notificationsToReturn = testNotifications.take(10).toList();

        await viewModel.init();

        expect(viewModel.notifications.length, equals(10));
        expect(viewModel.hasMore, isFalse);
      });

      test('handles error during initial load', () async {
        repository.shouldThrow = true;

        await viewModel.init();

        expect(viewModel.loadState, equals(NotificationsLoadState.error));
        expect(viewModel.errorMessage, isNotNull);
      });
    });

    group('loadMore', () {
      test('loads next page of notifications', () async {
        repository.notificationsToReturn = testNotifications;
        await viewModel.init();

        await viewModel.loadMore();

        expect(viewModel.notifications.length, equals(25)); // 20 + 5
        expect(viewModel.hasMore, isFalse); // Less than pageSize
      });

      test('does not load when already loading', () async {
        repository.notificationsToReturn = testNotifications;
        await viewModel.init();

        // Start loading but don't await
        unawaited(viewModel.loadMore());

        // Try to load again immediately
        await viewModel.loadMore();

        // Should only have loaded once (initial + one more)
        expect(viewModel.notifications.length, equals(25));
      });

      test('does not load when hasMore is false', () async {
        repository.notificationsToReturn = testNotifications.take(10).toList();
        await viewModel.init();

        expect(viewModel.hasMore, isFalse);

        final countBefore = viewModel.notifications.length;
        await viewModel.loadMore();

        expect(viewModel.notifications.length, equals(countBefore));
      });
    });

    group('refresh', () {
      test('reloads notifications from beginning', () async {
        repository.notificationsToReturn = testNotifications;
        await viewModel.init();
        await viewModel.loadMore(); // Load more

        // Change data
        repository.notificationsToReturn = testNotifications.take(5).toList();

        await viewModel.refresh();

        expect(viewModel.notifications.length, equals(5));
      });
    });

    group('markAsRead', () {
      test('optimistically updates notification status', () async {
        repository.notificationsToReturn = testNotifications;
        syncService.setUnreadCount(5);
        await viewModel.init();

        final unreadNotification = viewModel.notifications
            .firstWhere((n) => !n.isRead);

        await viewModel.markAsRead(unreadNotification.id);

        final updated = viewModel.notifications
            .firstWhere((n) => n.id == unreadNotification.id);
        expect(updated.isRead, isTrue);
        expect(syncService.unreadCount, equals(4));
      });

      test('calls repository markAsRead', () async {
        repository.notificationsToReturn = testNotifications;
        await viewModel.init();

        final unreadNotification = viewModel.notifications
            .firstWhere((n) => !n.isRead);

        await viewModel.markAsRead(unreadNotification.id);

        expect(repository.markAsReadCallCount, equals(1));
      });

      test('does nothing for already read notification', () async {
        repository.notificationsToReturn = testNotifications;
        syncService.setUnreadCount(5);
        await viewModel.init();

        final readNotification = viewModel.notifications
            .firstWhere((n) => n.isRead);

        await viewModel.markAsRead(readNotification.id);

        // Should not decrement since it was already read
        expect(syncService.unreadCount, equals(5));
      });
    });

    group('markAllAsRead', () {
      test('optimistically marks all as read', () async {
        repository.notificationsToReturn = testNotifications;
        syncService.setUnreadCount(5);
        await viewModel.init();

        await viewModel.markAllAsRead();

        final hasUnread = viewModel.notifications.any((n) => !n.isRead);
        expect(hasUnread, isFalse);
        expect(syncService.unreadCount, equals(0));
      });

      test('calls repository markAllAsRead', () async {
        repository.notificationsToReturn = testNotifications;
        await viewModel.init();

        await viewModel.markAllAsRead();

        expect(repository.markAllAsReadCallCount, equals(1));
      });
    });

    group('realtime updates', () {
      test('updates unread count when sync service emits', () async {
        await viewModel.init();

        syncService.setUnreadCount(10);
        await Future.delayed(Duration.zero);

        expect(viewModel.unreadCount, equals(10));
      });

      test('prepends new notification when received', () async {
        repository.notificationsToReturn = testNotifications.take(5).toList();
        await viewModel.init();

        final newNotification = AppNotification(
          id: 999,
          recipientId: 'user-123',
          title: 'New Notification',
          body: 'Just arrived!',
          priority: NotificationPriority.high,
          category: 'system',
          actionUrl: null,
          data: null,
          status: NotificationStatus.sent,
          createdAt: DateTime.now(),
          readAt: null,
        );

        syncService.emitNewNotification(newNotification);
        await Future.delayed(Duration.zero);

        expect(viewModel.notifications.first.id, equals(999));
        expect(viewModel.notifications.first.title, equals('New Notification'));
      });
    });
  });
}
