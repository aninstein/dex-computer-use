import AppKit

/// The artwork moves, the hit target stays fixed. An actual drag never sends a click.
final class CanopyButton: NSButton {
    var dropped: (() -> Void)?
    var contextMenu: (() -> NSMenu)?
    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenu?() { NSMenu.popUpContextMenu(menu, with:event, for:self) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = window.convertPoint(toScreen:event.locationInWindow)
        let frame = window.frame
        var dragged = false
        while let next = window.nextEvent(matching:[.leftMouseDragged,.leftMouseUp]) {
            let mouse = window.convertPoint(toScreen:next.locationInWindow)
            let dx = mouse.x-start.x, dy = mouse.y-start.y
            dragged = dragged || hypot(dx,dy) > 5
            if dragged, let area = NSScreen.screens.first(where:{ $0.frame.contains(mouse) })?.visibleFrame {
                window.setFrameOrigin(NSPoint(x:max(area.minX,min(area.maxX-frame.width, frame.minX+dx)),
                                              y:max(area.minY,min(area.maxY-frame.height, frame.minY+dy))))
            }
            if next.type == .leftMouseUp {
                if dragged { dropped?() } else { performClick(nil) }
                return
            }
        }
    }
}

// One plain text document across sizes, including marked text and undo history.
final class FloatingComposer: NSView, NSTextViewDelegate {
    private let scroll = NSScrollView()
    let editor = NSTextView()
    let send = NSButton()
    private let hint = NSTextField(labelWithString:"")
    var onSend: (() -> Void)?
    var onEscape: (() -> Void)?
    var onEdit: (() -> Void)?
    var value: String {
        get { editor.string }
        set {
            editor.string = newValue
            editor.setSelectedRange(NSRange(location:newValue.utf16.count,length:0))
            editor.scrollRangeToVisible(editor.selectedRange())
            refresh()
        }
    }
    var placeholder = "说说要做什么…" { didSet { hint.stringValue = placeholder } }
    var accent:NSColor? {
        didSet { if oldValue != accent { needsDisplay=true } }
    }
    private var wide = false
    private var reserveStop = false
    // The panel owns one microphone across dictation, live speech and teaching.
    // Reserve its hit area in the editor even before recording starts.
    var microphoneFrame: NSRect {
        NSRect(x: wide ? send.frame.minX - 40 : bounds.width - (bounds.height == 54 ? 82 : 36) - (reserveStop ? 38 : 0),
               y: (wide ? send.frame.midY : bounds.midY) - 17, width: 34, height: 34)
    }
    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        let focused = window?.firstResponder === editor
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let solid = contrast || NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let fill = dark ? (focused ? 0.15 : 0.10) : (focused ? 0.62 : 0.48)
        let base=dark ? NSColor(srgbRed:0.10,green:0.11,blue:0.13,alpha:1) : NSColor.white
        if let accent,let tinted=base.blended(withFraction:dark ? 0.32 : 0.22,of:accent) {
            layer?.backgroundColor=tinted.withAlphaComponent(solid ? 1 : 0.92).cgColor
        } else {
            layer?.backgroundColor = solid ? NSColor.controlBackgroundColor.cgColor
                                           : NSColor.white.withAlphaComponent(fill).cgColor
        }
        layer?.borderWidth = contrast && focused ? 2 : 0.75
        layer?.borderColor = contrast ? (focused ? NSColor.keyboardFocusIndicatorColor : .separatorColor).cgColor
                                      : (accent?.withAlphaComponent(focused ? 0.8 : 0.5) ?? NSColor.white.withAlphaComponent(dark ? 0.16 : 0.65)).cgColor
    }

    init() {
        super.init(frame:.zero)
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.focusRingType = .none
        editor.focusRingType = .none
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.insertionPointColor = .systemBlue
        editor.textColor = .labelColor
        editor.font = .systemFont(ofSize:14)
        editor.delegate = self
        editor.setAccessibilityLabel("输入指令")
        editor.textContainer?.lineFragmentPadding = 0
        editor.minSize = .zero
        editor.maxSize = NSSize(width:100000,height:100000)
        scroll.documentView = editor
        hint.font = editor.font
        hint.textColor = .secondaryLabelColor
        hint.stringValue = placeholder
        addSubview(hint)
        addSubview(scroll)
        send.isBordered = false
        send.title = ""
        send.image = NSImage(systemSymbolName:"arrow.up", accessibilityDescription:"发送")?
            .withSymbolConfiguration(.init(pointSize:16,weight:.bold))
        send.contentTintColor = .white
        send.toolTip = "发送 (↩)"
        send.setAccessibilityLabel("发送")
        send.wantsLayer = true
        send.layer?.cornerRadius = 15
        send.target = self
        send.action = #selector(submit)
        addSubview(send)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    func place(_ rect:NSRect, expanded:Bool, reserveStop:Bool=false) {
        guard rect != frame || wide != expanded || self.reserveStop != reserveStop else { return }
        self.reserveStop = reserveStop
        wide = expanded
        frame = rect
        send.isHidden = !wide
        send.frame = NSRect(x:rect.width-38,y:rect.height-38,width:30,height:30)
        let pill = !wide && rect.height == 54
        layer?.cornerRadius = pill ? 27 : 14
        var textArea = bounds.insetBy(dx:pill ? 20 : 12,dy:pill ? 17 : 9)
        textArea.size.width = max(1, microphoneFrame.minX - textArea.minX - 6)
        scroll.frame = textArea
        hint.frame = textArea
        hint.frame.size.height = 19
        editor.isHorizontallyResizable = !wide
        editor.isVerticallyResizable = true
        editor.textContainer?.widthTracksTextView = wide
        editor.textContainer?.containerSize = NSSize(width:wide ? scroll.bounds.width : 100000,height:100000)
        editor.setFrameSize(scroll.bounds.size)
        editor.sizeToFit()
        editor.minSize = scroll.bounds.size
        editor.scrollRangeToVisible(editor.selectedRange())
    }

    @objc private func submit() {
        if !editor.hasMarkedText() && send.isEnabled { onSend?() }
    }
    private func refresh() {
        hint.isHidden = !value.isEmpty
        send.isEnabled = !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        send.layer?.backgroundColor = NSColor.systemBlue.withAlphaComponent(send.isEnabled ? 1 : 0.32).cgColor
    }
    func textDidBeginEditing(_ notification:Notification) { needsDisplay = true }
    func textDidEndEditing(_ notification:Notification) { needsDisplay = true }
    func textDidChange(_ notification:Notification) { refresh(); onEdit?() }
    func textView(_ textView:NSTextView, doCommandBy command:Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
            if wide && NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertText("\n",replacementRange:textView.selectedRange())
            } else { submit() }
            return true
        case #selector(NSResponder.cancelOperation(_:)): onEscape?(); return true
        default: return false
        }
    }
}
