import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
  case tasks
  case live = "models"
  case board
  case display = "settings"

  init(destination: String) {
    // Earlier plugins used separate commands for the two embedded sections.
    switch destination {
    case "live", "recommendations": self = .live
    case "appearance": self = .board
    default: self = SettingsTab(rawValue: destination) ?? .display
    }
  }

  var icon: String {
    switch self {
    case .tasks: "list.bullet.rectangle"
    case .live: "cube"
    case .board: "pencil.and.scribble"
    case .display: "gearshape"
    }
  }

  var title: String {
    switch self {
    case .display: "设置"
    case .live: "模型管理"
    case .tasks: "任务日志"
    case .board: "屏幕画板"
    }
  }
}
@MainActor final class Console: NSObject, ObservableObject, NSWindowDelegate, NSApplicationDelegate
{
  @Published var prefs: Preferences
  @Published var tab: SettingsTab
  @Published var draftKey = ""
  @Published var status = ""
  @Published var busy = false
  var executing = false
  var canTeach: Bool { teaching == nil && !busy && !boardActive && !reading && !taskAnimating && !executing }
  var canStopService: Bool {
    canTeach && draftKey.isEmpty && !speechSettings && !permissions &&
      (try? Preferences.load()) == prefs && companion.composer.value.isEmpty
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    showSettings()
    return true
  }
  @Published var teaching: TeachingSession?
  private var teachingMenu: NSMenuItem?
  private var quitting = false
  @Published var summary = ""
  @Published var floating = false
  @Published var confirmRemoval = false
  var window: NSWindow?
  var panel: NSPanel? { companion.panel }
  lazy var companion = Controls(host: self)
  let reader = Reader()
  let shortcut = Shortcut()
  let glow = EdgeGlow()
  @Published var speechSettings = false
  @Published var permissions = false
  @Published var jobs = [Job]()
  @Published var boardActive = false
  @Published var boardBackground = InkSettings.background
  @Published var boardElements = InkSettings.elements
  @Published var edgeGlowEnabled = sharedDefaults.bool(forKey: EdgeGlow.preference) {
    didSet {
      sharedDefaults.set(edgeGlowEnabled, forKey: EdgeGlow.preference)
      refreshGlow()
    }
  }
  @Published var showTaskDetails = TaskDetails.enabled {
    didSet {
      TaskDetails.enabled = showTaskDetails
      detailsItem?.state = showTaskDetails ? .on : .off
      lastStep = nil
      refreshJobs()
    }
  }
  @Published var compact = false
  @Published var fullScreen = false
  @Published var taskAnimating = false
  var boardPath: String { Preferences.location.deletingLastPathComponent().path }
  private var timer: Timer?
  private var visibleJob: String?
  private var lastStep: Int?
  private(set) var reading = false
  private var speakingTitle = "Live 页面识别"
  private var menuItem: NSStatusItem?
  private var detailsItem: NSMenuItem?
  private var lastChange: Date?
  private var activeProcesses = [Int32]()
  private var pendingResult: String?
  private func addMenu() {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    menuItem = item
    item.button?.image = Brand.menu
    item.button?.toolTip = appDisplayName
    let menu = NSMenu()
    detailsItem = menu.addItem(
      withTitle: "显示任务详情", action: #selector(toggleDetails), keyEquivalent: "")
    detailsItem?.target = self
    detailsItem?.state = showTaskDetails ? .on : .off
    teachingMenu = menu.addItem(
      withTitle: "手把手教 AI…", action: #selector(toggleTeaching), keyEquivalent: "")
    teachingMenu?.target = self
    for (title, action) in [
      ("模型管理", #selector(modelSettings)), ("设置…", #selector(openSettings)),
      ("屏幕画板…", #selector(boardSettings)), ("显示浮窗", #selector(revealMini)),
      ("关闭浮窗", #selector(dismissMini)), ("退出 " + appDisplayName, #selector(quit)),
    ] {
      menu.addItem(withTitle: title, action: action, keyEquivalent: title == "设置…" ? "," : "")
        .target = self
    }
    item.menu = menu
  }
  @objc private func toggleDetails() { showTaskDetails.toggle() }
  @objc private func modelSettings() {
    tab = .live
    showSettings()
  }
  @objc private func boardSettings() {
    tab = .board
    showSettings()
  }
  @objc private func quit() { NSApp.terminate(nil) }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard let teaching else { return .terminateNow }
    quitting = true
    teaching.stop()
    return .terminateLater
  }
  @objc func toggleTeaching() {
    if let teaching {
      teaching.stop()
      return
    }
    Task { @MainActor in
      do { _ = try await teach("") } catch { failure(error.localizedDescription) }
    }
  }
  func teach(_ topic: String, showHistory: Bool = true) async throws -> String? {
    guard canTeach else {
      throw Failure("请先结束当前任务、朗读或画板")
    }
    let source = SpeechSource.input
    let alert = NSAlert()
    alert.messageText = "手把手教 AI"
    let provider = source == .system ? "本机实时听写。" : "将分句录音发送给" + source.title + "转写，可能产生费用。"
    alert.informativeText =
      "开始后将持续录制整个主屏、鼠标操作和麦克风，点红色按钮可结束。连续 10 秒无鼠标、键盘操作且没有新转写文字时自动结束。请先隐藏敏感内容。" + provider
      + "录屏、原声和文字保存在本机，结束后由已接入的宿主提炼技能。未接入时保留在任务日志等待学习。"
    let field = NSTextField(string: topic)
    field.frame = NSRect(x: 0, y: 0, width: 340, height: 26)
    field.placeholderString = "这次教什么？例如，检查订单库存"
    alert.accessoryView = field
    alert.addButton(withTitle: "开始示教")
    alert.addButton(withTitle: "取消")
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return nil }
    let title = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let lesson = TeachingSession(
      topic: title.isEmpty ? "手把手示教" : String(title.prefix(160)), source: source)
    teaching = lesson
    teachingMenu?.title = "结束示教并交给 AI"
    revealMini()
    window?.orderOut(nil)
    companion.showActivity("准备示教", detail: "正在检查录屏与听写权限", learning: false, stop: { lesson.stop() })
    defer {
      teaching = nil
      teachingMenu?.title = "手把手教 AI…"
      companion.finish()
      refreshGlow()
      refreshJobs()
      if quitting { NSApp.reply(toApplicationShouldTerminate: true) }
    }
    lesson.onStart = { [weak self] in self?.refreshGlow() }
    let id = try await lesson.run(companion)
    status = lesson.result
    if showHistory && !quitting { showTasks() }
    return id
  }
  func refreshGlow() {
    glow.update(
      enabled: edgeGlowEnabled,
      busy: boardActive || busy || reading || taskAnimating || teaching?.recording == true,
      learning: teaching?.recording == true)
  }
  @objc func revealMini() { if !floating { togglePanel() } }
  @objc func dismissMini() { if floating { togglePanel() } }
  func toggleFullScreen() { window?.toggleFullScreen(nil) }
  func windowDidEnterFullScreen(_ notification: Notification) { fullScreen = true }
  func windowDidExitFullScreen(_ notification: Notification) { fullScreen = false }
  func windowDidResize(_ notification: Notification) {
    compact = (window?.frame.width ?? 1180) < 960
  }
  func changeBoard(background: Int? = nil, elements: Int? = nil) {
    if let background {
      boardBackground = background
      InkSettings.background = background
      sharedDefaults.set(background, forKey: "inkBackgroundPercent")
    }
    if let elements {
      boardElements = elements
      InkSettings.elements = elements
      sharedDefaults.set(elements, forKey: "inkElementPercent")
    }
    ScreenInk.shared.configure()
  }
  func showInk(_ plan: InkPlan) {
    guard teaching == nil, !executing else { return }
    do { try ScreenInk.shared.show(plan) } catch { failure(error.localizedDescription) }
  }
  func failure(_ error: String) {
    status = error
    openSettings()
  }
  @objc func openSettings() {
    tab = .display
    showSettings()
  }
  func showTasks() {
    tab = .tasks
    refreshJobs()
    showSettings()
  }
  func enqueue(_ text: String) throws {
    try Journal.queue(text)
    refreshJobs()
  }
  func withdraw(_ id: String) {
    do {
      try Journal.complete(id, "已撤回", cancelled: true)
      refreshJobs()
    } catch { status = error.localizedDescription }
  }
  func refreshJobs() {
    let changed = try? Journal.directory.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    if changed != lastChange
      || activeProcesses.contains(where: { kill($0, 0) != 0 && errno == ESRCH })
    {
      let records = Journal.list()
      let queued = Set(jobs.filter { $0.state == "queued" }.map(\.id))
      if let result = records.last(where: { queued.contains($0.id) && $0.state == "done" }) {
        pendingResult = result.result
      }
      activeProcesses = records.filter { $0.state == "running" }.compactMap(\.pid)
      jobs = records
      lastChange = changed
    }
    guard teaching == nil, !busy, !boardActive, !reading else { return }
    if let job = jobs.last(where: { $0.state == "running" }) {
      if visibleJob == job.id && lastStep == job.completed { return }
      visibleJob = job.id
      lastStep = job.completed
      let pause: ((Bool) -> Void)? =
        job.mode == "preview"
        ? { value in
          Journal.control(job.id, value ? "pause" : "resume")
        } : nil
      companion.showActivity(
        job.goal, detail: showTaskDetails ? job.result : "\(job.completed) / \(job.limit)",
        learning: false, stop: { Journal.control(job.id, "stop") }, pause: pause)
      taskAnimating = true
    } else if visibleJob != nil {
      visibleJob = nil
      lastStep = nil
      taskAnimating = false
      companion.finish()
    }
    if visibleJob == nil, let result = pendingResult {
      pendingResult = nil
      if floating && sharedDefaults.bool(forKey: "autoSpeak") {
        speakingTitle = "宿主回复"
        reader.speak(result) { [weak self] error in self?.status = error }
      } else {
        companion.showResponse(result)
      }
    }
    refreshGlow()
  }
  func start() {
    NSApp.delegate = self
    addMenu()
    shortcut.show = { [weak self] in self?.togglePanel() }
    _ = shortcut.install(shortcut.current)
    let ink = ScreenInk.shared
    ink.companion = companion
    ink.onState = { [weak self] _, active in
      self?.boardActive = active
      self?.visibleJob = nil
      self?.taskAnimating = false
      if !active { self?.refreshJobs() }
      self?.refreshGlow()
    }
    ink.onFailure = { [weak self] in self?.failure($0) }
    reader.onActivity = { [weak self] activity in
      guard let self else { return }
      reading = activity != .idle
      if reading {
        visibleJob = nil
        taskAnimating = false
        companion.showActivity(
          "正在朗读", detail: speakingTitle, learning: false,
          stop: { [weak self] in self?.reader.stop() })
      } else if !busy && !boardActive {
        companion.finish()
      }
      refreshGlow()
    }
    refreshJobs()
    timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshJobs() }
    }
  }

  init(_ tab: SettingsTab, preferences: Preferences) {
    self.tab = tab
    self.prefs = preferences
  }
  func save() {
    do {
      try prefs.validate()
      if !draftKey.isEmpty {
        try Credentials.store(draftKey)
        draftKey = ""
      }
      try prefs.save()
      Task { @MainActor in status = "已保存" }
      companion.panel.alphaValue = prefs.opacity
    } catch { status = error.localizedDescription }
  }
  func showSettings() {
    if window == nil {
      let host = NSHostingController(rootView: Board(model: self))
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]
      w.setContentSize(NSSize(width: 1180, height: 780))
      w.isOpaque = false
      w.backgroundColor = .clear
      w.title = "Dex · 偏好设置"
      w.titleVisibility = .hidden
      w.titlebarAppearsTransparent = true
      w.isReleasedWhenClosed = false
      w.delegate = self
      w.center()
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
  }
  func togglePanel() {
    if teaching != nil && floating {
      companion.panel.orderFrontRegardless()
      return
    }
    if floating { companion.hide() } else { companion.display() }
    floating.toggle()
    sharedDefaults.set(!floating, forKey: "float.closed")
  }
  func windowWillClose(_ notification: Notification) {
    draftKey = ""
    summary = ""
    if let saved = try? Preferences.load() {
      prefs = saved
      status = ""
    }
  }
  func inspectPage() {
    guard !busy, teaching == nil, !executing else { return }
    if boardActive {
      failure("请先关闭画板，再识别主屏。")
      return
    }
    guard let saved = try? Preferences.load(), let model = saved.model else {
      tab = .live
      showSettings()
      status = "请先选择模型并保存"
      return
    }
    busy = true
    visibleJob = nil
    taskAnimating = false
    Task { @MainActor in
      defer {
        busy = false
        if !reading && !boardActive { companion.finish() }
        refreshGlow()
      }
      do {
        let (content, screen) = try await display()
        let image = try await pageSnapshot(content, screen)
        let jpeg = try Recognition.jpeg(image)
        let alert = NSAlert()
        alert.messageText = "发送这张主屏截图给 OpenAI？"
        alert.informativeText = "仅发送这一次，使用 " + model.title + " 识别页面。请先检查隐私内容，可能产生 API 费用。"
        let preview = NSImageView(frame: NSRect(x: 0, y: 0, width: 460, height: 280))
        preview.image = NSImage(data: jpeg)
        preview.imageScaling = .scaleProportionallyUpOrDown
        alert.accessoryView = preview
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "发送并识别")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        companion.showActivity("正在识别页面", detail: model.title, learning: false)
        refreshGlow()
        summary = try await Recognition.read(jpeg, model: model)
        if sharedDefaults.bool(forKey: "autoSpeak") {
          speakingTitle = "Live 页面识别"
          reader.speak(summary) { [weak self] error in self?.status = error }
        }
        status = "识别完成"
      } catch {
        summary = ""
        status = error.localizedDescription
      }
      tab = .live
      showSettings()
    }
  }
}

