import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  var floatingMenu: (() -> NSMenu?)?
  override func sendEvent(_ event: NSEvent) {
    if event.type == .rightMouseDown
      || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
      let contentView, let menu = floatingMenu?()
    {
      if let editor = contentView.hitTest(event.locationInWindow) as? NSTextView,
        let edit = editor.menu(for: event)?.copy() as? NSMenu
      {
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(withTitle: "编辑", action: nil, keyEquivalent: "", at: 0).submenu = edit
      }
      NSMenu.popUpContextMenu(menu, with: event, for: contentView)
      return
    }
    super.sendEvent(event)
  }
}

private final class ControlSurface: NSView {
  private let backdrop = WindowBackdrop(frame: .zero)
  var learning = false { didSet { if oldValue != learning { needsDisplay = true } } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    backdrop.material = .popover
    backdrop.frame = bounds
    backdrop.autoresizingMask = [.width, .height]
    addSubview(backdrop)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(refreshMaterial),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    refreshMaterial()
  }

  required init?(coder: NSCoder) { fatalError() }

  @objc private func refreshMaterial() {
    let workspace = NSWorkspace.shared
    backdrop.isHidden =
      workspace.accessibilityDisplayShouldReduceTransparency
      || workspace.accessibilityDisplayShouldIncreaseContrast
    for view in subviews where view is FloatingComposer { view.needsDisplay = true }
    needsDisplay = true
  }

  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { true }
  override var wantsUpdateLayer: Bool { true }
  override func updateLayer() {
    layer?.backgroundColor =
      backdrop.isHidden ? NSColor.windowBackgroundColor.cgColor : NSColor.clear.cgColor
    layer?.borderWidth = learning ? 2 : 0.7
    layer?.borderColor =
      learning
      ? NSColor.systemIndigo.withAlphaComponent(0.65).cgColor
      : NSColor.separatorColor.cgColor
  }
}

