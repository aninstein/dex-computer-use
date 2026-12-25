import AVFoundation
import AppKit
import ScreenCaptureKit

func cancelled() -> Bool {
  Task.isCancelled || CGEventSource.keyState(.combinedSessionState, key: 53)
}

struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

// A frontmost app can have its only window on a different display or Space.
// Require the same topmost visible window under the tip at observation and dispatch.
struct Surface: Codable {
  let id: UInt32
  let pid: Int32
  let frame: CGRect
}

func surfaces() throws -> [Surface] {
  guard
    let rows = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements],
      kCGNullWindowID) as? [[String: Any]]
  else { throw Failure("无法确认窗口") }
  return rows.compactMap { row in
    // The system cursor itself is a window on recent macOS versions.
    guard let layer = row[kCGWindowLayer as String] as? Int32,
      layer != CGWindowLevelForKey(.cursorWindow),
      let pid = row[kCGWindowOwnerPID as String] as? Int32, pid != getpid(),
      let id = row[kCGWindowNumber as String] as? UInt32,
      let coords = row[kCGWindowBounds as String] as? NSDictionary,
      let frame = CGRect(dictionaryRepresentation: coords),
      frame.intersects(CGDisplayBounds(CGMainDisplayID()))
    else { return nil }
    return Surface(id: id, pid: pid, frame: frame)
  }
}

struct Reference: Codable {
  let pid: Int32
  let windows: [Surface]
  let bundle: String
  let display: UInt32
  let width: Int
  let height: Int
}

@MainActor func display() async throws -> (SCShareableContent, SCDisplay) {
  let content = try await SCShareableContent.excludingDesktopWindows(
    false, onScreenWindowsOnly: true)
  guard let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) else {
    throw Failure("无法读取主屏幕，请检查是否已解锁和授予屏幕录制权限")
  }
  return (content, screen)
}

@MainActor func pageSnapshot(_ content: SCShareableContent, _ screen: SCDisplay) async throws
  -> CGImage
{
  let own = content.windows.filter { $0.owningApplication?.processID == getpid() }
  let filter = SCContentFilter(display: screen, excludingWindows: own)
  let config = SCStreamConfiguration()
  config.showsCursor = false
  config.width = screen.width
  config.height = screen.height
  return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
}

@MainActor func observe() async throws -> (Reference, CGImage) {
  let (content, screen) = try await display()
  guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else {
    throw Failure("未识别前台应用")
  }
  let image = try await pageSnapshot(content, screen)
  guard app == NSWorkspace.shared.frontmostApplication else { throw Failure("前台应用已变化") }
  return (
    Reference(
      pid: app.processIdentifier, windows: try surfaces(), bundle: bundle,
      display: screen.displayID, width: image.width, height: image.height),
    image
  )
}

@MainActor func explore(_ dir: URL) async throws {
  let (ref, img) = try await observe()
  let data = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!
  try data.write(to: dir.appendingPathComponent("page.png"), options: .withoutOverwriting)
  let json = try JSONEncoder().encode(ref)
  try json.write(to: dir.appendingPathComponent("frame.json"), options: .withoutOverwriting)
  let summary = try JSONSerialization.data(withJSONObject: [
    "bundle": ref.bundle, "width": ref.width, "height": ref.height, "display": ref.display,
  ])
  print(String(decoding: summary, as: UTF8.self))
}

func pixels(_ img: CGImage, _ region: CGRect) throws -> [UInt8] {
  guard let patch = img.cropping(to: region) else { throw Failure("目标超出屏幕") }
  var rgba = [UInt8](repeating: 0, count: patch.width * patch.height * 4)
  try rgba.withUnsafeMutableBytes { buf in
    guard
      let ctx = CGContext(
        data: buf.baseAddress, width: patch.width, height: patch.height, bitsPerComponent: 8,
        bytesPerRow: patch.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw Failure("无法读取目标区域") }
    ctx.draw(patch, in: CGRect(x: 0, y: 0, width: patch.width, height: patch.height))
  }
  return rgba
}

