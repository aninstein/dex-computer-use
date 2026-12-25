import AVFoundation
import AppKit

@MainActor func activateApplication(_ bundle: String) async throws {
  let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundle)
  guard apps.count == 1, let app = apps.first else { throw Failure("找不到唯一运行中的应用 " + bundle) }
  if !app.isActive { _ = app.activate(options: []) }
  for _ in 0..<60 {
    if cancelled() { throw Failure("用户取消") }
    if app.isActive && NSWorkspace.shared.frontmostApplication == app {
      try await Task.sleep(nanoseconds: 250_000_000)
      return
    }
    try await Task.sleep(nanoseconds: 40_000_000)
  }
  throw Failure("切换应用失败 " + bundle)
}

@MainActor func run(_ args: [String]) async throws {
  if args[1] == "recognize" {
    guard args.count == 4, args[3] == "--online", let model = try Preferences.load().model else {
      throw Failure("请先在设置中启用 Live 页面识别，并显式指定 --online")
    }
    let data = try Recognition.file(URL(fileURLWithPath: args[2]))
    let text = try await Recognition.read(data, model: model)
    let result = try JSONSerialization.data(withJSONObject: [
      "model": model.id, "observation": text,
    ])
    print(String(decoding: result, as: UTF8.self))
    return
  }
  let dir = URL(fileURLWithPath: args[2], isDirectory: true)
  if args[1] == "explore" {
    try await explore(dir)
    return
  }
  let chain = try JSONDecoder().decode(
    Chain.self, from: Data(contentsOf: dir.appendingPathComponent("chain.json")))
  var journal = Journal(goal: chain.title, mode: args[1], limit: chain.steps.count)
  var progress = 0
  do {
    try journal.update("准备讲解", step: 0)
    try await present(chain, dir, args, &journal, &progress)
    try journal.update(args[1] == "record" ? "录屏已保存" : "预览完成", step: progress, state: "done")
  } catch {
    try? journal.update(
      error.localizedDescription, step: progress,
      state: error.localizedDescription == "用户取消" ? "cancelled" : "review")
    throw error
  }
}

@MainActor func present(
  _ chain: Chain, _ dir: URL, _ args: [String], _ journal: inout Journal, _ progress: inout Int
) async throws {
  let desktop = chain.steps.contains { chain.pages[$0.page]?.kind == "desktop" }
  let control = args.dropFirst(3).contains("--control") && args[1] == "record"
  let switching = args.dropFirst(3).contains("--switch")
  let screen = NSScreen.screens[0].frame
  let w = min(1280, screen.width, screen.height * 16 / 9).rounded(.down)
  let h = (w * 9 / 16).rounded(.down)
  let frame =
    desktop
    ? screen
    : CGRect(x: floor(screen.midX - w / 2), y: floor(screen.midY - h / 2), width: w, height: h)
  let panel = NSPanel(
    contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  panel.isOpaque = !desktop
  panel.backgroundColor = desktop ? .clear : ink
  panel.level = .statusBar
  panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
  panel.ignoresMouseEvents = true
  panel.hasShadow = false
  panel.hidesOnDeactivate = false
  let stage = Stage(chain, frame: CGRect(origin: .zero, size: frame.size))
  stage.preferences = try Preferences.load()
  panel.contentView = stage
  if let first = chain.steps.first?.app, switching { try await activateApplication(first) }
  try stage.enter(0)
  panel.orderFrontRegardless()
  panel.display()
  defer { panel.orderOut(nil) }
  try await Task.sleep(nanoseconds: 150_000_000)
  let recorder = Recorder()
  let record = args[1] == "record"
  let origin =
    record
    ? try await recorder.start(
      panel, desktop: desktop, url: dir.appendingPathComponent("capture.mp4"))
    : CACurrentMediaTime()
  var starts = [Double]()
  do {
    for (i, step) in chain.steps.enumerated() {
      guard journal.signal != "stop" else { throw Failure("用户取消") }
      progress = i + 1
      try journal.update(step.say.isEmpty ? "第 \(progress) 步" : step.say, step: progress)
      if i > 0, let bundle = step.app, switching {
        try await activateApplication(bundle)
        panel.orderFrontRegardless()
      }
      try stage.enter(i)
      stage.display()
      starts.append(stage.started - origin)
      var player: AVAudioPlayer?
      if !record, let file = step.audio {
        player = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: file))
        guard player!.play() else { throw Failure("旁白播放失败") }
      }
      var sent = false
      var nextCheck = 0.0
      repeat {
        if cancelled() { throw Failure("用户取消") }
        if CACurrentMediaTime() >= nextCheck {
          let signal = journal.signal
          if signal == "stop" { throw Failure("用户取消") }
          if signal == "pause" && !record {
            let time = CACurrentMediaTime()
            let playing = player?.isPlaying == true
            player?.pause()
            while journal.signal == "pause" {
              if cancelled() { throw Failure("用户取消") }
              try await Task.sleep(for: .milliseconds(80))
            }
            if journal.signal == "stop" { throw Failure("用户取消") }
            stage.started += CACurrentMediaTime() - time
            if playing { player?.play() }
          }
          nextCheck = CACurrentMediaTime() + 0.08
        }
        try recorder.check()
        if let bundle = step.app, switching,
          NSWorkspace.shared.frontmostApplication?.bundleIdentifier != bundle
        {
          throw Failure("目标应用失去焦点")
        }
        if let path = step.click, control, !sent, stage.elapsed >= 0.85 {
          guard let point = step.point, stage.page.kind == "desktop" else {
            throw Failure("点击指令无效")
          }
          guard journal.signal != "stop" else { throw Failure("用户取消") }
          try await click(URL(fileURLWithPath: path), point)
          stage.pressed = stage.elapsed
          sent = true
          print("step \(i+1) click posted (outcome unverified)")
          fflush(stdout)
        }
        stage.needsDisplay = true
        try await Task.sleep(nanoseconds: 16_666_667)
      } while stage.elapsed < step.seconds || player?.isPlaying == true
      if control && step.click != nil && !sent { throw Failure("未执行点击") }
    }
  } catch {
    if record { try? await recorder.stop() }
    throw error
  }
  if record {
    starts.append(CACurrentMediaTime() - origin)
    try await recorder.stop()
    try JSONEncoder().encode(starts).write(
      to: dir.appendingPathComponent("timing.json"), options: .atomic)
  }
}

