import AppKit

// Own the animation clock separately from the status text. Pausing freezes
// the actual phase even when the helper sends more progress messages.
@MainActor final class ActivityRing: NSView {
    private let gradient = CAGradientLayer()
    private let outline = CAShapeLayer()
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer = true
        gradient.type = .conic
        gradient.startPoint = CGPoint(x:0.5,y:0.5)
        gradient.endPoint = CGPoint(x:0.5,y:1)
        outline.fillColor = nil
        outline.lineWidth = 3
        outline.strokeColor = NSColor.white.cgColor
        gradient.mask = outline
        layer?.addSublayer(gradient)
    }
    required init?(coder:NSCoder) { fatalError() }
    func show(in rect:CGRect, learning:Bool, paused:Bool) {
        frame = rect
        isHidden = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {CATransaction.commit()}
        gradient.frame = bounds
        outline.frame = bounds
        outline.path = CGPath(ellipseIn:bounds.insetBy(dx:2,dy:2),transform:nil)
        let colors:[NSColor] = learning ? [.systemIndigo,.systemCyan,.systemPurple,.systemIndigo] :
            [.systemGreen,.systemMint,NSColor(srgbRed:0.72,green:0.96,blue:0.35,alpha:1),.systemGreen]
        gradient.colors = colors.map(\.cgColor)
        gradient.opacity = paused ? 0.4 : 1
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            gradient.removeAllAnimations()
        } else if gradient.animation(forKey:"orbit") == nil {
            let turn = CABasicAnimation(keyPath:"transform.rotation.z")
            turn.fromValue = 0
            turn.toValue = Double.pi * 2
            turn.duration = 3.8
            turn.repeatCount = .infinity
            gradient.add(turn,forKey:"orbit")
        }
        if paused && gradient.speed != 0 {
            let time = gradient.convertTime(CACurrentMediaTime(),from:nil)
            gradient.speed = 0
            gradient.timeOffset = time
        } else if !paused && gradient.speed == 0 {
            let time = gradient.timeOffset
            gradient.speed = 1
            gradient.timeOffset = 0
            gradient.beginTime = 0
            gradient.beginTime = gradient.convertTime(CACurrentMediaTime(),from:nil)-time
        }
    }
    func stop() { isHidden = true; gradient.removeAllAnimations() }
}

enum PanelMotion {
    static func shape(_ circle:CGRect,_ pill:CGRect) -> CGPath {
        let path = CGMutablePath()
        path.addEllipse(in:circle)
        if pill.isEmpty {return path}
        path.addRoundedRect(in:pill,cornerWidth:min(27,pill.width/2),cornerHeight:min(27,pill.width/2))
        return path
    }

    // Progress measures the distance travelled from the collapsed position.
    // The far edge of the input stays anchored where the ball started.
    static let duration: TimeInterval = 0.80
    struct Frame {
        let circle, pill: CGRect
        let angle: CGFloat
    }
    static func frame(circle: CGRect, pill: CGRect, progress: CGFloat) -> Frame {
        let left = circle.minX < pill.minX
        let gap = left ? pill.minX-circle.maxX : circle.minX-pill.maxX
        let distance = (pill.width + gap) * (1-progress)
        let moving = circle.offsetBy(dx:left ? distance : -distance,dy:0)
        let width = max(0,pill.width-distance)
        let height = min(pill.height,width)
        let revealed = CGRect(x:left ? pill.maxX-width : pill.minX,y:pill.midY-height/2,
                              width:width,height:height)
        return Frame(circle:moving,pill:revealed,angle:(left ? -1 : 1)*2 * .pi * progress)
    }
}


// Commit one timeline to the compositor. Even if AppKit is busy activating
// the editor, the artwork and the reveal edge keep moving in lockstep.
@MainActor final class PanelRoll {
    private let mask: CAShapeLayer
    private let art: NSView
    private let icon = CALayer()
    private let clips: [(NSView,CALayer)]
    private let circle, pill: CGRect
    let closing: Bool

    init(mask: CAShapeLayer, art: NSView, controls: [NSView], circle: CGRect,
         pill: CGRect, closing: Bool) {
        self.mask = mask
        self.art = art
        self.circle = circle
        self.pill = pill
        self.closing = closing
        clips = controls.map { ($0,CALayer()) }
    }

    func begin(completion: @escaping () -> Void) {
        guard let surface = art.superview, let layer = surface.layer else { completion(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock(completion)
        defer { CATransaction.commit() }

        // Use the same progress samples in reverse on collapse. Interpolation
        // between samples is linear at the display's native refresh rate.
        let phases: [CGFloat] = (0...48).map { step in
            let t = CGFloat(closing ? 48-step : step)/48
            return t * (0.4 + 0.6 * t * (3-2*t))
        }
        let frames = phases.map { PanelMotion.frame(circle:circle,pill:pill,progress:$0) }
        func animate(_ target: CALayer, _ key: String, _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath:key)
            animation.values = values
            animation.duration = PanelMotion.duration
            target.add(animation,forKey:"roll."+key)
        }

        let dark = surface.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
        icon.contents = (dark ? Brand.dark : Brand.light).cgImage(forProposedRect:nil,context:nil,hints:nil)
        icon.bounds = art.bounds
        icon.zPosition = 100
        layer.addSublayer(icon)
        art.alphaValue = 0

        // Set the underlying layers to the terminal state before animating.
        // The collapsed mask must persist until AppKit shrinks the window.
        let end = frames[frames.count-1]
        icon.position = CGPoint(x:end.circle.midX,y:end.circle.midY)
        mask.path = PanelMotion.shape(end.circle,end.pill)
        animate(icon,"position.x",frames.map { $0.circle.midX })
        animate(icon,"transform.rotation.z",frames.map { $0.angle })
        animate(icon,"transform.scale",phases.map { 1 + 0.14 * sin(.pi * $0) })
        animate(mask,"path",frames.map { frame in
            // Preserve the same path elements even before the gap has opened.
            let tip = CGRect(x:frame.pill.midX,y:frame.pill.midY,width:0.01,height:0.01)
            return PanelMotion.shape(frame.circle,frame.pill.isEmpty ? tip : frame.pill)
        })
        // Clip the controls separately so the moving circle never reveals
        // letters or buttons underneath it. The outer mask rounds the ends.
        for (view,clip) in clips {
            clip.backgroundColor = NSColor.black.cgColor
            clip.bounds = CGRect(origin:.zero,size:pill.size)
            let positions = frames.map { frame in
                let x = circle.minX < pill.minX ? frame.pill.minX + pill.width/2 : frame.pill.maxX - pill.width/2
                return x-view.frame.minX
            }
            clip.position = CGPoint(x:positions[positions.count-1],y:pill.midY-view.frame.minY)
            view.layer?.mask = clip
            animate(clip,"position.x",positions)
        }
    }

    func stop() {
        mask.removeAnimation(forKey:"roll.path")
        icon.removeFromSuperlayer()
        art.alphaValue = 1
        for (view,clip) in clips where view.layer?.mask === clip { view.layer?.mask = nil }
    }
}
