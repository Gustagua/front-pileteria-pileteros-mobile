import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:gustagua_core/gustagua_core.dart'
    show ConsoleLogger, EnvironmentConfig, LoggerPort;
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:sync_engine/sync_engine.dart'
    show NetworkKind, SyncProgressPort, SyncTriggerReason, SystemClock;
import 'package:uuid/uuid.dart';

import 'di/hive_adapters.dart';
import '../application/usecases/auth/request_sign_out_use_case.dart';
import '../data/datasources/auth_remote_datasource_impl.dart';
import '../data/datasources/impl/catalog_retention.dart';
import '../data/datasources/impl/impl.dart';
import '../data/repositories/job_queue_repository.dart';
import '../data/repositories/repositories.dart';
import '../data/services/catalog_reference_reader.dart';
import '../data/services/retired_drafts.dart';
import '../data/services/failed_report_exporter.dart';
import '../data/services/job_store_local_photos.dart';
import '../data/services/report_photo_loader.dart';
import '../data/services/diagnostics_collector.dart';
import '../data/services/draft_photo_replacement.dart';
import '../data/services/report_draft_service.dart';
import '../data/services/sync_job_exporter.dart';
import '../domain/services/photo_capture_service.dart';
import '../domain/repositories/auth_repository.dart';
import '../domain/repositories/catalog_repository.dart';
import '../domain/repositories/notification_repository.dart';
import '../domain/repositories/queue_repository.dart';
import '../domain/repositories/report_repository.dart';
import '../domain/repositories/visita_repository.dart';
import '../infra/app_version/app_version_gate.dart';
import '../infra/app_version/supabase_version_requirement_source.dart';
import '../infra/auth/secure_session_storage.dart';
import '../infra/cache/flutter_photo_image_cache.dart';
import '../infra/cache/visita_state_cache.dart';
import '../infra/crash_reporting/crash_reporter.dart';
import '../infra/edge_functions/sign_read_photo_url_signer.dart';
import '../infra/logging/crash_reporting_logger.dart';
import '../infra/logging/persistent_logger.dart';
import '../infra/logging/models/log_entry.dart';
import '../infra/network/connectivity_service.dart';
import '../infra/notifications/notification_sync_service.dart';
import '../infra/notifications/push_notification_service.dart';
import '../infra/storage/adapters/adapters.dart';
import '../infra/storage/drafts_recovery_notice.dart';
import '../infra/storage/hive_boxes.dart';
import '../infra/storage/safe_box_opener.dart';
import '../infra/storage/original_photo_notice.dart';
import '../infra/storage/sync_store_notice.dart';
import '../infra/sync/adapters/photo_job_payload.dart';
import '../infra/sync/background_grace/app_background_grace.dart';
import '../infra/sync/catalog/catalog_release_task.dart';
import '../infra/sync/catalog/catalog_download_task.dart';
import '../infra/sync/adapters/object_put_client.dart';
import '../infra/sync/adapters/photo_upload_transport.dart';
import '../infra/sync/adapters/plugin_connectivity_port.dart';
import '../infra/sync/adapters/routing_job_transport.dart';
import '../infra/sync/adapters/sign_upload_client.dart';
import '../infra/sync/adapters/supabase_job_transport.dart';
import '../infra/sync/adapters/supabase_session_port.dart';
import '../infra/sync/foreground/app_upload_foreground_service.dart';
import '../infra/sync/foreground/background_upload_preference.dart';
import '../infra/sync/foreground/sync_foreground_bridge.dart';
import '../infra/sync/draft_cleanup.dart';
import '../infra/sync/jobs/discard_recording_job_store.dart';
import '../infra/sync/jobs/product_job_enqueuer.dart';
import '../infra/sync/jobs/report_housekeeping_task.dart';
import '../infra/sync/jobs/report_job_enqueuer.dart';
import '../infra/sync/jobs/report_markers.dart';
import '../infra/sync/jobs/report_reconciler.dart';
import '../infra/sync/jobs/visita_job_enqueuer.dart';
import '../infra/sync/measurement/measuring_job_store.dart';
import '../infra/sync/measurement/sync_measurement_recorder.dart';
import '../infra/sync/measurement/sync_measurement_task.dart';
import '../infra/sync/pending_uploads/storage_pending_uploads_reader.dart';
import '../infra/sync/photo_cleanup/photo_file_sweeper.dart';
import '../infra/sync/photo_cleanup/stuck_photo_sweeper.dart';
import '../infra/sync/photo_policy/photo_upload_preference.dart';
import '../infra/sync/photo_policy/wifi_only_photo_policy.dart';
import '../infra/sync/runtime/broadcast_sync_progress.dart';
import '../infra/sync/runtime/broadcast_sync_triggers.dart';
import '../infra/sync/runtime/engine_sync_actions.dart';
import '../infra/sync/runtime/sync_runtime.dart';
import '../infra/sync/store/hive_job_store.dart';
import '../infra/sync/sync_engine.dart';
import '../infra/sync/sync_requester.dart';
import '../presentation/features/retired/retired_texts.dart';
import '../presentation/features/sync/queued_reports.dart';
import '../presentation/features/sync/sync_status_hub.dart';
import '../presentation/features/sync/viewmodels/sync_status_controller.dart';
import 'package:share_plus/share_plus.dart';

/// Contenedor de servicios y dependencias.
///
/// Singleton que maneja la inyección de dependencias de la app.
class ServiceLocator {
  ServiceLocator._();

  static final ServiceLocator _instance = ServiceLocator._();
  static ServiceLocator get instance => _instance;

  bool _initialized = false;
  bool _deferredInitialized = false;

  /// Indica si los boxes diferidos están listos.
  bool get isDeferredReady => _deferredInitialized;

  // ══════════════════════════════════════════════════════════════════════════
  // CORE SERVICES
  // ══════════════════════════════════════════════════════════════════════════

  late final LoggerPort _logger;

  /// Reporte de errores (G-19). `main` lo reemplaza antes de inicializar los
  /// servicios; sin DSN queda el reporter que no hace nada.
  CrashReporter crashReporter = const NoopCrashReporter();
  late final ConnectivityService _connectivityService;
  late final FlutterSecureStorage _secureStorage;

  /// Dónde guarda su sesión el SDK de Supabase (mobile#134). Disponible después
  /// de [init]; se le pasa a `Supabase.initialize`.
  late final SecureSessionStorage sdkSessionStorage = SecureSessionStorage.forUrl(
    EnvironmentConfig.supabaseUrl,
    secureStorage: _secureStorage,
    logger: _logger,
  );

