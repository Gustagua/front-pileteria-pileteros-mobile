import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gustagua_core/gustagua_core.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../data/datasources/auth_remote_datasource_impl.dart';
import '../data/datasources/impl/impl.dart';
import '../data/datasources/report_datasource.dart';
import '../data/repositories/repositories.dart';
import '../data/services/report_draft_service.dart';
import '../domain/repositories/auth_repository.dart';
import '../domain/repositories/catalog_repository.dart';
import '../domain/repositories/image_upload_repository.dart';
import '../domain/repositories/queue_repository.dart';
import '../domain/repositories/report_repository.dart';
import '../infra/logging/logger_port.dart';
import '../infra/logging/console_logger.dart';
import '../infra/network/connectivity_service.dart';
import '../infra/storage/adapters/adapters.dart';
import '../infra/sync/sync_engine.dart';
import '../infra/sync/background_sync_service.dart';

/// Contenedor de servicios y dependencias.
///
/// Singleton que maneja la inyección de dependencias de la app.
class ServiceLocator {
  ServiceLocator._();

  static final ServiceLocator _instance = ServiceLocator._();
  static ServiceLocator get instance => _instance;

  bool _initialized = false;

  // ══════════════════════════════════════════════════════════════════════════
  // CORE SERVICES
  // ══════════════════════════════════════════════════════════════════════════

  late final LoggerPort _logger;
  late final ConnectivityService _connectivityService;
  late final FlutterSecureStorage _secureStorage;

  // ══════════════════════════════════════════════════════════════════════════
  // HIVE BOXES
  // ══════════════════════════════════════════════════════════════════════════

  late final Box<PiscinaModel> _piscinasBox;
  late final Box<PropiedadModel> _propiedadesBox;
  late final Box<TareaModel> _tareasBox;
  late final Box<ProductoModel> _productosBox;
  late final Box<MarcaModel> _marcasBox;
  late final Box<CategoriaModel> _categoriasBox;
  late final Box<UnidadMedidaModel> _unidadesBox;
  late final Box<PropiedadPiscinaModel> _propiedadesPiscinaBox;
  late final Box<TareaPiscinaModel> _tareasPiscinaBox;
  late final Box<TaskConfigModel> _taskConfigsBox;
  late final Box<MedicionTipoModel> _medicionTiposBox;
  late final Box<PropiedadMedicionModel> _propiedadMedicionesBox;
  late final Box<AccountModel> _accountsBox;
  late final Box<SyncStateModel> _syncStateBox;
  late final Box<dynamic> _configBox;
  late final Box<ReportDraftModel> _draftsBox;
  late final Box<QueueItemModel> _queueBox;
  late final Box<SessionModel> _sessionBox;
  late final Box<WorkerProfileModel> _profileBox;
  late final Box<dynamic> _mappingsBox;

  // ══════════════════════════════════════════════════════════════════════════
  // DATASOURCES
  // ══════════════════════════════════════════════════════════════════════════

  late final AuthLocalDataSourceImpl _authLocalDataSource;
  late final CatalogLocalDataSourceImpl _catalogLocalDataSource;
  late final CatalogRemoteDataSourceImpl _catalogRemoteDataSource;
  late final ReportLocalDataSourceImpl _reportLocalDataSource;
  late final QueueLocalDataSourceImpl _queueLocalDataSource;

  // ══════════════════════════════════════════════════════════════════════════
  // REPOSITORIES
  // ══════════════════════════════════════════════════════════════════════════

  late final AuthRepositoryImpl _authRepository;
  late final CatalogRepositoryImpl _catalogRepository;
  late final ReportRepositoryImpl _reportRepository;
  late final QueueRepositoryImpl _queueRepository;
  late final ImageUploadRepositoryImpl _imageUploadRepository;

  // ══════════════════════════════════════════════════════════════════════════
  // SERVICES
  // ══════════════════════════════════════════════════════════════════════════

  late final ReportDraftService _reportDraftService;

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  late final SyncEngine _syncEngine;
  late final BackgroundSyncService _backgroundSyncService;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  LoggerPort get logger => _logger;
  ConnectivityService get connectivity => _connectivityService;

  AuthRepository get authRepository => _authRepository;
  CatalogRepository get catalogRepository => _catalogRepository;
  ReportRepository get reportRepository => _reportRepository;
  QueueRepository get queueRepository => _queueRepository;
  ImageUploadRepository get imageUploadRepository => _imageUploadRepository;
  ReportDraftService get draftService => _reportDraftService;

  // Datasources (para acceso directo en exportador)
  QueueLocalDataSourceImpl get queueLocalDataSource => _queueLocalDataSource;
  ReportLocalDataSourceImpl get reportLocalDataSource => _reportLocalDataSource;
  
  // Box de drafts (para exportador)
  Box<ReportDraftModel> get draftsBox => _draftsBox;

