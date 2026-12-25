import SwiftUI

struct SideMenu: View {
  @ObservedObject var model: Console
  @State private var hoveredSection: String?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  private var screenTitle: String { model.fullScreen ? "退出全屏" : "进入全屏" }
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(spacing: 6) {
        if !model.compact {
          Logo(size: 26, running: model.taskAnimating)
          Text(appDisplayName).font(.system(size: 16, weight: .medium))
            .lineLimit(1).minimumScaleFactor(0.85)
          Spacer(minLength: 0)
        }
        Button(action: model.toggleFullScreen) {
          Image(
            systemName: model.fullScreen
              ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
          )
          .frame(width: 30, height: 30).contentShape(Rectangle())
        }.help(screenTitle + "  ⌃⌘F").accessibilityLabel(screenTitle)
      }.padding(.leading, 8).padding(.bottom, 16)
      nav("tasks", "任务日志", "list.bullet.rectangle")
      nav("models", "模型管理", "cube")
      nav("recommendations", "模型推荐", "list.star")
      nav("board", "屏幕画板", "pencil.and.scribble")
      nav("appearance", "讲解外观", "cursorarrow.rays")
      nav("settings", "设置", "gearshape")
      Spacer()
    }.font(.system(size: 14)).buttonStyle(.plain).padding(12).padding(.top, 14)
      .frame(width: model.compact ? 70 : 208)
      .background {
        if reduceTransparency || contrast == .increased {
          rail
        } else {
          Color(nsColor: .windowBackgroundColor).opacity(scheme == .dark ? 0.34 : 0.28)
            .overlay(alignment: .trailing) { Rectangle().fill(rule).frame(width: 0.5) }
            .ignoresSafeArea()
        }
      }
  }
  func nav(_ key: String, _ text: String, _ icon: String) -> some View {
    Button {

      model.section = key
      model.status = ""
    } label: {
      HStack(spacing: 11) {
        Image(systemName: icon).frame(width: 19)
        if !model.compact {
          Text(text)
          Spacer()
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(height: 38)
        .foregroundStyle(model.section == key ? Color.white : Color.primary)
        .background {
          if model.section == key {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
              .fill(lime.gradient).shadow(color: lime.opacity(0.16), radius: 4, y: 2)
          } else if hoveredSection == key {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(rule)
          }
        }.contentShape(Rectangle())
    }.help(text).accessibilityLabel(text)
      .onHover { inside in
        if inside { hoveredSection = key } else if hoveredSection == key { hoveredSection = nil }
      }
  }
}

struct HarnessView: View {
  @ObservedObject var model: Console
  var body: some View {
    if model.tab == .tasks {
      TaskHistory(model: model)
    } else {
      VStack(alignment: .leading, spacing: 15) {
        Text(model.tab.title).font(.system(size: 24, weight: .semibold))
        if !model.status.isEmpty { Text(model.status).foregroundStyle(.secondary) }
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            switch model.tab {
            case .board: boardPage
            case .display: settings
            default: SettingsView(state: model)
            }
          }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
        }
      }.padding(.horizontal, 32).padding(.top, 20)
    }
  }
  func title(_ text: String, _ desc: String) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(text).font(.system(size: 15, weight: .medium)).textSelection(.enabled)
      Text(desc).font(.system(size: 12)).foregroundStyle(faded).textSelection(.enabled)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func setting<Control: View>(
    _ icon: String, _ name: String, _ detail: String,
    tint: Color = .blue, @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: 14) {
      Image(systemName: icon).font(.system(size: 16, weight: .medium))
        .foregroundStyle(.white).frame(width: 34, height: 34)
        .background(tint.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
      title(name, detail)
      control()
    }.padding(.horizontal, 18).padding(.vertical, 16)
  }

  private var boardPage: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(spacing: 0) {
        setting("pencil.and.scribble", "直接在桌面上画图", "拖动图形，双击编辑。左上角相机保存整屏截图，× 退出。", tint: .indigo) {
          Button(model.boardActive ? "关闭画板" : "打开画板") {
            model.showInk(InkPlan(model.boardActive ? "close" : "open"))
          }
          .buttonStyle(.borderedProminent).controlSize(.large)
        }
        InkPreferences(model: model)
      }.configurationGroup()
      setting("camera", "截图保存位置", "图片 / Dex · PNG 格式，保存当前屏幕和画板内容。", tint: .blue) {
        Button("打开文件夹") {
          let dir = InkSettings.file(UUID()).deletingLastPathComponent()
          do {
            try FileManager.default.createDirectory(
              at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            NSWorkspace.shared.open(dir)
          } catch { model.status = "无法打开截图文件夹" }
        }
      }.configurationGroup()
      setting("folder", "画板配置", "查看 Dex 的本机设置目录。", tint: .teal) {
        Button("打开配置目录") {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.boardPath)])
        }.disabled(model.boardPath.isEmpty).help(model.boardPath)
      }.configurationGroup()
    }
  }
  var settings: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("桌面显示").font(.headline)
      VStack(spacing: 0) {
        setting("rectangle.on.rectangle", "桌面浮窗", "在其他窗口上方显示，可拖动调整位置。") {
          Toggle(
            "桌面浮窗",
            isOn: Binding(
              get: { model.floating },
              set: { if $0 { model.revealMini() } else { model.dismissMini() } }
            )
          ).toggleStyle(.switch).labelsHidden().accessibilityLabel("桌面浮窗")
        }
        Divider().padding(.leading, 66)
        setting("list.number", "显示任务详情", "状态条显示当前讲解内容，关闭时仅显示步骤序号。") {
          Toggle("显示任务详情", isOn: $model.showTaskDetails)
            .toggleStyle(.switch).labelsHidden().accessibilityLabel("显示任务详情")
        }
        Divider().padding(.leading, 66)
        setting("keyboard", "悬浮球快捷键", "按一次显示，再按隐藏。隐藏不会中止录制。", tint: .indigo) {
          ShortcutPicker(shortcut: model.shortcut)
        }
        Divider().padding(.leading, 66)
        setting("person.fill.viewfinder", "手把手教 AI", "录制主屏与麦克风，同步生成讲解文字，结束后由宿主提炼技能。", tint: .purple)
        {
          Button(model.teaching == nil ? "开始示教…" : "结束示教") { model.toggleTeaching() }
        }
        Divider().padding(.leading, 66)
        setting("waveform", "语音来源", "浮窗听写和回复朗读可分别选择语音来源。", tint: .teal) {
          Button("语音设置") { model.speechSettings = true }
        }
        Divider().padding(.leading, 66)
        setting("rectangle.inset.filled", "屏幕边缘跑马灯", "执行任务、使用画板或朗读时显示流光。", tint: .indigo) {
          Toggle("屏幕边缘跑马灯", isOn: $model.edgeGlowEnabled)
            .toggleStyle(.switch).labelsHidden().accessibilityLabel("屏幕边缘跑马灯")
        }
        Divider().padding(.leading, 66)
        setting("pencil.and.scribble", "屏幕画板", "空白处默认穿透。点左上角 × 关闭画板和旁白。") {
          Button("打开画板") { model.showInk(InkPlan("open")) }
        }
        InkPreferences(model: model)
      }.configurationGroup()
      Text("权限与数据").font(.headline).padding(.top, 12)
      VStack(spacing: 0) {
        setting("lock.shield", "系统权限", "检查屏幕录制、辅助功能与语音输入权限。", tint: .teal) {
          Button("权限检查") { model.permissions = true }.controlSize(.large)
        }
        Divider().padding(.leading, 66)
        setting("folder", "本机数据", "查看配置与任务记录。") {

          Button("在 Finder 中查看") {
            let dir = Preferences.location.deletingLastPathComponent()
            do {
              try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
              NSWorkspace.shared.open(dir)
            } catch { model.status = error.localizedDescription }
          }.controlSize(.large)
        }
      }.configurationGroup()
      HStack {
        Text(
          appDisplayName + " "
            + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
        )
        .foregroundStyle(faded)
        Spacer()
        Link("项目与更新 ↗", destination: URL(string: "https://github.com/aninstein/dex-computer-use")!)
      }.font(.callout).padding(.top, 8)
    }
  }

}
private struct InkPreferences: View {
  @ObservedObject var model: Console
  private var background: Binding<Int> {
    Binding(get: { model.boardBackground }, set: { model.changeBoard(background: $0) })
  }
  private var elements: Binding<Int> {
    Binding(get: { model.boardElements }, set: { model.changeBoard(elements: $0) })
  }