  /// Antes de `Supabase.initialize`: sin sesión propia de la app, la que quedó
  /// en el almacenamiento seguro (el llavero de iOS sobrevive a desinstalar) no
  /// se restaura.
  Future<void> discardOrphanSdkSession() => sdkSessionStorage.discardOrphan(
    isAppSignedIn: _authLocalDataSource.hasStoredSession,
  );

  // ══════════════════════════════════════════════════════════════════════════
  // HIVE BOXES
  // ══════════════════════════════════════════════════════════════════════════

  late final Box<LogEntry> _workerLogsBox;
  late final Box<PiscinaModel> _piscinasBox;
  late final Box<PropiedadModel> _propiedadesBox;
  late final Box<TareaModel> _tareasBox;
  late final Box<ProductoModel> _productosBox;
  late final Box<MarcaModel> _marcasBox;
  late final Box<CategoriaModel> _categoriasBox;
  late final Box<UnidadMedidaModel> _unidadesBox;
  late final Box<PropiedadPiscinaModel> _propiedadesPiscinaBox;
  late final Box<TareaPiscinaModel> _tareasPiscinaBox;
  late final Box<MedicionTipoModel> _medicionTiposBox;
  late final Box<PropiedadMedicionModel> _propiedadMedicionesBox;
  late final Box<AccountModel> _accountsBox;
  late final Box<SyncStateModel> _syncStateBox;
  late final Box<dynamic> _configBox;
  late final Box<ReportDraftModel> _draftsBox;
  late final Box<SessionModel> _sessionBox;
  late final Box<WorkerProfileModel> _profileBox;
  late final Box<dynamic> _mappingsBox;
  late final Box<dynamic> _retiredBox;
  late final CatalogRetention _catalogRetention;
  RetiredDrafts? _retiredDrafts;

  /// Borradores y envíos que nombran algo dado de baja (mobile#146). `null`
  /// hasta que abren los boxes diferidos.
  RetiredDrafts? get retiredDrafts => _retiredDrafts;

  // Visita boxes
  late final Box<VisitaActiva> _visitaStateBox;

  // ══════════════════════════════════════════════════════════════════════════
  // DATASOURCES
  // ══════════════════════════════════════════════════════════════════════════

  late final AuthLocalDataSourceImpl _authLocalDataSource;
  late final CatalogLocalDataSourceImpl _catalogLocalDataSource;
  late final CatalogRemoteDataSourceImpl _catalogRemoteDataSource;
  late final ReportLocalDataSourceImpl _reportLocalDataSource;
  late final ReportRemoteDataSourceImpl _reportRemoteDataSource;
  late final NotificationRemoteDataSourceImpl _notificationRemoteDataSource;

  // ══════════════════════════════════════════════════════════════════════════
  // REPOSITORIES
  // ══════════════════════════════════════════════════════════════════════════

  late final AuthRepositoryImpl _authRepository;
  late final CatalogRepositoryImpl _catalogRepository;
  late final ReportRepositoryImpl _reportRepository;
  late final JobQueueRepository _queueRepository;
  late final ReportMarkers _reportMarkers;
  late final NotificationRepositoryImpl _notificationRepository;
  late final VisitaRepository _visitaRepository;
  late final VisitaStateCache _visitaStateCache;

  // ══════════════════════════════════════════════════════════════════════════
  // SERVICES
  // ══════════════════════════════════════════════════════════════════════════

  late final ReportDraftService _reportDraftService;
  late final NotificationSyncService _notificationSyncService;

  // ══════════════════════════════════════════════════════════════════════════
  // SYNC
  // ══════════════════════════════════════════════════════════════════════════

  late final SyncEngine _syncEngine;
  late final SyncRequester _syncRequester;

  /// Motor de sincronización (SYNC-22, mobile#65). `null` hasta que se arman
  /// los servicios diferidos, o si no pudo arrancar: enviar un reporte avisa
  /// que no se pudo guardar y nada se pierde en silencio.
  SyncRuntime? _syncRuntime;
  HiveJobStoreOpening? _syncStoreOpening;
  SupabaseSessionPort? _syncSessionPort;
  PluginConnectivityPort? _syncConnectivityPort;
  BroadcastSyncProgress? _syncProgress;
  SignUploadApi? _signUploadApi;

  /// Enciende y apaga el servicio en primer plano de Android según los avisos
  /// del motor (mobile#70). `null` fuera de Android o si no pudo armarse.
  SyncForegroundBridge? _syncForegroundBridge;

  // ══════════════════════════════════════════════════════════════════════════
  // GETTERS
  // ══════════════════════════════════════════════════════════════════════════

  LoggerPort get logger => _logger;
  ConnectivityService get connectivity => _connectivityService;

  AuthRepository get authRepository => _authRepository;
  CatalogRepository get catalogRepository => _catalogRepository;
  ReportRepository get reportRepository => _reportRepository;
  QueueRepository get queueRepository => _queueRepository;
  NotificationRepository get notificationRepository => _notificationRepository;
  ReportDraftService get draftService => _reportDraftService;
  NotificationSyncService get notificationSync => _notificationSyncService;

  // Datasources (para acceso directo en exportador)
  ReportLocalDataSourceImpl get reportLocalDataSource => _reportLocalDataSource;
  
  // Box de drafts (para exportador)
  Box<ReportDraftModel> get draftsBox => _draftsBox;

  /// Box de logs persistidos (compartida con el isolate del worker).
  Box<LogEntry> get workerLogsBox => _workerLogsBox;

  VisitaRepository get visitaRepository => _visitaRepository;
  VisitaStateCache get visitaStateCache => _visitaStateCache;

  /// Versión mínima obligatoria (SYNC-42). Se arma sola la primera vez que se
  /// pide, antes y sin depender de [init]: la guarda de `MaterialApp` la lee
  /// desde el primer cuadro. La lectura de `public.app_versions` recién se hace
  /// cuando alguien llama a `check()` (hay sesión iniciada).
  AppVersionGate get appVersionGate => _appVersionGate ??= AppVersionGate(
    installedVersion: () async => (await PackageInfo.fromPlatform()).version,
    source: supabaseVersionRequirementSource(
      client: () => Supabase.instance.client,
      appCode: 'gpg',
      platform: Platform.isIOS ? 'ios' : 'android',
    ),
    onIgnored: logIgnored,
  );
  AppVersionGate? _appVersionGate;

