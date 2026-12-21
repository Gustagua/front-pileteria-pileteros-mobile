/// Configuración de Hive para GPGustagua.
/// 
/// Gestiona la inicialización de boxes cifradas y no cifradas para
/// funcionamiento offline-first.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'adapters/adapters.dart';
import '../sync/queue/queue_status.dart';
import '../sync/queue/models/visita_queue_item.dart';
import '../sync/queue/models/stock_usage_queue_item.dart';
import '../sync/queue/models/notification_retry_item.dart';
import '../sync/queue/models/add_product_queue_item.dart';
import '../sync/queue/models/report_queue_item.dart';
import '../cache/visita_state_cache.dart';
import '../cache/notification_local_cache.dart';

/// Nombres de boxes.
abstract class HiveBoxes {
  static const catalogs = 'catalogs_box';
  static const relations = 'catalog_relations_box';
  static const drafts = 'report_drafts_box';
  static const queue = 'report_queue_box';
  // Cola única del motor de sincronización nuevo (SyncJob como JSON, cifrada).
  static const syncJobs = 'sync_jobs_box';
  static const mappings = 'mappings';
  static const detailCache = 'report_detail_cache_box';
  static const settings = 'settings_box';
  static const session = 'session_box';

  // Colas modulares (nuevas)
  static const visitaQueue = 'visita_queue_box';
  static const stockUsageQueue = 'stock_usage_queue_box';
  static const notificationRetryQueue = 'notification_retry_queue_box';
  static const addProductQueue = 'add_product_queue_box';
  static const reportQueue = 'report_queue_modular_box';
  
  // Caches locales (estado UI offline)
  static const visitaState = 'visita_state_box';
  static const notificationStateCache = 'notification_state_cache_box';
  static const notificationBatchCache = 'notification_batch_cache_box';
}

/// Versión actual del schema Hive.
/// Incrementar cuando se cambie la estructura de modelos.
const int hiveSchemaVersion = 1;

/// Configuración e inicialización de Hive.
class HiveConfig {
  HiveConfig._();
  static final instance = HiveConfig._();

  bool _initialized = false;
  Uint8List? _encryptionKey;

  // Boxes públicas
  Box<dynamic>? _catalogsBox;
  Box<dynamic>? _relationsBox;
  Box<dynamic>? _settingsBox;
  Box<dynamic>? _detailCacheBox;
  
  // Boxes cifradas
  Box<dynamic>? _draftsBox;
  Box<dynamic>? _queueBox;
  Box<dynamic>? _sessionBox;
  
  // Colas modulares (cifradas)
  Box<VisitaQueueItem>? _visitaQueueBox;
  Box<StockUsageQueueItem>? _stockUsageQueueBox;
  Box<NotificationRetryItem>? _notificationRetryQueueBox;
  Box<AddProductQueueItem>? _addProductQueueBox;
  Box<ReportQueueItem>? _reportQueueBox;
  
  // Caches locales (cifrados)
  Box<VisitaActiva>? _visitaStateBox;
  Box<NotificationLocalState>? _notificationStateCacheBox;
  Box<NotificationBatchAction>? _notificationBatchCacheBox;

  bool get isInitialized => _initialized;
  bool get isUnlocked => _encryptionKey != null;

  Box<dynamic> get catalogsBox => _catalogsBox!;
  Box<dynamic> get relationsBox => _relationsBox!;
  Box<dynamic> get settingsBox => _settingsBox!;
  Box<dynamic> get detailCacheBox => _detailCacheBox!;
  Box<dynamic> get draftsBox => _draftsBox!;
  Box<dynamic> get queueBox => _queueBox!;
  Box<dynamic> get sessionBox => _sessionBox!;
  
  // Getters para colas modulares
  Box<VisitaQueueItem> get visitaQueueBox => _visitaQueueBox!;
  Box<StockUsageQueueItem> get stockUsageQueueBox => _stockUsageQueueBox!;
  Box<NotificationRetryItem> get notificationRetryQueueBox => _notificationRetryQueueBox!;
  Box<AddProductQueueItem> get addProductQueueBox => _addProductQueueBox!;
  Box<ReportQueueItem> get reportQueueBox => _reportQueueBox!;
  
  // Getters para caches locales
  Box<VisitaActiva> get visitaStateBox => _visitaStateBox!;
  Box<NotificationLocalState> get notificationStateCacheBox => _notificationStateCacheBox!;
  Box<NotificationBatchAction> get notificationBatchCacheBox => _notificationBatchCacheBox!;

  /// Inicializa Hive con adaptadores y boxes no cifradas.
  /// Llamar al inicio de la app.
  Future<void> initialize() async {
    if (_initialized) return;

    await Hive.initFlutter();
    _registerAdapters();
    await _openPublicBoxes();
    
    _initialized = true;
  }

