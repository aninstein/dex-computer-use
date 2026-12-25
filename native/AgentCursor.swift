import AppKit

// All coordinates here are Quartz points. The overlay draws in a flipped
// view, so the visible tip is always the point given to the input backend.
struct CursorMotion {
  var origin = CGPoint.zero
  var destination = CGPoint.zero
  var started = 0.0
  var duration = 0.0
  var pressed = -Double.infinity
  var reduced = false

  func position(_ time: Double) -> CGPoint {
    let u = duration > 0 ? min(1, max(0, (time - started) / duration)) : 1
    let t = u * u * (3 - 2 * u)
    let dx = destination.x - origin.x
    let dy = destination.y - origin.y
    let bend = min(68, hypot(dx, dy) * 0.115) * 4 * t * (1 - t)
    let y = (origin.y + destination.y) / 2 < 130 ? bend : -bend
    return CGPoint(x: origin.x + dx * t, y: origin.y + dy * t + y)
  }
  mutating func fly(from: CGPoint, to: CGPoint, at: Double, speed: Double = 1, reduce: Bool = false)
  {
    origin = from
    destination = to
    started = at
    reduced = reduce
    pressed = -Double.infinity
    duration = reduce ? 0 : min(0.26, hypot(from.x - to.x, from.y - to.y) / 3500) * speed
  }
}

@MainActor final class CursorView: NSView {
  override var isFlipped: Bool { true }
  var motion = CursorMotion()
  var time = 0.0
  let prefs = (try? Preferences.load()) ?? Preferences()
  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.setFill()
    dirtyRect.fill(using: .copy)
    motion.draw(at: time, scale: prefs.pointerScale, trail: prefs.trail)
  }
}

// The camera shortcut, desktop overlay and recorded diagrams use the same artwork.
extension CursorMotion {
  @MainActor func draw(at time: Double, scale: CGFloat, trail: Bool) {
    let motion = self
    let p = motion.position(time)
    let age = time - motion.pressed
    let color = NSColor(srgbRed: 0.18, green: 0.36, blue: 0.99, alpha: 1)
    func drawTrail(from: CGPoint, to: CGPoint, alpha: Double) {
      let line = NSBezierPath()
      line.move(to: from)
      line.line(to: to)
      line.lineWidth = (1 + 4 * alpha) * scale
      line.lineCapStyle = .round
      color.withAlphaComponent(0.58 * alpha).setStroke()
      line.stroke()
    }
    if trail && !motion.reduced && time < motion.started + motion.duration + 0.22 {
      for i in 0..<28 {
        let alpha = Double(i + 1) / 28
        let t = time - (1 - alpha) * 0.18
        drawTrail(from: motion.position(t - 0.18 / 28), to: motion.position(t), alpha: alpha)
      }
    }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let transform = NSAffineTransform()
    transform.translateX(by: p.x, yBy: p.y)
    if !motion.reduced && age >= 0 && age < 0.24 {
      transform.scale(by: 1 - 0.22 * sin(age / 0.24 * .pi))
    }
    transform.scale(by: scale)
    transform.concat()
    let arrow = NSBezierPath()
    arrow.move(to: .zero)
    for pt in [
      CGPoint(x: 6, y: 26), CGPoint(x: 11, y: 18), CGPoint(x: 17, y: 28), CGPoint(x: 22, y: 25),
      CGPoint(x: 16, y: 15), CGPoint(x: 26, y: 14),
    ] { arrow.line(to: pt) }
    arrow.close()
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 3.4
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 4
    shadow.shadowOffset = CGSize(width: 0, height: -1)
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.48)
    shadow.set()
    NSColor.white.setStroke()
    arrow.stroke()
    NSGradient(starting: color, ending: NSColor(srgbRed: 0.37, green: 0.17, blue: 0.85, alpha: 1))?
      .draw(in: arrow, angle: 64)
  }
}

@MainActor final class AgentCursor {
  private let surface = CursorView()
  private let overlay: CGRect
  init(overlay: CGRect) { self.overlay = overlay }
  private var panel: NSPanel?
  private var timer: Timer?
  private var expires = 0.0
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  private var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  private func show(seconds: Double) {
    expires = now + seconds
    if panel == nil {
      let rect = overlay
      let w = NSPanel(
        contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
        defer: false)
      w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 2)
      w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      w.ignoresMouseEvents = true
      w.backgroundColor = .clear
      w.isOpaque = false
      w.hidesOnDeactivate = false
      w.hasShadow = false
      w.contentView = surface
      panel = w
    }
    panel?.alphaValue = 1
    panel?.orderFrontRegardless()
    tick()
    if timer == nil {
      timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
        MainActor.assumeIsolated {
          guard let self else {
            t.invalidate()
            return
          }
          self.tick()
        }
      }
    }
  }
  private func tick() {
    let remaining = expires - now
    if remaining <= 0 {
      hide()
      return
    }
    if remaining < 0.22 { panel?.alphaValue = remaining / 0.22 }
    surface.time = now
    surface.needsDisplay = true
  }
  func hide() {
    panel?.orderOut(nil)
    timer?.invalidate()
    timer = nil
  }
  func fly(to point: CGPoint, speed: Double = 1, hold: Double = 2.4) -> Double {
    var start = point
    if let mouse = CGEvent(source: nil)?.location {
      start.x = mouse.x - overlay.minX
      start.y = mouse.y - (NSScreen.screens[0].frame.maxY - overlay.maxY)
    }
    if panel?.isVisible == true { start = surface.motion.position(now) }
    surface.motion.fly(from: start, to: point, at: now, speed: speed, reduce: reduce)
    show(seconds: hold + surface.motion.duration)
    return surface.motion.duration
  }
  func press() {
    surface.motion.pressed = now
    show(seconds: 0.42)
  }
}
