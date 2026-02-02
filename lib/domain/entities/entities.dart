/// Entidades del dominio para GPGustagua.
library;

export 'catalog_sync_info.dart';
export 'cuenta.dart';
export 'medicion.dart';
export 'photo_item.dart';
export 'piscina.dart';
export 'producto.dart';
export 'propiedad.dart';
export 'report.dart';
export 'tarea.dart';

// Re-exportar de core
export 'package:gustagua_core/gustagua_core.dart'
    show AppNotification, NotificationPriority, NotificationStatus, NotificationChannel;
