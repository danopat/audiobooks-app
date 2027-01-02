import AppIntents

/// The widget's button. The app and the widget both contain this, and iOS runs
/// it in the app, starting the app in the background if needed.
@available(iOS 17.0, *)
struct ToggleBookIntent: AudioPlaybackIntent {
  static var title: LocalizedStringResource { "Play or pause the current book" }
  static var isDiscoverable: Bool { false }

  func perform() async throws -> some IntentResult {
    await PlaybackToggle.run?()
    return .result()
  }
}

enum PlaybackToggle {
  /// Set by the app when it starts.
  @MainActor static var run: (@MainActor () async -> Void)?
}
