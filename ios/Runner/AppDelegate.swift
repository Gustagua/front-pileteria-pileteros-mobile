import Flutter
import UIKit
import workmanager_apple
import FirebaseCore
import FirebaseMessaging

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// Prórroga de iOS al salir y aviso «quedan N fotos». Vive tanto como la app.
  private var backgroundGrace: BackgroundGrace?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Inicializar Firebase solo si existe GoogleService-Info.plist.
    // FirebaseApp.configure() puede lanzar una NSException si el archivo no existe.
    if let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
       let firebaseOptions = FirebaseOptions(contentsOfFile: plistPath) {
      FirebaseApp.configure(options: firebaseOptions)
      print("[AppDelegate] ✅ Firebase configured successfully")
    } else {
      print("[AppDelegate] ⚠️ GoogleService-Info.plist not found, running without Firebase")
      print("[AppDelegate] Continuing in degraded mode (push notifications disabled)")
    }

    GeneratedPluginRegistrant.register(with: self)

    // Prórroga al salir de la app: el vencimiento se atiende acá, en nativo,
    // sin esperar a Dart (lib/infra/sync/background_grace/).
    if let registrar = registrar(forPlugin: "BackgroundGrace") {
      backgroundGrace = BackgroundGrace(messenger: registrar.messenger())
    }

    // Pantalla «Sincronización»: sin bloqueo automático mientras se mira. Mismo
    // canal que `MethodChannelScreenAwakeGateway` en Dart.
    if let registrar = registrar(forPlugin: "KeepScreenOn") {
      FlutterMethodChannel(
        name: "com.gustagua.gpg/keep_screen_on",
        binaryMessenger: registrar.messenger()
      ).setMethodCallHandler { call, result in
        switch call.method {
        case "enable":
          UIApplication.shared.isIdleTimerDisabled = true
          result(nil)
        case "disable":
          UIApplication.shared.isIdleTimerDisabled = false
          result(nil)
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }

    // Registrar callback de plugins para los isolates del worker.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }

    // CRITICAL: Registrar identificadores de BGTaskScheduler ANTES de que
    // didFinishLaunchingWithOptions retorne. Si no, BGTaskScheduler.submit
    // (que se llama desde Dart via Workmanager().registerPeriodicTask) lanza
    // error y los periodic tasks no corren en background.
    //
    // Estos IDs deben coincidir 1:1 con BGTaskSchedulerPermittedIdentifiers
    // en Info.plist y con WorkmanagerIds del lado Dart.
    //
    // Nota: registerOneOffTask en iOS usa UIApplication.beginBackgroundTask
    // (legacy), no BGTaskScheduler, así que initialUpload y los *_immediate
    // no necesitan pre-registro.
    if #available(iOS 13.0, *) {
      WorkmanagerPlugin.registerPeriodicTask(
        withIdentifier: "com.gustagua.gpg.reportUpload",
        frequency: nil
      )
      WorkmanagerPlugin.registerPeriodicTask(
        withIdentifier: "com.gustagua.gpg.draftCleanup",
        frequency: nil
      )
      WorkmanagerPlugin.registerPeriodicTask(
        withIdentifier: "com.gustagua.gpg.catalogSync",
        frequency: nil
      )
      WorkmanagerPlugin.registerPeriodicTask(
        withIdentifier: "com.gustagua.gpg.notificationSync",
        frequency: nil
      )
      print("[AppDelegate] ✅ BGTaskScheduler identifiers registered")
    }

    // Habilitar background fetch con mínimo intervalo (iOS decide cuándo ejecutar)
    UIApplication.shared.setMinimumBackgroundFetchInterval(
      UIApplication.backgroundFetchIntervalMinimum
    )
    
    // Configurar Firebase Messaging (solo si Firebase está disponible)
    if FirebaseApp.app() != nil {
      Messaging.messaging().delegate = self
      print("[AppDelegate] ✅ Firebase Messaging configured")

      // Solicitar permisos de notificación
      if #available(iOS 10.0, *) {
        UNUserNotificationCenter.current().delegate = self
        print("[AppDelegate] ✅ Notification center delegate set")
      }
    } else {
      print("[AppDelegate] ⚠️ Skipping Firebase Messaging setup (Firebase not available)")
    }
    
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
  
  // MARK: - Push Notifications
  
  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    // Pasar el token APNs a Firebase (solo si Firebase está disponible)
    if FirebaseApp.app() != nil {
      Messaging.messaging().apnsToken = deviceToken
      print("[AppDelegate] ✅ APNs token registered with Firebase")
    } else {
      print("[AppDelegate] ⚠️ APNs token received but Firebase not available")
    }
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }
  
  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    print("Failed to register for remote notifications: \(error)")
  }
}

// MARK: - MessagingDelegate

extension AppDelegate: MessagingDelegate {
  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    // Token FCM disponible - Flutter lo maneja via firebase_messaging
    print("FCM Token: \(fcmToken ?? "nil")")
    
    // Notificar a Flutter del nuevo token
    let dataDict: [String: String] = ["token": fcmToken ?? ""]
    NotificationCenter.default.post(
      name: Notification.Name("FCMToken"),
      object: nil,
      userInfo: dataDict
    )
  }
}