// Keep OpenSkydive's split window, composer and compositor timeline.
// Dex supplies the host handoff and read-only recognition actions.
@MainActor final class Controls: NSObject {
  enum Activity { case idle, preparing, playing }
  weak var host: Console?
  let panel = FloatingPanel(
    contentRect: .zero, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered,
    defer: false)
  let logo = CanopyButton(), speak = NSButton(), fold = NSButton(), stop = NSButton()
  let composer = FloatingComposer()
  private let canopy = NSHostingView(rootView: Logo(size: 32))
  private let headline = NSTextField(labelWithString: ""), status = NSTextField(labelWithString: "")
  private let tint = NSView(), ring = ActivityRing(), mask = CAShapeLayer()
  private let correction = VoiceInput()
  private(set) var ball = true, wide = false, mirrored = false
  private var anchor = CGPoint.zero
  private var rolling: PanelRoll?
  private var pillMask: CAShapeLayer?
  private var compactInput: Bool { !ball && !wide && !active }
  private var paused = false
  private var active = false, learning = false
  private var boardActive = false
  private var prefix = ""
  private var autoSend = sharedDefaults.object(forKey: "float.autoSend") as? Bool ?? true
  var onStop: (() -> Void)?
  var onPause: ((Bool) -> Void)?
  init(host: Console) {
    self.host = host
    super.init()
    panel.isFloatingPanel = true
    panel.level = .floating
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.isMovableByWindowBackground = true
    logo.dropped = { [weak self] in self?.userDropped() }
    panel.hidesOnDeactivate = false
    panel.becomesKeyOnlyIfNeeded = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.title = appDisplayName
    panel.isReleasedWhenClosed = false
    let surface = ControlSurface()
    surface.wantsLayer = true
    surface.layer?.cornerRadius = 18
    surface.layer?.cornerCurve = .continuous
    surface.layer?.masksToBounds = true
    surface.addSubview(composer)
    tint.isHidden = true
    tint.wantsLayer = true
    tint.layer?.cornerRadius = 19
    tint.layer?.borderWidth = 1
    surface.addSubview(tint)
    ring.isHidden = true
    surface.addSubview(ring)
    canopy.wantsLayer = true

    composer.onSend = { [weak self] in self?.sendDraft() }
    composer.onEscape = { [weak self] in self?.toggleBall() }
    composer.onEdit = { [weak self] in self?.correction.cancel() }
    panel.floatingMenu = { [weak self] in self?.moreMenu() }
    logo.contextMenu = { [weak self] in self?.moreMenu() ?? NSMenu() }
    panel.contentView = surface
    for (button, action) in [
      (logo as NSButton, #selector(toggleBall)), (speak, #selector(dictate)),
      (fold, #selector(expand)), (stop, #selector(stopNow)),
    ] {
      button.isBordered = false
      button.title = ""
      button.imagePosition = .imageOnly
      button.bezelStyle = .regularSquare
      button.target = self
      button.action = action
      button.setButtonType(.momentaryChange)
      button.wantsLayer = true
      button.layer?.cornerRadius = 10
      surface.addSubview(button)
    }
    canopy.sizingOptions = []
    surface.addSubview(canopy, positioned: .below, relativeTo: logo)

    icon(stop, "stop.fill", "停止任务", .systemRed)
    stop.layer?.backgroundColor = NSColor.systemRed.withAlphaComponent(0.1).cgColor
    headline.font = .systemFont(ofSize: 14, weight: .semibold)
    status.font = .systemFont(ofSize: 12, weight: .medium)
    status.textColor = .secondaryLabelColor
    for label in [headline, status] {
      label.maximumNumberOfLines = 1
      label.lineBreakMode = .byTruncatingTail
      surface.addSubview(label)
    }
    correction.changed = { [weak self] caption, error in
      guard let self else { return }
      self.updateMic()
      self.composer.placeholder = caption ?? "说说要做什么…"
      if !error.isEmpty { self.host?.failure(error) }
    }
    correction.transcribe = { [weak self] text, final in
      guard let self else { return }
      self.composer.value = self.prefix + text
      if final && self.autoSend { self.sendDraft() }
    }
    let saved = NSPointFromString(sharedDefaults.string(forKey: "float.position") ?? "")
    let frame = NSScreen.main!.visibleFrame
    anchor =
      NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) && saved != .zero
      ? saved : CGPoint(x: frame.maxX - 80, y: frame.maxY - 84)
  }

  func display() {
    layout()
    panel.orderFrontRegardless()
  }
  func hide() {
    correction.cancel()
    panel.orderOut(nil)
  }
  private func userDropped() {
    let frame = panel.frame
    anchor = CGPoint(x: mirrored ? frame.minX + 27 : frame.maxX - 27, y: frame.maxY - 27)
    sharedDefaults.set(NSStringFromPoint(anchor), forKey: "float.position")
  }
  private var area: CGRect {
    NSScreen.screens.first(where: { $0.visibleFrame.contains(anchor) })?.visibleFrame
      ?? NSScreen.screens[0].visibleFrame
  }

  private func icon(
    _ button: NSButton, _ name: String, _ label: String, _ tint: NSColor = .labelColor
  ) {
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: label)
    button.image = symbol?.withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
    button.contentTintColor = tint
    button.setAccessibilityLabel(label)
    button.toolTip = label
  }

  private func updateMic() {
    let recording = correction.active
    icon(
      speak, recording ? "circle.fill" : "mic.fill",
      recording ? (correction.recordingCloud ? "停止并上传录音" : "停止收音") : "语音输入",
      recording ? .systemRed : .labelColor)
  }
  @objc private func dictate() {
    if !correction.active {
      prefix = composer.value
      host?.reader.stop()
    }
    correction.toggle()
    updateMic()
  }
  private func sendDraft() {
    guard !composer.editor.hasMarkedText() else { return }
    let text = composer.value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty, let host else { return }
    correction.cancel()
    do {
      try host.enqueue(text)
      composer.value = ""
      composer.placeholder = "已存入任务日志，等待宿主读取"
      if wide { expand() }
    } catch { host.failure(error.localizedDescription) }
  }

