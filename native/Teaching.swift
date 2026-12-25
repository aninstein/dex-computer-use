import AVFoundation
import AppKit
import ScreenCaptureKit

// The recognizer and recording use the same microphone tap. Keep the entire track,
// including silence between utterances, on the video clock.
final class LessonAudio: @unchecked Sendable {
  private let lock = NSLock()
  private let url: URL
  private var file: AVAudioFile?
  private var start: Double?
  private var failure: Error?
  init(_ url: URL) { self.url = url }
  func open(_ format: AVAudioFormat) throws {
    file = try AVAudioFile(forWriting: url, settings: format.settings)
  }
  func append(_ buffer: AVAudioPCMBuffer, _ time: AVAudioTime) {
    lock.withLock {
      guard let file, failure == nil else { return }
      if start == nil {
        start =
          time.isHostTimeValid
          ? AVAudioTime.seconds(forHostTime: time.hostTime) : CACurrentMediaTime()
      }
      do { try file.write(from: buffer) } catch { failure = error }
    }
  }
  func check() throws {
    if let error = lock.withLock({ failure }) { throw error }
  }
  func close() throws -> Double {
    try lock.withLock {
      defer { file = nil }
      if let failure { throw failure }
      guard let start, let file, file.length > 0 else { throw Failure("未录到麦克风音频") }
      return start
    }
  }
}

struct LessonCue: Codable {
  let startMs, endMs: Int
  let text: String
}
struct LessonEvent: Codable {
  let atMs: Int
  let kind, app: String
  let point: [Double]?
}

// A partial hypothesis replaces the preceding partial. Only finalized words
// become evidence. Live readers never need to parse a half-written JSON file.
@MainActor final class LessonLog {
  let root: URL
  let origin: Double
  var captions = [LessonCue]()
  var events = [LessonEvent]()
  private var lastText = ""
  init(_ root: URL, origin: Double) {
    self.root = root
    self.origin = origin
  }
  func ms(_ t: Double) -> Int { max(0, Int((t - origin) * 1000)) }
  func words(_ value: String, interval: ClosedRange<Double>?) throws {
    if let interval, !value.isEmpty {
      captions.append(
        LessonCue(startMs: ms(interval.lowerBound), endMs: ms(interval.upperBound), text: value))
    }
    lastText = interval == nil ? value : ""
    try JSONSerialization.data(withJSONObject: [
      "atMs": ms(CACurrentMediaTime()), "partial": lastText, "finalCount": captions.count,
    ])
    .write(to: root.appendingPathComponent("live.json"), options: .atomic)
    if interval != nil {
      try JSONEncoder().encode(captions).write(
        to: root.appendingPathComponent("transcript.json"), options: .atomic)
    }
  }
  func publish(_ id: String, topic: String, provider: String, audioStart: Double, end: Double)
    throws
  {
    guard !captions.isEmpty else { throw Failure("没有识别到口述，素材保留在本机，请检查听写设置") }
    let info: JSON = [
      "version": 1, "id": id, "topic": topic, "speech": provider,
      "durationMs": ms(end), "audioOffsetMs": Int((audioStart - origin) * 1000),
      "video": "screen.mp4", "audio": "voice.caf", "transcript": "transcript.json",
      "events": "events.json",
    ]
    try JSONEncoder().encode(events).write(
      to: root.appendingPathComponent("events.json"), options: .atomic)
    try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]).write(
      to: root.appendingPathComponent("session.json"), options: .atomic)
  }
}

