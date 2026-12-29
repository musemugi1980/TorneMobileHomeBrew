import AVFoundation
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Native AKE socket channels (IP TTL 3, plan 28).
    if let akeRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AkeSocketChannels")
    {
      AkeSocketHub.shared.register(messenger: akeRegistrar.messenger())
    }
    // Native wakelock channel (plan 35).
    if let wakelockRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "WakelockChannels")
    {
      WakelockHub.shared.register(messenger: wakelockRegistrar.messenger())
    }
    // Native share sheet channel (plan 46).
    if let shareRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "ShareChannels")
    {
      ShareHub.shared.register(messenger: shareRegistrar.messenger())
    }
    // Native external browser channel (plan 154).
    if let browserRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "ExternalBrowserChannels")
    {
      ExternalBrowserHub.shared.register(messenger: browserRegistrar.messenger())
    }
    // Diagnostics / health channel (fork mod.16 import):
    // antenna beep and health notifications.
    if let diagnosticsRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "DiagnosticsChannels")
    {
      DiagnosticsHub.shared.register(messenger: diagnosticsRegistrar.messenger())
    }
    // Native app icon channel (plan 173).
    if let appIconRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "AppIconChannels")
    {
      AppIconHub.shared.register(messenger: appIconRegistrar.messenger())
    }
    // Native local-notification channel (fork import, mod.15).
    if let notificationRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "LocalNotificationChannels")
    {
      LocalNotificationHub.shared.register(
        messenger: notificationRegistrar.messenger())
    }
  }
}

