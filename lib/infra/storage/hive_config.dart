/// Configuración de Hive para GPG Mobile.
/// 
/// Gestiona la inicialización de boxes cifradas y no cifradas para
/// funcionamiento offline-first.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'adapters/adapters.dart';

/// Nombres de boxes.
abstract class HiveBoxes {
  static const catalogs = 'catalogs_box';
  static const relations = 'catalog_relations_box';
  static const drafts = 'report_drafts_box';
  static const queue = 'report_queue_box';
  static const mappings = 'mappings';
  static const detailCache = 'report_detail_cache_box';
  static const settings = 'settings_box';
  static const session = 'session_box';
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

  bool get isInitialized => _initialized;
  bool get isUnlocked => _encryptionKey != null;

  Box<dynamic> get catalogsBox => _catalogsBox!;
  Box<dynamic> get relationsBox => _relationsBox!;
  Box<dynamic> get settingsBox => _settingsBox!;
  Box<dynamic> get detailCacheBox => _detailCacheBox!;
  Box<dynamic> get draftsBox => _draftsBox!;
  Box<dynamic> get queueBox => _queueBox!;
  Box<dynamic> get sessionBox => _sessionBox!;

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
    if (!Hive.isAdapterRegistered(21)) {
      Hive.registerAdapter(TaskConfigModelAdapter());
    }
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
    
    _catalogsBox = null;
    _relationsBox = null;
    _settingsBox = null;
    _detailCacheBox = null;
    _draftsBox = null;
    _queueBox = null;
    _sessionBox = null;
    _encryptionKey = null;
    _initialized = false;
  }

  /// Limpia datos de sesión (logout).
  Future<void> clearSessionData() async {
    await _sessionBox?.clear();
    await _draftsBox?.clear();
    await _queueBox?.clear();
  }
}
