/// Entidades del dominio para GPGustagua.
///
/// La mayoría de modelos se importan desde gustagua_core.
/// Solo se definen localmente los que requieren estado específico de mobile.
library;

// ════════════════════════════════════════════════════════════════════════════
// MODELOS LOCALES (específicos de GPG-Mobile)
// ════════════════════════════════════════════════════════════════════════════

/// Estado de sincronización de catálogos (solo local)
export 'catalog_sync_info.dart';

/// Fotos con referencia a File local (solo mobile)
export 'photo_item.dart';

/// Foto de reporte del servidor con su ciclo de archivo (estado_archivo)
export 'report_photo.dart';

/// Reporte draft con estado local (draft/pending/uploading)
export 'report.dart';

/// Item de medición para drafts locales
export 'report_medicion_item.dart';

// ════════════════════════════════════════════════════════════════════════════
// RE-EXPORTAR DESDE CORE (modelos compartidos)
// ════════════════════════════════════════════════════════════════════════════

export 'package:gustagua_core/gustagua_core.dart'
    show
        // Clients
        Cuenta,
        TipoCuenta,
        // Pileteria
        Piscina,
        Propiedad,
        PropiedadPiscina,
        PropiedadMedicion,
        Tarea,
        TareaPiscina,
        TipoFrecuencia,
        MedicionTipo,
        MedicionRangos,
        MedicionEstado,
        MedicionEstadoUtils,
        Reporte,
        ReporteMedicion,
        ReporteImagen,
        ReporteItem,
        ReporteTarea,
        EstadoReporte,
        ProductoUsado,
        // Stock
        Item,
        Marca,
        Categoria,
        UnidadMedida,
        // Common
        EntityBase,
        Activatable,
        // Notifications
        AppNotification,
        NotificationPriority,
        NotificationStatus,
        NotificationChannel;