  SyncEngine get syncEngine => _syncEngine;
  SyncRequester get syncRequester => _syncRequester;

  /// El motor nuevo con sus disparadores conectados, o `null` si todavía no
  /// arrancó (o no pudo arrancar). La app le avisa de su ciclo de vida.
  SyncRuntime? get syncRuntime => _syncRuntime;

  /// La preferencia «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40). Es del
  /// teléfono: la lee la política del motor y la cambia el ajuste.
  PhotoUploadPreference get photoUploadPreference => _photoUploadPreference;
  final PhotoUploadPreference _photoUploadPreference =
      const SharedPrefsPhotoUploadPreference();

  /// Los avisos de avance del motor, o `null` si el motor no arrancó.
  SyncProgressPort? get syncProgress => _syncProgress;

  /// Avisa al motor que cambió la preferencia de fotos: las que esperaban el
  /// Wi-Fi salen ya, o se muestra que esperan. No hace nada sin motor.
  void notifyPhotoPreferenceChanged() => _syncRuntime?.preferenceChanged();

  /// El estado de la cola que ven el indicador de Home, las listas y la pantalla
  /// «Sincronización» (SYNC-32, mobile#73): uno por usuario de la sesión.
  /// `null` sin sesión o si el motor no arrancó.
  SyncStatusController? get syncStatus => _syncStatusHub.controller;

  late final SyncStatusHub _syncStatusHub = SyncStatusHub(
    currentUserId: () => _authRepository.currentUserId,
    create: _createSyncStatus,
  );

  /// Nombres de las piletas para titular los reportes de la cola. Se cargan la
  /// primera vez y se refrescan con cada lectura; sin catálogo, el reporte se
  /// titula por su fecha.
  final Map<int, String> _poolNames = {};

  SyncStatusController? _createSyncStatus(String ownerId) {
    final runtime = _syncRuntime;
    final progress = _syncProgress;
    final signUpload = _signUploadApi;
    if (runtime == null || progress == null || signUpload == null) return null;
    final controller = SyncStatusController(
      store: runtime.jobStore,
      progress: progress,
      actions: _createSyncActions(runtime, signUpload),
      ownerId: ownerId,
      groupTitle: syncGroupTitles(
        (id) =>
            _poolNames[id] ??
            _catalogLocalDataSource.nameOf(CatalogKind.piscinas, '$id'),
      ),
      retiredReason: (job) => retiredSyncReason(
        job.lastError?.code,
        _retiredDrafts?.retiredInJob(job) ?? const [],
      ),
      catalogChanges: _retiredDrafts?.changes,
    );
    unawaited(_loadPoolNames().then((_) => controller.refresh()));
    return controller;
  }

  Future<void> _loadPoolNames() async {
    try {
      final result = await _catalogRepository.getPiscinas();
      if (!result.isSuccess) return;
      for (final piscina in result.value) {
        _poolNames[piscina.id] = piscina.nombre;
      }
    } on Object catch (e) {
      logIgnored('sync_pool_names', e);
    }
  }

  EngineSyncActions _createSyncActions(
    SyncRuntime runtime,
    SignUploadApi signUpload,
  ) {
    final capture = PhotoCaptureService();
    return EngineSyncActions(
      engine: () => _syncRuntime?.engine,
      store: () => _syncRuntime?.jobStore,
      signUpload: () => signUpload,
      exporter: SyncJobExporter(
        store: () => _syncRuntime?.jobStore,
        exportReport: (reportId) async {
          final directory = await getApplicationDocumentsDirectory();
          return FailedReportExporter(
            queueRepository: _queueRepository,
            reportLocalDataSource: _reportLocalDataSource,
            draftsBox: _draftsBox,
            exportDirectory: directory.path,
            diagnosticsCollector: DiagnosticsCollector(
              queueRepository: _queueRepository,
            ),
            workerLogsBox: _workerLogsBox,
          ).exportReports([reportId]);
        },
        exportDirectory: () async =>
            (await getApplicationDocumentsDirectory()).path,
        share: (zipPath, subject) async {
          await Share.shareXFiles([XFile(zipPath)], subject: subject);
        },
      ),
      capturePhoto: capture.takePhoto,
      paths: _photoPaths,
      replaceDraftPhoto: _replaceDraftPhoto,
      logger: _logger,
    );
  }

  /// true mientras la subida corre con el servicio en primer plano (Android).
  /// La pantalla principal lo mira: con subidas en curso, Atrás deja la app en
  /// segundo plano en vez de cerrarla.
  ///
  /// Vive desde el arranque (la pantalla principal puede construirse antes de
  /// que el motor esté armado): el servicio lo va mirando después.
  ValueListenable<bool> get uploadServiceRunning => _uploadServiceRunning;

  /// La preferencia «Subir en segundo plano» (solo Android, mobile#90): la lee
  /// el puente del motor con el servicio y la cambia el ajuste.
  BackgroundUploadPreference get backgroundUploadPreference =>
      _backgroundUploadPreference;
  final BackgroundUploadPreference _backgroundUploadPreference =
      const SharedPrefsBackgroundUploadPreference();

  /// Se emite cuando la app apagó sola la subida en segundo plano (el servicio
  /// falló varias veces). Vive aunque el puente todavía no exista: Home y el
  /// ajuste se suscriben una vez.
  Stream<BackgroundUploadFailure> get backgroundUploadFallbacks =>
      _backgroundUploadFallbacks.stream;
  final StreamController<BackgroundUploadFailure> _backgroundUploadFallbacks =
      StreamController<BackgroundUploadFailure>.broadcast();

  final ValueNotifier<bool> _uploadServiceRunning = ValueNotifier<bool>(false);

  /// Cerrar sesión (SYNC-27): se niega si quedan reportes o fotos sin enviar,
  /// da de baja el token de notificaciones y recién después cierra la sesión.
  ///
  /// Lee el almacén del motor nuevo, solo con lo del usuario actual. La cola
  /// vieja de reportes ya no se lee: no se escribe más (SYNC-26, #42) y lo que
  /// haya quedado ahí no se envía.
  RequestSignOutUseCase get requestSignOut => RequestSignOutUseCase(
        authRepository: _authRepository,
        pendingUploads: StoragePendingUploadsReader(
          jobStore: () => _syncRuntime?.jobStore,
          currentUserId: () => _authRepository.currentUserId,
        ),
        pushTokens: PushNotificationService.instance,
        logger: _logger,
      );

