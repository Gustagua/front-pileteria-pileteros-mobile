# GPG Mobile - Offline Storage

Estrategia de almacenamiento local con Hive para funcionamiento offline.

---

## 1. Estrategia de Datos

```
┌─────────────────────────────────────────────────────────┐
│                    DATA STRATEGY                         │
├─────────────────────────────────────────────────────────┤
│                                                          │
│  CATÁLOGOS (cuentas, piscinas, productos, tareas)        │
│  → Cache en Hive + delta sync (updated_at)              │
│  → Fallback refresh cada 6h                             │
│  → NUNCA limpiar en refresh, solo aplicar deltas        │
│                                                          │
│  REPORTES (crear/enviar)                                │
│  → Encolar localmente, subir cuando hay red             │
│  → Submissions idempotentes (client_local_id)           │
│  → Drafts persisten entre sesiones                      │
│                                                          │
│  LISTADO DE REPORTES (lectura)                          │
│  → Siempre fetch remoto (RF5 - datos en vivo)           │
│  → Sin cache local para listados                        │
│                                                          │
│  CONFIGURACIÓN / PREFERENCIAS                           │
│  → Hive local sin cifrar                                │
│  → Sync timestamps, preferencias UI                     │
│                                                          │
└─────────────────────────────────────────────────────────┘
```

---

## 2. Hive Boxes

| Box | Contenido | Cifrado | TTL |
|-----|-----------|---------|-----|
| `catalogs_box` | Cuentas, piscinas, productos, tareas, pileteros | No | Indefinido |
| `catalog_relations_box` | tareas_piscina, propiedades_piscina | No | Indefinido |
| `report_drafts_box` | Borradores de reportes | **Sí** | 30 días |
| `report_queue_box` | Cola de reportes pendientes | **Sí** | Hasta sync |
| `report_detail_cache_box` | LRU de detalles de reportes | No | 6h |
| `settings_box` | Preferencias, sync timestamps | No | Indefinido |
| `session_box` | Tokens de Supabase Auth | **Sí** | Session |

---

## 3. Cifrado

### Configuración

```dart
class HiveStorageConfig {
  static Future<void> initialize() async {
    await Hive.initFlutter();
    
    // Generar o recuperar clave de cifrado
    final encryptionKey = await _getOrCreateEncryptionKey();
    
    // Registrar adapters
    _registerAdapters();
    
    // Abrir boxes
    await _openBoxes(encryptionKey);
  }
  
  static Future<Uint8List> _getOrCreateEncryptionKey() async {
    final secureStorage = FlutterSecureStorage();
    
    var keyString = await secureStorage.read(key: 'hive_encryption_key');
    if (keyString == null) {
      // Generar nueva clave (256 bits)
      final key = Hive.generateSecureKey();
      keyString = base64Encode(key);
      await secureStorage.write(key: 'hive_encryption_key', value: keyString);
    }
    
    return base64Decode(keyString);
  }
}
```

### Boxes Cifradas

```dart
// Abrir box cifrada
final encryptedBox = await Hive.openBox<ReportDraftModel>(
  'report_drafts_box',
  encryptionCipher: HiveAesCipher(encryptionKey),
);
```

---

## 4. Adapters (Type Adapters)

```dart
// Cada modelo Hive necesita un adapter
@HiveType(typeId: 0)
class AccountModel extends HiveObject {
  @HiveField(0)
  final int id;
  
  @HiveField(1)
  final String nombre;
  
  @HiveField(2)
  final bool activo;
  
  @HiveField(3)
  final DateTime updatedAt;
  
  // ...
}

// Registrar adapters antes de abrir boxes
void _registerAdapters() {
  Hive.registerAdapter(AccountModelAdapter());     // typeId: 0
  Hive.registerAdapter(PiscinaModelAdapter());    // typeId: 1
  Hive.registerAdapter(ProductoModelAdapter());   // typeId: 2 (stock.items)
  Hive.registerAdapter(TareaModelAdapter());      // typeId: 3
  Hive.registerAdapter(PileteroModelAdapter());   // typeId: 4
  Hive.registerAdapter(ReportDraftModelAdapter()); // typeId: 10
  Hive.registerAdapter(QueueItemModelAdapter());  // typeId: 11
  // ...
}
```

---

## 5. Catálogos

### Estructura

```dart
// Box: catalogs_box
// Keys: '{tipo}:{id}' - ej: 'account:5', 'piscina:123'

class CatalogLocalDataSource {
  final Box<dynamic> _box;
  
  Future<List<Account>> getAccounts() async {
    return _box.values
        .where((v) => v is AccountModel)
        .map((m) => m.toEntity())
        .toList();
  }
  
  Future<void> upsertAccount(Account account) async {
    final model = AccountModel.fromEntity(account);
    await _box.put('account:${account.id}', model);
  }
  
  Future<void> deleteAccount(int id) async {
    await _box.delete('account:$id');
  }
}
```

### Relaciones Many-to-Many

```dart
// Box: catalog_relations_box
// Keys: '{tipo}:{id1}:{id2}' - ej: 'tarea_piscina:3:123'

class RelationLocalDataSource {
  Future<Set<int>> getTareaIdsForPool(int piscinaId) async {
    return _box.keys
        .where((k) => k.toString().startsWith('tarea_piscina:'))
        .where((k) => k.toString().endsWith(':$piscinaId'))
        .map((k) => int.parse(k.toString().split(':')[1]))
        .toSet();
  }
}
```

---

## 6. Drafts y Cola

### Draft Model

