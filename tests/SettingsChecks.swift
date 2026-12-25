import AppKit

@main struct SettingsChecks {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
      do {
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
    console.showSettings()
    for tab in SettingsTab.allCases {
      console.tab = tab
      try await snapshot(console.window!, root, tab.rawValue)
    }
    console.togglePanel()
    try await snapshot(console.panel!, root, "panel")
    precondition(console.panel!.isVisible && console.panel!.isFloatingPanel)
    console.prefs.opacity = 0.61
    console.prefs.pointerScale = 1.65
    console.prefs.trail = false
    console.prefs.notes = false
    console.prefs.grid = false
    console.prefs.captions = false
    console.prefs.model = .mini
    console.tab = .display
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
    let image = try Recognition.file(root.appendingPathComponent("display.png"))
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