  /// Cómo abrió el almacén de trabajos del motor nuevo (si se apartó un box
  /// dañado o hay entradas ilegibles, `needsNotice`). `null` si no arrancó.
  HiveJobStoreOpening? get syncStoreOpening => _syncStoreOpening;

  // ══════════════════════════════════════════════════════════════════════════
  // INITIALIZATION
  // ══════════════════════════════════════════════════════════════════════════

  /// Inicializa servicios críticos para mostrar login.
  ///
  /// Solo abre los boxes mínimos necesarios para auth.
  /// Los catálogos se cargan después de forma diferida.
  Future<void> init() async {
    if (_initialized) return;

    // Registrar adapters ANTES de abrir cualquier box
    await Hive.initFlutter();
    registerHiveAdapters();

    // Inicializar en paralelo: boxes críticos + secure storage + connectivity
    await Future.wait([
      _initCriticalBoxes(),
      _initSecureStorage(),
    ]);

    // Logger persistente: escribe a worker_logs_box y delega a consola.
    // runId nuevo cada sesion de la app — agrupa los logs del main isolate.
    final mainRunId = const Uuid().v4().substring(0, 8);
    // Todo `error(...)` además sale al reporte de errores (G-19).
    _logger = CrashReportingLogger(
      inner: PersistentLogger(
        inner: ConsoleLogger(tag: 'GPG'),
        box: _workerLogsBox,
        source: 'main',
        runId: mainRunId,
        tag: 'GPG/main',
      ),
      reporter: crashReporter,
    );
    _logger.info('Inicializando servicios...', ctx: {'event': 'app_init_start'});

    // Crear datasources con los boxes críticos
    _createCriticalDataSources();

    // Crear repositories críticos
    _createCriticalRepositories();

    _initialized = true;
    _logger.info('Servicios críticos inicializados', ctx: {'event': 'app_init_critical_complete'});
  }

  /// Inicializa los boxes no críticos (catálogos, drafts, queue).
  ///
  /// Llamar después del login exitoso, antes de mostrar Home.
  Future<void> initDeferredBoxes() async {
    if (_deferredInitialized) return;

    _logger.debug('Inicializando boxes diferidos...');
    final t0 = DateTime.now();

    await _initDeferredBoxes();

    // Crear datasources que dependen de boxes diferidos
    _createDeferredDataSources();

    // Crear repositories que dependen de datasources diferidos
    _createDeferredRepositories();

    // Crear sync services
    _createSyncServices();

    // Motor nuevo (lleva productos y visitas; los reportes, hasta #42)
    await _startSyncRuntime();

    _deferredInitialized = true;
    
    final elapsed = DateTime.now().difference(t0).inMilliseconds;
    _logger.info('Boxes diferidos inicializados', ctx: {
      'event': 'app_init_deferred_complete',
      'duration_ms': elapsed,
    });
  }

  Future<void> _initSecureStorage() async {
    _secureStorage = kAppSecureStorage;
  }

  /// Boxes críticos para auth (session, profile, config).
  Future<void> _initCriticalBoxes() async {
    // Estos boxes son pequeños y necesarios para verificar auth
    _sessionBox = await Hive.openBox<SessionModel>('session');
    _profileBox = await Hive.openBox<WorkerProfileModel>('profile');
    _configBox = await Hive.openBox<dynamic>('config');
    // Logs persistidos: se abre ANTES de instanciar el logger para que
    // el PersistentLogger tenga la box disponible desde el primer log.
    _workerLogsBox = await _openWorkerLogsBoxSafe();
  }

  /// Abre la box de logs con recovery ante corrupcion. Los logs son
  /// descartables — si la box esta corrupta la eliminamos y empezamos
  /// de cero.
  Future<Box<LogEntry>> _openWorkerLogsBoxSafe() async {
    try {
      return await Hive.openBox<LogEntry>(kWorkerLogsBoxName);
    } catch (_) {
      // No se loguea: esta box ES el destino de los logs y el logger todavía
      // no existe. Los logs se pueden descartar; los borradores y la cola no
      // pasan por acá.
      await Hive.deleteBoxFromDisk(kWorkerLogsBoxName);
      return Hive.openBox<LogEntry>(kWorkerLogsBoxName);
    }
  }

  /// Boxes diferidos para catálogos, drafts, queue.
  Future<void> _initDeferredBoxes() async {
    // Abrir en paralelo para maximizar velocidad
    // IMPORTANTE: Usar HiveBoxes constants para consistencia con el worker
    final results = await Future.wait([
      Hive.openBox<PiscinaModel>('piscinas'),
      Hive.openBox<PropiedadModel>('propiedades'),
      Hive.openBox<TareaModel>('tareas'),
      Hive.openBox<ProductoModel>('productos'),
      Hive.openBox<MarcaModel>('marcas'),
      Hive.openBox<CategoriaModel>('categorias'),
      Hive.openBox<UnidadMedidaModel>('unidades'),
      Hive.openBox<PropiedadPiscinaModel>('propiedades_piscina'),
      Hive.openBox<TareaPiscinaModel>('tareas_piscina'),
      Hive.openBox<MedicionTipoModel>('medicion_tipos'),
      Hive.openBox<PropiedadMedicionModel>('propiedad_mediciones'),
      Hive.openBox<AccountModel>('accounts'),
      Hive.openBox<SyncStateModel>('sync_state'),
      Hive.openBox<dynamic>(HiveBoxes.mappings),
      _openDraftsBoxSafe(),
      Hive.openBox<VisitaActiva>(HiveBoxes.visitaState),
      Hive.openBox<dynamic>(HiveBoxes.retired),
    ]);

    _piscinasBox = results[0] as Box<PiscinaModel>;
    _propiedadesBox = results[1] as Box<PropiedadModel>;
    _tareasBox = results[2] as Box<TareaModel>;
    _productosBox = results[3] as Box<ProductoModel>;
    _marcasBox = results[4] as Box<MarcaModel>;
    _categoriasBox = results[5] as Box<CategoriaModel>;
    _unidadesBox = results[6] as Box<UnidadMedidaModel>;
    _propiedadesPiscinaBox = results[7] as Box<PropiedadPiscinaModel>;
    _tareasPiscinaBox = results[8] as Box<TareaPiscinaModel>;
    _medicionTiposBox = results[9] as Box<MedicionTipoModel>;
    _propiedadMedicionesBox = results[10] as Box<PropiedadMedicionModel>;
    _accountsBox = results[11] as Box<AccountModel>;
    _syncStateBox = results[12] as Box<SyncStateModel>;
    _mappingsBox = results[13];
    _draftsBox = results[14] as Box<ReportDraftModel>;
    _visitaStateBox = results[15] as Box<VisitaActiva>;
    _retiredBox = results[16];
  }