private struct Sample: NSViewRepresentable {
  let prefs: Preferences
  func makeNSView(context: Context) -> Stage {
    let scene = Page(
      kind: "board", title: "请求会走哪条路径？",
      nodes: [
        Node(at: [0.18, 0.5], label: "输入", detail: "请求商品信息"),
        Node(at: [0.5, 0.5], label: "检查缓存", detail: "有效期内命中"),
        Node(at: [0.82, 0.5], label: "返回", detail: "读取缓存值"),
      ], edges: [[0, 1], [1, 2]])
    let step = Step(
      page: "example", seconds: 6, say: "命中缓存时，可以直接返回已有的结果。", point: [0.55, 0.54],
      label: "判断条件", note: "示例 · 读取路径",
      marks: [Mark(kind: "ring", points: [[0.39, 0.395], [0.61, 0.605]])])
    let stage = Stage(
      Chain(title: "魔法画板", pages: ["example": scene], steps: [step]),
      frame: NSRect(x: 0, y: 0, width: 448, height: 252))
    return stage
  }
  func updateNSView(_ view: Stage, context: Context) {
    view.preferences = prefs
    view.previous = CGPoint(x: view.bounds.width * 0.18, y: view.bounds.height * 0.5)
    view.started = CACurrentMediaTime() - 0.56
    view.needsDisplay = true
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: Stage, context: Context) -> CGSize? {
    CGSize(width: 448, height: 252)
  }
}

