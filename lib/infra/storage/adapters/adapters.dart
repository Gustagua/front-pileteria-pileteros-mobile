/// Modelos Hive para almacenamiento local.
/// 
/// Estos modelos son específicos para la persistencia local con Hive.
/// Se mapean desde/hacia los modelos del dominio.
library;

// Contratos base
export 'hive_model_contract.dart';

// Modelos de catálogos (sincronizados con servidor)
export 'account_model.dart';
export 'piscina_model.dart';
export 'tarea_model.dart';
export 'worker_profile_model.dart';
export 'propiedad_model.dart';
export 'producto_model.dart';
export 'categoria_model.dart';
export 'marca_model.dart';
export 'unidad_medida_model.dart';
export 'medicion_tipo_model.dart';

// Modelos de relaciones
export 'tarea_piscina_model.dart';
export 'propiedad_piscina_model.dart';
export 'user_cuenta_model.dart';
export 'propiedad_medicion_model.dart';

// Modelos locales (sin entidad remota)
export 'report_draft_model.dart';
export 'queue_item_model.dart';
export 'task_config_model.dart';
export 'sync_state_model.dart';
export 'session_model.dart';
export 'user_preferences_model.dart';
export 'report_detail_cache_model.dart';
