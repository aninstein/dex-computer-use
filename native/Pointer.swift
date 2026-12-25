import AppKit

// One visual pointer for desktop overlays, page replays and diagrams.
// Motion is purely visual. Only a dispatched input can trigger press feedback.
extension Stage {
  func pointer(_ dest: CGPoint) {
    let s = scale
    let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let motion = CursorMotion(
      origin: previous, destination: dest, started: 0, duration: reduced ? 0 : 0.55,
      pressed: pressed ?? -.infinity, reduced: reduced)
    let time = elapsed
    let p = motion.position(time)
    let pulse = (time - (pressed ?? .infinity)) / 0.52
    if pulse > 0 && pulse < 1 {
      let r = (9 + 23 * pulse) * s
      let circle = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
      circle.lineWidth = 3 * s
      blue.withAlphaComponent(1 - pulse).setStroke()
      circle.stroke()
    }
    motion.draw(at: time, scale: s * preferences.pointerScale, trail: preferences.trail)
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
