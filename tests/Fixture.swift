// A temporary full-screen test target. No external app or account is needed.
import AppKit

final class Target: NSView {
  var clicked = false
  var button: CGRect {
    CGRect(x: bounds.midX - 140, y: bounds.midY - 48, width: 280, height: 96)
  }
  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.setFill()
    bounds.fill()
    (clicked ? NSColor.systemGreen : NSColor.systemBlue).setFill()
    NSBezierPath(roundedRect: button, xRadius: 22, yRadius: 22).fill()
    let second = Bundle.main.bundleIdentifier == "local.dex.summary"
    let text = second ? "显示汇总" : (clicked ? "已展开详情" : "查看详情")
    (text as NSString).draw(
      at: NSPoint(x: button.minX + 43, y: button.midY - 19),
      withAttributes: [.font: NSFont.boldSystemFont(ofSize: 32), .foregroundColor: NSColor.white])
  }
  override func mouseDown(with event: NSEvent) {
    if button.contains(event.locationInWindow) {
      clicked = true
      needsDisplay = true
      print("received")
      fflush(stdout)
    }
  }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let screen = NSScreen.screens[0].frame
let window = NSWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
window.contentView = Target(frame: screen)
window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
let observer = NotificationCenter.default.addObserver(
  forName: NSApplication.didBecomeActiveNotification, object: app, queue: .main
) { _ in
  window.orderFrontRegardless()
}
window.orderFrontRegardless()
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 35) { exit(0) }
app.run()