  func boardState(_ text: String, active: Bool, activity: Activity = .idle) {
    boardActive = active
    if active {
      showActivity(text, detail: "屏幕画板", learning: false, stop: { ScreenInk.shared.close() })
    } else {
      finish()
    }
  }
  func showActivity(
    _ title: String, detail: String, learning: Bool, stop: (() -> Void)? = nil,
    pause: ((Bool) -> Void)? = nil
  ) {
    responseTask?.cancel()
    responseTask = nil
    status.toolTip = nil
    if pause == nil { paused = false }
    if !active {
      correction.cancel()
      paused = false
    }
    active = true
    self.learning = learning
    status.lineBreakMode = .byTruncatingTail
    headline.stringValue = title
    status.stringValue = detail
    onStop = stop
    onPause = pause
    layout()
  }
  func teachingCaption(_ title: String, _ text: String) {
    guard learning else { return }
    headline.stringValue = title
    status.stringValue = text
    status.toolTip = text
    status.lineBreakMode = .byTruncatingHead
  }
  func showResponse(_ text: String) {
    guard panel.isVisible, ball, !active, !correction.active else { return }
    showActivity("宿主回复 · 点击查看", detail: text, learning: false)
    status.toolTip = text
    responseTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(7)) } catch { return }
      self?.finish()
    }
  }
  private var responseTask: Task<Void, Never>?
  func finish() {
    responseTask?.cancel()
    responseTask = nil
    status.toolTip = nil
    active = false
    paused = false
    learning = false
    onStop = nil
    onPause = nil
    layout()
  }
  private func layout() {
    if let rolling {
      self.rolling = nil
      rolling.stop()
    }
    let area = self.area
    let w = ball && !active ? 54 : min(area.width, active ? (learning ? 382 : 338) : 444)
    let h: CGFloat = wide && !active ? 146 : 54
    let x = mirrored ? anchor.x - 27 : anchor.x + 27 - w
    let origin = CGPoint(
      x: max(area.minX, min(area.maxX - w, x)),
      y: max(area.minY, min(area.maxY - h, anchor.y + 27 - h)))
    panel.setFrame(CGRect(origin: origin, size: CGSize(width: w, height: h)), display: false)
    let surface = panel.contentView!
    let left = mirrored
    let circle = CGRect(x: left ? w - 54 : 0, y: 0, width: 54, height: 54)
    let pill = CGRect(x: left ? 0 : 62, y: 0, width: max(1, w - 62), height: 54)
    logo.frame = circle
    canopy.frame = circle.insetBy(dx: 11, dy: 11)
    canopy.rootView = Logo(size: 32, running: active && !paused)
    logo.toolTip =
      active ? (onPause == nil ? "任务日志" : paused ? "继续" : "暂停") : ball ? "打开输入栏" : "收为悬浮球"
    if learning { logo.toolTip = "正在示教，点红色按钮结束" }
    logo.setAccessibilityLabel(logo.toolTip)
    panel.alphaValue = host?.prefs.opacity ?? 1
    surface.layer?.cornerRadius = wide && !active ? 20 : 0
    composer.isHidden = ball || active
    speak.isHidden = composer.isHidden
    fold.isHidden = composer.isHidden
    stop.isHidden = !active || onStop == nil
    tint.isHidden = !active
    headline.isHidden = !active
    status.isHidden = !active
    ring.stop()
    surface.layer?.mask = mask
    pillMask = nil
    if active {
      let path = CGMutablePath()
      path.addEllipse(in: circle)
      path.addRoundedRect(in: pill, cornerWidth: 19, cornerHeight: 19)
      mask.path = path
      let accent: NSColor = learning ? .systemPurple : .systemGreen
      ring.show(in: circle, learning: learning, paused: paused)
      tint.frame = pill
      headline.textColor =
        learning
        ? .systemIndigo
        : .init(name: nil) { appearance in
          appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemMint : NSColor(srgbRed: 0.02, green: 0.42, blue: 0.26, alpha: 1)
        }
      tint.layer?.backgroundColor = accent.withAlphaComponent(0.16).cgColor
      tint.layer?.borderColor = accent.withAlphaComponent(0.40).cgColor

      let textWidth = pill.width - (stop.isHidden ? 28 : 60)
      headline.frame = NSRect(x: pill.minX + 14, y: 6, width: textWidth, height: 20)
      status.frame = NSRect(x: pill.minX + 14, y: 28, width: textWidth, height: 19)
      stop.frame = NSRect(x: pill.maxX - 42, y: 11, width: 32, height: 32)
    } else if ball {
      mask.path = PanelMotion.shape(circle, .zero)
    } else {
      updateMic()
      if wide {
        surface.layer?.mask = nil
        logo.frame = CGRect(x: 6, y: 6, width: 42, height: 42)
        canopy.frame = logo.frame.insetBy(dx: 5, dy: 5)
        fold.frame = NSRect(x: w - 43, y: 10, width: 34, height: 34)
        icon(fold, "arrow.up.right.and.arrow.down.left", "收起")
        composer.place(CGRect(x: 14, y: 56, width: w - 28, height: h - 70), expanded: true)
      } else {
        mask.path = PanelMotion.shape(circle, pill)
        pillMask = mask
        fold.frame = NSRect(x: pill.maxX - 43, y: 10, width: 34, height: 34)
        icon(fold, "arrow.up.right", "展开输入")
        composer.place(pill, expanded: false)
      }
      speak.frame = composer.convert(composer.microphoneFrame, to: surface)
    }
    surface.needsDisplay = true
  }
  private func focusDraft() {
    panel.makeKey()
    panel.makeFirstResponder(composer.editor)
  }

  private func roll(_ closing: Bool) {
    guard let mask = pillMask else {
      if closing { collapse() }
      return
    }
    let roll = PanelRoll(
      mask: mask, art: canopy, controls: [composer, speak, fold],
      circle: logo.frame, pill: composer.frame, closing: closing)
    rolling = roll
    roll.begin { [weak self, weak roll] in
      guard let self, let roll, self.rolling === roll else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      self.rolling = nil
      if closing && self.compactInput { self.collapse() }
      roll.stop()
      CATransaction.commit()
    }
  }

  @objc func toggleBall() {
    guard rolling == nil else { return }
    if active {
      if let onPause {
        paused.toggle()
        onPause(paused)
        layout()
      } else if !learning {
        host?.showTasks()
      }
      return
    }
    if wide {
      expand()
      return
    }
    let animate = panel.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if ball {
      mirrored = anchor.x < area.midX
      ball = false
      layout()
      if animate { roll(false) }
      focusDraft()
    } else {
      correction.cancel()
      if animate { roll(true) } else { collapse() }
    }
  }
  private func collapse() {
    ball = true
    wide = false
    layout()
  }
  @objc func expand() {
    wide.toggle()
    layout()
    focusDraft()
  }
  @objc private func stopNow() { onStop?() }
  @objc private func openSettings() { host?.openSettings() }
  @objc private func openTasks() { host?.showTasks() }
  @objc private func toggleDetails() { host?.showTaskDetails.toggle() }
  @objc private func toggleSend() {
    autoSend.toggle()
    sharedDefaults.set(autoSend, forKey: "float.autoSend")
  }
  @objc private func toggleBoard() { host?.showInk(InkPlan(boardActive ? "close" : "open")) }
  @objc private func identify() { host?.inspectPage() }
  @objc private func closeFloat() { host?.togglePanel() }
  @objc private func speechSettings() {
    host?.openSettings()
    host?.speechSettings = true
  }
  @objc private func permissions() {
    host?.openSettings()
    host?.permissions = true
  }
  @objc private func teach() { host?.toggleTeaching() }
  @objc private func quit() { NSApp.terminate(nil) }
  func moreMenu() -> NSMenu {
    let menu = NSMenu()
    func add(_ text: String, _ action: Selector, _ group: NSMenu) -> NSMenuItem {
      let item = group.addItem(withTitle: text, action: action, keyEquivalent: "")
      item.target = self
      return item
    }
    if host?.teaching != nil {
      _ = add("结束示教并交给 AI", #selector(teach), menu)
      return menu
    }
    _ = add("手把手教 AI…", #selector(teach), menu)
    _ = add(boardActive ? "关闭画板" : "打开屏幕画板", #selector(toggleBoard), menu)
    _ = add("Live 页面识别…", #selector(identify), menu)
    _ = add("任务日志", #selector(openTasks), menu)
    _ = add("设置…", #selector(openSettings), menu)
    let settings = NSMenu()
    add("显示任务详情", #selector(toggleDetails), settings).state = TaskDetails.enabled ? .on : .off
    add("语音结束自动发送", #selector(toggleSend), settings).state = autoSend ? .on : .off
    _ = add("语音设置…", #selector(speechSettings), settings)
    _ = add("权限检查…", #selector(permissions), settings)
    menu.addItem(withTitle: "调节", action: nil, keyEquivalent: "").submenu = settings
    menu.addItem(.separator())
    _ = add("关闭悬浮窗", #selector(closeFloat), menu)
    _ = add("退出 Dex", #selector(quit), menu)
    return menu
  }
}