/// Native wakelock channel (plan 35): flips
/// `UIApplication.isIdleTimerDisabled` and returns the value read
/// back immediately afterwards, so the Dart side can prove from
/// the debug log whether the setting actually stuck.
///
/// This replaces wakelock_plus: in the build-13 field test
/// (iPhone, LiveContainer) the device slept mid-playback although
/// every enable had reported success — the plugin never reads the
/// value back, so a request the platform ignored was
/// indistinguishable from one that worked. Method channel
/// handlers are delivered on the main thread, so touching
/// UIApplication here is safe.
final class WakelockHub {
  static let shared = WakelockHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/wakelock", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setKeepAwake":
        let args = call.arguments as? [String: Any] ?? [:]
        let keepAwake = args["keepAwake"] as? Bool ?? false
        UIApplication.shared.isIdleTimerDisabled = keepAwake
        result(UIApplication.shared.isIdleTimerDisabled)
      case "getKeepAwake":
        result(UIApplication.shared.isIdleTimerDisabled)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Native share sheet channel (plan 46): presents
/// UIActivityViewController for the staged debug log copies, so
/// logs recorded on a directly sideloaded install — whose app
/// container cannot be pulled off the device the way a
/// LiveContainer container can — still leave the device.
///
/// The Dart side stages copies under the temporary directory and
/// passes their paths. On iPad the sheet is a popover and
/// presentation crashes without an anchor, so the Dart side also
/// passes the tapped tile's rect (in the Flutter view's
/// coordinates, which are the presenter's view coordinates).
final class ShareHub {
  static let shared = ShareHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/share_files", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "shareFiles":
        let args = call.arguments as? [String: Any] ?? [:]
        let paths = args["paths"] as? [String] ?? []
        guard !paths.isEmpty else {
          result(
            FlutterError(
              code: "no_files", message: "no files to share", details: nil))
          return
        }
        guard let presenter = ShareHub.topViewController() else {
          result(
            FlutterError(
              code: "no_presenter",
              message: "no view controller to present from", details: nil))
          return
        }
        let urls = paths.map { URL(fileURLWithPath: $0) }
        let activity = UIActivityViewController(
          activityItems: urls, applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
          popover.sourceView = presenter.view
          let x = args["originX"] as? Double ?? Double(presenter.view.bounds.midX)
          let y = args["originY"] as? Double ?? Double(presenter.view.bounds.midY)
          let width = args["originWidth"] as? Double ?? 0
          let height = args["originHeight"] as? Double ?? 0
          popover.sourceRect = CGRect(
            x: x, y: y, width: width, height: height)
        }
        presenter.present(activity, animated: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func topViewController() -> UIViewController? {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    var controller = window?.rootViewController
    while let presented = controller?.presentedViewController {
      controller = presented
    }
    return controller
  }
}

/// Native external browser channel (plan 154): opens the URL
/// the Dart side hands over — a registered unit's nasneHOME —
/// in the system browser, and answers whether the platform
/// took it, so a refusal reaches the user as a visible failure
/// instead of a dead tap.
final class ExternalBrowserHub {
  static let shared = ExternalBrowserHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/external_browser", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "canOpenUrl":
        guard let urlString = call.arguments as? String,
          let url = URL(string: urlString)
        else {
          result(false)
          return
        }
        result(UIApplication.shared.canOpenURL(url))
      case "openUrl":
        guard let urlString = call.arguments as? String,
          let url = URL(string: urlString)
        else {
          result(false)
          return
        }
        UIApplication.shared.open(url, options: [:]) { success in
          result(success)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Native app icon channel (plan 173): applies the icon the
/// Dart side selected in the settings screen through
/// `UIApplication.setAlternateIconName`. The primary icon (the
/// plan-173 default) is selected with a nil name. Hosts that
/// repackage the app — sideloading, LiveContainer — may refuse
/// or ignore the change; the answer reports whether the
/// platform took it, so a refusal is visible on the Dart side
/// instead of the tap looking dead.
final class AppIconHub {
  static let shared = AppIconHub()

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/app_icon", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setIcon":
        guard let icon = call.arguments as? String,
          UIApplication.shared.supportsAlternateIcons
        else {
          result(false)
          return
        }
        let name: String?
        switch icon {
        case "new": name = nil
        case "illustration": name = "AppIconIllustration"
        case "legacy": name = "AppIconLegacy"
        default:
          result(false)
          return
        }
        UIApplication.shared.setAlternateIconName(name) { error in
          result(error == nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}


/// Diagnostics / health channel (fork mod.16 import): the
/// antenna beep tone and health notifications. iOS has no
/// background periodic check here — the Dart foreground
/// checker notifies while the app runs, and the settings
/// screen says so.
final class DiagnosticsHub {
  static let shared = DiagnosticsHub()

  private let engine = AVAudioEngine()
  private var sourceNode: AVAudioSourceNode?
  private var phase: Double = 0
  private var frequencyHz: Double = 0

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/diagnostics", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(false)
        return
      }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "beepStart":
        result(self.beepStart(frequencyHz: args["frequencyHz"] as? Double ?? 0))
      case "beepStop":
        self.beepStop()
        result(nil)
      case "hasNotificationPermission":
        UNUserNotificationCenter.current().getNotificationSettings { settings in
          DispatchQueue.main.async {
            result(settings.authorizationStatus == .authorized
              || settings.authorizationStatus == .provisional)
          }
        }
      case "requestNotificationPermission":
        UNUserNotificationCenter.current().requestAuthorization(
          options: [.alert, .sound]
        ) { granted, _ in
          DispatchQueue.main.async { result(granted) }
        }
      case "openNotificationSettings":
        if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url, options: [:]) { success in
            result(success)
          }
        } else {
          result(false)
        }
      case "showHealthNotification":
        self.showNotification(
          title: args["title"] as? String ?? "",
          body: args["body"] as? String ?? "",
          abnormal: args["abnormal"] as? Bool ?? false,
          sound: args["sound"] as? String ?? "standard")
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func beepStart(frequencyHz: Double) -> Bool {
    guard frequencyHz > 0 else { return false }
    self.frequencyHz = frequencyHz
    if engine.isRunning { return true }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
      try session.setActive(true)
    } catch {
      return false
    }
    let format = AVAudioFormat(
      standardFormatWithSampleRate: 44100, channels: 1)!
    let node = AVAudioSourceNode { [weak self] _, _, frameCount, audioBufferList in
      guard let self else { return noErr }
      let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
      let step = 2.0 * Double.pi * self.frequencyHz / 44100.0
      for frame in 0..<Int(frameCount) {
        // Modest amplitude: an aiming aid, not an alarm.
        let value = Float(sin(self.phase) * 0.18)
        self.phase += step
        if self.phase > 2.0 * Double.pi { self.phase -= 2.0 * Double.pi }
        for buffer in buffers {
          let samples = buffer.mData!.assumingMemoryBound(to: Float.self)
          samples[frame] = value
        }
      }
      return noErr
    }
    sourceNode = node
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    do {
      try engine.start()
      return true
    } catch {
      beepStop()
      return false
    }
  }