  private func row(_ name: String, _ value: Binding<Int>, _ minimum: Int, _ maximum: Int)
    -> some View
  {
    HStack(spacing: 12) {
      Text(name)
      Spacer()
      Slider(
        value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0) }),
        in: Double(minimum)...Double(maximum), step: 5
      ).frame(width: 160).accessibilityLabel(name)
      Text("\(value.wrappedValue)%").monospacedDigit().frame(width: 46, alignment: .trailing)
    }.padding(.horizontal, 18).padding(.leading, 36)
  }
  var body: some View {
    VStack(spacing: 10) {
      row("整屏背景不透明度", background, 5, 30)
      row("元素底色不透明度", elements, 0, 60)
      Text("数值越大，底色越明显。文字、轮廓和连线保持清晰。")
        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 54)
    }.padding(.bottom, 16)
      .disabled(model.boardPath.isEmpty)
  }
}

struct Board: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var model: Console
  var body: some View {
    HStack(spacing: 0) {
      SideMenu(model: model)
      HarnessView(model: model).id(model.section)
    }.frame(
      minWidth: 800, idealWidth: 1180, maxWidth: .infinity, minHeight: 620, idealHeight: 780,
      maxHeight: .infinity
    )
    .background { ConfigurationBackground().ignoresSafeArea() }
    .foregroundStyle(.primary).tint(configurationTint)
    .onChange(of: scheme, initial: true) { Brand.setDockIcon(scheme) }
    .sheet(isPresented: $model.permissions) { PermissionSettings().configurationSheet() }
    .sheet(isPresented: $model.speechSettings) {
      CLISpeechSettings().configurationSheet()
    }
  }
}