@MainActor final class TeachingSession {
  static var folder: URL {
    Preferences.location.deletingLastPathComponent().appendingPathComponent("lessons")
  }
  private let recorder = Recorder()
  private let voice: StreamingVoice
  private var job: Journal
  private var stopping = false
  private var issue: Error?
  private var monitor: Any?
  private var lastApp = ""
  private var lastScroll = -1000
  private var caption = "请边操作边讲解"
  var onStart: () -> Void = {}
  private(set) var recording = false
  init(topic: String, source: SpeechSource) {
    job = Journal(goal: topic, mode: "teach", limit: 1)
    voice = StreamingVoice(source: source)
  }
  func stop() { stopping = true }
  private func fail(_ error: Error) {
    issue = issue ?? error
    stop()
  }
  private func observe(_ log: LessonLog, _ event: NSEvent? = nil) {
    guard recording, !stopping else { return }
    let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
    let at = log.ms(CACurrentMediaTime())
    if pid != getpid(), app != lastApp, !app.isEmpty {
      lastApp = app
      log.events.append(LessonEvent(atMs: at, kind: "activate", app: app, point: nil))
    }
    guard let event, let point = event.cgEvent?.location else { return }
    let bounds = CGDisplayBounds(CGMainDisplayID())
    guard bounds.contains(point) else { return }
    let kind: String
    switch event.type {
    case .leftMouseDown: kind = "down"
    case .leftMouseUp: kind = "up"
    case .rightMouseDown: kind = "right"
    case .scrollWheel:
      guard at - lastScroll > 400 else { return }
      lastScroll = at
      kind = event.scrollingDeltaY > 0 ? "scrollUp" : "scrollDown"
    default: return
    }
    log.events.append(
      LessonEvent(
        atMs: at, kind: kind, app: app, point: [point.x / bounds.width, point.y / bounds.height]))
  }
  func run(_ controls: Controls) async throws -> String {
    let folder = Self.folder
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let fd = open(folder.appendingPathComponent(".active").path, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { throw Failure("无法创建教学记录目录") }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure("已有示教正在运行") }
    for permission in [PrivacyAccess.screen, .microphone, .speech] {
      if permission == .speech && voice.source != .system { continue }
      await permission.prompt()
      guard ["allowed", "not-required"].contains(permission.state) else {
        throw Failure("请先允许" + permission.label)
      }
      if stopping { throw Failure("已取消示教") }
    }
    try await voice.prepare()
    let dir = folder.appendingPathComponent(job.id)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let audio = LessonAudio(dir.appendingPathComponent("voice.caf"))
    let displayID = CGMainDisplayID()
    defer {
      recording = false
      if let monitor { NSEvent.removeMonitor(monitor) }
      voice.stop()
    }
    do {
      guard !stopping else { throw Failure("已取消示教") }
      let origin = try await recorder.start(
        controls.panel, desktop: true, url: dir.appendingPathComponent("screen.mp4"), teaching: true
      )
      let log = LessonLog(dir, origin: origin)
      guard !stopping else { throw Failure("已取消示教") }
      voice.words = { [weak self] text, final in
        guard let self else { return }
        self.caption = text
        do { try log.words(text, interval: final ? self.voice.interval : nil) } catch {
          self.fail(error)
        }
      }
      voice.failed = { [weak self] in self?.fail(Failure("听写中断，请检查语音来源和权限")) }
      try voice.start(archive: audio)
      recording = true
      onStart()
      monitor = NSEvent.addGlobalMonitorForEvents(matching: [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel,
      ]) { [weak self] event in
        MainActor.assumeIsolated { self?.observe(log, event) }
      }
      controls.showActivity(
        "手把手教 AI", detail: caption, learning: true, stop: { [weak self] in self?.stop() })
      while !stopping {
        try recorder.check()
        try audio.check()
        if CGMainDisplayID() != displayID
          || (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"]
            as? Bool == true
        {
          throw Failure("主屏变更或已锁屏，示教已中断")
        }
        observe(log)
        let seconds = log.ms(CACurrentMediaTime()) / 1000
        controls.teachingCaption(
          String(format: "示教中 · 录屏 + 收音  %02d:%02d", seconds / 60, seconds % 60), caption)
        try await Task.sleep(for: .milliseconds(100))
      }
      let end = CACurrentMediaTime()
      recording = false
      controls.showActivity("正在保存示教", detail: "正在整理最后一句口述", learning: false)
      onStart()
      async let finishVideo: Void = recorder.stop()
      await voice.finishTeaching()
      voice.stop()
      let audioStart = try audio.close()
      try await finishVideo
      if let issue { throw issue }
      try log.publish(
        job.id, topic: job.goal, provider: voice.source.rawValue, audioStart: audioStart, end: end)
      try job.update("示教材料就绪，等待宿主学习", step: 0, state: "queued")
      return job.id
    } catch {
      voice.stop()
      try? await recorder.stop()
      try? job.update(error.localizedDescription, step: 0, state: "review")
      throw error
    }
  }
}