  private func beepStop() {
    frequencyHz = 0
    if engine.isRunning { engine.stop() }
    if let node = sourceNode {
      engine.disconnectNodeOutput(node)
      engine.detach(node)
      sourceNode = nil
    }
  }

  private func showNotification(
    title: String, body: String, abnormal: Bool, sound: String
  ) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    switch sound {
    case "silent":
      content.sound = nil
    case "alarm":
      // iOS offers no separate alarm sound to apps; the
      // critical-sounding default is the closest normal
      // presentation, and the settings screen notes the
      // platform difference.
      content.sound = .default
    default:
      content.sound = .default
    }
    let request = UNNotificationRequest(
      identifier: abnormal ? "nasne-health-alert" : "nasne-health-recovery",
      content: content, trigger: nil)
    UNUserNotificationCenter.current().add(request)
  }
}

/// Native local-notification channel (fork import, mod.15):
/// the background-pause countdown. The Dart side hands over
/// the paused notice, one countdown step per minute and the
/// released confirmation; all of them are scheduled with
/// UNUserNotificationCenter up front, so the countdown
/// keeps arriving while the app itself is suspended. The
/// notice carries a long-press action that ends the viewing
/// (freeing the unit) through the Dart handler. A short
/// background grace task covers the release work itself.
final class LocalNotificationHub: NSObject, UNUserNotificationCenterDelegate {
  static let shared = LocalNotificationHub()

  private static let categoryId = "TMHB_BG_SESSION"
  private static let stopActionId = "STOP_SESSION"
  private static let activeNotificationId = "tmhb_bg_session"
  private static let releasedNotificationId = "tmhb_bg_released"
  private static let stepNotificationPrefix = "tmhb_bg_session_step_"
  private static let maxStepCount = 60

  private var methodChannel: FlutterMethodChannel?
  private var graceTaskId: UIBackgroundTaskIdentifier = .invalid
  private var categoryRegistered = false

