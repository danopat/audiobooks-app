// Runs the iPhone app's volume boost over a made-up recording on a Mac.
//   swiftc -o /tmp/boost ios/Runner/VoiceBoost.swift tool/voice_boost_test/main.swift && /tmp/boost
import AVFoundation

let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).wav")
let rate = 44100.0

// Two seconds of a quiet tone, then two of a loud one.
do {
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 4))!
  buffer.frameLength = buffer.frameCapacity
  for i in 0..<Int(buffer.frameLength) {
    let level: Float = Double(i) < rate * 2 ? 0.1 : 0.8
    for c in 0..<2 {
      buffer.floatChannelData![c][i] = level * Float(sin(2 * .pi * 220 * Double(i) / rate))
    }
  }
  let out = try AVAudioFile(forWriting: file, settings: format.settings)
  try out.write(from: buffer)
}

/// The loudest sample in the quiet and in the loud half.
func play() throws -> (Float, Float) {
  let asset = AVURLAsset(url: file)
  let track = asset.tracks(withMediaType: .audio)[0]
  let output = AVAssetReaderAudioMixOutput(
    audioTracks: [track],
    audioSettings: [
      AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ])
  output.audioMix = VoiceBoost.mix(for: track)
  let reader = try AVAssetReader(asset: asset)
  reader.add(output)
  reader.startReading()
  var samples: [Float] = []
  while let s = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(s) {
    let bytes = CMBlockBufferGetDataLength(block)
    var part = [Float](repeating: 0, count: bytes / 4)
    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: &part)
    samples += part
  }
  func loudest(_ from: Double, _ to: Double) -> Float {
    samples[Int(from * rate) * 2..<Int(to * rate) * 2].map(abs).max()!
  }
  return (loudest(0.5, 1.5), loudest(2, 3.5))
}

func check(_ what: String, _ value: Float, _ range: ClosedRange<Float>) {
  print("\(range.contains(value) ? "PASS" : "FAIL")  \(what): \(value)")
  if !range.contains(value) { exit(1) }
}

let plain = try play()
check("quiet, as recorded", plain.0, 0.09...0.11)
check("loud, as recorded", plain.1, 0.78...0.82)
VoiceBoost.set(decibels: 12)
let boosted = try play()
check("quiet, four times louder", boosted.0, 0.38...0.42)
check("loud, held back below the limit", boosted.1, 0.85...0.96)

// The player must hand its files over, as the app's audio plugin uses it.
VoiceBoost.watchPlayers()
let player = AVQueuePlayer()
let item = AVPlayerItem(asset: AVURLAsset(url: file))
player.insert(item, after: nil)
let end = Date().addingTimeInterval(10)
while item.audioMix == nil && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
check("player items get the boost", item.audioMix == nil ? 0 : 1, 1...1)
check("and still reach the player", Float(player.items().count), 1...1)
