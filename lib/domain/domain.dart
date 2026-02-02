/// Domain layer - Lógica de negocio, repositorios y value objects.
library;

// Core
export 'core/result.dart';

// Entities - re-exporta desde entities barrel
export 'entities/entities.dart' show AppNotification, NotificationPriority, NotificationStatus, NotificationChannel;

// Repositories
export 'repositories/auth_repository.dart';
export 'repositories/catalog_repository.dart';
export 'repositories/notification_repository.dart';
export 'repositories/queue_repository.dart';
export 'repositories/report_repository.dart';

// Services
export 'services/task_scheduling_service.dart';
