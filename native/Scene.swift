import AppKit

struct Chain: Decodable {
  let title: String
  let pages: [String: Page]
  let steps: [Step]
}
struct Page: Decodable {
  let kind: String
  var title: String?
  var image: String?
  var nodes: [Node]?
  var edges: [[Int]]?
}
struct Node: Decodable {
  let at: [Double]
  let label: String
  var detail: String?
}
struct Step: Decodable {
  let page: String
  let seconds: Double
  let say: String
  var audio: String?
  var point: [Double]?
  var label: String?
  var note: String?
  var marks: [Mark]?
  var click: String?
  var app: String?
}
struct Mark: Decodable {
  let kind: String
  let points: [[Double]]
}

extension NSColor {
  convenience init(_ hex: Int, _ opacity: CGFloat = 1) {
    self.init(
      srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
      blue: CGFloat(hex & 255) / 255, alpha: opacity)
  }
}

let ink = NSColor(0x142440)
let jade = NSColor(0x006f60)
let blue = NSColor(0x4458ec)
let coral = NSColor(0xf34e35)

final class Stage: NSView {
  override var isFlipped: Bool { true }
  var preferences = Preferences()
  let chain: Chain
  var pressed: Double?
  var index = 0
  var started = 0.0
  var previous = CGPoint.zero
  var picture: NSImage?
  var page: Page { chain.pages[step.page]! }
  var step: Step { chain.steps[index] }
  var elapsed: Double { max(0, CACurrentMediaTime() - started) }
  var scale: CGFloat { min(bounds.width / 1280, bounds.height / 720) }
  var area: CGRect {
    guard let size = picture?.size else { return bounds }
    let fit = min(bounds.width / size.width, bounds.height / size.height)
    return CGRect(
      x: (bounds.width - size.width * fit) / 2, y: (bounds.height - size.height * fit) / 2,
      width: size.width * fit, height: size.height * fit)
  }
  init(_ chain: Chain, frame: CGRect) {
    self.chain = chain
    pressed = nil
    super.init(frame: frame)
    previous = CGPoint(x: frame.midX, y: frame.midY)
  }
  required init?(coder: NSCoder) { fatalError() }

  func enter(_ i: Int) throws {
    if i > 0, let p = step.point { previous = xy(p) }
    pressed = nil
    index = i
    picture = nil
    if let path = page.image {
      guard let img = NSImage(contentsOfFile: path), img.size.width > 0, img.size.height > 0 else {
        throw Failure("无法加载图片 \(path)")
      }
      picture = img
    }
    started = CACurrentMediaTime()
    needsDisplay = true
  }

