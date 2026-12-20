import Flutter
import UIKit
import UserNotifications

/// Prórroga de iOS al salir de la app (`beginBackgroundTask`) y aviso local
/// «quedan N fotos», todo atendido en código nativo.
///
/// iOS da unos 30 segundos (no documenta cuántos) para terminar lo que está en
/// curso. Cuando vencen, llama a `expirationHandler` y, si la tarea no se
/// cierra ahí mismo, mata la app. Por eso el vencimiento se atiende acá, sin
/// esperar a Dart: el motor de Flutter puede estar ocupado o congelado y no
/// llegaría a tiempo. A Dart solo se le avisa (canal `ending` poco antes y
/// `expired` al vencer) para que corte limpio y deje el trabajo pendiente.
///
/// El aviso lleva el texto que Dart dejó en la última llamada, así no hace
/// falta Dart para mostrarlo. Se muestra una sola vez por salida.
///
/// Canal `com.gustagua.gpg/background_grace` (lado Dart:
/// `lib/infra/sync/background_grace/`):
///  - `begin {remainingPhotos, title, body}` → Bool (false si iOS no la da);
///    si ya hay una en curso solo actualiza el aviso;
///  - `update {…}` → cambia el aviso sin mostrarlo;
///  - `end {…}` → suelta la prórroga; si quedan fotos y la app no está en
///    pantalla, muestra el aviso. Es idempotente.
final class BackgroundGrace {
  static let channelName = "com.gustagua.gpg/background_grace"

  /// Identificador fijo: un segundo aviso reemplaza al primero, nunca se suman.
  static let notificationIdentifier = "com.gustagua.gpg.pendingPhotos"

  /// Cuántos segundos antes del vencimiento se le avisa a Dart que corte.
  static let warningLeadSeconds: TimeInterval = 5

  private struct Notice {
    let remainingPhotos: Int
    let title: String
    let body: String

    init?(_ arguments: Any?) {
      guard let map = arguments as? [String: Any],
            let remaining = map["remainingPhotos"] as? Int,
            let title = map["title"] as? String,
            let body = map["body"] as? String else { return nil }
      self.remainingPhotos = remaining
      self.title = title
      self.body = body
    }
  }

  private let channel: FlutterMethodChannel
  private var taskId: UIBackgroundTaskIdentifier = .invalid
  private var notice: Notice?
  private var noticeShown = false
  private var warningTimer: DispatchSourceTimer?
  private var observers: [NSObjectProtocol] = []

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: BackgroundGrace.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }

    let center = NotificationCenter.default
    // Si la prórroga ya estaba pedida cuando la app pasa a segundo plano, la
    // cuenta regresiva empieza ahora.
    observers.append(center.addObserver(
      forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self = self, self.taskId != .invalid else { return }
      self.scheduleWarning()
    })
    // El piletero volvió: el aviso «quedan N fotos» ya no sirve.
    observers.append(center.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { [weak self] _ in
      self?.cancelWarning()
      self?.noticeShown = false
      let notifications = UNUserNotificationCenter.current()
      notifications.removeDeliveredNotifications(withIdentifiers: [BackgroundGrace.notificationIdentifier])
      notifications.removePendingNotificationRequests(withIdentifiers: [BackgroundGrace.notificationIdentifier])
    })
  }

  deinit {
    observers.forEach { NotificationCenter.default.removeObserver($0) }
  }

  // MARK: - Canal

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "begin":
      guard let newNotice = Notice(call.arguments) else {
        result(FlutterError(code: "bad_arguments", message: "begin sin aviso válido", details: nil))
        return
      }
      result(begin(newNotice))
    case "update":
      guard let newNotice = Notice(call.arguments) else {
        result(FlutterError(code: "bad_arguments", message: "update sin aviso válido", details: nil))
        return
      }
      notice = newNotice
      result(nil)
    case "end":
      if let newNotice = Notice(call.arguments) { notice = newNotice }
      end()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Prórroga

  private func begin(_ newNotice: Notice) -> Bool {
    notice = newNotice
    // Ya hay una en curso (doble pedido): se conserva, solo cambia el aviso.
    if taskId != .invalid { return true }

    noticeShown = false
    taskId = UIApplication.shared.beginBackgroundTask(withName: "gpg.upload-grace") { [weak self] in
      self?.expired()
    }
    guard taskId != .invalid else { return false }
    scheduleWarning()
    return true
  }

  /// Vencimiento: corre en el hilo principal y la tarea tiene que cerrarse
  /// antes de volver. No espera a Dart.
  private func expired() {
    postNoticeIfNeeded()
    // Aviso a Dart sin esperar su respuesta.
    channel.invokeMethod("expired", arguments: nil)
    finish()
  }

  /// Suelta la prórroga por pedido de Dart (terminó, o cortó limpio).
  private func end() {
    if UIApplication.shared.applicationState != .active {
      postNoticeIfNeeded()
    }
    finish()
  }

  private func finish() {
    cancelWarning()
    guard taskId != .invalid else { return }
    let id = taskId
    taskId = .invalid
    UIApplication.shared.endBackgroundTask(id)
  }

  // MARK: - Cuenta regresiva hacia Dart

  private func scheduleWarning() {
    cancelWarning()
    let app = UIApplication.shared
    // En pantalla, `backgroundTimeRemaining` es un valor enorme: no hay cuenta.
    guard app.applicationState == .background else { return }
    let remaining = app.backgroundTimeRemaining
    guard remaining.isFinite, remaining < 10 * 60 else { return }

    let delay = max(0, remaining - BackgroundGrace.warningLeadSeconds)
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now() + delay)
    timer.setEventHandler { [weak self] in
      self?.channel.invokeMethod("ending", arguments: nil)
    }
    timer.resume()
    warningTimer = timer
  }

  private func cancelWarning() {
    warningTimer?.cancel()
    warningTimer = nil
  }

  // MARK: - Aviso local

  /// Una sola vez por salida, y solo si quedan fotos.
  private func postNoticeIfNeeded() {
    guard !noticeShown, let notice = notice, notice.remainingPhotos > 0 else { return }
    noticeShown = true

    let content = UNMutableNotificationContent()
    content.title = notice.title
    content.body = notice.body
    content.sound = .default

    // Sin disparador: sale ya. Mismo identificador que el anterior: lo reemplaza.
    let request = UNNotificationRequest(
      identifier: BackgroundGrace.notificationIdentifier, content: content, trigger: nil
    )
    UNUserNotificationCenter.current().add(request) { error in
      if let error = error {
        print("[BackgroundGrace] No se pudo mostrar el aviso: \(error)")
      }
    }
  }
}
