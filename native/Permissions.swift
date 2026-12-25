import SwiftUI
import AppKit
import AVFoundation
import Speech

// Only these four fixed destinations can be opened from the embedded panel.
enum PrivacyAccess: String, CaseIterable {
    case accessibility, screen, microphone, speech

    var pane: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screen: return "ScreenCapture"
        case .microphone: return "Microphone"
        case .speech: return "SpeechRecognition"
        }
    }

    var state: String {
        switch self {
        case .accessibility: return AXIsProcessTrusted() ? "allowed" : "missing"
        case .screen: return CGPreflightScreenCaptureAccess() ? "allowed" : "missing"
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return "allowed"
            case .notDetermined: return "missing"
            case .restricted: return "restricted"
            default: return "denied"
            }
        case .speech:
            if SpeechSource.localAnalyzer {return "not-required"}
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return "allowed"
            case .notDetermined: return "missing"
            case .restricted: return "restricted"
            default: return "denied"
            }
        }
    }

    @MainActor func prompt() async {
        guard state == "missing" else { return }
        switch self {
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .screen: _ = CGRequestScreenCaptureAccess()
        case .microphone: _ = await AVCaptureDevice.requestAccess(for: .audio)
        case .speech: _ = await AppleOnDeviceSpeech().authorize()
        }
    }

}

extension PrivacyAccess {
    var label: String {
        switch self {
        case .accessibility: return "辅助功能"
        case .screen: return "屏幕录制"
        case .microphone: return "麦克风"
        case .speech: return "语音识别"
        }
    }

    var explanation: String {
        switch self {
        case .accessibility: return "用于定位窗口控件、移动指针和输入文字。"
        case .screen: return "用于查看当前画面和核对操作结果。"
        case .microphone: return "用于接收你的语音指令。"
        case .speech: return "用于将语音转成文字指令。"
        }
    }

    @MainActor func openSettings() {
        if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct PermissionSettings: View {
  @Environment(\.dismiss) private var dismiss
  @State private var states: [String: String] = [:]
  private let names = [
    "accessibility": "辅助功能", "screen": "屏幕录制", "microphone": "麦克风", "speech": "语音识别",
  ]
  private func check() {
    states = Dictionary(
      uniqueKeysWithValues: PrivacyAccess.allCases.map { ($0.rawValue, $0.state) })
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("权限检查").font(.title2.bold())
        Spacer()
        Button("刷新", action: check)
        Button("完成") { dismiss() }
      }
      Text(SpeechSource.localAnalyzer
        ? "听写只需麦克风。读屏需要屏幕录制，控制鼠标键盘需要辅助功能。"
        : "本机听写需要麦克风和语音识别，云端听写仅需麦克风。读屏用屏幕录制，控制鼠标键盘还需要辅助功能。")
        .fixedSize(horizontal: false, vertical: true)
      ForEach(PrivacyAccess.allCases, id: \.rawValue) { access in
        HStack {
          Text(names[access.rawValue] ?? access.rawValue)
          Spacer()
          if access == .speech && SpeechSource.localAnalyzer {
            Label("本机听写无需单独授权",systemImage:"checkmark.circle").foregroundStyle(.secondary)
          } else if states[access.rawValue] == "allowed" {
            Label("已允许", systemImage: "checkmark.circle").foregroundStyle(.green)
          } else {
            Button("请求授权") {
              Task {
                await access.prompt()
                check()
              }
            }
          }
          if access != .speech || !SpeechSource.localAnalyzer {
            Button("系统设置 ↗") {
              access.openSettings()
            }
          }
        }
      }
      if states["screen"]=="missing" || states["accessibility"]=="missing" {
        Text("请先点请求授权。如需手动添加，点下方路径，在访达中将选中的应用拖到对应权限列表。无需搜索脚本文件。")
          .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        Button(Bundle.main.bundlePath){NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
          .buttonStyle(.link).lineLimit(2)
      }
    }.padding(26).frame(width: 500).onAppear(perform: check)
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in check() }
  }
}
