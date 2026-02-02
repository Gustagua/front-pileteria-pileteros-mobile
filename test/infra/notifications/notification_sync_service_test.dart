// test/infra/notifications/notification_sync_service_test.dart
//
// Tests unitarios para NotificationSyncService.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg_mobile/domain/entities/notification.dart';
import 'package:gpg_mobile/infra/logging/logger_port.dart';
import 'package:gpg_mobile/infra/notifications/notification_sync_service.dart';

void main() {
  group('[SERVICE] NotificationSyncService', () {
    late NotificationSyncService service;
    late _TestLogger logger;

    setUp(() {
      logger = _TestLogger();
      service = NotificationSyncService(
        logger: logger,
        pollInterval: const Duration(milliseconds: 100), // Fast for tests
      );
    });

    tearDown(() async {
      await service.dispose();
    });

    group('initial state', () {
      test('starts inactive', () {
        expect(service.isActive, isFalse);
        expect(service.unreadCount, equals(0));
      });
    });

    group('unreadCount management', () {
      test('decrementUnreadCount reduces count and clamps to 0', () async {
        // Start with default 0
        expect(service.unreadCount, equals(0));
        
        // Decrement should clamp to 0 (can't go negative)
        service.decrementUnreadCount(1);
        expect(service.unreadCount, equals(0));
        
        service.decrementUnreadCount(5);
        expect(service.unreadCount, equals(0));
      });

      test('decrementUnreadCount emits to stream', () async {
        final counts = <int>[];
        final subscription = service.unreadCountStream.listen(counts.add);

        service.decrementUnreadCount(1);
        await Future.delayed(Duration.zero);

        expect(counts, contains(0));

        await subscription.cancel();
      });

      test('markAllAsReadLocally sets count to 0', () async {
        service.markAllAsReadLocally();

        expect(service.unreadCount, equals(0));
      });

      test('markAllAsReadLocally emits 0 to stream', () async {
        final counts = <int>[];
        final subscription = service.unreadCountStream.listen(counts.add);

        service.markAllAsReadLocally();
        await Future.delayed(Duration.zero);

        expect(counts.last, equals(0));

        await subscription.cancel();
      });
    });

    group('streams', () {
      test('unreadCountStream is broadcast', () {
        // Should be able to add multiple listeners
        final sub1 = service.unreadCountStream.listen((_) {});
        final sub2 = service.unreadCountStream.listen((_) {});

        expect(sub1, isNotNull);
        expect(sub2, isNotNull);

        sub1.cancel();
        sub2.cancel();
      });

      test('newNotificationStream is broadcast', () {
        final sub1 = service.newNotificationStream.listen((_) {});
        final sub2 = service.newNotificationStream.listen((_) {});

        expect(sub1, isNotNull);
        expect(sub2, isNotNull);

        sub1.cancel();
        sub2.cancel();
      });
    });

    group('pause/resume', () {
      test('pause stops polling', () {
        service.pause();
        // No error should be thrown
        expect(service.isActive, isFalse);
      });

      test('resume after pause without init does nothing', () async {
        service.pause();
        await service.resume();
        
        // Should not crash and remain inactive
        expect(service.isActive, isFalse);
      });
    });

    group('refresh', () {
      test('refresh without init does nothing', () async {
        await service.refresh();
        
        // Should not crash
        expect(service.isActive, isFalse);
      });
    });

    group('dispose', () {
      test('dispose cleans up resources', () async {
        await service.dispose();

        // Streams should be closed - this will throw if we try to add
        expect(
          () => service.decrementUnreadCount(1),
          throwsStateError,
        );
      });
    });
  });
}

/// Logger de prueba que captura logs.
class _TestLogger implements LoggerPort {
  final List<String> debugLogs = [];
  final List<String> infoLogs = [];
  final List<String> warnLogs = [];
  final List<String> errorLogs = [];

  @override
  void debug(String message, {Map<String, dynamic>? ctx}) {
    debugLogs.add(message);
  }

  @override
  void info(String message, {Map<String, dynamic>? ctx}) {
    infoLogs.add(message);
  }

  @override
  void warn(String message, {Map<String, dynamic>? ctx}) {
    warnLogs.add(message);
  }

  @override
  void error(
    String message, {
    Object? exception,
    StackTrace? stackTrace,
    Map<String, dynamic>? ctx,
  }) {
    errorLogs.add(message);
  }
}