  /// Abre el box de drafts sin borrarlo nunca ante un error (D-20).
  ///
  /// Si no abre, el archivo original queda renombrado al lado, la app arranca y
  /// se guarda en el box de ajustes una marca (con la cantidad rescatada) que
  /// Home muestra hasta que el piletero toque «Entendido».
  /// IMPORTANTE: Usar HiveBoxes.drafts para consistencia con el worker.
  Future<Box<ReportDraftModel>> _openDraftsBoxSafe() async {
    final dir = await getApplicationDocumentsDirectory();
    final result = await openBoxPreservingCorrupt<ReportDraftModel>(
      HiveBoxes.drafts,
      directoryPath: dir.path,
      logger: _logger,
    );
    try {
      final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
      _draftsRecoveryNoticeStore = DraftsRecoveryNoticeStore(settings);
      if (result.wasQuarantined) {
        await _draftsRecoveryNoticeStore!.save(
          recoveredCount: result.recoveredCount,
        );
      }
    } catch (e) {
      _logger.error('Could not persist drafts recovery notice', ctx: {
        'event': 'drafts_recovery_notice_error',
        'error': e.toString(),
      });
    }
    return result.box;
  }

  DraftsRecoveryNoticeStore? _draftsRecoveryNoticeStore;

  /// Marca persistente del aviso de borradores apartados (null si el box de
  /// ajustes no abrió). Home la lee con `showPendingDraftsRecoveryNotice`.
  DraftsRecoveryNoticeStore? get draftsRecoveryNoticeStore =>
      _draftsRecoveryNoticeStore;

  /// Datasources críticos para auth.
  void _createCriticalDataSources() {
    _authLocalDataSource = AuthLocalDataSourceImpl(
      sessionBox: _sessionBox,
      profileBox: _profileBox,
      configBox: _configBox,
      secureStorage: _secureStorage,
      removeSdkSession: () => sdkSessionStorage.removePersistedSession(),
      logger: _logger,
    );
  }

  /// Repositories críticos para auth.
  void _createCriticalRepositories() {
    _connectivityService = ConnectivityService();
    
    _authRepository = AuthRepositoryImpl(
      localDataSource: _authLocalDataSource,
      logger: _logger,
      remoteDataSource: AuthRemoteDataSourceImpl(),
    );
  }

  /// Datasources diferidos para catálogos, drafts, queue.
  void _createDeferredDataSources() {
    _catalogRetention = CatalogRetention(
      marks: _retiredBox,
      references: () => CatalogReferenceReader(
        draftsBox: _draftsBox,
        markers: ReportMarkers(_mappingsBox),
        jobStore: () => _syncRuntime?.jobStore,
        cuentaIdOfPiscina: _catalogLocalDataSource.cuentaIdOfPiscina,
        openVisitCuentaIds: () =>
            _visitaStateBox.values.map((visit) => visit.cuentaId),
        logger: _logger,
      ).read(),
    );
    _catalogLocalDataSource = CatalogLocalDataSourceImpl(
      retention: _catalogRetention,
      piscinasBox: _piscinasBox,
      propiedadesBox: _propiedadesBox,
      tareasBox: _tareasBox,
      productosBox: _productosBox,
      marcasBox: _marcasBox,
      categoriasBox: _categoriasBox,
      unidadesBox: _unidadesBox,
      propiedadesPiscinaBox: _propiedadesPiscinaBox,
      tareasPiscinaBox: _tareasPiscinaBox,
      medicionTiposBox: _medicionTiposBox,
      propiedadMedicionesBox: _propiedadMedicionesBox,
      accountsBox: _accountsBox,
      syncStateBox: _syncStateBox,
    );

    _reportLocalDataSource = ReportLocalDataSourceImpl(
      draftsBox: _draftsBox,
      mappingsBox: _mappingsBox,
      currentUserId: () => _authRepository.currentUserId,
    );

    _catalogRemoteDataSource = CatalogRemoteDataSourceImpl(
      logger: _logger,
    );

    // Remote datasource para reportes (usa Supabase)
    _reportRemoteDataSource = ReportRemoteDataSourceImpl();

    // Remote datasource para notificaciones
    _notificationRemoteDataSource = NotificationRemoteDataSourceImpl(
      logger: _logger,
    );
  }

