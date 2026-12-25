import AppKit

// Adapted from xieren58/EdgeGlow, Sources/GlowWindow.swift (MIT, docs/EdgeGlow-LICENSE).
// A static four-layer halo masks a moving conic gradient. Core Animation runs
// the entire loop, without a frame timer, a control server or a second app.
@MainActor
final class EdgeGlow: NSObject {
    static let preference = "edgeGlowEnabled"
    private(set) var windows: [NSPanel] = []
    private var removal: DispatchWorkItem?
    private var active = false

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(rebuild),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    func update(enabled: Bool, busy: Bool) {
        guard enabled else {
            if active || !windows.isEmpty { stop() }
            return
        }
        guard active != busy else { return }
        active = busy
        removal?.cancel()
        removal = nil
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if active {
            if windows.isEmpty { buildWindows(initialOpacity: 0) }
            for window in windows {
                window.orderFrontRegardless()
                fade(window, to: 1, over: reduced ? 0 : 0.22)
            }
        } else if reduced {
            stop()
        } else {
            for window in windows { fade(window, to: 0, over: 0.65) }
            let work = DispatchWorkItem { [weak self] in
                guard let self, !self.active else { return }
                self.stop()
            }
            removal = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        }
    }

    private func fade(_ window: NSPanel, to opacity: Float, over duration: CFTimeInterval) {
        guard let layer = window.contentView?.layer else { return }
        let current = layer.presentation()?.opacity ?? layer.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = opacity
        layer.removeAnimation(forKey: "fade")
        if duration > 0 {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = current
            animation.toValue = opacity
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(animation, forKey: "fade")
        }
        CATransaction.commit()
    }

    func stop() {
        active = false
        removal?.cancel()
        removal = nil
        for window in windows { window.orderOut(nil) }
        windows.removeAll()
    }

    @objc private func rebuild() {
        guard active else { return }
        for window in windows { window.orderOut(nil) }
        buildWindows(initialOpacity: 1)
        for window in windows { window.orderFrontRegardless() }
    }

    private func buildWindows(initialOpacity: Float) {
        windows = NSScreen.screens.map { screen in
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = appDisplayName + " EdgeGlow"
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isMovable = false
            panel.isExcludedFromWindowsMenu = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
            panel.setFrame(screen.frame, display: false)
            let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.setAccessibilityElement(false)
            view.layer = Self.ring(in: view.bounds, scale: screen.backingScaleFactor,
                                   reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            view.layer?.opacity = initialOpacity
            view.wantsLayer = true
            panel.contentView = view
            return panel
        }
    }

    static func ring(in bounds: CGRect, scale: CGFloat, reduced: Bool) -> CALayer {
        let path = CGPath(roundedRect: bounds.insetBy(dx: 2, dy: 2),
                          cornerWidth: 12, cornerHeight: 12, transform: nil)
        let halo = CALayer()
        halo.frame = bounds
        // Outer glow, intermediate glow, colored stroke, luminous core.
        let profiles: [(width: CGFloat, blur: CGFloat, opacity: Float)] = [
            (12, 12, 0.16), (6.4, 8, 0.30), (2.4, 2, 0.72), (1, 0, 0.96)
        ]
        for profile in profiles {
            let stroke = CAShapeLayer()
            stroke.frame = bounds
            stroke.contentsScale = scale
            stroke.path = path
            stroke.fillColor = nil
            stroke.strokeColor = NSColor.white.cgColor
            stroke.lineWidth = profile.width
            stroke.opacity = profile.opacity
            if profile.blur > 0 {
                stroke.shadowPath = path.copy(strokingWithWidth: profile.width, lineCap: .round,
                                              lineJoin: .round, miterLimit: 1)
                stroke.shadowRadius = profile.blur
                stroke.shadowOffset = .zero
                stroke.shadowColor = NSColor.white.cgColor
                stroke.shadowOpacity = 1
            }
            halo.addSublayer(stroke)
        }

        let ring = CAGradientLayer()
        ring.frame = bounds
        ring.contentsScale = scale
        ring.mask = halo
        ring.type = .conic
        ring.startPoint = CGPoint(x: 0.5, y: 0.5)
        ring.endPoint = CGPoint(x: 1, y: 0.5)
        let palette: [CGColor] = [
            (0x2563F1, 0.08), (0x2563F1, 0.38), (0x15B1F0, 0.82), (0x52DFCB, 1),
            (0xC3FFF5, 1), (0x15B1F0, 0.9), (0x2563F1, 0.68), (0x7756FD, 0.55),
            (0xAE81FF, 0.85), (0xD7C7FF, 1), (0x4978FF, 0.84), (0x2563F1, 0.4)
        ].map { (rgb: Int, alpha: CGFloat) in
            NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: alpha).cgColor
        }
        // Rotate the stops instead of rotating a screen-sized rectangular mask,
        // which would clip the long edges of wide displays.
        let frames = (0...palette.count).map { shift in
            (0...palette.count).map { palette[($0 + shift) % palette.count] }
        }
        ring.colors = frames[0]
        if !reduced {
            let flow = CAKeyframeAnimation(keyPath: "colors")
            flow.values = frames
            flow.duration = 4.8
            flow.calculationMode = .linear
            flow.repeatCount = .infinity
            ring.add(flow, forKey: "edgeFlow")
        }
        return ring
    }
}