  SyncEngine get syncEngine => _syncEngine;
  BackgroundSyncService get backgroundSync => _backgroundSyncService;

  // ══════════════════════════════════════════════════════════════════════════
  // INITIALIZATION
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicializa todos los servicios.
  ///
  /// Debe llamarse antes de runApp().
  Future<void> init() async {
    if (_initialized) return;

    _logger = ConsoleLogger(tag: 'GPG');
    _logger.info('Inicializando servicios...', ctx: {'event': 'app_init_start'});

    // Inicializar Hive
    await _initHive();

    // Inicializar secure storage
    _secureStorage = const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
      iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    );

    // Inicializar connectivity
    _connectivityService = ConnectivityService();

    // Crear datasources
    _createDataSources();

    // Crear repositories
    _createRepositories();

    // Crear sync engine
    _createSyncServices();

    _initialized = true;
    _logger.info('Servicios inicializados', ctx: {'event': 'app_init_complete'});
  }

  Future<void> _initHive() async {
    await Hive.initFlutter();

    // Registrar adapters ANTES de abrir cualquier box
    _registerAdapters();

    // Abrir boxes
    _piscinasBox = await Hive.openBox<PiscinaModel>('piscinas');
    _propiedadesBox = await Hive.openBox<PropiedadModel>('propiedades');
    _tareasBox = await Hive.openBox<TareaModel>('tareas');
    _productosBox = await Hive.openBox<ProductoModel>('productos');
    _marcasBox = await Hive.openBox<MarcaModel>('marcas');
    _categoriasBox = await Hive.openBox<CategoriaModel>('categorias');
    _unidadesBox = await Hive.openBox<UnidadMedidaModel>('unidades');
    _propiedadesPiscinaBox = await Hive.openBox<PropiedadPiscinaModel>('propiedades_piscina');
    _tareasPiscinaBox = await Hive.openBox<TareaPiscinaModel>('tareas_piscina');
    _taskConfigsBox = await Hive.openBox<TaskConfigModel>('task_configs');
    _medicionTiposBox = await Hive.openBox<MedicionTipoModel>('medicion_tipos');
    _propiedadMedicionesBox = await Hive.openBox<PropiedadMedicionModel>('propiedad_mediciones');
    _accountsBox = await Hive.openBox<AccountModel>('accounts');
    _syncStateBox = await Hive.openBox<SyncStateModel>('sync_state');
    
    // Abrir drafts con manejo de error por datos corruptos
    try {
      _draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
    } catch (e) {
      // Si el box está corrupto, eliminarlo y crear uno nuevo
      await Hive.deleteBoxFromDisk('drafts');
      _draftsBox = await Hive.openBox<ReportDraftModel>('drafts');
      _logger.warn('Drafts box was corrupted and has been reset', ctx: {
        'event': 'drafts_box_reset',
        'error': e.toString(),
      });
    }
    
    _queueBox = await Hive.openBox<QueueItemModel>('queue');
    _sessionBox = await Hive.openBox<SessionModel>('session');
    _profileBox = await Hive.openBox<WorkerProfileModel>('profile');
    _mappingsBox = await Hive.openBox<dynamic>('mappings');
    _configBox = await Hive.openBox<dynamic>('config');
  }

  void _registerAdapters() {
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
    if (!Hive.isAdapterRegistered(15)) {
      Hive.registerAdapter(QueueItemModelAdapter()); // typeId=15
    }
    if (!Hive.isAdapterRegistered(17)) {
      Hive.registerAdapter(QueueItemTypeAdapter()); // typeId=17
    }
    if (!Hive.isAdapterRegistered(18)) {
      Hive.registerAdapter(QueueItemStatusAdapter()); // typeId=18
    }
    if (!Hive.isAdapterRegistered(19)) {
      Hive.registerAdapter(DraftStatusAdapter()); // typeId=19
    }

    // Relaciones (20-24)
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
  }

  void _createDataSources() {
    _authLocalDataSource = AuthLocalDataSourceImpl(
      sessionBox: _sessionBox,
      profileBox: _profileBox,
      configBox: _configBox,
      secureStorage: _secureStorage,
    );

    _catalogLocalDataSource = CatalogLocalDataSourceImpl(
      piscinasBox: _piscinasBox,
      propiedadesBox: _propiedadesBox,
      tareasBox: _tareasBox,
      productosBox: _productosBox,
      marcasBox: _marcasBox,
      categoriasBox: _categoriasBox,
      unidadesBox: _unidadesBox,
      propiedadesPiscinaBox: _propiedadesPiscinaBox,
      tareasPiscinaBox: _tareasPiscinaBox,
      taskConfigsBox: _taskConfigsBox,
      medicionTiposBox: _medicionTiposBox,
      propiedadMedicionesBox: _propiedadMedicionesBox,
      accountsBox: _accountsBox,
      syncStateBox: _syncStateBox,
    );

    _reportLocalDataSource = ReportLocalDataSourceImpl(
      draftsBox: _draftsBox,
      mappingsBox: _mappingsBox,
    );

    _queueLocalDataSource = QueueLocalDataSourceImpl(
      queueBox: _queueBox,
    );

    _catalogRemoteDataSource = CatalogRemoteDataSourceImpl(
      logger: _logger,
    );
  }

  void _createRepositories() {
    _authRepository = AuthRepositoryImpl(
      localDataSource: _authLocalDataSource,
      logger: _logger,
      remoteDataSource: AuthRemoteDataSourceImpl(),
    );

    _catalogRepository = CatalogRepositoryImpl(
      localDataSource: _catalogLocalDataSource,
      remoteDataSource: _catalogRemoteDataSource,
      logger: _logger,
      // remoteDataSource se añadirá cuando se implemente
    );

    // Image upload repository para Cloudflare R2
    _imageUploadRepository = ImageUploadRepositoryImpl();

    // Queue repository primero (lo necesita report repository)
    _queueRepository = QueueRepositoryImpl(
      queueDataSource: _queueLocalDataSource,
      reportRemoteDataSource: _createDummyRemoteDataSource(),
      reportLocalDataSource: _reportLocalDataSource,
      imageUploadRepository: _imageUploadRepository,
      logger: _logger,
    );

    _reportRepository = ReportRepositoryImpl(
      localDataSource: _reportLocalDataSource,
      queueRepository: _queueRepository,
      // remoteDataSource se añadirá cuando se implemente
    );

    // Servicio centralizado de drafts
    _reportDraftService = ReportDraftService(draftsBox: _draftsBox);
    
    // Limpiar drafts corruptos de sesiones anteriores
    _reportDraftService.cleanupCorruptedDrafts().then((deleted) {
      if (deleted > 0) {
        _logger.warn('Cleaned up $deleted corrupted drafts', ctx: {
          'event': 'draft_cleanup',
          'deleted_count': deleted,
        });
      }
    });
  }

  void _createSyncServices() {
    _syncEngine = SyncEngine(
      catalogRepository: _catalogRepository,
      queueRepository: _queueRepository,
      connectivityService: _connectivityService,
      logger: _logger,
    );

    _backgroundSyncService = BackgroundSyncService(
      logger: _logger,
      connectivityService: _connectivityService,
      config: const BackgroundSyncConfig(
        syncIntervalMinutes: 15,
        requiresNetwork: true,
        requiresCharging: false,
      ),
    );
  }

  /// Placeholder para remote datasource (se implementará con Supabase)
  ReportRemoteDataSource _createDummyRemoteDataSource() {
    return _DummyReportRemoteDataSource();
  }

  /// Limpia todos los datos y cierra conexiones.
  Future<void> dispose() async {
    _logger.info('Cerrando servicios...', ctx: {'event': 'app_dispose'});

    _authRepository.dispose();
    _connectivityService.dispose();

    await Hive.close();
  }

  /// Limpia todos los datos locales (logout completo).
  Future<void> clearAllData() async {
    await _piscinasBox.clear();
    await _propiedadesBox.clear();
    await _tareasBox.clear();
    await _productosBox.clear();
    await _marcasBox.clear();
    await _categoriasBox.clear();
    await _unidadesBox.clear();
    await _propiedadesPiscinaBox.clear();
    await _tareasPiscinaBox.clear();
    await _taskConfigsBox.clear();
    await _syncStateBox.clear();
    await _draftsBox.clear();
    await _queueBox.clear();
    await _sessionBox.clear();
    await _profileBox.clear();
    await _mappingsBox.clear();
  }
}

/// Dummy implementation para compilar
class _DummyReportRemoteDataSource implements ReportRemoteDataSource {
  @override
  Future<List<Reporte>> fetchReportes({
    required String userId,
    DateTime? desde,
    DateTime? hasta,
    EstadoReporte? estado,
  }) async {
    throw UnimplementedError('RemoteDataSource not implemented');
  }

  @override
  Future<Reporte?> fetchReporteById(String id) async {
    throw UnimplementedError('RemoteDataSource not implemented');
  }

  @override
  Future<List<Reporte>> fetchReportesByPiscina(String piscinaId) async {
    throw UnimplementedError('RemoteDataSource not implemented');
  }

  @override
  Future<Reporte> uploadReporte(Reporte reporte, String localId) async {
    throw UnimplementedError('RemoteDataSource not implemented');
  }

  @override
  Future<String> uploadImage(String reporteId, String localPath) async {
    throw UnimplementedError('RemoteDataSource not implemented');
  }
}

/// Alias para acceso fácil.
ServiceLocator get sl => ServiceLocator.instance;
