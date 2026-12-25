import AVFoundation
import AppKit

// Isolated window + synthesized speech, never the desktop or the physical mic.
@main struct TeachingChecks {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        try await run()
        exit(0)
      } catch {
        fputs("TeachingChecks: \(error)\n", stderr)
        exit(1)
      }
    }
    app.run()
  }
  @MainActor static func run() async throws {
    guard #available(macOS 26, *), let path = ProcessInfo.processInfo.environment["DEX_CONFIG_DIR"],
      path.hasPrefix("/")
    else { throw Failure("需要 macOS 26 及临时配置目录") }
    var job = Journal(goal: "库存示教测试", mode: "teach", limit: 1)
    let dir = TeachingSession.folder.appendingPathComponent(job.id)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let audio = LessonAudio(dir.appendingPathComponent("voice.caf"))
    let source = try AVAudioFile(
      forReading: URL(fileURLWithPath: path).appendingPathComponent("fixture.aiff"))
    let format = source.processingFormat
    let recognizer = try await LocalDictation(format: format)
    try audio.open(format)
    let frame = NSRect(x: 0, y: 0, width: 680, height: 300)
    let panel = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.center()
    let label = NSTextField(labelWithString: "库存 8 件 · 申请 10 件\n库存不足，还差 2 件")
    label.font = .systemFont(ofSize: 36)
    label.frame = frame.insetBy(dx: 60, dy: 64)
    label.alignment = .center
    panel.contentView?.addSubview(label)
    panel.orderFrontRegardless()
    panel.display()
    try await Task.sleep(for: .milliseconds(400))
    let capture = Recorder()
    let start = try await capture.start(
      panel, desktop: false, url: dir.appendingPathComponent("screen.mp4"), teaching: true)
    let log = LessonLog(dir, origin: start, source: "synthetic")
    let recognition = Task {
      try await recognizer.recognize(contextualStrings: ["申请", "库存"]) { value in
        try? log.words(value, interval: nil)
      }
    }
    let clock = mach_absolute_time()
    var changed = false
    while source.framePosition < source.length {
      let position = source.framePosition
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
      try source.read(into: buffer)
      let time = Double(position) / format.sampleRate
      audio.append(buffer, AVAudioTime(hostTime: clock + AVAudioTime.hostTime(forSeconds: time)))
      recognizer.append(buffer)
      if !changed && position > source.length / 2 {
        changed = true
        label.stringValue = "库存 8 件 · 申请 8 件\n可以分配，剩余 0 件"
        log.events.append(
          LessonEvent(
            atMs: log.ms(CACurrentMediaTime()), kind: "down", app: "fixture", point: [0.5, 0.5]))
      }
      let wait =
        Double(source.framePosition) / format.sampleRate
        - AVAudioTime.seconds(forHostTime: mach_absolute_time() - clock)
      if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
    }
    let speechEnd = CACurrentMediaTime()
    recognizer.finish()
    let final = try await recognition.value
    try log.words(final, interval: AVAudioTime.seconds(forHostTime: clock)...speechEnd)
    // Keep recording only the isolated fixture while simulating zero keyboard/mouse activity.
    let lastWords = CACurrentMediaTime()
    var idle = TeachingIdle(start: start)
    idle.transcript(final, final: true, at: lastWords)
    let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
    silence.frameLength = 1024
    for channel in 0..<Int(format.channelCount) {
      silence.floatChannelData![channel].update(repeating: 0, count: 1024)
    }
    var frames = source.length
    while idle.remaining(at: CACurrentMediaTime(), inputAge: .infinity) > 0 {
      audio.append(silence, AVAudioTime(hostTime: mach_absolute_time()))
      frames += 1024
      let delay =
        Double(frames) / format.sampleRate
        - AVAudioTime.seconds(forHostTime: mach_absolute_time() - clock)
      if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
    }
    let end = CACurrentMediaTime()
    precondition((10..<10.5).contains(end - lastWords))
    let offset = try audio.close()
    try await capture.stop()
    try log.publish(
      job.id, topic: job.goal, provider: "test-fixture", audioStart: offset, end: end,
      timedOut: true)
    try job.update("等待宿主学习", step: 0, state: "queued")
    print(job.id)
  }
}
