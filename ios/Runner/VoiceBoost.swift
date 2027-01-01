import AVFoundation
import MediaToolbox

/// Plays quiet recordings louder than they were made.
///
/// The player's own volume stops at 1, so this changes the sound itself on its
/// way out. Loud moments are held back instead of being cut off. Until someone
/// asks for more volume, nothing here touches playback.
enum VoiceBoost {
  /// How many times louder to play. The audio thread reads it, and a plain
  /// 32-bit value is written in one go.
  private static let gain: UnsafeMutablePointer<Float> = {
    let p = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    p.initialize(to: 1)
    return p
  }()
  private static let items = NSHashTable<AVPlayerItem>.weakObjects()
  private static var wanted = false

  /// Called on the main thread.
  static func set(decibels: Double) {
    gain.pointee = Float(pow(10, min(max(decibels, 0), 12) / 20))
    if decibels > 0 && !wanted {
      wanted = true
      items.allObjects.forEach(attach)
    }
  }

  /// Notices every file the app is about to play.
  static func watchPlayers() {
    let original = #selector(AVQueuePlayer.insert(_:after:))
    let replacement = #selector(AVQueuePlayer.boosted_insert(_:after:))
    guard let a = class_getInstanceMethod(AVQueuePlayer.self, original),
      let b = class_getInstanceMethod(AVQueuePlayer.self, replacement)
    else { return }
    method_exchangeImplementations(a, b)
  }

  fileprivate static func prepare(_ item: AVPlayerItem) {
    DispatchQueue.main.async {
      items.add(item)
      if wanted { attach(item) }
    }
  }

  private static func attach(_ item: AVPlayerItem) {
    guard item.audioMix == nil else { return }
    let asset = item.asset
    asset.loadValuesAsynchronously(forKeys: ["tracks"]) {
      DispatchQueue.main.async {
        guard item.audioMix == nil, let track = asset.tracks(withMediaType: .audio).first
        else { return }
        item.audioMix = mix(for: track)
      }
    }
  }

  static func mix(for track: AVAssetTrack) -> AVAudioMix? {
    var callbacks = MTAudioProcessingTapCallbacks(
      version: kMTAudioProcessingTapCallbacksVersion_0,
      clientInfo: nil,
      init: { _, _, storage in
        let state = UnsafeMutablePointer<State>.allocate(capacity: 1)
        state.initialize(to: State())
        storage.pointee = UnsafeMutableRawPointer(state)
      },
      finalize: { tap in
        MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: State.self).deallocate()
      },
      prepare: { tap, _, format in
        let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: State.self)
        let f = format.pointee
        state.pointee.usable =
          f.mFormatID == kAudioFormatLinearPCM
          && f.mFormatFlags & kAudioFormatFlagIsFloat != 0 && f.mBitsPerChannel == 32
        // Back to full volume over about a fifth of a second.
        state.pointee.release = Float(exp(-1 / (0.2 * max(f.mSampleRate, 8000))))
        state.pointee.peak = 0
      },
      unprepare: nil,
      process: { tap, frames, _, buffers, framesOut, flagsOut in
        guard
          MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, nil, framesOut)
            == noErr
        else { return }
        let state = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: State.self)
        VoiceBoost.process(state, UnsafeMutableAudioBufferListPointer(buffers), framesOut.pointee)
      })
    var tap: MTAudioProcessingTap?
    guard
      MTAudioProcessingTapCreate(
        kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PostEffects, &tap)
        == noErr
    else { return nil }
    let parameters = AVMutableAudioMixInputParameters(track: track)
    parameters.audioTapProcessor = tap
    let mix = AVMutableAudioMix()
    mix.inputParameters = [parameters]
    return mix
  }

  private struct State {
    var usable = false
    var release: Float = 0
    /// The loudest recent sample, fading away.
    var peak: Float = 0
  }

  private static func process(
    _ state: UnsafeMutablePointer<State>, _ buffers: UnsafeMutableAudioBufferListPointer,
    _ frames: CMItemCount
  ) {
    let gain = Self.gain.pointee
    guard state.pointee.usable, gain > 1, let first = buffers.first else { return }
    let ceiling: Float = 0.95
    let release = state.pointee.release
    var peak = state.pointee.peak
    // Samples of one moment, whether the channels share a buffer or not.
    let step = Int(first.mNumberChannels)
    for i in 0..<Int(frames) {
      var loudest: Float = 0
      for b in buffers {
        guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
        for c in 0..<step { loudest = max(loudest, abs(d[i * step + c])) }
      }
      peak = max(loudest * gain, peak * release)
      let g = peak > ceiling ? gain * ceiling / peak : gain
      for b in buffers {
        guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
        for c in 0..<step { d[i * step + c] *= g }
      }
    }
    state.pointee.peak = peak
  }
}

extension AVQueuePlayer {
  // After the exchange, calling this name runs the system's own method.
  @objc fileprivate func boosted_insert(_ item: AVPlayerItem, after: AVPlayerItem?) {
    VoiceBoost.prepare(item)
    boosted_insert(item, after: after)
  }
}
