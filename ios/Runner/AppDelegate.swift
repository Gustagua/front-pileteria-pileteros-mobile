import Flutter
import UIKit
import workmanager_apple
import FirebaseCore
import FirebaseMessaging

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Inicializar Firebase antes de cualquier otra cosa
    // IMPORTANTE: Si falla, loguear pero continuar (degraded mode sin push)
    do {
      FirebaseApp.configure()
      print("[AppDelegate] ✅ Firebase configured successfully")
    } catch {
      print("[AppDelegate] ⚠️ Firebase configuration failed: \(error)")
      print("[AppDelegate] Continuing in degraded mode (push notifications disabled)")
      // No hacer return false - continuar sin Firebase
    }

    GeneratedPluginRegistrant.register(with: self)
    
    // Registrar tareas de background para WorkManager (iOS 13+)
    // IMPORTANTE: Esto habilita background fetch para sincronización offline
    // El sistema iOS ejecutará estas tareas periódicamente, incluso con la app cerrada
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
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