private struct SaveSettings: View {
  @ObservedObject var state: Console
  var body: some View {
    Button("保存设置", action: state.save).buttonStyle(.borderedProminent).controlSize(.large)
      .keyboardShortcut("s")
      .onChange(of: state.prefs) { state.status = "" }
      .onChange(of: state.draftKey) { if !state.draftKey.isEmpty { state.status = "" } }
  }
}

struct AppearanceSettings: View {
  @ObservedObject var state: Console

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 24) {
        preview
        controls.frame(minWidth: 370)
      }
      VStack(spacing: 18) {
        preview
        controls
      }
    }.padding(18).configurationGroup()
  }

  private var preview: some View {
    Sample(prefs: state.prefs).frame(width: 448, height: 252)
      .clipShape(RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.22)))
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("屏幕外观").font(.headline)
      HStack {
        Toggle("画板点阵", isOn: $state.prefs.grid)
        Spacer()
        Toggle("画面字幕", isOn: $state.prefs.captions)
        Spacer()
        Toggle("指针拖尾", isOn: $state.prefs.trail)
        Spacer()
        Toggle("悬浮说明", isOn: $state.prefs.notes)
      }
      Divider()
      HStack {
        Text("指针大小").frame(width: 100, alignment: .leading)
        Slider(value: $state.prefs.pointerScale, in: 0.75...1.75, step: 0.05)
        Text(state.prefs.pointerScale.formatted(.percent)).monospacedDigit().frame(width: 54)
      }
      HStack {
        Text("悬浮框不透明度").frame(width: 100, alignment: .leading)
        Slider(value: $state.prefs.opacity, in: 0.5...1, step: 0.01)
        Text(state.prefs.opacity.formatted(.percent)).monospacedDigit().frame(width: 54)
      }
      HStack {
        Text("悬浮说明位置")
        Picker("", selection: $state.prefs.corner) {
          ForEach(Corner.allCases) { Text($0.title).tag($0) }
        }.labelsHidden().pickerStyle(.segmented)
      }
      HStack {
        Button("恢复外观") {
          let model = state.prefs.model
          state.prefs = Preferences()
          state.prefs.model = model
        }
        Spacer()
        SaveSettings(state: state)
      }
    }
  }
}