  /// Repositories diferidos para catálogos, drafts, queue.
  void _createDeferredRepositories() {
    // «Reintentar», «Sincronizar» y los avisos de lo recién encolado le piden
    // un ciclo al motor (no hay tarea de fondo del sistema: SYNC-40, mobile#44).
    _syncRequester = SyncRequester(
      logger: _logger,
      // No espera el ciclo: quien lo pide no tiene que quedarse mirando una
      // subida de varios minutos.
      requestSync: () async {
        final engine = _syncRuntime?.engine;
        if (engine == null) return;
        unawaited(
          engine.syncNow().then<void>(
            (_) {},
            onError: (Object e) => logIgnored('sync_request', e),
          ),
        );
      },
      // Avisos de que se encoló algo (una visita): no son «Sincronizar ahora»,
      // respetan la espera de lo que falló hace poco (ADR-005, punto 2).
      requestEnqueuedSync: () async {
        final engine = _syncRuntime?.engine;
        if (engine == null) return;
        unawaited(
          engine
              .trigger(SyncTriggerReason.jobEnqueued)
              .then<void>(
                (_) {},
                onError: (Object e) => logIgnored('sync_enqueued_request', e),
              ),
        );
      },
    );
    
    _catalogRepository = CatalogRepositoryImpl(
      localDataSource: _catalogLocalDataSource,
      remoteDataSource: _catalogRemoteDataSource,
      logger: _logger,
    );

    // Queue repository primero (lo necesita report repository). Los reportes y
    // sus fotos se encolan en el motor de sincronización: es la única cola
    // (las viejas se retiraron en SYNC-40, mobile#44).
    _reportMarkers = ReportMarkers(_mappingsBox);
    _queueRepository = JobQueueRepository(
      draftsBox: _draftsBox,
      enqueuer: ReportJobEnqueuer(
        jobStore: () => _syncRuntime?.jobStore,
        paths: _photoPaths,
        logger: _logger,
      ),
      markers: _reportMarkers,
      jobStore: () => _syncRuntime?.jobStore,
      currentUserId: () => _authRepository.currentUserId,
      engine: () => _syncRuntime?.engine,
      logger: _logger,
    );

    _reportRepository = ReportRepositoryImpl(
      localDataSource: _reportLocalDataSource,
      queueRepository: _queueRepository,
      remoteDataSource: _reportRemoteDataSource,
      catalogLocalDataSource: _catalogLocalDataSource,
      productEnqueuer: ProductJobEnqueuer(
        jobStore: () => _syncRuntime?.jobStore,
        logger: _logger,
      ),
      getUserId: () => _authRepository.currentUserId ?? '',
    );

    // Servicio centralizado de drafts
    _reportDraftService = ReportDraftService(
      draftsBox: _draftsBox,
      currentUserId: () => _authRepository.currentUserId,
    );
    final retiredDrafts = RetiredDrafts(
      catalog: _catalogLocalDataSource,
      retention: _catalogRetention,
      drafts: _reportDraftService,
      markers: ReportMarkers(_mappingsBox),
      resolvePhoto: _resolveDraftPhoto,
      exportDirectory: () async =>
          (await getApplicationDocumentsDirectory()).path,
      share: (zipPath, subject) async {
        await Share.shareXFiles([XFile(zipPath)], subject: subject);
      },
    );
    _retiredDrafts = retiredDrafts;
    _reportDraftService.keepsDraft = (draft) =>
        retiredDrafts.retiredIn(draft).isNotEmpty;
    
    // Limpiar drafts corruptos de sesiones anteriores (fire-and-forget)
    _reportDraftService.cleanupCorruptedDrafts().then((deleted) {
      if (deleted > 0) {
        _logger.warn('Cleaned up $deleted corrupted drafts', ctx: {
          'event': 'draft_cleanup',
          'deleted_count': deleted,
        });
      }
    });

    // Notification repository y sync service
    _notificationRepository = NotificationRepositoryImpl(
      remoteDataSource: _notificationRemoteDataSource,
      getCurrentUserId: () => _authRepository.currentUserId ?? '',
      logger: _logger,
    );

    _notificationSyncService = NotificationSyncService(
      logger: _logger,
      pollInterval: const Duration(minutes: 5),
    );

    // Visita repository con soporte offline
    _visitaStateCache = VisitaStateCache(
      box: _visitaStateBox,
      currentUserId: () => _authRepository.currentUserId,
    );
    final visitaRepoImpl = VisitaRepositoryImpl(
      supabase: Supabase.instance.client,
      logger: _logger,
    );
    _visitaRepository = QueuedVisitaRepository(
      inner: visitaRepoImpl,
      enqueuer: VisitaJobEnqueuer(
        jobStore: () => _syncRuntime?.jobStore,
        isOffline: _isOffline,
        logger: _logger,
      ),
      localCache: _visitaStateCache,
      logger: _logger,
      getPileteroId: () => _authRepository.currentUserId ?? '',
    );
  }

  /// Si el teléfono está sin red ahora (marca «registrado sin conexión» de las
  /// visitas). Sin motor, o si no se puede leer, se dice que no.
  Future<bool> _isOffline() async {
    final connectivity = _syncConnectivityPort;
    if (connectivity == null) return false;
    return (await connectivity.check()) == NetworkKind.none;
  }

  void _createSyncServices() {
    _syncEngine = SyncEngine(
      catalogRepository: _catalogRepository,
      connectivityService: _connectivityService,
      logger: _logger,
      ensureSession: () => _authRepository.ensureValidSdkSession(),
    );
  }

  /// Cómo se muestran las fotos de un reporte del servidor: teléfono, caché o
  /// link firmado de `sign-read` (ADR-009).
  late final ReportPhotoLoader reportPhotoLoader = ReportPhotoLoader(
    signer: SignReadPhotoUrlSigner(
      functions: () => Supabase.instance.client.functions,
    ),
    cache: FlutterPhotoImageCache(),
    localFiles: JobStoreLocalPhotos(
      jobStore: () => _syncRuntime?.jobStore,
      paths: _photoPaths,
    ),
  );

