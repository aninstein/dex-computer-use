import AppKit

// One visual pointer for desktop overlays, page replays and diagrams.
// Motion is purely visual. Only a dispatched input can trigger press feedback.
extension Stage {
  func pointer(_ dest: CGPoint) {
    let s = scale
    func position(_ time: Double) -> CGPoint {
      let u =
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : max(0, min(1, time / 0.55))
      let v = u * u * (3 - 2 * u)
      let bend = min(52 * s, hypot(dest.x - previous.x, dest.y - previous.y) * 0.12)
      return CGPoint(
        x: previous.x + (dest.x - previous.x) * v,
        y: previous.y + (dest.y - previous.y) * v - bend * sin(.pi * v))
    }
    let time = elapsed
    let p = position(time)
    if preferences.trail {
      for i in 1...26 {
        let a = Double(i) / 26
        let t = time - (1 - a) * 0.24
        stroke([position(t - 0.01), position(t)], blue.withAlphaComponent(a * 0.74), 6 * a)
      }
    }
    let pulse = (time - (pressed ?? .infinity)) / 0.52
    if pulse > 0 && pulse < 1 {
      let r = (9 + 23 * pulse) * s
      let circle = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
      circle.lineWidth = 3 * s
      blue.withAlphaComponent(1 - pulse).setStroke()
      circle.stroke()
    }
    let pressScale = pulse > 0 && pulse < 0.5 ? 1 - 0.22 * sin(2 * .pi * pulse) : 1
    let shrink = pressScale * preferences.pointerScale
    let shape = NSBezierPath()
    shape.move(to: p)
    for (x, y) in [(7.0, 34.0), (14, 24), (22, 36), (29, 31), (20, 19), (34, 17)] {
      shape.line(to: CGPoint(x: p.x + x * s * shrink, y: p.y + y * s * shrink))
    }
    shape.close()
    shape.lineWidth = 3.5 * s
    shape.lineJoinStyle = .round
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowBlurRadius = 5 * s
    shadow.shadowColor = NSColor(0x0f1550, 0.45)
    shadow.shadowOffset = CGSize(width: 0, height: -2 * s)
    shadow.set()
    NSColor.white.setStroke()
    shape.stroke()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: NSColor(0x2873ff), ending: NSColor(0x773de8))?.draw(in: shape, angle: 58)
    if let label = step.label, time > 0.5 {
      let w = min(300, Double(label.count) * 17 + 36) * s
      let x = min(bounds.width - w - 6 * s, max(6 * s, p.x + 32 * s * preferences.pointerScale))
      let r = CGRect(
        x: x, y: p.y + (p.y > bounds.height - 160 * s ? -53 : 29 * preferences.pointerScale) * s,
        width: w, height: 37 * s)
      box(r, blue, 11)
      text(label, r.insetBy(dx: 8 * s, dy: 0), 16, .white, .semibold, center: true)
    }
  }
}