```dart
@HiveType(typeId: 10)
class ReportDraftModel extends HiveObject {
  @HiveField(0)
  final String localId;
  
  @HiveField(1)
  final int status; // DraftStatus enum index
  
  @HiveField(2)
  final int? piscinaId;
  
  @HiveField(3)
  final int? pileteroId;
  
  @HiveField(4)
  final List<String> localImagePaths;
  
  @HiveField(5)
  final List<int> productoIds;  // stock.items usados
  
  @HiveField(6)
  final List<int> tareaIds;     // Tareas completadas
  
  @HiveField(7)
  final String? observaciones;
  
  @HiveField(8)
  final DateTime createdAt;
  
  @HiveField(9)
  final DateTime updatedAt;
  
  @HiveField(10)
  final String? errorMessage;
  
  @HiveField(11)
  final int schemaVersion;
}
```

### Queue Item Model

```dart
@HiveType(typeId: 11)
class QueueItemModel extends HiveObject {
  @HiveField(0)
  final String localId;
  
  @HiveField(1)
  final String payloadJson;   // Payload JSON (sin firma)
  
  @HiveField(2)
  final List<String> imagePaths;
  
  @HiveField(3)
  final int retryCount;
  
  @HiveField(4)
  final DateTime? lastAttempt;
  
  @HiveField(5)
  final String? lastError;
  
  @HiveField(6)
  final DateTime enqueuedAt;
}
```

---

## 7. LRU Cache (Detalles de Reportes)

```dart
class ReportDetailCache {
  static const maxEntries = 10;
  static const ttl = Duration(hours: 6);
  
  final Box<ReportDetailCacheModel> _box;
  
  Future<ReportDetail?> get(int reportId) async {
    final model = _box.get('detail:$reportId');
    if (model == null) return null;
    
    // Verificar TTL
    if (DateTime.now().difference(model.cachedAt) > ttl) {
      await _box.delete('detail:$reportId');
      return null;
    }
    
    return model.toEntity();
  }
  
  Future<void> put(ReportDetail detail) async {
    // Evict si excede límite
    if (_box.length >= maxEntries) {
      await _evictOldest();
    }
    
    final model = ReportDetailCacheModel.fromEntity(detail);
    await _box.put('detail:${detail.id}', model);
  }
  
  Future<void> invalidate(int reportId) async {
    await _box.delete('detail:$reportId');
  }
}
```

---

## 8. Migraciones de Schema

```dart
class HiveMigrations {
  static const currentVersion = 2;
  
  static Future<void> migrate() async {
    final settings = await Hive.openBox('settings_box');
    final storedVersion = settings.get('schema_version', defaultValue: 1);
    
    if (storedVersion < 2) {
      await _migrateV1toV2();
    }
    
    await settings.put('schema_version', currentVersion);
  }
  
  static Future<void> _migrateV1toV2() async {
    // Ejemplo: añadir campo schemaVersion a drafts existentes
    final drafts = await Hive.openBox<ReportDraftModel>('report_drafts_box');
    for (final key in drafts.keys) {
      final draft = drafts.get(key);
      if (draft != null && draft.schemaVersion == null) {
        // Migrar modelo...
      }
    }
  }
}
```

---

## 9. Limpieza y Mantenimiento

### TTL de Drafts

```dart
class DraftsCleanupWorker {
  Future<void> execute() async {
    final box = Hive.box<ReportDraftModel>('report_drafts_box');
    final now = DateTime.now();
    final keysToDelete = <dynamic>[];
    
    for (final entry in box.toMap().entries) {
      final draft = entry.value;
      
      // Submitted: limpiar inmediatamente
      if (draft.status == DraftStatus.submitted.index) {
        keysToDelete.add(entry.key);
        continue;
      }
      
      // NotStarted > 7 días: limpiar
      if (draft.status == DraftStatus.notStarted.index &&
          now.difference(draft.createdAt).inDays > 7) {
        keysToDelete.add(entry.key);
        continue;
      }
      
      // Error > 30 días: limpiar
      if (draft.status == DraftStatus.error.index &&
          now.difference(draft.updatedAt).inDays > 30) {
        keysToDelete.add(entry.key);
      }
    }
    
    await box.deleteAll(keysToDelete);
    logger.info('Drafts cleanup', ctx: {'deleted': keysToDelete.length});
  }
}
```

### Limpieza de Imágenes Huérfanas

```dart
class OrphanImagesCleanupWorker {
  Future<void> execute() async {
    final imagesDir = await getApplicationDocumentsDirectory();
    final draftBox = Hive.box<ReportDraftModel>('report_drafts_box');
    final queueBox = Hive.box<QueueItemModel>('report_queue_box');
    
    // Recopilar todas las imágenes referenciadas
    final referencedPaths = <String>{};
    for (final draft in draftBox.values) {
      referencedPaths.addAll(draft.localImagePaths);
    }
    for (final item in queueBox.values) {
      referencedPaths.addAll(item.imagePaths);
    }
    
    // Eliminar imágenes huérfanas
    final files = imagesDir.listSync().whereType<File>();
    for (final file in files) {
      if (!referencedPaths.contains(file.path)) {
        await file.delete();
      }
    }
  }
}
```

---

## 10. Testing con Hive

```dart
// Setup para tests
setUpAll(() async {
  final tempDir = await Directory.systemTemp.createTemp('hive_test_');
  Hive.init(tempDir.path);
  _registerAdapters();
});

tearDown(() async {
  await Hive.deleteFromDisk();
});

// Test ejemplo
test('[HIVE] should persist and retrieve draft', () async {
  final box = await Hive.openBox<ReportDraftModel>('test_drafts');
  
  final draft = ReportDraftModel(
    localId: 'test-123',
    status: DraftStatus.inProgress.index,
    // ...
  );
  
  await box.put(draft.localId, draft);
  
  final retrieved = box.get('test-123');
  expect(retrieved?.localId, equals('test-123'));
});
```
