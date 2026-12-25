import AVFoundation

// Keep a short leading buffer so endpoint detection doesn't eat the first syllable.
// The tap writes into memory only. The uploader gets a finalized mono WAV.
final class TurnAudio: @unchecked Sendable {
  private let lock = NSLock()
  private let rate: Int
  private var pcm = [Float]()
  private var speaking = false
  init(rate: Int) { self.rate = rate }
  func append(_ buffer: AVAudioPCMBuffer) {
    guard let channel = buffer.floatChannelData?[0] else { return }
    lock.lock()
    defer { lock.unlock() }
    let limit = rate * 30
    pcm.append(
      contentsOf: UnsafeBufferPointer(
        start: channel, count: min(Int(buffer.frameLength), max(0, limit - pcm.count))))
    if !speaking && pcm.count > rate / 2 { pcm.removeFirst(pcm.count - rate / 3) }
  }
  func begin() {
    lock.lock()
    speaking = true
    lock.unlock()
  }
  func take() -> Data {
    lock.lock()
    let chunk = pcm
    pcm = []
    speaking = false
    lock.unlock()
    return Self.wave(chunk, rate: rate)
  }
  static func wave(_ samples: [Float], rate: Int) -> Data {
    guard rate > 0 else { return Data() }
    let size = samples.count * 16000 / rate
    var data = Data(capacity: 44 + size * 2)
    func tag(_ name: String) { data.append(contentsOf: name.utf8) }
    func number<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    tag("RIFF")
    number(UInt32(36 + size * 2))
    tag("WAVEfmt ")
    number(UInt32(16))
    number(UInt16(1))
    number(UInt16(1))
    number(UInt32(16000))
    number(UInt32(32000))
    number(UInt16(2))
    number(UInt16(16))
    tag("data")
    number(UInt32(size * 2))
    for i in 0..<size {
      let lo = i * rate / 16000
      let hi = max(lo + 1, (i + 1) * rate / 16000)
      let value = samples[lo..<hi].reduce(0, +) / Float(hi - lo)
      number(Int16(max(-1, min(1, value)) * 32767))
    }
    return data
  }
}
