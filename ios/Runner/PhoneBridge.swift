import Flutter

/// Talks to the app's Dart side, which owns the player and the library.
final class PhoneBridge {
  private let channel: FlutterMethodChannel

  /// Called when the car's lists may have changed.
  var onChange: (() -> Void)?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "com.danopat.audiobooks_app/phone", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "changed" {
        self?.onChange?()
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func call(
    _ method: String, _ arguments: [String: Any]? = nil, done: ((Any?) -> Void)? = nil
  ) {
    channel.invokeMethod(method, arguments: arguments) { done?($0) }
  }

  /// Plays or pauses. When the app was closed, Dart needs a moment to start
  /// before it answers.
  @MainActor
  func toggle() async {
    for _ in 0..<40 {
      let answer: Any? = await withCheckedContinuation { done in
        call("toggle") { done.resume(returning: $0) }
      }
      if (answer as? NSObject) != FlutterMethodNotImplemented { return }
      try? await Task.sleep(nanoseconds: 250_000_000)
    }
  }
}
