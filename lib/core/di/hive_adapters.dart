import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import '../../infra/cache/visita_state_cache.dart';
import '../../infra/logging/models/log_entry.dart';
import '../../infra/storage/adapters/adapters.dart';

/// Registra los adapters de Hive que usa la app.
///
/// Los `typeId` 15, 17, 18, 60, 64, 69 y 70 eran de las colas viejas (retiradas
/// en SYNC-40, mobile#44): no se vuelven a usar para otro modelo.
///
/// Los `typeId` tienen que coincidir con los `@HiveType` de los `.g.dart`; se
/// registra solo lo que falta para poder llamarla más de una vez.
void registerHiveAdapters() {
  // Catálogos (0-8)
  if (!Hive.isAdapterRegistered(0)) {
    Hive.registerAdapter(AccountModelAdapter());
  }
  if (!Hive.isAdapterRegistered(1)) {
    Hive.registerAdapter(PiscinaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(2)) {
    Hive.registerAdapter(TareaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(3)) {
    Hive.registerAdapter(WorkerProfileModelAdapter());
  }
  if (!Hive.isAdapterRegistered(4)) {
    Hive.registerAdapter(PropiedadModelAdapter());
  }
  if (!Hive.isAdapterRegistered(5)) {
    Hive.registerAdapter(ProductoModelAdapter());
  }
  if (!Hive.isAdapterRegistered(6)) {
    Hive.registerAdapter(CategoriaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(7)) {
    Hive.registerAdapter(MarcaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(8)) {
    Hive.registerAdapter(UnidadMedidaModelAdapter());
  }

  // Reportes/Drafts (10-19) - typeIds deben coincidir con @HiveType en .g.dart
  if (!Hive.isAdapterRegistered(10)) {
    Hive.registerAdapter(ReportDraftModelAdapter()); // typeId=10
  }
  if (!Hive.isAdapterRegistered(11)) {
    Hive.registerAdapter(DraftPropiedadItemAdapter()); // typeId=11
  }
  if (!Hive.isAdapterRegistered(12)) {
    Hive.registerAdapter(DraftTareaItemAdapter()); // typeId=12
  }
  if (!Hive.isAdapterRegistered(13)) {
    Hive.registerAdapter(DraftProductoItemAdapter()); // typeId=13
  }
  if (!Hive.isAdapterRegistered(14)) {
    Hive.registerAdapter(DraftMedicionItemAdapter()); // typeId=14 - ¡FALTABA!
  }
  if (!Hive.isAdapterRegistered(19)) {
    Hive.registerAdapter(DraftStatusAdapter()); // typeId=19
  }

  // Relaciones (20-24)
  if (!Hive.isAdapterRegistered(20)) {
    Hive.registerAdapter(TareaPiscinaModelAdapter());
  }
  // typeId 21 was TaskConfigModel, now removed (unified into TareaPiscinaModel)
  if (!Hive.isAdapterRegistered(22)) {
    Hive.registerAdapter(PropiedadPiscinaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(23)) {
    Hive.registerAdapter(MedicionTipoModelAdapter());
  }
  if (!Hive.isAdapterRegistered(24)) {
    Hive.registerAdapter(PropiedadMedicionModelAdapter());
  }

  // Config/Sync/Session (30-35)
  if (!Hive.isAdapterRegistered(30)) {
    Hive.registerAdapter(UserCuentaModelAdapter());
  }
  if (!Hive.isAdapterRegistered(31)) {
    Hive.registerAdapter(SyncStateModelAdapter());
  }
  if (!Hive.isAdapterRegistered(32)) {
    Hive.registerAdapter(SyncStatusAdapter());
  }
  if (!Hive.isAdapterRegistered(33)) {
    Hive.registerAdapter(SessionModelAdapter());
  }
  if (!Hive.isAdapterRegistered(34)) {
    Hive.registerAdapter(UserPreferencesModelAdapter());
  }
  if (!Hive.isAdapterRegistered(35)) {
    Hive.registerAdapter(AppThemeModeAdapter());
  }

  // Cache (40-43)
  if (!Hive.isAdapterRegistered(40)) {
    Hive.registerAdapter(ReportDetailCacheModelAdapter());
  }
  if (!Hive.isAdapterRegistered(41)) {
    Hive.registerAdapter(CachedPropiedadItemAdapter());
  }
  if (!Hive.isAdapterRegistered(42)) {
    Hive.registerAdapter(CachedTareaItemAdapter());
  }
  if (!Hive.isAdapterRegistered(43)) {
    Hive.registerAdapter(CachedProductoItemAdapter());
  }

  // Estado de la visita activa (65)
  if (!Hive.isAdapterRegistered(65)) {
    Hive.registerAdapter(VisitaActivaAdapter());
  }

  // Worker logs (71)
  if (!Hive.isAdapterRegistered(71)) {
    Hive.registerAdapter(LogEntryAdapter());
  }
}
