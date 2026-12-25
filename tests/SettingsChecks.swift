import AppKit

@main struct SettingsChecks {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
        if CommandLine.arguments.contains("--screen-ink") {
          let renderer = InkRenderer()
          renderer.start()
          while true {
            try await Task.sleep(for: .seconds(1))
            withExtendedLifetime(renderer) {}
          }
        }
        try await run()
        print("Verified settings, Live events and native windows")
        exit(0)
      } catch {
        fputs("\(error)\n", stderr)
        exit(1)
      }
    }
    app.run()
  }
  @MainActor static func run() async throws {
    guard let path = ProcessInfo.processInfo.environment["DEX_CONFIG_DIR"], path.hasPrefix("/"),
      !FileManager.default.fileExists(atPath: Preferences.location.path)
    else {
      throw Failure("Run with a fresh temporary DEX_CONFIG_DIR")
    }
    let root = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let defaults = try Preferences.load()
    precondition(defaults.model == nil)
    let console = Console(.display, preferences: defaults)
    console.start()
    console.showSettings()
    precondition(SettingsTab.allCases.map(\.title) == ["任务日志", "模型管理", "屏幕画板", "设置"])
    for alias in ["live", "models", "recommendations"] {
      precondition(SettingsTab(destination: alias) == .live)
    }
    for alias in ["board", "appearance"] {
      precondition(SettingsTab(destination: alias) == .board)
    }
    for tab in SettingsTab.allCases {
      console.tab = tab
      try await snapshot(console.window!, root, tab.rawValue)
    }
    console.window!.setContentSize(NSSize(width: 800, height: 620))
    console.tab = .board
    try await snapshot(console.window!, root, "compact-board")
    console.window!.setContentSize(NSSize(width: 1180, height: 780))
    precondition(Brand.light.isValid && Brand.dark.isValid && Brand.menu.isValid)
    precondition(Brand.frame(dark: false, elapsed: 0) !== Brand.light)
    precondition(Brand.frame(dark: true, elapsed: 0) !== Brand.dark)
    console.tab = .display
    try await Task.sleep(for: .milliseconds(300))
    for name in ["voice", "permissions"] {
      if name == "voice" { console.speechSettings = true } else { console.permissions = true }
      try await Task.sleep(for: .milliseconds(500))
      guard let sheet = console.window?.attachedSheet else {
        throw Failure("Missing sheet " + name)
      }
      try await snapshot(sheet, root, name)
      console.speechSettings = false
      console.permissions = false
      try await Task.sleep(for: .milliseconds(500))
    }
    console.togglePanel()
    try await snapshot(console.panel!, root, "panel")
    precondition(console.panel!.isVisible && console.panel!.isFloatingPanel)
    let controls = console.companion
    let menu = controls.moreMenu()
    precondition(menu.item(withTitle: "调节")?.submenu?.item(withTitle: "权限检查…") != nil)
    precondition(controls.ball && controls.panel.frame.width == 54)
    precondition(menu.item(withTitle: "手把手教 AI…") != nil)
    let lesson = TeachingSession(topic: "测试", source: .system)
    console.teaching = lesson
    controls.showActivity("手把手教 AI", detail: "开始讲解", learning: true, stop: { lesson.stop() })
    controls.teachingCaption("示教中 · 录屏 + 收音  00:05", "申请十件超过库存，改为八件再检查。")
    let teachingMenu = controls.moreMenu()
    precondition(teachingMenu.item(withTitle: "结束示教并交给 AI") != nil)
    precondition(teachingMenu.item(withTitle: "关闭悬浮窗") == nil)
    console.togglePanel()
    precondition(console.floating && controls.panel.isVisible)
    try await snapshot(controls.panel, root, "teaching")
    controls.teachingCaption("示教中 · 空闲 3 秒后结束", "申请十件超过库存，改为八件再检查。")
    try await snapshot(controls.panel, root, "idle")
    controls.onStop?()
    console.teaching = nil
    controls.finish()
    var idle = TeachingIdle(start: 100)
    precondition(
      TeachingIdle.inputs.contains(.mouseMoved) && TeachingIdle.inputs.contains(.keyDown))
    precondition(TeachingIdle.inputAge() >= 0)
    precondition(idle.remaining(at: 109.999, inputAge: 1000) == 1)
    precondition(idle.remaining(at: 110, inputAge: 1000) == 0)
    precondition(idle.remaining(at: 115, inputAge: 0.05) == 10)
    precondition(idle.remaining(at: 116, inputAge: 9.8) == 1)
    precondition(idle.remaining(at: 116.2, inputAge: 10) == 0)
    idle.transcript("检查", final: false, at: 117)
    idle.transcript("检查库存", final: false, at: 123)
    idle.transcript("检查库存。", final: true, at: 125)
    idle.transcript("   ", final: false, at: 131)
    precondition(idle.remaining(at: 132, inputAge: 25) == 1)
    precondition(idle.remaining(at: 133, inputAge: 30) == 0)
    idle.transcript("口述下一步", final: true, at: 135)
    precondition(idle.remaining(at: 136, inputAge: 40) == 9)
    let empty = LessonLog(root, origin: 5)
    try empty.publish(
      "test", topic: "空闲", provider: "system", audioStart: 5, end: 15, timedOut: true)
    let meta =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: root.appendingPathComponent("session.json"))) as! JSON
    precondition(
      meta["stopReason"] as? String == "idleTimeout" && meta["durationMs"] as? Int == 10000)
    let log = LessonLog(root, origin: 5)
    try log.words("申请实", interval: nil)
    try log.words("申请十件", interval: nil, partialInterval: 5.25...6.0)
    let live =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: root.appendingPathComponent("live.json"))) as! JSON
    precondition(live["source"] as? String == "microphone" && live["endMs"] as? Int == 1000)
    precondition(log.captions.isEmpty)
    try log.words("申请十件", interval: 5.25...6.5)
    precondition(
      log.captions.count == 1 && log.captions[0].startMs == 250 && log.captions[0].endMs == 1500)
    precondition(log.captions[0].source == "microphone")
    let anchor = controls.panel.frame.midX
    controls.toggleBall()
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let mask = controls.panel.contentView?.layer?.mask
      guard let reveal = mask?.animation(forKey: "roll.path") as? CAKeyframeAnimation else {
        throw Failure("展开动画未启动")
      }
      precondition(reveal.duration == 0.8 && reveal.values?.count == 49)
    }
    try await Task.sleep(for: .milliseconds(1000))
    try await snapshot(controls.panel, root, "expanded")
    precondition(!controls.ball && controls.panel.frame.width == 444)
    controls.composer.value = "讲解这张页面"
    controls.expand()
    precondition(controls.wide && controls.panel.frame.height == 146)
    try await snapshot(controls.panel, root, "wide")
    controls.expand()
    controls.toggleBall()
    try await Task.sleep(for: .milliseconds(1000))
    precondition(
      controls.ball && controls.panel.frame.midX == anchor && controls.composer.value == "讲解这张页面")
    for left in [true, false] {
      let circle = CGRect(x: left ? 0 : 390, y: 0, width: 54, height: 54)
      let pill = CGRect(x: left ? 62 : 0, y: 0, width: 382, height: 54)
      let halfway = PanelMotion.frame(circle: circle, pill: pill, progress: 0.5)
      precondition(halfway.circle.minX == 195 && halfway.pill.width == 187)
    }
    controls.composer.value = "测试讲解"
    controls.composer.onSend?()
    precondition(console.jobs.last?.state == "queued")
    controls.composer.value = ""
    console.showTasks()
    try await snapshot(console.window!, root, "inbox")
    for mode in ["preview", "record"] {
      var job = Journal(goal: "讲解流程", mode: mode, limit: 2)
      try job.update("核对页面", step: 1)
      console.refreshJobs()
      try await snapshot(controls.panel, root, mode)
      precondition(console.taskAnimating && (controls.onPause != nil) == (mode == "preview"))
      if mode == "preview" {
        controls.toggleBall()
        precondition(job.signal == "pause")
        controls.toggleBall()
        precondition(job.signal == "resume")
      }
      controls.onStop?()
      precondition(job.signal == "stop")
      try job.update("已停止", step: 1, state: "cancelled")
      console.refreshJobs()
      precondition(!console.taskAnimating && controls.panel.frame.width == 54)
    }
    console.tab = .display
    let board = ScreenInk.shared
    board.companion = controls
    try board.show(InkPlan("open"))
    for _ in 0..<100 {
      if board.status["displayed"] as? Bool == true { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    guard board.status["displayed"] as? Bool == true else { throw Failure("画板未显示") }
    board.close()
    console.prefs.opacity = 0.61
    console.prefs.pointerScale = 1.65
    console.prefs.trail = false
    console.prefs.notes = false
    console.prefs.grid = false
    console.prefs.captions = false
    console.prefs.model = .mini
    console.tab = .board
    console.save()
    let saved = try Preferences.load()
    precondition(saved == console.prefs && abs(console.panel!.alphaValue - 0.61) < 0.001)
    try await snapshot(console.window!, root, "changed")
    let raw = try String(contentsOf: Preferences.location, encoding: .utf8)
    precondition(!raw.lowercased().contains("key"))
    for model in ["local", "gpt-live-1.1", "text-only", "http://localhost"] {
      let invalid = raw.replacingOccurrences(of: LiveModel.mini.id, with: model)
      precondition((try? JSONDecoder().decode(Preferences.self, from: Data(invalid.utf8))) == nil)
    }
    let image = try Recognition.file(root.appendingPathComponent("settings.png"))
    let messages = try Recognition.events(image)
    precondition(
      messages.count == 2 && messages[0].contains("input_image")
        && messages[1].contains("output_modalities"))
    let completed =
      #"{"type":"response.done","response":{"status":"completed","output":[{"type":"function_call","name":"click"},{"type":"message","content":[{"type":"output_text","text":"库存不足"}]}]}}"#
    let result = try Recognition.result(Data(completed.utf8))
    precondition(result == "库存不足")
    for message in [
      #"{"type":"response.done","response":{"status":"failed"}}"#, #"{"type":"error"}"#,
    ] {
      do {
        _ = try Recognition.result(Data(message.utf8))
        fatalError("Accepted failed response")
      } catch is Failure {}
    }
  }
  @MainActor static func snapshot(_ window: NSWindow, _ root: URL, _ name: String) async throws {
    try await Task.sleep(for: .milliseconds(500))
    guard window.isVisible, let view = window.contentView,
      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
    else { throw Failure("Missing window " + name) }
    view.cacheDisplay(in: view.bounds, to: rep)
    let data = rep.representation(using: .png, properties: [:])!
    try data.write(to: root.appendingPathComponent(name + ".png"))
  }
}