struct ModelSettings: View {
  @ObservedObject var state: Console

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      live
      HStack {
        Spacer()
        SaveSettings(state: state)
      }
    }.padding(18).configurationGroup()
    VStack(alignment: .leading, spacing: 12) {
      Text("模型推荐").font(.headline)
      recommendations
    }.padding(18).configurationGroup()
  }

  private var live: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Live 页面识别").font(.headline)
      Text("只读取你指定的页面截图。指针移动和点击由宿主决定。").foregroundStyle(.secondary)
      Picker("在线模型", selection: $state.prefs.model) {
        Text("关闭").tag(nil as LiveModel?)
        ForEach(LiveModel.allCases) { model in Text(model.title).tag(Optional(model)) }
      }
      if Credentials.environment == nil {
        SecureField("输入新的 OpenAI API Key，留空保留现有密钥", text: $state.draftKey)
          .textFieldStyle(.roundedBorder)
        HStack {
          Label("密钥保存在本机钥匙串", systemImage: "lock").foregroundStyle(.secondary)
          Spacer()
          Button("移除密钥", role: .destructive) { state.confirmRemoval = true }
            .confirmationDialog("从钥匙串移除 Dex 的 API Key？", isPresented: $state.confirmRemoval) {
              Button("移除密钥", role: .destructive) {
                do {
                  try Credentials.remove()
                  state.draftKey = ""
                  state.status = "已移除密钥"
                } catch { state.status = error.localizedDescription }
              }
              Button("取消", role: .cancel) {}
            }
        }
      } else {
        Label("使用 DEX_OPENAI_API_KEY 环境变量", systemImage: "lock")
      }
      Divider()
      Text("按需识别").font(.headline)
      Text("保存后，右键点击悬浮球，选择「Live 页面识别」，预览主屏截图并确认发送。普通预览和录屏不会调用在线模型。")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !state.summary.isEmpty {
        Text(state.summary).textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(12).background(.background, in: RoundedRectangle(cornerRadius: 10))
      }
    }
  }
  private var recommendations: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("支持页面截图输入、文字输出的在线实时模型").foregroundStyle(.secondary)
      ForEach(LiveModel.allCases) { model in
        Divider()
        VStack(alignment: .leading, spacing: 9) {
          HStack {
            Text(model.title).font(.title3.bold())
            Spacer()
            Link(destination: model.link) { Label("官方文档", systemImage: "arrow.up.right.square") }
          }
          Text("OpenAI   ·   " + model.id).font(.system(.callout, design: .monospaced))
            .textSelection(.enabled).foregroundStyle(.secondary)
          Text(model.detail).fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }
}