  func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "com.markun.tmhb/local_notifications",
      binaryMessenger: messenger
    )
    methodChannel = channel
    UNUserNotificationCenter.current().delegate = self
    registerCategoryIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleMethodCall(call, result: result)
    }
  }

  private func registerCategoryIfNeeded() {
    if categoryRegistered { return }
    categoryRegistered = true
    let stopAction = UNNotificationAction(
      identifier: LocalNotificationHub.stopActionId,
      title: "視聴を終了（nasne 解放）",
      options: [.destructive]
    )
    let category = UNNotificationCategory(
      identifier: LocalNotificationHub.categoryId,
      actions: [stopAction],
      intentIdentifiers: [],
      options: []
    )
    UNUserNotificationCenter.current().setNotificationCategories([category])
  }

  private func handleMethodCall(
    _ call: FlutterMethodCall, result: @escaping FlutterResult
  ) {
    switch call.method {
    case "requestPermission":
      registerCategoryIfNeeded()
      UNUserNotificationCenter.current().requestAuthorization(
        options: [.alert, .sound]
      ) { granted, _ in
        DispatchQueue.main.async { result(granted) }
      }
    case "showBackgroundSessionNotification":
      let args = call.arguments as? [String: Any] ?? [:]
      scheduleBackgroundNotifications(
        title: (args["title"] as? String) ?? "torne mobile HB",
        body: (args["body"] as? String) ?? "バックグラウンドで一時停止中です",
        releaseMinutes: (args["releaseMinutes"] as? NSNumber)?.intValue ?? 0,
        countdownUpdates: (args["countdownUpdates"] as? [[String: Any]]) ?? [],
        releasedTitle: (args["releasedTitle"] as? String)
          ?? "nasne の接続を解放しました",
        releasedBody: (args["releasedBody"] as? String)
          ?? "バックグラウンド一時停止が続いたため視聴を終了しました"
      )
      result(nil)
    case "cancelBackgroundSessionNotifications":
      cancelAllSessionNotifications()
      result(nil)
    case "beginBackgroundGraceTask":
      beginGraceTask()
      result(nil)
    case "endBackgroundGraceTask":
      endGraceTask()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func scheduleBackgroundNotifications(
    title: String,
    body: String,
    releaseMinutes: Int,
    countdownUpdates: [[String: Any]],
    releasedTitle: String,
    releasedBody: String
  ) {
    cancelAllSessionNotifications()
    let center = UNUserNotificationCenter.current()

    func content(_ title: String, _ body: String, passive: Bool)
      -> UNMutableNotificationContent
    {
      let content = UNMutableNotificationContent()
      content.title = title
      content.body = body
      content.categoryIdentifier = LocalNotificationHub.categoryId
      content.threadIdentifier = LocalNotificationHub.activeNotificationId
      if passive {
        // Countdown steps replace the notice quietly: no
        // sound, no banner over whatever the viewer moved
        // on to — the remaining minutes are there when they
        // look, not an interruption every minute.
        content.sound = nil
        if #available(iOS 15.0, *) {
          content.interruptionLevel = .passive
        }
      }
      return content
    }

    center.add(
      UNNotificationRequest(
        identifier: LocalNotificationHub.activeNotificationId,
        content: content(title, body, passive: false),
        trigger: UNTimeIntervalNotificationTrigger(
          timeInterval: 0.5, repeats: false)
      ))

    for (index, step) in countdownUpdates
      .prefix(LocalNotificationHub.maxStepCount).enumerated()
    {
      let delaySeconds = (step["delaySeconds"] as? NSNumber)?.doubleValue ?? 0
      guard delaySeconds >= 1 else { continue }
      center.add(
        UNNotificationRequest(
          identifier: "\(LocalNotificationHub.stepNotificationPrefix)\(index)",
          content: content(
            (step["title"] as? String) ?? title,
            (step["body"] as? String) ?? body,
            passive: true),
          trigger: UNTimeIntervalNotificationTrigger(
            timeInterval: delaySeconds, repeats: false)
        ))
    }

    if releaseMinutes > 0 {
      center.add(
        UNNotificationRequest(
          identifier: LocalNotificationHub.releasedNotificationId,
          content: content(releasedTitle, releasedBody, passive: false),
          trigger: UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(releaseMinutes * 60), repeats: false)
        ))
    }
  }

  private func cancelAllSessionNotifications() {
    var ids = [
      LocalNotificationHub.activeNotificationId,
      LocalNotificationHub.releasedNotificationId,
    ]
    for index in 0..<LocalNotificationHub.maxStepCount {
      ids.append("\(LocalNotificationHub.stepNotificationPrefix)\(index)")
    }
    let center = UNUserNotificationCenter.current()
    center.removePendingNotificationRequests(withIdentifiers: ids)
    center.removeDeliveredNotifications(withIdentifiers: ids)
  }

  private func beginGraceTask() {
    endGraceTask()
    graceTaskId = UIApplication.shared.beginBackgroundTask(
      withName: "TmhbBgIdleGrace"
    ) { [weak self] in
      DispatchQueue.main.async { self?.endGraceTask() }
    }
  }

  private func endGraceTask() {
    if graceTaskId != .invalid {
      let id = graceTaskId
      graceTaskId = .invalid
      UIApplication.shared.endBackgroundTask(id)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler:
      @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(iOS 14.0, *) {
      completionHandler([.banner, .list])
    } else {
      completionHandler([.alert])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    guard response.actionIdentifier == LocalNotificationHub.stopActionId else {
      completionHandler()
      return
    }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        completionHandler()
        return
      }
      self.beginGraceTask()
      self.methodChannel?.invokeMethod(
        "onBackgroundStopRequested", arguments: nil
      ) { [weak self] _ in
        DispatchQueue.main.async {
          self?.endGraceTask()
          completionHandler()
        }
      }
    }
  }
}