@MainActor func click(_ dir: URL, _ at: [Double]) async throws {
  guard CGPreflightPostEventAccess() else { throw Failure("真实点击需要辅助功能权限") }
  let ref = try JSONDecoder().decode(
    Reference.self, from: Data(contentsOf: dir.appendingPathComponent("frame.json")))
  let (live, img) = try await observe()
  let bounds = CGDisplayBounds(live.display)
  guard live.bundle == ref.bundle, live.display == ref.display, live.width == ref.width,
    live.height == ref.height,
    Int(bounds.width) == ref.width, Int(bounds.height) == ref.height,
    let expected = NSBitmapImageRep(
      data: try Data(contentsOf: dir.appendingPathComponent("page.png")))?.cgImage,
    expected.width == ref.width, expected.height == ref.height
  else {
    throw Failure("应用或屏幕与探索记录不一致，停止点击")
  }
  let point = CGPoint(x: floor(at[0] * bounds.width), y: floor(at[1] * bounds.height))
  let region = CGRect(x: point.x - 64, y: point.y - 32, width: 128, height: 64).intersection(bounds)
  let a = try pixels(expected, region)
  let b = try pixels(img, region)
  let changed = zip(a, b).filter { abs(Int($0) - Int($1)) > 16 }.count
  guard let original = ref.windows.first(where: { $0.frame.contains(point) }),
    let current = try surfaces().first(where: { $0.frame.contains(point) }),
    original.pid == ref.pid, current.pid == live.pid, ref.pid == live.pid,
    current.id == original.id,
    original.frame == current.frame
  else { throw Failure("落点所属窗口不一致，停止点击") }
  guard changed * 100 <= a.count,
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier == ref.bundle,
    CGMainDisplayID() == ref.display, !cancelled(),
    let down = CGEvent(
      mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
      mouseButton: .left),
    let up = CGEvent(
      mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left
    )
  else { throw Failure("点击前校验失败或已取消，请重新探索") }
  down.post(tap: .cghidEventTap)
  up.post(tap: .cghidEventTap)
}

final class Recorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
  private var stream: SCStream?
  private var output: SCRecordingOutput?
  private let lock = NSLock()
  private var startTime: Double?
  private var finished = false
  private var problem: Error?

  func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
    lock.withLock { startTime = CACurrentMediaTime() }
  }
  func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
    lock.withLock { finished = true }
  }
  func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
    lock.withLock { problem = error }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    lock.withLock { problem = error }
  }
  func check() throws {
    if let error = lock.withLock({ problem }) { throw error }
  }

  @MainActor func start(_ panel: NSPanel, desktop: Bool, url: URL, teaching: Bool = false)
    async throws -> Double
  {
    let (content, screen) = try await display()
    let filter: SCContentFilter
    if desktop && teaching {
      let own = content.applications.filter { $0.processID == getpid() }
      guard !own.isEmpty else { throw Failure("无法排除示教浮窗") }
      filter = SCContentFilter(display: screen, excludingApplications: own, exceptingWindows: [])
    } else if desktop {
      filter = SCContentFilter(display: screen, excludingWindows: [])
    } else {
      guard let window = content.windows.first(where: { Int($0.windowID) == panel.windowNumber })
      else {
        throw Failure("未找到讲解窗口")
      }
      filter = SCContentFilter(desktopIndependentWindow: window)
    }
    let config = SCStreamConfiguration()
    config.width = (teaching && desktop ? screen.width : Int(panel.frame.width)) / 2 * 2
    config.height = (teaching && desktop ? screen.height : Int(panel.frame.height)) / 2 * 2
    config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
    config.showsCursor = teaching
    config.showMouseClicks = teaching
    config.capturesAudio = false
    config.ignoreShadowsSingleWindow = true
    let recording = SCRecordingOutputConfiguration()
    recording.outputURL = url
    recording.outputFileType = .mp4
    recording.videoCodecType = .h264
    let stream = SCStream(filter: filter, configuration: config, delegate: self)
    let output = SCRecordingOutput(configuration: recording, delegate: self)
    self.stream = stream
    self.output = output
    try stream.addRecordingOutput(output)
    try await stream.startCapture()
    for _ in 0..<500 {
      try check()
      if let t = lock.withLock({ startTime }) { return t }
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    throw Failure("录屏启动超时")
  }
  func stop() async throws {
    guard let stream = stream else { return }
    try await stream.stopCapture()
    for _ in 0..<500 {
      try check()
      if lock.withLock({ finished }) { return }
      try await Task.sleep(nanoseconds: 20_000_000)
    }
    throw Failure("录屏未正常封装")
  }
}
