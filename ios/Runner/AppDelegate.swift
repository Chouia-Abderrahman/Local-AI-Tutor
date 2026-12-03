import BackgroundTasks
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var backupChannel: FlutterMethodChannel?
  private var backgroundWork: BackgroundWork?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LocalAiTutorNative")
    else { return }
    let messenger = registrar.messenger()
    registerBackupExclusion(messenger)
    backgroundWork = BackgroundWork(messenger: messenger)
  }

  /// `local_ai_tutor/backup`: keeps a directory out of iCloud and device
  /// backups. The models are gigabytes the user can download again, and the
  /// App Store wants backups to hold only what the user made.
  private func registerBackupExclusion(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "local_ai_tutor/backup", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "exclude", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      var url = URL(fileURLWithPath: path)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(true)
      } catch {
        result(FlutterError(code: "backup", message: error.localizedDescription, details: nil))
      }
    }
    backupChannel = channel
  }
}

/// `local_ai_tutor/background`: lets the app's work go on after the user
/// leaves it, through a continued processing task (iOS 26 and later). The
/// system shows the task as a Live Activity with a progress bar and a button
/// to stop it. The work itself runs in the app's Dart isolate; this only
/// tells the system that the app is busy and how far along it is.
///
/// Dart calls `begin` (title, subtitle, gpu), `update` (title, subtitle,
/// percent) and `end`; this calls `started` (gpu) when the system starts the
/// task and `expired` when it ends it (the user stopped it, or the system
/// needed the resources). Before iOS 26 `begin` answers false.
final class BackgroundWork {
  private let channel: FlutterMethodChannel
  /// The running `BGContinuedProcessingTask`; typed loosely because the class
  /// only exists on iOS 26 and later.
  private var current: AnyObject?
  private var registered = false
  private var requestedGpu = false

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "local_ai_tutor/background", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    #if compiler(>=6.2)
    if #available(iOS 26.0, *) {
      let arguments = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "begin":
        result(begin(arguments))
      case "update":
        update(arguments)
        result(nil)
      case "end":
        end()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
      return
    }
    #endif
    // Before iOS 26 (or built with an older Xcode) there is nothing to start.
    result(call.method == "begin" ? false : nil)
  }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
extension BackgroundWork {
  /// Must also be listed in Info.plist under BGTaskSchedulerPermittedIdentifiers
  /// (as `$(PRODUCT_BUNDLE_IDENTIFIER).work`).
  fileprivate static var identifier: String {
    return (Bundle.main.bundleIdentifier ?? "") + ".work"
  }

  fileprivate func begin(_ arguments: [String: Any]) -> Bool {
    let scheduler = BGTaskScheduler.shared
    if !registered {
      registered = scheduler.register(
        forTaskWithIdentifier: BackgroundWork.identifier,
        using: nil
      ) { [weak self] task in
        guard let task = task as? BGContinuedProcessingTask else { return }
        DispatchQueue.main.async { self?.attach(task) }
      }
    }
    guard registered else { return false }

    let request = BGContinuedProcessingTaskRequest(
      identifier: BackgroundWork.identifier,
      title: arguments["title"] as? String ?? "",
      subtitle: arguments["subtitle"] as? String ?? ""
    )
    requestedGpu = false
    if arguments["gpu"] as? Bool == true, BGTaskScheduler.supportedResources.contains(.gpu) {
      request.requiredResources = .gpu
      requestedGpu = true
    }
    do {
      try scheduler.submit(request)
      return true
    } catch {
      NSLog("LocalAiTutor: could not start the background task: \(error)")
      return false
    }
  }

  fileprivate func attach(_ task: BGContinuedProcessingTask) {
    current = task
    task.progress.totalUnitCount = 100
    task.progress.completedUnitCount = 0
    task.expirationHandler = { [weak self] in
      DispatchQueue.main.async { self?.expired(task) }
    }
    channel.invokeMethod("started", arguments: ["gpu": requestedGpu])
  }

  fileprivate func expired(_ task: BGContinuedProcessingTask) {
    guard current === task else { return }
    current = nil
    task.setTaskCompleted(success: false)
    channel.invokeMethod("expired", arguments: nil)
  }

  fileprivate func update(_ arguments: [String: Any]) {
    guard let task = current as? BGContinuedProcessingTask else { return }
    task.updateTitle(
      arguments["title"] as? String ?? task.title,
      subtitle: arguments["subtitle"] as? String ?? task.subtitle
    )
    if let percent = arguments["percent"] as? Int {
      task.progress.completedUnitCount = Int64(percent)
    }
  }

  fileprivate func end() {
    guard let task = current as? BGContinuedProcessingTask else {
      // Asked for but not started yet: drop the request.
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: BackgroundWork.identifier)
      return
    }
    current = nil
    task.progress.completedUnitCount = task.progress.totalUnitCount
    task.setTaskCompleted(success: true)
  }
}
#endif