  func xy(_ p: [Double]) -> CGPoint {
    let r = area
    return CGPoint(x: r.minX + r.width * p[0], y: r.minY + r.height * p[1])
  }
  func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    CGRect(x: x * scale, y: y * scale, width: w * scale, height: h * scale)
  }
  func box(_ r: CGRect, _ color: NSColor, _ radius: CGFloat = 14, outline: NSColor? = nil) {
    let b = NSBezierPath(roundedRect: r, xRadius: radius * scale, yRadius: radius * scale)
    color.setFill()
    b.fill()
    if let c = outline {
      c.setStroke()
      b.lineWidth = 1.6 * scale
      b.stroke()
    }
  }
  func text(
    _ s: String, _ r: CGRect, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium,
    center: Bool = false
  ) {
    let style = NSMutableParagraphStyle()
    style.alignment = center ? .center : .left
    style.lineBreakMode = .byTruncatingTail
    var font = NSFont.systemFont(ofSize: size * scale, weight: weight)
    while (s as NSString).size(withAttributes: [.font: font]).width > r.width
      && font.pointSize > size * scale * 0.64
    {
      font = NSFont.systemFont(ofSize: font.pointSize - 0.5, weight: weight)
    }
    let h = (s as NSString).size(withAttributes: [.font: font]).height
    (s as NSString).draw(
      in: CGRect(x: r.minX, y: r.midY - h / 2, width: r.width, height: h + 2),
      withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
  }
  func stroke(_ pts: [CGPoint], _ color: NSColor, _ width: Double, arrow: Bool = false) {
    guard pts.count > 1 else { return }
    let path = NSBezierPath()
    path.move(to: pts[0])
    for pt in pts.dropFirst() { path.line(to: pt) }
    if arrow, let last = pts.last {
      let a = pts[pts.count - 2]
      let angle = atan2(last.y - a.y, last.x - a.x)
      for offset in [-0.52, 0.52] {
        path.move(to: last)
        path.line(
          to: CGPoint(
            x: last.x - 14 * scale * cos(angle + offset),
            y: last.y - 14 * scale * sin(angle + offset)))
      }
    }
    path.lineWidth = width * scale
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    color.setStroke()
    path.stroke()
  }
  func board() {
    let s = scale
    NSColor(0xf5f6f2).setFill()
    bounds.fill()
    if preferences.grid {
      NSColor(0xd4dcd8).setFill()
      for x in stride(from: 16 * s, to: bounds.width, by: 25 * s) {
        for y in stride(from: 16 * s, to: bounds.height, by: 25 * s) {
          NSBezierPath(ovalIn: CGRect(x: x, y: y, width: 1.8 * s, height: 1.8 * s)).fill()
        }
      }
    }
    box(rect(52, 45, 47, 47), ink, 13)
    stroke([xyLocal(67, 60), xyLocal(75, 68), xyLocal(67, 76)], .white, 3)
    stroke([xyLocal(80, 76), xyLocal(87, 76)], NSColor(0x66efd0), 3)
    text("DEX   /   \(chain.title)", rect(116, 46, 760, 43), 17, jade, .bold)
    text(page.title!, rect(52, 105, 1140, 66), 40, ink, .bold)
    let nodes = page.nodes!
    for pair in page.edges ?? [] {
      let a = xy(nodes[pair[0]].at)
      let b = xy(nodes[pair[1]].at)
      let dx = b.x - a.x
      let dy = b.y - a.y
      let ratio = max(abs(dx) / (116 * s), abs(dy) / (55 * s))
      if ratio > 2 {
        stroke(
          [
            CGPoint(x: a.x + dx / ratio, y: a.y + dy / ratio),
            CGPoint(x: b.x - dx / ratio, y: b.y - dy / ratio),
          ], jade, 2.6, arrow: true)
      }
    }
    for (n, node) in nodes.enumerated() {
      let p = xy(node.at)
      let r = CGRect(x: p.x - 108 * s, y: p.y - 47 * s, width: 216 * s, height: 94 * s)
      let active = step.point.map { r.contains(xy($0)) } ?? false
      box(r.offsetBy(dx: 0, dy: 4 * s), NSColor(0x142440, 0.08))
      box(r, active ? ink : .white, 14, outline: active ? ink : NSColor(0xc2d1cc))
      text(
        String(format: "%02d", n + 1), r.insetBy(dx: 15 * s, dy: 0).offsetBy(dx: 0, dy: -16 * s),
        13,
        active ? NSColor(0x84f7d4) : jade, .bold)
      text(
        node.label, CGRect(x: r.minX + 48 * s, y: r.minY + 14 * s, width: 156 * s, height: 34 * s),
        22, active ? .white : ink, .bold)
      text(
        node.detail ?? "",
        CGRect(x: r.minX + 15 * s, y: r.minY + 49 * s, width: 186 * s, height: 31 * s), 16,
        active ? NSColor(0xcddeee) : NSColor(0x4f6379))
    }
  }
  func xyLocal(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
  func annotate(_ mark: Mark) {
    var path = mark.points.map(xy)
    if mark.kind == "ring" {
      let a = path[0]
      let b = path[1]
      // Wide status rows need straight edges to keep the text inside the mark.
      let rx = abs(a.x - b.x) / 2
      let ry = abs(a.y - b.y) / 2
      let radius = rx > ry * 2.5 ? ry : rx
      path = []
      for side in [1.0, -1.0] {
        for i in 0...48 {
          let angle = Double(i) * .pi / 48 - .pi / 2
          path.append(
            CGPoint(
              x: (a.x + b.x) / 2 + side * (rx - radius + radius * cos(angle)),
              y: (a.y + b.y) / 2 + side * ry * sin(angle)))
        }
      }
      path.append(path[0])
    }
    let t = min(1, max(0, (elapsed - 0.3) / 0.5))
    let pos = Double(path.count - 1) * t
    let end = Int(pos)
    var shown = Array(path.prefix(end + 1))
    if end + 1 < path.count {
      let a = path[end]
      let b = path[end + 1]
      let f = pos - Double(end)
      shown.append(CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f))
    }
    for (color, width) in [(NSColor.white, 7.5), (coral, 4.0)] {
      stroke(shown, color, width, arrow: mark.kind == "arrow")
    }
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.clear.setFill()
    bounds.fill(using: .copy)
    if page.kind == "board" { board() }
    if let picture = picture {
      ink.setFill()
      bounds.fill()
      picture.draw(
        in: area, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil
      )
    }
    let s = scale
    if preferences.notes, let note = step.note {
      let right =
        preferences.corner == .right
        || (preferences.corner == .auto && ((step.point?[0] ?? 0) < 0.62 || page.kind == "board"))
      let r = CGRect(
        x: right ? bounds.width - 368 * s : 30 * s, y: 36 * s, width: 338 * s, height: 60 * s)
      box(r, NSColor(0x103c38, preferences.opacity), 16)
      text(note, r.insetBy(dx: 18 * s, dy: 3 * s), 18, NSColor(0xbeffe3), .semibold, center: true)
    }
    for m in step.marks ?? [] { annotate(m) }
    if let p = step.point { pointer(xy(p)) }
    guard preferences.captions else { return }
    let w = min(1140 * s, bounds.width - 48 * s)
    let lift = (step.point?.last ?? 0) > 0.82
    let r = CGRect(
      x: (bounds.width - w) / 2, y: lift ? 110 * s : bounds.height - 92 * s, width: w,
      height: 66 * s)
    box(r, NSColor(0x101a2e, 0.96), 18)
    text(
      String(format: "%02d / %02d", index + 1, chain.steps.count),
      CGRect(x: r.minX + 18 * s, y: r.minY, width: 80 * s, height: r.height), 16, NSColor(0x8dfbd6),
      .bold, center: true)
    text(
      step.say, CGRect(x: r.minX + 115 * s, y: r.minY, width: w - 140 * s, height: r.height), 23,
      .white, .medium)
    let progress = (Double(index) + min(1, elapsed / step.seconds)) / Double(chain.steps.count)
    box(
      CGRect(x: r.minX + 19 * s, y: r.maxY - 4 * s, width: (w - 38 * s) * progress, height: 3 * s),
      NSColor(0x63e9c1), 1)
  }
}