  /// Las rutas de las fotos: relativas a la carpeta de documentos de hoy (D-27).
  /// La foto de un borrador en la carpeta de documentos de hoy (en iOS la ruta
  /// absoluta guardada puede ser de otro contenedor).
  Future<String> _resolveDraftPhoto(String storedPath) async {
    try {
      return await _photoPaths.resolve(await _photoPaths.toRelative(storedPath));
    } on ArgumentError {
      final parts = storedPath.replaceAll(r'\', '/').split('/');
      if (parts.length >= 2 && parts[parts.length - 2] == 'report_photos') {
        return _photoPaths.resolve('report_photos/${parts.last}');
      }
      return storedPath;
    }
  }

  late final PhotoPaths _photoPaths = PhotoPaths(
    documentsDirectory: () async =>
        (await getApplicationDocumentsDirectory()).path,
  );

  /// Arma y arranca el motor nuevo (SYNC-22, mobile#65): almacén sobre Hive,
  /// transporte (datos y fotos), sesión y conectividad. Encolan en él los
  /// reportes con sus fotos (#42), los productos agregados a un reporte (#33) y
  /// las visitas (#34): es la única vía de subida de la app.
  ///
  /// Si algo falla, no se detiene el arranque: enviar un reporte, agregar un
  /// producto o registrar una visita avisa que no se pudo guardar (nada se
  /// pierde en silencio) y el borrador queda como estaba.
  Future<void> _startSyncRuntime() async {
    if (_syncRuntime != null) return;
    try {
      final client = Supabase.instance.client;
      final dir = await getApplicationDocumentsDirectory();
      final opening = await HiveJobStore.open(
        directoryPath: dir.path,
        logger: _logger,
      );
      final triggers = BroadcastSyncTriggers();
      final session = SupabaseSessionPort(
        auth: client.auth,
        triggers: triggers,
      );
      final connectivity = PluginConnectivityPort.fromPlugin();
      // El almacén deja constancia de un reporte descartado, venga de donde
      // venga el descarte: la reconciliación del arranque no lo vuelve a encolar.
      final discardRecording = DiscardRecordingJobStore(
        inner: opening.store,
        onReportDiscarded: _reportMarkers.markDiscarded,
        logger: _logger,
      );
      // Medición de la sincronización (SYNC-34): anota, sin datos personales,
      // lo que el servidor confirma o rechaza.
      final measurement = SyncMeasurementRecorder(
        reporter: crashReporter,
        store: discardRecording,
        currentUserId: () => session.currentUserId,
        logger: _logger,
      );
      final store = MeasuringJobStore(
        inner: discardRecording,
        recorder: measurement,
      );
      await _registerStoreNotice(opening);
      final reconciler = ReportReconciler(
        drafts: () => _draftsBox.values,
        markDraftComplete: (id) =>
            _reportLocalDataSource.updateDraftStatus(id, DraftStatus.complete),
        store: store,
        enqueuer: ReportJobEnqueuer(
          jobStore: () => _syncRuntime?.jobStore,
          paths: _photoPaths,
          logger: _logger,
        ),
        markers: _reportMarkers,
        logger: _logger,
      );
      _reportReconciler = reconciler;
      final progress = BroadcastSyncProgress();
      final signUpload = SupabaseSignUploadApi.fromClient(client);
      final runtime = SyncRuntime(
        store: store,
        transport: RoutingJobTransport(
          data: SupabaseJobTransport.fromClient(
            client,
            session: session,
            lookup: store.get,
          ),
          photos: PhotoUploadTransport(
            api: signUpload,
            putClient: HttpObjectPutClient(),
            paths: _photoPaths,
            session: session,
            onOriginalArrived: _onOriginalPhotoArrived,
          ),
        ),
        session: session,
        connectivity: connectivity,
        triggers: triggers,
        progress: progress,
        // «Subir fotos solo con Wi-Fi» (SYNC-33, mobile#40): el motor le
        // pregunta antes de tomar cada foto.
        photoPolicy: WifiOnlyPhotoPolicy(
          preference: _photoUploadPreference,
          connectivity: connectivity,
        ),
        measurement: measurement,
        // La prórroga al salir existe solo en iOS (M-38b).
        backgroundGrace: Platform.isIOS
            ? AppBackgroundGrace.instance(logger: _logger)
            : null,
        // La bajada de catálogos corre en el mismo ciclo, después de subir
        // (SYNC-28): mismos disparadores, con sus esperas mínimas.
        cycleTasks: [
          // Después de subir: marca lo confirmado, barre las fotos, purga lo
          // hecho y limpia los borradores viejos (SYNC-26, mobile#42).
          ReportHousekeepingTask(
            reconciler: reconciler,
            sweeper: PhotoFileSweeper.forDrafts(
              store: store,
              paths: _photoPaths,
              clock: const SystemClock(),
              drafts: () => _draftsBox,
              gates: [hiveJobStoreSweepGate(opening)],
              logger: _logger,
            ),
            // Las fotos que quedaron en el teléfono sin trabajo (mobile#152).
            stuckSweeper: StuckPhotoSweeper(
              store: store,
              paths: _photoPaths,
              clock: const SystemClock(),
              drafts: () => _draftsBox,
              sentReportIds: _reportMarkers.enqueuedIdsOf,
              confirm: (photoId) => signUpload
                  .confirm(photoId: photoId)
                  .timeout(defaultSignUploadTimeout),
              gates: [hiveJobStoreSweepGate(opening)],
              logger: _logger,
            ),
            store: store,
            cleanupDrafts: () => cleanupOldDrafts(
              draftsBox: _draftsBox,
              mappingsBox: _mappingsBox,
              isSettled: _reportMarkers.isDiscarded,
              logger: _logger,
            ),
            logger: _logger,
          ),
          // Lo dado de baja que ya nada nombra se borra (mobile#146).
          CatalogReleaseTask(
            release: _catalogLocalDataSource.releaseRetired,
            logger: _logger,
          ),
          // Saca las muestras de SYNC-34 y mira la antigüedad de la cola.
          SyncMeasurementTask(measurement),
          CatalogDownloadTask(
            logger: _logger,
            download: () async {
              final result = await _syncEngine.syncCatalogs();
              if (result.skipped) return CatalogDownloadOutcome.skipped;
              return result.success
                  ? CatalogDownloadOutcome.done
                  : CatalogDownloadOutcome.failed;
            },
          ),
        ],
        logger: _logger,
      );
      _syncProgress = progress;
      _signUploadApi = signUpload;
      _syncStoreOpening = opening;
      _syncSessionPort = session;
      _syncConnectivityPort = connectivity;
      _syncRuntime = runtime;
      await runtime.start();
      _startForegroundBridge(progress);
      unawaited(reconcileReports());
      _logger.info('Motor de sincronización nuevo arrancado', ctx: {
        'event': 'sync_runtime_started',
        'store_needs_notice': opening.needsNotice,
      });
    } catch (e, st) {
      _logger.error('El motor de sincronización nuevo no arrancó', ctx: {
        'event': 'sync_runtime_start_failed',
        'error': e.toString(),
        'stack': st.toString(),
      });
    }
  }

  /// Deja la marca del aviso «no pudimos leer lo pendiente de envío» si el
  /// almacén del motor se apartó o tiene entradas ilegibles (P1, 21/12/2026).
  /// Nunca lanza: sin el aviso la app funciona igual y el hecho queda en el log.
  Future<void> _registerStoreNotice(HiveJobStoreOpening opening) async {
    try {
      final settings = await Hive.openBox<dynamic>(HiveBoxes.settings);
      final store = SyncStoreNoticeStore(settings);
      _syncStoreNoticeStore = store;
      _originalPhotoNoticeStore = OriginalPhotoNoticeStore(settings);
      await store.registerOpening(
        quarantined: opening.quarantinedPath != null,
        unreadable: opening.unreadableKeys.length,
      );
    } catch (e) {
      _logger.error('Could not persist the sync store notice', ctx: {
        'event': 'sync_store_notice_error',
        'error': e.toString(),
      });
    }
  }

  SyncStoreNoticeStore? _syncStoreNoticeStore;

  /// Marca del aviso «la foto original ya había llegado» (`null` si el box de
  /// ajustes no abrió). Home la lee con `showPendingOriginalPhotoNotice`.
  OriginalPhotoNoticeStore? get originalPhotoNoticeStore =>
      _originalPhotoNoticeStore;
  OriginalPhotoNoticeStore? _originalPhotoNoticeStore;

  /// Se emite cuando queda una marca nueva: Home avisa en el momento.
  Stream<void> get originalPhotoNotices => _originalPhotoNotices.stream;
  final StreamController<void> _originalPhotoNotices =
      StreamController<void>.broadcast();

  /// El borrador pasa a nombrar [newRelativePath] donde nombraba
  /// [oldRelativePath] (mobile#147, «Sacar de nuevo»).
  Future<void> _replaceDraftPhoto(
    String reportLocalId,
    String oldRelativePath,
    String newRelativePath,
  ) async => replaceDraftPhoto(
    drafts: _draftsBox,
    reportLocalId: reportLocalId,
    oldRelativePath: oldRelativePath,
    newPath: await _photoPaths.resolve(newRelativePath),
  );

  /// La foto que se sacó de nuevo no se envía: la original ya había llegado.
  /// Cada paso se intenta por separado: que falle uno no frena el otro.
  Future<void> _onOriginalPhotoArrived(
    String ownerId,
    PhotoJobPayload payload,
    ReplacedPhoto original,
  ) async {
    final path = original.relativePath;
    if (path != null) {
      try {
        await _replaceDraftPhoto(
          payload.reportLocalId,
          payload.relativePath,
          path,
        );
      } on Object catch (e) {
        logIgnored('original_photo_draft', e);
      }
    }
    try {
      await _originalPhotoNoticeStore?.save(ownerId);
      _originalPhotoNotices.add(null);
    } on Object catch (e) {
      logIgnored('original_photo_notice', e);
    }
  }
  ReportReconciler? _reportReconciler;
  Future<void>? _reconciling;

  /// Marca persistente del aviso del almacén apartado (`null` si el box de
  /// ajustes no abrió). Home la lee con `showPendingSyncStoreNotice`.
  SyncStoreNoticeStore? get syncStoreNoticeStore => _syncStoreNoticeStore;

  /// Asigna al usuario de la sesión los borradores que no tienen dueño (los de
  /// antes de que cada borrador tuviera uno): el primer usuario que inicia
  /// sesión después de la actualización los hereda y los ve. Va ANTES de mostrar
  /// la app y de reconciliar. Es seguro repetirla. Nunca lanza.
  Future<void> adoptUnownedDrafts() async {
    try {
      await _reportDraftService.adoptUnowned();
    } catch (e) {
      logIgnored('drafts_adopt', e);
    }
  }

  /// Compara los borradores con el almacén del motor y repara lo que falte
  /// (SYNC-26, T-09): completa la marca de un borrador cuyo trabajo ya está, y
  /// vuelve a encolar el reporte de un borrador cuyo trabajo se perdió. Solo del
  /// usuario de la sesión. Es seguro llamarla seguido: una sola corre a la vez y
  /// repetirla no duplica nada. Nunca lanza.
  Future<void> reconcileReports() {
    final running = _reconciling;
    if (running != null) return running;
    final future = _reconcileReports().whenComplete(() => _reconciling = null);
    _reconciling = future;
    return future;
  }

  Future<void> _reconcileReports() async {
    try {
      final reconciler = _reportReconciler;
      final owner = _authRepository.currentUserId;
      if (reconciler == null || owner == null || owner.isEmpty) return;
      final result = await reconciler.reconcile(ownerId: owner);
      if (result.markedComplete > 0 || result.requeued > 0 || result.failed > 0) {
        _logger.info('Reconciliación de reportes: $result', ctx: {
          'event': 'report_reconcile_done',
          'marked': result.markedComplete,
          'requeued': result.requeued,
          'failed': result.failed,
        });
      }
    } catch (e) {
      logIgnored('report_reconcile', e);
    }
  }

  /// Conecta el motor con el servicio en primer plano de Android. Fuera de
  /// Android no hay servicio. Un fallo acá no frena el motor: la subida sigue
  /// sin servicio.
  void _startForegroundBridge(BroadcastSyncProgress progress) {
    if (!Platform.isAndroid || _syncForegroundBridge != null) return;
    try {
      final bridge = SyncForegroundBridge(
        progress: progress,
        service: AppUploadForegroundService.instance(logger: _logger),
        preference: _backgroundUploadPreference,
        isAppInForeground: SyncForegroundBridge.appInForeground,
        logger: _logger,
      )..start();
      bridge.isServiceRunning.addListener(
        () => _uploadServiceRunning.value = bridge.isServiceRunning.value,
      );
      bridge.fallbacks.listen((reason) {
        if (!_backgroundUploadFallbacks.isClosed) {
          _backgroundUploadFallbacks.add(reason);
        }
      });
      _syncForegroundBridge = bridge;
    } catch (e, st) {
      _logger.error('El servicio en primer plano no se conectó al motor', ctx: {
        'event': 'sync_foreground_bridge_start_failed',
        'error': e.toString(),
        'stack': st.toString(),
      });
    }
  }

  /// Deja constancia (nivel `warn`) de un error que el llamador decide no
  /// propagar. Es seguro llamarlo antes de [init]: todavía no hay logger y no
  /// hace nada.
  void logIgnored(String event, Object error) {
    if (!_initialized) return;
    _logger.warn('Error ignorado ($event)', ctx: {
      'event': event,
      'error': error.toString(),
    });
  }

  /// Limpia todos los datos y cierra conexiones.
  Future<void> dispose() async {
    _logger.info('Cerrando servicios...', ctx: {'event': 'app_dispose'});

    _authRepository.dispose();
    _connectivityService.dispose();
    unawaited(_notificationSyncService.dispose());
    await _syncForegroundBridge?.dispose();
    await _backgroundUploadFallbacks.close();
    _syncStatusHub.release();
    await _syncRuntime?.dispose();
    _syncProgress?.dispose();
    await _syncSessionPort?.dispose();
    await _syncConnectivityPort?.dispose();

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
    await _syncStateBox.clear();
    await _retiredBox.clear();
    await _draftsBox.clear();
    await _sessionBox.clear();
    await _profileBox.clear();
    await _mappingsBox.clear();
    await _visitaStateBox.clear();
  }
}

/// Alias para acceso fácil.
ServiceLocator get sl => ServiceLocator.instance;
