import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
  case display, live, models
  var id: String { rawValue }
  var title: String {
    switch self {
    case .display: "页面与悬浮框"
    case .live: "Live 页面识别"
    case .models: "模型推荐"
    }
  }
  var icon: String {
    switch self {
    case .display: "rectangle.on.rectangle"
    case .live: "viewfinder"
    case .models: "list.star"
    }
  }
}

@MainActor final class Console: NSObject, ObservableObject, NSWindowDelegate {
  @Published var prefs: Preferences
  @Published var tab: SettingsTab
  @Published var draftKey = ""
  @Published var status = ""
  @Published var busy = false
  @Published var summary = ""
  @Published var floating = false
  @Published var confirmRemoval = false
  var window: NSWindow?
  var panel: NSPanel?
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
      placePanel()
    } catch { status = error.localizedDescription }
  }
  func showSettings() {
    if window == nil {
      let host = NSHostingController(rootView: SettingsView(state: self))
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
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
  func placePanel() {
    guard let panel, let frame = NSScreen.screens.first?.visibleFrame else { return }
    panel.alphaValue = prefs.opacity
    let x = prefs.corner == .left ? frame.minX + 24 : frame.maxX - panel.frame.width - 24
    panel.setFrameTopLeftPoint(NSPoint(x: x, y: frame.maxY - 24))
  }
  func togglePanel() {
    if floating {
      panel?.orderOut(nil)
      floating = false
      if window?.isVisible != true { NSApp.terminate(nil) }
      return
    }
    if panel == nil {
      let p = NSPanel(
        contentRect: NSRect(x: 0, y: 0, width: 320, height: 62),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      p.isFloatingPanel = true
      p.hidesOnDeactivate = false
      p.isMovableByWindowBackground = true
      p.isOpaque = false
      p.backgroundColor = .clear
      p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      p.level = .floating
      p.contentView = NSHostingView(rootView: FloatingView(state: self))
      panel = p
    }
    placePanel()
    panel?.orderFrontRegardless()
    floating = true
  }
  func windowWillClose(_ notification: Notification) {
    draftKey = ""
    summary = ""
    if !floating {
      NSApp.terminate(nil)
    } else if let saved = try? Preferences.load() {
      prefs = saved
      status = ""
    }
  }
  func inspectPage() {
    guard !busy else { return }
    guard let saved = try? Preferences.load(), let model = saved.model else {
      tab = .live
      showSettings()
      status = "请先选择模型并保存"
      return
    }
    busy = true
    Task { @MainActor in
      defer { busy = false }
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
        summary = try await Recognition.read(jpeg, model: model)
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

private struct FloatingView: View {
  @ObservedObject var state: Console
  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: "cursorarrow.rays").font(.system(size: 22, weight: .medium))
        .foregroundStyle(.mint)
      VStack(alignment: .leading, spacing: 3) {
        Text("Dex").font(.headline)
        Text(state.busy ? "正在识别…" : "页面讲解").font(.caption).opacity(0.78)
      }
      Spacer()
      Button(action: state.inspectPage) { Image(systemName: "viewfinder") }.help("预览并识别主屏")
        .disabled(state.busy)
      Button(action: state.showSettings) { Image(systemName: "gearshape") }.help("打开设置")
      Button(action: state.togglePanel) { Image(systemName: "xmark") }.help("关闭悬浮框")
    }.font(.system(size: 16)).buttonStyle(.plain).foregroundStyle(.white)
      .padding(.horizontal, 18).frame(width: 320, height: 62)
      .background(Color(nsColor: ink), in: RoundedRectangle(cornerRadius: 19))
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

private struct SettingsView: View {
  @ObservedObject var state: Console
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 10) {
          Image(systemName: "cursorarrow.rays").font(.system(size: 21, weight: .semibold))
            .frame(width: 38, height: 38).foregroundStyle(.white)
            .background(Color(nsColor: blue), in: RoundedRectangle(cornerRadius: 11))
          Text("Dex").font(.system(size: 24, weight: .bold))
        }.padding(.bottom, 22).padding(.leading, 9)
        ForEach(SettingsTab.allCases) { item in
          Button {
            state.tab = item
            state.status = ""
          } label: {
            HStack(spacing: 10) {
              Image(systemName: item.icon).frame(width: 20)
              Text(item.title).fontWeight(state.tab == item ? .semibold : .regular)
              Spacer()
            }.padding(.horizontal, 10).frame(height: 38)
              .contentShape(Rectangle())
              .background(
                state.tab == item ? Color.primary.opacity(0.085) : .clear,
                in: RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(.plain)
        }
        Spacer()
        Button(action: state.togglePanel) {
          Label(state.floating ? "关闭悬浮框" : "显示悬浮框", systemImage: "macwindow.on.rectangle")
        }.buttonStyle(.plain).padding(10)
      }.padding(.horizontal, 14).padding(.top, 56).padding(.bottom, 18)
        .frame(width: 202).background(.thinMaterial)
      Divider()
      VStack(alignment: .leading, spacing: 18) {
        Text(state.tab.title).font(.system(size: 23, weight: .bold))
        switch state.tab {
        case .display: appearance
        case .live: live
        case .models: recommendations
        }
        Spacer(minLength: 0)
        if state.tab != .models {
          Divider()
          HStack {
            Text(state.status).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            Spacer()
            Button("保存设置", action: state.save).keyboardShortcut("s", modifiers: .command)
              .buttonStyle(.borderedProminent)
          }
        }
      }.padding(.horizontal, 32).padding(.top, 43).padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }.frame(width: 840, height: 624).ignoresSafeArea()
      .onChange(of: state.prefs) { state.status = "" }
      .onChange(of: state.draftKey) { if !state.draftKey.isEmpty { state.status = "" } }
  }
  var appearance: some View {
    VStack(spacing: 15) {
      Sample(prefs: state.prefs).frame(width: 448, height: 252)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.22)))
        .frame(maxWidth: .infinity)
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
        }.labelsHidden().pickerStyle(.segmented).frame(width: 245)
        Spacer()
        Button("恢复外观") {
          let model = state.prefs.model
          state.prefs = Preferences()
          state.prefs.model = model
        }
      }
    }
  }
  var live: some View {
    VStack(alignment: .leading, spacing: 16) {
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
      Text("保存后，在悬浮框点击取景框图标，预览主屏截图并确认发送。普通预览和录屏不会调用在线模型。")
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      if !state.summary.isEmpty {
        ScrollView {
          Text(state.summary).textSelection(.enabled).frame(
            maxWidth: .infinity, alignment: .leading)
        }
        .padding(12).background(.background, in: RoundedRectangle(cornerRadius: 10))
      }
    }
  }
  var recommendations: some View {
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
