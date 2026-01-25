import Flutter
import UIKit
import workmanager

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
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
    
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
