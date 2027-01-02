import Flutter
import UIKit
import background_downloader

@main
@objc class AppDelegate: FlutterAppDelegate {
  /// The app's one engine. It starts with the app rather than with the first
  /// screen, because CarPlay and the widget can start the app without one.
  lazy var engine = FlutterEngine(name: "main")
  private(set) var bridge: PhoneBridge?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    engine.run()
    GeneratedPluginRegistrant.register(with: engine)
    let bridge = PhoneBridge(messenger: engine.binaryMessenger)
    self.bridge = bridge
    let pocket = FlutterMethodChannel(
      name: "com.danopat.audiobooks_app/pocket", binaryMessenger: engine.binaryMessenger)
    pocket.setMethodCallHandler { call, result in
      guard call.method == "guard" else { return result(FlutterMethodNotImplemented) }
      // iOS turns the screen off by itself while the phone is covered.
      UIDevice.current.isProximityMonitoringEnabled = call.arguments as? Bool ?? false
      result(nil)
    }
    VoiceBoost.watchPlayers()
    let sound = FlutterMethodChannel(
      name: "com.danopat.audiobooks_app/sound", binaryMessenger: engine.binaryMessenger)
    sound.setMethodCallHandler { call, result in
      guard call.method == "boost" else { return result(FlutterMethodNotImplemented) }
      VoiceBoost.set(decibels: call.arguments as? Double ?? 0)
      result(nil)
    }
    PlaybackToggle.run = { await bridge.toggle() }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // iOS wakes the app here when downloads finish while it is not running.
  override func application(
    _ application: UIApplication,
    handleEventsForBackgroundURLSession identifier: String,
    completionHandler: @escaping () -> Void
  ) {
    if BDPlugin.handleEventsForBackgroundURLSession(
      identifier: identifier, completionHandler: completionHandler)
    {
      return
    }
    super.application(
      application, handleEventsForBackgroundURLSession: identifier,
      completionHandler: completionHandler)
  }
}