@MainActor var renderer: InkRenderer?
@MainActor var console: Console?
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
  do {
    var args = CommandLine.arguments
    if args.count == 1 || args[1].hasPrefix("-psn") { args = [args[0], "settings", "display"] }
    if args[1] == "--screen-ink" {
      renderer = InkRenderer()
      renderer?.start()
      return
    }
    if args[1] == "inbox" {
      let requests = Journal.list().filter { $0.state == "queued" }.map {
        ["id": $0.id, "text": $0.goal, "mode": $0.mode]
      }
      print(String(decoding: try JSONSerialization.data(withJSONObject: requests), as: UTF8.self))
      exit(0)
    }
    if args[1] == "complete", args.count == 4 {
      try Journal.complete(args[2], args[3])
      exit(0)
    }
    if args[1] == "learned", args.count == 4 {
      try Journal.complete(args[2], "已保存技能 " + args[3] + "，待复跑验证", lesson: args[3])
      exit(0)
    }
    guard args.count >= 3 else { throw Failure("请从 dex 启动") }
    if ["settings", "float", "board", "teach"].contains(args[1]) {
      let tabs: [String: SettingsTab] = [
        "display": .display, "live": .live, "models": .models, "tasks": .tasks,
        "appearance": .appearance, "board": .board,
      ]
      let state = Console(tabs[args[2]] ?? .display, preferences: try Preferences.load())
      console = state
      let menu = NSMenu()
      let applicationMenu = NSMenu()
      applicationMenu.addItem(
        withTitle: "退出 Dex", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
      menu.addItem(withTitle: "Dex", action: nil, keyEquivalent: "").submenu = applicationMenu
      let edit = NSMenu(title: "编辑")
      for (title, key, action) in [
        ("剪切", "x", "cut:"), ("复制", "c", "copy:"), ("粘贴", "v", "paste:"), ("全选", "a", "selectAll:"),
      ] {
        edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
      }
      menu.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
      NSApp.mainMenu = menu
      state.start()
      if args[1] == "teach" {
        guard let id = try await state.teach(args[2], showHistory: false) else { exit(2) }
        print(id)
        exit(0)
      }
      if args[1] == "board" {
        let plan =
          args[2].isEmpty
          ? InkPlan("open")
          : try JSONDecoder().decode(
            InkPlan.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        guard !["save", "close"].contains(plan.kind) else { throw Failure("请在已打开的画板中保存或关闭") }
        state.revealMini()
        try ScreenInk.shared.show(plan)
      } else if args[1] == "float" {
        state.revealMini()
      } else {
        if !sharedDefaults.bool(forKey: "float.closed") { state.revealMini() }
        state.showSettings()
        try await Task.sleep(for: .milliseconds(300))
        state.speechSettings = args[2] == "voice"
        state.permissions = args[2] == "permissions"
      }
      return
    }
    if args[1] == "config" {
      let prefs = try Preferences.load()
      print(String(decoding: try JSONEncoder().encode(prefs), as: UTF8.self))
      exit(0)
    }
    try await run(args)
    exit(0)
  } catch {
    fputs("Dex: \(error.localizedDescription)\n", stderr)
    exit(1)
  }
}
app.run()
