// test/domain/entities/notification_test.dart
//
// Tests unitarios para la entidad AppNotification.

import 'package:flutter_test/flutter_test.dart';
import 'package:gpg/domain/entities/entities.dart';

void main() {
  group('[ENTITY] AppNotification', () {
    late AppNotification notification;
    late DateTime now;

    setUp(() {
      now = DateTime.now();
      notification = AppNotification(
        id: 1,
        recipientId: 'user-123',
        title: 'Test Notification',
        body: 'This is a test notification body',
        priority: NotificationPriority.normal,
        category: 'tareas',
        actionUrl: '/tasks/123',
        data: const {'task_id': 123},
        status: NotificationStatus.sent,
        createdAt: now,
        readAt: null,
      );
    });

    group('isRead', () {
      test('returns false when status is not read and readAt is null', () {
        expect(notification.isRead, isFalse);
      });

      test('returns true when status is read', () {
        final readNotification = notification.copyWith(
          status: NotificationStatus.read,
        );

        expect(readNotification.isRead, isTrue);
      });

      test('returns true when readAt is set', () {
        final readNotification = notification.copyWith(
          readAt: DateTime.now(),
        );

        expect(readNotification.isRead, isTrue);
      });
    });

    group('isHighPriority', () {
      test('returns false for low priority', () {
        final lowPriority = notification.copyWith(
          priority: NotificationPriority.low,
        );

        expect(lowPriority.isHighPriority, isFalse);
      });

      test('returns false for normal priority', () {
        expect(notification.isHighPriority, isFalse);
      });

      test('returns true for high priority', () {
        final highPriority = notification.copyWith(
          priority: NotificationPriority.high,
        );

        expect(highPriority.isHighPriority, isTrue);
      });

      test('returns true for critical priority', () {
        final critical = notification.copyWith(
          priority: NotificationPriority.critical,
        );

        expect(critical.isHighPriority, isTrue);
      });
    });

    group('copyWith', () {
      test('creates new instance with updated fields', () {
        final updated = notification.copyWith(
          title: 'Updated Title',
          status: NotificationStatus.read,
        );

        expect(updated.title, equals('Updated Title'));
        expect(updated.status, equals(NotificationStatus.read));
        // Other fields should remain the same
        expect(updated.id, equals(notification.id));
        expect(updated.body, equals(notification.body));
      });

      test('preserves original when no changes', () {
        final copy = notification.copyWith();

        expect(copy, equals(notification));
      });
    });

    group('fromJson', () {
      test('parses valid JSON correctly', () {
        final json = {
          'id': 42,
          'recipient_id': 'user-456',
          'title': 'JSON Notification',
          'body': 'Body from JSON',
          'priority': 'high',
          'category': 'reportes',
          'action_url': '/reports/42',
          'data': {'report_id': 42},
          'status': 'sent',
          'created_at': '2026-02-01T10:30:00.000Z',
          'read_at': null,
        };

        final parsed = AppNotification.fromJson(json);

        expect(parsed.id, equals(42));
        expect(parsed.recipientId, equals('user-456'));
        expect(parsed.title, equals('JSON Notification'));
        expect(parsed.body, equals('Body from JSON'));
        expect(parsed.priority, equals(NotificationPriority.high));
        expect(parsed.category, equals('reportes'));
        expect(parsed.actionUrl, equals('/reports/42'));
        expect(parsed.data, equals({'report_id': 42}));
        expect(parsed.status, equals(NotificationStatus.sent));
        expect(parsed.readAt, isNull);
      });

      test('parses read_at when present', () {
        final json = {
          'id': 1,
          'recipient_id': 'user-123',
          'title': 'Title',
          'body': 'Body',
          'priority': 'normal',
          'category': null,
          'action_url': null,
          'data': null,
          'status': 'read',
          'created_at': '2026-02-01T10:00:00.000Z',
          'read_at': '2026-02-01T10:30:00.000Z',
        };

        final parsed = AppNotification.fromJson(json);

        expect(parsed.readAt, isNotNull);
        expect(parsed.status, equals(NotificationStatus.read));
      });

      test('handles unknown priority gracefully', () {
        final json = {
          'id': 1,
          'recipient_id': 'user-123',
          'title': 'Title',
          'body': 'Body',
          'priority': 'unknown_priority',
          'category': null,
          'action_url': null,
          'data': null,
          'status': 'sent',
          'created_at': '2026-02-01T10:00:00.000Z',
          'read_at': null,
        };

        final parsed = AppNotification.fromJson(json);

        expect(parsed.priority, equals(NotificationPriority.normal));
      });

      test('handles unknown status gracefully', () {
        final json = {
          'id': 1,
          'recipient_id': 'user-123',
          'title': 'Title',
          'body': 'Body',
          'priority': 'normal',
          'category': null,
          'action_url': null,
          'data': null,
          'status': 'unknown_status',
          'created_at': '2026-02-01T10:00:00.000Z',
          'read_at': null,
        };

        final parsed = AppNotification.fromJson(json);

        expect(parsed.status, equals(NotificationStatus.pending));
      });
    });

    group('equality', () {
      test('two notifications with same props are equal', () {
        final other = AppNotification(
          id: 1,
          recipientId: 'user-123',
          title: 'Test Notification',
          body: 'This is a test notification body',
          priority: NotificationPriority.normal,
          category: 'tareas',
          actionUrl: '/tasks/123',
          data: const {'task_id': 123},
          status: NotificationStatus.sent,
          createdAt: now,
          readAt: null,
        );

        expect(notification, equals(other));
      });

      test('two notifications with different ids are not equal', () {
        final other = notification.copyWith(id: 999);

        expect(notification, isNot(equals(other)));
      });
    });
  });

  group('[ENUM] NotificationPriority', () {
    test('fromString parses all values', () {
      expect(
        NotificationPriority.fromString('low'),
        equals(NotificationPriority.low),
      );
      expect(
        NotificationPriority.fromString('normal'),
        equals(NotificationPriority.normal),
      );
      expect(
        NotificationPriority.fromString('high'),
        equals(NotificationPriority.high),
      );
      expect(
        NotificationPriority.fromString('critical'),
        equals(NotificationPriority.critical),
      );
    });

    test('fromString returns normal for unknown value', () {
      expect(
        NotificationPriority.fromString('unknown'),
        equals(NotificationPriority.normal),
      );
    });
  });

  group('[ENUM] NotificationStatus', () {
    test('fromString parses all values', () {
      expect(
        NotificationStatus.fromString('pending'),
        equals(NotificationStatus.pending),
      );
      expect(
        NotificationStatus.fromString('processing'),
        equals(NotificationStatus.processing),
      );
      expect(
        NotificationStatus.fromString('sent'),
        equals(NotificationStatus.sent),
      );
      expect(
        NotificationStatus.fromString('partial'),
        equals(NotificationStatus.partial),
      );
      expect(
        NotificationStatus.fromString('failed'),
        equals(NotificationStatus.failed),
      );
      expect(
        NotificationStatus.fromString('read'),
        equals(NotificationStatus.read),
      );
    });

    test('fromString returns pending for unknown value', () {
      expect(
        NotificationStatus.fromString('unknown'),
        equals(NotificationStatus.pending),
      );
    });
  });

  group('[ENUM] NotificationChannel', () {
    test('fromString parses all values', () {
      expect(
        NotificationChannel.fromString('inapp'),
        equals(NotificationChannel.inapp),
      );
      expect(
        NotificationChannel.fromString('push'),
        equals(NotificationChannel.push),
      );
      expect(
        NotificationChannel.fromString('email'),
        equals(NotificationChannel.email),
      );
      expect(
        NotificationChannel.fromString('whatsapp'),
        equals(NotificationChannel.whatsapp),
      );
      expect(
        NotificationChannel.fromString('sms'),
        equals(NotificationChannel.sms),
      );
    });

    test('fromString returns inapp for unknown value', () {
      expect(
        NotificationChannel.fromString('unknown'),
        equals(NotificationChannel.inapp),
      );
    });
  });
}