  /// Registra todos los type adapters.
  void _registerAdapters() {
    // Catálogos principales (0-9)
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(AccountModelAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(PiscinaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(TareaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(4)) {
      Hive.registerAdapter(WorkerProfileModelAdapter());
    }
    if (!Hive.isAdapterRegistered(5)) {
      Hive.registerAdapter(PropiedadModelAdapter());
    }

    // Reportes y drafts (10-19)
    if (!Hive.isAdapterRegistered(10)) {
      Hive.registerAdapter(ReportDraftModelAdapter());
    }
    if (!Hive.isAdapterRegistered(11)) {
      Hive.registerAdapter(DraftPropiedadItemAdapter());
    }
    if (!Hive.isAdapterRegistered(12)) {
      Hive.registerAdapter(DraftTareaItemAdapter());
    }
    if (!Hive.isAdapterRegistered(13)) {
      Hive.registerAdapter(DraftProductoItemAdapter());
    }
    if (!Hive.isAdapterRegistered(14)) {
      Hive.registerAdapter(DraftMedicionItemAdapter());
    }
    if (!Hive.isAdapterRegistered(15)) {
      Hive.registerAdapter(QueueItemModelAdapter());
    }
    if (!Hive.isAdapterRegistered(17)) {
      Hive.registerAdapter(QueueItemTypeAdapter());
    }
    if (!Hive.isAdapterRegistered(18)) {
      Hive.registerAdapter(QueueItemStatusAdapter());
    }
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter());
    }

    // Relaciones (20-29)
    if (!Hive.isAdapterRegistered(20)) {
      Hive.registerAdapter(TareaPiscinaModelAdapter());
    }
    // typeId 21 was TaskConfigModel, now removed (unified into TareaPiscinaModel)
    if (!Hive.isAdapterRegistered(22)) {
      Hive.registerAdapter(PropiedadPiscinaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(23)) {
      Hive.registerAdapter(UserCuentaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(24)) {
      Hive.registerAdapter(PropiedadMedicionModelAdapter());
    }

    // Configuración y sesión (30-39)
    if (!Hive.isAdapterRegistered(30)) {
      Hive.registerAdapter(SyncStateModelAdapter());
    }
    if (!Hive.isAdapterRegistered(31)) {
      Hive.registerAdapter(SessionModelAdapter());
    }
    if (!Hive.isAdapterRegistered(32)) {
      Hive.registerAdapter(UserPreferencesModelAdapter());
    }

    // Cache (40-49)
    if (!Hive.isAdapterRegistered(40)) {
      Hive.registerAdapter(ReportDetailCacheModelAdapter());
    }

    // Stock (50-59)
    if (!Hive.isAdapterRegistered(50)) {
      Hive.registerAdapter(ProductoModelAdapter());
    }
    if (!Hive.isAdapterRegistered(51)) {
      Hive.registerAdapter(CategoriaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(52)) {
      Hive.registerAdapter(MarcaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(53)) {
      Hive.registerAdapter(UnidadMedidaModelAdapter());
    }
    if (!Hive.isAdapterRegistered(54)) {
      Hive.registerAdapter(MedicionTipoModelAdapter());
    }

    // Colas modulares (60-69)
    if (!Hive.isAdapterRegistered(60)) {
      Hive.registerAdapter(VisitaQueueItemAdapter());
    }
    if (!Hive.isAdapterRegistered(61)) {
      Hive.registerAdapter(StockUsageQueueItemAdapter());
    }
    if (!Hive.isAdapterRegistered(62)) {
      Hive.registerAdapter(NotificationRetryItemAdapter());
    }
    if (!Hive.isAdapterRegistered(63)) {
      Hive.registerAdapter(NotificationRetryActionAdapter());
    }
    if (!Hive.isAdapterRegistered(64)) {
      Hive.registerAdapter(QueueStatusAdapter());
    }
    
    // Caches locales para UI offline (65-69)
    if (!Hive.isAdapterRegistered(65)) {
      Hive.registerAdapter(VisitaActivaAdapter());
    }
    if (!Hive.isAdapterRegistered(66)) {
      Hive.registerAdapter(NotificationLocalStateAdapter());
    }
    if (!Hive.isAdapterRegistered(67)) {
      Hive.registerAdapter(NotificationBatchActionAdapter());
    }
    if (!Hive.isAdapterRegistered(68)) {
      Hive.registerAdapter(NotificationBatchActionTypeAdapter());
    }
    if (!Hive.isAdapterRegistered(69)) {
      Hive.registerAdapter(AddProductQueueItemAdapter());
    }
    // Reportes modular (70)
    if (!Hive.isAdapterRegistered(70)) {
      Hive.registerAdapter(ReportQueueItemAdapter());
    }
  }

  /// Abre boxes públicas (no cifradas).
  Future<void> _openPublicBoxes() async {
    _catalogsBox = await Hive.openBox(HiveBoxes.catalogs);
    _relationsBox = await Hive.openBox(HiveBoxes.relations);
    _settingsBox = await Hive.openBox(HiveBoxes.settings);
    _detailCacheBox = await Hive.openBox(HiveBoxes.detailCache);
  }

  /// Desbloquea boxes cifradas usando la contraseña del usuario.
  /// La contraseña se usa para derivar la clave de cifrado.
  Future<void> unlockEncryptedBoxes(String password) async {
    _encryptionKey = await _getOrCreateEncryptionKey(password);
    final cipher = HiveAesCipher(_encryptionKey!);

    _draftsBox = await Hive.openBox(
      HiveBoxes.drafts,
      encryptionCipher: cipher,
    );
    _queueBox = await Hive.openBox(
      HiveBoxes.queue,
      encryptionCipher: cipher,
    );
    _sessionBox = await Hive.openBox(
      HiveBoxes.session,
      encryptionCipher: cipher,
    );
    
    // Colas modulares (cifradas)
    _visitaQueueBox = await Hive.openBox<VisitaQueueItem>(
      HiveBoxes.visitaQueue,
      encryptionCipher: cipher,
    );
    _stockUsageQueueBox = await Hive.openBox<StockUsageQueueItem>(
      HiveBoxes.stockUsageQueue,
      encryptionCipher: cipher,
    );
    _notificationRetryQueueBox = await Hive.openBox<NotificationRetryItem>(
      HiveBoxes.notificationRetryQueue,
      encryptionCipher: cipher,
    );
    _addProductQueueBox = await Hive.openBox<AddProductQueueItem>(
      HiveBoxes.addProductQueue,
      encryptionCipher: cipher,
    );
    _reportQueueBox = await Hive.openBox<ReportQueueItem>(
      HiveBoxes.reportQueue,
      encryptionCipher: cipher,
    );
    
    // Caches locales (cifrados)
    _visitaStateBox = await Hive.openBox<VisitaActiva>(
      HiveBoxes.visitaState,
      encryptionCipher: cipher,
    );
    _notificationStateCacheBox = await Hive.openBox<NotificationLocalState>(
      HiveBoxes.notificationStateCache,
      encryptionCipher: cipher,
    );
    _notificationBatchCacheBox = await Hive.openBox<NotificationBatchAction>(
      HiveBoxes.notificationBatchCache,
      encryptionCipher: cipher,
    );
  }

  /// Obtiene o crea la clave de cifrado.
  Future<Uint8List> _getOrCreateEncryptionKey(String password) async {
    const storage = FlutterSecureStorage();
    const keyName = 'gpg_hive_key';

    final existingKey = await storage.read(key: keyName);
    if (existingKey != null) {
      return base64Decode(existingKey);
    }

    // Primera vez: generar nueva clave
    final newKey = Hive.generateSecureKey();
    await storage.write(key: keyName, value: base64Encode(newKey));
    return Uint8List.fromList(newKey);
  }

  /// Verifica si existe una clave de cifrado guardada.
  Future<bool> hasEncryptionKey() async {
    const storage = FlutterSecureStorage();
    const keyName = 'gpg_hive_key';
    return await storage.containsKey(key: keyName);
  }

  /// Cierra todas las boxes y resetea el estado.
  Future<void> close() async {
    await _catalogsBox?.close();
    await _relationsBox?.close();
    await _settingsBox?.close();
    await _detailCacheBox?.close();
    await _draftsBox?.close();
    await _queueBox?.close();
    await _sessionBox?.close();
    await _visitaQueueBox?.close();
    await _stockUsageQueueBox?.close();
    await _notificationRetryQueueBox?.close();
    await _addProductQueueBox?.close();
    await _reportQueueBox?.close();
    await _visitaStateBox?.close();
    await _notificationStateCacheBox?.close();
    await _notificationBatchCacheBox?.close();
    
    _catalogsBox = null;
    _relationsBox = null;
    _settingsBox = null;
    _detailCacheBox = null;
    _draftsBox = null;
    _queueBox = null;
    _sessionBox = null;
    _visitaQueueBox = null;
    _stockUsageQueueBox = null;
    _notificationRetryQueueBox = null;
    _addProductQueueBox = null;
    _reportQueueBox = null;
    _visitaStateBox = null;
    _notificationStateCacheBox = null;
    _notificationBatchCacheBox = null;
    _encryptionKey = null;
    _initialized = false;
  }

  /// Limpia datos de sesión (logout).
  Future<void> clearSessionData() async {
    await _sessionBox?.clear();
    await _draftsBox?.clear();
    await _queueBox?.clear();
    await _visitaQueueBox?.clear();
    await _stockUsageQueueBox?.clear();
    await _notificationRetryQueueBox?.clear();
    await _addProductQueueBox?.clear();
    await _reportQueueBox?.clear();
    // Los caches locales también se limpian al cerrar sesión
    await _visitaStateBox?.clear();
    await _notificationStateCacheBox?.clear();
    await _notificationBatchCacheBox?.clear();
  }
}
